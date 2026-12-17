#!/bin/sh
# Install a local checkout; never modify Hyprland bindings or clipboard data.
set -eu
umask 077
src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
dest="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/clipboard"
missing=""
for cmd in qs hyprctl python3 cliphist wl-copy wtype flock bash; do
    command -v "$cmd" >/dev/null 2>&1 || missing="$missing $cmd"
done
if [ -n "$missing" ]; then
    printf 'Missing commands:%s\n' "$missing" >&2
    exit 1
fi
if ! python3 -c 'from PIL import Image' >/dev/null 2>&1; then
    printf '%s\n' 'Python Pillow is required (python-pillow on Arch/CachyOS).' >&2
    exit 1
fi
for file in shell.qml clipboard_helper.py launch.sh ClipboardUtils.js ClipboardScrollBar.qml; do
    [ -f "$src/$file" ] || { printf 'Missing source file: %s\n' "$file" >&2; exit 1; }
done
[ -f "$src/settings.example.json" ] || { printf "%s\n" "Missing settings.example.json" >&2; exit 1; }
python3 -m json.tool "$src/settings.example.json" >/dev/null
# Use the same lock as launch.sh to avoid mixing old and new modules
# while the panel is running. On non-Wayland test systems this is optional.
if [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    exec 9>"$XDG_RUNTIME_DIR/caelestia-clipboard.lock"
    if ! flock -n 9; then
        printf '%s\n' 'Close the clipboard panel before installing or updating.' >&2
        exit 1
    fi
fi
mkdir -p "$(dirname -- "$dest")"
if [ -d "$dest" ]; then
    if [ "$(CDPATH= cd -- "$dest" && pwd)" = "$src" ]; then
        printf '%s\n' 'Already installed in this directory; use a separate checkout to update.' >&2
        exit 1
    fi
    backup=$(mktemp -d "$dest.backup.XXXXXX")
    cp -pR "$dest/." "$backup/"
    printf 'Backup: %s\n' "$backup"
fi
mkdir -p "$dest"
stage=$(mktemp -d "$dest/.install.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM
for file in shell.qml clipboard_helper.py launch.sh ClipboardUtils.js ClipboardScrollBar.qml; do
    cp "$src/$file" "$stage/$file"
done
# Install dependencies before the entry point; preserve the user's settings.
for file in clipboard_helper.py launch.sh ClipboardUtils.js ClipboardScrollBar.qml shell.qml; do
    mv -f -- "$stage/$file" "$dest/$file"
done
if [ ! -e "$dest/settings.json" ]; then
    cp "$src/settings.example.json" "$dest/settings.json"
fi
printf 'Installed: %s\n' "$dest"
printf 'Binding command: sh %s/launch.sh\n' "$dest"
printf '%s\n' 'Close and reopen the clipboard panel. Existing pins and history are untouched.'
