#!/bin/sh
# tests/run.sh - tests for package/launch.sh with stand-in Kindle tools.
# Runs with any POSIX sh, also on the Kindle. Changes nothing on the system.

REPO=$(cd "$(dirname "$0")/.." && pwd)
PASS=0
FAIL=0
check() { if eval "$2"; then PASS=$((PASS + 1)); echo "ok   - $1"; else FAIL=$((FAIL + 1)); echo "FAIL - $1"; fi; }

R=${TMPDIR:-/tmp}/kdev-test.$$
mkdir -p "$R/stubs" "$R/state" "$R/tmp"
export KT_ROOT="$R" KT_STUBS="$R/stubs" PKG_DIR="$REPO/package" STATE="$R/state" KDEV_WATCH_INTERVAL=1
echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}],"state":"STANDALONE"}' >"$STATE/batt"
cat >"$R/stubs/lipc-set-prop" <<'EOS'
#!/bin/sh
[ "$2" = preventScreenSaver ] && echo "$3" >"$STATE/prevent"
exit 0
EOS
cat >"$R/stubs/lipc-get-prop" <<'EOS'
#!/bin/sh
case "$2" in
    battStateInfo) cat "$STATE/batt" ;;
    preventScreenSaver) cat "$STATE/prevent" 2>/dev/null || echo 0 ;;
    state) echo active ;;
esac
EOS
chmod 755 "$R/stubs/"*
L="sh $PKG_DIR/launch.sh"

check "a bad duration is refused" '! $L awake-on 5x >/dev/null'
check "a negative-looking duration is refused" '! $L awake-on m >/dev/null'
$L awake-on 30m >"$R/out"
sleep 1
check "awake-on turns the screen saver off" '[ "$(cat "$STATE/prevent")" = 1 ]'
check "awake-on reports the minutes" 'grep -q "awake for 30 min" "$R/out"'
check "status says awake=on" '$L status | grep -qx "awake=on"'
check "status shows battery" '$L status | grep -qx "battery=65"'
check "the watcher runs" 'kill -0 "$(cat "$R/tmp/kindle-devkit/watch.pid")" 2>/dev/null'
$L awake-on 2h >/dev/null
sleep 1
check "a second awake-on keeps one watcher" '[ "$(ps -eo args 2>/dev/null | grep -c "[l]aunch.sh watch")" -le 1 ]'
check "a second awake-on extends the time" '[ "$($L status | sed -n "s/awake_left_min=//p")" -ge 119 ]'
$L awake-off >/dev/null
check "awake-off turns the screen saver on" '[ "$(cat "$STATE/prevent")" = 0 ]'
check "awake-off stops the watcher" '[ ! -f "$R/tmp/kindle-devkit/watch.pid" ]'
check "status says awake=off" '$L status | grep -qx "awake=off"'

$L awake-on 3s >/dev/null
sleep 6
check "the mode ends by itself at the deadline" '[ "$(cat "$STATE/prevent")" = 0 ] && $L status | grep -qx "awake=off"'

$L awake-on 1h >/dev/null
echo '{"battInfo":[{"type":"PRIMARY","cap":10,"charging":false}]}' >"$STATE/batt"
sleep 3
check "low battery without charger ends the mode" '[ "$(cat "$STATE/prevent")" = 0 ]'
echo '{"battInfo":[{"type":"PRIMARY","cap":10,"charging":true}]}' >"$STATE/batt"
$L awake-on 1h >/dev/null
sleep 3
check "low battery while charging keeps the mode" '[ "$(cat "$STATE/prevent")" = 1 ]'
echo 0 >"$STATE/prevent"
sleep 2
check "the watcher sets the property again if something reset it" '[ "$(cat "$STATE/prevent")" = 1 ]'
$L awake-off >/dev/null
$L awake-on 48h >"$R/out"
check "the duration is capped at 24 h" 'grep -q "1440 min" "$R/out"'
$L awake-off >/dev/null

rm -rf "$R"
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
