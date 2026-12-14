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

ALL="env kpkg dk_install dk_awake dk_light dk_app dk_launcher dk_rootfs dk_selfupdate dk_updstatus dk_session dk_updateux dk_uninstall"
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
    # Self-update (app kit 3): the next version, one whose install.sh fails
    # and one whose app server does not answer, each in a repository that
    # also has the versions before it.
    DK_N1=$(echo "$DK_VER" | awk -F. '{print $1"."$2"."$3+1}')
    DK_BAD=$(echo "$DK_VER" | awk -F. '{print $1"."$2"."$3+2}')
    DK_DEAD=$(echo "$DK_VER" | awk -F. '{print $1"."$2"."$3+3}')
    repack "$DK_KPKG" "$WORK/kindle-devkit_$DK_N1.kpkg" "$DK_N1" || return 1
    repack "$DK_KPKG" "$WORK/kindle-devkit_$DK_BAD.kpkg" "$DK_BAD" broken || return 1
    repack "$DK_KPKG" "$WORK/kindle-devkit_$DK_DEAD.kpkg" "$DK_DEAD" dead || return 1
    make_repo "$WORK/repos/dk-n1" t-dk-n1 "$DK_KPKG" "$WORK/kindle-devkit_$DK_N1.kpkg"
    make_repo "$WORK/repos/dk-bad" t-dk-bad "$DK_KPKG" "$WORK/kindle-devkit_$DK_N1.kpkg" "$WORK/kindle-devkit_$DK_BAD.kpkg"
    make_repo "$WORK/repos/dk-dead" t-dk-dead "$DK_KPKG" "$WORK/kindle-devkit_$DK_N1.kpkg" "$WORK/kindle-devkit_$DK_DEAD.kpkg"
    # Update UX (app kit 3.1): a version whose release says "restart the
    # Kindle after this update" (the header that tools/build.sh writes from
    # the CHANGELOG marker).
    DK_ACT=$(echo "$DK_VER" | awk -F. '{print $1"."$2"."$3+5}')
    repack "$DK_KPKG" "$WORK/kindle-devkit_$DK_ACT.kpkg" "$DK_ACT" || return 1
    make_repo "$WORK/repos/dk-act" t-dk-act "$DK_KPKG" "$WORK/kindle-devkit_$DK_ACT.kpkg"
    printf 'Action: restart-device %s\nReason: The test version loads a new kernel module at the start.\nReason-de: Die Testversion lädt beim Start ein neues Kernelmodul.\n\nChanged\n\n- A test version for the emulator.\n' \
        "$DK_ACT" >"$WORK/repos/dk-act/changes-$DK_ACT.txt"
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

# The update check and self-update of the app kit (kit 3), with the guest's
# KPM: an update source on USB storage (file://), the library tile, the
# install from the page (update-install), the page loading again, and the
# way back for a version whose install.sh fails and for one whose app
# server does not answer. Keep-awake, settings and the autostart job must
# be as before after each of them.
dk_snapshot() {
    vm_ssh "md5sum /mnt/us/kindle-devkit/settings.txt /etc/upstart/kindle-devkit.conf 2>/dev/null | cut -d' ' -f1 | tr '\n' ' '; cat $DK_RUN/awake.until 2>/dev/null"
}

