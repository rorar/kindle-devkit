#!/bin/sh
# shellcheck disable=SC2016,SC2034 # check strings are evaluated later, by check
# tests/run.sh - tests for kindle-devkit with stand-in Kindle tools.
#
# Runs with any POSIX sh: "sh tests/run.sh". It also runs on a Kindle with
# busybox ash. Every part uses its own KT_ROOT, a temporary folder that
# stands in for the Kindle file system, and stub programs for the Kindle
# tools (lipc, sqlite3, tcpsvd, pidof, ip). No test touches the system.

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
PASS=0
FAIL=0
TMP_BASE=${TMPDIR:-/tmp}/kdev-test.$$

ok() { PASS=$((PASS + 1)); echo "ok   - $1"; }
not_ok() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else not_ok "$1"; fi; }
# skip GROUP WHAT: a block of tests that cannot run here. tools/check-all.sh
# counts these lines; with --strict each one fails the check.
SKIP=0
skip() { SKIP=$((SKIP + 1)); echo "skip - $1: needs $2"; }

# setup NAME builds a fresh fake Kindle and exports the stub environment.
setup() {
    cleanup_watchers
    R=$TMP_BASE/$1
    [ -d "$R" ] && chmod -R u+w "$R"
    rm -rf "$R"
    mkdir -p "$R/pkg" "$R/stubs" "$R/state" "$R/mnt/us/documents" "$R/var/local/system" "$R/tmp" "$R/proc" "$R/etc/upstart"
    # The root file system is read-only until mntroot rw.
    chmod a-w "$R/etc/upstart"
    cp -R "$REPO/package/." "$R/pkg/"
    # The parts test their own feature: the UI watchdog (default on, which
    # writes the autostart job and runs the dialog watcher) is off here;
    # the part "defaults" tests the shipped default.
    sed -i 's/^ui_watchdog=on$/ui_watchdog=off/' "$R/pkg/settings.default"
    sed -i 's/ ui_watchdog=on / ui_watchdog=off /' "$R/pkg/lib.sh"
    # Updates (app kit 3): no check in the background unless a part asks
    # for it, and never a source on the network.
    sed -i 's/^update_auto=check$/update_auto=off/' "$R/pkg/settings.default"
    sed -i 's/ update_auto=check / update_auto=off /' "$R/pkg/appkit/update.sh"
    sed -i "s|^AK_UPDATE_URL=.*|AK_UPDATE_URL=file://$R/repo/manifest.v2.json|" "$R/pkg/lib.sh"
    export KT_ROOT="$R" PKG_DIR="$R/pkg" KT_STUBS="$R/stubs" STATE="$R/state"
    export KDEV_WATCH_INTERVAL=1 AK_APPREG_WAIT=0 AK_STOP_WAIT=1 KDEV_FINGER_WAIT=0
    RUNDIR=$R/tmp/kindle-devkit
    SETTINGS=$R/mnt/us/kindle-devkit/settings.txt
    L="sh $PKG_DIR/launch.sh"
    echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}],"state":"STANDALONE"}' >"$STATE/batt"
    cat >"$R/stubs/lipc-set-prop" <<'EOS'
#!/bin/sh
echo "lipc-set-prop $*" >>"$STATE/calls"
[ "$2" = preventScreenSaver ] && echo "$3" >"$STATE/prevent"
[ "$2" = flIntensity ] && echo "$3" >"$STATE/fl"
# A Kindle whose powerd restarts: upstart's shutdown job writes this flag.
[ "$2" = deviceRestart ] && [ -f "$STATE/restart_works" ] && echo shutdown >"$KT_ROOT/tmp/shutdown_in_progress"
exit 0
EOS
    cat >"$R/stubs/lipc-get-prop" <<'EOS'
#!/bin/sh
case "$2" in
    battStateInfo) cat "$STATE/batt" ;;
    preventScreenSaver) cat "$STATE/prevent" 2>/dev/null || echo 0 ;;
    # powerd_down: N (fails N times, then answers) or forever.
    state) if [ -f "$STATE/powerd_down" ]; then
               _n=$(cat "$STATE/powerd_down")
               [ "$_n" = forever ] && exit 1
               [ "$_n" -gt 0 ] 2>/dev/null && { echo $((_n - 1)) >"$STATE/powerd_down"; exit 1; }
           fi
           echo active ;;
    activeApp) cat "$STATE/active_app" 2>/dev/null ;;
    cmState) cat "$STATE/wifi" 2>/dev/null || echo CONNECTED ;;
    battLevel) cat "$STATE/battlevel" 2>/dev/null || echo 65 ;;
    isCharging) cat "$STATE/charging" 2>/dev/null || echo 0 ;;
    flIntensity) [ -f "$STATE/no_fl" ] && exit 1; cat "$STATE/fl" 2>/dev/null || echo 15 ;;
    flMaxIntensity) echo 24 ;;
esac
EOS
    printf '#!/bin/sh\necho "sqlite3 $*" >>"$STATE/calls"\nexit ${STUB_SQLITE_RC:-0}\n' >"$R/stubs/sqlite3"
    # The root file system in proc/mounts, as the kernel shows it on a
    # Paperwhite 5 (errors=remount-ro). _root ro|rw changes it and
    # etc/upstart with it (no call is recorded: it stands for the kernel).
    printf 'rootfs / rootfs rw 0 0\n/dev/root / ext3 ro,noatime,nodiratime,errors=remount-ro,data=ordered 0 0\n' >"$R/proc/mounts"
    cat >"$R/stubs/_root" <<'EOS'
#!/bin/sh
case "$1" in
    ro) sed -i 's|^\(/dev/root / [^ ]* \)rw,|\1ro,|' "$KT_ROOT/proc/mounts"; chmod a-w "$KT_ROOT/etc/upstart" ;;
    rw) sed -i 's|^\(/dev/root / [^ ]* \)ro,|\1rw,|' "$KT_ROOT/proc/mounts"; chmod u+w "$KT_ROOT/etc/upstart" ;;
esac
EOS
    # mntroot like Amazon's: it reads the options of / and remounts only
    # if the state differs. Firmware 5.15 and newer read the first option;
    # with mntroot_grepro it greps "ro" anywhere, like 5.14 and older, so
    # errors=remount-ro makes a writable / look read-only and "ro" does
    # nothing. Test modes: mntroot_fail (rw does nothing), mntroot_corrupt
    # (ro damages the jobs, like a write that did not land), mntroot_slow
    # (rw waits).
    cat >"$R/stubs/mntroot" <<'EOS'
#!/bin/sh
echo "mntroot $*" >>"$STATE/calls"
opts=$(awk '$2 == "/" { o = $4 } END { print o }' "$KT_ROOT/proc/mounts")
if [ -f "$STATE/mntroot_grepro" ]; then
    case "$opts" in *ro*) cur=ro ;; *) cur=rw ;; esac
else
    cur=${opts%%,*}
