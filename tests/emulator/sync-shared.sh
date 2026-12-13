#!/bin/sh
# tests/emulator/sync-shared.sh - keep the emulator files that kindle-tailscale
# and kindle-devkit share identical.
#
#   sh tests/emulator/sync-shared.sh --check            files match shared.sha256
#   sh tests/emulator/sync-shared.sh --compare OTHER    this checkout and OTHER (the
#                                                       other repository) agree
#   sh tests/emulator/sync-shared.sh --from OTHER [COMMIT]  copy them from COMMIT
#                                                       (default HEAD) of OTHER
#   sh tests/emulator/sync-shared.sh --stamp            write shared.sha256 from the
#                                                       files here (after a change)
#
# Shared: every file of tests/emulator/ except run.sh and README.md (each
# repository has its own scenarios and their description). shared.sha256
# lists one SHA-256 per shared file; it is the same in both repositories.
# selftest.py fails when a file differs from it, so a change made in one
# repository only shows. After a change here: --stamp, commit, then in the
# other checkout: sync-shared.sh --from THIS_CHECKOUT, commit.
#
# --from reads the commit with git archive, not the working tree.

set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
LIST=$HERE/shared.sha256
OWN="run.sh README.md shared.sha256"

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# files DIR: the shared files below DIR (tests/emulator of a checkout), sorted.
files() {
    (cd "$1" && find . -type f ! -name '*.pyc' ! -path '*/__pycache__/*' | sed 's|^\./||' | LC_ALL=C sort) |
        while read -r f; do
            case " $OWN " in *" $f "*) continue ;; esac
            echo "$f"
        done
}

# listing DIR: "SHA256  PATH" for every shared file.
listing() {
    files "$1" | while read -r f; do printf '%s  %s\n' "$(sha256 "$1/$f")" "$f"; done
}

case "${1:-}" in
    --check)
        [ -f "$LIST" ] || { echo "sync-shared: $LIST missing" >&2; exit 1; }
        if [ "$(grep -v '^#' "$LIST")" = "$(listing "$HERE")" ]; then
            echo "sync-shared: shared emulator files match shared.sha256"
            exit 0
        fi
        echo "sync-shared: shared emulator files differ from shared.sha256 (changed in this repository only?):" >&2
        listing "$HERE" | diff "$LIST" - 2>/dev/null | grep '^[<>]' | grep -v '^< #' >&2 || true
        exit 1
        ;;
    --compare)
        OTHER=$(cd "${2:?usage: sync-shared.sh --compare OTHER_CHECKOUT}" && pwd)/tests/emulator
        [ -d "$OTHER" ] || { echo "sync-shared: $OTHER missing" >&2; exit 2; }
        if [ "$(listing "$HERE")" = "$(listing "$OTHER")" ]; then
            echo "sync-shared: both checkouts have the same shared emulator files"
            exit 0
        fi
        echo "sync-shared: the shared emulator files differ (< here, > $OTHER):" >&2
        TMP=$(mktemp)
        trap 'rm -f "$TMP"' EXIT
        listing "$OTHER" >"$TMP"
        listing "$HERE" | diff - "$TMP" | grep '^[<>]' >&2 || true
        exit 1
        ;;
    --stamp)
        {
            echo "# Emulator files shared by kindle-tailscale and kindle-devkit (tests/emulator/sync-shared.sh)."
            listing "$HERE"
        } >"$LIST"
        echo "sync-shared: wrote $LIST; copy to the other repository with sync-shared.sh --from"
        ;;
    --from)
        SRC=${2:?usage: sync-shared.sh --from OTHER_CHECKOUT [COMMIT]}
        COMMIT=$(git -C "$SRC" rev-parse --verify "${3:-HEAD}^{commit}")
        TMP=$(mktemp -d)
        trap 'rm -rf "$TMP"' EXIT
        git -C "$SRC" archive "$COMMIT" tests/emulator | tar -x -C "$TMP"
        [ -f "$TMP/tests/emulator/shared.sha256" ] || { echo "sync-shared: $COMMIT has no tests/emulator/shared.sha256" >&2; exit 1; }
        # Shared files that are gone in the source go here too.
        files "$HERE" | while read -r f; do
            [ -e "$TMP/tests/emulator/$f" ] || { rm -f "$HERE/$f"; echo "sync-shared: removed $f"; }
        done
        files "$TMP/tests/emulator" | while read -r f; do
            mkdir -p "$(dirname "$HERE/$f")"
            cp -p "$TMP/tests/emulator/$f" "$HERE/$f"
        done
        cp "$TMP/tests/emulator/shared.sha256" "$LIST"
        echo "sync-shared: copied from $(basename "$(cd "$SRC" && pwd)") $COMMIT"
        exec sh "$HERE/sync-shared.sh" --check
        ;;
    *)
        sed -n '2,20p' "$0" >&2
        exit 2
        ;;
esac
