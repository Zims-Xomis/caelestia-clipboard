import QtQuick
import Caelestia.Config

// Independent scrollbar stays within the list bounds.
Item {
    id: scrollBar
    required property var panel
    required property var listView
    required property bool pageActive
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    anchors.right: parent.right
    width: Math.max(4, Tokens.padding.extraSmall)
    z: 2
    readonly property real maxOffset: Math.max(0, listView.exactContentHeight - listView.height)
    readonly property real offset: Math.max(0, Math.min(maxOffset, listView.contentY - listView.originY))
    readonly property real thumbHeight: Math.min(height, Math.max(height * 0.06, height * Math.min(1, listView.height / Math.max(1, listView.exactContentHeight))))
    readonly property real travel: Math.max(0, height - thumbHeight)
    readonly property real thumbY: maxOffset > 0 ? travel * offset / maxOffset : 0
    property bool recentlyMoved: false
    visible: maxOffset > 0 && height > 0
    function reveal() {
        recentlyMoved = true;
        if (listView.moving || barMouse.pressed) scrollHide.stop();
        else scrollHide.restart();
    }
    function seek(pointerY) {
        if (travel <= 0 || maxOffset <= 0) return;
        const fraction = Math.max(0, Math.min(1, (pointerY - barMouse.grabOffset) / travel));
        listView.contentY = listView.originY + fraction * maxOffset;
    }
    Connections {
        target: listView
        function onContentYChanged() { scrollBar.reveal(); }
        function onMovingChanged() { scrollBar.reveal(); if (listView.moving) panel.hidePreview(); }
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
        color: panel.shade("secondary", "#cbbbd5")
        opacity: barMouse.pressed ? 1 : barMouse.containsMouse ? 0.8 : (scrollBar.recentlyMoved || listView.moving) ? 0.6 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: panel.ms(Tokens.anim.durations.expressiveDefaultEffects)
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
        enabled: pageActive && !panel.busy && !listView.pinScrollPending
        property real grabOffset: 0
        onPressed: mouse => {
            listView.cancelFlick();
            grabOffset = mouse.y >= scrollBar.thumbY && mouse.y <= scrollBar.thumbY + scrollBar.thumbHeight
                ? mouse.y - scrollBar.thumbY : scrollBar.thumbHeight / 2;
            scrollBar.seek(mouse.y);
            scrollBar.reveal();
        }
        onPositionChanged: mouse => { if (pressed) scrollBar.seek(mouse.y); }
        onReleased: scrollBar.reveal()
        onCanceled: scrollBar.reveal()
        onWheel: wheel => { listView.resumePointerScroll(); wheel.accepted = false; }
    }
}
