#!/bin/sh
# tools/icons.sh - make all icons of kindle-devkit with tools/make-icon.py:
# the app tile and app.png from tools/icons/kindle-devkit.svg, and one tile
# per quick action from tools/icons/qa-*.svg with the app symbol as badge,
# and the app tile with each update badge (package/scriptlets/badges/
# STATE.icon, one "# Icon:" line each, see "Updates" in docs/appkit.md).
# The "# Icon:" lines of package/scriptlets/ are written in place.
#
#   sh tools/icons.sh [OUT_DIR]
#
# With OUT_DIR the scriptlets and app.png are written there instead (the
# test compares them with the committed files).

set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-}
ICONS=$REPO/tools/icons
MI="python3 -I $REPO/tools/make-icon.py"
SCR=$REPO/package/scriptlets
APP_PNG=$REPO/package/app/waf/icons/app.png
BADGES=$SCR/badges
if [ -n "$OUT" ]; then
    mkdir -p "$OUT/badges"
    cp "$SCR"/kdev-*.sh "$OUT/"
    SCR=$OUT
    APP_PNG=$OUT/app.png
    BADGES=$OUT/badges
fi
mkdir -p "$BADGES"

$MI --symbol "$ICONS/kindle-devkit.svg" --name "Devkit" --scriptlet "$SCR/kdev-app.sh" --square "$APP_PNG"
for st in available running failed updated attention; do
    $MI --symbol "$ICONS/kindle-devkit.svg" --name "Devkit" --status "$st" --icon-line "$BADGES/$st.icon"
done
# Quick actions: NAME SYMBOL LABEL (the label is short, the library list
# shows the full name of the entry).
while read -r q sym label; do
    $MI --symbol "$ICONS/$sym.svg" --name "$label" --badge "$ICONS/kindle-devkit.svg" --scriptlet "$SCR/kdev-$q.sh"
done <<'LIST'
awake-1h qa-awake 1 h
awake-4h qa-awake 4 h
awake-inf qa-awake always
awake-off qa-sleep off
refresh qa-refresh Refresh
ui-restart qa-ui-restart Restart UI
LIST