fi
case "$1" in
    rw) [ -f "$STATE/mntroot_slow" ] && sleep 3
        [ -f "$STATE/mntroot_fail" ] && exit 0
        [ "$cur" = ro ] && "$KT_STUBS/_root" rw ;;
    ro) if [ -f "$STATE/mntroot_corrupt" ]; then
            for f in "$KT_ROOT"/etc/upstart/*.conf; do [ -f "$f" ] && echo "# damaged" >>"$f"; done
        fi
        [ "$cur" = rw ] && "$KT_STUBS/_root" ro ;;
esac
exit 0
EOS
    # mount: only "-o remount,ro|rw /"; mount_fail makes it fail.
    cat >"$R/stubs/mount" <<'EOS'
#!/bin/sh
echo "mount $*" >>"$STATE/calls"
[ -f "$STATE/mount_fail" ] && exit 1
case "$*" in
    "-o remount,ro /") "$KT_STUBS/_root" ro ;;
    "-o remount,rw /") "$KT_STUBS/_root" rw ;;
    *) exit 1 ;;
esac
EOS
    printf '#!/bin/sh\necho "tcpsvd $*" >>"$STATE/calls"\nexec sleep 30\n' >"$R/stubs/tcpsvd"
    printf '#!/bin/sh\nexec "$@"\n' >"$R/stubs/setsid"
    printf '#!/bin/sh\ncat "$STATE/pidof" 2>/dev/null || exit 1\n' >"$R/stubs/pidof"
    printf '#!/bin/sh\n[ -f "$STATE/ip" ] && printf "3: wlan0: <UP>\\n    inet %%s/24 brd 192.0.2.255 scope global wlan0\\n" "$(cat "$STATE/ip")"\nexit 0\n' >"$R/stubs/ip"
    chmod 755 "$R/stubs/"*
}

# cleanup_watchers stops the watchers and servers of the last part.
cleanup_watchers() {
    [ -n "${R:-}" ] || return 0
    for f in "$R/tmp/kindle-devkit/watch.pid" "$R/tmp/kindle-devkit/app-server.pid" "$R/tmp/kindle-devkit/job.pid" "$R/tmp/kindle-devkit/dialogs.pid"; do
        p=$(cat "$f" 2>/dev/null)
        case "$p" in ""|*[!0-9]*) ;; *) kill "$p" 2>/dev/null ;; esac
    done
}

# leftover_pids prints the processes whose command line contains TMP_BASE
# (watchers, jobs, servers of the tests). /proc works with every ps, also
# busybox on a Kindle.
leftover_pids() {
    for _d in /proc/[0-9]*; do
        _lp=${_d#/proc/}
        [ "$_lp" = "$$" ] && continue
        case "$(tr '\000' ' ' 2>/dev/null <"$_d/cmdline")" in *"$TMP_BASE"*) echo "$_lp" ;; esac
    done
}

# kill_leftovers ends them and the background jobs of this shell.
kill_leftovers() {
    cleanup_watchers
    # shellcheck disable=SC2046
    kill $(jobs -p) 2>/dev/null
    for _try in 1 2 3 4 5; do
        _left=$(leftover_pids)
        [ -n "$_left" ] || return 0
        # shellcheck disable=SC2086
        if [ "$_try" -lt 5 ]; then kill $_left 2>/dev/null; sleep 1; else kill -9 $_left 2>/dev/null; fi
    done
}

# The suite cleans up on every exit, also after Ctrl-C or a failed check
# (folders kdev-test.* were left in /tmp by runs that ended early).
finish() {
    kill_leftovers
    chmod -R u+w "$TMP_BASE" 2>/dev/null
    rm -rf "$TMP_BASE"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

left_min() { $L status | sed -n 's/^awake_left_min=//p'; }
prevent_is() { [ "$(cat "$STATE/prevent" 2>/dev/null)" = "$1" ]; }
# shellcheck source=/dev/null
lib() { ( . "$PKG_DIR/lib.sh"; "$@" ); }

# ---------------------------------------------------------------- keep awake

setup awake
check "a bad duration is refused" '! $L awake-on 5x >/dev/null'
check "a negative-looking duration is refused" '! $L awake-on m >/dev/null'
check "a mixed-up duration is refused" '! $L awake-on 1h5 >/dev/null'
$L awake-on 30m >"$R/out"
sleep 1
check "awake-on turns the screen saver off" 'prevent_is 1'
check "awake-on reports the minutes" 'grep -q "awake for 30 min" "$R/out"'
check "status says awake=on" '$L status | grep -qx "awake=on"'
check "status says the mode is timed" '$L status | grep -qx "awake_mode=timed"'
check "status shows battery" '$L status | grep -qx "battery=65"'
check "status shows the battery guard" '$L status | grep -qx "battery_guard=15"'
check "the watcher runs" 'kill -0 "$(cat "$RUNDIR/watch.pid")" 2>/dev/null'
$L awake-on 2h >/dev/null
sleep 1
check "a second awake-on keeps one watcher" '[ "$(ps -eo args 2>/dev/null | grep -c "[l]aunch.sh watch")" -le 1 ]'
check "a second awake-on extends the time" '[ "$(left_min)" -ge 119 ]'
$L awake-off >/dev/null
check "awake-off turns the screen saver on" 'prevent_is 0'
check "awake-off stops the watcher" '[ ! -f "$RUNDIR/watch.pid" ]'
check "status says awake=off" '$L status | grep -qx "awake=off"'
check "status remembers awake-off" '$L status | grep -qx "awake_ended=off"'

$L awake-on 3s >/dev/null
sleep 6
check "the mode ends by itself at the deadline" 'prevent_is 0 && $L status | grep -qx "awake=off"'
check "status says the time was up" '$L status | grep -qx "awake_ended=time"'

$L awake-on 1h >/dev/null
echo '{"battInfo":[{"type":"PRIMARY","cap":10,"charging":false}]}' >"$STATE/batt"
sleep 3
check "low battery without charger ends the mode" 'prevent_is 0'
check "status says the battery guard ended it" '$L status | grep -qx "awake_ended=battery"'
echo '{"battInfo":[{"type":"PRIMARY","cap":10,"charging":true}]}' >"$STATE/batt"
$L awake-on 1h >/dev/null
sleep 3
check "low battery while charging keeps the mode" 'prevent_is 1'
echo 0 >"$STATE/prevent"
sleep 2
check "the watcher sets the property again if something reset it" 'prevent_is 1'
$L awake-off >/dev/null
$L awake-on 48h >"$R/out"
check "the duration is capped at 24 h" 'grep -q "1440 min" "$R/out"'
$L awake-off >/dev/null

echo '{"battInfo":[{"type":"PRIMARY","cap":10,"charging":false}]}' >"$STATE/batt"
$L awake-on 1h >"$R/out"
check "awake-on is refused when the battery is already low" '[ "$($L awake-on 1h >/dev/null; echo $?)" = 3 ] && prevent_is 0 && grep -q "below the battery guard" "$R/out"'
echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}]}' >"$STATE/batt"

# infinite
$L awake-on inf >"$R/out"
sleep 4
check "awake-on inf keeps the Kindle awake" 'prevent_is 1 && $L status | grep -qx "awake=on"'
check "status says the mode is infinite" '$L status | grep -qx "awake_mode=infinite" && [ "$(left_min)" = inf ]'
check "awake-on inf says how it ends" 'grep -q "until you turn it off" "$R/out"'
echo '{"battInfo":[{"type":"PRIMARY","cap":12,"charging":false}]}' >"$STATE/batt"
sleep 3
check "the battery guard ends the infinite mode" 'prevent_is 0 && $L status | grep -qx "awake_ended=battery"'
echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}]}' >"$STATE/batt"
$L awake-on inf >/dev/null
$L awake-on 30m >/dev/null
check "a timed mode replaces the infinite one" '$L status | grep -qx "awake_mode=timed"'
$L awake-off >/dev/null

# until a time of day
in2h=$(date -d "@$(( $(date +%s) + 7200 + 60 ))" +%H:%M 2>/dev/null)
ago=$(date -d "@$(( $(date +%s) - 3600 ))" +%H:%M 2>/dev/null)
if [ -n "$in2h" ]; then
    $L awake-on until "$in2h" >"$R/out"
    check "until HH:MM keeps awake until that time today" '[ "$(left_min)" -ge 119 ] && [ "$(left_min)" -le 121 ]'
    check "status shows the end time" '$L status | grep -qx "awake_until=$in2h"'
    check "until HH:MM says the time" 'grep -q "until $in2h" "$R/out"'
    $L awake-on until "$ago" >/dev/null
    check "a time that has passed means tomorrow" '[ "$(left_min)" -ge 1378 ] && [ "$(left_min)" -le 1380 ]'
    $L awake-on "$in2h" >/dev/null
    check "a bare HH:MM works like until HH:MM" '[ "$(left_min)" -ge 119 ] && [ "$(left_min)" -le 121 ]'
    $L awake-off >/dev/null
else
    not_ok "date -d @N is needed for the until tests"
fi
check "until 24:00 is refused" '[ "$($L awake-on until 24:00 >/dev/null; echo $?)" = 2 ]'
check "until 12:60 is refused" '[ "$($L awake-on until 12:60 >/dev/null; echo $?)" = 2 ]'
check "until 7:5 is refused" '[ "$($L awake-on until 7:5 >/dev/null; echo $?)" = 2 ]'
check "until without a time is refused" '[ "$($L awake-on until >/dev/null; echo $?)" = 2 ]'
check "until with text is refused" '[ "$($L awake-on until "1;reboot" >/dev/null; echo $?)" = 2 ]'
check "clock_hm reads 8:30, 0830 and 18:05" '[ "$(lib clock_hm 8:30) $(lib clock_hm 0830) $(lib clock_hm 18:05)" = "08:30 08:30 18:05" ]'

# battery guard setting
mkdir -p "$R/mnt/us/kindle-devkit"
echo "battery_min=off" >"$SETTINGS"
echo '{"battInfo":[{"type":"PRIMARY","cap":5,"charging":false}]}' >"$STATE/batt"
$L awake-on 1h >/dev/null
sleep 3
check "battery_min=off keeps the mode at 5 %" 'prevent_is 1 && $L status | grep -qx "battery_guard=off"'
$L awake-off >/dev/null
echo "battery_min=30" >"$SETTINGS"
echo '{"battInfo":[{"type":"PRIMARY","cap":35,"charging":false}]}' >"$STATE/batt"
$L awake-on 1h >/dev/null
sleep 2
echo '{"battInfo":[{"type":"PRIMARY","cap":25,"charging":false}]}' >"$STATE/batt"
sleep 3
check "battery_min=30 ends the mode at 25 %" 'prevent_is 0'
echo "battery_min=17" >"$SETTINGS"
check "an invalid battery_min falls back to 15" '$L status | grep -qx "battery_guard=15"'
check "check_settings reports the invalid value" 'lib check_settings | grep -q "battery_min is invalid"'
printf 'lang=de\nbattery_min=15\n' >"$SETTINGS"
echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}]}' >"$STATE/batt"
check "lang=de gives German messages" '$L awake-on 45m | grep -q "bleibt 45 min wach"'
$L awake-off >/dev/null
rm -f "$SETTINGS"
printf 'LANG=de_DE.utf8\n' >"$R/var/local/system/locale"
check "lang=auto follows the Kindle language" '$L awake-off | grep -q "spart wieder Energie"'
rm -f "$R/var/local/system/locale"

# status facts
check "ssh=off when no dropbear runs" '$L status | grep -qx "ssh=off"'
echo 4242 >"$STATE/pidof"
mkdir -p "$R/proc/4242"
printf '/mnt/us/jobman/bin/dropbearmulti\000dropbear\000-R\000-p2222\000' >"$R/proc/4242/cmdline"
check "status shows the SSH port of dropbear" '$L status | grep -qx "ssh=on" && $L status | grep -qx "ssh_port=2222"'
printf 'dropbear\000-R\000' >"$R/proc/4242/cmdline"
check "dropbear without -p means port 22" '$L status | grep -qx "ssh_port=22"'
echo 192.0.2.17 >"$STATE/ip"
check "status shows the Wi-Fi address" '$L status | grep -qx "wifi_address=192.0.2.17"'
check "an unknown action prints the usage and fails" '! $L reboot >"$R/out" && grep -q "^usage" "$R/out"'

# ---------------------------------------------------------------- frontlight

setup light
export KDEV_MINUTE=1   # one "minute" of light_dim_after is 1 s here
mkdir -p "$R/mnt/us/kindle-devkit"
fl_is() { [ "$(cat "$STATE/fl" 2>/dev/null || echo 15)" = "$1" ]; }
irq() { printf '127:      %s  gpio-mxc   3 Edge      gt9xx-ts\n248:    4126930       GPC  36 Level     21a0000.i2c\n' "$1" >"$R/proc/interrupts"; }
fl_calls() { grep -c "flIntensity" "$STATE/calls" 2>/dev/null; }

: >"$STATE/calls"
$L awake-on 1h >/dev/null
$L awake-off >/dev/null
check "light_awake=keep leaves the light alone" '[ "$(fl_calls)" = 0 ] && [ ! -f "$RUNDIR/light.user" ]'

echo 15 >"$STATE/fl"
echo "light_awake=off" >"$SETTINGS"
$L awake-on 1h >/dev/null
check "light_awake=off turns the light off when keep-awake starts" 'fl_is 0 && [ "$(cat "$RUNDIR/light.user")" = 15 ]'
check "status shows the light and the saved level" '$L status | grep -qx "light=0" && $L status | grep -qx "light_user=15"'
$L awake-off >/dev/null
check "awake-off brings back the level from before" 'fl_is 15 && [ ! -f "$RUNDIR/light.user" ] && [ ! -f "$RUNDIR/light.set" ]'

echo "light_awake=5" >"$SETTINGS"
$L awake-on 1h >/dev/null
check "light_awake=5 sets level 5" 'fl_is 5'
echo 9 >"$STATE/fl"
$L awake-on 2h >/dev/null
check "extending keep-awake does not set the light again" 'fl_is 9'
$L awake-off >/dev/null
check "a level the user set by hand stays at the end" 'fl_is 9 && [ ! -f "$RUNDIR/light.user" ]'

echo 15 >"$STATE/fl"
printf 'light_awake=off\n' >"$SETTINGS"
$L awake-on 3s >/dev/null
sleep 6
check "the end of the time brings the light back" 'fl_is 15 && $L status | grep -qx "awake_ended=time"'
$L awake-on 1h >/dev/null
echo '{"battInfo":[{"type":"PRIMARY","cap":10,"charging":false}]}' >"$STATE/batt"
sleep 3
check "the battery guard brings the light back" 'fl_is 15 && $L status | grep -qx "awake_ended=battery"'
echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}]}' >"$STATE/batt"

# dimming with the touch counter
irq 100
printf 'light_awake=keep\nlight_dim_after=1\nlight_dim=0\n' >"$SETTINGS"
check "the touch counter of the touch screen is found" '$L light status | grep -qx "touch_detect=true"'
$L awake-on inf >/dev/null
sleep 4
check "no touch for light_dim_after dims the light" 'fl_is 0 && [ "$(cat "$RUNDIR/light.dimmed")" = 15 ]'
check "status says the light is dimmed" '$L status | grep -qx "light_dimmed=true"'
printf 'light_awake=keep\nlight_dim_after=15\nlight_dim=0\n' >"$SETTINGS"
sleep 2
irq 107
sleep 2
check "a touch brings the light back" 'fl_is 15 && [ ! -f "$RUNDIR/light.dimmed" ]'
printf 'light_awake=keep\nlight_dim_after=1\nlight_dim=0\n' >"$SETTINGS"
sleep 4
check "the light dims again without a touch" 'fl_is 0'
$L awake-off >/dev/null
check "awake-off while dimmed brings the light back" 'fl_is 15 && [ ! -f "$RUNDIR/light.dimmed" ]'
printf 'light_awake=keep\nlight_dim_after=5\nlight_dim=2\n' >"$SETTINGS"
irq 120
$L awake-on inf >/dev/null
sleep 3
irq 121
sleep 2
irq 122
sleep 2
check "touches keep the light on" 'fl_is 15'
sleep 5
check "the dim level light_dim is used" 'fl_is 2'
printf 'light_awake=keep\nlight_dim_after=off\nlight_dim=2\n' >"$SETTINGS"
sleep 3
check "turning dimming off brings the light back" 'fl_is 15'
$L awake-off >/dev/null
echo 1 >"$STATE/fl"
printf 'light_dim_after=1\nlight_dim=2\n' >"$SETTINGS"
$L awake-on inf >/dev/null
sleep 4
check "a light at or below the dim level stays" 'fl_is 1 && [ ! -f "$RUNDIR/light.dimmed" ]'
$L awake-off >/dev/null
echo 15 >"$STATE/fl"

# plain timer without a touch counter
rm -f "$R/proc/interrupts"
printf 'light_dim_after=1\nlight_dim=0\n' >"$SETTINGS"
check "without a touch counter status says so" '$L light status | grep -qx "touch_detect=false"'
$L awake-on inf >/dev/null
sleep 4
check "without a touch counter dimming is a plain timer" 'fl_is 0'
$L awake-off >/dev/null
check "awake-off ends the plain timer with the light back" 'fl_is 15'
rm -f "$SETTINGS"

# command line
check "light 7 sets the light" '$L light 7 | grep -q "Light is at 7" && fl_is 7 && [ "$(cat "$RUNDIR/light.user")" = 15 ]'
check "light restore brings back the level from before" '$L light restore | grep -q "back at 15" && fl_is 15 && [ ! -f "$RUNDIR/light.user" ]'
check "light restore without a saved level says so" '$L light restore | grep -q "nothing to restore"'
check "light off is level 0" '$L light off >/dev/null && fl_is 0 && $L light restore >/dev/null && fl_is 15'
check "light 25 is refused" '[ "$($L light 25 >/dev/null; echo $?)" = 2 ] && fl_is 15'
check "light with text is refused" '[ "$($L light "1;reboot" >/dev/null; echo $?)" = 2 ] && [ "$($L light -1 >/dev/null; echo $?)" = 2 ]'
check "light status prints the state" '$L light status | grep -qx "light=15" && $L light status | grep -qx "light_max=24" && $L light status | grep -qx "light_awake=keep"'
touch "$STATE/no_fl"
check "without the powerd property light fails cleanly" '[ "$($L light 5 >/dev/null; echo $?)" = 1 ]'
echo "light_awake=off" >"$SETTINGS"
check "without the powerd property keep-awake still starts" '$L awake-on 1h >/dev/null && $L status | grep -qx "awake=on"'
$L awake-off >/dev/null
rm -f "$STATE/no_fl" "$SETTINGS"
printf 'light_awake=7\nlight_dim_after=3\nlight_dim=30\n' >"$SETTINGS"
check "invalid light settings fall back to the defaults" '$L light status | grep -qx "light_awake=7" && $L light status | grep -qx "light_dim_after=off" && $L light status | grep -qx "light_dim=0"'
rm -f "$SETTINGS"
unset KDEV_MINUTE

# ---------------------------------------------------------------- kit helpers

check "json_str escapes quotes, backslashes and new lines" '[ "$(lib json_str "a\"b\\c
d")" = "\"a\\\"b\\\\c\\nd\"" ]'
check "json_num refuses text" '[ "$(lib json_num 12) $(lib json_num "") $(lib json_num 1x) $(lib json_num 1-2)" = "12 null null null" ]'
check "resolve_lang falls back from de_AT to de and from xx to en" '[ "$(lib resolve_lang de_AT) $(lib resolve_lang xx)" = "de en" ]'
mkdir -p "$R/i18n"
printf 'greet=Hello {1} and {2}, {1}\nonly_en=English\n' >"$R/i18n/en.txt"
printf '_name=Deutsch\ngreet=Hallo {2} und {1}\n' >"$R/i18n/de.txt"
check "msg fills placeholders" '[ "$(I18N_DIR=$R/i18n lib msg greet A B)" = "Hello A and B, A" ]'
printf 'lang=de\n' >"$R/settings.t"
check "msg falls back to English for a missing key" '[ "$(AK_SETTINGS_FILE=$R/settings.t I18N_DIR=$R/i18n lib msg only_en)" = English ]'
check "msg in German" '[ "$(AK_SETTINGS_FILE=$R/settings.t I18N_DIR=$R/i18n lib msg greet A B)" = "Hallo B und A" ]'
check "msg falls back to the kit texts" '[ "$(AK_SETTINGS_FILE=$R/settings.t I18N_DIR=$R/i18n lib msg kit.save)" = Speichern ]'
check "msg keeps characters of shell patterns in an argument" '[ "$(I18N_DIR=$R/i18n lib msg greet "a*b}%c" "[x]")" = "Hello a*b}%c and [x], a*b}%c" ]'
# busybox ash 1.28 (Kindle firmware 5.12 and 5.13) misreads "{$i}" inside
# ${var%%...}: msg printed "Kernel {1} is too old...*}3.0.35...". The
# placeholder must be in a variable. With BUSYBOX=<busybox 1.28> (or any
# busybox on PATH) msg also runs in that shell.
# ak_spawn: the program gets no descriptor of the caller (busybox 1.28
# passed saved copies even to "prog >/dev/null 2>&1 &").
printf '#!/bin/sh\nexec sleep 3\n' >"$R/slow"; chmod 755 "$R/slow"
printf '. "$PKG_DIR/lib.sh"\nf() { ak_spawn "%s"; }\nf >/dev/null 2>&1\nak_spawn "%s"\necho "$!" >"%s"\n' "$R/slow" "$R/slow" "$R/spawn.pid" >"$R/spawn.sh"
BB=${BUSYBOX:-$(command -v busybox 2>/dev/null)}
[ -n "$BB" ] || { [ -x /usr/lib/initcpio/busybox ] && BB=/usr/lib/initcpio/busybox; }
T0=$(date +%s); ${BB:+"$BB"} sh "$R/spawn.sh" 2>&1 | cat >/dev/null; T1=$(date +%s)
check "ak_spawn leaves the caller's output alone${BB:+ (busybox ash)} and \$! is the program" '[ $((T1 - T0)) -lt 2 ] && kill -0 "$(cat "$R/spawn.pid")" 2>/dev/null && ls -l /proc/"$(cat "$R/spawn.pid")"/fd 2>/dev/null | grep -q "1 -> /dev/null"'
check "msg puts no {\$ inside a parameter expansion (busybox 1.28)" '! grep -nE "[%#][%#]?\"\{\\$|[%#]\*\"\{\\$" "$REPO/package/appkit/appkit.sh"'
BB=${BUSYBOX:-$(command -v busybox 2>/dev/null)}
if [ -n "$BB" ] && [ -x "$BB" ]; then
    check "msg fills placeholders in busybox ash ($("$BB" 2>&1 | head -n 1 | cut -d" " -f2))" '[ "$(I18N_DIR=$R/i18n PKG_DIR=$PKG_DIR "$BB" sh -c ". \"\$PKG_DIR/lib.sh\"; msg greet 3.0.35-lab126 B")" = "Hello 3.0.35-lab126 and B, 3.0.35-lab126" ]'
else
    skip "kit helpers: msg in busybox ash" "busybox"
fi
printf 'kit.save=Keep\n' >>"$R/i18n/en.txt"
I18N_DIR=$R/i18n lib write_i18n_js >"$R/i18n.js"
check "i18n.js has the kit texts, and a key of the app wins once" '[ "$(grep -o "\"kit.save\":\"[A-Za-z]*\"" "$R/i18n.js" | tr "\n" " ")" = "\"kit.save\":\"Speichern\" \"kit.save\":\"Keep\" " ] && grep -q "\"en\":{\"kit.cancel\":\"Cancel\"" "$R/i18n.js"'
if command -v node >/dev/null 2>&1; then
    check "i18n.js with kit texts is valid JavaScript" 'node -e "var s=require(\"fs\").readFileSync(process.argv[1],\"utf8\"); var o=new Function(s + \"; return AK_I18N;\")(); if(o.de[\"kit.folderUp\"]!==\"Eine Ebene nach oben\"||o.en[\"kit.save\"]!==\"Keep\"||o.en.greet.indexOf(\"Hello\")) process.exit(1)" "$R/i18n.js"'
else
    skip "kit helpers: i18n.js with kit texts is valid JavaScript" "node"
fi
printf '# comment\nbattery_min=20\n' >"$SETTINGS"
check "set_setting keeps comments" 'lib set_setting battery_min 10 && grep -q "^# comment" "$SETTINGS" && grep -qx "battery_min=10" "$SETTINGS"'
# kit 2.1: the value is written as it is (a sed replacement made "&" the
# old line). Values with spaces, umlauts, & | and backslash round-trip.
check "set_setting writes & | \\ spaces and umlauts as they are, setting reads them back" '( . "$PKG_DIR/lib.sh"; valid_setting() { return 0; }; set_setting note "/mnt/us/A & B|c\\d ä" && set_setting note "/mnt/us/Neue Bücher & Co" && [ "$(setting note "")" = "/mnt/us/Neue Bücher & Co" ] ) && grep -qxF "note=/mnt/us/Neue Bücher & Co" "$SETTINGS" && [ "$(grep -c "^note=" "$SETTINGS")" = 1 ] && grep -q "^# comment" "$SETTINGS"'
check "set_setting refuses an invalid value" '! lib set_setting battery_min 99 && grep -qx "battery_min=10" "$SETTINGS"'
check "set_setting refuses an unknown name" '! lib set_setting reboot now && ! grep -q reboot "$SETTINGS"'
check "set_setting refuses a language without catalog" '! lib set_setting lang xx'
printf '\357\273\277battery_min=20\r\n' >"$SETTINGS"
check "settings with BOM and CRLF are read" '[ "$(lib get battery_min)" = 20 ]'
rm -f "$SETTINGS"

# ---------------------------------------------------------------- kit: autostart

setup autostart
JOB=$R/etc/upstart/kindle-devkit.conf
last_mntroot() { grep mntroot "$STATE/calls" 2>/dev/null | tail -n 1; }
not_root() { [ "$(id -u)" != 0 ]; }
check "no autostart job at first" '! lib ak_autostart_enabled'
lib ak_autostart_on boot-restore
check "ak_autostart_on writes the job" '[ $? = 0 ] && [ -f "$JOB" ] && lib ak_autostart_enabled'
check "the job is exactly ak_autostart_job_text plus a new line" '[ "$(cat "$JOB")" = "$(lib ak_autostart_job_text boot-restore)" ] && [ "$(tail -c 1 "$JOB" | od -An -c | tr -d " ")" = "\\n" ]'
check "the job starts on framework_ready, once" 'grep -qx "start on framework_ready" "$JOB" && ! grep -q respawn "$JOB"'
check "the job checks the kill switch and the package first" 'grep -qx "    \[ -e /mnt/us/kindle-devkit/NO_AUTOSTART \] && exit 0" "$JOB" && grep -qx "    L=/mnt/us/kmc/kpm/packages/kindle-devkit/launch.sh" "$JOB"'
check "the job runs the action detached" 'grep -qx "        setsid sh \"\$L\" boot-restore </dev/null >/dev/null 2>&1 &" "$JOB"'
check "the job has no test path in it" '! grep -q "$R" "$JOB"'
check "the root file system was writable only for the write" '[ "$(grep mntroot "$STATE/calls" | tr "\n" ,)" = "mntroot rw,mntroot ro," ]'
if not_root; then
    check "the root file system is read-only again" '[ ! -w "$R/etc/upstart" ]'
else
    skip "kit: autostart: the root file system is read-only again" "a user other than root"
fi
: >"$STATE/calls"
lib ak_autostart_on boot-restore
check "the same job again does not touch the root file system" '[ $? = 0 ] && ! grep -q mntroot "$STATE/calls"'
lib ak_autostart_on boot-other
check "another action rewrites the job" '[ $? = 0 ] && grep -q "setsid sh \"\$L\" boot-other " "$JOB" && [ "$(last_mntroot)" = "mntroot ro" ]'
check "a bad action is refused" 'lib ak_autostart_on "x;reboot"; [ $? = 2 ] && lib ak_autostart_on ""; [ $? = 2 ] && lib ak_autostart_on -x; [ $? = 2 ] && grep -q boot-other "$JOB"'

# The job itself, with the Kindle paths moved into the fake root.
sed -n '/^script$/,/^end script$/p' "$JOB" | sed '1d;$d' | sed "s|/mnt/us|$R/mnt/us|g" >"$R/job.sh"
mkdir -p "$R/mnt/us/kmc/kpm/packages/kindle-devkit" "$R/mnt/us/kindle-devkit"
sh "$R/job.sh"
sleep 1
check "the job without the package does nothing" '[ ! -e "$STATE/autorun" ]'
printf '#!/bin/sh\necho "$1" >"$STATE/autorun"\n' >"$R/mnt/us/kmc/kpm/packages/kindle-devkit/launch.sh"
touch "$R/mnt/us/kindle-devkit/NO_AUTOSTART"
sh "$R/job.sh"
sleep 1
check "the job with the kill switch does nothing" '[ ! -e "$STATE/autorun" ] && ! lib ak_autostart_allowed'
rm -f "$R/mnt/us/kindle-devkit/NO_AUTOSTART"
sh "$R/job.sh"
sleep 1
check "the job runs launch.sh with the action" '[ "$(cat "$STATE/autorun" 2>/dev/null)" = boot-other ] && lib ak_autostart_allowed'

: >"$STATE/calls"
lib ak_autostart_off
check "ak_autostart_off removes the job" '[ $? = 0 ] && [ ! -e "$JOB" ] && [ "$(grep mntroot "$STATE/calls" | tr "\n" ,)" = "mntroot rw,mntroot ro," ]'
: >"$STATE/calls"
lib ak_autostart_off
check "ak_autostart_off without a job does not touch the root file system" '[ $? = 0 ] && ! grep -q mntroot "$STATE/calls"'
check "ak_remove_upstart_job without a job does nothing" 'lib ak_remove_upstart_job && ! grep -q mntroot "$STATE/calls"'

touch "$STATE/mntroot_corrupt"
lib ak_autostart_on boot-restore
check "a job that reads back wrong is removed again (rollback)" '[ $? = 1 ] && [ ! -e "$JOB" ] && [ "$(last_mntroot)" = "mntroot ro" ]'
check "the failed write is in the log" 'grep -q "autostart: could not write" "$RUNDIR/kindle-devkit.log"'
rm -f "$STATE/mntroot_corrupt"
if not_root; then
    touch "$STATE/mntroot_fail"
    : >"$STATE/calls"
    lib ak_autostart_on boot-restore
    check "a root file system that stays read-only fails cleanly" '[ $? = 1 ] && [ ! -e "$JOB" ] && [ "$(last_mntroot)" = "mntroot ro" ]'
    rm -f "$STATE/mntroot_fail"
else
    skip "kit: autostart: a root file system that stays read-only" "a user other than root"
fi

# Old firmware (5.14 and older, Paperwhite 5 with 5.14.1.1): "mntroot ro"
# leaves / writable, so the kit remounts it read-only itself, but only if
# it was read-only before.
root_first() { awk '$2 == "/" { o = $4 } END { split(o, a, ","); print a[1] }' "$R/proc/mounts"; }
check "ak_root_ro reads the last / line of proc/mounts" 'lib ak_root_ro && [ "$(root_first)" = ro ]'
sed -i 's|^\(/dev/root / [^ ]* \)ro,|\1rw,|' "$R/proc/mounts"
check "ak_root_ro is false for a writable /" '! lib ak_root_ro'
mv "$R/proc/mounts" "$R/proc/mounts.x"
check "ak_root_ro is false without proc/mounts" '! lib ak_root_ro'
mv "$R/proc/mounts.x" "$R/proc/mounts"
"$R/stubs/_root" ro
lib ak_autostart_off
: >"$STATE/calls"
lib ak_autostart_on boot-restore
check "new firmware: mntroot ro is enough, no remount of the kit" '[ $? = 0 ] && [ -f "$JOB" ] && [ "$(root_first)" = ro ] && ! grep -q "^mount" "$STATE/calls" && ! grep -q "remounted read-only" "$RUNDIR/kindle-devkit.log"'
lib ak_autostart_off
touch "$STATE/mntroot_grepro"
: >"$STATE/calls"
lib ak_autostart_on boot-restore
check "old firmware: autostart on leaves / read-only (the kit remounts it)" '[ $? = 0 ] && [ -f "$JOB" ] && [ "$(root_first)" = ro ] && [ "$(tr "\n" , <"$STATE/calls")" = "mntroot rw,mntroot ro,mount -o remount,ro /," ]'
check "old firmware: the remount is in the log" 'grep -q "root file system still writable after mntroot ro: remounted read-only" "$RUNDIR/kindle-devkit.log"'
if not_root; then
    check "old firmware: etc/upstart is read-only again" '[ ! -w "$R/etc/upstart" ]'
else
    skip "kit: autostart: old firmware: etc/upstart is read-only again" "a user other than root"
fi
: >"$STATE/calls"
lib ak_autostart_off
check "old firmware: autostart off leaves / read-only (the kit remounts it)" '[ $? = 0 ] && [ ! -e "$JOB" ] && [ "$(root_first)" = ro ] && [ "$(tr "\n" , <"$STATE/calls")" = "mntroot rw,mntroot ro,mount -o remount,ro /," ]'
"$R/stubs/_root" rw
: >"$STATE/calls"
lib ak_autostart_on boot-restore
check "old firmware: a / that was writable before stays writable (no remount)" '[ $? = 0 ] && [ -f "$JOB" ] && [ "$(root_first)" = rw ] && ! grep -q "^mount" "$STATE/calls"'
lib ak_autostart_off
"$R/stubs/_root" ro
touch "$STATE/mount_fail"
: >"$RUNDIR/kindle-devkit.log"
lib ak_autostart_on boot-restore
check "old firmware: a failed remount is logged, the job stays" '[ $? = 0 ] && [ -f "$JOB" ] && [ "$(root_first)" = rw ] && grep -q "mount -o remount,ro / failed" "$RUNDIR/kindle-devkit.log"'
rm -f "$STATE/mount_fail"
lib ak_autostart_off
check "old firmware: after a failed remount the next change finds / writable and leaves it" '[ ! -e "$JOB" ] && [ "$(root_first)" = rw ]'
"$R/stubs/_root" ro
rm -f "$STATE/mntroot_grepro"

touch "$STATE/mntroot_slow"
: >"$STATE/calls"
sh -c '. "$PKG_DIR/lib.sh"; ak_autostart_on boot-restore' &
pid=$!
sleep 1
kill -TERM "$pid"
wait "$pid"
rc=$?
rm -f "$STATE/mntroot_slow"
check "a TERM during the write sets the root file system back to read-only" '[ "$rc" != 0 ] && [ "$(last_mntroot)" = "mntroot ro" ] && [ ! -e "$JOB" ]'

# The job of kindle-tailscale, written by the kit: byte for byte the same
# as the job that kindle-tailscale writes today (tests/fixtures), so the
# jobs on the Kindles stay valid when kindle-tailscale moves to the kit.
kts_kit() {
    (
        AK_APP=kindle-tailscale
        AK_WAF_ID=io.github.rorar.kindletailscale
        AK_AUTOSTART_NOTE='# Written by the scriptlet "Tailscale Autostart on". Remove it with
# "Tailscale Autostart off". Emergency stop: create the file'
        # shellcheck source=/dev/null
        . "$R/pkg/appkit/appkit.sh"
        "$@"
    )
}
FIX=$HERE/fixtures/kts-autostart.conf
kts_kit ak_autostart_job_text autostart-run >"$R/kts-text.conf"
check "the kit job text for kindle-tailscale equals the job of kindle-tailscale" 'cmp -s "$R/kts-text.conf" "$FIX"'
kts_kit ak_autostart_on autostart-run
check "the job file the kit writes for kindle-tailscale is byte-identical" 'cmp -s "$R/etc/upstart/kindle-tailscale.conf" "$FIX"'
: >"$STATE/calls"
kts_kit ak_autostart_on autostart-run
check "an existing kindle-tailscale job stays untouched" '! grep -q mntroot "$STATE/calls"'
KTS_REPO=${KTS_REPO:-$REPO/../kindle-tailscale}
if [ -f "$KTS_REPO/package/launch.sh" ] && grep -q "^autostart_job_text() {" "$KTS_REPO/package/launch.sh"; then
    ( PKG_ID=kindle-tailscale
      eval "$(sed -n '/^autostart_job_text() {/,/^}/p' "$KTS_REPO/package/launch.sh")"
      autostart_job_text ) >"$R/kts-live.conf"
    check "the fixture is the job text of the kindle-tailscale source next to this repo" 'cmp -s "$R/kts-live.conf" "$FIX"'
elif [ -f "$KTS_REPO/tests/fixtures/kts-autostart.conf" ]; then
    # kindle-tailscale writes its job with the kit now and checks it against its own copy of the fixture.
    check "the fixture is the one of the kindle-tailscale source next to this repo" 'cmp -s "$KTS_REPO/tests/fixtures/kts-autostart.conf" "$FIX"'
else
    skip "kit: autostart: the job text of kindle-tailscale" "a kindle-tailscale checkout (KTS_REPO)"
fi

# ---------------------------------------------------------------- kit: quick actions

setup quick
# A kit app with three quick actions.
qkit() {
    (
        AK_APP=kindle-kittest
        AK_WAF_ID=io.example.kittest
        AK_DEFAULTS="lang=auto quick_actions=off"
        AK_QUICK_ACTIONS="start stop status"
        # shellcheck source=/dev/null
        . "$R/pkg/appkit/appkit.sh"
        "$@"
    )
}
D=$R/mnt/us/documents
for q in app start stop status; do printf '#!/bin/sh\n# Name: %s\n' "$q" >"$R/pkg/scriptlets/kx-$q.sh"; done
have() { for _f in "$@"; do [ -f "$D/kx-$_f.sh" ] || return 1; done; }
lacks() { for _f in "$@"; do [ ! -e "$D/kx-$_f.sh" ] && [ ! -e "$D/kx-$_f.sh.sdr" ] || return 1; done; }
qkit install_scriptlets kx-
check "install_scriptlets PREFIX without a list installs all (as before)" 'have app start stop status'
mkdir -p "$D/kx-stop.sh.sdr" "$D/kx-start.sh.sdr"
qkit install_scriptlets kx- "start,status"
check "install_scriptlets with a list keeps app and the chosen ones" 'have app start status && [ -d "$D/kx-start.sh.sdr" ]'
check "install_scriptlets removes the others and their .sdr folders" 'lacks stop'
qkit install_scriptlets kx- ""
check "an empty list leaves only the app entry" 'have app && lacks start stop status'
cp "$R/pkg/scriptlets/kdev-app.sh" "$D/"
qkit install_scriptlets kx- ""
check "the scriptlets of other apps stay" '[ -f "$D/kdev-app.sh" ]'
check "ak_quick_selected is empty by default" '[ -z "$(qkit ak_quick_selected)" ]'
mkdir -p "$R/mnt/us/kindle-kittest"
check "a comma list of quick actions is a valid setting" 'qkit set_setting quick_actions stop,start'
check "ak_quick_selected prints the list, one per line, in its order" '[ "$(qkit ak_quick_selected | tr "\n" " ")" = "stop start " ]'
qkit install_scriptlets kx- "$(qkit ak_quick_selected)"
check "install_scriptlets takes the lines of ak_quick_selected" 'have app start stop && lacks status'
check "quick_actions=on selects all" 'qkit set_setting quick_actions on && [ "$(qkit ak_quick_selected | tr "\n" " ")" = "start stop status " ]'
check "unknown, empty or odd quick actions are refused" '! qkit set_setting quick_actions start,reboot && ! qkit set_setting quick_actions start,,stop && ! qkit set_setting quick_actions ,start && ! qkit set_setting quick_actions "start;reboot" && ! qkit set_setting quick_actions Start && ! qkit set_setting quick_actions "" && grep -qx "quick_actions=on" "$R/mnt/us/kindle-kittest/settings.txt"'
check "without AK_QUICK_ACTIONS the kit leaves the setting to the app" '! lib ak_quick_valid start'

# ---------------------------------------------------------------- kit: hex and folders

setup folders
check "hex_decode decodes a path" '[ "$(lib hex_decode 2f6d6e742f75732f646f63756d656e7473)" = /mnt/us/documents ]'
check "hex_decode keeps UTF-8 bytes" '[ "$(lib hex_decode 42c3bc63686572)" = "Bücher" ]'
check "hex_decode takes upper case hex" '[ "$(lib hex_decode 2F41)" = /A ]'
check "hex_decode keeps % and \\ as text" '[ "$(lib hex_decode 25735c6e)" = "%s\\n" ]'
check "hex_decode of nothing is nothing" '[ -z "$(lib hex_decode "")" ]'
for bad in 616 6g 61-62 "61 62" 610a62 0a 6100 00 7f 611f 0d; do
    check "hex_decode refuses $bad" 'out=$(lib hex_decode "$bad"); [ $? = 1 ] && [ -z "$out" ]'
done
H512=$(awk 'BEGIN { for (i = 0; i < 512; i++) printf "61" }')
check "hex_decode takes 512 bytes" '[ "$(lib hex_decode "$H512" | wc -c | tr -d " ")" = 512 ]'
check "hex_decode refuses 513 bytes" '! lib hex_decode "${H512}61" >/dev/null'

U=$R/mnt/us
mkdir -p "$U/documents/b" "$U/documents/a" "$U/documents/.hidden" "$U/documents/with space" "$U/documents/quo\"te" "$U/music"
: >"$U/documents/file.txt"
ln -s "$R/etc" "$U/documents/link"
ln -s "$R/etc" "$U/out"
check "ak_list_dirs lists folders sorted, without hidden ones, files and links" '[ "$(lib ak_list_dirs /mnt/us/documents)" = "{\"ok\":true,\"path\":\"/mnt/us/documents\",\"parent\":\"/mnt/us\",\"fixed\":true,\"dirs\":[\"a\",\"b\",\"quo\\\"te\",\"with space\"],\"more\":false}" ]'
if command -v python3 >/dev/null 2>&1; then
    check "ak_list_dirs prints valid JSON" 'lib ak_list_dirs /mnt/us/documents | python3 -I -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d[\"dirs\"][2]==\"quo\\\"te\" else 1)"'
else
    skip "kit: hex and folders: ak_list_dirs prints valid JSON" "python3"
fi
check "ak_list_dirs of /mnt/us has no parent" 'lib ak_list_dirs /mnt/us | grep -q "^{\"ok\":true,\"path\":\"/mnt/us\",\"parent\":null,\"fixed\":true,\"dirs\":\[.*\"documents\",\"music\""'
check "ak_list_dirs takes a trailing slash" 'lib ak_list_dirs /mnt/us/documents/ | grep -q "\"path\":\"/mnt/us/documents\","'
check "ak_list_dirs of an empty folder" '[ "$(lib ak_list_dirs /mnt/us/music)" = "{\"ok\":true,\"path\":\"/mnt/us/music\",\"parent\":\"/mnt/us\",\"fixed\":false,\"dirs\":[],\"more\":false}" ]'
for bad in /mnt/us/documents/.. /mnt/us/../.. /mnt/us/./documents /etc / "" documents /mnt/usx /mnt /mnt/us/.hidden /mnt/us/documents/.hidden /mnt/us//documents /mnt/us/out /mnt/us/documents/link /mnt/us/missing /mnt/us/documents/file.txt "/mnt/us/a
b"; do
    check "ak_list_dirs refuses \"$(printf '%s' "$bad" | tr '\n' '|')\"" 'out=$(lib ak_list_dirs "$bad"); [ $? = 1 ] && [ -z "$out" ]'
done
mkdir -p "$U/many"
i=0
while [ "$i" -lt 201 ]; do mkdir "$U/many/d$i"; i=$((i + 1)); done
check "ak_list_dirs lists at most 200 folders and says there are more" '[ "$(lib ak_list_dirs /mnt/us/many | tr , "\n" | grep -c "\"d[0-9]*\"")" = 200 ] && lib ak_list_dirs /mnt/us/many | grep -q "\"more\":true}$"'
check "AK_LIST_MAX sets the limit" '[ "$(AK_LIST_MAX=2 lib ak_list_dirs /mnt/us/documents)" = "{\"ok\":true,\"path\":\"/mnt/us/documents\",\"parent\":\"/mnt/us\",\"fixed\":true,\"dirs\":[\"a\",\"b\"],\"more\":true}" ]'

# New folder and rename (ak_valid_name, ak_mkdir, ak_rename).
for good in a "Bücher" "My Books" "a.b" "x-1_2" "$(awk 'BEGIN { for (i = 0; i < 40; i++) printf "n" }')" "$(awk 'BEGIN { for (i = 0; i < 40; i++) printf "ü" }')"; do
    check "ak_valid_name takes \"$good\"" 'lib ak_valid_name "$good"'
done
for bad in "" . .. .hidden "a/b" "a\\b" "a:b" "a*b" "a?b" "a\"b" "a<b" "a>b" "a|b" " a" "a " "a." "$(printf 'a\tb')" "$(printf 'a\nb')" "$(printf 'a\177b')"; do
    check "ak_valid_name refuses \"$(printf '%s' "$bad" | tr '\n\t\177' '|||')\"" '! lib ak_valid_name "$bad"'
done
# The limit is 40 characters, counted like the page counts them (an
# umlaut is one character, two bytes in UTF-8), and at most 160 bytes.
N40=$(awk 'BEGIN { for (i = 0; i < 40; i++) printf "n" }')
U40=$(awk 'BEGIN { for (i = 0; i < 40; i++) printf "ü" }')
E40=$(awk 'BEGIN { for (i = 0; i < 40; i++) printf "\360\237\230\200" }')
check "ak_name_chars counts characters, not bytes" '[ "$(lib ak_name_chars "Hörbücher")" = 9 ] && [ "$(lib ak_name_chars "$U40")" = 40 ] && [ "$(lib ak_name_chars "$E40")" = 40 ]'
check "40 umlauts (80 bytes) and 40 four-byte characters (160 bytes) pass" 'lib ak_valid_name "$U40" && lib ak_valid_name "$E40"'
check "41 characters are too long (2), also with umlauts" 'lib ak_valid_name "${N40}n"; [ $? = 2 ] && lib ak_valid_name "${U40}ü"; [ $? = 2 ] && lib ak_valid_name "${E40}x"; [ $? = 2 ]'
check "ak_mkdir and ak_rename answer 6 for a name that is too long" 'lib ak_mkdir /mnt/us/music "${U40}x" >/dev/null; [ $? = 6 ] && [ ! -e "$U/music/${U40}x" ]'
check "ak_mkdir creates a folder and prints its path" '[ "$(lib ak_mkdir /mnt/us/music Neu)" = "{\"ok\":true,\"path\":\"/mnt/us/music/Neu\"}" ] && [ -d "$U/music/Neu" ]'
check "ak_mkdir refuses a name that exists (3), also a file or a link" 'lib ak_mkdir /mnt/us/music Neu >/dev/null; [ $? = 3 ] && lib ak_mkdir /mnt/us/documents file.txt >/dev/null; [ $? = 3 ] && lib ak_mkdir /mnt/us/documents link >/dev/null; [ $? = 3 ]'
check "ak_mkdir refuses a bad name (2) and a bad parent (1) and creates nothing" 'lib ak_mkdir /mnt/us/music ../x >/dev/null; [ $? = 2 ] && lib ak_mkdir /mnt/us/out x >/dev/null; [ $? = 1 ] && lib ak_mkdir /etc x >/dev/null; [ $? = 1 ] && lib ak_mkdir /mnt/us/missing x >/dev/null; [ $? = 1 ] && [ ! -e "$R/etc/x" ] && [ ! -e "$U/music/x" ]'
check "ak_mkdir in a read-only folder fails with 4" 'mkdir -p "$U/ro" && chmod a-w "$U/ro"; lib ak_mkdir /mnt/us/ro x >/dev/null; rc=$?; chmod u+w "$U/ro"; [ "$(id -u)" = 0 ] || [ $rc = 4 ]'
check "ak_rename renames a folder and keeps its content" ': >"$U/music/Neu/f" && [ "$(lib ak_rename /mnt/us/music/Neu Alt)" = "{\"ok\":true,\"path\":\"/mnt/us/music/Alt\"}" ] && [ -f "$U/music/Alt/f" ] && [ ! -e "$U/music/Neu" ]'
check "ak_rename refuses a name that exists (3) and keeps both" 'mkdir -p "$U/music/Other" && lib ak_rename /mnt/us/music/Alt Other >/dev/null; [ $? = 3 ] && [ -f "$U/music/Alt/f" ] && [ -d "$U/music/Other" ]'
check "ak_rename to the same name changes nothing" '[ "$(lib ak_rename /mnt/us/music/Alt Alt)" = "{\"ok\":true,\"path\":\"/mnt/us/music/Alt\"}" ] && [ -f "$U/music/Alt/f" ]'
check "ak_rename refuses /mnt/us and the folders of the Kindle (5)" 'lib ak_rename /mnt/us x >/dev/null; [ $? = 5 ] && lib ak_rename /mnt/us/documents x >/dev/null; [ $? = 5 ] && [ -d "$U/documents" ]'
check "ak_rename takes a folder named like a Kindle folder below the top" 'mkdir -p "$U/music/documents" && lib ak_rename /mnt/us/music/documents docs >/dev/null && [ -d "$U/music/docs" ]'
check "ak_rename refuses a bad name (2) and a path out of /mnt/us (1)" 'lib ak_rename /mnt/us/music/Alt "a/b" >/dev/null; [ $? = 2 ] && lib ak_rename /mnt/us/out x >/dev/null; [ $? = 1 ] && [ -d "$R/etc" ]'
check "ak_list_dirs says fixed for /mnt/us/documents and not for /mnt/us/music" 'lib ak_list_dirs /mnt/us/documents | grep -q "\"fixed\":true" && lib ak_list_dirs /mnt/us/music | grep -q "\"fixed\":false"'
check "AK_FIXED_DIRS names the fixed folders" 'AK_FIXED_DIRS=music lib ak_list_dirs /mnt/us/music | grep -q "\"fixed\":true" && AK_FIXED_DIRS=music lib ak_list_dirs /mnt/us/documents | grep -q "\"fixed\":false"'

# The server helpers param_hex and reply_dirs, with a test API.
export AK_TOKEN=0123456789abcdef AK_PORT=45000
cat >"$R/api-kit.sh" <<'EOS'
. "$PKG_DIR/lib.sh"
app_route() {
    case "$1" in
        echo) _v=$(param_hex v) || fail "400 Bad Request" "hex"
              reply "200 OK" "{\"ok\":true,\"v\":$(json_str "$_v")}" ;;
        dirs) reply_dirs ;;
        mkdir) reply_mkdir ;;
        rename) reply_rename ;;
    esac
}
EOS
kreq() { printf 'GET %s HTTP/1.1\r\nHost: 127.0.0.1:45000\r\n\r\n' "$1" | AK_API=$R/api-kit.sh sh "$PKG_DIR/appkit/server.sh"; }
kcode() { kreq "$1" | head -n 1 | cut -d" " -f2; }
kbody() { kreq "$1" | tail -n 1; }
T="t=$AK_TOKEN"
check "param_hex passes a decoded path to the app" '[ "$(kbody "/api/echo?v=2f6d6e742f7573&$T")" = "{\"ok\":true,\"v\":\"/mnt/us\"}" ]'
check "param_hex refuses a new line, NUL, odd length, plain text and a missing value" '[ "$(kcode "/api/echo?v=610a&$T")" = 400 ] && [ "$(kcode "/api/echo?v=6100&$T")" = 400 ] && [ "$(kcode "/api/echo?v=616&$T")" = 400 ] && [ "$(kcode "/api/echo?v=%2fetc&$T")" = 400 ] && [ "$(kcode "/api/echo?$T")" = 400 ]'
check "reply_dirs lists a folder" '[ "$(kcode "/api/dirs?p=2f6d6e742f75732f646f63756d656e7473&$T")" = 200 ] && kbody "/api/dirs?p=2f6d6e742f75732f646f63756d656e7473&$T" | grep -q "\"dirs\":\[\"a\",\"b\","'
check "reply_dirs without p lists /mnt/us" 'kbody "/api/dirs?$T" | grep -q "^{\"ok\":true,\"path\":\"/mnt/us\",\"parent\":null"'
check "reply_dirs refuses paths outside /mnt/us and .." '[ "$(kcode "/api/dirs?p=2f657463&$T")" = 400 ] && [ "$(kcode "/api/dirs?p=2f6d6e742f75732f2e2e&$T")" = 400 ] && [ "$(kcode "/api/dirs?p=zz&$T")" = 400 ]'
HMU=$(printf '%s' /mnt/us/music | od -An -v -tx1 | tr -d ' \n')
hx() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
check "reply_mkdir creates a folder (200 and its path)" '[ "$(kbody "/api/mkdir?p=$HMU&n=$(hx "Hörbücher")&$T")" = "{\"ok\":true,\"path\":\"/mnt/us/music/Hörbücher\"}" ] && [ -d "$U/music/Hörbücher" ]'
check "reply_mkdir: 409 exists, 400 name, 400 path" '[ "$(kcode "/api/mkdir?p=$HMU&n=$(hx "Hörbücher")&$T")" = 409 ] && [ "$(kcode "/api/mkdir?p=$HMU&n=$(hx ..)&$T")" = 400 ] && [ "$(kbody "/api/mkdir?p=$HMU&n=$(hx .x)&$T")" = "{\"ok\":false,\"error\":\"name\"}" ] && [ "$(kbody "/api/mkdir?p=$(hx /etc)&n=$(hx x)&$T")" = "{\"ok\":false,\"error\":\"path\"}" ] && [ "$(kcode "/api/mkdir?p=$HMU&$T")" = 400 ] && [ ! -e "$R/etc/x" ]'
check "reply_mkdir: a name of 41 characters gives 400 long, 40 umlauts work" '[ "$(kbody "/api/mkdir?p=$HMU&n=$(hx "${U40}ü")&$T")" = "{\"ok\":false,\"error\":\"long\"}" ] && [ "$(kcode "/api/mkdir?p=$HMU&n=$(hx "$U40")&$T")" = 200 ] && [ -d "$U/music/$U40" ]'
check "reply_rename renames (200), 409 exists, 403 fixed" '[ "$(kbody "/api/rename?p=$(hx "/mnt/us/music/Hörbücher")&n=$(hx Audio)&$T")" = "{\"ok\":true,\"path\":\"/mnt/us/music/Audio\"}" ] && [ "$(kcode "/api/rename?p=$(hx /mnt/us/music/Audio)&n=$(hx Other)&$T")" = 409 ] && [ "$(kbody "/api/rename?p=$(hx /mnt/us/documents)&n=$(hx x)&$T")" = "{\"ok\":false,\"error\":\"fixed\"}" ] && [ -d "$U/documents" ]'
# Finger test of kit 2: "New folder" named "test" said "not allowed". The
# page sent its cache buster as a second "n" (13 digits, odd: no hex), and
# param took the last one. A parameter given twice is refused now.
check "param refuses a parameter given twice, also the token" '[ "$(kbody "/api/mkdir?p=$HMU&n=$(hx test)&$T&n=1765432101234")" = "{\"ok\":false,\"error\":\"name\"}" ] && [ ! -e "$U/music/test" ] && [ "$(kcode "/api/echo?v=61&$T&$T")" = 403 ] && [ "$(kbody "/api/echo?v=61&$T&_=1765432101234")" = "{\"ok\":true,\"v\":\"a\"}" ]'
check "param takes a name only whole (v is not vv)" '[ "$(kbody "/api/echo?vv=62&v=61&$T")" = "{\"ok\":true,\"v\":\"a\"}" ] && [ "$(kcode "/api/echo?vv=62&$T")" = 400 ]'
# The same path as on the Kindle: the URLs that appkit.js builds for New
# folder and Rename (tests/kit-web.js, KIT_URL_LOG) go to the real server,
# with busybox ash if there is one.
BB=${BUSYBOX:-$(command -v busybox 2>/dev/null)}
[ -n "$BB" ] || { [ -x /usr/lib/initcpio/busybox ] && BB=/usr/lib/initcpio/busybox; }
if command -v node >/dev/null 2>&1; then
    KIT_URL_LOG=$R/urls.txt node "$HERE/kit-web.js" "$REPO/package/appkit/web/appkit.js" >/dev/null 2>&1
    # preq LABEL: the request of the page with that label, through server.sh.
    preq() {
        _u=$(sed -n "s|^$1 http://127\.0\.0\.1:45000||p" "$R/urls.txt")
        [ -n "$_u" ] || return 1
        printf 'GET %s HTTP/1.1\r\nHost: 127.0.0.1:45000\r\n\r\n' "$_u" | AK_TOKEN=abc AK_API=$R/api-kit.sh ${BB:+"$BB"} sh "$PKG_DIR/appkit/server.sh" | tail -n 1
    }
    rm -rf "$U/music/test" "$U/music/Testordner"
    check "New folder of the page: test and Testordner are created through server.sh" '[ "$(preq mkdir-test)" = "{\"ok\":true,\"path\":\"/mnt/us/music/test\"}" ] && [ -d "$U/music/test" ] && [ "$(preq mkdir-Testordner)" = "{\"ok\":true,\"path\":\"/mnt/us/music/Testordner\"}" ] && [ -d "$U/music/Testordner" ]'
    check "Rename of the page: Testordner becomes \"Neue Bücher 2\" through server.sh" '[ "$(preq rename-Testordner)" = "{\"ok\":true,\"path\":\"/mnt/us/music/Neue Bücher 2\"}" ] && [ -d "$U/music/Neue Bücher 2" ] && [ ! -e "$U/music/Testordner" ]'
else
    skip "kit: hex and folders: New folder and Rename of the page" "node"
fi
unset AK_TOKEN AK_PORT

# ---------------------------------------------------------------- kit: icons

svg_plain() { grep -q "^<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"56\" height=\"56\" viewBox=\"0 0 56 56\">" "$1" && ! grep -qi "<script\|href=\|<image\|<text" "$1"; }
check "the kit icons edit and reset are plain SVG" 'svg_plain "$REPO/package/appkit/web/icons/edit.svg" && svg_plain "$REPO/package/appkit/web/icons/reset.svg"'
if command -v python3 >/dev/null 2>&1 && python3 -I -c "import PIL" 2>/dev/null && command -v rsvg-convert >/dev/null 2>&1; then
    MI=$R/icon
    mkdir -p "$MI/1" "$MI/2"
    printf '#!/bin/sh\n# Name: Test App\n# Author: test\n# Icon: data:image/png;base64,AAAA\n\necho hi\n' >"$MI/s.sh"
    cp "$MI/s.sh" "$MI/s2.sh"
    for n in 1 2; do
        python3 -I "$REPO/tools/make-icon.py" --symbol "$REPO/package/appkit/web/icons/edit.svg" --name "Test App" \
            --tile "$MI/$n/tile.png" --square "$MI/$n/app.png" --scriptlet "$MI/s$([ $n = 2 ] && echo 2).sh" >/dev/null 2>&1
    done
    check "make-icon.py gives byte-identical files on two runs" 'cmp -s "$MI/1/tile.png" "$MI/2/tile.png" && cmp -s "$MI/1/app.png" "$MI/2/app.png" && cmp -s "$MI/s.sh" "$MI/s2.sh"'
    check "make-icon.py makes a 477 x 729 tile and a 240 x 240 app icon in grey" 'python3 -I -c "
import sys
from PIL import Image
a = Image.open(sys.argv[1]); b = Image.open(sys.argv[2])
sys.exit(0 if a.size == (477, 729) and b.size == (240, 240) and a.mode == \"L\" and b.mode == \"L\" else 1)" "$MI/1/tile.png" "$MI/1/app.png"'
    check "make-icon.py writes the tile into the Icon line and keeps the rest" '[ "$(sed -n "s/^# Icon: data:image\/png;base64,//p" "$MI/s.sh")" = "$(base64 <"$MI/1/tile.png" | tr -d "\n")" ] && [ "$(grep -vc "^# Icon:" "$MI/s.sh")" = 5 ] && grep -qx "echo hi" "$MI/s.sh"'
    check "the Icon line stays below 60 KB" '[ "$(grep "^# Icon:" "$MI/s.sh" | wc -c)" -lt 61440 ]'
    check "the PNG files carry no time or text chunks" '[ -s "$MI/1/tile.png" ] && [ -s "$MI/1/app.png" ] && ! grep -q "tIME\|tEXt\|iTXt\|zTXt\|pHYs" "$MI/1/tile.png" "$MI/1/app.png"'
else
    skip "kit: icons: make-icon.py" "python3 with Pillow and rsvg-convert"
fi

# ---------------------------------------------------------------- install

setup install
sh "$PKG_DIR/install.sh" >"$R/out" 2>&1
rc=$?
WAF=$R/var/local/mesquite/kindle-devkit
check "install.sh ends with 0" '[ "$rc" = 0 ]'
check "a new install puts only the app entry into the library" '[ "$(ls "$R/mnt/us/documents")" = kdev-app.sh ]'
check "install creates the settings file" 'grep -qx "battery_min=15" "$R/mnt/us/kindle-devkit/settings.txt" && grep -qx "remember=off" "$R/mnt/us/kindle-devkit/settings.txt" && grep -qx "quick_actions=off" "$R/mnt/us/kindle-devkit/settings.txt"'
check "a new install writes no autostart job" '[ ! -e "$R/etc/upstart/kindle-devkit.conf" ] && ! grep -q mntroot "$STATE/calls"'
check "install puts page, kit and texts into the WAF folder" '[ -f "$WAF/index.html" ] && [ -f "$WAF/appkit.js" ] && [ -f "$WAF/icons/state-inf.svg" ] && [ -f "$WAF/icons/power.svg" ] && [ -f "$WAF/icons/state-ok.svg" ] && grep -q "var AK_I18N" "$WAF/i18n.js"'
check "install registers the app with its own id" 'tr "\n" " " <"$STATE/calls" | grep -q "sqlite3 [^ ]*/var/local/appreg.db PRAGMA busy_timeout=3000;.*VALUES(.io.github.rorar.kindledevkit.,.command.,./usr/bin/mesquite -l io.github.rorar.kindledevkit -c file:///var/local/mesquite/kindle-devkit/.)"'
check "install asks the library to rescan" 'grep -q "lipc-set-prop com.lab126.scanner doFullScan 1" "$STATE/calls"'
if command -v node >/dev/null 2>&1; then
    check "i18n.js is valid JavaScript with de and en" 'node -e "var s=require(\"fs\").readFileSync(process.argv[1],\"utf8\"); var o=new Function(s + \"; return AK_I18N;\")(); if(!o.de[\"app.title\"]||!o.en[\"app.title\"]) process.exit(1)" "$WAF/i18n.js"'
else
    skip "install: i18n.js is valid JavaScript" "node"
fi
printf 'lang=en\n# mine\n' >"$R/mnt/us/kindle-devkit/settings.txt"
STUB_SQLITE_RC=1 sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
rc=$?
check "install.sh ends with 0 even if the registry fails" '[ "$rc" = 0 ]'
check "install keeps existing settings" 'grep -qx "# mine" "$R/mnt/us/kindle-devkit/settings.txt"'

# upgrade keeps a running mode
$L awake-on inf >/dev/null
sleep 1
OLD_WATCHER=$(cat "$RUNDIR/watch.pid")
sh "$PKG_DIR/uninstall.sh" upgrade >/dev/null 2>&1
rc=$?
check "uninstall.sh upgrade ends with 0" '[ "$rc" = 0 ]'
check "an upgrade pauses the watcher and keeps the mode" '! kill -0 "$OLD_WATCHER" 2>/dev/null && [ "$(cat "$RUNDIR/awake.until")" = inf ] && prevent_is 1'
check "an upgrade keeps the scriptlets" '[ -f "$R/mnt/us/documents/kdev-app.sh" ]'
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
sleep 1
check "install after an upgrade resumes the mode" '$L status | grep -qx "awake_mode=infinite" && kill -0 "$(cat "$RUNDIR/watch.pid")" 2>/dev/null'

: >"$STATE/calls"
mkdir -p "$R/mnt/us/documents/kdev-app.sh.sdr" "$R/var/local/mesquite/io.github.rorar.kindledevkit"
echo 12 >"$STATE/fl"
$L light 3 >/dev/null
sh "$PKG_DIR/uninstall.sh" >/dev/null 2>&1
rc=$?
check "uninstall.sh ends with 0" '[ "$rc" = 0 ]'
check "uninstall ends the keep-awake mode" 'prevent_is 0 && $L status | grep -qx "awake=off"'
check "uninstall brings back the light from before" '[ "$(cat "$STATE/fl")" = 12 ] && [ ! -f "$RUNDIR/light.user" ]'
check "uninstall removes scriptlets and their .sdr folders" '[ -z "$(ls "$R/mnt/us/documents" | grep "^kdev-")" ]'
check "uninstall removes the app" '[ ! -e "$WAF" ] && [ ! -e "$R/var/local/mesquite/io.github.rorar.kindledevkit" ] && grep -q "DELETE FROM properties WHERE handlerId=.io.github.rorar.kindledevkit" "$STATE/calls"'
check "uninstall keeps the settings" '[ -f "$R/mnt/us/kindle-devkit/settings.txt" ]'

# ---------------------------------------------------------------- upgrade from 0.4.0

setup upgrade04
D=$R/mnt/us/documents
mkdir -p "$R/mnt/us/kindle-devkit" "$D/kdev-awake-on.sh.sdr"
# What 0.4.0 left: its settings (no quick_actions, no remember) and entries.
printf 'lang=de\nbattery_min=20\n' >"$SETTINGS"
printf '#!/bin/sh\n# Name: Dev: keep awake on (4 h)\n' >"$D/kdev-awake-on.sh"
printf '#!/bin/sh\n# Name: Dev: keep awake off\n' >"$D/kdev-awake-off.sh"
cp "$PKG_DIR/scriptlets/kdev-app.sh" "$D/"
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
check "an upgrade from 0.4.0 keeps the two quick actions it had" '[ "$(ls "$D" | tr "\n" " ")" = "kdev-app.sh kdev-awake-4h.sh kdev-awake-off.sh " ]'
check "the old entry kdev-awake-on.sh and its .sdr folder are gone" '[ ! -e "$D/kdev-awake-on.sh" ] && [ ! -e "$D/kdev-awake-on.sh.sdr" ]'
check "the upgrade writes that choice into the settings and keeps the rest" 'grep -qx "quick_actions=awake-4h,awake-off" "$SETTINGS" && grep -qx "lang=de" "$SETTINGS" && grep -qx "battery_min=20" "$SETTINGS"'
check "the upgrade leaves remember off and writes no job" '[ "$(lib get remember)" = off ] && [ ! -e "$R/etc/upstart/kindle-devkit.conf" ]'
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
check "a second upgrade does not change the choice again" '[ "$(grep -c "^quick_actions=" "$SETTINGS")" = 1 ]'
$L quick off >/dev/null
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
check "quick_actions=off stays off over an upgrade" '[ "$(ls "$D")" = kdev-app.sh ]'

# ---------------------------------------------------------------- remember

setup remember
for c in reboot poweroff; do printf '#!/bin/sh\necho "%s $*" >>"$STATE/calls"\n' "$c" >"$R/stubs/$c"; done
chmod 755 "$R/stubs/"*
JOB=$R/etc/upstart/kindle-devkit.conf
SF=$R/mnt/us/kindle-devkit/state.txt
mkdir -p "$R/mnt/us/kindle-devkit"
sv() { sed -n "s/^$1=//p" "$SF" 2>/dev/null; }
# reboot_sim: what a restart does to kindle-devkit: tmpfs and processes gone.
reboot_sim() {
    cleanup_watchers
    rm -rf "$RUNDIR"
    echo 0 >"$STATE/prevent"
}
echo 15 >"$STATE/fl"
$L awake-on inf >/dev/null
check "with remember=off nothing is remembered" '[ ! -e "$SF" ] && [ ! -e "$JOB" ]'
$L awake-off >/dev/null
$L remember on >"$R/out"
check "remember on writes the autostart job with boot-restore" '[ -f "$JOB" ] && grep -q "setsid sh \"\$L\" boot-restore " "$JOB" && grep -q "/etc/upstart/kindle-devkit.conf" "$R/out"'
check "remember on writes the state at once" '[ "$(sv awake)" = off ] && [ "$(lib get remember)" = on ]'
check "status shows remember and the job" '$L status | grep -qx "remember=on" && $L status | grep -qx "autostart=on"'
$L awake-on inf >"$R/out"
check "awake-on inf says that the mode comes back after a restart" 'grep -q "after a restart it stays awake again" "$R/out"'
check "awake-on inf is remembered" '[ "$(sv awake)" = inf ] && [ "$(sv awake_label)" = inf ]'
$L awake-on 1h >/dev/null
check "a timed mode is remembered with its end" '[ "$(sv awake)" = "until $(cat "$RUNDIR/awake.until")" ] && [ "$(sv awake_label)" = 1h ]'
$L light 3 >/dev/null
check "a light change remembers the user level" '[ "$(sv light_user)" = 15 ]'
$L awake-off >/dev/null
check "awake-off is remembered, and the light level is back" '[ "$(sv awake)" = off ] && [ -z "$(sv light_user)" ] && [ "$(cat "$STATE/fl")" = 15 ]'
check "the state file is written whole, with no leftovers" '[ "$(ls "$R/mnt/us/kindle-devkit" | tr "\n" " ")" = "settings.txt state.txt " ]'
$L awake-on 2s >/dev/null
sleep 4
check "the end of a mode by time is remembered" '[ "$(sv awake)" = off ]'

# A restart while infinite runs, with the light of the mode at 0.
lib set_setting light_awake off
$L awake-on inf >/dev/null
check "before the restart: infinite, light 0, user level 15" '[ "$(cat "$STATE/fl")" = 0 ] && [ "$(sv light_user)" = 15 ]'
reboot_sim
$L boot-restore
sleep 1
check "boot-restore brings back infinite keep-awake" 'prevent_is 1 && $L status | grep -qx "awake_mode=infinite" && kill -0 "$(cat "$RUNDIR/watch.pid")" 2>/dev/null'
check "boot-restore brings back the light of the mode and the user level" '[ "$(cat "$STATE/fl")" = 0 ] && [ "$(cat "$RUNDIR/light.user")" = 15 ] && [ "$(sv light_user)" = 15 ]'
check "boot-restore keeps the state" '[ "$(sv awake)" = inf ]'
$L awake-off >/dev/null
check "after awake-off the light is back at the user level" '[ "$(cat "$STATE/fl")" = 15 ]'
lib set_setting light_awake keep

# A timed mode: back with the same end, never longer.
$L awake-on 1h >/dev/null
END=$(cat "$RUNDIR/awake.until")
reboot_sim
$L boot-restore
check "a timed mode whose end lies ahead comes back with the same end" '[ "$(cat "$RUNDIR/awake.until")" = "$END" ] && [ "$(cat "$RUNDIR/awake.label")" = 1h ] && prevent_is 1'
reboot_sim
printf 'awake=until %s\nawake_label=1h\nlight_user=\n' "$(( $(date +%s) - 60 ))" >"$SF"
$L boot-restore
check "a timed mode that ended while the Kindle was off stays off" 'prevent_is 0 && $L status | grep -qx "awake=off" && [ "$(sv awake)" = off ] && grep -q "ended while the Kindle was off" "$RUNDIR/kindle-devkit.log"'
printf 'awake=until %s\nawake_label=1h\n' "$(( $(date +%s) + 90000 ))" >"$SF"
$L boot-restore
check "an end more than 24 h ahead is not restored" 'prevent_is 0 && [ "$(sv awake)" = off ]'
printf 'awake=until 12;reboot\nawake_label=$(id)\nlight_user=99\n' >"$SF"
echo 7 >"$STATE/fl"
: >"$STATE/calls"
$L boot-restore
check "a damaged state file starts nothing and leaves the light" 'prevent_is 0 && [ "$(cat "$STATE/fl")" = 7 ] && ! grep -q "reboot\|flIntensity" "$STATE/calls"'
echo 15 >"$STATE/fl"
printf 'awake=inf\nawake_label=inf\nlight_user=9\n' >"$SF"
echo '{"battInfo":[{"type":"PRIMARY","cap":5,"charging":false}]}' >"$STATE/batt"
$L boot-restore
check "the battery guard also applies at boot; the light still comes back" 'prevent_is 0 && [ "$(cat "$STATE/fl")" = 9 ] && [ "$(sv awake)" = off ]'
echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}]}' >"$STATE/batt"

