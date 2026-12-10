#!/bin/sh
# tools/icons.sh - make all icons of kindle-devkit with tools/make-icon.py:
# the app tile and app.png from tools/icons/kindle-devkit.svg, and one tile
# per quick action from tools/icons/qa-*.svg with the app symbol as badge.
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
if [ -n "$OUT" ]; then
    mkdir -p "$OUT"
    cp "$SCR"/kdev-*.sh "$OUT/"
    SCR=$OUT
    APP_PNG=$OUT/app.png
fi

$MI --symbol "$ICONS/kindle-devkit.svg" --name "Devkit" --scriptlet "$SCR/kdev-app.sh" --square "$APP_PNG"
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