sc_dk_selfupdate() {
    ensure_installed
    local before after port tok
    vm_ssh "cd /tmp; sh $DK_PKG/launch.sh remember on >/dev/null 2>&1; sh $DK_PKG/launch.sh awake-on inf >/dev/null 2>&1; true"
    dk_set update_url "file:///mnt/us/test-repos/dk-n1/manifest.v2.json"
    before=$(dk_snapshot)
    g "cd /tmp; sh $DK_PKG/launch.sh ak-update check force; cat /mnt/us/kindle-devkit/update/state"
    check "a check finds $DK_N1 (file:// source, no Wi-Fi needed)" "grep -qx available /tmp/g.out && grep -qx version=$DK_N1 /mnt/us/kindle-devkit/update/state"
    hcheck "the library tile shows the badge available" tile_is kindle-devkit kdev- available
    sleep 20
    library_shot "$LOG_DIR/$VM_ROW/dk-tile-available.png"
    # "Cloud Not Available" covers the lower part of the tiles: close it.
    # The one-shot dismiss (what agents use; the watcher stays off): it taps
    # only on a still screen and says "wait ..." otherwise. The library
    # stands still here, so it must tap. (The emulator's touch screen does
    # not take injected events: the dialog stays, "failed"; on a Kindle it
    # closes.)
    g "cd /tmp; sh $DK_PKG/launch.sh dismiss; sleep 3; sh $DK_PKG/launch.sh dismiss"
    check "dismiss tapped the dialog on the still library (no wait), the watcher is off" "grep -q -e '^dismissed cloud-not-available' -e '^failed cloud-not-available' /tmp/g.out && ! grep -q '^wait ' /tmp/g.out && grep -q 'dismiss cloud-not-available-[a-z]*: tap at' $DK_RUN/kindle-devkit.log && grep -qx 'auto_dismiss_dialogs=off' /mnt/us/kindle-devkit/settings.txt"
    sleep 5
    vm_screenshot "$LOG_DIR/$VM_ROW/dk-tile-available-nodialog.png"
    info "library screenshots $VM_ROW/dk-tile-available*.png"
    # The page: open the app, then Install now through the app server.
    vm_ssh "cd /tmp; sh $DK_PKG/launch.sh app >/dev/null 2>&1; true"
    sleep 10
    vm_screenshot "$LOG_DIR/$VM_ROW/dk-update-available.png"
    port=$(session_field port)
    tok=$(session_field token)
    hcheck "the page has the update in its status" test "$(app_code "$port" "/api/status?t=$tok")" = 200
    check "status: update available $DK_N1" "grep -q '\"update\":{\"enabled\":true,\"state\":\"available\",\"version\":\"$DK_N1\"' /tmp/app.body"
    hcheck "Install now (update-install) answers 202" test "$(app_code "$port" "/api/update-install?t=$tok")" = 202
    sleep 3
    hcheck "the tile shows running" tile_is kindle-devkit kdev- running
    upd_wait kindle-devkit 400 || true
    g "cat /mnt/us/kindle-devkit/update/state; tail -n 12 /mnt/us/kindle-devkit/update/update.log"
    check "update.log has KPM's lines without colour codes" "grep -q '  kpm: ' /mnt/us/kindle-devkit/update/update.log && ! grep -q \"\$(printf '\\033')\" /mnt/us/kindle-devkit/update/update.log"
    check "the update installed $DK_N1 (KPM ${GUEST_KPM:-?})" "tr -d ' \\n' <$DK_PKG/manifest.json | grep -q '\"version\":\[$(echo "$DK_N1" | tr . ,)\]' && grep -qx state=updated /mnt/us/kindle-devkit/update/state"
    hcheck "the tile shows updated" tile_is kindle-devkit kdev- updated
    after=$(dk_snapshot)
    hcheck "settings, autostart job and keep-awake as before ($before)" test "$before" = "$after"
    check "keep-awake still runs" "kill -0 \$(cat $DK_RUN/watch.pid) && [ \"\$(lipc-get-prop com.lab126.powerd preventScreenSaver)\" = 1 ]"
    vm_wait_guest 60 "grep -q 'page asked to reload' $DK_RUN/kindle-devkit.log" || true
    check "the open page loaded again (205)" "grep -q 'page asked to reload' $DK_RUN/kindle-devkit.log"
    sleep 10
    vm_screenshot "$LOG_DIR/$VM_ROW/dk-update-done.png"
    g "cd /tmp; sh $DK_PKG/launch.sh ak-update dismiss; cat /mnt/us/kindle-devkit/update/state"
    check "OK ends the note" "grep -qx state=none /mnt/us/kindle-devkit/update/state"
    hcheck "the tile is plain again" tile_is kindle-devkit kdev- none
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
    # A version whose install.sh fails: KPM removes it, the updater puts back $DK_N1.
    local mode
    for mode in bad dead; do
        dk_set update_url "file:///mnt/us/test-repos/dk-$mode/manifest.v2.json"
        before=$(dk_snapshot)
        g "cd /tmp; sh $DK_PKG/launch.sh ak-update check force; sh $DK_PKG/launch.sh ak-update install manual"
        sleep 3
        upd_wait kindle-devkit 400 || true
        g "cat /mnt/us/kindle-devkit/update/state; tail -n 12 /mnt/us/kindle-devkit/update/update.log"
        check "$mode: the update failed and $DK_N1 is back" "grep -qx state=failed /mnt/us/kindle-devkit/update/state && grep -qx back=$DK_N1 /mnt/us/kindle-devkit/update/state && tr -d ' \\n' <$DK_PKG/manifest.json | grep -q '\"version\":\[$(echo "$DK_N1" | tr . ,)\]'"
        check "$mode: the reason is $([ $mode = bad ] && echo install || echo health)" "grep -qx error=$([ $mode = bad ] && echo install || echo health) /mnt/us/kindle-devkit/update/state"
        hcheck "$mode: the tile shows failed" tile_is kindle-devkit kdev- failed
        after=$(dk_snapshot)
        hcheck "$mode: settings, autostart job and keep-awake as before" test "$before" = "$after"
        check "$mode: the app answers and the library entry is there" "test -f /mnt/us/documents/kdev-app.sh && sh $DK_PKG/launch.sh ak-update status >/dev/null"
        g "cd /tmp; sh $DK_PKG/launch.sh ak-update dismiss >/dev/null"
    done
    vm_ssh "cd /tmp; sh $DK_PKG/launch.sh app >/dev/null 2>&1; true"
    sleep 12
    vm_screenshot "$LOG_DIR/$VM_ROW/dk-update-after-failures.png"
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; cd /tmp; sh $DK_PKG/launch.sh awake-off >/dev/null 2>&1; true"
    info "screenshots $VM_ROW/dk-update-*.png"
}

