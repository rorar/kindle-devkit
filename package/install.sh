#!/bin/sh
# install.sh - KPM install hook of kindle-devkit.
#
# KPM runs this file in the package folder after unpacking, with the
# argument "upgrade" on an upgrade. A non-zero exit makes KPM run
# uninstall.sh and delete the package, so this script always ends with 0.
#
# Quick actions: a new install has none in the library (quick_actions=off
# in settings.default), only the app entry. A settings file of 0.4.0 or
# older has no quick_actions line; those versions always put "keep awake
# on (4 h)" and "keep awake off" into the library, so the upgrade keeps
# exactly these two (quick_actions=awake-4h,awake-off).

PKG_DIR=${PKG_DIR:-$(cd "$(dirname "$0")" && pwd)}
# shellcheck source=package/lib.sh
. "$PKG_DIR/lib.sh"

log "install ${1:-new}"
if [ -f "$AK_SETTINGS_FILE" ] && [ -z "$(setting quick_actions "")" ]; then
    set_setting quick_actions awake-4h,awake-off && log "install: quick actions of 0.4.0 kept"
fi
install_settings
quick_install
register_waf || log "could not register the app"
# The library tile shows the update state (app kit 3); a self-update that
# runs keeps its "running" tile.
ak_update_after_install
rescan_library
# The autostart job follows the setting remember (an upgrade keeps it, and
# a job of an older text is written new).
remember_apply || log "install: could not write the autostart job"
# The dialog watcher of the old version stopped in uninstall.sh upgrade;
# it starts again from the new files if the setting is on.
dialogs_apply
# Crash capture (uninstall.sh restored core_pattern for the upgrade).
capture_apply || log "install: could not set the crash capture"
# An upgrade paused a running keep-awake mode (see uninstall.sh).
sh "$PKG_DIR/launch.sh" awake-resume >/dev/null 2>&1
msg installed
exit 0
