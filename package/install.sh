#!/bin/sh
# install.sh - KPM install hook of kindle-devkit.
#
# KPM runs this file in the package folder after unpacking, with the
# argument "upgrade" on an upgrade. A non-zero exit makes KPM run
# uninstall.sh and delete the package, so this script always ends with 0.

PKG_DIR=${PKG_DIR:-$(cd "$(dirname "$0")" && pwd)}
# shellcheck source=package/lib.sh
. "$PKG_DIR/lib.sh"

log "install ${1:-new}"
install_settings
install_scriptlets kdev-
register_waf || log "could not register the app"
rescan_library
# An upgrade paused a running keep-awake mode (see uninstall.sh).
sh "$PKG_DIR/launch.sh" awake-resume >/dev/null 2>&1
msg installed
exit 0
