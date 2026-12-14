#!/bin/sh
# tools/check-all.sh - every check of this repository in one run.
#
#   sh tools/check-all.sh [--fast | --full | --emu] [--strict] [--keep-logs]
#
#   --fast    static checks, seconds: tools/dev-check.sh, shellcheck, ruff,
#             actionlint, language files, documents, the shared files of
#             tools/sync-devtools.sh, tests/emulator/selftest.py
#   --full    (default) --fast and tests/run.sh, once for each busybox of
#             the Kindles (1.28.3 and 1.34.1, as BUSYBOX; one after the
#             other: some tests count the processes of the whole system).
#             Without either busybox the suite runs once with what it finds.
#   --emu     --full and tests/emulator/run.sh (needs tests/emulator/setup.sh
#             first, 15 to 30 min, a few GB of RAM), with its optional
#             scenarios where run.sh has them (--with-optional)
#   --strict  a skipped check or test counts as a failure (CI)
#   --keep-logs  keep the logs also when everything passed
#
# The summary lists every step with its time, the tests passed, failed and
# skipped, and the reason of each skip ("skip - GROUP: needs TOOL" lines of
# tests/run.sh, and the steps that could not run). Exit code: 0 if nothing
# failed (and with --strict nothing was skipped), 1 otherwise, 2 on wrong use.
#
# The same file is in kindle-tailscale and kindle-devkit (tools/sync-devtools.sh).

REPO=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source-path=SCRIPTDIR source=dev/lib.sh
. "$REPO/tools/dev/lib.sh"

PROFILE=full
STRICT=0
KEEP=0
for a in "$@"; do
    case $a in
        --fast) PROFILE=fast ;;
        --full) PROFILE=full ;;
        --emu) PROFILE=emu ;;
        --strict) STRICT=1 ;;
        --keep-logs) KEEP=1 ;;
        -h | --help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "usage: sh tools/check-all.sh [--fast | --full | --emu] [--strict] [--keep-logs]" >&2; exit 2 ;;
    esac
done

ID=$(repo_id)
[ -n "$ID" ] || { echo "check-all: no package/manifest.json with an id in $REPO" >&2; exit 2; }
cd "$REPO" || exit 2
LOGS=${CHECK_LOG_DIR:-${TMPDIR:-/tmp}/check-all-$ID.$$}
mkdir -p "$LOGS"
export PYTHONDONTWRITEBYTECODE=1
SIB=$(sibling_repo) || SIB=""
case $ID in
    kindle-tailscale) [ -z "$SIB" ] || export KDEV_REPO="$SIB" ;;
    kindle-devkit) [ -z "$SIB" ] || export KTS_REPO="$SIB" ;;
esac

N_PASS=0
N_FAIL=0
N_SKIP=0
SKIPS=""
FAILS=""
T_START=$(date +%s)

# record STATUS NAME SECONDS DETAIL
record() {
    case $1 in
        PASS) N_PASS=$((N_PASS + 1)) ;;
        FAIL) N_FAIL=$((N_FAIL + 1)); FAILS="$FAILS
  - $2${4:+: $4}" ;;
        SKIP) N_SKIP=$((N_SKIP + 1)); SKIPS="$SKIPS
  - $2${4:+: $4}" ;;
    esac
    printf '  %-4s  %-40s %5s  %s\n' "$1" "$2" "${3:+$3 s}" "$4"
}

# step NAME CMD...: runs CMD with its output in a log, records PASS or FAIL.
step() {
    _name=$1; shift
    _log=$LOGS/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9._-' '_').log
    _t0=$(date +%s)
    if "$@" >"$_log" 2>&1; then
        record PASS "$_name" "$(($(date +%s) - _t0))" ""
    else
        record FAIL "$_name" "$(($(date +%s) - _t0))" "log $_log"
        sed -n '1,40p' "$_log" | sed 's/^/        /'
    fi
}

echo "check-all: $ID, profile $PROFILE$([ "$STRICT" = 1 ] && echo ", strict"), logs in $LOGS"

# ------------------------------------------------------------ fast

step "dev-check (required tools)" sh tools/dev-check.sh --quiet

