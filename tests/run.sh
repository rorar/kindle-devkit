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

# setup NAME builds a fresh fake Kindle and exports the stub environment.
setup() {
    cleanup_watchers
    R=$TMP_BASE/$1
    rm -rf "$R"
    mkdir -p "$R/pkg" "$R/stubs" "$R/state" "$R/mnt/us/documents" "$R/var/local/system" "$R/tmp" "$R/proc"
    cp -R "$REPO/package/." "$R/pkg/"
    export KT_ROOT="$R" PKG_DIR="$R/pkg" KT_STUBS="$R/stubs" STATE="$R/state"
    export KDEV_WATCH_INTERVAL=1 AK_APPREG_WAIT=0
    RUNDIR=$R/tmp/kindle-devkit
    SETTINGS=$R/mnt/us/kindle-devkit/settings.txt
    L="sh $PKG_DIR/launch.sh"
    echo '{"battInfo":[{"type":"PRIMARY","cap":65,"charging":false}],"state":"STANDALONE"}' >"$STATE/batt"
    cat >"$R/stubs/lipc-set-prop" <<'EOS'
#!/bin/sh
echo "lipc-set-prop $*" >>"$STATE/calls"
[ "$2" = preventScreenSaver ] && echo "$3" >"$STATE/prevent"
exit 0
EOS
    cat >"$R/stubs/lipc-get-prop" <<'EOS'
#!/bin/sh
case "$2" in
    battStateInfo) cat "$STATE/batt" ;;
    preventScreenSaver) cat "$STATE/prevent" 2>/dev/null || echo 0 ;;
    state) echo active ;;
    activeApp) cat "$STATE/active_app" 2>/dev/null ;;
esac
EOS
    printf '#!/bin/sh\necho "sqlite3 $*" >>"$STATE/calls"\nexit ${STUB_SQLITE_RC:-0}\n' >"$R/stubs/sqlite3"
    printf '#!/bin/sh\necho "tcpsvd $*" >>"$STATE/calls"\nexec sleep 30\n' >"$R/stubs/tcpsvd"
    printf '#!/bin/sh\nexec "$@"\n' >"$R/stubs/setsid"
    printf '#!/bin/sh\ncat "$STATE/pidof" 2>/dev/null || exit 1\n' >"$R/stubs/pidof"
    printf '#!/bin/sh\n[ -f "$STATE/ip" ] && printf "3: wlan0: <UP>\\n    inet %%s/24 brd 192.0.2.255 scope global wlan0\\n" "$(cat "$STATE/ip")"\nexit 0\n' >"$R/stubs/ip"
    chmod 755 "$R/stubs/"*
}

# cleanup_watchers stops the watchers and servers of the last part.
cleanup_watchers() {
    [ -n "${R:-}" ] || return 0
    for f in "$R/tmp/kindle-devkit/watch.pid" "$R/tmp/kindle-devkit/app-server.pid" "$R/tmp/kindle-devkit/job.pid"; do
        p=$(cat "$f" 2>/dev/null)
        case "$p" in ""|*[!0-9]*) ;; *) kill "$p" 2>/dev/null ;; esac
    done
}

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
printf '# comment\nbattery_min=20\n' >"$SETTINGS"
check "set_setting keeps comments" 'lib set_setting battery_min 10 && grep -q "^# comment" "$SETTINGS" && grep -qx "battery_min=10" "$SETTINGS"'
check "set_setting refuses an invalid value" '! lib set_setting battery_min 99 && grep -qx "battery_min=10" "$SETTINGS"'
check "set_setting refuses an unknown name" '! lib set_setting reboot now && ! grep -q reboot "$SETTINGS"'
check "set_setting refuses a language without catalog" '! lib set_setting lang xx'
printf '\357\273\277battery_min=20\r\n' >"$SETTINGS"
check "settings with BOM and CRLF are read" '[ "$(lib get battery_min)" = 20 ]'
rm -f "$SETTINGS"

# ---------------------------------------------------------------- install

