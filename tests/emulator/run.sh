#!/usr/bin/env bash
# run.sh - scenario tests of kindle-devkit on an emulated Kindle
# (eink-emulator, QEMU, Amazon's firmware, a real jailbreak).
#
#   tests/emulator/run.sh                     default: both Paperwhite 4 baselines
#   tests/emulator/run.sh dk_install dk_app   these scenarios on pw4-5.18.1-jb260
#   tests/emulator/run.sh -m pw3-5.16.2.1.1   the scenario set of one row of firmware.tsv
#   tests/emulator/run.sh -m KEY --set device another scenario set
#   tests/emulator/run.sh --list
#
# tests/emulator/matrix.py runs the rows of firmware.tsv one after another.
#
# Exit code: 0 if every scenario passed, 1 otherwise, 2 on wrong use.
# Needs the instances from tests/emulator/setup.sh. Every run boots them with
# -snapshot: nothing a run does stays on the disk.
#
# The package is built from the working tree (tracked files and new files
# that are not ignored, with uncommitted changes) in a copy, with
# tools/build.sh. Logs: $KINDLE_EMU_CACHE/logs/kindle-devkit/<time>/.
# The guest has no network (QEMU user net, restrict=on).

set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
KINDLE_EMU_CACHE=${KINDLE_EMU_CACHE:-$HOME/.cache/kindle-emu}
LOG_DIR=${EMU_LOG_DIR:-$KINDLE_EMU_CACHE/logs/kindle-devkit/$(date +%Y%m%d-%H%M%S)}
WORK=$LOG_DIR/work
SUMMARY=$LOG_DIR/summary.txt
# shellcheck source=vm.sh
. "$HERE/vm.sh"
# shellcheck source=harness.sh
. "$HERE/harness.sh"

DK_PKG=/mnt/us/kmc/kpm/packages/kindle-devkit
DK_WAF=io.github.rorar.kindledevkit
DK_RUN=/tmp/kindle-devkit

ALL="env kpkg dk_install dk_awake dk_light dk_app dk_launcher dk_rootfs dk_uninstall"
# The instances are the rows of firmware.tsv (shared with setup.sh). Its
# column "set" names a scenario set; kindle-devkit is plain shell, so the
# kernel version does not matter here.
FIRMWARE_TSV=$HERE/firmware.tsv
DEFAULT_MACHINES="pw4-5.18.1-jb260 pw4-5.18.1"

set_scenarios() {
    case "$1" in
        full) echo "$ALL" ;;
        install) echo "env kpkg dk_install dk_awake dk_launcher dk_rootfs dk_uninstall" ;;
        device|oldkernel) echo "env dk_install dk_awake dk_light dk_rootfs dk_uninstall" ;;
        *) return 1 ;;
    esac
}

machine_facts() {
    MACHINE_SCENARIOS=$(set_scenarios "$(fw_row "$1" | cut -f10)")
}

prepare_packages() {
    mkdir -p "$WORK"
    DK_KPKG=$(build_tree "$REPO" "$WORK/dk") || { echo "build failed, see $WORK/dk.build.log" >&2; return 1; }
    DK_VER=$(manifest_version "$WORK/dk/package/manifest.json")
    make_repo "$WORK/repos/dk-built" t-dk-built "$DK_KPKG"
    local rev dirty=""
    rev=$(git -C "$REPO" rev-parse --short HEAD)
    [ -n "$(git -C "$REPO" status --porcelain)" ] && dirty=" + uncommitted changes"
    say "built kindle-devkit $DK_VER from the working tree ($rev$dirty)"
}

# dk_repo: the repository the scenarios install from: the package exactly
# as tools/build.sh packs it (members without "./", which KPM 0.2.2 needs).
dk_repo() { echo dk-built; }

app_code() {
    local port=$1 path=$2
    shift 2
    vm_ssh "curl -s -m 30 -o /tmp/app.body -w '%{http_code}' $* 'http://127.0.0.1:$port$path'"
}

session_field() { # FIELD
    vm_ssh "sed -n 's/.*\"$1\": *\"\\{0,1\\}\\([0-9a-f]*\\)\"\\{0,1\\}.*/\\1/p' /var/local/mesquite/kindle-devkit/session.js"
}

ensure_installed() {
    vm_ssh "test -f $DK_PKG/launch.sh" 2>/dev/null && return 0
    info "package not installed yet: install first"
    kpm_use "$(dk_repo)"
    vm_ssh "cd /tmp; $KPM -y install kindle-devkit >/dev/null 2>&1; true"
}