# powerd late or missing; kill switch; remember switched off by hand.
printf 'awake=inf\nawake_label=inf\nlight_user=\n' >"$SF"
echo forever >"$STATE/powerd_down"
KDEV_BOOT_WAIT=2 $L boot-restore
rc=$?
check "boot-restore gives up when powerd does not answer in time" '[ "$rc" = 1 ] && prevent_is 0 && [ "$(sv awake)" = inf ] && grep -q "powerd did not answer within 2s" "$RUNDIR/kindle-devkit.log"'
echo 2 >"$STATE/powerd_down"
KDEV_BOOT_WAIT=10 $L boot-restore
check "boot-restore waits for powerd and then restores" 'prevent_is 1 && $L status | grep -qx "awake_mode=infinite"'
rm -f "$STATE/powerd_down"
reboot_sim
touch "$R/mnt/us/kindle-devkit/NO_AUTOSTART"
$L boot-restore
check "the kill switch NO_AUTOSTART stops boot-restore" 'prevent_is 0 && [ -f "$JOB" ] && grep -q "kill switch" "$RUNDIR/kindle-devkit.log" && $L status | grep -qx "no_autostart=true"'
rm -f "$R/mnt/us/kindle-devkit/NO_AUTOSTART"
lib set_setting remember off
$L boot-restore
check "boot-restore with remember=off (edited by hand) removes job and state" 'prevent_is 0 && [ ! -e "$JOB" ] && [ ! -e "$SF" ]'
check "boot-restore runs from the job: the job calls it" '$L remember on >/dev/null && grep -q "boot-restore" "$JOB"'

# power reboot keeps the remembered mode, so it comes back after the start.
export KDEV_POWER_DELAY=0 KDEV_POWER_WAIT=1
$L awake-on inf >/dev/null
$L power reboot >/dev/null
_n=0; while lib power_pending && [ "$_n" -lt 10 ]; do sleep 1; _n=$((_n + 1)); done
check "power reboot ends the mode but keeps the remembered state" 'prevent_is 0 && [ "$(sv awake)" = inf ] && grep -q "^reboot" "$STATE/calls"'
reboot_sim
$L boot-restore
check "after power reboot the mode comes back" '$L status | grep -qx "awake_mode=infinite"'
unset KDEV_POWER_DELAY KDEV_POWER_WAIT

# remember off, and a job that cannot be written
$L remember off >"$R/out"
check "remember off removes job and state, the mode keeps running" '[ ! -e "$JOB" ] && [ ! -e "$SF" ] && prevent_is 1 && grep -q "removed" "$R/out"'
check "remember with a bad value is refused" '$L remember maybe >/dev/null; [ $? = 2 ] && [ "$(lib get remember)" = off ]'
if [ "$(id -u)" != 0 ]; then
    touch "$STATE/mntroot_fail"
    $L remember on >"$R/out"
    rc=$?
    check "remember on fails cleanly when the job cannot be written" '[ "$rc" = 1 ] && [ "$(lib get remember)" = off ] && [ ! -e "$JOB" ] && [ ! -e "$SF" ] && grep -q "stays off" "$R/out"'
    rm -f "$STATE/mntroot_fail"
else
    skip "remember: a job that cannot be written" "a user other than root"
fi

# install and uninstall
$L remember on >/dev/null
lib ak_remove_upstart_job
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
check "install writes a missing job again when remember=on" '[ -f "$JOB" ]'
sh "$PKG_DIR/uninstall.sh" upgrade >/dev/null 2>&1
check "uninstall.sh upgrade keeps job and state" '[ -f "$JOB" ] && [ -f "$SF" ]'
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
sh "$PKG_DIR/uninstall.sh" >/dev/null 2>&1
check "a full uninstall removes job and state, the settings stay" '[ ! -e "$JOB" ] && [ ! -e "$SF" ] && [ -f "$SETTINGS" ]'
$L awake-off >/dev/null

# ---------------------------------------------------------------- quick actions and reset

