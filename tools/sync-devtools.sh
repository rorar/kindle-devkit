#!/bin/sh
# tools/sync-devtools.sh - keep the shared development files of
# kindle-tailscale and kindle-devkit byte-identical.
#
#   sh tools/sync-devtools.sh --check [OTHER_CHECKOUT]
#   sh tools/sync-devtools.sh --write
#   sh tools/sync-devtools.sh FROM_CHECKOUT [COMMIT]
#
# The shared files (FILES below) are the same in both repositories. Change
# them in kindle-devkit, run "--write" there (it writes tools/dev/shared.sha256,
# one SHA-256 per file), commit, then copy them into kindle-tailscale with
# "sh tools/sync-devtools.sh <kindle-devkit checkout> [COMMIT]". Like
# tools/sync-appkit.sh, the copy reads the commit with git archive, not the
# working tree.
#
# --check fails if a shared file differs from tools/dev/shared.sha256 (a
# change in one repository only), and with OTHER_CHECKOUT also if a file or
# the list differs from the other repository. tools/check-all.sh runs it.

set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
LIST=tools/dev/shared.sha256
FILES="tools/dev-check.sh tools/check-all.sh tools/dev-requirements.tsv tools/sync-devtools.sh tools/dev .github/workflows/check.yml"

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# listing DIR prints "SHA256  PATH" for every shared file below DIR, sorted.
listing() {
    # shellcheck disable=SC2086 # FILES is a list of paths
    (cd "$1" && find $FILES -type f ! -path "$LIST" | LC_ALL=C sort) | while read -r f; do
        printf '%s  %s\n' "$(sha256 "$1/$f")" "$f"
    done
}

write_list() {
    {
        echo "# Shared development files of kindle-tailscale and kindle-devkit, by tools/sync-devtools.sh."
        listing "$1"
    } >"$1/$LIST"
}

case ${1:-} in
    --check)
        [ -f "$REPO/$LIST" ] || { echo "sync-devtools: $LIST missing" >&2; exit 1; }
        if [ "$(grep -v '^#' "$REPO/$LIST")" != "$(listing "$REPO")" ]; then
            echo "sync-devtools: the shared files differ from $LIST:" >&2
            listing "$REPO" | diff "$REPO/$LIST" - 2>/dev/null | grep '^[<>]' | grep -v '^< #' >&2 || true
            exit 1
        fi
        if [ -n "${2:-}" ]; then
            OTHER=$(cd "$2" && pwd)
            bad=0
            cmp -s "$REPO/$LIST" "$OTHER/$LIST" || { echo "sync-devtools: $LIST differs from $OTHER" >&2; bad=1; }
            grep -v '^#' "$REPO/$LIST" | while read -r _sum f; do
                cmp -s "$REPO/$f" "$OTHER/$f" || { echo "sync-devtools: $f differs from $OTHER/$f" >&2; exit 1; }
            done || bad=1
            [ "$bad" = 0 ] || exit 1
            echo "sync-devtools: $(grep -vc '^#' "$REPO/$LIST") shared files match $LIST and $OTHER"
        else
            echo "sync-devtools: $(grep -vc '^#' "$REPO/$LIST") shared files match $LIST"
        fi
        ;;
    --write)
        write_list "$REPO"
        echo "sync-devtools: wrote $LIST"
        ;;
    "" | -*)
        echo "usage: sync-devtools.sh --check [OTHER_CHECKOUT] | --write | FROM_CHECKOUT [COMMIT]" >&2
        exit 2
        ;;
    *)
        FROM=$1
        COMMIT=$(git -C "$FROM" rev-parse --verify "${2:-HEAD}^{commit}")
        TMP=$(mktemp -d)
        trap 'rm -rf "$TMP"' EXIT
        # shellcheck disable=SC2086 # FILES is a list of paths
        git -C "$FROM" archive "$COMMIT" $FILES | tar -x -C "$TMP"
        [ -f "$TMP/$LIST" ] || { echo "sync-devtools: $LIST is not in $COMMIT" >&2; exit 1; }
        [ "$(grep -v '^#' "$TMP/$LIST")" = "$(listing "$TMP")" ] ||
            { echo "sync-devtools: $COMMIT does not match its own $LIST (run --write there)" >&2; exit 1; }
        for f in $FILES; do
            rm -rf "${REPO:?}/$f"
            mkdir -p "$(dirname "$REPO/$f")"
            cp -R "$TMP/$f" "$REPO/$f"
        done
        echo "sync-devtools: copied the shared files of $COMMIT"
        ;;
esac
