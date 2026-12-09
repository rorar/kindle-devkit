#!/bin/sh
# launch.sh - kindle-devkit actions. KPM runs it with
# "kpm launch kindle-devkit ACTION [ARG]".
#
#   awake-on [DURATION]  keep the Kindle awake: no screen saver, no sleep,
#                        so Wi-Fi and SSH stay up. DURATION: 30m, 4h (default
#                        4h, at most 24h). Ends by itself after DURATION, or
#                        when the battery falls below 15 % and no charger is
#                        connected.
#   awake-off            normal power saving again
#   status               one line per fact, for people and for scripts
#   watch                internal: the watcher started by awake-on
#
# Nothing is written outside /tmp; a restart of the Kindle ends the mode.

KT_ROOT=${KT_ROOT:-}
PKG_DIR=${PKG_DIR:-$(cd "$(dirname "$0")" && pwd)}
RUN=$KT_ROOT/tmp/kindle-devkit
UNTIL=$RUN/awake.until
PIDF=$RUN/watch.pid
LOG=$RUN/devkit.log
MIN_BATTERY=${KDEV_MIN_BATTERY:-15}
MAX_SECONDS=86400

# sys CMD ...: run a system tool; tests replace tools via $KT_STUBS
sys() {
    if [ -n "${KT_STUBS:-}" ] && [ -x "$KT_STUBS/$1" ]; then
        _c=$1
        shift
        "$KT_STUBS/$_c" "$@"
    else
        "$@"
    fi
}

log() {
    mkdir -p "$RUN"
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >>"$LOG"
}

now() { date +%s; }

# seconds_of DURATION prints seconds for 30m, 4h, 90 (seconds), or nothing.
seconds_of() {
    case "$1" in
        "") echo 14400 ;;
        *[!0-9mhs]*|m*|h*|s*) return 1 ;;
        *m) echo $(( ${1%m} * 60 )) ;;
        *h) echo $(( ${1%h} * 3600 )) ;;
        *s) echo "${1%s}" ;;
        *) echo "$1" ;;
    esac
}

battery() {
    # prints "PERCENT CHARGING" (CHARGING: true/false), or nothing
    sys lipc-get-prop com.lab126.powerd battStateInfo 2>/dev/null |
        sed -n 's/.*"cap":\([0-9]*\),"charging":\([a-z]*\).*/\1 \2/p' | head -n 1
}

prevent() {
    sys lipc-set-prop com.lab126.powerd preventScreenSaver "$1" >/dev/null 2>&1
}

watcher_running() {
    _p=$(cat "$PIDF" 2>/dev/null)
    [ "$_p" = starting ] && return 0
    [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null
}

do_awake_on() {
    _secs=$(seconds_of "${1:-}") || { echo "Bad duration: $1 (examples: 30m, 4h)"; return 2; }
    [ "$_secs" -gt "$MAX_SECONDS" ] && _secs=$MAX_SECONDS
    [ "$_secs" -lt 1 ] && { echo "Bad duration: $1"; return 2; }
    mkdir -p "$RUN"
    echo $(( $(now) + _secs )) >"$UNTIL"
    prevent 1
    if ! watcher_running; then
        # The watcher writes its PID itself; a placeholder avoids a second
        # watcher when awake-on is called twice in a row.
        echo "starting" >"$PIDF"
        if command -v setsid >/dev/null 2>&1; then
            setsid sh "$PKG_DIR/launch.sh" watch </dev/null >/dev/null 2>&1 &
        else
            sh "$PKG_DIR/launch.sh" watch </dev/null >/dev/null 2>&1 &
        fi
    fi
    log "awake on for ${_secs}s"
    echo "Kindle stays awake for $(( _secs / 60 )) min."
}

do_awake_off() {
    _p=$(cat "$PIDF" 2>/dev/null)
    case "$_p" in ""|*[!0-9]*) ;; *) kill "$_p" 2>/dev/null ;; esac
    rm -f "$UNTIL" "$PIDF"
    prevent 0
    log "awake off"
    echo "Kindle saves power again (screen saver on)."
}

do_status() {
    _b=$(battery)
    _until=$(cat "$UNTIL" 2>/dev/null)
    if [ -n "$_until" ] && watcher_running; then
        echo "awake=on"
        echo "awake_left_min=$(( (_until - $(now)) / 60 ))"
    else
        echo "awake=off"
    fi
    echo "prevent_screen_saver=$(sys lipc-get-prop com.lab126.powerd preventScreenSaver 2>/dev/null)"
    echo "power_state=$(sys lipc-get-prop com.lab126.powerd state 2>/dev/null)"
    echo "battery=${_b% *}"
    echo "charging=${_b#* }"
}

# do_watch keeps the mode alive and ends it at the deadline or on low battery.
do_watch() {
    echo $$ >"$PIDF"
    while :; do
        _until=$(cat "$UNTIL" 2>/dev/null)
        [ -n "$_until" ] || break
        if [ "$(now)" -ge "$_until" ]; then
            log "awake ends: time is up"
            break
        fi
        _b=$(battery)
        if [ -n "$_b" ] && [ "${_b#* }" = false ] && [ "${_b% *}" -lt "$MIN_BATTERY" ]; then
            log "awake ends: battery ${_b% *} %"
            break
        fi
        # Other programs (for example the reader) can reset the property.
        prevent 1
        sleep "${KDEV_WATCH_INTERVAL:-30}"
    done
    rm -f "$UNTIL" "$PIDF"
    prevent 0
}

case "${1:-}" in
    awake-on) do_awake_on "${2:-}" ;;
    awake-off) do_awake_off ;;
    status) do_status ;;
    watch) do_watch ;;
    *) echo "usage: launch.sh awake-on [30m|4h] | awake-off | status"; exit 2 ;;
esac