setup reset
D=$R/mnt/us/documents
SF=$R/mnt/us/kindle-devkit/state.txt
JOB=$R/etc/upstart/kindle-devkit.conf
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
$L quick awake-1h,refresh >"$R/out"
check "quick LIST puts the chosen entries into the library" '[ "$(ls "$D" | tr "\n" " ")" = "kdev-app.sh kdev-awake-1h.sh kdev-refresh.sh " ] && grep -qx "quick_actions=awake-1h,refresh" "$SETTINGS"'
check "quick asks the library to rescan" 'grep -q "doFullScan" "$STATE/calls"'
$L quick on >/dev/null
check "quick on puts all six into the library" '[ "$(ls "$D" | wc -l)" = 7 ]'
check "quick with an unknown action is refused" '$L quick awake-2h >/dev/null; [ $? = 2 ] && $L quick "on;reboot" >/dev/null; [ $? = 2 ] && grep -qx "quick_actions=on" "$SETTINGS"'
lib set_setting lang de
lib set_setting battery_min 30
lib set_setting light_dim_after 5
echo 15 >"$STATE/fl"
$L remember on >/dev/null
$L awake-on inf >/dev/null
$L light 3 >/dev/null
$L reset >"$R/out"
check "reset ends keep-awake and brings back the light" 'prevent_is 0 && $L status | grep -qx "awake=off" && [ "$(cat "$STATE/fl")" = 15 ] && [ ! -f "$RUNDIR/light.user" ]'
check "reset makes settings.txt new from settings.default and keeps the language" '[ "$(grep -v "^lang=" "$SETTINGS")" = "$(grep -v "^lang=" "$PKG_DIR/settings.default")" ] && grep -qx "lang=de" "$SETTINGS"'
check "reset removes the remembered state and the autostart job" '[ ! -e "$SF" ] && [ ! -e "$JOB" ]'
check "reset leaves only the app entry in the library" '[ "$(ls "$D")" = kdev-app.sh ]'
check "reset reports in the language of the settings" 'grep -q "zurückgesetzt" "$R/out"'
lib set_setting lang auto
$L reset >/dev/null
check "reset with lang=auto keeps auto" 'grep -qx "lang=auto" "$SETTINGS"'

# ---------------------------------------------------------------- dialogs

setup dialogs
JOB=$R/etc/upstart/kindle-devkit.conf
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
# A framebuffer of 40 x 30 pixels (stride 48) with a pattern, and a test
# dialog at 8,6 of 20 x 12 whose fingerprint is rows 2-5, columns 3-12.
mkdir -p "$R/sys/class/graphics/fb0" "$R/dev/input" "$R/var/log" "$R/proc/bus/input"
echo 48 >"$R/sys/class/graphics/fb0/stride"
echo 0,0 >"$R/sys/class/graphics/fb0/pan"
awk 'BEGIN { for (i = 0; i < 48 * 30; i++) printf "%c", 65 + (i * 7) % 26 }' >"$R/fb"
export KDEV_FB_DEV="$R/fb" KDEV_DIALOG_SETTLE=0 KDEV_DIALOG_STABLE=0 KDEV_DIALOG_GAP=0
FP=$( (r=8; while [ $r -lt 12 ]; do dd if="$R/fb" bs=1 skip=$((r * 48 + 11)) count=10 2>/dev/null; r=$((r + 1)); done) | md5sum | cut -d" " -f1)
# The screen after the dialog closed: other pixels in its title.
cp "$R/fb" "$STATE/fb.closed"
printf 'ZZZZ' | dd of="$STATE/fb.closed" bs=1 seek=$((9 * 48 + 12)) conv=notrunc 2>/dev/null
export KDEV_KNOWN_DIALOGS="test-auto auto kppmodal 20 12 8 6 3 2 10 4 $FP 5 7
test-manual manual pillowalert 20 12 8 6 3 2 10 4 $FP 6 8"
MODAL='     0x1a0002e "L:D_N:overlay_AKB:true_ID:com.lab126.KPPMainApp_A:Modal Window_LB:ON_FS:D_M:true_owner:com.lab126.KPPMainApp_S:-1_KIWI:Modal Window": ("KPPMainApp" "KPPMainApp")  20x12+8+6  +8+6  MapState=IsViewable'
ALERT='     0xe00021 "L:D_N:pillowAlert_ID:system_PILLOW:simple-alert_M:true_SE:simpleAlertShow": ("pillowd" "Pillowd")  20x12+8+6  +8+6  MapState=IsViewable'
APPWIN='     0x1a00025 "L:A_N:application_AKB:true_ASR:true_ID:com.lab126.KPPMainApp_A:KPPMainApp_WS:true_WT:true_PC:T_O:UD_SHOWT1:200_S:-1": ("KPPMainApp" "KPPMainApp")  1072x1347+0+101  +0+101  MapState=IsViewable'
# xwininfo prints $STATE/windows; a tap (a write to the touch device) closes
# the dialog unless $STATE/sticky exists. With $STATE/flicker_from N, the
# N-th and every later call also lists a window that moves (an app opens).
# usleep (between finger down and up) draws the closed screen.
cat >"$R/stubs/xwininfo" <<'EOS'
#!/bin/sh
echo "xwininfo $*" >>"$STATE/calls"
n=$(( $(cat "$STATE/xcount" 2>/dev/null || echo 0) + 1 )); echo $n >"$STATE/xcount"
if [ -s "$KT_ROOT/dev/input/event2" ] && [ ! -f "$STATE/sticky" ]; then grep -v "_M:true" "$STATE/windows"; else cat "$STATE/windows"; fi
if [ -f "$STATE/flicker_from" ] && [ "$n" -ge "$(cat "$STATE/flicker_from")" ]; then
    echo "     0x99 \"L:A_N:toast_ID:test.toast\": (\"t\" \"t\")  10x10+$n+0  +$n+0  MapState=IsViewable"
fi
EOS
printf '#!/bin/sh\n[ -f "$STATE/sticky" ] || cp "$STATE/fb.closed" "$KDEV_FB_DEV"\nexit 0\n' >"$R/stubs/usleep"
chmod 755 "$R/stubs/xwininfo" "$R/stubs/usleep"
# initctl: "status JOB" prints $STATE/job_JOB, else start/running; start
# and restart set the job running.
cat >"$R/stubs/initctl" <<'EOS'
#!/bin/sh
echo "initctl $*" >>"$STATE/calls"
case "$1" in
    status) if [ -f "$STATE/job_$2" ]; then cat "$STATE/job_$2"
            else case "$2" in x|lab126_gui|framework|kb|pillow) echo "$2 start/running, process 1" ;; *) echo "$2 stop/waiting" ;; esac; fi ;;
    start|restart) echo "$2 start/running, process 2" >"$STATE/job_$2" ;;
esac
exit 0
EOS
chmod 755 "$R/stubs/initctl"
find_now() { lib eval 'dlg_snapshot; dlg_find'; }
xcalls() { grep -c "^xwininfo" "$STATE/calls" 2>/dev/null; }
cat >"$R/proc/bus/input/devices" <<'EOS'
I: Bus=0019 Vendor=0000 Product=0000 Version=0000
N: Name="bd71827-power"
H: Handlers=kbd event1

I: Bus=0018 Vendor=dead Product=beef Version=28bb
N: Name="goodix-ts"
H: Handlers=event2

EOS
: >"$R/dev/input/event2"
printf '%s\n%s\n' "$APPWIN" "${MODAL%IsViewable}IsUnMapped" >"$STATE/windows"
check "fb_sum sums a rectangle of the framebuffer" '[ "$(lib fb_sum 11 8 10 4)" = "$FP" ]'
check "fb_sum adds the pan offset" 'echo 0,2 >"$R/sys/class/graphics/fb0/pan"; [ "$(lib fb_sum 11 6 10 4)" = "$FP" ]; rc=$?; echo 0,0 >"$R/sys/class/graphics/fb0/pan"; [ $rc = 0 ]'
check "no modal window: dismiss says none (exit 1) and taps nothing" 'out=$($L dismiss); [ $? = 1 ] && [ "$out" = none ] && [ ! -s "$R/dev/input/event2" ]'
printf '%s\n%s\n' "$APPWIN" "$MODAL" >"$STATE/windows"
check "dlg_find knows the dialog by place and pixels" '[ "$(find_now)" = "known test-auto auto 13 13 11 8 10 4 $FP" ]'
printf '%s\n%s\n' "$APPWIN" "$(printf '%s' "$MODAL" | sed "s/20x12+8+6/20x12+9+6/")" >"$STATE/windows"
check "another place makes it unknown" '[ "$(find_now)" = "unknown kppmodal 20 12 9 6" ]'
printf '%s\n' "$MODAL" >"$STATE/windows"
cp "$R/fb" "$R/fb.good"
printf 'Z' | dd of="$R/fb" bs=1 seek=$((9 * 48 + 15)) conv=notrunc 2>/dev/null
check "one other pixel in the title makes it unknown" '[ "$(find_now)" = "unknown kppmodal 20 12 8 6" ]'
check "an unknown dialog is not tapped (exit 2)" 'out=$($L dismiss); [ $? = 2 ] && [ "$out" = "unknown kppmodal 20 12 8 6" ] && [ ! -s "$R/dev/input/event2" ]'
cp "$R/fb.good" "$R/fb"
check "touch_dev is the device X uses, else the one named -ts" 'printf "[ 29.3] (II) multitouch: devname: goodix-ts\n" >"$R/var/log/Xorg.0.log"; [ "$(lib touch_dev)" = "$R/dev/input/event2" ] && rm -f "$R/var/log/Xorg.0.log" && [ "$(lib touch_dev)" = "$R/dev/input/event2" ] && [ "$(KDEV_TOUCH_DEV=/x lib touch_dev)" = /x ]'
n0=$(xcalls)
$L dismiss >"$R/out"; rc=$?
check "dismiss taps a known dialog and reports it (exit 0)" '[ $rc = 0 ] && [ "$(cat "$R/out")" = "dismissed test-auto" ]'
check "dismiss looks twice and once more right before the tap; after it only the pixels are checked" '[ "$(xcalls)" = $((n0 + 3)) ] && grep -q "dismiss test-auto: tap at 13,13 (x.restarts 0, Xorg" "$RUNDIR/kindle-devkit.log"'
# The tap: slot 0, a tracking id, x 13, y 13, sync; then slot 0, id -1, sync.
EVS=$(od -An -v -tu2 -w16 "$R/dev/input/event2" | awk '{ print $5, $6, ($8 == 65535 ? -1 : $7) }' | tr '\n' ',')
check "the tap is multitouch protocol B at the button" 'case "$EVS" in "3 47 0,3 57 "*",3 53 13,3 54 13,0 0 0,3 47 0,3 57 -1,0 0 0,") true ;; *) false ;; esac'
# tids_ok FILE: every ABS_MT_TRACKING_ID (type 3, code 57) written to FILE
# is -1 (finger up) or 0..15, and there is one finger up per finger down.
# Amazon's multitouch.so indexes arrays of 16 entries with the id without
# a range check; kindle-devkit 0.7.0 sent "seconds % 30000 + 1", which
# wrote into the X server heap (the X crashes of 2026-12-13/14).
tids_ok() {
    od -An -v -tu2 -w16 "$1" | awk '$5 == 3 && $6 == 57 {
        if ($7 == 65535 && $8 == 65535) up++; else if ($8 == 0 && $7 <= 15) down++; else bad++
    } END { if (bad == 0 && down > 0 && down == up) exit 0; exit 1 }'
}
tids_downs() { od -An -v -tu2 -w16 "$1" | awk '$5 == 3 && $6 == 57 && $8 == 0' | wc -l | tr -d ' '; }
check "the tap's tracking id is 0-15 (the driver's arrays have 16 entries)" 'tids_ok "$R/dev/input/event2"'
# The same at any time of day: the stand-in date gives times at which the
# formula of 0.7.0 gave 1, 15, 16, 4242, 30000 and the id of a device tap.
: >"$R/dev/input/event2"
for t in 0 14 15 4241 29999 1797191497; do
    printf '#!/bin/sh\necho %s\n' "$t" >"$R/stubs/date"; chmod 755 "$R/stubs/date"
    lib touch_tap 541 786
done
rm -f "$R/stubs/date"
check "touch_tap: every tracking id is 0-15 or -1, whatever the time" 'tids_ok "$R/dev/input/event2" && [ "$(tids_downs "$R/dev/input/event2")" = 6 ]'
check "touch_tap sends nothing if TOUCH_TAP_ID is out of range" ': >"$R/dev/input/event2"; ! lib eval "TOUCH_TAP_ID=16; touch_tap 1 1" && ! lib eval "TOUCH_TAP_ID=4242; touch_tap 1 1" && ! lib eval "TOUCH_TAP_ID=-1; touch_tap 1 1" && [ ! -s "$R/dev/input/event2" ]'
cp "$R/fb.good" "$R/fb"
: >"$R/dev/input/event2"
check "each dismissal is logged and counted" 'grep -q "dialog dismissed: test-auto" "$RUNDIR/kindle-devkit.log" && [ "$(cat "$RUNDIR/dialogs.count")" = 1 ] && grep -q " test-auto$" "$RUNDIR/dialogs.last"'
check "status shows the setting, the watcher and the count" '$L status | grep -qx "auto_dismiss_dialogs=off" && $L status | grep -qx "dialog_watcher=off" && $L status | grep -qx "dialogs_dismissed=1" && $L status | grep -q "^dialog_last=.* test-auto$"'
cp "$R/fb.good" "$R/fb"
: >"$R/dev/input/event2"
touch "$STATE/sticky"
$L dismiss >"$R/out"; rc=$?
check "a dialog that stays: two taps, then failed (exit 3)" '[ $rc = 3 ] && [ "$(cat "$R/out")" = "failed test-auto" ] && [ "$(od -An -v -tu2 -w16 "$R/dev/input/event2" | awk "\$6 == 57 && \$7 != 65535" | wc -l)" = 2 ] && tids_ok "$R/dev/input/event2" && grep -q "dialog did not close: test-auto" "$RUNDIR/kindle-devkit.log"'
rm -f "$STATE/sticky"
: >"$R/dev/input/event2"
# The one-shot dismiss keeps the safety rules of the watcher (kdev dismiss
# is what agents use; the watcher is off by default).
cp "$R/fb.good" "$R/fb"
echo 1 >"$STATE/flicker_from"; : >"$STATE/xcount"
$L dismiss >"$R/out"; rc=$?
check "dismiss: no tap while the windows change (exit 4, wait changing)" '[ $rc = 4 ] && [ "$(cat "$R/out")" = "wait changing" ] && [ ! -s "$R/dev/input/event2" ] && grep -q "dismiss: not now, the screen changed" "$RUNDIR/kindle-devkit.log"'
echo 3 >"$STATE/flicker_from"; : >"$STATE/xcount"
$L dismiss >"$R/out"; rc=$?
check "dismiss: no tap when the windows change right before the tap" '[ $rc = 4 ] && [ "$(cat "$R/out")" = "wait changing" ] && [ ! -s "$R/dev/input/event2" ] && grep -q "dismiss test-auto: not now, the windows changed just before the tap" "$RUNDIR/kindle-devkit.log"'
rm -f "$STATE/flicker_from"
printf '%s\n' "lab126_gui start/pre-start" >"$STATE/job_lab126_gui"
$L dismiss >"$R/out"; rc=$?
check "dismiss: no tap while the user interface starts (wait ui)" '[ $rc = 4 ] && [ "$(cat "$R/out")" = "wait ui" ] && [ ! -s "$R/dev/input/event2" ]'
rm -f "$STATE/job_lab126_gui"
( i=0; while [ $i -lt 40 ]; do printf ' 70:   %s  GPIO  goodix-ts\n' "$i" >"$R/proc/interrupts"; i=$((i + 1)); sleep 0.1; done ) &
( export KDEV_FINGER_WAIT=1; $L dismiss >"$R/out" ); rc=$?
wait
rm -f "$R/proc/interrupts"
check "dismiss: no tap while a finger touches the screen (wait finger)" '[ $rc = 4 ] && [ "$(cat "$R/out")" = "wait finger" ] && [ ! -s "$R/dev/input/event2" ]'
check "dismiss: no rate limit (it is asked for once)" '( export KDEV_DIALOG_GAP=20 KDEV_DIALOG_PER_HOUR=0; [ "$($L dismiss)" = "dismissed test-auto" ] ) && [ -s "$R/dev/input/event2" ]'
: >"$R/dev/input/event2"
printf '%s\n' "$ALERT" >"$STATE/windows"
cp "$R/fb.good" "$R/fb"
check "the watcher (auto) skips a manual dialog" '[ "$(lib dlg_dismiss auto)" = "skipped test-manual" ] && [ ! -s "$R/dev/input/event2" ]'
check "dismiss app-error leaves a dialog that is not Application Error" '[ "$($L dismiss app-error)" = "skipped test-manual" ] && [ ! -s "$R/dev/input/event2" ]'
check "dismiss refuses another filter" '$L dismiss all >/dev/null 2>&1; [ $? = 2 ]'
check "dismiss closes a manual dialog" '[ "$($L dismiss)" = "dismissed test-manual" ] && [ -s "$R/dev/input/event2" ]'
: >"$R/dev/input/event2"
cp "$R/fb.good" "$R/fb"
printf '%s\n%s\n' "$APPWIN" "$MODAL" >"$STATE/windows"
echo com.lab126.KPPMainApp >"$STATE/active_app"
# One look of the watcher: two looks DLG_STABLE apart, the window list once
# more right before the tap.
: >"$STATE/calls"
lib dlg_watch_once
check "watcher: a still screen is tapped after two looks and one check right before" '[ -s "$R/dev/input/event2" ] && [ "$(xcalls)" = 3 ] && grep -q "dialog dismissed: test-auto (auto)" "$RUNDIR/kindle-devkit.log"'
EVS=$(od -An -v -tu2 -w16 "$R/dev/input/event2" | awk '{ print $5, $6, ($8 == 65535 ? -1 : $7) }' | tr '\n' ',')
check "watcher: the tap is at the button" 'case "$EVS" in "3 47 0,3 57 "*",3 53 13,3 54 13,0 0 0,3 47 0,3 57 -1,0 0 0,") true ;; *) false ;; esac && tids_ok "$R/dev/input/event2"'
check "watcher: the decision is logged with the app and the windows" 'grep -q "dialog seen: test-auto; app com.lab126.KPPMainApp; windows: application@com.lab126.KPPMainApp 1072x1347+0+101 overlay@com.lab126.KPPMainApp 20x12+8+6$" "$RUNDIR/kindle-devkit.log" && grep -q "dialog test-auto: tap at 13,13 (x.restarts 0, Xorg" "$RUNDIR/kindle-devkit.log"'
cp "$R/fb.good" "$R/fb"; : >"$R/dev/input/event2"
echo 1 >"$STATE/flicker_from"; : >"$STATE/xcount"
lib dlg_watch_once
check "watcher: no tap while the windows change (an app opens or closes)" '[ ! -s "$R/dev/input/event2" ] && grep -q "dialog test-auto: not tapped, the screen changed (windows: .*toast@test.toast" "$RUNDIR/kindle-devkit.log"'
echo 3 >"$STATE/flicker_from"; : >"$STATE/xcount"
lib dlg_watch_once
check "watcher: no tap when the windows change right before the tap" '[ ! -s "$R/dev/input/event2" ] && grep -q "not tapped, the windows changed just before the tap" "$RUNDIR/kindle-devkit.log"'
rm -f "$STATE/flicker_from"
printf '%s\n' "lab126_gui stop/waiting" >"$STATE/job_lab126_gui"
lib dlg_watch_once
check "watcher: no tap while the user interface is stopped" '[ ! -s "$R/dev/input/event2" ]'
printf '%s\n' "lab126_gui start/pre-start" >"$STATE/job_lab126_gui"
lib dlg_watch_once
check "watcher: no tap while the user interface starts" '[ ! -s "$R/dev/input/event2" ]'
rm -f "$STATE/job_lab126_gui"
touch "$R/tmp/shutdown_in_progress"
lib dlg_watch_once
check "watcher: no tap during a shutdown" '[ ! -s "$R/dev/input/event2" ]'
rm -f "$R/tmp/shutdown_in_progress"
( export KDEV_DIALOG_GAP=20; lib dlg_watch_once )
check "watcher: at most one tap per 20 s" '[ ! -s "$R/dev/input/event2" ] && grep -q "not tapped, tap limit (one per 20s, 10 per hour)" "$RUNDIR/kindle-devkit.log"'
( export KDEV_DIALOG_PER_HOUR=1; lib dlg_watch_once )
check "watcher: at most DLG_PER_HOUR taps per hour" '[ ! -s "$R/dev/input/event2" ] && grep -q "tap limit (one per 0s, 1 per hour)" "$RUNDIR/kindle-devkit.log"'
# A real finger on the screen (the touch interrupts count up): no tap.
( i=0; while [ $i -lt 40 ]; do printf ' 70:   %s  GPIO  goodix-ts\n' "$i" >"$R/proc/interrupts"; i=$((i + 1)); sleep 0.1; done ) &
( export KDEV_FINGER_WAIT=1; lib dlg_watch_once )
wait
check "watcher: no tap while a finger touches the screen" '[ ! -s "$R/dev/input/event2" ] && grep -q "dialog test-auto: not tapped, a finger touches the screen" "$RUNDIR/kindle-devkit.log"'
rm -f "$R/proc/interrupts"
check "watcher: the taps of the last hour are kept" '[ "$(wc -l <"$RUNDIR/dialogs.taps")" -ge 1 ] && echo 5 >>"$RUNDIR/dialogs.taps" && lib dlg_tap_note && ! grep -qx 5 "$RUNDIR/dialogs.taps"'
rm -f "$RUNDIR/dialogs.taps"
cp "$R/fb.good" "$R/fb"; : >"$R/dev/input/event2"
export KDEV_DIALOG_INTERVAL=1
$L dialogs on >"$R/out"
check "dialogs on: setting, autostart job and watcher" 'grep -qx "auto_dismiss_dialogs=on" "$SETTINGS" && [ -f "$JOB" ] && grep -q "boot-restore" "$JOB" && lib dialog_watcher_running'
n=0; while [ ! -s "$R/dev/input/event2" ] && [ $n -lt 10 ]; do sleep 1; n=$((n + 1)); done
check "the watcher closes the dialog by itself" '[ -s "$R/dev/input/event2" ] && grep -q "dialog dismissed: test-auto (auto)" "$RUNDIR/kindle-devkit.log"'
$L dialogs off >/dev/null
sleep 1
check "dialogs off stops the watcher and removes the job (remember off)" '! lib dialog_watcher_running && [ ! -f "$JOB" ] && grep -qx "auto_dismiss_dialogs=off" "$SETTINGS"'
$L remember on >/dev/null
$L dialogs on >/dev/null
$L remember off >/dev/null
check "remember off keeps the job while dialogs are on" '[ -f "$JOB" ] && [ ! -f "$R/mnt/us/kindle-devkit/state.txt" ]'
lib stop_dialog_watcher
rm -f "$RUNDIR/dialogs.pid"
$L boot-restore
check "boot-restore starts the dialog watcher and keeps the job" 'lib dialog_watcher_running && [ -f "$JOB" ] && [ ! -f "$R/mnt/us/kindle-devkit/state.txt" ]'
check "dialogs with a bad value is refused" '$L dialogs maybe >/dev/null; [ $? = 2 ]'
sh "$PKG_DIR/uninstall.sh" upgrade >/dev/null 2>&1
check "an upgrade stops the old watcher" '! lib dialog_watcher_running'
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
check "install starts it again (setting on)" 'lib dialog_watcher_running'
$L reset >/dev/null
sleep 1
check "reset stops the watcher and sets the setting off" '! lib dialog_watcher_running && grep -qx "auto_dismiss_dialogs=off" "$SETTINGS" && [ ! -f "$JOB" ]'
touch "$STATE/mntroot_fail"
$L dialogs on >"$R/out"; rc=$?
check "dialogs on without a writable job stays off (exit 1)" '[ $rc = 1 ] && grep -qx "auto_dismiss_dialogs=off" "$SETTINGS" && ! lib dialog_watcher_running'
rm -f "$STATE/mntroot_fail"
unset KDEV_FB_DEV KDEV_DIALOG_SETTLE KDEV_KNOWN_DIALOGS KDEV_DIALOG_INTERVAL
# shellcheck source=/dev/null
kd() { ( . "$PKG_DIR/lib.sh"; printf '%s\n' "$KNOWN_DIALOGS" ); }
check "the known dialogs of the package: 4 lines of 14 fields, md5 sums, auto or manual" '[ "$(kd | wc -l)" = 4 ] && [ "$(kd | awk "NF == 14 && \$12 ~ /^[0-9a-f]{32}\$/ && (\$2 == \"auto\" || \$2 == \"manual\")" | wc -l)" = 4 ]'
cleanup_watchers

# ---------------------------------------------------------------- UI guard

setup uiguard
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
JOB=$R/etc/upstart/kindle-devkit.conf
cat >"$R/stubs/initctl" <<'EOS'
#!/bin/sh
echo "initctl $*" >>"$STATE/calls"
case "$1" in
    status) if [ -f "$STATE/job_$2" ]; then cat "$STATE/job_$2"
            else case "$2" in x|lab126_gui|framework|kb|pillow) echo "$2 start/running, process 1" ;; *) echo "$2 stop/waiting" ;; esac; fi ;;
    start|restart) echo "$2 start/running, process 2" >"$STATE/job_$2" ;;
esac
exit 0
EOS
printf '#!/bin/sh\ncat "$STATE/ps" 2>/dev/null\nexit 0\n' >"$R/stubs/ps"
chmod 755 "$R/stubs/initctl" "$R/stubs/ps"
mkdir -p "$R/var/log" "$R/var/run/upstart"
printf '%s\n' "261213:151000 lxinit[3114]: I main:stopped:pid=3178,signal=0, status=0x6:" \
    "261213:151001 init.exe: framework main process (5291) terminated with status 1" \
    "261213:151007 system: I x_monitor:restart:: job=x " >"$R/var/log/messages"
