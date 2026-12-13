#!/bin/sh
# uninstall.sh - KPM uninstall hook of kindle-devkit.
#
# "uninstall.sh upgrade": KPM replaces the package. A running keep-awake
# mode only pauses; install.sh resumes it with the same deadline. The
# autostart job (remember=on) and state.txt stay.
# "uninstall.sh": the package is removed. The mode ends; scriptlets, the
# app, the autostart job /etc/upstart/kindle-devkit.conf and state.txt go.
# The settings in /mnt/us/kindle-devkit stay.
#
# KPM stops the removal if this script fails, so it always ends with 0.

PKG_DIR=${PKG_DIR:-$(cd "$(dirname "$0")" && pwd)}
# shellcheck source=package/lib.sh
. "$PKG_DIR/lib.sh"

log "uninstall ${1:-full}"
stop_app_server
stop_dialog_watcher
# The handler is a file of the package: put core_pattern back first
# (install.sh sets it again after an upgrade if crash_capture=on).
capture_restore

if [ "${1:-}" = upgrade ]; then
    sh "$PKG_DIR/launch.sh" awake-pause >/dev/null 2>&1
    exit 0
fi

sh "$PKG_DIR/launch.sh" awake-off >/dev/null 2>&1
ak_remove_upstart_job || log "uninstall: could not remove the autostart job"
rm -f "$STATE_FILE"
remove_scriptlets kdev-
for _lg in $LEGACY_SCRIPTLETS; do
    rm -f "$DOCS_DIR/$_lg"
    rm -rf "$DOCS_DIR/$_lg.sdr"
done
rescan_library
unregister_waf
msg removed
exit 0