# Update UX of the app kit (kit 3.1) with an action after the update: a
# release that says "restart the Kindle". The page (in English) shows the
# banner at the top with the notice before the install, the dialog "App
# updates" with icon buttons, the question before the install and the toast
# "Update started"; after the install the banner asks for the restart and
# the library tile has the attention badge; the button "Restart" restarts
# the guest, and after the restart the badge and the banner are gone.
# Taps in the page only through the kit's test hook (AK_AUTOTEST); Cancel of
# "Cloud Not Available" in the library by QMP. Screenshots dk-ux-*.png.
# qmp_tap X Y: a finger tap at screen pixel X,Y (1072 x 1448) through
# QEMU's absolute pointer (QMP input-send-event), not through the X server.
qmp_tap() {
    vm_qmp tap --size 1072 1448 "$1" "$2" >/dev/null 2>&1
}
# library_tile_shot FILE: the library, with "Cloud Not Available" (it covers
# the tiles in the emulator) closed by a tap on Cancel.
library_tile_shot() {
    library_shot "$1.dialog.png"
    qmp_tap 588 786
    sleep 6
    vm_screenshot "$1"
}
dk_open() { # [AUTOTEST]: open the app (a new page load with AUTOTEST)
    vm_ssh "cd /tmp; AK_AUTOTEST='${1:-}' sh $DK_PKG/launch.sh app >/dev/null 2>&1; true"
}
# What App updates says, and the moving dots (kit 3.2, 3.3), in German.
# The guest has no Wi-Fi, so the default source (GitHub) is out of reach;
# a file:// source needs none. Without Wi-Fi and before any check: "Noch
# nicht geprüft." and "Kein WLAN", no check. With a reachable source the
# dialog checks when it opens (kit 3.3): "Prüfe" with dots that step while
# the check waits for its source (a FIFO in /tmp that the test fills
# later); the dialog opened again meanwhile follows that check instead of
# starting another; then "Die App ist aktuell." with its time; opened
# again within 60 s, no new check. Without Wi-Fi again: "Beim letzten
# Prüfen am ... war die App aktuell." and "Kein WLAN", nothing recorded;
# "Jetzt prüfen" without Wi-Fi is a check that did not work. Then the
# banner while an update runs (an updater stand-in: a sleep as
# update.pid). Frames a few hundred ms apart must show the three steps of
# the dots; screenshots dk-st-*.png, frames dk-st-*-N.ppm.gz.
# distinct FILE.ppm...: the number of different images among FILEs, below
# the status bar (its clock may change between two frames): the last 1248
# of 1448 rows of 1072 RGB pixels.
distinct() { local f; for f in "$@"; do tail -c $((1248 * 1072 * 3)) "$f" | md5sum; done | sort -u | wc -l; }
sc_dk_updstatus() {
    ensure_installed
    local dir=$LOG_DIR/$VM_ROW i tried
    mkdir -p "$dir"
    dk_set lang de
    dk_set update_auto off
    dk_set update_url ""
    vm_ssh "cd /tmp; lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; rm -f /mnt/us/kindle-devkit/update/state; true"
    # The first opening after an install may take longer than the test
    # hook's first tap (4 s): open once without taps first.
    dk_open
    sleep 15
    dk_open b-updates
    sleep 12
    vm_screenshot "$dir/dk-st-never.png"
    hcheck "no Wi-Fi, never checked: the dialog started no check (no checked, tried, check_error)" \
        test -z "$(upd_get kindle-devkit checked)$(upd_get kindle-devkit tried)$(upd_get kindle-devkit check_error)"
    # A source that answers only when the test says so.
    vm_ssh "rm -rf /tmp/slowrepo; mkdir -p /tmp/slowrepo && mkfifo /tmp/slowrepo/manifest.v2.json"
    dk_set update_url "file:///tmp/slowrepo/manifest.v2.json"
    # Only opened, no tap on "Jetzt prüfen": the dialog checks by itself.
    dk_open b-updates
    vm_wait_guest 60 "test -d $DK_RUN/update-check.lock" || true
    check "opening App updates with a reachable source started a check that waits for its source" "test -d $DK_RUN/update-check.lock"
    sleep 3
    vm_screenshot "$dir/dk-st-open-checking.png"
    # A screenshot takes about 70 ms; 12 frames 0.3 s apart span two rounds
    # of the dots (0.6 s a step). The guest's timers may run late under
    # load, so a step can be shorter in one place: at least the 3 steps.
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do vm_screenshot "$dir/dk-st-checking-$i.ppm"; sleep 0.25; done
    hcheck "the frames while checking show the steps of the dots: $(distinct "$dir"/dk-st-checking-*.ppm) different of 12" test "$(distinct "$dir"/dk-st-checking-*.ppm)" -ge 3
    # Opened again (a new page load) while that check runs: it follows it.
    tried=$(upd_get kindle-devkit tried)
    dk_open b-updates
    sleep 10
    vm_screenshot "$dir/dk-st-follow.png"
    g "ps | grep '[a]k-update check'"
    hcheck "opened again while the check runs: no second check started (tried $tried)" test "$(upd_get kindle-devkit tried)" = "$tried"
    vm_ssh "cat /mnt/us/test-repos/$(dk_repo)/manifest.v2.json >/tmp/slowrepo/manifest.v2.json"
    sleep 8
    vm_screenshot "$dir/dk-st-current.png"
    check "the check worked: checked set, no check_error" "grep -q '^checked=[0-9]' /mnt/us/kindle-devkit/update/state && ! grep -q '^check_error=.' /mnt/us/kindle-devkit/update/state"
    vm_screenshot "$dir/dk-st-current-0.ppm"
    for i in 1 2 3; do vm_screenshot "$dir/dk-st-current-$i.ppm"; sleep 0.3; done
    hcheck "after the check nothing moves any more" test "$(distinct "$dir"/dk-st-current-*.ppm)" -eq 1
    # Opened again at once (well within 60 s): the fresh check counts.
    tried=$(upd_get kindle-devkit tried)
    dk_open b-updates
    sleep 10
    vm_screenshot "$dir/dk-st-again.png"
    hcheck "opened again within 60 s of a check that worked: no new check (tried $tried)" test "$(upd_get kindle-devkit tried)" = "$tried"
    check "... and no check runs" "test ! -d $DK_RUN/update-check.lock"
    # The default source needs Wi-Fi, which the guest does not have.
    dk_set update_url ""
    dk_open b-updates
    sleep 12
    vm_screenshot "$dir/dk-st-nowifi.png"
    hcheck "no Wi-Fi: opening App updates started and recorded nothing (tried $tried)" \
        test "$(upd_get kindle-devkit tried)" = "$tried" -a -z "$(upd_get kindle-devkit check_error)"
    dk_open b-updates,ak-upd-check
    sleep 16
    vm_screenshot "$dir/dk-st-failed.png"
    check "Jetzt prüfen without Wi-Fi is recorded as a check that did not work" "grep -qx check_error=wifi /mnt/us/kindle-devkit/update/state"
    # The banner while an update runs.
    vm_ssh "cd /tmp; sleep 300 >/dev/null 2>&1 </dev/null & echo \$! >$DK_RUN/update.pid; PKG_DIR=$DK_PKG sh -c '. $DK_PKG/lib.sh && ak_upd_set state running version 9.9.9'"
    # (a new page load: without AK_AUTOTEST the open page with its dialog stays)
    dk_open scroll-0
    sleep 12
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do vm_screenshot "$dir/dk-st-running-$i.ppm"; sleep 0.25; done
    hcheck "the frames of the running banner show the steps of the dots: $(distinct "$dir"/dk-st-running-*.ppm) different of 12" test "$(distinct "$dir"/dk-st-running-*.ppm)" -ge 3
    # The update ended: the banner goes, nothing moves any more.
    vm_ssh "kill \$(cat $DK_RUN/update.pid) 2>/dev/null; rm -f $DK_RUN/update.pid; PKG_DIR=$DK_PKG sh -c '. $DK_PKG/lib.sh && ak_upd_set state none version \"\"'"
    sleep 15
    for i in 1 2 3 4; do vm_screenshot "$dir/dk-st-ended-$i.ppm"; sleep 0.3; done
    hcheck "after the update ended the page stands still" test "$(distinct "$dir"/dk-st-ended-*.ppm)" -eq 1
    vm_ssh "rm -f /mnt/us/kindle-devkit/update/state; rm -rf /tmp/slowrepo; lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
    dk_set update_auto check
    dk_set lang en
    # the frames are large and mostly white
    gzip -f "$dir"/dk-st-*.ppm 2>/dev/null
    info "screenshots $VM_ROW/dk-st-*.png, frames dk-st-*.ppm.gz"
}