# Shell lint: the commands of the development documents at full severity,
# all other scripts at severity warning.
# shellcheck disable=SC2329 # run through step
lint_shell() {
    case $ID in
        kindle-tailscale)
            shellcheck -s sh -x package/*.sh package/app/api.sh package/appkit/*.sh package/scriptlets/*.sh tools/build.sh tools/sync-appkit.sh &&
                shellcheck -S warning -x tests/*.sh tools/*.sh tools/kmod/*.sh &&
                shellcheck -x -P SCRIPTDIR tools/headscale/*.sh ;;
        kindle-devkit)
            shellcheck host/kdev tools/build.sh tools/icons.sh &&
                shellcheck -s sh -x package/*.sh package/app/api.sh package/appkit/*.sh package/scriptlets/*.sh tests/*.sh ;;
    esac || return 1
    if [ -d tests/emulator ]; then
        shellcheck -S warning -x -P SCRIPTDIR tests/emulator/*.sh || return 1
    fi
    shellcheck -x tools/dev-check.sh tools/check-all.sh tools/sync-devtools.sh tools/dev/*.sh
}
if command -v shellcheck >/dev/null 2>&1; then
    step shellcheck lint_shell
else
    record SKIP shellcheck "" "needs shellcheck"
fi

PY_FILES=$(find . -name '*.py' -not -path './.git/*' -not -path './dist/*' | LC_ALL=C sort)
if [ -z "$PY_FILES" ]; then
    :
elif dev_ruff --version >/dev/null 2>&1; then
    # shellcheck disable=SC2086 # a list of paths without spaces
    step ruff dev_ruff check --no-cache --config tools/dev/ruff.toml $PY_FILES
else
    record SKIP ruff "" "needs ruff or uvx"
fi

if ls .github/workflows/*.yml >/dev/null 2>&1; then
    if dev_actionlint --version >/dev/null 2>&1; then
        step actionlint dev_actionlint .github/workflows/*.yml
    else
        record SKIP actionlint "" "needs actionlint or uvx"
    fi
fi

# The column pinned of tools/dev-requirements.tsv is what the Containerfile
# installs (ARG <TOOL>_VERSION).
# shellcheck disable=SC2329 # run through step
pins_match() {
    req_rows | awk -F '\t' '$3 != "-" { print $1, $3 }' | while read -r _tool _pin; do
        _arg=$(printf '%s' "$_tool" | tr 'a-z.-' 'A-Z__')_VERSION
        grep -qx "ARG $_arg=$_pin" tools/dev/Containerfile ||
            { echo "tools/dev/Containerfile: no ARG $_arg=$_pin (tools/dev-requirements.tsv)"; exit 1; }
    done
}
step "pinned versions (Containerfile)" pins_match
step "tests/check-i18n.sh" sh tests/check-i18n.sh
[ -f tests/check-docs.sh ] && step "tests/check-docs.sh" sh tests/check-docs.sh
[ -f tools/sync-appkit.sh ] && step "vendored app kit (sync-appkit --check)" sh tools/sync-appkit.sh --check
if [ -n "$SIB" ]; then
    step "shared files (sync-devtools --check)" sh tools/sync-devtools.sh --check "$SIB"
else
    step "shared files (sync-devtools --check)" sh tools/sync-devtools.sh --check
    record SKIP "shared files: other repository" "" "needs a checkout of the other repository next to this one (KTS_REPO, KDEV_REPO)"
fi
[ -f tests/emulator/selftest.py ] && step "tests/emulator/selftest.py" python3 -I tests/emulator/selftest.py

# ------------------------------------------------------------ full

# suite_run NAME BUSYBOX: tests/run.sh with its output in a log;
# suite_record NAME: its result and its skip lines.
suite_run() {
    _log=$LOGS/run-$1.log
    _t0=$(date +%s)
    BUSYBOX=$2 sh tests/run.sh >"$_log" 2>&1
    echo "$? $(($(date +%s) - _t0))" >"$_log.rc"
    suite_record "$1"
}
suite_record() {
    _log=$LOGS/run-$1.log
    read -r _rc _secs <"$_log.rc"
    _sum=$(grep -E '^[0-9]+ passed, [0-9]+ failed' "$_log" | tail -n 1)
    _skips=$(grep -c '^skip - ' "$_log")
    if [ "$_rc" = 0 ] && [ -n "$_sum" ]; then
        record PASS "tests/run.sh ($1)" "$_secs" "$_sum"
    else
        record FAIL "tests/run.sh ($1)" "$_secs" "${_sum:-no summary line}, log $_log"
        grep '^FAIL ' "$_log" | sed -n '1,30p' | sed 's/^/        /'
    fi
    if [ "$_skips" -gt 0 ]; then
        grep '^skip - ' "$_log" | sed 's/^skip - //' >"$_log.skips"
        while IFS= read -r _s; do
            record SKIP "tests/run.sh ($1)" "" "$_s"
        done <"$_log.skips"
    fi
}

if [ "$PROFILE" != fast ]; then
    found=0
    for v in 1.28.3 1.34.1; do
        if bb=$(kindle_busybox "$v"); then
            suite_run "busybox-$v" "$bb"
            found=1
        else
            record SKIP "tests/run.sh (busybox-$v)" "" "needs busybox $v (sh tools/dev/build-busybox.sh $v ~/.local/opt/busybox-$v)"
        fi
    done
    [ "$found" = 1 ] || suite_run "any-busybox" "${BUSYBOX:-}"
fi

# ------------------------------------------------------------ emu

if [ "$PROFILE" = emu ]; then
    CACHE=${KINDLE_EMU_CACHE:-$HOME/.cache/kindle-emu}
    if [ -x "$CACHE/eink-emulator/qemu/build/qemu-system-arm" ]; then
        # Optional scenarios (kindle-tailscale: ts_headscale) run only here,
        # not in the nightly matrix; run.sh skips them when a tool is missing.
        if grep -q -- '--with-optional)' tests/emulator/run.sh; then
            step "tests/emulator/run.sh" tests/emulator/run.sh --with-optional
        else
            step "tests/emulator/run.sh" tests/emulator/run.sh
        fi
    else
        record SKIP "tests/emulator/run.sh" "" "needs tests/emulator/setup.sh first (no QEMU build in $CACHE)"
    fi
fi

# ------------------------------------------------------------ summary

echo
echo "check-all ($ID, profile $PROFILE$([ "$STRICT" = 1 ] && echo ", strict"), $(($(date +%s) - T_START)) s): $N_PASS passed, $N_FAIL failed, $N_SKIP skipped"
[ -z "$FAILS" ] || echo "Failed:$FAILS"
[ -z "$SKIPS" ] || echo "Skipped:$SKIPS"
rc=0
[ "$N_FAIL" = 0 ] || rc=1
if [ "$STRICT" = 1 ] && [ "$N_SKIP" != 0 ]; then
    echo "--strict: $N_SKIP skipped count as failures."
    rc=1
fi
if [ "$rc" = 0 ] && [ "$KEEP" = 0 ]; then
    rm -rf "$LOGS"
else
    echo "Logs: $LOGS"
fi
exit "$rc"
