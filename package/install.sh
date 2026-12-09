#!/bin/sh
# install.sh - KPM install hook. Copies the scriptlets. Always ends with 0,
# because KPM deletes the package if this hook fails.
PKG_DIR=$(cd "$(dirname "$0")" && pwd)
mkdir -p /mnt/us/documents
cp -f "$PKG_DIR"/scriptlets/kdev-*.sh /mnt/us/documents/ 2>/dev/null
echo "kindle-devkit installed. Library: Dev: keep awake on / off."
exit 0