# The session of an open app (kit 3.2), in German: the server stays while
# the app is in front, also past AK_APP_MAX_SECONDS (kit 3.1 stopped it
# after it, and the open page had no server: "No connection to the app"
# after Reload, finger test 2026-12-14); a killed server is started again
# on the same port with the same token; a page without server and without
# session.js (the case of that finger test) shows only the error card and
# Reload, in German, and Reload opens the app again through its library
# entry (AK_RELAUNCH), which brings the server and the page back. The tap
# on Reload is a QMP tap. Screenshots dk-ses-*.png.
# ses_answer: the HTTP code of /api/status for the session in session.js.
ses_answer() {
    vm_ssh "T=\$(sed -n 's/.*\"token\": \"\\([0-9a-f]*\\)\".*/\\1/p' /var/local/mesquite/kindle-devkit/session.js 2>/dev/null)
P=\$(sed -n 's/.*\"port\": \\([0-9]*\\).*/\\1/p' /var/local/mesquite/kindle-devkit/session.js 2>/dev/null)
curl -s -m 10 -o /dev/null -w '%{http_code}' \"http://127.0.0.1:\$P/api/status?t=\$T\""
}
sc_dk_session() {
    ensure_installed
    local dir=$LOG_DIR/$VM_ROW port pid mark
    mkdir -p "$dir"
    dk_set lang de
    dk_set update_auto off
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
    sleep 5
    # (a kept page has the port of an earlier session: only the log lines
    # from here on count)
    mark=$(vm_ssh "wc -l <$DK_RUN/kindle-devkit.log" | tr -d ' ')
    vm_ssh "cd /tmp; AK_APP_MAX_SECONDS=20 sh $DK_PKG/launch.sh app >/dev/null 2>&1; true"
    sleep 15
    pid=$(vm_ssh "cat $DK_RUN/app-server.pid")
    port=$(session_field port)
    sleep 30
    vm_screenshot "$dir/dk-ses-after-limit.png"
    g "echo pid=$pid port=$port; cat $DK_RUN/app-server.pid /var/local/mesquite/kindle-devkit/session.js; tail -n 3 $DK_RUN/kindle-devkit.log"
    check "45 s after the opening (AK_APP_MAX_SECONDS=20) the server of the app in front still runs" "kill -0 $pid && grep -q '\"port\": $port' /var/local/mesquite/kindle-devkit/session.js && ! tail -n +$((mark + 1)) $DK_RUN/kindle-devkit.log | grep -q 'session on port $port closed'"
    hcheck "... and answers ($(ses_answer))" test "$(ses_answer)" = 200
    # A killed server: the session watcher starts it again.
    vm_ssh "kill $pid"
    vm_wait_guest 20 "[ -s $DK_RUN/app-server.pid ] && [ \"\$(cat $DK_RUN/app-server.pid)\" != $pid ] && kill -0 \$(cat $DK_RUN/app-server.pid)" || true
    sleep 2
    g "tail -n 3 $DK_RUN/kindle-devkit.log"
    check "a killed server is started again on port $port, logged" "tail -n +$((mark + 1)) $DK_RUN/kindle-devkit.log | grep -q 'app: the server on port $port ended while the app is in front; started again'"
    hcheck "... and the page's session answers again (same port and token)" test "$(ses_answer)" = 200
    vm_screenshot "$dir/dk-ses-after-kill.png"
    # The finger test of 2026-12-14 itself: the in-app "Neu laden" (power
    # menu) of a page that looks fine while the server and session.js are
    # gone. A new page load whose test hook opens the power menu and taps
    # "Neu laden" (4 + 3 s per step); server, watcher and session.js go
    # before the last tap.
    mark=$(vm_ssh "wc -l <$DK_RUN/kindle-devkit.log" | tr -d ' ')
    dk_open scroll-0,scroll-0,b-power,d-pw-reload
    port=$(session_field port)
    sleep 6
    vm_ssh "for w in \$(pgrep -f 'launch.sh [a]pp-watch'); do kill \$w; done; rm -f /var/local/mesquite/kindle-devkit/session.js; kill \$(cat $DK_RUN/app-server.pid); true"
    sleep 4
    vm_screenshot "$dir/dk-ses-inapp-menu.png"
    sleep 26
    vm_screenshot "$dir/dk-ses-inapp-reloaded.png"
    g "tail -n 4 $DK_RUN/kindle-devkit.log"
    check "the in-app Neu laden without server opened the app again (page kept, a new server)" "tail -n +$((mark + 1)) $DK_RUN/kindle-devkit.log | grep -q 'app: open on port $port (page kept)' && test -e /var/local/mesquite/kindle-devkit/session.js && kill -0 \$(cat $DK_RUN/app-server.pid)"
    hcheck "... and the session answers" test "$(ses_answer)" = 200
    # The finger test of 2026-12-14: the page loads again (Reload) while
    # the app has no server and no session.js. Without the watcher (it
    # would start the server again): the page asks for the reload (205),
    # then session.js and the server go.
    mark=$(vm_ssh "wc -l <$DK_RUN/kindle-devkit.log" | tr -d ' ')
    vm_ssh "for w in \$(pgrep -f 'launch.sh [a]pp-watch'); do kill \$w; done; S=\$(cat $DK_RUN/app-server.pid); cd /tmp; (sh $DK_PKG/launch.sh app-reload >/dev/null 2>&1 &); i=0; while [ ! -e $DK_RUN/reload ] && [ \$i -lt 50 ]; do usleep 100000; i=\$((i + 1)); done; i=0; while [ -e $DK_RUN/reload ] && [ \$i -lt 2500 ]; do usleep 20000; i=\$((i + 1)); done; rm -f /var/local/mesquite/kindle-devkit/session.js; kill \$S; true"
    sleep 30
    vm_screenshot "$dir/dk-ses-lost.png"
    check "the page has no server and no session.js" "! test -e /var/local/mesquite/kindle-devkit/session.js && tail -n +$((mark + 1)) $DK_RUN/kindle-devkit.log | grep -q 'app: page asked to reload'"
    # Neu laden (the Reload button below the error card).
    qmp_tap 536 543
    sleep 30
    vm_screenshot "$dir/dk-ses-relaunched.png"
    check "Neu laden opened the app again through its library entry (page kept, a new server)" "tail -n +$((mark + 1)) $DK_RUN/kindle-devkit.log | grep -q 'app: open on port $port (page kept)' && test -e /var/local/mesquite/kindle-devkit/session.js && kill -0 \$(cat $DK_RUN/app-server.pid)"
    hcheck "... and the session answers" test "$(ses_answer)" = 200
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
    dk_set update_auto check
    dk_set lang en
    info "screenshots $VM_ROW/dk-ses-*.png"
}