# ---------------------------------------------------------------- scenarios

sc_env() {
    g 'head -1 /etc/version.txt; cat /proc/version; '"$KPM"' version 2>&1 | tail -1; grep " /mnt/us " /proc/mounts'
    info "KPM in the guest: ${GUEST_KPM:-unknown}; scenarios install from $(dk_repo)"
    check "KPM present (jailbreak)" "test -x $KPM"
    check "/mnt/us executable (jailbreak)" 'grep " /mnt/us " /proc/mounts | grep -qv noexec'
    vm_ssh 'grep " /mnt/us " /proc/mounts | grep -qv noexec' || fact jailbreak "incomplete: /mnt/us is noexec"
    check "sh_integration launcher present" 'test -x /var/local/kmc/bin/sh_integration_launcher'
    check "guest has no Internet (restrict=on)" '! curl -s -m 5 -o /dev/null https://github.com/'
}

sc_kpkg() {
    kpm_use dk-built
    g "cd /tmp; $KPM -y install kindle-devkit 2>&1 | tail -3"
    check "kpkg from tools/build.sh installs with KPM ${GUEST_KPM:-?}" "test -f $DK_PKG/manifest.json"
    vm_ssh "$KPM -y uninstall kindle-devkit >/dev/null 2>&1; true"
}

sc_dk_install() {
    kpm_use "$(dk_repo)"
    g "cd /tmp; $KPM -y install kindle-devkit 2>&1 | tail -4"
    check "package unpacked by KPM" "test -f $DK_PKG/launch.sh"
    check "settings written" 'test -f /mnt/us/kindle-devkit/settings.txt'
    check "WAF app registered" "sqlite3 /var/local/appreg.db \"select value from properties where handlerId='$DK_WAF' and name='command'\" | grep -q mesquite"
    check "library scriptlet present" 'ls /mnt/us/documents/kdev-*.sh'
    check "root file system still read-only" 'grep " / " /proc/mounts | grep -q " ro,"'
}

sc_dk_awake() {
    ensure_installed
    g "lipc-get-prop com.lab126.powerd preventScreenSaver; lipc-get-prop com.lab126.powerd battStateInfo"
    g "cd /tmp; sh $DK_PKG/launch.sh awake-on 1h 2>&1"
    check "powerd preventScreenSaver = 1" '[ "$(lipc-get-prop com.lab126.powerd preventScreenSaver)" = 1 ]'
    check "status awake=on" "sh $DK_PKG/launch.sh status | grep -qx awake=on"
    check "watcher runs" "test -s $DK_RUN/watch.pid && kill -0 \$(cat $DK_RUN/watch.pid)"
    g "cd /tmp; sh $DK_PKG/launch.sh awake-off 2>&1"
    check "powerd preventScreenSaver = 0" '[ "$(lipc-get-prop com.lab126.powerd preventScreenSaver)" = 0 ]'
    check "status awake=off" "sh $DK_PKG/launch.sh status | grep -qx awake=off"
}

sc_dk_light() {
    ensure_installed
    if ! vm_ssh 'lipc-get-prop com.lab126.powerd flIntensity' >/dev/null 2>&1; then
        # A model without frontlight (Kindle 7th/8th gen.): refuse cleanly.
        info "powerd has no flIntensity: model without frontlight"
        g "cd /tmp; sh $DK_PKG/launch.sh light 5 2>&1; echo exit=\$?"
        check "light 5 refused with a message" "grep -q 'Could not set the light' /tmp/g.out && ! grep -q 'exit=0' /tmp/g.out"
        check "status has no shell error" "! sh $DK_PKG/launch.sh status 2>&1 | grep -q 'argument expected'"
        return
    fi
    local before
    before=$(vm_ssh 'lipc-get-prop com.lab126.powerd flIntensity')
    g "cd /tmp; sh $DK_PKG/launch.sh light 5 2>&1"
    check "powerd flIntensity = 5" '[ "$(lipc-get-prop com.lab126.powerd flIntensity)" = 5 ]'
    g "cd /tmp; sh $DK_PKG/launch.sh light $before 2>&1"
    check "powerd flIntensity back to $before" "[ \"\$(lipc-get-prop com.lab126.powerd flIntensity)\" = $before ]"
    check "light 99 refused (exit 2)" "cd /tmp; sh $DK_PKG/launch.sh light 99 >/dev/null 2>&1; [ \$? = 2 ]"
}

