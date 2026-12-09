#!/bin/sh
# uninstall.sh - KPM uninstall hook. Ends the awake mode and removes the
# scriptlets (not on upgrade). Always ends with 0.
PKG_DIR=$(cd "$(dirname "$0")" && pwd)
sh "$PKG_DIR/launch.sh" awake-off >/dev/null 2>&1
if [ "${1:-}" != upgrade ]; then
    for f in "$PKG_DIR"/scriptlets/kdev-*.sh; do
        n=${f##*/}
        rm -f "/mnt/us/documents/$n"
        rm -rf "/mnt/us/documents/$n.sdr"
    done
fi
exit 0