sc_dk_updateux() {
    ensure_installed
    local dir=$LOG_DIR/$VM_ROW up i
    mkdir -p "$dir"
    dk_set lang en
    vm_ssh "cd /tmp; rm -f /mnt/us/kindle-devkit/update/pending; sh $DK_PKG/launch.sh ak-update dismiss >/dev/null 2>&1; sh $DK_PKG/launch.sh ui-watchdog on >/dev/null 2>&1; true"
    dk_set update_url "file:///mnt/us/test-repos/dk-act/manifest.v2.json"
    g "cd /tmp; sh $DK_PKG/launch.sh ak-update check force; cat /mnt/us/kindle-devkit/update/changes.head"
    check "a check offers $DK_ACT and keeps its header (restart-device)" "grep -qx available /tmp/g.out && grep -qx 'Action: restart-device $DK_ACT' /mnt/us/kindle-devkit/update/changes.head && grep -qx version=$DK_ACT /mnt/us/kindle-devkit/update/state"
    check "what is new is without the header" "! grep -q '^Action:' /mnt/us/kindle-devkit/update/changes.txt"
    dk_open
    sleep 14
    vm_screenshot "$dir/dk-ux-banner-available.png"
    dk_open b-updates
    sleep 14
    vm_screenshot "$dir/dk-ux-dialog.png"
    dk_open ak-upd-install
    sleep 12
    vm_screenshot "$dir/dk-ux-confirm.png"
    hcheck "nothing installs before the answer to the question" test "$(upd_get kindle-devkit state)" = available
    # Install: the toast, shot every second while it shows.
    dk_open ak-upd-install,ak-upd-c-ok
    sleep 6
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do vm_screenshot "$dir/dk-ux-toast-$i.png"; sleep 1; done
    upd_wait kindle-devkit 400 || true
    g "cat /mnt/us/kindle-devkit/update/state /mnt/us/kindle-devkit/update/pending; tail -n 6 /mnt/us/kindle-devkit/update/update.log"
    check "the page's Install (after the question) installed $DK_ACT" "grep -qx state=updated /mnt/us/kindle-devkit/update/state && grep -q 'start (manual): .* -> $DK_ACT' /mnt/us/kindle-devkit/update/update.log"
    check "restart-device is pending, with the boot id of this run" "grep -qx action=restart-device /mnt/us/kindle-devkit/update/pending && grep -qx \"boot=\$(cat /proc/sys/kernel/random/boot_id)\" /mnt/us/kindle-devkit/update/pending"
    hcheck "the library tile shows attention" tile_is kindle-devkit kdev- attention
    sleep 10
    vm_screenshot "$dir/dk-ux-banner-pending.png"
    library_tile_shot "$dir/dk-ux-tile-attention.png"
    dk_open
    sleep 12
    hcheck "opening the app again does not clear restart-device" tile_is kindle-devkit kdev- attention
    # The button "Restart" of the banner, then "Restart now" of the question.
    up=$(vm_ssh 'cut -d. -f1 /proc/uptime')
    dk_open ak-upd-act,ak-upd-r-ok
    sleep 6
    vm_screenshot "$dir/dk-ux-restart-question.png"
    sleep 3
    vm_screenshot "$dir/dk-ux-restart-toast.png"
    if vm_wait_reboot 600 "$up"; then
        say "    ok    the button Restart restarted the Kindle"
    else
        say "    FAIL  the button Restart did not restart the Kindle"
        SC_FAILS=$((SC_FAILS + 1))
        vm_reboot
    fi
    vm_wait_guest 300 "! test -e /mnt/us/kindle-devkit/update/pending" || true
    g "tail -n 4 /mnt/us/kindle-devkit/update/update.log; ls /mnt/us/kindle-devkit/update"
    check "after the restart the pending action is done (the boot job)" "! test -e /mnt/us/kindle-devkit/update/pending && grep -q 'restart-device after the update to $DK_ACT is done: the Kindle was restarted' /mnt/us/kindle-devkit/update/update.log"
    hcheck "the tile has no attention any more" tile_is kindle-devkit kdev- none
    library_tile_shot "$dir/dk-ux-tile-cleared.png"
    dk_open
    sleep 14
    vm_screenshot "$dir/dk-ux-after-restart.png"
    vm_ssh "lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home >/dev/null 2>&1; true"
    info "screenshots $VM_ROW/dk-ux-*.png"
}

# dk_set NAME VALUE: a setting of the package in the guest.
dk_set() { vm_ssh "cd /tmp && PKG_DIR=$DK_PKG sh -c '. $DK_PKG/lib.sh && set_setting $1 \"$2\"'"; }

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