printf '%s\n' "[ 74959.739] Segmentation fault at address 0x316" >"$R/var/log/Xorg.0.log.old"
export KDEV_UI_GRACE=0 KDEV_UI_X_GRACE=0
UIS=$RUNDIR/ui.state
XR=$R/var/run/upstart/x.restarts
down() { echo "$1 stop/waiting" >"$STATE/job_$1"; }
up() { rm -f "$STATE/job_$1"; }
crashes() { _cn=0; for _c in "$R/mnt/us/kindle-devkit/"crash-*.log; do [ -f "$_c" ] && _cn=$((_cn + 1)); done; echo "$_cn"; }
starts() { grep -c "^initctl start lab126_gui" "$STATE/calls" 2>/dev/null; }
echo "ui_watchdog=on" >>"$SETTINGS"
lib ui_guard_check
check "ui guard: the running UI and x.restarts are noted" '[ "$(cat "$UIS")" = running ] && [ "$(cat "$RUNDIR/ui.xrestarts")" = 0 ] && [ "$(crashes)" = 0 ]'
# A stop without an X crash (someone stopped the interface): log only.
down lab126_gui
lib ui_guard_check
check "ui guard: a stop is noted with its time, no log yet" 'grep -q "^down [0-9]" "$UIS" && [ "$(crashes)" = 0 ]'
lib ui_guard_check
check "ui guard: still stopped after the grace time: a crash log" '[ "$(crashes)" = 1 ] && grep -q "^crashed " "$UIS" && grep -q "ui guard: lab126_gui down, framework running since .*; crash log .*crash-" "$RUNDIR/kindle-devkit.log"'
for CL in "$R/mnt/us/kindle-devkit/"crash-*.log; do break; done
check "ui guard: the crash log has the jobs, x.restarts, the X log and the messages" 'grep -qx "reason=lab126_gui=down framework=running" "$CL" && grep -qx "job_lab126_gui=lab126_gui stop/waiting" "$CL" && grep -qx "x_restarts=0" "$CL" && grep -q "Segmentation fault at address 0x316" "$CL" && grep -q "x_monitor:restart" "$CL" && grep -qx "ui_watchdog=on" "$CL"'
lib ui_guard_check
check "ui guard: a stop without an X crash is not restarted, one log" '[ "$(starts)" = 0 ] && [ "$(crashes)" = 1 ]'
check "status names the newest crash log" '$L status | grep -qx "ui_watchdog=on" && $L status | grep -q "^ui_crash_last=.*crash-.*\.log$" && ! $L status | grep -q "^x_restarts="'
up lab126_gui
lib ui_guard_check
check "ui guard: back to running is logged" '[ "$(cat "$UIS")" = running ] && grep -q "ui guard: the user interface runs again" "$RUNDIR/kindle-devkit.log"'
# An X crash: x_monitor restarted X (x.restarts 1), lab126_gui stays down.
echo 1 >"$XR"
down lab126_gui
lib ui_guard_check
check "ui guard: an X crash is seen by x.restarts" 'grep -q "^xcrash [0-9]" "$UIS" && grep -q "ui guard: X was restarted (x.restarts 1), lab126_gui stopped" "$RUNDIR/kindle-devkit.log" && [ "$(starts)" = 0 ]'
echo "  1234 root  luajit ./reader.lua" >"$STATE/ps"
lib ui_guard_check
lib ui_guard_check
check "watchdog: X crash logged, no restart while KOReader runs, said once" '[ "$(crashes)" = 2 ] && [ "$(starts)" = 0 ] && [ "$(grep -c "ui watchdog: no restart, KOReader runs" "$RUNDIR/kindle-devkit.log")" = 1 ]'
CL=$(grep -l "reason=X crashed" "$R/mnt/us/kindle-devkit/"crash-*.log | head -n 1)
check "the crash log of an X crash says so" 'grep -qx "reason=X crashed (x.restarts 1): lab126_gui=down framework=running" "$CL" && grep -qx "x_restarts=1" "$CL"'
rm -f "$STATE/ps"
echo "ota-update start/running, process 9" >"$STATE/job_ota-update"
lib ui_guard_check
check "watchdog: no restart during a firmware update" '[ "$(starts)" = 0 ] && grep -q "ui watchdog: no restart, a firmware update runs" "$RUNDIR/kindle-devkit.log"'
rm -f "$STATE/job_ota-update"
touch "$R/mnt/us/DONT_START_FRAMEWORK"
lib ui_guard_check
check "watchdog: no restart with DONT_START_FRAMEWORK" '[ "$(starts)" = 0 ]'
rm -f "$R/mnt/us/DONT_START_FRAMEWORK"
lib ui_guard_check
check "watchdog: starts lab126_gui after an X crash" '[ "$(starts)" = 1 ] && grep -q "ui watchdog: starting lab126_gui" "$RUNDIR/kindle-devkit.log" && grep -q "^restarted " "$UIS"'
lib ui_guard_check
check "after the restart the UI runs and x.restarts is the new base" '[ "$(cat "$UIS")" = running ] && [ "$(cat "$RUNDIR/ui.xrestarts")" = 1 ]'
# Three more X crashes in the hour: restarts 2 and 3, the 4th is refused.
for i in 2 3 4; do echo "$i" >"$XR"; down lab126_gui; lib ui_guard_check; lib ui_guard_check; up lab126_gui; lib ui_guard_check; done
check "watchdog: at most 3 restarts per hour" '[ "$(starts)" = 3 ] && grep -q "ui watchdog: no restart, 3 restarts in the last hour" "$RUNDIR/kindle-devkit.log"'
check "status shows how often X restarted" '$L status | grep -qx "x_restarts=4"'
sed -i "s/^ui_watchdog=on$/ui_watchdog=off/" "$SETTINGS"
rm -f "$RUNDIR/ui.restarts"
echo 5 >"$XR"; down lab126_gui; lib ui_guard_check; lib ui_guard_check
check "with ui_watchdog=off an X crash is only logged" '[ "$(starts)" = 3 ] && grep -q "^xcrashed " "$UIS"'
echo "ui_watchdog=on" >>"$SETTINGS"
lib ui_guard_check
check "switched on later, the watchdog restarts the waiting UI" '[ "$(starts)" = 4 ]'
up lab126_gui; lib ui_guard_check
check "ui guard: only the newest 10 crash logs are kept" 'n=0; while [ $n -lt 12 ]; do touch -t 202601010000 "$R/mnt/us/kindle-devkit/crash-2026010100$n.log"; n=$((n + 1)); done; lib ui_crash_log test 0 >/dev/null; [ "$(crashes)" = 10 ]'
rm -f "$UIS" "$RUNDIR/ui.restarts" "$RUNDIR/ui.xrestarts"
down lab126_gui
lib ui_guard_check; lib ui_guard_check
check "ui guard: a stop it never saw running (the boot) is no crash" '[ ! -s "$UIS" ] && [ "$(crashes)" = 10 ]'
up lab126_gui; lib ui_guard_check; down lab126_gui; echo 6 >"$XR"
touch "$R/tmp/shutdown_in_progress"
lib ui_guard_check; lib ui_guard_check
check "ui guard: nothing during a shutdown" '[ "$(cat "$UIS")" = running ]'
rm -f "$R/tmp/shutdown_in_progress"
up lab126_gui
rm -f "$STATE/calls"
sed -i "/^ui_watchdog=/d" "$SETTINGS"
check "ui-watchdog with a bad value is refused" '$L ui-watchdog maybe >/dev/null; [ $? = 2 ]'
$L ui-watchdog on >"$R/out"
check "ui-watchdog on: setting, autostart job and watcher" 'grep -qx "ui_watchdog=on" "$SETTINGS" && [ -f "$JOB" ] && lib dialog_watcher_running && grep -q "watchdog" "$R/out"'
check "the watcher logs both settings" 'n=0; while ! grep -q "dialog watcher on (auto_dismiss_dialogs=off, ui_watchdog=on)" "$RUNDIR/kindle-devkit.log" && [ $n -lt 10 ]; do sleep 1; n=$((n + 1)); done; [ $n -lt 10 ]'
$L ui-watchdog off >/dev/null
sleep 1
check "ui-watchdog off stops the watcher and removes the job" '! lib dialog_watcher_running && [ ! -f "$JOB" ] && grep -qx "ui_watchdog=off" "$SETTINGS"'
# The keep-awake watcher runs the guard too.
rm -f "$UIS" "$R/mnt/us/kindle-devkit/"crash-*.log
: >"$RUNDIR/kindle-devkit.log"
$L awake-on 1h >/dev/null
sleep 2
down lab126_gui
n=0; while [ "$(crashes)" = 0 ] && [ $n -lt 10 ]; do sleep 1; n=$((n + 1)); done
check "the keep-awake watcher writes a crash log too" '[ $n -lt 10 ] && grep -q "ui guard: lab126_gui down" "$RUNDIR/kindle-devkit.log"'
$L awake-off >/dev/null
up lab126_gui
unset KDEV_UI_GRACE KDEV_UI_X_GRACE
cleanup_watchers

# ---------------------------------------------------------------- defaults

setup defaults
cp "$REPO/package/settings.default" "$REPO/package/lib.sh" "$R/pkg/"
JOB=$R/etc/upstart/kindle-devkit.conf
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
check "shipped defaults: ui_watchdog on, crash_capture off" 'grep -qx "ui_watchdog=on" "$SETTINGS" && grep -qx "crash_capture=off" "$SETTINGS" && lib get ui_watchdog | grep -qx on'
check "a new install writes the autostart job and starts the watcher (watchdog)" '[ -f "$JOB" ] && lib dialog_watcher_running'
$L reset >/dev/null
sleep 1
check "reset keeps the watchdog on" 'grep -qx "ui_watchdog=on" "$SETTINGS" && [ -f "$JOB" ] && lib dialog_watcher_running'
cleanup_watchers

# ---------------------------------------------------------------- crash capture

setup capture
JOB=$R/etc/upstart/kindle-devkit.conf
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
mkdir -p "$R/proc/sys/kernel"
printf 'core\n' >"$R/proc/sys/kernel/core_pattern"
cp "$R/proc/sys/kernel/core_pattern" "$STATE/cp.before"
export KDEV_CORE_PATTERN="$R/proc/sys/kernel/core_pattern"
CP=$KDEV_CORE_PATTERN
check "crash capture is off by default and changes nothing" '$L crash-capture status | grep -qx "crash_capture=off" && cmp -s "$CP" "$STATE/cp.before"'
check "crash-capture with a bad value is refused" '$L crash-capture maybe >/dev/null; [ $? = 2 ]'
$L crash-capture on >"$R/out"
check "crash-capture on: saves core_pattern, sets the pipe, writes the job" '[ "$(cat "$CP")" = "|$PKG_DIR/corecatch.sh %p %e %s %c %t %P %u %g %h" ] && cmp -s "$R/mnt/us/kindle-devkit/core_pattern.saved" "$STATE/cp.before" && [ -f "$JOB" ] && grep -q "core_pattern" "$R/out"'
check "status says the pipe is ours" '$L status | grep -qx "core_pattern=ours" && $L status | grep -qx "cores=0"'
$L crash-capture on >/dev/null
check "a second on keeps the first saved setting" 'cmp -s "$R/mnt/us/kindle-devkit/core_pattern.saved" "$STATE/cp.before"'
# The handler: cores of Xorg are kept (gzip), the newest 3.
H="$PKG_DIR/corecatch.sh"
mkdir -p "$STATE/proc/77"
for i in 1 2 3 4; do
    printf 'ELF-core-%s' "$i" | KDEV_DATA_DIR="$R/mnt/us/kindle-devkit" sh "$H" 7$i Xorg 11 0 100 7$i 0 0 kindle
    sleep 1
done
check "handler: a core of Xorg is kept gzipped, the newest 3" '[ "$(ls "$R/mnt/us/kindle-devkit/cores/" | grep -c "^Xorg-.*-sig11-pid7[0-9]\.core\.gz$")" = 3 ] && gunzip -c "$(ls -t "$R/mnt/us/kindle-devkit/cores/"*.core.gz | head -n 1)" | grep -q "ELF-core-4"'
check "handler: a size cap holds" 'head -c 300000 /dev/urandom | KDEV_DATA_DIR="$R/mnt/us/kindle-devkit" KDEV_CORE_MAX=1000 sh "$H" 99 Xorg 11 0 100 99 0 0 k; [ "$(wc -c <"$(ls -t "$R/mnt/us/kindle-devkit/cores/"*.core.gz | head -n 1)")" -le 1000 ]'
mkdir -p "$STATE/proc/55/cwd"
printf 'other' | KDEV_DATA_DIR="$R/mnt/us/kindle-devkit" KDEV_PROC="$STATE/proc" sh "$H" 55 cvm 6 0 100 55 0 0 k
check "handler: another program with core limit 0 gets no core, as before" '[ ! -e "$STATE/proc/55/cwd/core" ] && [ "$(ls "$R/mnt/us/kindle-devkit/cores/" | grep -c cvm)" = 0 ]'
printf 'other' | KDEV_DATA_DIR="$R/mnt/us/kindle-devkit" KDEV_PROC="$STATE/proc" sh "$H" 55 cvm 6 3 100 55 0 0 k
check "handler: with a limit it writes the previous file name, cut at the limit" '[ "$(cat "$STATE/proc/55/cwd/core")" = oth ]'
printf '#!/bin/sh\necho "$*" >"$STATE/prevpipe.args"; cat >"$STATE/prevpipe.core"\n' >"$STATE/prev.sh"; chmod 755 "$STATE/prev.sh"
printf '|%s %%p %%e %%s %%%%\n' "$STATE/prev.sh" >"$R/mnt/us/kindle-devkit/core_pattern.saved.test"
check "handler: a previous pipe handler gets the core and its fields" 'cp "$R/mnt/us/kindle-devkit/core_pattern.saved" "$STATE/saved.keep"; cp "$R/mnt/us/kindle-devkit/core_pattern.saved.test" "$R/mnt/us/kindle-devkit/core_pattern.saved"; printf "abc" | KDEV_DATA_DIR="$R/mnt/us/kindle-devkit" sh "$H" 55 cvm 6 0 100 55 0 0 k; rc=$?; cp "$STATE/saved.keep" "$R/mnt/us/kindle-devkit/core_pattern.saved"; [ $rc = 0 ] && [ "$(cat "$STATE/prevpipe.args")" = "55 cvm 6 %" ] && [ "$(cat "$STATE/prevpipe.core")" = abc ]'
$L crash-capture off >"$R/out"
check "crash-capture off: core_pattern byte for byte as before, saved copy gone" 'cmp -s "$CP" "$STATE/cp.before" && [ ! -f "$R/mnt/us/kindle-devkit/core_pattern.saved" ] && grep -qx "crash_capture=off" "$SETTINGS"'
$L crash-capture on >/dev/null
printf '|/usr/bin/other %%p\n' >"$CP"
$L crash-capture off >/dev/null
check "off leaves a setting someone else made since" '[ "$(cat "$CP")" = "|/usr/bin/other %p" ]'
printf 'core\n' >"$CP"
$L crash-capture on >/dev/null
printf 'core\n' >"$CP"
$L boot-restore >/dev/null 2>&1
check "boot-restore sets the pipe again (the kernel forgot it)" 'case "$(cat "$CP")" in "|"*corecatch.sh*) true ;; *) false ;; esac && [ -f "$JOB" ]'
sh "$PKG_DIR/uninstall.sh" upgrade >/dev/null 2>&1
check "an upgrade puts core_pattern back while the files change" 'cmp -s "$CP" "$STATE/cp.before"'
sh "$PKG_DIR/install.sh" upgrade >/dev/null 2>&1
check "the install after it sets the pipe again" 'case "$(cat "$CP")" in "|"*corecatch.sh*) true ;; *) false ;; esac'
$L reset >/dev/null
check "reset turns the capture off and restores core_pattern" 'cmp -s "$CP" "$STATE/cp.before" && grep -qx "crash_capture=off" "$SETTINGS"'
$L crash-capture on >/dev/null
sh "$PKG_DIR/uninstall.sh" >/dev/null 2>&1
check "uninstall restores core_pattern" 'cmp -s "$CP" "$STATE/cp.before"'
chmod a-w "$CP"
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
$L crash-capture on >"$R/out"; rc=$?
check "on without a writable core_pattern stays off (exit 1)" '[ $rc = 1 ] && grep -qx "crash_capture=off" "$SETTINGS" && cmp -s "$CP" "$STATE/cp.before"'
chmod u+w "$CP"
unset KDEV_CORE_PATTERN
cleanup_watchers

# ---------------------------------------------------------------- app server

setup server
export AK_TOKEN=0123456789abcdef AK_PORT=45000 AK_API="$PKG_DIR/app/api.sh"
SERVER=$PKG_DIR/appkit/server.sh
req() {
    # req TARGET [EXTRA HEADER] prints the response of server.sh
    { printf 'GET %s HTTP/1.1\r\nHost: %s\r\n' "$1" "${HOST_HDR:-127.0.0.1:45000}"
      [ -n "${2:-}" ] && printf '%s\r\n' "$2"
      printf '\r\n'; } | sh "$SERVER"
}
code() { req "$@" | head -n 1 | cut -d" " -f2; }
body() { req "$@" | tail -n 1; }
T="t=$AK_TOKEN"
check "status with token answers 200" '[ "$(code "/api/status?$T")" = 200 ]'
body "/api/status?$T" >"$R/status.json"
check "status is JSON with the fields of the app" 'grep -q "^{\"ok\":true,\"package\":\"$(lib package_version)\",\"lang\":\"en\"" "$R/status.json" && grep -q "\"awake\":false" "$R/status.json" && grep -q "\"battery\":65,\"charging\":false" "$R/status.json"'
if command -v python3 >/dev/null 2>&1; then
    check "status parses as JSON" 'python3 -I -c "import json,sys; json.load(open(sys.argv[1]))" "$R/status.json"'
else
    skip "app server: status parses as JSON" "python3"
fi
check "the answer has the right Content-Length" '[ "$(req "/api/status?$T" | sed -n "s/^Content-Length: \([0-9]*\).*/\1/p")" = "$(body "/api/status?$T" | wc -c | tr -d " ")" ]'
check "a wrong token is refused" '[ "$(code "/api/status?t=ffff")" = 403 ]'
check "a missing token is refused" '[ "$(code "/api/status")" = 403 ]'
check "a token with extra characters is refused" '[ "$(code "/api/status?t=${AK_TOKEN}x")" = 403 ]'
check "a request with an Origin header is refused" '[ "$(code "/api/status?$T" "Origin: http://evil.example")" = 403 ]'
HOST_HDR=evil.example:45000
check "a foreign Host header is refused" '[ "$(code "/api/status?$T")" = 403 ]'
HOST_HDR=127.0.0.1:45001
check "another port in the Host header is refused" '[ "$(code "/api/status?$T")" = 403 ]'
HOST_HDR=""
check "POST is refused" '[ "$(printf "POST /api/status?%s HTTP/1.1\r\nHost: 127.0.0.1:45000\r\n\r\n" "$T" | sh "$SERVER" | head -n 1 | cut -d" " -f2)" = 405 ]'
check "an unknown action is refused" '[ "$(code "/api/reboot?$T")" = 404 ]'
check "an action with odd characters is refused" '[ "$(code "/api/status;reboot?$T")" = 404 ]'
check "a path outside /api is refused" '[ "$(code "/etc/passwd?$T")" = 404 ]'

check "awake 1h answers 200 with the new status" 'body "/api/awake?d=1h&$T" | grep -q "\"awake\":true,\"infinite\":false,\"label\":\"1h\",\"left_s\":3[56][0-9][0-9]"'
check "the keep-awake mode really runs" 'prevent_is 1 && kill -0 "$(cat "$RUNDIR/watch.pid")" 2>/dev/null'
check "awake inf answers infinite" 'body "/api/awake?d=inf&$T" | grep -q "\"infinite\":true,\"label\":\"inf\",\"left_s\":null"'
check "a custom duration of 90m works" '[ "$(code "/api/awake?d=90m&$T")" = 200 ] && [ "$(cat "$RUNDIR/awake.label")" = 90m ]'
check "a duration over 24 h is refused" '[ "$(code "/api/awake?d=25h&$T")" = 400 ] && [ "$(code "/api/awake?d=1441m&$T")" = 400 ]'
check "a duration of 0 is refused" '[ "$(code "/api/awake?d=0m&$T")" = 400 ]'
check "a duration in seconds is refused" '[ "$(code "/api/awake?d=30s&$T")" = 400 ]'
check "a duration with shell characters is refused" '[ "$(code "/api/awake?d=1h;reboot&$T")" = 400 ] && [ "$(code "/api/awake?d=\$(reboot)&$T")" = 400 ]'
check "a missing duration is refused" '[ "$(code "/api/awake?$T")" = 400 ]'
check "the mode is unchanged after refused requests" '[ "$(cat "$RUNDIR/awake.label")" = 90m ]'
check "awake-until 1800 answers 200" 'body "/api/awake-until?at=1800&$T" | grep -q "\"label\":\"until 18:00\".*\"until_hm\":\"18:00\",\"until_day\":\"\(today\|tomorrow\)\""'
check "awake-until 2460 is refused" '[ "$(code "/api/awake-until?at=2460&$T")" = 400 ]'
check "awake-until with a colon is refused" '[ "$(code "/api/awake-until?at=18:00&$T")" = 400 ]'
check "awake-until with 3 digits is refused" '[ "$(code "/api/awake-until?at=930&$T")" = 400 ]'
check "awake-off answers 200 and ends the mode" 'body "/api/awake-off?$T" | grep -q "\"awake\":false" && prevent_is 0'
check "set lang=de works" '[ "$(code "/api/set?k=lang&v=de&$T")" = 200 ] && grep -qx "lang=de" "$SETTINGS"'
check "the status follows the language" 'body "/api/status?$T" | grep -q "\"lang\":\"de\",\"lang_setting\":\"de\""'
check "set battery_min=20 works" 'body "/api/set?k=battery_min&v=20&$T" | grep -q "\"battery_min\":\"20\"" && grep -qx "battery_min=20" "$SETTINGS"'
check "set battery_min=off works" '[ "$(code "/api/set?k=battery_min&v=off&$T")" = 200 ]'
check "set of an invalid value is refused" '[ "$(code "/api/set?k=battery_min&v=17&$T")" = 400 ] && [ "$(code "/api/set?k=lang&v=xx&$T")" = 400 ]'
check "set of another key is refused" '[ "$(code "/api/set?k=reboot&v=1&$T")" = 400 ] && [ "$(code "/api/set?v=1&$T")" = 400 ]'
check "the settings file holds only allowed values" '! grep -q "reboot\|17\|xx" "$SETTINGS"'
code "/api/set?k=battery_min&v=30&$T" >/dev/null
echo '{"battInfo":[{"type":"PRIMARY","cap":25,"charging":false}]}' >"$STATE/batt"
check "awake with a low battery answers 409 battery" '[ "$(code "/api/awake?d=1h&$T")" = 409 ] && body "/api/awake?d=1h&$T" | grep -q "\"error\":\"battery\"" && prevent_is 0'
echo '{"battInfo":[{"type":"PRIMARY","cap":25,"charging":true}]}' >"$STATE/batt"
check "while charging the low battery does not matter" '[ "$(code "/api/awake?d=1h&$T")" = 200 ]'
code "/api/awake-off?$T" >/dev/null
echo 192.0.2.17 >"$STATE/ip"
echo 4242 >"$STATE/pidof"
mkdir -p "$R/proc/4242"
printf 'dropbear\000-p\00022\000' >"$R/proc/4242/cmdline"
echo 15 >"$STATE/fl"
check "status reports the light" 'body "/api/status?$T" | grep -q "\"light\":15,\"light_max\":24,\"light_user\":null,\"light_dimmed\":false,\"light_awake\":\"keep\",\"light_dim_after\":\"off\",\"light_dim\":\"0\",\"touch_detect\":false"'
check "light?v=4 sets the light" 'body "/api/light?v=4&$T" | grep -q "\"light\":4,\"light_max\":24,\"light_user\":15"'
check "light?v=restore brings it back" 'body "/api/light?v=restore&$T" | grep -q "\"light\":15,\"light_max\":24,\"light_user\":null"'
check "light?v=25 and light without v are refused" '[ "$(code "/api/light?v=25&$T")" = 400 ] && [ "$(code "/api/light?$T")" = 400 ] && [ "$(code "/api/light?v=4;reboot&$T")" = 400 ]'
code "/api/awake?d=inf&$T" >/dev/null
check "set light_awake=off during keep-awake turns the light off at once" 'body "/api/set?k=light_awake&v=off&$T" | grep -q "\"light\":0,\"light_max\":24,\"light_user\":15"'
check "set light_awake=keep during keep-awake brings it back" 'body "/api/set?k=light_awake&v=keep&$T" | grep -q "\"light\":15,"'
check "set light_dim_after and light_dim work" '[ "$(code "/api/set?k=light_dim_after&v=5&$T")" = 200 ] && [ "$(code "/api/set?k=light_dim&v=2&$T")" = 200 ] && grep -qx "light_dim_after=5" "$SETTINGS" && grep -qx "light_dim=2" "$SETTINGS"'
check "invalid light settings are refused" '[ "$(code "/api/set?k=light_dim_after&v=2&$T")" = 400 ] && [ "$(code "/api/set?k=light_awake&v=25&$T")" = 400 ] && [ "$(code "/api/set?k=light_dim&v=on&$T")" = 400 ]'
code "/api/awake-off?$T" >/dev/null
check "status reports Wi-Fi and SSH" 'body "/api/status?$T" | grep -q "\"wifi_ip\":\"192.0.2.17\",\"ssh\":true,\"ssh_port\":\"22\""'
check "status reports remember, autostart and quick actions" 'body "/api/status?$T" | grep -q "\"remember\":\"off\",\"autostart\":false,\"no_autostart\":false,\"quick_actions\":\"\",\"auto_dismiss_dialogs\":\"off\",\"dialogs_dismissed\":0,\"dialog_last\":\"\",\"ui_watchdog\":\"off\",\"x_restarts\":0,\"crash_capture\":\"off\"}$"'
SJOB=$R/etc/upstart/kindle-devkit.conf
check "set remember=on writes the job and answers the new status" 'body "/api/set?k=remember&v=on&$T" | grep -q "\"remember\":\"on\",\"autostart\":true," && [ -f "$SJOB" ] && [ -f "$R/mnt/us/kindle-devkit/state.txt" ]'
check "set remember with another value is refused" '[ "$(code "/api/set?k=remember&v=yes&$T")" = 400 ] && [ -f "$SJOB" ]'
check "set remember=off removes job and state" 'body "/api/set?k=remember&v=off&$T" | grep -q "\"remember\":\"off\",\"autostart\":false," && [ ! -e "$SJOB" ] && [ ! -e "$R/mnt/us/kindle-devkit/state.txt" ]'
if [ "$(id -u)" != 0 ]; then
    touch "$STATE/mntroot_fail"
    check "a job that cannot be written answers 500 autostart and leaves remember off" '[ "$(code "/api/set?k=remember&v=on&$T")" = 500 ] && body "/api/set?k=remember&v=on&$T" | grep -q "\"error\":\"autostart\"" && grep -qx "remember=off" "$SETTINGS" && [ ! -e "$SJOB" ]'
    rm -f "$STATE/mntroot_fail"
else
    skip "app server: a job that cannot be written" "a user other than root"
fi
check "quick?v=LIST installs the chosen entries" 'body "/api/quick?v=awake-inf,ui-restart&$T" | grep -q "\"quick_actions\":\"awake-inf,ui-restart\"," && [ -f "$R/mnt/us/documents/kdev-awake-inf.sh" ] && [ -f "$R/mnt/us/documents/kdev-ui-restart.sh" ] && [ ! -e "$R/mnt/us/documents/kdev-awake-1h.sh" ]'
check "quick?v=on lists all six in the status" 'body "/api/quick?v=on&$T" | grep -q "\"quick_actions\":\"awake-1h,awake-4h,awake-inf,awake-off,refresh,ui-restart\",\"auto_dismiss_dialogs\""'
check "quick with a bad or missing value is refused" '[ "$(code "/api/quick?v=reboot&$T")" = 400 ] && [ "$(code "/api/quick?$T")" = 400 ] && [ "$(code "/api/quick?v=on;id&$T")" = 400 ] && [ "$(code "/api/quick?v=awake-1h,,refresh&$T")" = 400 ]'
check "quick?v=off leaves only the app entry" 'body "/api/quick?v=off&$T" | grep -q "\"quick_actions\":\"\"," && [ "$(ls "$R/mnt/us/documents" | grep -c "^kdev-")" = 1 ]'
code "/api/set?k=remember&v=on&$T" >/dev/null
code "/api/awake?d=inf&$T" >/dev/null
check "reset answers the status after the reset" 'body "/api/reset?$T" | grep -q "\"awake\":false,.*\"battery_min\":\"15\",.*\"remember\":\"off\",\"autostart\":false," && grep -qx "lang=de" "$SETTINGS" && [ ! -e "$SJOB" ] && prevent_is 0'

# Jobs of the kit, with a test API that offers one long action.
cat >"$R/api-jobs.sh" <<'EOS'
. "$PKG_DIR/lib.sh"
app_route() {
    case "$1" in
        slow) start_job slow ;;
        jobs) reply "200 OK" "{\"ok\":true,$(job_fields)}" ;;
    esac
}
EOS
printf '#!/bin/sh\n[ "$1" = slow ] && { echo working; sleep 3; echo done; }\n' >"$R/launch-jobs.sh"
check "a job starts with 202" '[ "$(AK_API=$R/api-jobs.sh AK_LAUNCH=$R/launch-jobs.sh code "/api/slow?$T")" = 202 ]'
check "a second job while one runs answers 409" '[ "$(AK_API=$R/api-jobs.sh AK_LAUNCH=$R/launch-jobs.sh code "/api/slow?$T")" = 409 ]'
check "job_fields shows the running job" 'AK_API=$R/api-jobs.sh body "/api/jobs?$T" | grep -q "\"job\":\"slow\",\"job_running\":true,\"job_output\":\"working\""'
sleep 4
check "job_fields shows the result" 'AK_API=$R/api-jobs.sh body "/api/jobs?$T" | grep -q "\"job_running\":false,\"job_output\":\"working\\\\ndone\""'
check "the test API does not know the app actions" '[ "$(AK_API=$R/api-jobs.sh code "/api/status?$T")" = 404 ]'
unset AK_TOKEN AK_PORT AK_API

