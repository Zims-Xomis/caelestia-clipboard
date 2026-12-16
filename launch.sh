#!/bin/sh
# One foreground instance; each subsequent invocation reverses its panel animation.
set -eu
umask 077
config_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
: "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not set}"
lock="$XDG_RUNTIME_DIR/caelestia-clipboard.lock"
# -o prevents the launched app (and any clipboard helper) inheriting the lock.
launch() { flock -n -E 75 -o "$lock" qs -n -p "$config_dir/shell.qml"; }
if launch; then exit 0; else status=$?; fi
[ "$status" -eq 75 ] || exit "$status"
# During startup the IPC target may not exist yet. During shutdown it may
# disappear before the lock is released. Retry IPC and, if the lock is now
# free, start a fresh instance instead of dropping a key press.
for attempt in 1 2 3 4 5 6 7 8; do
    if qs ipc -p "$config_dir/shell.qml" call customClipboard togglePanel >/dev/null 2>&1; then
        exit 0
    fi
    if launch; then exit 0; else status=$?; fi
    [ "$status" -eq 75 ] || exit "$status"
    sleep 0.035
done
exit 0