setup install
sh "$PKG_DIR/install.sh" >"$R/out" 2>&1
rc=$?
WAF=$R/var/local/mesquite/kindle-devkit
check "install.sh ends with 0" '[ "$rc" = 0 ]'
check "install copies the app entry and the quick actions" '[ -f "$R/mnt/us/documents/kdev-app.sh" ] && [ -f "$R/mnt/us/documents/kdev-awake-on.sh" ] && [ -f "$R/mnt/us/documents/kdev-awake-off.sh" ]'
check "install creates the settings file" 'grep -qx "battery_min=15" "$R/mnt/us/kindle-devkit/settings.txt"'
check "install puts page, kit and texts into the WAF folder" '[ -f "$WAF/index.html" ] && [ -f "$WAF/appkit.js" ] && [ -f "$WAF/icons/state-inf.svg" ] && [ -f "$WAF/icons/state-ok.svg" ] && grep -q "var AK_I18N" "$WAF/i18n.js"'
check "install registers the app with its own id" 'tr "\n" " " <"$STATE/calls" | grep -q "sqlite3 [^ ]*/var/local/appreg.db PRAGMA busy_timeout=3000;.*VALUES(.io.github.rorar.kindledevkit.,.command.,./usr/bin/mesquite -l io.github.rorar.kindledevkit -c file:///var/local/mesquite/kindle-devkit/.)"'
check "install asks the library to rescan" 'grep -q "lipc-set-prop com.lab126.scanner doFullScan 1" "$STATE/calls"'
if command -v node >/dev/null 2>&1; then
    check "i18n.js is valid JavaScript with de and en" 'node -e "var s=require(\"fs\").readFileSync(process.argv[1],\"utf8\"); var o=new Function(s + \"; return AK_I18N;\")(); if(!o.de[\"app.title\"]||!o.en[\"app.title\"]) process.exit(1)" "$WAF/i18n.js"'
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
sh "$PKG_DIR/uninstall.sh" >/dev/null 2>&1
rc=$?
check "uninstall.sh ends with 0" '[ "$rc" = 0 ]'
check "uninstall ends the keep-awake mode" 'prevent_is 0 && $L status | grep -qx "awake=off"'
check "uninstall removes scriptlets and their .sdr folders" '[ -z "$(ls "$R/mnt/us/documents" | grep "^kdev-")" ]'
check "uninstall removes the app" '[ ! -e "$WAF" ] && [ ! -e "$R/var/local/mesquite/io.github.rorar.kindledevkit" ] && grep -q "DELETE FROM properties WHERE handlerId=.io.github.rorar.kindledevkit" "$STATE/calls"'
check "uninstall keeps the settings" '[ -f "$R/mnt/us/kindle-devkit/settings.txt" ]'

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
check "status is JSON with the fields of the app" 'grep -q "^{\"ok\":true,\"package\":\"0.2.0\",\"lang\":\"en\"" "$R/status.json" && grep -q "\"awake\":false" "$R/status.json" && grep -q "\"battery\":65,\"charging\":false" "$R/status.json"'
if command -v python3 >/dev/null 2>&1; then
    check "status parses as JSON" 'python3 -I -c "import json,sys; json.load(open(sys.argv[1]))" "$R/status.json"'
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
check "status reports Wi-Fi and SSH" 'body "/api/status?$T" | grep -q "\"wifi_ip\":\"192.0.2.17\",\"ssh\":true,\"ssh_port\":\"22\""'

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
echo com.lab126.booklet.home >"$STATE/active_app"
AK_WATCH_WAIT=1 $L app-watch "$OLD_PID" "$OLD_PORT" >/dev/null 2>&1
check "an old watcher leaves a newer session alone" '[ -f "$SESSION" ] && kill -0 "$NEW_PID" 2>/dev/null'
kill "$NEW_PID" 2>/dev/null
echo io.github.rorar.kindledevkit >"$STATE/active_app"
AK_APP_MAX_SECONDS=2 AK_WATCH_WAIT=1 $L app-watch "$NEW_PID" "$(sed -n 's/.*"port": \([0-9]*\).*/\1/p' "$SESSION")" >/dev/null 2>&1
check "the session ends after the time limit even in front" '[ ! -e "$SESSION" ]'
$L awake-off >/dev/null

# ---------------------------------------------------------------- page and texts

check "language files are complete (tests/check-i18n.sh)" 'sh "$HERE/check-i18n.sh" >"$TMP_BASE/i18n.out" 2>&1 || { cat "$TMP_BASE/i18n.out"; false; }'
if command -v node >/dev/null 2>&1; then
    for js in "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js"; do
        check "${js#"$REPO"/} parses" 'node -e "new Function(require(\"fs\").readFileSync(process.argv[1], \"utf8\"))" "$js"'
    done
fi
# ES5 only: no arrow functions, let/const, template strings or classes.
check "the page scripts use ES5 only" '! grep -nE "=>|\blet |\bconst |\`|^\s*class " "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js"'
check "config.xml has no kindle:gestures block" '! grep -q "<kindle:gestures" "$REPO/package/app/waf/config.xml"'
check "buttons are never disabled" '! grep -n "disabled" "$REPO/package/appkit/web/appkit.js" "$REPO/package/app/waf/app.js" | grep -v "^[^:]*:[0-9]*: *//\|never \"disabled\""'
check "the scriptlet opens the app with kpm" 'grep -qx "/var/local/kmc/bin/kpm launch kindle-devkit app 2>/dev/null" "$REPO/package/scriptlets/kdev-app.sh"'

# ---------------------------------------------------------------- end

cleanup_watchers
rm -rf "$TMP_BASE"
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