# ---------------------------------------------------------------- power

setup power
# Stand-ins: reboot, poweroff, initctl and eips only write down their call.
for c in reboot poweroff initctl eips; do
    printf '#!/bin/sh\necho "%s $*" >>"$STATE/calls"\n' "$c" >"$R/stubs/$c"
done
mkdir -p "$R/var/local/kmc/bin" "$R/mnt/us/kindle-devkit"
printf '#!/bin/sh\necho "fbink $*" >>"$STATE/calls"\n' >"$R/var/local/kmc/bin/fbink"
chmod 755 "$R/stubs/"* "$R/var/local/kmc/bin/fbink"
export KDEV_POWER_DELAY=2 KDEV_REFRESH_DELAY=1 KDEV_POWER_WAIT=2
# power_wait waits until the pending power action has finished.
power_wait() { _n=0; while lib power_pending && [ "$_n" -lt 20 ]; do sleep 1; _n=$((_n + 1)); done; }
# line_of TEXT: line number of the first call that contains TEXT (or 9999).
line_of() { _l=$(grep -n "$1" "$STATE/calls" | head -n 1 | cut -d: -f1); echo "${_l:-9999}"; }
sid_of() { awk '{print $6}' "/proc/$1/stat" 2>/dev/null; }
pw_fl_is() { [ "$(cat "$STATE/fl" 2>/dev/null || echo 15)" = "$1" ]; }

check "power with an unknown action is refused" '[ "$($L power bogus >"$R/out"; echo $?)" = 2 ] && grep -q "Unknown power action" "$R/out"'
check "power without an action is refused" '[ "$($L power >/dev/null; echo $?)" = 2 ]'
check "power with shell characters is refused" '[ "$($L power "reboot;id" >/dev/null; echo $?)" = 2 ] && [ "$($L power REBOOT >/dev/null; echo $?)" = 2 ]'
check "refused power actions run nothing" '[ ! -f "$STATE/calls" ] || ! grep -q "reboot\|poweroff\|initctl\|deviceRestart" "$STATE/calls"'

# reboot: keep-awake ends and the light comes back first
echo 15 >"$STATE/fl"
echo "light_awake=off" >"$SETTINGS"
$L awake-on inf >/dev/null
: >"$STATE/calls"
$L power reboot >"$R/out"
rc=$?
PW_PID=$(cat "$RUNDIR/power.pid" 2>/dev/null)
check "power reboot answers at once" '[ "$rc" = 0 ] && grep -q "restarts in 2 s" "$R/out"'
check "power reboot waits before it acts" '! grep -q "deviceRestart\|^reboot" "$STATE/calls" && prevent_is 1 && pw_fl_is 0'
check "a second power action while one is pending is refused" '[ "$($L power poweroff >"$R/out"; echo $?)" = 4 ] && grep -q "already pending" "$R/out"'
if [ -r "/proc/$$/stat" ]; then
    check "the power action runs detached in its own session" '[ -n "$(sid_of "$PW_PID")" ] && [ "$(sid_of "$PW_PID")" != "$(sid_of $$)" ]'
fi
power_wait
check "power reboot ends keep-awake" 'prevent_is 0 && $L status | grep -qx "awake=off" && [ ! -f "$RUNDIR/watch.pid" ]'
check "power reboot brings back the light" 'pw_fl_is 15 && [ ! -f "$RUNDIR/light.user" ]'
check "power reboot asks powerd to restart the Kindle" 'grep -q "lipc-set-prop com.lab126.powerd deviceRestart 1" "$STATE/calls"'
check "keep-awake ends and the light comes back before the restart" '[ "$(line_of "preventScreenSaver 0")" -lt "$(line_of deviceRestart)" ] && [ "$(line_of "flIntensity 15")" -lt "$(line_of deviceRestart)" ]'
check "without a shutdown after the wait, plain reboot follows" '[ "$(line_of deviceRestart)" -lt "$(line_of "^reboot")" ] && ! grep -q "^poweroff" "$STATE/calls"'
check "the finished power action leaves no pending state" '[ ! -f "$RUNDIR/power.pid" ]'

touch "$STATE/restart_works"
: >"$STATE/calls"
$L power reboot >/dev/null
power_wait
check "when powerd starts the shutdown, no second reboot follows" 'grep -q deviceRestart "$STATE/calls" && ! grep -q "^reboot" "$STATE/calls"'
rm -f "$STATE/restart_works" "$R/tmp/shutdown_in_progress"

# poweroff
echo 15 >"$STATE/fl"
$L awake-on 1h >/dev/null
: >"$STATE/calls"
$L power poweroff >"$R/out"
check "power poweroff answers at once" 'grep -q "shuts down in 2 s" "$R/out" && ! grep -q "^poweroff" "$STATE/calls" && prevent_is 1'
power_wait
check "power poweroff ends keep-awake and restores the light first" 'prevent_is 0 && pw_fl_is 15 && [ "$(line_of "preventScreenSaver 0")" -lt "$(line_of "^poweroff")" ] && [ "$(line_of "flIntensity 15")" -lt "$(line_of "^poweroff")" ]'
check "power poweroff runs poweroff, not reboot" 'grep -q "^poweroff" "$STATE/calls" && ! grep -q "^reboot\|deviceRestart" "$STATE/calls"'

# user interface and screen: keep-awake stays
rm -f "$SETTINGS"
$L awake-on inf >/dev/null
: >"$STATE/calls"
$L power ui >"$R/out"
power_wait
check "power ui restarts lab126_gui" 'grep -q "restarts in 2 s" "$R/out" && grep -qx "initctl restart lab126_gui" "$STATE/calls"'
check "power ui keeps keep-awake running" 'prevent_is 1 && $L status | grep -qx "awake=on" && ! grep -q "^reboot\|^poweroff\|deviceRestart" "$STATE/calls"'
check "power ui logs x.restarts and the Xorg PID before and after" 'grep -q "power ui: restarting lab126_gui (x.restarts 0, Xorg" "$RUNDIR/kindle-devkit.log" && grep -q "power ui: lab126_gui .* after [0-9]*s (x.restarts 0" "$RUNDIR/kindle-devkit.log"'
# X dies during the restart (2026-12-13 21:03): x_monitor starts X again,
# lab126_gui stays down; power ui starts it itself and writes a crash log.
cat >"$R/stubs/initctl" <<'EOS'
#!/bin/sh
echo "initctl $*" >>"$STATE/calls"
case "$1" in
    status) echo "$2 $(cat "$STATE/job_$2" 2>/dev/null || echo start/running)" ;;
    restart) [ "$2" = lab126_gui ] && { mkdir -p "$KT_ROOT/var/run/upstart"; echo 1 >"$KT_ROOT/var/run/upstart/x.restarts"; echo stop/waiting >"$STATE/job_lab126_gui"; } ;;
    start) echo start/running >"$STATE/job_$2" ;;
esac
exit 0
EOS
chmod 755 "$R/stubs/initctl"
: >"$STATE/calls"; : >"$RUNDIR/kindle-devkit.log"
KDEV_UI_WATCH=2 KDEV_UI_SETTLE=0 $L power ui >/dev/null
_n=0; while lib power_pending && [ "$_n" -lt 30 ]; do sleep 1; _n=$((_n + 1)); done
check "X crashed during power ui: lab126_gui is started again at once, with a crash log" 'grep -q "power ui: X was restarted during the restart (x.restarts 1)" "$RUNDIR/kindle-devkit.log" && grep -qx "initctl start lab126_gui" "$STATE/calls" && grep -q "power ui: crash log .*crash-" "$RUNDIR/kindle-devkit.log" && ls "$R/mnt/us/kindle-devkit"/crash-*.log >/dev/null 2>&1 && grep -q "power ui: lab126_gui running after" "$RUNDIR/kindle-devkit.log"'
rm -f "$KT_ROOT/var/run/upstart/x.restarts" "$STATE"/job_*
printf '#!/bin/sh\necho "initctl $*" >>"$STATE/calls"\n' >"$R/stubs/initctl"
chmod 755 "$R/stubs/initctl"
: >"$STATE/calls"
$L power refresh >"$R/out"
power_wait
check "power refresh flashes the screen with fbink" 'grep -q "refreshes in 1 s" "$R/out" && grep -qx "fbink -q -f -s" "$STATE/calls"'
check "power refresh keeps keep-awake running" 'prevent_is 1 && $L status | grep -qx "awake=on"'
rm -f "$R/var/local/kmc/bin/fbink"
mkdir -p "$R/sys/class/graphics/fb0"
echo "U:1072x1448p-0" >"$R/sys/class/graphics/fb0/modes"
: >"$STATE/calls"
$L power refresh >/dev/null
power_wait
check "without fbink, power refresh uses eips with the screen size" 'grep -qx "eips -s w=1072,h=1448 -f" "$STATE/calls"'
$L awake-off >/dev/null

# the app server
export AK_TOKEN=0123456789abcdef AK_PORT=45000 AK_API="$PKG_DIR/app/api.sh"
SERVER=$PKG_DIR/appkit/server.sh
T="t=$AK_TOKEN"
: >"$STATE/calls"
check "power with an unknown value is refused" '[ "$(code "/api/power?v=bogus&$T")" = 400 ] && [ "$(code "/api/power?v=REBOOT&$T")" = 400 ] && [ "$(code "/api/power?v=halt&$T")" = 400 ]'
check "power without a value is refused" '[ "$(code "/api/power?$T")" = 400 ] && [ "$(code "/api/power?v=&$T")" = 400 ]'
check "power with shell characters is refused" '[ "$(code "/api/power?v=reboot;id&$T")" = 400 ] && [ "$(code "/api/power?v=\$(reboot)&$T")" = 400 ]'
check "power without the token is refused" '[ "$(code "/api/power?v=reboot")" = 403 ] && [ "$(code "/api/power?v=reboot" "Origin: http://evil.example")" = 403 ]'
check "refused power requests run nothing" '[ ! -f "$RUNDIR/power.pid" ] && ! grep -q "reboot\|poweroff\|deviceRestart" "$STATE/calls"'
$L awake-on inf >/dev/null
: >"$STATE/calls"
req "/api/power?v=reboot&$T" >"$R/resp"
check "power?v=reboot answers 202 before anything happens" 'head -n 1 "$R/resp" | grep -q "^HTTP/1.0 202" && tail -n 1 "$R/resp" | grep -qx "{\"ok\":true,\"power\":\"reboot\"}" && ! grep -q "deviceRestart\|^reboot" "$STATE/calls" && prevent_is 1'
check "a second power request while one is pending answers 409 busy" '[ "$(code "/api/power?v=poweroff&$T")" = 409 ] && body "/api/power?v=ui&$T" | grep -q "\"error\":\"busy\""'
power_wait
check "the reboot of the app ends keep-awake, then restarts" 'prevent_is 0 && [ "$(line_of "preventScreenSaver 0")" -lt "$(line_of deviceRestart)" ] && grep -q "^reboot" "$STATE/calls"'
check "power?v=refresh and power?v=ui answer 202" '[ "$(code "/api/power?v=refresh&$T")" = 202 ] && power_wait && [ "$(code "/api/power?v=ui&$T")" = 202 ]'
power_wait
unset AK_TOKEN AK_PORT AK_API KDEV_POWER_DELAY KDEV_REFRESH_DELAY KDEV_POWER_WAIT

# kdev on the computer (bash): the arguments are checked and reboot and
# poweroff ask first, all before kdev connects to a Kindle.
if command -v bash >/dev/null 2>&1 && env -u KINDLE_HOST true 2>/dev/null; then
    KD="env -u KINDLE_HOST -u KINDLE_TS_HOST -u KDEV_HOST_OVERRIDE KDEV_CONFIG=$R/no-config bash $REPO/host/kdev"
    check "kdev power refuses an unknown action" '$KD power halt 2>&1 | grep -q "usage: kdev power" && $KD power 2>&1 | grep -q "usage: kdev power" && $KD power reboot ui 2>&1 | grep -q "usage: kdev power"'
    check "kdev power reboot stops without a yes" 'out=$(echo n | $KD power reboot 2>&1); [ $? = 1 ] && echo "$out" | grep -q "Not confirmed" && ! echo "$out" | grep -q KINDLE_HOST'
    check "kdev power poweroff stops when nobody answers" 'out=$($KD power poweroff </dev/null 2>&1); [ $? = 1 ] && echo "$out" | grep -q "Not confirmed"'
    check "kdev power reboot -y and a yes go on to the Kindle" '$KD power reboot -y 2>&1 | grep -q "KINDLE_HOST is not set" && echo y | $KD power poweroff 2>&1 | grep -q "KINDLE_HOST is not set"'
    check "kdev power refresh does not ask" '$KD power refresh </dev/null 2>&1 | grep -q "KINDLE_HOST is not set"'
    check "kdev help lists the power commands" '$KD help | grep -q "kdev power reboot \[-y\]" && $KD help | grep -q "kdev power poweroff"'
    check "kdev reset stops without a yes" 'out=$(echo n | $KD reset 2>&1); [ $? = 1 ] && echo "$out" | grep -q "Not confirmed" && out=$($KD reset </dev/null 2>&1); [ $? = 1 ]'
    check "kdev reset -y and a yes go on to the Kindle" '$KD reset -y 2>&1 | grep -q "KINDLE_HOST is not set" && echo y | $KD reset 2>&1 | grep -q "KINDLE_HOST is not set"'
    check "kdev dismiss and dialogs check arguments" '$KD dismiss now 2>&1 | grep -q "usage: kdev dismiss" && $KD dialogs maybe 2>&1 | grep -q "usage: kdev dialogs" && $KD dismiss 2>&1 | grep -q "KINDLE_HOST is not set" && $KD help | grep -q "kdev dismiss"'
    check "kdev app and app reload check their arguments" '$KD app "a;b" 2>&1 | grep -q "usage: kdev app" && $KD app reload x y 2>&1 | grep -q "usage: kdev app" && $KD app reload kindle-tailscale 2>&1 | grep -q "KINDLE_HOST is not set" && $KD help | grep -q "kdev app reload \[ID\]"'
    check "kdev reset refuses other arguments" '$KD reset now 2>&1 | grep -q "usage: kdev reset"'
    check "kdev quick and remember check their arguments" '$KD quick "on;id" 2>&1 | grep -q "usage: kdev quick" && $KD quick awake-2h 2>&1 | grep -q "usage: kdev quick" && $KD quick 2>&1 | grep -q "usage: kdev quick" && $KD remember yes 2>&1 | grep -q "usage: kdev remember" && $KD quick awake-1h,refresh 2>&1 | grep -q "KINDLE_HOST is not set" && $KD remember on 2>&1 | grep -q "KINDLE_HOST is not set"'
    check "kdev help lists reset, remember and quick" '$KD help | grep -q "kdev reset \[-y\]" && $KD help | grep -q "kdev remember on|off" && $KD help | grep -q "kdev quick off|on|LIST"'
    # kdev update-test: arguments, plan and lock, all before the Kindle
    KU="env -u KINDLE_HOST -u KINDLE_TS_HOST -u KDEV_LOCK -u KDEV_UPDATE_TEST_REPO KDEV_CONFIG=$R/no-config KDEV_UPDATE_TEST_DIR=$R/ut bash $REPO/host/kdev"
    check "kdev update-test refuses a missing or bad app, step, option or version" 'for a in "" "a;b" "kindle-devkit bogus" "kindle-devkit check extra" "kindle-devkit --what" "kindle-devkit check --to 1.x" "kindle-devkit check --repo"; do out=$($KU update-test $a 2>&1); [ $? = 1 ] && echo "$out" | grep -q "usage: kdev update-test APP" || exit 1; done'
    check "kdev update-test setup needs the checkout of the app" 'out=$($KU update-test kindle-devkit setup --repo "$R/none" 2>&1); [ $? = 1 ] && echo "$out" | grep -q "no checkout of kindle-devkit at"'
    check "kdev update-test check without a setup fails before it connects" 'out=$($KU update-test kindle-tailscale check 2>&1); [ $? = 1 ] && echo "$out" | grep -q "no test planned for kindle-tailscale: run setup first" && echo "$out" | grep -q "== kindle-tailscale check: FAIL" && ! echo "$out" | grep -q KINDLE_HOST'
    KL="env -u KINDLE_HOST -u KINDLE_TS_HOST KDEV_CONFIG=$R/no-config KDEV_UPDATE_TEST_DIR=$R/ut KDEV_LOCK=$R/lock KDEV_LOCK_WAIT=0 bash $REPO/host/kdev"
    check "kdev update-test waits for a busy device lock and leaves it" 'mkdir "$R/lock" && out=$($KL update-test kindle-devkit restore 2>&1); [ $? = 1 ] && echo "$out" | grep -q "device lock busy" && [ -d "$R/lock" ] && rmdir "$R/lock"'
    check "kdev update-test takes and gives back a free lock" 'out=$($KL update-test kindle-devkit downgrade 2>&1); [ $? = 1 ] && echo "$out" | grep -q "run setup first" && [ ! -e "$R/lock" ]'
    check "kdev help lists update-test" '$KD help | grep -q "kdev update-test APP \[STEP\]"'
else
    skip "power: kdev on the computer" "bash and GNU env"
fi

# ---------------------------------------------------------------- app session

