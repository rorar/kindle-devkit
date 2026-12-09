#!/bin/sh
# uninstall.sh - KPM uninstall hook of kindle-devkit.
#
# "uninstall.sh upgrade": KPM replaces the package. A running keep-awake
# mode only pauses; install.sh resumes it with the same deadline.
# "uninstall.sh": the package is removed. The mode ends; scriptlets and the
# app go. The settings in /mnt/us/kindle-devkit stay.
#
# KPM stops the removal if this script fails, so it always ends with 0.

PKG_DIR=${PKG_DIR:-$(cd "$(dirname "$0")" && pwd)}
# shellcheck source=package/lib.sh
. "$PKG_DIR/lib.sh"

log "uninstall ${1:-full}"
stop_app_server

if [ "${1:-}" = upgrade ]; then
    sh "$PKG_DIR/launch.sh" awake-pause >/dev/null 2>&1
    exit 0
fi

sh "$PKG_DIR/launch.sh" awake-off >/dev/null 2>&1
remove_scriptlets kdev-
rescan_library
unregister_waf
msg removed
exit 0