sc_dk_app() {
    ensure_installed
    g "cd /tmp; sh $DK_PKG/launch.sh app 2>&1; lipc-get-prop com.lab126.appmgrd activeApp"
    local port tok
    port=$(session_field port)
    tok=$(session_field token)
    hcheck "session.js has port and token" test -n "$port" -a -n "$tok"
    hcheck "right token: 200" test "$(app_code "$port" "/api/status?t=$tok")" = 200
    check "status JSON has ok:true" "grep -q '\"ok\":true' /tmp/app.body"
    hcheck "wrong token: 403" test "$(app_code "$port" "/api/status?t=0000")" = 403
    hcheck "Origin header: 403" test "$(app_code "$port" "/api/status?t=$tok" -H "'Origin: http://example.com'")" = 403
    hcheck "light via API: 200" test "$(app_code "$port" "/api/light?t=$tok&v=7")" = 200
    check "light via API reached powerd (flIntensity 7)" '[ "$(lipc-get-prop com.lab126.powerd flIntensity)" = 7 ]'
    vm_wait_guest 60 "ps -ef | grep -v grep | grep -q 'mesquite -l $DK_WAF'"
    check "firmware WebKit (mesquite) runs the devkit page" "ps -ef | grep -v grep | grep -q 'mesquite -l $DK_WAF'"
    sleep 15
    local shot=$LOG_DIR/$VM_ROW/dk-app ink
    vm_screenshot "$shot.ppm"
    vm_screenshot "$shot.png"
    ink=$(python3 -I "$HERE/ink_ratio.py" "$shot.ppm" 2>/dev/null)
    info "dark share of the screen: ${ink:-?} (screenshot $VM_ROW/dk-app.png)"
    hcheck "screen shows content (dark share > 0.01)" python3 -I -c "import sys; sys.exit(0 if float('${ink:-0}') > 0.01 else 1)"
    rm -f "$shot.ppm"
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
}

# Library tiles as the library opens them: appmgrd starts the jailbreak's
# sh_integration launcher, which runs "sh -l SCRIPT 2>&1 | fbink -y 5 -r"
# under su and waits for it. The run must end, or the launcher stays open.
sc_dk_launcher() {
    ensure_installed
    # The keep-awake tiles are quick actions; show them in the library.
    g "cd /tmp; sh $DK_PKG/launch.sh quick awake-1h,awake-off"
    check "quick actions: kdev-awake-1h.sh and kdev-awake-off.sh in documents/" 'test -f /mnt/us/documents/kdev-awake-1h.sh && test -f /mnt/us/documents/kdev-awake-off.sh'
    local tile
    for tile in kdev-awake-1h.sh kdev-awake-off.sh kdev-app.sh; do
        launcher_tap "$tile"
        sleep 5
        if launcher_wait_done "$tile" 40; then
            say "    ok    $tile: the launcher's run ended"
        else
            say "    FAIL  $tile: the launcher's run still runs 40 s after the tap"
            SC_FAILS=$((SC_FAILS + 1))
            g "ps -ef | grep -v grep | grep -e documents/kdev -e fbink -e launch.sh -e tcpsvd"
        fi
        case "$tile" in
            kdev-awake-1h.sh) check "$tile: keep-awake on" '[ "$(lipc-get-prop com.lab126.powerd preventScreenSaver)" = 1 ]' ;;
            kdev-awake-off.sh) check "$tile: keep-awake off" '[ "$(lipc-get-prop com.lab126.powerd preventScreenSaver)" = 0 ]' ;;
            kdev-app.sh) check "$tile: the app is in front" "lipc-get-prop com.lab126.appmgrd activeApp | grep -qx $DK_WAF" ;;
        esac
        vm_ssh "lipc-set-prop com.lab126.appmgrd stop $LAUNCHER_ID >/dev/null 2>&1; sleep 3; true"
    done
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
}