setup app
echo io.github.rorar.kindledevkit >"$STATE/active_app"
AK_AUTOTEST='b-off;rm' $L app >"$R/out" 2>&1
SESSION=$R/var/local/mesquite/kindle-devkit/session.js
check "app writes a session with port and 32-digit token" 'grep -Eq "^var AK_SESSION = \{\"port\": 4[0-9]{4}, \"token\": \"[0-9a-f]{32}\"" "$SESSION"'
check "app refuses an autotest value with odd characters" 'grep -q "\"autotest\": \"\"" "$SESSION"'
check "app server listens on 127.0.0.1 only" 'grep -q "tcpsvd -c 4 -E 127.0.0.1 4[0-9]* sh .*appkit/server.sh" "$STATE/calls"'
check "app asks the Kindle to open the app" 'grep -q "lipc-set-prop com.lab126.appmgrd start app://io.github.rorar.kindledevkit" "$STATE/calls"'
OLD_PID=$(cat "$RUNDIR/app-server.pid")
OLD_PORT=$(sed -n 's/.*"port": \([0-9]*\).*/\1/p' "$SESSION")
check "the app server runs" 'kill -0 "$OLD_PID" 2>/dev/null'
$L awake-on inf >/dev/null
echo com.lab126.booklet.home >"$STATE/active_app"
AK_WATCH_WAIT=1 $L app-watch "$OLD_PID" "$OLD_PORT" >/dev/null 2>&1
check "leaving the app removes the session" '[ ! -e "$SESSION" ]'
check "leaving the app stops the server" '! kill -0 "$OLD_PID" 2>/dev/null'
sleep 2
check "the infinite mode survives the app closing" 'prevent_is 1 && $L status | grep -qx "awake_mode=infinite"'
echo io.github.rorar.kindledevkit >"$STATE/active_app"
AK_AUTOTEST=b-custom,d-ok $L app >/dev/null 2>&1
check "app writes an allowed autotest list" 'grep -q "\"autotest\": \"b-custom,d-ok\"" "$SESSION"'
NEW_PID=$(cat "$RUNDIR/app-server.pid")
# app-reload: the next request of the page gets 205, exactly one.
NEW_TOKEN=$(sed -n 's/.*"token": "\([0-9a-f]*\)".*/\1/p' "$SESSION")
NEW_PORT=$(sed -n 's/.*"port": \([0-9]*\).*/\1/p' "$SESSION")
areq() { printf 'GET /api/status?t=%s&_=1 HTTP/1.1\r\nHost: 127.0.0.1:%s\r\n\r\n' "${1:-$NEW_TOKEN}" "$NEW_PORT" | AK_TOKEN=$NEW_TOKEN AK_PORT=$NEW_PORT AK_API="$PKG_DIR/app/api.sh" sh "$PKG_DIR/appkit/server.sh" | head -n 1 | cut -d" " -f2; }
( n=0; while [ ! -e "$RUNDIR/reload" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
  areq 0000 >"$R/reload.bad"; areq >"$R/reload.1"; areq >"$R/reload.2" ) &
AK_RELOAD_WAIT=5 $L app-reload >/dev/null 2>&1; RC=$?
wait
check "app-reload: a wrong token does not take the reload" '[ "$(cat "$R/reload.bad")" = 403 ]'
check "app-reload: the next request of the page gets 205, the one after it 200" '[ "$RC" = 0 ] && [ "$(cat "$R/reload.1")" = 205 ] && [ "$(cat "$R/reload.2")" = 200 ] && [ ! -e "$RUNDIR/reload" ]'
check "app-reload is logged" 'grep -q "app: reload of the page requested" "$RUNDIR/kindle-devkit.log" && grep -q "app: page asked to reload" "$RUNDIR/kindle-devkit.log"'
AK_RELOAD_WAIT=1 $L app-reload >/dev/null 2>&1; RC=$?
check "app-reload: a page that does not ask in time: exit 2, the request withdrawn" '[ "$RC" = 2 ] && [ ! -e "$RUNDIR/reload" ] && [ "$(areq)" = 200 ]'
# The app stays in front: the watcher of the new session must keep it.
AK_WATCH_WAIT=1 $L app-watch "$OLD_PID" "$OLD_PORT" >/dev/null 2>&1
check "an old watcher leaves a newer session alone" '[ -f "$SESSION" ] && kill -0 "$NEW_PID" 2>/dev/null'
# Kit 3.2: the server of an app in front never stops; one that ends (a
# crash, a kill) is started again by the session watcher of app_open.
kill "$NEW_PID" 2>/dev/null
n=0; while [ "$(cat "$RUNDIR/app-server.pid" 2>/dev/null)" = "$NEW_PID" ] && [ "$n" -lt 40 ]; do sleep 0.2; n=$((n + 1)); done
P2=$(cat "$RUNDIR/app-server.pid" 2>/dev/null)
check "a server that ends while the app is in front starts again: same port and token, logged" '[ -n "$P2" ] && [ "$P2" != "$NEW_PID" ] && kill -0 "$P2" 2>/dev/null && [ -f "$SESSION" ] && grep -q "\"port\": $NEW_PORT, \"token\": \"$NEW_TOKEN\"" "$SESSION" && [ "$(grep -c "tcpsvd -c 4 -E 127.0.0.1 $NEW_PORT " "$STATE/calls")" -ge 2 ] && grep -q "app: the server on port $NEW_PORT ended while the app is in front; started again (pid $P2, restart 1)" "$RUNDIR/kindle-devkit.log"'
AK_APP_MAX_SECONDS=2 AK_WATCH_WAIT=1 $L app-watch "$P2" "$NEW_PORT" >/dev/null 2>&1 &
W=$!
sleep 5
check "no time limit while the app is in front (AK_APP_MAX_SECONDS=2, after 5 s)" 'kill -0 "$W" 2>/dev/null && [ -f "$SESSION" ] && [ "$(cat "$RUNDIR/app-server.pid")" = "$P2" ] && kill -0 "$P2" 2>/dev/null'
: >"$STATE/active_app"
n=0; while kill -0 "$W" 2>/dev/null && [ "$n" -lt 40 ]; do sleep 0.25; n=$((n + 1)); done
check "only while appmgrd gives no answer the session ends after AK_APP_MAX_SECONDS" '! kill -0 "$W" 2>/dev/null && [ ! -e "$SESSION" ] && ! kill -0 "$P2" 2>/dev/null'
wait "$W" 2>/dev/null
echo io.github.rorar.kindledevkit >"$STATE/active_app"
$L app-reload >/dev/null 2>&1; RC=$?
check "app-reload without an open app: exit 1, nothing asked" '[ "$RC" = 1 ] && [ ! -e "$RUNDIR/reload" ]'
# The library tile reads the output of "launch.sh app" to the end; the
# session watcher runs on, so it must not hold that output (it did through
# "sys setsid ... &": busybox ash keeps the caller's output in the shell it
# forks for a function in the background).
check "no shell function is started in the background in the kit and the package scripts" '! grep -nE "^[[:space:]]*(\[.*\] && )?(sys|msg|log|get) [^|]*&[[:space:]]*$" "$REPO"/package/*.sh "$REPO"/package/appkit/*.sh "$REPO"/package/app/*.sh'
BB=${BUSYBOX:-$(command -v busybox 2>/dev/null)}
[ -n "$BB" ] || { [ -x /usr/lib/initcpio/busybox ] && BB=/usr/lib/initcpio/busybox; }
if [ -n "$BB" ] && [ -x "$BB" ]; then
    rm -f "$R/piped"
    ( AK_WATCH_WAIT=30 "$BB" sh "$PKG_DIR/launch.sh" app 2>&1 | cat >/dev/null; : >"$R/piped" ) &
    n=0
    while [ ! -e "$R/piped" ] && [ "$n" -lt 20 ]; do sleep 1; n=$((n + 1)); done
    check "launch.sh app through a pipe ends while the session watcher runs (busybox ash)" '[ -e "$R/piped" ] && ps -eo args 2>/dev/null | grep -q "[l]aunch.sh app-watch"'
    kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
    # shellcheck disable=SC2009 # the PKG_DIR filter needs the full command line
    for _w in $(ps -eo pid,args 2>/dev/null | grep "[l]aunch.sh app-watch" | grep -F "$PKG_DIR" | awk "{print \$1}"); do kill "$_w" 2>/dev/null; done
else
    skip "app session: launch.sh app through a pipe in busybox ash" "busybox"
fi
$L awake-off >/dev/null

# Opening again: a page that still runs (paused mesquite) is kept; else the
# earlier instance must end before the start; a failed start is retried once.
setup reopen
ID=io.github.rorar.kindledevkit
SESSION=$R/var/local/mesquite/kindle-devkit/session.js
mkdir -p "$R/var/log"; : >"$R/var/log/messages"
# The Kindle's ps (procps), run as root by the library tile, lists only
# root's processes; mesquite runs as the user framework (9000). The kit
# finds it with pidof and /proc/PID/cmdline (2026-12-13: "ps | grep" never
# saw the page, so a kept page held an old session).
printf '#!/bin/sh\necho "  PID TTY          TIME CMD"\necho "    1 ?        00:00:48 init.exe"\nexit 0\n' >"$R/stubs/ps"
printf '#!/bin/sh\n[ "$1" = mesquite ] && cat "$STATE/mesquite" 2>/dev/null && exit 0\nexit 1\n' >"$R/stubs/pidof"
# mesq ID PID: a mesquite process of app ID runs; mesq_off: none runs.
mesq() {
    mkdir -p "$R/proc/$2"
    printf '/usr/bin/mesquite\000-l\000%s\000-c\000file:///var/local/mesquite/kindle-devkit/\000' "$1" >"$R/proc/$2/cmdline"
    echo "$2" >>"$STATE/mesquite"
}
mesq_off() { rm -f "$STATE/mesquite"; }
# appmgrd: "start" brings the app to the front, unless $STATE/fail_starts
# is above 0: then it logs the lipc timeout, as on 2026-12-13 16:15:30.
cat >"$R/stubs/lipc-set-prop" <<'EOS'
#!/bin/sh
echo "lipc-set-prop $*" >>"$STATE/calls"
if [ "$2" = start ]; then
    n=$(cat "$STATE/fail_starts" 2>/dev/null || echo 0)
    if [ "$n" -gt 0 ]; then
        echo $((n - 1)) >"$STATE/fail_starts"
        echo "261213:161530 appmgrd[2121]: W appmgr_history:timeout_check:lipc_id=${3#app://},state=EXECUTED:Timed out waiting for app to register a lipc id" >>"$KT_ROOT/var/log/messages"
    else
        echo "${3#app://}" >"$STATE/active_app"
    fi
fi
[ "$2" = stop ] && { echo com.lab126.booklet.home >"$STATE/active_app"; rm -f "$STATE/mesquite"; }
exit 0
EOS
chmod 755 "$R/stubs/ps" "$R/stubs/pidof" "$R/stubs/lipc-set-prop"
export AK_FRONT_WAIT=3 AK_RESTART_GAP=0
echo com.lab126.booklet.home >"$STATE/active_app"
$L app >/dev/null 2>&1
P1=$(sed -n 's/.*"port": \([0-9]*\), "token": "\([0-9a-f]*\)".*/\1 \2/p' "$SESSION")
check "a first opening starts the app without a stop" '! grep -q "appmgrd stop" "$STATE/calls" && grep -q "appmgrd start app://$ID" "$STATE/calls"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
# The user closed the app: it is paused, mesquite still runs (as another
# user: ps does not list it). Another app's mesquite runs too.
mesq com.lab126.stored 29463
mesq "$ID" 1234
echo com.lab126.booklet.home >"$STATE/active_app"
: >"$STATE/calls"
$L app >/dev/null 2>&1
P2=$(sed -n 's/.*"port": \([0-9]*\), "token": "\([0-9a-f]*\)".*/\1 \2/p' "$SESSION")
check "a paused page is kept: no stop, same port and token, the app in front" '! grep -q "appmgrd stop" "$STATE/calls" && [ "$P1" = "$P2" ] && grep -q "app: open on port .* (page kept)" "$RUNDIR/kindle-devkit.log" && [ "$(cat "$STATE/active_app")" = "$ID" ]'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
echo "// new" >>"$PKG_DIR/app/waf/app.js"
mesq "$ID" 1234
echo com.lab126.booklet.home >"$STATE/active_app"
: >"$STATE/calls"
$L app >/dev/null 2>&1
check "changed page files: the old page is stopped, then started" 'grep -q "appmgrd stop app://$ID" "$STATE/calls" && [ "$(grep -n "appmgrd stop" "$STATE/calls" | cut -d: -f1)" -lt "$(grep -n "appmgrd start" "$STATE/calls" | cut -d: -f1)" ] && ! grep -q "(page kept)" "$(grep "app: open on port" "$RUNDIR/kindle-devkit.log" | tail -n 1 >"$STATE/last"; echo "$STATE/last")"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
# The stop does not end the old mesquite: the start waits AK_STOP_WAIT.
cat >"$R/stubs/pidof" <<'EOS'
#!/bin/sh
[ "$1" = mesquite ] && echo 1234
EOS
mesq "$ID" 1234
echo "// newer" >>"$PKG_DIR/app/waf/app.js"
: >"$STATE/calls"
$L app >/dev/null 2>&1
check "an earlier instance that does not end is waited for and logged" 'grep -q "app: the earlier instance did not end within 1s" "$RUNDIR/kindle-devkit.log"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
printf '#!/bin/sh\n[ "$1" = mesquite ] && cat "$STATE/mesquite" 2>/dev/null && exit 0\nexit 1\n' >"$R/stubs/pidof"; mesq_off
# A start that appmgrd reports as failed: close the alert, start once more.
echo com.lab126.booklet.home >"$STATE/active_app"
echo 1 >"$STATE/fail_starts"
echo "// newest" >>"$PKG_DIR/app/waf/app.js"
: >"$STATE/calls"; : >"$RUNDIR/kindle-devkit.log"
$L app >/dev/null 2>&1
check "a failed start is logged, the alert handled, one more start brings the app" '[ "$(grep -c "appmgrd start" "$STATE/calls")" = 2 ] && grep -q "app: appmgrd reports that the app did not start" "$RUNDIR/kindle-devkit.log" && grep -q "app: second start" "$RUNDIR/kindle-devkit.log" && grep -q "app: in front after the second start" "$RUNDIR/kindle-devkit.log"'
check "the alert was tried with the devkit dismissal (no X here: logged)" 'grep -q "app: could not close the error alert" "$RUNDIR/kindle-devkit.log"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
echo com.lab126.booklet.home >"$STATE/active_app"
echo 5 >"$STATE/fail_starts"
echo "// last" >>"$PKG_DIR/app/waf/app.js"
: >"$STATE/calls"; : >"$RUNDIR/kindle-devkit.log"
$L app >/dev/null 2>&1
check "never more than two starts" '[ "$(grep -c "appmgrd start" "$STATE/calls")" = 2 ] && grep -q "app: the second start failed too; not trying again" "$RUNDIR/kindle-devkit.log"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
rm -f "$STATE/fail_starts"
mesq "$ID" 1234
AK_AUTOTEST=b-x $L app >/dev/null 2>&1
check "with AK_AUTOTEST the page always loads again" 'grep "app: open on port" "$RUNDIR/kindle-devkit.log" | tail -n 1 | grep -q "app: open on port" && ! grep "app: open on port" "$RUNDIR/kindle-devkit.log" | tail -n 1 | grep -q "page kept"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
# Only this app's mesquite counts (not another app, not a longer id).
mesq_off
mesq "${ID}x" 2222
mesq com.lab126.stored 29463
echo com.lab126.booklet.home >"$STATE/active_app"
: >"$STATE/calls"
$L app >/dev/null 2>&1
check "the mesquite of another app is not this app's page" '! grep -q "appmgrd stop" "$STATE/calls" && grep "app: open on port" "$RUNDIR/kindle-devkit.log" | tail -n 1 | grep -qv "page kept"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
# 2026-12-13 19:35 on a Paperwhite 4, five times: close and open again.
# Every time the page that runs must hold the session that session.js
# names, and the server must run on that port.
mesq_off
: >"$RUNDIR/kindle-devkit.log"
n=0; ok_all=true
while [ "$n" -lt 5 ]; do
    $L app >/dev/null 2>&1
    S=$(sed -n 's/.*"port": \([0-9]*\), "token": "\([0-9a-f]*\)".*/\1 \2/p' "$SESSION")
    [ "$n" = 0 ] && PAGE=$S
    # The page loaded only when no page ran before: then it read session.js.
    grep -q "appmgrd stop" "$STATE/calls" && PAGE=$S
    [ "$S" = "$PAGE" ] || ok_all=false
    grep -q "tcpsvd -c 4 -E 127.0.0.1 ${S%% *} " "$STATE/calls" || ok_all=false
    kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
    # Closed: paused in the background.
    [ -s "$STATE/mesquite" ] || mesq "$ID" 1234
    echo com.lab126.booklet.home >"$STATE/active_app"
    : >"$STATE/calls"
    n=$((n + 1))
done
check "five reopenings: the running page always holds the session of session.js" '$ok_all && [ "$(grep -c "(page kept)" "$RUNDIR/kindle-devkit.log")" = 4 ]'
check "every opening logs its steps with their time" '[ "$(grep -c "app: start sent, in front after [0-9]*s" "$RUNDIR/kindle-devkit.log")" = 5 ] && [ "$(grep -c "app: opening done in [0-9]*s" "$RUNDIR/kindle-devkit.log")" = 5 ]'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
# A second tap on the tile while the first opening still runs (quick
# close and reopen): the second one changes nothing and waits for the first.
mesq_off
echo com.lab126.booklet.home >"$STATE/active_app"
echo "// again" >>"$PKG_DIR/app/waf/app.js"
: >"$STATE/calls"; : >"$RUNDIR/kindle-devkit.log"
(sleep 30) &
HOLD=$!
ln -s "$HOLD" "$RUNDIR/open.lock"
( $L app >/dev/null 2>&1; echo finished >"$STATE/second" ) &
sleep 2
check "a second opening while one runs waits and touches nothing" '[ ! -f "$STATE/second" ] && ! grep -q "appmgrd" "$STATE/calls" && grep -q "app: another opening runs (pid $HOLD); this one waits and does nothing" "$RUNDIR/kindle-devkit.log"'
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
_n=0; while [ ! -f "$STATE/second" ] && [ "$_n" -lt 10 ]; do sleep 1; _n=$((_n + 1)); done
check "it ends when the first opening ended, without a start of its own" '[ -f "$STATE/second" ] && ! grep -q "appmgrd" "$STATE/calls" && grep -q "app: the other opening ended after [0-9]*s" "$RUNDIR/kindle-devkit.log"'
check "the lock stays with its owner (no session written by the second)" '[ -L "$RUNDIR/open.lock" ]'
rm -f "$RUNDIR/open.lock"
# A lock left by an opening that ended (killed) is taken over.
ln -s 999999 "$RUNDIR/open.lock"
: >"$STATE/calls"
$L app >/dev/null 2>&1
check "a lock of an ended opening is taken over, and released after the opening" 'grep -q "appmgrd start app://$ID" "$STATE/calls" && [ ! -e "$RUNDIR/open.lock" ] && [ ! -L "$RUNDIR/open.lock" ]'
check "a stop of the earlier instance is logged before the start" 'mesq "$ID" 1234; echo "// gap" >>"$PKG_DIR/app/waf/app.js"; : >"$RUNDIR/kindle-devkit.log"; kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null; AK_RESTART_GAP=0 $L app >/dev/null 2>&1; grep -q "app: stop sent to the earlier instance" "$RUNDIR/kindle-devkit.log"'
kill "$(cat "$RUNDIR/app-server.pid")" 2>/dev/null
unset AK_FRONT_WAIT AK_RESTART_GAP
cleanup_watchers
# shellcheck disable=SC2009 # the PKG_DIR filter needs the full command line
for _w in $(ps -eo pid,args 2>/dev/null | grep "[l]aunch.sh app-watch" | grep -F "$PKG_DIR" | awk "{print \$1}"); do kill "$_w" 2>/dev/null; done

# ---------------------------------------------------------------- kit: updates

# The update check and self-update of the app kit (kit 3, appkit/update.sh
# and appkit/updater.sh): a KPM repository on "USB storage" (file://), a
# stand-in for KPM that does what KPM 0.2.x does (old uninstall.sh upgrade,
# new files, new install.sh upgrade; a failing install.sh: full
# uninstall.sh and the folder removed; a lower version from file://: new
# files and install.sh without "upgrade"), and versions that work, whose
# install.sh fails, or whose app server does not answer.
setup update
UD=$R/mnt/us/kindle-devkit/update
DOC=$R/mnt/us/documents/kdev-app.sh
CUR=$(lib package_version)
NEXT=$(echo "$CUR" | awk -F. '{print $1"."$2"."$3+1}')
BAD=$(echo "$CUR" | awk -F. '{print $1"."$2"."$3+2}')
DEAD=$(echo "$CUR" | awk -F. '{print $1"."$2"."$3+3}')
mkdir -p "$R/repo" "$R/var/local/kmc/bin" "$R/mnt/us/kmc/kpm"
# mkpkg VERSION FILE [broken|dead]: the package of the test with another version.
mkpkg() {
    _mp=$R/build.$1
    rm -rf "$_mp"; cp -R "$PKG_DIR" "$_mp"
    sed -i "s/\"version\": *\[[0-9, ]*\]/\"version\": [$(echo "$1" | sed 's/\./, /g')]/" "$_mp/manifest.json"
    case "${3:-}" in
        broken) sed -i '2i exit 1' "$_mp/install.sh" ;;
        dead) printf 'exit 1\n' >"$_mp/app/api.sh" ;;
    esac
    (cd "$_mp" && tar -czf "$2" -- *)
    rm -rf "$_mp"
}
# mkrepo VERSION...: manifest.v2.json as tools/build.sh writes it (indent 2).
mkrepo() {
    python3 -I - "$R/repo/manifest.v2.json" "$@" <<'EOF'
import json, sys
arts = [{"url": "kindle-devkit_%s.kpkg" % v, "version": [int(x) for x in v.split(".")],
         "dependencies": [], "supported_platforms": ["kindlepw2", "kindlehf"]} for v in sys.argv[2:]]
repo = {"manifest_version": 2, "id": "kindle-devkit-repo", "name": "kindle-devkit", "description": "test",
        "packages": {"other-app": {"name": "x", "author": "x", "description": "x",
                                   "artifacts": [{"url": "o.kpkg", "version": [9, 9, 9]}]},
                     "kindle-devkit": {"name": "Kindle Devkit", "author": "rorar", "description": "d", "artifacts": arts}}}
json.dump(repo, open(sys.argv[1], "w"), indent=2)
EOF
}
cat >"$R/var/local/kmc/bin/kpm" <<'EOS'
#!/bin/sh
echo "kpm $*" >>"$STATE/calls"
[ "$1" = -y ] && shift
case "$1" in
    # KPM 0.2.x writes its messages to stderr, with a color code in front.
    list-repo) { printf '\033[0mRepositories:\n'; cat "$STATE/kpm_repos" 2>/dev/null; } >&2 ;;
    add-repo) printf '\033[0m  - kindle-devkit-repo - kindle-devkit (%s)\n' "$2" >>"$STATE/kpm_repos" ;;
    update|remove-repo) ;;
    uninstall) (cd "$PKG_DIR" && sh uninstall.sh); rm -rf "$PKG_DIR" ;;
    install)
        case "$2" in
            file://*) src=${2#file://}; up="" ;;
            *) src=$(cat "$STATE/kpm_next"); up=upgrade
               [ -f "$PKG_DIR/uninstall.sh" ] && (cd "$PKG_DIR" && sh uninstall.sh upgrade) ;;
        esac
        rm -rf "$PKG_DIR"; mkdir -p "$PKG_DIR"; tar -xzf "$src" -C "$PKG_DIR"
        if ! (cd "$PKG_DIR" && sh install.sh $up); then
            (cd "$PKG_DIR" && sh uninstall.sh)
            rm -rf "$PKG_DIR"
            exit 1
        fi
        printf '\033[32mInstalled \033[1m%s\033[0m\n' "$2" >&2 ;;
