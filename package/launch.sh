#!/bin/sh
# launch.sh - kindle-devkit actions. KPM runs it with
# "kpm launch kindle-devkit ACTION [ARG ...]".
#
#   app                      open the app "Kindle Devkit"
#   awake-on [DURATION]      keep the Kindle awake: no screen saver, no sleep,
#                            so Wi-Fi and SSH stay up. DURATION: 30m, 4h, 90s
#                            (default 4h, at most 24h)
#   awake-on inf             keep awake until awake-off, the battery guard or
#                            a restart
#   awake-on until HH:MM     keep awake until HH:MM in the Kindle's time
#                            (today, or tomorrow if the time has passed)
#   awake-off                normal power saving again
#   status                   one name=value line per fact, for people and
#                            scripts
#
# Internal: watch (the watcher), awake-pause and awake-resume (upgrade),
# app-watch (the app session watcher).
#
# The battery guard (setting battery_min, default 15 %) ends every mode
# when the battery falls below the threshold and no charger is connected.
# Nothing is written outside /tmp and the package and data folders; a
# restart of the Kindle ends the mode.

PKG_DIR=${PKG_DIR:-$(cd "$(dirname "$0")" && pwd)}
# shellcheck source=package/lib.sh
. "$PKG_DIR/lib.sh"

do_awake_on() {
    case "${1:-}" in
        inf|infinite)
            _until=inf
            _label=inf ;;
        until|*:*)
            [ "$1" = until ] && shift
            _hm=$(clock_hm "${1:-}") || { msg bad_time "${1:-}"; return 2; }
            _secs=$(seconds_until "$_hm")
            _until=$(( $(now) + _secs ))
            _label="until $_hm" ;;
        *)
            _secs=$(seconds_of "${1:-}") || { msg bad_duration "$1"; return 2; }
            [ "$_secs" -gt "$MAX_SECONDS" ] && _secs=$MAX_SECONDS
            [ "$_secs" -lt 1 ] && { msg bad_duration "$1"; return 2; }
            _until=$(( $(now) + _secs ))
            _label=${1:-4h} ;;
    esac
    _b=$(battery)
    if battery_low "$_b"; then
        msg battery_too_low "${_b% *}" "$(get battery_min)"
        return 3
    fi
    mkdir -p "$RUN"
    echo "$_until" >"$UNTIL"
    echo "$_label" >"$LABEL"
    rm -f "$ENDED"
    prevent 1
    start_watcher
    log "awake on: $_label ($_until)"
    case "$_label" in
        inf) msg awake_on_inf ;;
        until*) msg awake_on_until "${_label#until }" "$(( _secs / 60 ))" ;;
        *) msg awake_on_min "$(( _secs / 60 ))" ;;
    esac
}

do_awake_off() {
    stop_watcher
    [ -f "$UNTIL" ] && { mkdir -p "$RUN"; echo off >"$ENDED"; }
    rm -f "$UNTIL" "$LABEL"
    prevent 0
    log "awake off"
    msg awake_off
}

# do_awake_pause stops the watcher but keeps the mode (KPM upgrade: the
# package files are replaced under the running watcher).
do_awake_pause() {
    stop_watcher
    log "awake paused"
}

# do_awake_resume starts the watcher again if a mode is set.
do_awake_resume() {
    [ -n "$(cat "$UNTIL" 2>/dev/null)" ] || return 0
    prevent 1
    start_watcher
    log "awake resumed"
}

do_status() {
    _b=$(battery)
    _until=$(cat "$UNTIL" 2>/dev/null)
    if awake_on; then
        echo "awake=on"
        if [ "$_until" = inf ]; then
            echo "awake_mode=infinite"
            echo "awake_left_min=inf"
        else
            echo "awake_mode=timed"
            echo "awake_left_min=$(( (_until - $(now)) / 60 ))"
            echo "awake_until=$(hm_of "$_until")"
        fi
    else
        echo "awake=off"
        _e=$(cat "$ENDED" 2>/dev/null)
        [ -n "$_e" ] && echo "awake_ended=$_e"
    fi
    echo "prevent_screen_saver=$(sys lipc-get-prop com.lab126.powerd preventScreenSaver 2>/dev/null)"
    echo "power_state=$(sys lipc-get-prop com.lab126.powerd state 2>/dev/null)"
    echo "battery=${_b% *}"
    echo "charging=${_b#* }"
    echo "battery_guard=$(get battery_min)"
    _port=$(ssh_port)
    if [ -n "$_port" ]; then
        echo "ssh=on"
        echo "ssh_port=$_port"
    else
        echo "ssh=off"
    fi
    echo "wifi_address=$(wifi_address)"
}

# do_watch keeps the mode alive and ends it at the deadline or when the
# battery guard fires.
do_watch() {
    echo $$ >"$PIDF"
    _why=""
    while :; do
        _until=$(cat "$UNTIL" 2>/dev/null)
        [ -n "$_until" ] || break
        if [ "$_until" != inf ] && [ "$(now)" -ge "$_until" ]; then
            _why="time"
            break
        fi
        _b=$(battery)
        if battery_low "$_b"; then
            _why="battery"
            log "battery ${_b% *} %"
            break
        fi
        # Other programs (for example the reader) can reset the property.
        prevent 1
        sleep "${KDEV_WATCH_INTERVAL:-30}"
    done
    # Only the current watcher ends the mode (awake-off may have started a
    # new one in between).
    [ "$(cat "$PIDF" 2>/dev/null)" = "$$" ] || exit 0
    if [ -n "$_why" ]; then
        echo "$_why" >"$ENDED"
        log "awake ends: $_why"
    fi
    rm -f "$UNTIL" "$LABEL" "$PIDF"
    prevent 0
}

case "${1:-}" in
    app) app_open || { msg could_not_install_the_app; exit 1; } ;;
    app-watch) app_watch "${2:-}" "${3:-}" ;;
    awake-on) shift; do_awake_on "$@" ;;
    awake-off) do_awake_off ;;
    awake-pause) do_awake_pause ;;
    awake-resume) do_awake_resume ;;
    status) do_status ;;
    watch) do_watch ;;
    *) msg usage; exit 2 ;;
esac
