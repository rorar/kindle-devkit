#!/bin/sh
# tools/build.sh - build the KPM package and a KPM repository.
#
# Output in dist/:
#   kindle-devkit_<version>.kpkg   gzip tar of package/ with LICENSE, NOTICE.md
#                                  and THIRD_PARTY.md, owner 0/0
#   repo/                          the KPM repository, ready to upload as the
#                                  assets of a GitHub release (see "Releases" in docs/appkit.md):
#     manifest.v2.json             KPM repository with a relative URL
#     kindle-devkit_<version>.kpkg
#     changes-<version>.txt        the CHANGELOG section of the version as
#                                  plain text ("What is new" in the app)
#     SHA256SUMS                   SHA-256 of the three files above
#
# The archive is packed with numeric owner 0/0, so no user name of the build
# machine ends up in it.

set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
DIST=${DIST:-$REPO/dist}
PKG=$REPO/package

VERSION=$(python3 -I -c 'import json,sys; print(".".join(str(x) for x in json.load(open(sys.argv[1]))["version"]))' "$PKG/manifest.json")
NAME=kindle-devkit_$VERSION.kpkg

rm -rf "$DIST"
mkdir -p "$DIST/repo"

# Stage: package/ plus the legal files of the repository, so they ship with
# the package.
STAGE=$DIST/stage
mkdir -p "$STAGE"
cp -R "$PKG/." "$STAGE/"
cp "$REPO/LICENSE" "$REPO/NOTICE.md" "$REPO/THIRD_PARTY.md" "$STAGE/"

# Pack. The file list is sorted and the times are fixed, so two builds of
# the same tree give the same archive. Member names have no leading "./"
# ("manifest.json", not "./manifest.json"): KPM 0.2.2, which jb.sh 2.2.1
# installs, refuses "./manifest.json" ("Could not load manifest ... (8)");
# KPM 0.2.3 and later accept both.
(cd "$STAGE" && find . -mindepth 1 | sed 's,^\./,,' | LC_ALL=C sort |
    tar --no-recursion --owner=0 --group=0 --numeric-owner \
        --mtime='2026-01-01 00:00:00Z' --mode='u+rwX,go+rX,go-w' \
        -T - -cf -) | gzip -n -9 >"$DIST/$NAME"
rm -rf "$STAGE"

# Check the archive: owner 0/0 only, no member name with "./" or "/" in
# front, and the hooks and app files are present.
if tar -tvzf "$DIST/$NAME" | awk '{print $2}' | grep -qv '^0/0$'; then
    echo "error: archive has an owner other than 0/0" >&2
    exit 1
fi
if tar -tzf "$DIST/$NAME" | grep -q '^\.\{0,1\}/'; then
    echo "error: archive has member names that start with ./ or /" >&2
    exit 1
fi
for f in manifest.json install.sh uninstall.sh launch.sh lib.sh settings.default \
    appkit/appkit.sh appkit/server.sh appkit/web/appkit.js appkit/web/appkit.css \
    dialogs.sh capture.sh corecatch.sh app/api.sh app/waf/index.html app/waf/app.js app/waf/config.xml \
    app/waf/icons/app.png i18n/en.txt i18n/de.txt scriptlets/kdev-app.sh \
    appkit/update.sh appkit/updater.sh scriptlets/badges/available.icon scriptlets/badges/running.icon \
    scriptlets/badges/failed.icon scriptlets/badges/updated.icon \
    appkit/i18n/en.txt appkit/i18n/de.txt appkit/web/icons/edit.svg appkit/web/icons/reset.svg appkit/web/icons/folder-new.svg appkit/web/icons/folder.svg appkit/web/icons/up.svg \
    LICENSE NOTICE.md THIRD_PARTY.md; do
    tar -tzf "$DIST/$NAME" | grep -qx "$f" || { echo "error: $f missing" >&2; exit 1; }
done

cp "$DIST/$NAME" "$DIST/repo/$NAME"

# Repository manifest, format of KPM manifest_version 2.
python3 -I - "$PKG/manifest.json" "$NAME" "$DIST/repo/manifest.v2.json" <<'EOF'
import json, sys
pkg = json.load(open(sys.argv[1]))
repo = {
    "manifest_version": 2,
    "id": "kindle-devkit-repo",
    "name": "kindle-devkit",
    "description": "Repository for the kindle-devkit package",
    "packages": {
        pkg["id"]: {
            "name": pkg["name"],
            "author": pkg["author"],
            "description": pkg["description"],
            "artifacts": [{
                "url": sys.argv[2],
                "version": pkg["version"],
                "dependencies": pkg.get("dependencies", []),
                "supported_platforms": pkg["supported_platforms"],
            }],
        }
    },
}
json.dump(repo, open(sys.argv[3], "w"), indent=2)
EOF

# What is new: the section "## [VERSION]" of CHANGELOG.md as plain text
# (no Markdown marks, links as their words), at most 4000 bytes. The app
# shows it with "Update available".
python3 -I - "$REPO/CHANGELOG.md" "$VERSION" "$DIST/repo/changes-$VERSION.txt" <<'EOF'
import re, sys
out, on = [], False
for line in open(sys.argv[1], encoding="utf-8").read().split("\n"):
    if line.startswith("## "):
        if on:
            break
        on = line.startswith("## [" + sys.argv[2] + "]")
        continue
    if on:
        line = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", line)
        line = re.sub(r"^#+ ", "", line.replace("**", "").replace("`", ""))
        out.append(line)
body = "\n".join(out).strip()
data = ((body or "Version " + sys.argv[2]) + "\n").encode("utf-8")
if len(data) > 4000:
    data = data[:3990].rsplit(b"\n", 1)[0] + b"\n...\n"
open(sys.argv[3], "wb").write(data)
EOF
(cd "$DIST/repo" && sha256sum manifest.v2.json "$NAME" "changes-$VERSION.txt" >SHA256SUMS)

echo "built $DIST/$NAME"
echo "release files in $DIST/repo: manifest.v2.json $NAME changes-$VERSION.txt SHA256SUMS"
tar -tvzf "$DIST/$NAME" | awk '{print $2, $6}'
