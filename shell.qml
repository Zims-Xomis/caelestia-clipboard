//@ pragma DefaultEnv QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000

import QtQuick
import QtQuick.Shapes
import QtQuick.Templates as T
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Caelestia.Config
import Caelestia.Images

ShellRoot {
    IpcHandler {
        target: "customClipboard"
        function closePanel(): void { if (!win.closing) { win.autoPaste = false; win.dismiss(); } }
        function togglePanel(): void {
            win.autoPaste = false;
            if (win.closing) win.reopen();
            else win.dismiss();
        }
    }
    PanelWindow {
        id: win
        anchors.bottom: true
        anchors.left: true
        anchors.right: true
        readonly property int corner: 24
        readonly property int frame: 8
        // Hyprland reports reserved edges in logical pixels: left, top,
        // right, bottom. Center in the usable horizontal desktop area.
        readonly property var hyprMonitor: screen ? Hyprland.monitorFor(screen) : Hyprland.focusedMonitor
        readonly property var reservedEdges: hyprMonitor && hyprMonitor.lastIpcObject ? hyprMonitor.lastIpcObject.reserved : null
        readonly property int reservedLeft: reservedEdges && reservedEdges.length >= 4 ? Math.max(0, Number(reservedEdges[0]) || 0) : 0
        readonly property int reservedRight: reservedEdges && reservedEdges.length >= 4 ? Math.max(0, Number(reservedEdges[2]) || 0) : 0
        readonly property int monitorWidth: screen ? screen.width : 1280
        readonly property int usableWidth: Math.max(1, monitorWidth - reservedLeft - reservedRight)
        readonly property int panelContentWidth: Math.max(1, Math.min(630, monitorWidth - 80 - 2 * corner, usableWidth - 2 * corner))
        readonly property int desiredWidth: Math.min(usableWidth, panelContentWidth + 2 * corner)
        readonly property int spareWidth: Math.max(0, usableWidth - desiredWidth)
        margins.left: reservedLeft + Math.floor(spareWidth / 2)
        margins.right: reservedRight + Math.ceil(spareWidth / 2)
        implicitWidth: desiredWidth
        readonly property real panelHeight: Math.min(440, screen ? screen.height - 60 : 440)
        // Reserve transparent headroom for the entire panel to overshoot.
        readonly property real overshootRoom: Math.max(0, Math.min(20, screen ? screen.height - panelHeight : 20))
        implicitHeight: panelHeight + overshootRoom
        readonly property int motionDuration: Tokens.anim.durations.expressiveDefaultSpatial
        readonly property int openDuration: Math.max(0, Math.round(motionDuration * 0.52))
        readonly property int closeDuration: Math.max(0, Math.round(motionDuration * 0.50))
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.namespace: "custom-caelestia-clipboard"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        property var palette: ({})
        property bool lightScheme: false
        readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/caelestia"
        property string wallpaperPath: "/etc/xdg/quickshell/caelestia/assets/wallpaper.webp"
        readonly property bool translucent: Tokens.transparency.enabled
        readonly property real baseAlpha: clamp01(Tokens.transparency.base - (lightScheme ? 0.1 : 0))
        readonly property real layerAlpha: clamp01(Tokens.transparency.layers)
        readonly property real wallpaperLuma: Number.isFinite(wallAnalyser.luminance) ? clamp01(wallAnalyser.luminance) : 0
        property var entries: []
        property var pendingPin: null
        property string deletingUid: ""
        property var deletingEntry: null
        property int deletingIndex: -1
        readonly property string helper: Quickshell.shellDir + "/clipboard_helper.py"
        readonly property int unpinnedCount: entries.filter(e => !e.pinned).length
        property var pasteTarget: null
        property bool autoPaste: false
        property string hoverSource: ""
        property string hoverOwner: ""
        property int thumbEpoch: 0
        property var thumbUsers: ({})
        property var thumbCache: new Map()
        property int thumbCacheBytes: 0
        property var thumbQueue: []
        property var largeRequest: null
        property var imageJob: null
        property bool imageExited: false
        property bool imageRead: false
        property int imageExitCode: -1
        property string imageOutput: ""
        signal thumbnailReady(string key, string uri)
        function hidePreview() { hoverSource = ""; hoverOwner = ""; largeRequest = null; }
        function requestThumb(key, uid) {
            thumbUsers[key] = (thumbUsers[key] || 0) + 1;
            if (thumbCache.has(key)) {
                const cached = thumbCache.get(key);
                thumbCache.delete(key); thumbCache.set(key, cached);
                return cached;
            }
            if ((!imageJob || imageJob.key !== key || imageJob.kind !== "thumb") && !thumbQueue.some(j => j.key === key))
                thumbQueue.push({key: key, uid: uid, kind: "thumb"});
            Qt.callLater(startImageJob);
            return "";
        }
        function releaseThumb(key) {
            if (!key || !thumbUsers[key]) return;
            if (--thumbUsers[key] === 0) {
                delete thumbUsers[key];
                thumbQueue = thumbQueue.filter(j => j.key !== key);
            }
        }
        function cacheThumb(key, uri) {
            if (thumbCache.has(key)) {
                thumbCacheBytes -= thumbCache.get(key).length * 2;
                thumbCache.delete(key);
            }
            // Approximate UTF-16 payload size; bound both bytes and entry count.
            if (uri.length * 2 > 2 * 1024 * 1024) return;
            thumbCache.set(key, uri); thumbCacheBytes += uri.length * 2;
            while (thumbCache.size > 32 || thumbCacheBytes > 2 * 1024 * 1024) {
                const oldest = thumbCache.keys().next().value;
                thumbCacheBytes -= thumbCache.get(oldest).length * 2;
                thumbCache.delete(oldest);
            }
        }
        function requestLarge(key, uid, fallback) {
            hoverOwner = uid; hoverSource = fallback;
            largeRequest = {key: key, uid: uid, kind: "large"};
            Qt.callLater(startImageJob);
        }
        function startImageJob() {
            if (closing || imageJob || imageWorker.running) return;
            let job = largeRequest;
            largeRequest = null;
            if (!job) {
                while (thumbQueue.length) {
                    const candidate = thumbQueue.shift();
                    if (thumbUsers[candidate.key] && !thumbCache.has(candidate.key)) { job = candidate; break; }
                }
            }
            if (!job) return;
            imageJob = job; imageExited = false; imageRead = false;
            imageExitCode = -1; imageOutput = "";
            imageWorker.command = helperCommand(["preview", job.uid, job.kind]);
            imageWorker.running = true;
        }
        function finishImageJob() {
            if (!imageJob || !imageExited || !imageRead) return;
            const job = imageJob;
            const uri = imageExitCode === 0 && imageOutput.length ? "data:image/png;base64," + imageOutput : "";
            imageOutput = ""; imageJob = null;
            if (job.key.startsWith(thumbEpoch + ":")) {
                // A close animation can now reverse. Do not lose a thumbnail
                // that finishes decoding while that animation is in progress.
                if (job.kind === "thumb") {
                    cacheThumb(job.key, uri);
                    thumbnailReady(job.key, uri);
                } else if (!closing && uri && hoverOwner === job.uid && hoverSource) hoverSource = uri;
            }
            Qt.callLater(startImageJob);
        }
        function resetThumbCache() {
            thumbCache.clear(); thumbCacheBytes = 0;
            thumbEpoch += 1;
        }
        function helperCommand(args) { return ["python3", helper].concat(args); }
        function togglePin(entry) {
            if (!entry || busy || closing || pinning.running || copying.running || deleting.running || history.running || (results && results.pinScrollPending)) return;
            hidePreview(); status = "";
            pendingPin = entry;
            pinning.command = helperCommand([entry.pinned ? "unpin" : "pin", entry.uid]);
            pinning.running = true;
        }
        property string status: ""
        property bool closing: false
        property string filter: "all"
        property string outgoingFilter: ""
        property int filterDirection: 1
        property real filterProgress: 1
        property bool transitioning: false
        property bool confirmWipe: false
        property bool wipingView: false
        readonly property bool busy: transitioning || wipe.running || wipingView || pinning.running || pendingPin !== null
        readonly property int filterIndex: filter === "all" ? 0 : filter === "text" ? 1 : 2

        property int pageRevision: 0
        readonly property var results: {
            // Repeater.itemAt() has no change signal of its own.
            const revision = pageRevision;
            const item = filterPages.itemAt(filterIndex);
            return item ? item.list : null;
        }
        function indexFor(key) { return key === "all" ? 0 : key === "text" ? 1 : 2; }
        function switchFilter(key) {
            confirmWipe = false;
            if (busy || closing || filter === key) { search.forceActiveFocus(); return; }
            hidePreview();
            outgoingFilter = filter;
            filterDirection = indexFor(key) > filterIndex ? 1 : -1;
            filterProgress = 0;
            transitioning = true;
            filter = key;
            if (results) {
                results.useKeyboard();
                results.positionViewAtBeginning();
                results.currentIndex = matches.length ? 0 : -1;
            }
            changeFilter.start();
            search.forceActiveFocus();
        }
        function requestWipe() {
            if (busy || closing || copying.running || deleting.running || history.running || !unpinnedCount || (results && results.pinScrollPending)) return;
            if (!confirmWipe) { confirmWipe = true; search.forceActiveFocus(); return; }
            confirmWipe = false;
            status = "";
            wipe.running = true;
        }
        function matching(key, rows, query) {
            const needle = query.toLowerCase();
            return rows.filter(e => (key === "all" || (key === "image" ? e.image : !e.image)) &&
                (!needle || e.preview.toLowerCase().includes(needle)));
        }
        readonly property var matches: matching(filter, entries, search.text)

        function clamp01(v) { return Math.max(0, Math.min(1, v)); }
        function shade(key, fallback) {
            let value = palette[key] || palette["m3" + key] || fallback;
            if (typeof value !== "string") value = fallback;
            return value.startsWith("#") ? value : "#" + value;
        }
        // Use the same base/layer distinction as Caelestia Colours.tPalette.
        // The text and foreground icons keep their opaque palette colours.
        function layerShade(key, fallback, layer) {
            const hex = shade(key, fallback);
            if (!translucent) return hex;
            if (!/^#[0-9a-f]{6}$/i.test(hex)) return hex;
            const r = parseInt(hex.slice(1, 3), 16) / 255;
            const g = parseInt(hex.slice(3, 5), 16) / 255;
            const b = parseInt(hex.slice(5, 7), 16) / 255;
            if (layer === 0) return Qt.rgba(r, g, b, baseAlpha);
            const lum = Math.sqrt(0.299*r*r + 0.587*g*g + 0.114*b*b);
            const lift = (lightScheme ? 0.2 : 0.3) * (1-baseAlpha) *
                (1+wallpaperLuma*(lightScheme ? 3 : 2.5));
            const gain = lum > 0.00001 ? (lum+lift)/lum : 1;
            return Qt.rgba(clamp01(r*gain), clamp01(g*gain), clamp01(b*gain), layerAlpha);
        }
        function refresh() { if (!history.running) history.running = true; }
        function travelDuration(base, from, to) {
            if (base <= 0) return 0;
            return Math.min(base, Math.max(45, Math.round(base * Math.min(1, Math.abs(to - from)))));
        }
        function openPanel(reversing) {
            startup.stop();
            slideOut.stop();
            slideIn.stop();
            closing = false;
            grab.active = true;
            search.forceActiveFocus();
            slideIn.from = body.slide;
            slideIn.duration = travelDuration(openDuration, body.slide, 0);
            slideIn.easing.type = reversing ? Easing.OutCubic : Easing.OutBack;
            slideIn.start();
            Qt.callLater(startImageJob);
        }
        function reopen() {
            if (!closing) return;
            autoPaste = false;
            openPanel(true);
        }
        function dismiss() {
            if (closing) return;
            hidePreview();
            const reversing = slideIn.running;
            closing = true;
            startup.stop();
            slideIn.stop();
            slideOut.from = body.slide;
            slideOut.duration = travelDuration(closeDuration, body.slide, 1);
            slideOut.easing.type = reversing ? Easing.OutCubic : Easing.InOutCubic;
            slideOut.start();
        }
        function choose(entry, paste) {
            if (!entry || copying.running || deleting.running || busy || closing || (results && results.pinScrollPending)) return;
            hidePreview(); status = "";
            autoPaste = paste !== false;
            copying.command = helperCommand(["copy", entry.uid, entry.mime || ""]);
            copying.running = true;
        }
        function remove(entry) {
            if (!entry || entry.pinned || deleting.running || copying.running || busy || closing || (results && results.pinScrollPending)) return;
            deleting.command = ["bash", "-c", 'printf "%s\\t\\n" "$1" | cliphist delete', "clipboard", entry.uid];
            deleting.running = true;
        }
        FileView {
            path: win.stateDir + "/scheme.json"
            watchChanges: true
            onFileChanged: reload()
            onLoaded: {
                try {
                    const data = JSON.parse(text());
                    win.palette = data.colours || {};
                    win.lightScheme = data.mode === "light";
                }
                catch (e) { console.warn("Cannot read Caelestia palette: " + e); }
            }
        }
        FileView {
            path: win.stateDir + "/wallpaper/path.txt"
            watchChanges: true
            printErrors: false
            onFileChanged: reload()
            onLoaded: { if (text().trim()) win.wallpaperPath = text().trim(); }
        }
        ImageAnalyser {
            id: wallAnalyser
            source: win.translucent ? win.wallpaperPath : ""
        }
        Process {
            id: imageWorker
            stdout: StdioCollector {
                onStreamFinished: {
                    win.imageOutput = text.trim();
                    win.imageRead = true;
                    win.finishImageJob();
                }
            }
            onExited: (code, exitStatus) => {
                win.imageExitCode = code;
                win.imageExited = true;
                win.finishImageJob();
            }
        }
        Process {
            id: history
            command: win.helperCommand(["list"])
            onExited: (code, exitStatus) => {
                if (code !== 0) { win.pendingPin = null; win.status = "Не удалось прочитать историю"; }
            }
            stdout: StdioCollector {
                onStreamFinished: {
                    try {
                        const data = JSON.parse(text);
                        const wasPin = win.pendingPin !== null;
                        const initial = win.pasteTarget === null;
                        win.entries = data.entries;
                        if (initial) win.pasteTarget = data.target;
                        // Let the active model finish its in-place moves before releasing the pin lock.
                        if (wasPin) Qt.callLater(() => { win.pendingPin = null; });
                        else if (win.results) {
                            if (initial) win.results.currentIndex = win.matches.length ? 0 : -1;
                            else Qt.callLater(win.results.updatePointerSelection);
                        }
                    } catch (e) { win.pendingPin = null; win.status = "Не удалось прочитать историю"; }
                }
            }
        }
        Process {
            id: pinning
            onExited: (code, exitStatus) => {
                if (code === 0) win.refresh();
                else { win.pendingPin = null; win.status = "Не удалось изменить закрепление (лимит 64 МиБ на запись)"; }
            }
        }
        Process {
            id: copying
            onExited: (code, exitStatus) => {
                if (code === 0) win.dismiss();
                else { win.autoPaste = false; win.status = "Не удалось восстановить запись"; }
            }
        }
        Process {
            id: deleting
            onExited: (code, exitStatus) => {
                if (code === 0) {
                    win.deletingUid = "";
                    win.deletingEntry = null;
                    win.deletingIndex = -1;
                    win.refresh();
                }
                else {
                    if (win.deletingEntry) {
                        const restored = win.entries.slice();
                        const at = Math.max(0, Math.min(win.deletingIndex, restored.length));
                        restored.splice(at, 0, win.deletingEntry);
                        win.entries = restored;
                    }
                    win.deletingUid = "";
                    win.deletingEntry = null;
                    win.deletingIndex = -1;
                    win.status = "Не удалось удалить запись";
                }
            }
        }
        Process {
            id: wipe
            command: win.helperCommand(["wipe"])
            onExited: (code, exitStatus) => {
                if (code === 0) {
                    win.wipingView = true;
                    clearAnimation.start();
                } else {
                    win.status = "Не удалось очистить буфер";
                    win.refresh();
                }
            }
        }
        NumberAnimation {
            id: changeFilter
            target: win
            property: "filterProgress"
            from: 0
            to: 1
            duration: Math.max(0, Math.round(win.motionDuration * 0.70))
            easing.type: Easing.InOutCubic
            onFinished: {
                win.transitioning = false;
                win.outgoingFilter = "";
            }
        }
        SequentialAnimation {
            id: clearAnimation
            ParallelAnimation {
                NumberAnimation { target: pagesViewport; property: "opacity"; to: 0; duration: 190; easing.type: Easing.InCubic }
                NumberAnimation { target: listShift; property: "y"; to: 24; duration: 210; easing.type: Easing.InCubic }
            }
            ScriptAction { script: {
                win.entries = win.entries.filter(e => e.pinned);
                win.resetThumbCache();
                search.clear();
                win.filter = "all";
                listShift.y = -10;
                win.refresh();
            } }
            ParallelAnimation {
                NumberAnimation { target: pagesViewport; property: "opacity"; to: 1; duration: 240; easing.type: Easing.OutCubic }
                NumberAnimation { target: listShift; property: "y"; to: 0; duration: 320; easing.type: Easing.OutBack }
            }
            onFinished: { win.wipingView = false; search.forceActiveFocus(); }
        }
        HyprlandFocusGrab {
            id: grab
            windows: [win]
            onCleared: win.dismiss()
        }
        Timer {
            id: startup
            interval: 16
            running: true
            onTriggered: {
                if (!win.closing) win.openPanel(false);
            }
        }
        // One continuous elastic position curve drives the contour and
        // all contents together. No independent edge animation or fade.
        NumberAnimation {
            id: slideIn
            target: body
            property: "slide"
            to: 0
            duration: win.openDuration
            easing.type: Easing.OutBack
            easing.overshoot: 0.88
        }
        NumberAnimation {
            id: slideOut
            target: body
            property: "slide"
            to: 1
            duration: win.closeDuration
            easing.type: Easing.InOutCubic
            onFinished: {
                if (!win.closing) return;
                if (win.autoPaste && win.pasteTarget && win.pasteTarget.address) {
                    grab.active = false;
                    win.visible = false;
                    Quickshell.execDetached(win.helperCommand(["paste", win.pasteTarget.address, win.pasteTarget.class || ""]));
                }
                Qt.quit();
            }
        }
        Component.onCompleted: {
            Hyprland.refreshMonitors();
            refresh();
        }

        Item {
            id: viewport
            anchors.fill: parent
            clip: true

            // The background grows from the bottom edge while the content
            // slides. Keep the inverse corners attached to the desktop frame.
            Shape {
                id: panelShape
                width: viewport.width
                height: Math.max(0, viewport.height - body.y)
                y: viewport.height - height
                visible: height > 0
                readonly property real base: Math.min(win.frame, height)
                readonly property real r: Math.min(win.corner, Math.max(0, (height - base) / 2))
                antialiasing: true
                ShapePath {
                    strokeWidth: -1
                    fillColor: win.layerShade("surface", "#17151d", 0)
                    startX: win.corner + panelShape.r
                    startY: 0
                    PathLine { x: panelShape.width - win.corner - panelShape.r; y: 0 }
                    PathQuad { x: panelShape.width - win.corner; y: panelShape.r; controlX: panelShape.width - win.corner; controlY: 0 }
                    PathLine { x: panelShape.width - win.corner; y: panelShape.height - panelShape.base - panelShape.r }
                    PathQuad { x: panelShape.width - win.corner + panelShape.r; y: panelShape.height - panelShape.base; controlX: panelShape.width - win.corner; controlY: panelShape.height - panelShape.base }
                    PathLine { x: panelShape.width - win.corner + panelShape.r; y: panelShape.height }
                    PathLine { x: win.corner - panelShape.r; y: panelShape.height }
                    PathLine { x: win.corner - panelShape.r; y: panelShape.height - panelShape.base }
                    PathQuad { x: win.corner; y: panelShape.height - panelShape.base - panelShape.r; controlX: win.corner; controlY: panelShape.height - panelShape.base }
                    PathLine { x: win.corner; y: panelShape.r }
                    PathQuad { x: win.corner + panelShape.r; y: 0; controlX: win.corner; controlY: 0 }
                }
            }
            Item {
                id: body
                width: viewport.width
                height: win.panelHeight
                property real slide: 1
                // Same normalized travel as the native launcher. The
                // extra 5 px also ensures the surface is completely hidden.
                y: viewport.height - height + (height + 5) * slide

                Column {
                    anchors.fill: parent
                    anchors.topMargin: 12
                    anchors.leftMargin: win.corner + 14
                    anchors.rightMargin: win.corner + 14
                    anchors.bottomMargin: win.frame + 5
                    spacing: 8

                    Row {
                        id: header
                        width: parent.width
                        height: 36
                        spacing: 6
                        Text {
                            width: parent.width - filterBar.width - wipeButton.width - cancelButton.width - 18
                            height: parent.height
                            text: win.confirmWipe ? "Очистить незакреплённое?" : "История буфера обмена"
                            elide: Text.ElideRight
                            color: win.shade(win.confirmWipe ? "error" : "onSurface", "#e8e0ef")
                            font.family: "Rubik"; font.pixelSize: 14; font.weight: Font.Medium
                            verticalAlignment: Text.AlignVCenter
                            Behavior on color { ColorAnimation { duration: 180 } }
                        }
                        Item {
                            id: filterBar
                            width: 114; height: parent.height
                            Rectangle {
                                x: win.filterIndex * 38 + 2
                                y: 2; width: 34; height: 32; radius: 16
                                color: win.layerShade("secondaryContainer", "#514360", 1)
                                Behavior on x { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                            }
                            Row {
                                anchors.fill: parent
                                Repeater {
                                    model: [{key:"all", title:"history"}, {key:"text", title:"notes"}, {key:"image", title:"image"}]
                                    delegate: Item {
                                        id: filterItem
                                        required property var modelData
                                        width: 38; height: 36
                                        Rectangle {
                                            anchors.centerIn: parent; width: 34; height: 32; radius: 16
                                            color: win.shade("onSurface", "#e8e0ef")
                                            opacity: filterMouse.pressed ? 0.20 : filterMouse.containsMouse && win.filter !== filterItem.modelData.key ? 0.08 : 0
                                            Behavior on opacity { NumberAnimation { duration: filterMouse.pressed ? 45 : 140 } }
                                        }
                                        Text {
                                            anchors.centerIn: parent; text: filterItem.modelData.title
                                            color: win.shade(win.filter === filterItem.modelData.key ? "onSecondaryContainer" : "onSurface", "#e8e0ef")
                                            font.family: "Material Symbols Rounded"; font.pixelSize: 20
                                            Behavior on color { ColorAnimation { duration: 180 } }
                                        }
                                        MouseArea { id: filterMouse; anchors.fill: parent; hoverEnabled: true; onClicked: win.switchFilter(filterItem.modelData.key) }
                                    }
                                }
                            }
                        }
                        Rectangle {
                            id: cancelButton
                            width: win.confirmWipe ? 34 : 0; height: 34; radius: 17
                            clip: true
                            opacity: win.confirmWipe ? 1 : 0
                            enabled: win.confirmWipe
                            color: cancelMouse.containsMouse ? win.layerShade("surfaceContainerHighest", "#453e4c", 1) : "transparent"
                            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: 140 } }
                            Text { anchors.centerIn: parent; text: "close"; color: win.shade("onSurface", "#e8e0ef"); font.family: "Material Symbols Rounded"; font.pixelSize: 20 }
                            MouseArea { id: cancelMouse; anchors.fill: parent; hoverEnabled: true; onClicked: { win.confirmWipe = false; search.forceActiveFocus(); } }
                        }
                        Rectangle {
                            id: wipeButton
                            width: 36; height: 34; radius: 17
                            enabled: win.unpinnedCount > 0 && !win.busy
                            opacity: enabled ? 1 : 0.35
                            color: win.confirmWipe ? win.shade("errorContainer", "#633b43") : wipeMouse.containsMouse ? win.layerShade("surfaceContainerHighest", "#453e4c", 1) : "transparent"
                            scale: wipeMouse.pressed ? 0.88 : 1
                            Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 180 } }
                            Behavior on opacity { NumberAnimation { duration: 180 } }
                            Text {
                                anchors.centerIn: parent
                                text: win.confirmWipe ? "delete_forever" : "delete_sweep"
                                color: win.shade(win.confirmWipe ? "onErrorContainer" : "onSurface", "#e8e0ef")
                                font.family: "Material Symbols Rounded"; font.pixelSize: 21
                                rotation: win.confirmWipe ? -10 : 0
                                Behavior on rotation { NumberAnimation { duration: 240; easing.type: Easing.OutBack } }
                                Behavior on color { ColorAnimation { duration: 180 } }
                            }
                            MouseArea { id: wipeMouse; anchors.fill: parent; hoverEnabled: true; onClicked: win.requestWipe() }
                        }
                    }
                    Item {
                        width: parent.width
                        height: Math.max(0, parent.height - header.height - footer.height - searchBox.height - parent.spacing * (footer.visible ? 3 : 2))
                        clip: true
                        Item {
                            id: pagesViewport
                            anchors.fill: parent
                            clip: true
                            transform: Translate { id: listShift }
                            Repeater {
                                id: filterPages
                                model: ["all", "text", "image"]
                                onItemAdded: (index, item) => { win.pageRevision += 1; }
                                delegate: Item {
                                    id: page
                                    required property string modelData
                                    property alias list: pageList
                                    readonly property bool activePage: win.filter === modelData
                                    readonly property bool leaving: win.transitioning && win.outgoingFilter === modelData
                                    readonly property bool shown: activePage || leaving
                                    width: pagesViewport.width
                                    height: pagesViewport.height
                                    visible: shown
                                    enabled: activePage && !win.closing
                                    x: !win.transitioning ? 0 : activePage ? win.filterDirection * width * (1 - win.filterProgress) : leaving ? -win.filterDirection * width * win.filterProgress : 0
                                    ListView {
                                        id: pageList
                                        width: parent.width
                                        height: parent.height
                                        interactive: !win.busy && page.activePage && !pinScrollPending
                                        model: ListModel { id: rowModel }
                                        readonly property var desiredRows: page.shown ? win.matching(page.modelData, win.entries, search.text) : []
                                        property bool modelReady: false
                                        property bool pinScrollPending: false
                                        // Keep the pointer in the stationary page's coordinate system,
                                        // not in the moving Flickable.contentItem. Hit-test real delegates
                                        // after each change of the visual content transform, even during rebound.
                                        property bool pointerTracking: true
                                        property bool pointerHit: true
                                        property point lastPointer: Qt.point(-1, -1)
                                        function useKeyboard() {
                                            pointerTracking = false;
                                            pointerHit = true;
                                        }
                                        function updatePointerSelection() {
                                            if (!page.activePage || win.closing || pinScrollPending || !pointerTracking || !listPointer.hovered) return;
                                            const pos = listPointer.point.position;
                                            if (pos.x < 0 || pos.x >= width || pos.y < 0 || pos.y >= height) {
                                                pointerHit = false;
                                                return;
                                            }
                                            const mapped = page.mapToItem(contentItem, pos.x, pos.y);
                                            const row = itemAt(mapped.x, mapped.y);
                                            // itemAt returns a visible delegate in real content coordinates;
                                            // verify the mapped point against its current visual rectangle.
                                            if (!row) { pointerHit = false; return; }
                                            const local = row.mapFromItem(page, pos.x, pos.y);
                                            const hit = local.x >= 0 && local.x < row.width && local.y >= 0 && local.y < row.height;
                                            const i = row.index;
                                            pointerHit = hit && i >= 0 && i < count;
                                            if (pointerHit && i !== currentIndex) currentIndex = i;
                                        }
                                        function queuePointerSelection() {
                                            if (pointerTracking && !pinScrollPending && page.activePage && !win.closing && listPointer.hovered)
                                                Qt.callLater(updatePointerSelection);
                                        }
                                        HoverHandler {
                                            id: listPointer
                                            parent: page
                                            enabled: page.activePage && !win.closing
                                            blocking: false
                                            onPointChanged: {
                                                const pos = point.position;
                                                if (hovered && (pos.x !== pageList.lastPointer.x || pos.y !== pageList.lastPointer.y)) {
                                                    pageList.lastPointer = pos;
                                                    pageList.pointerTracking = true;
                                                    pageList.updatePointerSelection();
                                                }
                                            }
                                            onHoveredChanged: {
                                                if (hovered) {
                                                    pageList.lastPointer = point.position;
                                                    if (!pageList.pinScrollPending) {
                                                        pageList.pointerTracking = true;
                                                        pageList.updatePointerSelection();
                                                    }
                                                } else {
                                                    // Retain the last selection when the pointer leaves the list.
                                                    pageList.pointerHit = true;
                                                    pageList.lastPointer = Qt.point(-1, -1);
                                                }
                                            }
                                        }
                                        function resumePointerScroll() {
                                            pointerTracking = true;
                                            queuePointerSelection();
                                        }
                                        onContentYChanged: queuePointerSelection()
                                        onOriginYChanged: queuePointerSelection()
                                        onVerticalOvershootChanged: queuePointerSelection()
                                        onMovingChanged: queuePointerSelection()
                                        onMovementStarted: {
                                            if (!resettingRebound && !pinScrollPending && listPointer.hovered) resumePointerScroll();
                                        }
                                        onMovementEnded: queuePointerSelection()
                                        Connections {
                                            target: pageList.contentItem
                                            function onYChanged() { pageList.queuePointerSelection(); }
                                        }
                                        Timer {
                                            id: unpinSettle
                                            interval: 340
                                            repeat: false
                                            onTriggered: {
                                                if (!page.activePage || !pageList.pinScrollPending) return;
                                                pageList.forceLayout();
                                                pageList.pinScrollPending = false;
                                                pageList.pointerTracking = true;
                                                pageList.queuePointerSelection();
                                            }
                                        }
                                        Component.onCompleted: { modelReady = true; syncRows(); }
                                        onDesiredRowsChanged: if (modelReady) syncRows()
                                        function syncRows() {
                                            const rows = desiredRows;
                                            const pending = win.pendingPin;
                                            let moved = false;
                                            
                                            if (pending && page.shown) {
                                                if (page.activePage) {
                                                    // Freeze hit-testing until the row model and its move transition agree.
                                                    pinScrollPending = true;
                                                    unpinSettle.stop();
                                                    pageList.cancelFlick();
                                                }
                                                const candidates = rows.filter(r => pending.pinned
                                                    ? !r.pinned && r.preview === pending.preview && r.mime === pending.mime
                                                    : r.pinned && r.sourceUid === pending.uid);
                                                if (candidates.length === 1) {
                                                    const next = candidates[0];
                                                    for (let j = 0; j < rowModel.count; ++j) {
                                                        if (rowModel.get(j).uid !== pending.uid) continue;
                                                        rowModel.set(j, next);
                                                        const dest = rows.findIndex(r => r.uid === next.uid);
                                                        if (dest >= 0 && dest < rowModel.count && dest !== j) rowModel.move(j, dest, 1);
                                                        moved = !pending.pinned && page.activePage;
                                                        break;
                                                    }
                                                }
                                            }
                                            const wanted = new Set(rows.map(r => r.uid));
                                            for (let j = rowModel.count - 1; j >= 0; --j)
                                                if (!wanted.has(rowModel.get(j).uid)) rowModel.remove(j);
                                            for (let i = 0; i < rows.length; ++i) {
                                                let j = i;
                                                while (j < rowModel.count && rowModel.get(j).uid !== rows[i].uid) ++j;
                                                if (j === rowModel.count) rowModel.insert(i, rows[i]);
                                                else if (j !== i) rowModel.move(j, i, 1);
                                                if (j !== rowModel.count) rowModel.set(i, rows[i]);
                                            }
                                            if (moved) {
                                                pageList.currentIndex = 0;
                                                pageList.useKeyboard();
                                                Qt.callLater(() => {
                                                    if (!page.activePage || win.closing || !pinScrollPending) {
                                                        pinScrollPending = false;
                                                        return;
                                                    }
                                                    // ListView batches model moves; resolve the new layout first.
                                                    pageList.forceLayout();
                                                    pinScroll.from = pageList.contentY;
                                                    pinScroll.to = pageList.originY;
                                                    pinScroll.restart();
                                                });
                                            } else if (pending && page.activePage) {
                                                // Unpinning also reorders rows, even though it doesn't scroll to the top.
                                                pageList.forceLayout();
                                                unpinSettle.restart();
                                            }
                                        }
                                        onPinScrollPendingChanged: if (!pinScrollPending) {
                                            if (pinScroll.running) pinScroll.stop();
                                            unpinSettle.stop();
                                            Qt.callLater(updatePointerSelection);
                                        }
                                        Connections {
                                            target: page
                                            function onActivePageChanged() {
                                                if (!page.activePage) pageList.pinScrollPending = false;
                                            }
                                        }
                                        NumberAnimation {
                                            id: pinScroll
                                            target: pageList; property: "contentY"
                                            duration: 340; easing.type: Easing.OutCubic
                                            onFinished: {
                                                if (page.activePage && !win.closing) {
                                                    // originY may shift again during the move transition.
                                                    // Resolve the real beginning, including the first row.
                                                    pageList.forceLayout();
                                                    pageList.positionViewAtBeginning();
                                                    pageList.currentIndex = pageList.count ? 0 : -1;
                                                    // Keep the new top row selected until real mouse movement/wheel input.
                                                    pageList.useKeyboard();
                                                }
                                                pageList.pinScrollPending = false;
                                            }
                                        }
                                        move: Transition { NumberAnimation { properties: "x,y"; duration: 340; easing.type: Easing.OutCubic } }
                                        moveDisplaced: Transition { NumberAnimation { properties: "x,y"; duration: 340; easing.type: Easing.OutCubic } }
                                        remove: Transition {
                                            ParallelAnimation {
                                                NumberAnimation { properties: "x"; to: -56; duration: 210; easing.type: Easing.InOutCubic }
                                                NumberAnimation { properties: "opacity"; to: 0; duration: 190; easing.type: Easing.InCubic }
                                            }
                                        }
                                        removeDisplaced: Transition { NumberAnimation { properties: "x,y"; duration: 280; easing.type: Easing.OutCubic } }
                                        onCountChanged: if (count > 0 && currentIndex < 0) currentIndex = 0
                                        clip: true
                                        spacing: 4
                                        // A uniform row height lets ListView find both bounds accurately.
                                        // Mixed rows retain a full 60px thumbnail with 4px breathing room.
                                        readonly property int rowHeight: page.modelData === "text" ? 50 : page.modelData === "image" ? 76 : 68
                                        readonly property real exactContentHeight: count > 0 ? count * rowHeight + (count - 1) * spacing : 0
                                        highlightFollowsCurrentItem: false
                                        highlight: Rectangle {
                                            width: pageList.width
                                            height: pageList.currentItem ? pageList.currentItem.height : 0
                                            y: pageList.currentItem ? pageList.currentItem.y : 0
                                            radius: 16
                                            color: win.layerShade("surfaceContainer", "#25212c", 1)
                                            // Keyboard selection retains the shared animated highlight.
                                            // Pointer selection is painted on the actual delegate below.
                                            opacity: pageList.pointerTracking ? 0 : 1
                                            Behavior on y {
                                                enabled: !pageList.pointerTracking && !pageList.moving && !pageList.pinScrollPending
                                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                            }
                                        }
                                        // Match the native launcher's scrolling physics.
                                        maximumFlickVelocity: 3000
                                        flickableDirection: Flickable.VerticalFlick
                                        boundsBehavior: Flickable.DragAndOvershootBounds
                                        boundsMovement: Flickable.FollowBoundsBehavior
                                        property bool resettingRebound: false
                                        rebound: Transition {
                                            onRunningChanged: {
                                                if (!running && !pageList.resettingRebound && !pageList.pinScrollPending && page.activePage && !win.busy) {
                                                    pageList.resettingRebound = true;
                                                    pageList.flick(0, 1);
                                                    pageList.flick(0, -1);
                                                    Qt.callLater(() => { pageList.cancelFlick(); pageList.queuePointerSelection(); });
                                                }
                                            }
                                            NumberAnimation {
                                                properties: "x,y"
                                                duration: Tokens.anim.durations.expressiveDefaultSpatial
                                                easing: Tokens.anim.expressiveDefaultSpatial
                                            }
                                        }
                                        Timer {
                                            running: pageList.resettingRebound
                                            interval: 10
                                            onTriggered: pageList.resettingRebound = false
                                        }
                                        delegate: Rectangle {
                                            id: entryRow
                                            required property string uid
                                            required property string preview
                                            required property string mime
                                            required property bool image
                                            required property bool pinned
                                            readonly property var modelData: ({uid: uid, preview: preview, mime: mime, image: image, pinned: pinned})
                                            required property int index
                                            width: pageList.width
                                            height: pageList.rowHeight
                                            radius: 16
                                            // During a flick/rebound the highlight travels with its own
                                            // delegate, never as a separate animated list item.
                                            color: pageList.pointerTracking && selected ? win.layerShade("surfaceContainer", "#25212c", 1) : "transparent"
                                            readonly property color ink: win.shade("onSurface", "#e8e0ef")
                                            readonly property bool selected: ListView.isCurrentItem && (!pageList.pointerTracking || pageList.pointerHit)
                                            MouseArea {
                                                anchors.fill: parent
                                                enabled: page.activePage && !win.closing
                                                hoverEnabled: true
                                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                onClicked: mouse => win.choose(entryRow.modelData, mouse.button !== Qt.RightButton)
                                                onWheel: wheel => { pageList.resumePointerScroll(); wheel.accepted = false; }
                                            }
                                            Item {
                                                id: glyph
                                                anchors.left: parent.left; anchors.leftMargin: 13
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: entryRow.modelData.image ? 96 : 22
                                                height: entryRow.modelData.image ? 60 : 24
                                                Rectangle {
                                                    anchors.fill: parent
                                                    visible: entryRow.modelData.image
                                                    radius: 8
                                                    color: win.layerShade("surfaceContainerHighest", "#453e4c", 1)
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: !entryRow.modelData.image || thumbnail.status !== Image.Ready
                                                    text: entryRow.modelData.image ? "image" : (/^https?:\/\//i.test(entryRow.modelData.preview) ? "link" : "content_paste")
                                                    color: win.shade("primary", "#d2bafa")
                                                    font.family: "Material Symbols Rounded"; font.pixelSize: 21
                                                }
                                                Image {
                                                    id: thumbnail
                                                    anchors.fill: parent
                                                    anchors.margins: 3
                                                    fillMode: Image.PreserveAspectFit
                                                    asynchronous: true
                                                    cache: false
                                                    sourceSize.width: 192
                                                    sourceSize.height: 120
                                                    visible: status === Image.Ready
                                                }
                                                readonly property string wantedKey: entryRow.image ? win.thumbEpoch + ":" + entryRow.uid : ""
                                                property string requestedKey: ""
                                                property bool thumbReady: false
                                                function updateThumb() {
                                                    if (!thumbReady || requestedKey === wantedKey) return;
                                                    win.releaseThumb(requestedKey);
                                                    requestedKey = wantedKey;
                                                    thumbnail.source = requestedKey ? win.requestThumb(requestedKey, entryRow.uid) : "";
                                                }
                                                onWantedKeyChanged: updateThumb()
                                                Component.onCompleted: { thumbReady = true; updateThumb(); }
                                                Connections {
                                                    target: win
                                                    function onThumbnailReady(key, uri) {
                                                        if (key === glyph.requestedKey) thumbnail.source = uri;
                                                    }
                                                }
                                                HoverHandler {
                                                    id: imageHover
                                                    enabled: entryRow.modelData.image && page.activePage && !win.busy
                                                    onHoveredChanged: {
                                                        if (hovered) hoverDelay.restart();
                                                        else {
                                                            hoverDelay.stop();
                                                            if (win.hoverOwner === entryRow.modelData.uid) win.hidePreview();
                                                        }
                                                    }
                                                }
                                                Timer {
                                                    id: hoverDelay
                                                    interval: 500
                                                    onTriggered: {
                                                        if (imageHover.hovered && !pageList.moving && thumbnail.status === Image.Ready && !win.closing) {
                                                            win.requestLarge(glyph.requestedKey, entryRow.uid, thumbnail.source.toString());
                                                        }
                                                    }
                                                }
                                                Component.onDestruction: {
                                                    win.releaseThumb(requestedKey);
                                                    if (win.hoverOwner === entryRow.uid) win.hidePreview();
                                                }

                                            }
                                            Text { anchors.left: glyph.right; anchors.leftMargin: 12; anchors.right: pinButton.left; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter; text: entryRow.modelData.image ? "Изображение" + (entryRow.modelData.preview.match(/\d+x\d+/) ? " · " + entryRow.modelData.preview.match(/\d+x\d+/)[0].replace("x", " × ") : "") : (entryRow.modelData.preview || "Пустая запись"); textFormat: Text.PlainText; elide: Text.ElideRight; color: entryRow.ink; font.family: "Rubik"; font.pixelSize: 14 }
                                            Rectangle {
                                                id: pinButton
                                                anchors.right: removeButton.left; anchors.rightMargin: 3; anchors.verticalCenter: parent.verticalCenter
                                                width: 31; height: 31; radius: width / 2
                                                opacity: entryRow.modelData.pinned || entryRow.selected || pinMouse.containsMouse ? 1 : 0
                                                Behavior on opacity { NumberAnimation { duration: 120 } }
                                                color: entryRow.modelData.pinned ? win.layerShade("secondaryContainer", "#514360", 1) : pinMouse.containsMouse ? win.layerShade("surfaceContainerHighest", "#453e4c", 1) : "transparent"
                                                Behavior on color { ColorAnimation { duration: 220 } }
                                                Item {
                                                    id: pinGlyph
                                                    anchors.centerIn: parent
                                                    width: 20; height: 20
                                                    rotation: entryRow.pinned ? 0 : 35
                                                    scale: pinMouse.pressed ? 0.82 : 1
                                                    Behavior on rotation { NumberAnimation { duration: 300; easing.type: Easing.OutBack; easing.overshoot: 0.8 } }
                                                    Behavior on scale { NumberAnimation { duration: pinMouse.pressed ? 55 : 150; easing.type: Easing.OutCubic } }
                                                    Shape {
                                                        anchors.fill: parent
                                                        ShapePath {
                                                            strokeWidth: 1.6
                                                            strokeColor: win.shade(entryRow.pinned ? "primary" : "onSurface", "#e8e0ef")
                                                            fillColor: entryRow.pinned ? strokeColor : "transparent"
                                                            joinStyle: ShapePath.RoundJoin
                                                            capStyle: ShapePath.RoundCap
                                                            startX: 6; startY: 3
                                                            PathLine { x: 14; y: 3 }
                                                            PathLine { x: 13; y: 9 }
                                                            PathLine { x: 16; y: 12 }
                                                            PathLine { x: 16; y: 13 }
                                                            PathLine { x: 4; y: 13 }
                                                            PathLine { x: 4; y: 12 }
                                                            PathLine { x: 7; y: 9 }
                                                            PathLine { x: 6; y: 3 }
                                                        }
                                                        ShapePath {
                                                            strokeWidth: 1.6; fillColor: "transparent"
                                                            strokeColor: win.shade(entryRow.pinned ? "primary" : "onSurface", "#e8e0ef")
                                                            capStyle: ShapePath.RoundCap
                                                            startX: 10; startY: 13
                                                            PathLine { x: 10; y: 17 }
                                                        }
                                                    }
                                                }
                                                MouseArea { id: pinMouse; anchors.fill: parent; hoverEnabled: true; onPressed: { pageList.cancelFlick(); pageList.pointerHit = true; pageList.currentIndex = entryRow.index; } onClicked: win.togglePin(entryRow.modelData); onWheel: wheel => { pageList.resumePointerScroll(); wheel.accepted = false; } }
                                            }
                                            Rectangle {
                                                id: removeButton
                                                anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                                                width: 31; height: 31; radius: 15
                                                opacity: !entryRow.modelData.pinned && (entryRow.selected || removeMouse.containsMouse) ? 1 : 0
                                                enabled: !entryRow.modelData.pinned
                                                Behavior on opacity { NumberAnimation { duration: 120 } }
                                                scale: removeMouse.pressed ? 0.86 : 1
                                                Behavior on scale { NumberAnimation { duration: removeMouse.pressed ? 50 : 130 } }
                                                color: removeMouse.containsMouse ? win.layerShade("surfaceContainerHighest", "#453e4c", 1) : "transparent"
                                                Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 19; color: entryRow.ink }
                                                MouseArea { id: removeMouse; anchors.fill: parent; hoverEnabled: true; onPressed: { pageList.cancelFlick(); pageList.pointerHit = true; pageList.currentIndex = entryRow.index; } onClicked: win.remove(entryRow.modelData); onWheel: wheel => { pageList.resumePointerScroll(); wheel.accepted = false; } }
                                            }
                                        }
                                    }
                                    // Independent scrollbar: the list may overshoot, the thumb may not.
                                    Item {
                                        id: scrollBar
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        anchors.right: parent.right
                                        width: Math.max(4, Tokens.padding.extraSmall)
                                        z: 2
                                        readonly property real maxOffset: Math.max(0, pageList.exactContentHeight - pageList.height)
                                        readonly property real offset: Math.max(0, Math.min(maxOffset, pageList.contentY - pageList.originY))
                                        readonly property real thumbHeight: Math.min(height, Math.max(height * 0.06, height * Math.min(1, pageList.height / Math.max(1, pageList.exactContentHeight))))
                                        readonly property real travel: Math.max(0, height - thumbHeight)
                                        readonly property real thumbY: maxOffset > 0 ? travel * offset / maxOffset : 0
                                        property bool recentlyMoved: false
                                        visible: maxOffset > 0 && height > 0
                                        function reveal() {
                                            recentlyMoved = true;
                                            if (pageList.moving || barMouse.pressed) scrollHide.stop();
                                            else scrollHide.restart();
                                        }
                                        function seek(pointerY) {
                                            if (travel <= 0 || maxOffset <= 0) return;
                                            const fraction = Math.max(0, Math.min(1, (pointerY - barMouse.grabOffset) / travel));
                                            pageList.contentY = pageList.originY + fraction * maxOffset;
                                        }
                                        Connections {
                                            target: pageList
                                            function onContentYChanged() { scrollBar.reveal(); }
                                            function onMovingChanged() { scrollBar.reveal(); if (pageList.moving) win.hidePreview(); }
                                        }
                                        Timer {
                                            id: scrollHide
                                            interval: 600
                                            onTriggered: scrollBar.recentlyMoved = false
                                        }
                                        Rectangle {
                                            y: scrollBar.thumbY
                                            width: Math.min(4, scrollBar.width)
                                            anchors.right: parent.right
                                            height: scrollBar.thumbHeight
                                            radius: width / 2
                                            color: win.shade("secondary", "#cbbbd5")
                                            opacity: barMouse.pressed ? 1 : barMouse.containsMouse ? 0.8 : (scrollBar.recentlyMoved || pageList.moving) ? 0.6 : 0
                                            Behavior on opacity {
                                                NumberAnimation {
                                                    duration: Tokens.anim.durations.expressiveDefaultEffects
                                                    easing: Tokens.anim.expressiveDefaultEffects
                                                }
                                            }
                                        }
                                        MouseArea {
                                            id: barMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            preventStealing: true
                                            acceptedButtons: Qt.LeftButton
                                            enabled: page.activePage && !win.busy && !pageList.pinScrollPending
                                            property real grabOffset: 0
                                            onPressed: mouse => {
                                                pageList.cancelFlick();
                                                grabOffset = mouse.y >= scrollBar.thumbY && mouse.y <= scrollBar.thumbY + scrollBar.thumbHeight
                                                    ? mouse.y - scrollBar.thumbY : scrollBar.thumbHeight / 2;
                                                scrollBar.seek(mouse.y);
                                                scrollBar.reveal();
                                            }
                                            onPositionChanged: mouse => { if (pressed) scrollBar.seek(mouse.y); }
                                            onReleased: scrollBar.reveal()
                                            onCanceled: scrollBar.reveal()
                                            onWheel: wheel => { pageList.resumePointerScroll(); wheel.accepted = false; }
                                        }
                                    }
                                    Column {
                                        anchors.centerIn: parent
                                        spacing: 10
                                        visible: pageList.count === 0
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: win.entries.length === 0 ? "inventory_2" : page.modelData === "image" ? "hide_image" : "search_off"
                                            font.family: "Material Symbols Rounded"; font.pixelSize: 42
                                            color: win.shade("primary", "#d2bafa")
                                        }
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: win.entries.length === 0 ? "История пуста" : search.text ? "Ничего не найдено" : page.modelData === "image" ? "Нет изображений" : "Нет записей"
                                            color: win.shade("onSurfaceVariant", "#bdb4c5"); font.family: "Rubik"; font.pixelSize: 14
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Text {
                        id: footer
                        width: parent.width; height: win.status ? 19 : 0
                        visible: !!win.status
                        text: win.status
                        color: win.shade("onSurfaceVariant", "#bdb4c5"); font.family: "Rubik"; font.pixelSize: 11
                        verticalAlignment: Text.AlignVCenter
                    }
                    Rectangle {
                        id: searchBox
                        width: parent.width; height: 48; radius: height / 2
                        color: win.layerShade("surfaceContainer", "#25212c", 1)
                        Text { id: searchIcon; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: "search"; font.family: "Material Symbols Rounded"; font.pixelSize: 22; color: win.shade("onSurfaceVariant", "#bdb4c5") }
                        TextInput {
                            id: search
                            anchors.left: searchIcon.right; anchors.leftMargin: 10; anchors.right: clearSearch.left; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                            height: parent.height; verticalAlignment: TextInput.AlignVCenter; clip: true
                            color: win.shade("onSurface", "#e8e0ef"); selectionColor: win.shade("primary", "#d2bafa"); selectedTextColor: win.shade("onPrimary", "#302148")
                            font.family: "Rubik"; font.pixelSize: 15; focus: true
                            readOnly: win.pendingPin !== null
                            Text { anchors.fill: parent; visible: !search.text; text: "Поиск по истории..."; color: win.shade("onSurfaceVariant", "#bdb4c5"); font: search.font; verticalAlignment: Text.AlignVCenter }
                            onTextChanged: if (win.results) { win.hidePreview(); win.results.pinScrollPending = false; win.results.useKeyboard(); win.results.currentIndex = win.matches.length ? 0 : -1; win.results.positionViewAtBeginning(); }
                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Escape) { if (win.confirmWipe) win.confirmWipe = false; else win.dismiss(); }
                                else if (event.key === Qt.Key_Up) { if (win.results && !win.busy && !win.results.pinScrollPending && win.results.count) { win.results.useKeyboard(); win.results.currentIndex = Math.max(0, win.results.currentIndex - 1); win.results.positionViewAtIndex(win.results.currentIndex, ListView.Contain); } }
                                else if (event.key === Qt.Key_Down) { if (win.results && !win.busy && !win.results.pinScrollPending && win.results.count) { win.results.useKeyboard(); win.results.currentIndex = Math.min(win.results.count - 1, win.results.currentIndex + 1); win.results.positionViewAtIndex(win.results.currentIndex, ListView.Contain); } }
                                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { if (win.confirmWipe) win.requestWipe(); else if (win.results) win.choose(win.matches[win.results.currentIndex], !(event.modifiers & Qt.ShiftModifier)); }
                                else return;
                                event.accepted = true;
                            }
                        }
                        Rectangle {
                            id: clearSearch
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: 32; height: 32; radius: 16
                            opacity: search.text.length ? 1 : 0
                            enabled: search.text.length > 0
                            color: clearMouse.containsMouse ? win.layerShade("surfaceContainerHighest", "#453e4c", 1) : "transparent"
                            Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 20; color: win.shade("onSurfaceVariant", "#bdb4c5") }
                            MouseArea { id: clearMouse; anchors.fill: parent; hoverEnabled: true; onClicked: { search.clear(); search.forceActiveFocus(); } }
                        }
                    }
                }
                Rectangle {
                    id: enlargedPreview
                    z: 20
                    anchors.right: parent.right; anchors.rightMargin: win.corner + 22
                    anchors.top: parent.top; anchors.topMargin: 58
                    width: Math.min(290, body.width * 0.48)
                    height: Math.min(205, body.height - 125)
                    radius: 16
                    color: win.shade("surfaceContainerHighest", "#453e4c")
                    border.width: 1; border.color: win.shade("outlineVariant", "#655c70")
                    visible: opacity > 0
                    opacity: win.hoverSource && !win.closing ? 1 : 0
                    scale: opacity > 0 ? 1 : 0.96
                    Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    Image {
                        anchors.fill: parent; anchors.margins: 8
                        source: win.hoverSource
                        asynchronous: true; cache: false
                        fillMode: Image.PreserveAspectFit
                        sourceSize.width: 600; sourceSize.height: 420
                    }
                }
            }
        }
    }
}
