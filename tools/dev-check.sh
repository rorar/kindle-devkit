#!/bin/sh
# tools/dev-check.sh - which development tools are there ("doctor").
#
#   sh tools/dev-check.sh [--quiet]
#
# Reads tools/dev-requirements.tsv and shows, for this repository, each tool
# with its version, or what is missing and which tests are skipped without
# it. Also: the checkout of the other repository and the user (root skips
# some tests). --quiet prints only the problems.
#
# Exit code: 0 if every required tool is there and new enough, 1 if not.
# An optional tool that is missing does not change the exit code, but
# "tools/check-all.sh --strict" then fails, because tests are skipped.
#
# The same file is in kindle-tailscale and kindle-devkit (tools/sync-devtools.sh).

REPO=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source-path=SCRIPTDIR source=dev/lib.sh
. "$REPO/tools/dev/lib.sh"

QUIET=0
case ${1:-} in
    --quiet) QUIET=1 ;;
    "") ;;
    -h | --help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: sh tools/dev-check.sh [--quiet]" >&2; exit 2 ;;
esac

ID=$(repo_id)
[ -n "$ID" ] || { echo "dev-check: no package/manifest.json with an id in $REPO" >&2; exit 2; }
say() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }

BAD_REQUIRED=""
MISSING_OPTIONAL=""
MISSING_EMU=""
TAB=$(printf '\t')

# show PROFILE_TITLE PROFILE...: the rows of these profiles.
show() {
    _title=$1; shift
    _shown=0
    while IFS=$TAB read -r tool min pinned need profile repos _probe used_by arch debian; do
        case " $* " in *" $profile "*) ;; *) continue ;; esac
        [ "$repos" = both ] || [ "$repos" = "$ID" ] || continue
        [ "$_shown" = 1 ] || { say ""; say "$_title"; _shown=1; }
        out=$(probe "$tool" </dev/null)
        rc=$?
        ver=$(version_of "$out")
        state=ok
        if [ "$rc" != 0 ]; then
            state=missing
        elif [ "$min" != - ] && [ -n "$ver" ] && ! version_ge "$ver" "$min"; then
            state=old
        fi
        want=""
        [ "$min" = - ] || want=">= $min"
        [ "$pinned" = - ] || want="$want${want:+, }CI $pinned"
        if [ "$state" = ok ]; then
            [ "$QUIET" = 1 ] || printf '  %-8s %-18s %-12s %s\n' ok "$tool" "${ver:-found}" "$want"
            continue
        fi
        printf '  %-8s %-18s %-12s %s\n' "$state" "$tool" "$ver" "$want"
        if [ "$need" = required ]; then
            printf '  %-8s %-18s %s\n' "" "" "needed by: $used_by"
            BAD_REQUIRED="$BAD_REQUIRED $tool"
        else
            printf '  %-8s %-18s %s\n' "" "" "without it: $used_by"
            case $profile in
                fast | full) MISSING_OPTIONAL="$MISSING_OPTIONAL $tool" ;;
                emu) MISSING_EMU="$MISSING_EMU $tool" ;;
            esac
        fi
        printf '  %-8s %-18s %s\n' "" "" "Arch: $arch; Debian/Ubuntu: $debian"
    done <<EOF
$(req_rows)
EOF
}

say "$ID: development tools (tools/dev-requirements.tsv)"
show "check-all.sh --fast and --full:" fast full
show "check-all.sh --emu (emulator, see tests/emulator/README.md):" emu
show "other tools (not run by check-all.sh):" other

# Other reasons for skipped tests.
NOTES=""
note() { NOTES="$NOTES
  $1"; }
if SIB=$(sibling_repo); then
    [ "$QUIET" = 1 ] || note "ok: the other repository is at $SIB"
else
    case $ID in
        kindle-tailscale) note "missing: a kindle-devkit checkout next to this one (or KDEV_REPO): the shared files are not compared" ;;
        *) note "missing: a kindle-tailscale checkout next to this one (or KTS_REPO): the shared files are not compared, the kindle-tailscale job text test is skipped" ;;
    esac
    MISSING_OPTIONAL="$MISSING_OPTIONAL other-checkout"
fi
if [ "$(id -u)" = 0 ]; then
    note "root: tests that need a read-only file system are skipped; run as another user"
    MISSING_OPTIONAL="$MISSING_OPTIONAL non-root-user"
fi
if [ -n "$NOTES" ]; then
    say ""
    [ "$QUIET" = 1 ] && [ -z "$MISSING_OPTIONAL" ] || printf 'other:%s\n' "$NOTES"
fi

say ""
if [ -n "$BAD_REQUIRED" ]; then
    echo "Result: required tools missing or too old:$BAD_REQUIRED"
    exit 1
fi
if [ -n "$MISSING_OPTIONAL" ]; then
    echo "Result: all required tools found. Missing:$MISSING_OPTIONAL. Their tests are skipped, so \"tools/check-all.sh --strict\" fails."
else
    say "Result: all tools found; \"tools/check-all.sh --strict\" can run with nothing skipped."
fi
[ -z "$MISSING_EMU" ] || echo "For --emu missing:$MISSING_EMU."
exit 0