esac
exit 0
EOS
cat >"$R/stubs/initctl" <<'EOS'
#!/bin/sh
[ "$1" = status ] && { cat "$STATE/job_$2" 2>/dev/null || echo "$2 stop/waiting"; }
exit 0
EOS
chmod 755 "$R/var/local/kmc/bin/kpm" "$R/stubs/initctl"
mkpkg "$NEXT" "$R/repo/kindle-devkit_$NEXT.kpkg"
mkpkg "$BAD" "$R/repo/kindle-devkit_$BAD.kpkg" broken
mkpkg "$DEAD" "$R/repo/kindle-devkit_$DEAD.kpkg" dead
mkrepo "$CUR" "$NEXT"
printf 'Added\n\n- One new thing.\n- Another one.\n' >"$R/repo/changes-$NEXT.txt"
sh "$PKG_DIR/install.sh" >/dev/null 2>&1
lib set_setting update_auto check
$L remember on >/dev/null 2>&1
upd() { sed -n "s/^$1=//p" "$UD/state" 2>/dev/null | tail -n 1; }
icon_is() { [ "$(grep "^# Icon:" "$DOC")" = "$(grep "^# Icon:" "$1")" ]; }
# wait_updater: until the updater ended (60 s at most).
wait_updater() { _wu=0; while [ -s "$RUNDIR/update.pid" ] && kill -0 "$(cat "$RUNDIR/update.pid")" 2>/dev/null && [ "$_wu" -lt 120 ]; do sleep 0.5; _wu=$((_wu + 1)); done; }

check "the update settings have defaults and are checked" '[ "$(lib get update_check)" = weekly ] && lib valid_setting update_auto install && ! lib valid_setting update_auto sometimes && lib valid_setting update_check monthly && ! lib valid_setting update_check hourly'
check "update_url takes https:// and file:// manifests only" 'lib valid_setting update_url "https://example.org/r/manifest.v2.json" && lib valid_setting update_url "file:///mnt/us/r/manifest.v2.json" && lib valid_setting update_url "" && ! lib valid_setting update_url "http://example.org/manifest.v2.json" && ! lib valid_setting update_url "https://e.org/a b/manifest.v2.json" && ! lib valid_setting update_url "https://e.org/x;reboot/manifest.v2.json"'
check "ak_repo_versions reads the versions of the app only, also from compact JSON" '[ "$(lib ak_repo_versions "$R/repo/manifest.v2.json" kindle-devkit | tr "\n" " ")" = "$CUR $NEXT " ] && printf "{\"id\":\"r\",\"packages\":{\"kindle-devkit\":{\"artifacts\":[{\"url\":\"a\",\"version\":[1,2,3]},{\"version\":[1,10,0],\"dependencies\":[]}]},\"x\":{\"artifacts\":[{\"version\":[7,0,0]}]}}}" >"$R/c.json" && [ "$(lib ak_repo_versions "$R/c.json" kindle-devkit | tr "\n" " ")" = "1.2.3 1.10.0 " ] && [ "$(lib ak_repo_id "$R/repo/manifest.v2.json")" = kindle-devkit-repo ]'
check "ak_version_gt compares numbers, not text" 'lib ak_version_gt 0.10.0 0.9.1 && ! lib ak_version_gt 0.9.1 0.10.0 && ! lib ak_version_gt 1.0.0 1.0.0'
check "an update check that is not due does nothing" 'lib ak_upd_set checked "$(date +%s)" && [ "$($L ak-update check)" = notdue ] && [ -z "$(lib ak_upd_get state)" ]'
rm -rf "$UD"; : >"$STATE/calls"
out=$($L ak-update check force)
check "a check finds the newer version, keeps what is new and marks the tile" '[ "$out" = available ] && [ "$(upd state)" = available ] && [ "$(upd version)" = "$NEXT" ] && grep -qx -- "- One new thing." "$UD/changes.txt" && icon_is "$PKG_DIR/scriptlets/badges/available.icon" && grep -q "doFullScan" "$STATE/calls"'
check "the tile keeps the rest of the library entry" '[ "$(grep -vc "^# Icon:" "$DOC")" = "$(grep -vc "^# Icon:" "$PKG_DIR/scriptlets/kdev-app.sh")" ] && grep -qx "/var/local/kmc/bin/kpm launch kindle-devkit app 2>/dev/null" "$DOC"'
check "the status of the page has the update" '$L ak-update status >/dev/null && ( cd "$R"; . "$PKG_DIR/lib.sh"; kit_status_fields ) | grep -q "\"update\":{\"enabled\":true,\"state\":\"available\",\"version\":\"$NEXT\""'
echo "NOT_CONNECTED" >"$STATE/wifi"
lib set_setting update_url "https://example.invalid/r/manifest.v2.json"
check "without Wi-Fi a check from the network waits" '[ "$($L ak-update check force)" = wifi ]'
check "without Wi-Fi an install from the network waits" '[ "$($L ak-update install)" = wifi ] && [ "$(upd state)" = available ]'
check "Check now without Wi-Fi is a check that did not work: the reason and its time, the last good check stays" 'c0=$(upd checked) && [ "$($L ak-update check force)" = wifi ] && [ "$(upd check_error)" = wifi ] && [ -n "$(upd check_failed)" ] && [ "$(upd checked)" = "$c0" ] && ( cd "$R"; . "$PKG_DIR/lib.sh"; kit_status_fields ) | grep -q "\"check_error\":\"wifi\",\"check_failed\":[0-9][0-9]*,\"wifi\":false}"'
check "the background check without Wi-Fi tried nothing and records nothing" 'lib ak_upd_set checked 0 tried 0 check_error "" && [ "$($L ak-update check)" = wifi ] && [ -z "$(upd check_error)" ]'
check "the check when App updates opens, without Wi-Fi: tries nothing, records nothing (kit 3.3)" 'lib ak_upd_set checked 0 tried 0 check_error "" && [ "$($L ak-update check open)" = wifi ] && [ -z "$(upd check_error)" ] && [ "$(upd tried)" = 0 ]'
check "the status says whether a check can reach its source: no Wi-Fi" '( cd "$R"; . "$PKG_DIR/lib.sh"; kit_status_fields ) | grep -q "\"wifi\":false}"'
lib set_setting update_url ""
check "a file:// source needs no Wi-Fi (also in the status)" '( cd "$R"; . "$PKG_DIR/lib.sh"; kit_status_fields ) | grep -q "\"wifi\":true}" && [ "$($L ak-update check force)" = available ]'
check "the check when App updates opens is not held back by the interval (kit 3.3)" 't0=$(date +%s) && lib ak_upd_set checked "$t0" && [ "$($L ak-update check)" = notdue ] && [ "$($L ak-update check open)" = available ] && [ "$(upd checked)" -ge "$t0" ]'
check "a check that worked clears the failure" '[ -z "$(upd check_error)" ] && ( cd "$R"; . "$PKG_DIR/lib.sh"; kit_status_fields ) | grep -q "\"check_error\":\"\","'
lib set_setting update_url "file://$R/repo/missing/manifest.v2.json"
check "a source without an answer: check_error fetch" '[ "$($L ak-update check force)" = fetch ] && [ "$(upd check_error)" = fetch ]'
mkdir -p "$R/repo/other"; printf '{"id":"r","packages":{"other-app":{"artifacts":[{"version":[9,9,9]}]}}}' >"$R/repo/other/manifest.v2.json"
lib set_setting update_url "file://$R/repo/other/manifest.v2.json"
check "a source that does not list the app: check_error source" '[ "$($L ak-update check force)" = source ] && [ "$(upd check_error)" = source ]'
lib set_setting update_url ""
$L ak-update check force >/dev/null
rm -f "$STATE/wifi"
echo 12 >"$STATE/battlevel"
check "an automatic install waits for the battery, a tap does not mind it" '[ "$(lib ak_update_guard auto)" = battery ] && lib ak_update_guard manual >/dev/null'
echo 1 >"$STATE/charging"
check "with the charger an automatic install may run" 'lib ak_update_guard auto >/dev/null'
rm -f "$STATE/charging" "$STATE/battlevel"
echo "ota-update start/running, process 99" >"$STATE/job_ota-update"
check "no update while the firmware updates" '[ "$(lib ak_update_guard manual)" = system ]'
rm -f "$STATE/job_ota-update"; : >"$R/tmp/shutdown_in_progress"
check "no update during a shutdown" '[ "$(lib ak_update_guard manual)" = system ]'
rm -f "$R/tmp/shutdown_in_progress"
echo io.github.rorar.kindledevkit >"$STATE/active_app"
check "an automatic install waits while the app is in front" '[ "$(lib ak_update_guard auto)" = front ]'
rm -f "$STATE/active_app"
sleep 30 & echo $! >"$RUNDIR/power.pid"
check "no update while a power action waits (app_update_busy)" '[ "$(lib ak_update_guard manual)" = busy ]'
kill "$(cat "$RUNDIR/power.pid")" 2>/dev/null; rm -f "$RUNDIR/power.pid"
check "update_auto=off: the background step does nothing" 'lib set_setting update_auto off && lib ak_upd_set checked 0 tried 0 && ! lib ak_update_due && lib set_setting update_auto check && lib ak_update_due'

# a working update
$L awake-on inf >/dev/null
cp "$R/mnt/us/kindle-devkit/settings.txt" "$R/settings.before"
JOBTEXT=$(cat "$R/etc/upstart/kindle-devkit.conf")
echo "$R/repo/kindle-devkit_$NEXT.kpkg" >"$STATE/kpm_next"
: >"$STATE/calls"
out=$($L ak-update install manual)
check "a tap starts the update in the background" '[ "$out" = started ] && grep -q "start (manual): $CUR -> $NEXT" "$UD/update.log" && [ "$(upd from)" = "$CUR" ]'
wait_updater
check "the update installs the new version and it reports updated" '[ "$(lib package_version)" = "$NEXT" ] && [ "$(upd state)" = updated ] && [ "$(upd version)" = "$NEXT" ] && icon_is "$PKG_DIR/scriptlets/badges/updated.icon"'
check "KPM got the repository, the index and the package" 'grep -q "^kpm list-repo" "$STATE/calls" && grep -q "^kpm -y add-repo file://$R/repo/manifest.v2.json" "$STATE/calls" && grep -q "^kpm update" "$STATE/calls" && grep -q "^kpm -y install kindle-devkit$" "$STATE/calls"'
check "the backup of the old version is a .kpkg without ./ in the names" 'tar -tzf "$UD/backup/kindle-devkit_$CUR.kpkg" | grep -qx manifest.json && ! tar -tzf "$UD/backup/kindle-devkit_$CUR.kpkg" | grep -q "^\./"'
check "settings, autostart job and keep-awake are as before" 'cmp -s "$R/settings.before" "$R/mnt/us/kindle-devkit/settings.txt" && [ "$(cat "$R/etc/upstart/kindle-devkit.conf")" = "$JOBTEXT" ] && [ "$(cat "$RUNDIR/awake.until")" = inf ] && kill -0 "$(cat "$RUNDIR/watch.pid")" 2>/dev/null'
check "the update log names both versions" 'grep -q "done: $NEXT is installed" "$UD/update.log"'
check "KPM's colour codes are not in the update log (busybox sed knows no \\x1b)" 'grep -q "kpm: .*Installed kindle-devkit|" "$UD/update.log" && ! grep -q "$(printf "\033")" "$UD/update.log" && ! grep -q "\[[0-9;]*m" "$UD/update.log"'
lib ak_update_seen
check "opening the app takes the mark off the tile, the note stays" 'icon_is "$PKG_DIR/scriptlets/kdev-app.sh" && [ "$(upd state)" = updated ]'
$L ak-update dismiss
check "OK on the note ends it" '[ "$(upd state)" = none ]'
# KPM's install writes the library entry anew (install.sh): during a
# self-update it gets the running mark at once, no tile without a mark.
sleep 30 & echo $! >"$RUNDIR/update.pid"
lib install_scriptlets kdev- ""
check "while an update runs, install writes the app entry with the running mark at once" 'icon_is "$PKG_DIR/scriptlets/badges/running.icon" && [ "$(grep -vc "^# Icon:" "$DOC")" = "$(grep -vc "^# Icon:" "$PKG_DIR/scriptlets/kdev-app.sh")" ] && [ ! -e "$DOC.new" ]'
kill "$(cat "$RUNDIR/update.pid")" 2>/dev/null; rm -f "$RUNDIR/update.pid"
lib install_scriptlets kdev- ""
check "without an update the app entry is the package's" 'cmp -s "$DOC" "$PKG_DIR/scriptlets/kdev-app.sh"'

# an update whose install.sh fails: KPM removes it, the old version comes back
mkrepo "$CUR" "$NEXT" "$BAD"
$L ak-update check force >/dev/null
echo "$R/repo/kindle-devkit_$BAD.kpkg" >"$STATE/kpm_next"
cp "$R/mnt/us/kindle-devkit/settings.txt" "$R/settings.before"
$L ak-update install manual >/dev/null
wait_updater
check "a failing install.sh: back to the version before" '[ "$(lib package_version)" = "$NEXT" ] && [ "$(upd state)" = failed ] && [ "$(upd error)" = install ] && [ "$(upd back)" = "$NEXT" ] && icon_is "$PKG_DIR/scriptlets/badges/failed.icon"'
check "the full uninstall of the failed version kept settings, autostart and the library entry" 'cmp -s "$R/settings.before" "$R/mnt/us/kindle-devkit/settings.txt" && [ "$(cat "$R/etc/upstart/kindle-devkit.conf")" = "$JOBTEXT" ] && [ -f "$DOC" ] && grep -q "during a self-update" "$RUNDIR/kindle-devkit.log"'
check "keep-awake still runs after the rollback" '[ "$(cat "$RUNDIR/awake.until")" = inf ] && kill -0 "$(cat "$RUNDIR/watch.pid")" 2>/dev/null'
check "the rollback came from the backup" 'grep -q "^kpm -y install file://$UD/backup/kindle-devkit_$NEXT.kpkg" "$STATE/calls"'
check "a failed version that KPM removed itself is not uninstalled again" '! grep -q "^kpm -y uninstall" "$STATE/calls"'
$L ak-update dismiss
check "OK on a failed update offers it again while it is the newest" '[ "$(upd state)" = available ] && icon_is "$PKG_DIR/scriptlets/badges/available.icon"'

# an update whose app server does not answer: the health check fails
mkrepo "$CUR" "$NEXT" "$DEAD"
$L ak-update check force >/dev/null
echo "$R/repo/kindle-devkit_$DEAD.kpkg" >"$STATE/kpm_next"
$L ak-update install manual >/dev/null
wait_updater
check "a failed version that KPM kept is uninstalled before the rollback (KPM 0.2.4 installs no lower version over it)" 'grep -q "^kpm -y uninstall kindle-devkit" "$STATE/calls" && grep -q "rollback: kpm uninstall kindle-devkit ($DEAD)" "$UD/update.log"'
check "an app server that does not answer: back to the version before" '[ "$(lib package_version)" = "$NEXT" ] && [ "$(upd state)" = failed ] && [ "$(upd error)" = health ] && [ "$(upd back)" = "$NEXT" ] && [ -f "$PKG_DIR/app/api.sh" ] && grep -q "status_json" "$PKG_DIR/app/api.sh"'

# automatic install: only with update_auto=install, a failed version only once
lib set_setting update_auto install
$L ak-update dismiss
lib ak_upd_set failed_auto "$DEAD"
$L ak-update auto
check "an automatic install does not try a version again that failed" '[ "$(upd state)" = available ] && [ "$(lib package_version)" = "$NEXT" ]'
mkrepo "$CUR" "$NEXT" "$DEAD" "$((${DEAD%%.*})).$(echo "$DEAD" | cut -d. -f2).$(( $(echo "$DEAD" | cut -d. -f3) + 1 ))"
AUTO=$(lib ak_repo_versions "$R/repo/manifest.v2.json" kindle-devkit | tail -n 1)
mkpkg "$AUTO" "$R/repo/kindle-devkit_$AUTO.kpkg"
echo "$R/repo/kindle-devkit_$AUTO.kpkg" >"$STATE/kpm_next"
lib ak_upd_set checked 0 tried 0
$L ak-update auto
wait_updater
check "update_auto=install checks and installs a newer version by itself" '[ "$(lib package_version)" = "$AUTO" ] && [ "$(upd state)" = updated ]'
check "the tick does nothing while nothing is due" 'lib ak_upd_set checked "$(date +%s)" && : >"$STATE/calls" && $L ak-update tick && sleep 1 && ! grep -q "^kpm" "$STATE/calls"'

# actions after an update (kit 3.1): the header of changes-VERSION.txt,
# the notice of the page, the pending action, the attention tile, cleared
# by a restart (another boot id) or by opening the app again.
mkdir -p "$R/proc/sys/kernel/random"
echo boot-one >"$R/proc/sys/kernel/random/boot_id"
for c in reboot sync; do printf '#!/bin/sh\necho "%s $*" >>"$STATE/calls"\n' "$c" >"$R/stubs/$c"; done
chmod 755 "$R/stubs/reboot" "$R/stubs/sync"
HDR='Action: restart-device 0.9.0
Reason: The kernel module changed.
Reason-de: Das Kernelmodul ist neu.
Action: restart-app 0.8.0
Reason: New helper.'
act() { printf '%s\n' "$HDR" | lib ak_update_action "$1" "$2" | tr '\n' '|'; }
check "flag parsing: the strongest action of the skipped versions, with its reasons" '[ "$(act 0.7.1 0.9.0)" = "action=restart-device|version=0.9.0|reason=The kernel module changed.|reason_de=Das Kernelmodul ist neu.|" ]'
check "flag parsing: only versions after the installed one up to the offered one count" '[ "$(act 0.7.1 0.8.5)" = "action=restart-app|version=0.8.0|reason=New helper.|" ] && [ "$(act 0.8.0 0.8.9)" = "" ] && [ "$(act 0.8.9 0.9.0)" = "action=restart-device|version=0.9.0|reason=The kernel module changed.|reason_de=Das Kernelmodul ist neu.|" ]'
check "flag parsing: no header, an unknown action or a bad version is none" '[ "$(printf "" | lib ak_update_action 0.1.0 9.0.0)" = "" ] && [ "$(printf "Action: wipe-all 0.9.0\nReason: x\n" | lib ak_update_action 0.1.0 0.9.0)" = "" ] && [ "$(printf "Action: restart-app 0.x.0\n" | lib ak_update_action 0.1.0 0.9.0)" = "" ]'
check "flag parsing: an Action line without a version is the offered version" '[ "$(printf "Action: restart-app\n" | lib ak_update_action 0.1.0 0.2.0 | tr "\n" "|")" = "action=restart-app|version=0.2.0|" ]'
printf '%s\n\nAdded\n\n- One.\n' "$HDR" | lib ak_changes_split "$R/h1" "$R/b1"
printf 'Added\n\n- One.\n' | lib ak_changes_split "$R/h2" "$R/b2"
check "the header is split from what is new; without one the text stays as it is" '[ "$(cat "$R/h1")" = "$HDR" ] && [ "$(cat "$R/b1")" = "$(printf "Added\n\n- One.")" ] && [ ! -e "$R/h2" ] && [ "$(cat "$R/b2")" = "$(printf "Added\n\n- One.")" ]'
DEV=$(echo "$AUTO" | awk -F. '{print $1"."$2"."$3+1}')
APPV=$(echo "$AUTO" | awk -F. '{print $1"."$2"."$3+2}')
mkpkg "$DEV" "$R/repo/kindle-devkit_$DEV.kpkg"
mkpkg "$APPV" "$R/repo/kindle-devkit_$APPV.kpkg"
mkrepo "$CUR" "$AUTO" "$DEV"
printf 'Action: restart-device %s\nReason: The kernel module changed.\nReason-de: Das Kernelmodul ist neu.\n\nChanged\n\n- Kernel module.\n' "$DEV" >"$R/repo/changes-$DEV.txt"
lib ak_update_dismiss
$L ak-update check force >/dev/null
check "an offered version with restart-device: the page gets the action and the reason, what is new without the header" '( cd "$R"; . "$PKG_DIR/lib.sh"; ak_update_fields ) >"$R/f.json"; grep -q "\"action\":\"restart-device\",\"reason\":\"The kernel module changed.\",\"pending\":\"\"" "$R/f.json" && grep -q "\"changes\":\"Changed\\\\n\\\\n- Kernel module.\"" "$R/f.json"'
check "the reason in the language of the app" 'lib set_setting lang de && ( cd "$R"; . "$PKG_DIR/lib.sh"; ak_update_fields ) | grep -q "\"reason\":\"Das Kernelmodul ist neu.\"" && lib set_setting lang en'
echo "$R/repo/kindle-devkit_$DEV.kpkg" >"$STATE/kpm_next"
$L ak-update install manual >/dev/null
wait_updater
check "after the update restart-device is pending, with the boot id of now" '[ "$(upd state)" = updated ] && [ "$(lib ak_update_pending)" = restart-device ] && grep -qx "boot=boot-one" "$UD/pending" && grep -qx "version=$DEV" "$UD/pending" && grep -q "after the update to $DEV: restart-device" "$UD/update.log"'
check "the tile shows attention (warning sign)" 'icon_is "$PKG_DIR/scriptlets/badges/attention.icon"'
check "the page gets the pending action" '( cd "$R"; . "$PKG_DIR/lib.sh"; ak_update_fields ) | grep -q "\"pending\":\"restart-device\",\"pending_version\":\"$DEV\",\"pending_reason\":\"The kernel module changed.\""'
lib ak_update_seen; $L ak-update dismiss; lib ak_update_opened
check "opening the app and OK on the note keep the attention while the Kindle was not restarted" 'icon_is "$PKG_DIR/scriptlets/badges/attention.icon" && [ "$(lib ak_update_pending)" = restart-device ] && [ "$(upd state)" = none ]'
check "a later check runs the settle step only once (acted)" '[ "$(upd acted)" = "$DEV" ] && [ "$(grep -c "after the update to $DEV: restart-device" "$UD/update.log")" = 1 ]'
# the button of the banner: kindle-devkit's own power reboot (app_device_restart)
ureq() { printf 'GET %s HTTP/1.1\r\nHost: 127.0.0.1:45000\r\n\r\n' "$1" | sh "$PKG_DIR/appkit/server.sh"; }
export AK_TOKEN=0123456789abcdef AK_PORT=45000 AK_API="$PKG_DIR/app/api.sh" KDEV_POWER_DELAY=0
: >"$STATE/calls"
check "update-act restarts the Kindle (202), through the app's power reboot" 'ureq "/api/update-act?t=$AK_TOKEN" | head -n 1 | grep -q " 202 " && _n=0; while ! grep -q "deviceRestart" "$STATE/calls" && [ $_n -lt 40 ]; do sleep 0.25; _n=$((_n + 1)); done; grep -q "^lipc-set-prop com.lab126.powerd deviceRestart" "$STATE/calls"'
_n=0; while [ -s "$RUNDIR/power.pid" ] && kill -0 "$(cat "$RUNDIR/power.pid")" 2>/dev/null && [ $_n -lt 120 ]; do sleep 0.5; _n=$((_n + 1)); done
unset AK_TOKEN AK_PORT AK_API KDEV_POWER_DELAY
check "the kit's own restart: deviceRestart, then reboot when no shutdown begins" ': >"$STATE/calls"; AK_REBOOT_DELAY=0 AK_REBOOT_WAIT=1 lib ak_update_reboot_run; grep -q "^lipc-set-prop com.lab126.powerd deviceRestart 1" "$STATE/calls" && grep -q "^reboot" "$STATE/calls"'
check "the kit's own restart does not call reboot when powerd begins the shutdown" ': >"$STATE/calls"; : >"$STATE/restart_works"; AK_REBOOT_DELAY=0 AK_REBOOT_WAIT=3 lib ak_update_reboot_run; rm -f "$STATE/restart_works" "$R/tmp/shutdown_in_progress"; grep -q "deviceRestart" "$STATE/calls" && ! grep -q "^reboot" "$STATE/calls"'
echo boot-two >"$R/proc/sys/kernel/random/boot_id"
lib set_setting update_auto off
$L ak-update tick
check "after a restart (another boot id) the tick clears the action and the tile (also with update_auto=off)" '[ ! -e "$UD/pending" ] && icon_is "$PKG_DIR/scriptlets/kdev-app.sh" && grep -q "restart-device after the update to $DEV is done: the Kindle was restarted" "$UD/update.log"'
lib set_setting update_auto install
# restart-app: done when the app is opened again
mkrepo "$CUR" "$AUTO" "$DEV" "$APPV"
printf 'Action: restart-app %s\nReason: The page changed.\nAction: restart-device %s\n\n- New page.\n' "$APPV" "$DEV" >"$R/repo/changes-$APPV.txt"
$L ak-update check force >/dev/null
check "restart-device of an installed version does not count for the next update" '( cd "$R"; . "$PKG_DIR/lib.sh"; ak_update_fields ) | grep -q "\"action\":\"restart-app\""'
echo "$R/repo/kindle-devkit_$APPV.kpkg" >"$STATE/kpm_next"
$L ak-update install manual >/dev/null
wait_updater
check "restart-app is pending after its update, the tile shows attention" '[ "$(lib ak_update_pending)" = restart-app ] && icon_is "$PKG_DIR/scriptlets/badges/attention.icon"'
lib ak_update_opened
check "opening the app again clears restart-app and the attention" '[ -z "$(lib ak_update_pending)" ] && ! icon_is "$PKG_DIR/scriptlets/badges/attention.icon" && grep -q "restart-app after the update to $APPV is done: the app was opened again" "$UD/update.log"'
check "update-act without a pending action: none" '[ "$($L ak-update act)" = none ]'
printf 'action=restart-app\nversion=%s\nboot=boot-two\n' "$APPV" >"$UD/pending"
check "a restart of the Kindle also does a pending restart of the app" 'echo boot-three >"$R/proc/sys/kernel/random/boot_id" && [ -z "$(lib ak_update_pending)" ] && [ ! -e "$UD/pending" ]'
rm -rf "$R/proc/sys"
printf 'cpu 1 2 3\nbtime 1797000000\n' >"$R/proc/stat"
check "without boot_id the boot time of /proc/stat tells the restarts apart" '[ "$(lib ak_boot_id)" = btime-1797000000 ]'

# the uninstall guard
sleep 30 & echo $! >"$RUNDIR/update.pid"
sh "$PKG_DIR/uninstall.sh" >/dev/null 2>&1
check "a full uninstall during a self-update keeps everything" '[ -f "$DOC" ] && [ -f "$R/etc/upstart/kindle-devkit.conf" ] && [ -d "$UD" ]'
kill "$(cat "$RUNDIR/update.pid")" 2>/dev/null; rm -f "$RUNDIR/update.pid"
cleanup_watchers

# the server actions of the page
export AK_TOKEN=0123456789abcdef AK_PORT=45000 AK_API="$PKG_DIR/app/api.sh"
check "update-status answers the update fields" 'ureq "/api/update-status?t=$AK_TOKEN" | tail -n 1 | grep -q "^{\"ok\":true,\"update\":{\"enabled\":true,\"state\":\"updated\""'
check "update-set changes update_auto and refuses other names" 'ureq "/api/update-set?t=$AK_TOKEN&k=update_auto&v=check" | head -n 1 | grep -q " 200 " && [ "$(lib get update_auto)" = check ] && ureq "/api/update-set?t=$AK_TOKEN&k=lang&v=de" | head -n 1 | grep -q " 400 "'
check "update-install without an offered version answers 409 none" 'ureq "/api/update-install?t=$AK_TOKEN" | tail -n 1 | grep -q "\"error\":\"none\""'
check "update-dismiss ends the note" 'ureq "/api/update-dismiss?t=$AK_TOKEN" | tail -n 1 | grep -q "\"state\":\"none\""'
# App updates opens (kit 3.3): update-check?why=open
echo "NOT_CONNECTED" >"$STATE/wifi"
lib set_setting update_url "https://example.invalid/r/manifest.v2.json"
lib ak_upd_set check_error "" check_failed "" tried 7
check "update-check?why=open without Wi-Fi: 200, wifi false, no check started or recorded" 'ureq "/api/update-check?why=open&t=$AK_TOKEN" >"$R/uc.out" && head -n 1 "$R/uc.out" | grep -q " 200 " && tail -n 1 "$R/uc.out" | grep -q "\"checking\":false,.*\"wifi\":false}" && sleep 1 && [ -z "$(upd check_error)" ] && [ "$(upd tried)" = 7 ] && [ ! -d "$RUNDIR/update-check.lock" ]'
check "update-check (Check now) without Wi-Fi still records the missing Wi-Fi" 'ureq "/api/update-check?t=$AK_TOKEN" | head -n 1 | grep -q " 202 " && _n=0; while [ -z "$(upd check_error)" ] && [ $_n -lt 20 ]; do sleep 0.25; _n=$((_n + 1)); done; [ "$(upd check_error)" = wifi ]'
rm -f "$STATE/wifi"
lib set_setting update_url ""
check "update-check?why=open with a reachable source: 202, a check runs and records its time" 'lib ak_upd_set checked 1 && ureq "/api/update-check?why=open&t=$AK_TOKEN" | head -n 1 | grep -q " 202 " && _n=0; while [ "$(upd checked)" = 1 ] && [ $_n -lt 40 ]; do sleep 0.25; _n=$((_n + 1)); done; [ "$(upd checked)" -gt 1 ] && [ -z "$(upd check_error)" ]'
unset AK_TOKEN AK_PORT AK_API
sh "$PKG_DIR/uninstall.sh" >/dev/null 2>&1
check "the full uninstall removes the update folder" '[ ! -e "$UD" ]'

# ---------------------------------------------------------------- page and texts

check "language files are complete (tests/check-i18n.sh)" 'sh "$HERE/check-i18n.sh" >"$TMP_BASE/i18n.out" 2>&1 || { cat "$TMP_BASE/i18n.out"; false; }'
if command -v node >/dev/null 2>&1; then
    for js in "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js"; do
        check "${js#"$REPO"/} parses" 'node -e "new Function(require(\"fs\").readFileSync(process.argv[1], \"utf8\"))" "$js"'
    done
else
    skip "page and texts: appkit.js and app.js parse" "node"
fi
if command -v node >/dev/null 2>&1; then
    node "$HERE/kit-web.js" "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js" "$REPO/package/app/waf/index.html" >"$TMP_BASE/kit.out" 2>&1
    rc=$?
    cat "$TMP_BASE/kit.out"
    PASS=$((PASS + $(grep -c "^ok " "$TMP_BASE/kit.out")))
    FAIL=$((FAIL + $(grep -c "^FAIL " "$TMP_BASE/kit.out")))
    [ "$rc" = 0 ] || [ "$(grep -c "^FAIL " "$TMP_BASE/kit.out")" != 0 ] || not_ok "tests/kit-web.js ran"
else
    skip "page and texts: tests/kit-web.js" "node"
fi
# The library tile (portrait, with the name) and the app icon of the loading
# screen (square) are two pictures now; both must come from make-icon.py
# and the committed symbol, so a new run gives the same bytes.
if command -v python3 >/dev/null 2>&1 && python3 -I -c "import PIL" 2>/dev/null && command -v rsvg-convert >/dev/null 2>&1; then
    IC=$TMP_BASE/icon-check
    sh "$REPO/tools/icons.sh" "$IC" >/dev/null 2>&1
    check "all library tiles and app.png are what tools/icons.sh makes from tools/icons/" '( for f in "$REPO"/package/scriptlets/kdev-*.sh; do cmp -s "$IC/${f##*/}" "$f" || exit 1; done ) && cmp -s "$IC/app.png" "$REPO/package/app/waf/icons/app.png"'
    MB=$TMP_BASE/badge
    mkdir -p "$MB"
    for n in 1 2; do python3 -I "$REPO/tools/make-icon.py" --symbol "$REPO/tools/icons/qa-awake.svg" --name "4 h" --badge "$REPO/tools/icons/kindle-devkit.svg" --tile "$MB/t$n.png" >/dev/null 2>&1; done
    check "make-icon.py --badge gives byte-identical tiles" 'cmp -s "$MB/t1.png" "$MB/t2.png"'
    check "the badge sits at the bottom right above the menu dots, the check mark area stays white" 'python3 -I -c "
import sys
from PIL import Image
im = Image.open(sys.argv[1])
dark = lambda box: sum(1 for v in im.crop(box).getdata() if v < 128)
sys.exit(0 if dark((329, 480, 459, 610)) > 500 and dark((0, 615, 477, 729)) == 0 and dark((329, 0, 477, 40)) == 0 else 1)" "$MB/t1.png"'
    check "make-icon.py refuses a missing badge" '! python3 -I "$REPO/tools/make-icon.py" --symbol "$REPO/tools/icons/qa-awake.svg" --name x --badge /nonexistent --tile "$MB/x.png" >/dev/null 2>&1'
else
    skip "page and texts: tiles and app.png made by tools/icons.sh" "python3 with Pillow and rsvg-convert"
fi
check "every library tile is a portrait tile of 477 x 729 under 16 KB" '( for f in "$REPO"/package/scriptlets/kdev-*.sh; do i=$(sed -n "s/^# Icon: data:image\/png;base64,//p" "$f"); [ "$(printf %s "$i" | base64 -d 2>/dev/null | od -An -tu1 -j16 -N8 | tr -s " " | sed "s/^ //")" = "0 0 1 221 0 0 2 217" ] && [ "${#i}" -lt 16384 ] || exit 1; done )'
check "the quick action entries run kpm launch with their action" '( for q in "awake-1h:awake-on 1h" "awake-4h:awake-on 4h" "awake-inf:awake-on inf" "awake-off:awake-off" "refresh:power refresh" "ui-restart:power ui"; do grep -qx "/var/local/kmc/bin/kpm launch kindle-devkit ${q#*:} 2>/dev/null" "$REPO/package/scriptlets/kdev-${q%%:*}.sh" || exit 1; done )'
QA=$(sed -n 's/^AK_QUICK_ACTIONS="\(.*\)"$/\1/p' "$REPO/package/lib.sh")
check "every quick action has an entry and the app lists them all" '[ -n "$QA" ] && ( for q in $QA; do [ -f "$REPO/package/scriptlets/kdev-$q.sh" ] && grep -q "\"$q\"" "$REPO/package/app/waf/app.js" || exit 1; done ) && [ "$(ls "$REPO/package/scriptlets" | grep -c "\.sh$")" = 7 ]'
check "the page has the reset button with the kit icon, bound with bindPress" 'grep -q "<button id=\"b-reset\" class=\"power\" type=\"button\"><img class=\"picon\" src=\"icons/reset.svg\"" "$REPO/package/app/waf/index.html" && grep -q "AK.bindPress(\"b-reset\", openReset)" "$REPO/package/app/waf/app.js" && grep -q "AK.bindPress(\"b-quick\", openQuick)" "$REPO/package/app/waf/app.js"'
# ES5 only: no arrow functions, let/const, template strings or classes.
check "the page scripts use ES5 only" '! grep -nE "=>|\blet |\bconst |\`|^\s*class " "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js"'
check "the page has the power button with its icon, bound with bindPress" 'grep -q "<button id=\"b-power\" class=\"power\" type=\"button\"><img class=\"picon\" src=\"icons/power.svg\"" "$REPO/package/app/waf/index.html" && grep -q "AK.bindPress(\"b-power\", openPower)" "$REPO/package/app/waf/app.js"'
check "the page has the row App updates and the update note, from the kit" 'grep -q "<button id=\"b-updates\" class=\"small\" type=\"button\">" "$REPO/package/app/waf/index.html" && grep -q "<div id=\"upd\" class=\"hidden\"></div>" "$REPO/package/app/waf/index.html" && grep -q "AK.bindPress(\"b-updates\", openUpdates)" "$REPO/package/app/waf/app.js" && grep -q "AK.updateNote(\"upd\", s, " "$REPO/package/app/waf/app.js"'
check "config.xml has no kindle:gestures block" '! grep -q "<kindle:gestures" "$REPO/package/app/waf/config.xml"'
check "buttons are never disabled" '! grep -n "disabled" "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js" | grep -v "^[^:]*:[0-9]*: *//\|never \"disabled\""'
check "the scriptlet opens the app with kpm" 'grep -qx "/var/local/kmc/bin/kpm launch kindle-devkit app 2>/dev/null" "$REPO/package/scriptlets/kdev-app.sh"'

# ---------------------------------------------------------------- build

# The package archive: member names without "./" (KPM 0.2.2 of jb.sh 2.2.1
# refuses "./manifest.json"), owner 0/0, the same bytes on a second build.
if command -v python3 >/dev/null 2>&1 && tar --version 2>/dev/null | grep -q GNU; then
    B=$TMP_BASE/build
    DIST=$B/1 sh "$REPO/tools/build.sh" >/dev/null 2>&1
    DIST=$B/2 sh "$REPO/tools/build.sh" >/dev/null 2>&1
    KP=$(find "$B/1" -maxdepth 1 -name "kindle-devkit_*.kpkg" | head -n 1)
    check "tools/build.sh builds a package" '[ -s "$KP" ] && [ -s "$B/1/repo/manifest.v2.json" ]'
    check "no archive member starts with ./ or /" '[ -n "$(tar -tzf "$KP")" ] && ! tar -tzf "$KP" | grep -q "^\.\{0,1\}/"'
    check "manifest.json, install.sh and dialogs.sh are members without a folder in front" 'tar -tzf "$KP" | grep -qx manifest.json && tar -tzf "$KP" | grep -qx install.sh && tar -tzf "$KP" | grep -qx dialogs.sh'
    check "every member has owner 0/0" '! tar -tvzf "$KP" | awk "{print \$2}" | grep -qv "^0/0$"'
    check "two builds give the same archive" 'cmp -s "$KP" "$B/2/${KP##*/}"'
    check "the package version is the one of manifest.json" 'v=$(python3 -I -c "import json,sys; print(\".\".join(map(str, json.load(open(sys.argv[1]))[\"version\"])))" "$REPO/package/manifest.json"); [ "${KP##*/}" = "kindle-devkit_$v.kpkg" ]'
    check "the release files: manifest, package, what is new and SHA256SUMS that match" 'v=${KP##*/kindle-devkit_}; v=${v%.kpkg}; [ -s "$B/1/repo/changes-$v.txt" ] && (cd "$B/1/repo" && sha256sum -c SHA256SUMS >/dev/null 2>&1) && [ "$(wc -l <"$B/1/repo/SHA256SUMS")" = 3 ] && ! grep -q "\*\*\|\`" "$B/1/repo/changes-$v.txt"'
    check "the kit reads the version of the release manifest" '( . "$PKG_DIR/lib.sh" 2>/dev/null; ak_repo_versions "$B/1/repo/manifest.v2.json" kindle-devkit ) | grep -qx "$(python3 -I -c "import json,sys; print(\".\".join(map(str, json.load(open(sys.argv[1]))[\"version\"])))" "$REPO/package/manifest.json")"'
    # Actions after an update (kit 3.1): the CHANGELOG marker becomes the
    # header of changes-VERSION.txt, which the kit reads.
    BV=$(python3 -I -c "import json,sys; print(\".\".join(map(str, json.load(open(sys.argv[1]))[\"version\"])))" "$REPO/package/manifest.json")
    printf '# Changelog\n\n## [Unreleased]\n\n<!-- update-action: restart-app -->\n\n## [%s] - x\n\n<!-- update-action: restart-device -->\n<!-- update-reason: The kernel module changed. -->\n<!-- update-reason-de: Das Kernelmodul ist neu. -->\n\n### Changed\n\n- **New** `module`.\n\n## [0.0.2] - y\n\n<!-- update-action: restart-app -->\n\n- x\n\n## [0.0.1] - z\n\n<!-- update-action: none -->\n' "$BV" >"$B/cl-act.md"
    CHANGELOG=$B/cl-act.md DIST=$B/act sh "$REPO/tools/build.sh" >/dev/null 2>&1
    check "build: the marker gives the header (newest first, none and Unreleased left out), the text has no comments" '[ "$(cat "$B/act/repo/changes-$BV.txt")" = "$(printf "Action: restart-device %s\nReason: The kernel module changed.\nReason-de: Das Kernelmodul ist neu.\nAction: restart-app 0.0.2\n\nChanged\n\n- New module." "$BV")" ]'
    check "build: the kit takes restart-device from that header, without it none" '( . "$PKG_DIR/lib.sh" 2>/dev/null; ak_changes_split "$B/act/h" "$B/act/b" <"$B/act/repo/changes-$BV.txt"; ak_update_action 0.0.1 "$BV" <"$B/act/h" ) | grep -qx action=restart-device && ( . "$PKG_DIR/lib.sh" 2>/dev/null; ak_update_action 0.0.1 "$BV" </dev/null ) | wc -c | grep -qx 0'
    printf '## [%s]\n\n- x\n' "$BV" >"$B/cl-none.md"
    CHANGELOG=$B/cl-none.md DIST=$B/none sh "$REPO/tools/build.sh" >/dev/null 2>&1
    check "build: without a marker no header (as before)" '[ "$(cat "$B/none/repo/changes-$BV.txt")" = "- x" ]'
    printf '## [%s]\n\n<!-- update-action: reboot-now -->\n' "$BV" >"$B/cl-bad.md"
    printf '## [%s]\n\n<!-- update-reason: no action -->\n' "$BV" >"$B/cl-bad2.md"
    check "build: an unknown action or a reason without an action stops the build" '! CHANGELOG=$B/cl-bad.md DIST=$B/bad sh "$REPO/tools/build.sh" >/dev/null 2>&1 && ! CHANGELOG=$B/cl-bad2.md DIST=$B/bad2 sh "$REPO/tools/build.sh" >/dev/null 2>&1'
else
    skip "build: package archive" "python3 and GNU tar"
fi

# ---------------------------------------------------------------- end

kill_leftovers
check "no process of the suite is left over" '[ -z "$(leftover_pids)" ]'
finish
trap - EXIT
echo
echo "$PASS passed, $FAIL failed, $SKIP skipped"
[ "$FAIL" -eq 0 ]