# The autostart job from a read-only /, like a Kindle whose boot left it
# read-only: / must be read-only again after the job is written and after
# it is removed. On firmware whose mntroot greps "ro" in the options
# (5.14 and older, errors=remount-ro) "mntroot ro" does nothing there and
# the app kit remounts / itself; the log must say so.
sc_dk_rootfs() {
    ensure_installed
    vm_ssh "cd /tmp; sh $DK_PKG/launch.sh ui-watchdog off >/dev/null 2>&1; : >$DK_RUN/kindle-devkit.log; mount -o remount,ro /; true"
    g 'grep " / " /proc/mounts; grep -c "grep .ro." /usr/sbin/mntroot'
    check "no autostart job, / read-only before" '! test -e /etc/upstart/kindle-devkit.conf && grep " / " /proc/mounts | grep -q " ro,"'
    g "cd /tmp; sh $DK_PKG/launch.sh ui-watchdog on 2>&1"
    check "ui-watchdog on wrote the job /etc/upstart/kindle-devkit.conf" 'grep -q "start on framework_ready" /etc/upstart/kindle-devkit.conf'
    check "root file system read-only after the job was written" 'grep " / " /proc/mounts | grep -q " ro,"'
    g "cd /tmp; sh $DK_PKG/launch.sh ui-watchdog off 2>&1"
    check "ui-watchdog off removed the job" '! test -e /etc/upstart/kindle-devkit.conf'
    check "root file system read-only after the job was removed" 'grep " / " /proc/mounts | grep -q " ro,"'
    g "grep 'root file system' $DK_RUN/kindle-devkit.log"
    if vm_ssh 'grep -q "grep .ro." /usr/sbin/mntroot && grep " / " /proc/mounts | grep -q "errors=remount-ro"'; then
        check "mntroot ro did nothing; the kit remounted / read-only (log, twice)" "[ \$(grep -c 'still writable after mntroot ro: remounted read-only' $DK_RUN/kindle-devkit.log) = 2 ]"
    else
        check "mntroot ro was enough; the kit did not remount /" "! grep -q 'still writable after mntroot ro' $DK_RUN/kindle-devkit.log"
    fi
    vm_ssh "cd /tmp; sh $DK_PKG/launch.sh ui-watchdog on >/dev/null 2>&1; true"
}

sc_dk_uninstall() {
    g "cd /tmp; $KPM -y uninstall kindle-devkit 2>&1 | tail -3"
    check "package folder gone" "! test -e $DK_PKG"
    check "app unregistered" "test -z \"\$(sqlite3 /var/local/appreg.db \"select * from properties where handlerId='$DK_WAF'\")\""
    check "scriptlets gone" '! ls /mnt/us/documents/kdev-*.sh'
    check "keep-awake off" '[ "$(lipc-get-prop com.lab126.powerd preventScreenSaver)" = 0 ]'
    check "root file system read-only" 'grep " / " /proc/mounts | grep -q " ro,"'
}

# ---------------------------------------------------------------- main

usage() { sed -n '2,17p' "$0"; }

main() {
    local machines="" scenarios="" s m
    while [ $# -gt 0 ]; do
        case "$1" in
            -m|--machine) machines="$machines $2"; shift 2 ;;
            --set) scenarios="$scenarios $(set_scenarios "$2")" || { echo "unknown set: $2" >&2; exit 2; }; shift 2 ;;
            --list)
                echo "scenarios: $ALL"
                fw_rows | awk -F'\t' '{printf "%-22s set=%s\n", $1, $10}'
                exit 0 ;;
            -h|--help) usage; exit 0 ;;
            -*) usage >&2; exit 2 ;;
            *) scenarios="$scenarios $1"; shift ;;
        esac
    done
    for s in $scenarios; do
        declare -F "sc_$s" >/dev/null || { echo "unknown scenario: $s" >&2; exit 2; }
    done
    [ -n "$machines" ] || { [ -n "$scenarios" ] && machines=pw4-5.18.1-jb260 || machines=$DEFAULT_MACHINES; }
    for m in $machines; do
        [ -n "$(fw_row "$m")" ] || { echo "unknown instance: $m" >&2; exit 2; }
    done
    mkdir -p "$LOG_DIR"
    FAILED=0
    T_START=$(date +%s)
    say "log: $LOG_DIR"
    prepare_packages || { echo "package preparation failed" >&2; exit 1; }
    : >"$SUMMARY"
    trap vm_stop EXIT
    for m in $machines; do
        machine_facts "$m"
        # shellcheck disable=SC2086
        run_machine "$m" ${scenarios:-$MACHINE_SCENARIOS}
    done
    trap - EXIT
    say "total $(($(date +%s) - T_START))s"
    cat "$SUMMARY"
    [ "$FAILED" -eq 0 ]
}

main "$@"
exit $?
