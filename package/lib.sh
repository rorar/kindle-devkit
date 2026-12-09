# shellcheck shell=sh disable=SC2034
# (SC2034: the path variables are used by the scripts that source this file.)
# lib.sh - device logic of kindle-devkit. Sourced by launch.sh, install.sh,
# uninstall.sh and app/api.sh. POSIX sh only.
#
# Keep-awake mode: the property preventScreenSaver of powerd stops the
# screen saver and with it the sleep, so Wi-Fi and SSH stay up. A watcher
# process ends the mode at its deadline or when the battery guard fires,
# and sets the property again if another program reset it. Everything lives
# in /tmp, so a restart of the Kindle ends the mode.

KT_ROOT=${KT_ROOT:-}
AK_APP=kindle-devkit
AK_WAF_ID=io.github.rorar.kindledevkit
PKG_DIR=${PKG_DIR:-$KT_ROOT/mnt/us/kmc/kpm/packages/$AK_APP}
AK_DEFAULTS="lang=auto battery_min=15"
# The app may stay open for a long session while the Kindle is kept awake.
AK_APP_MAX_SECONDS=${AK_APP_MAX_SECONDS:-28800}
# shellcheck source=package/appkit/appkit.sh
. "$PKG_DIR/appkit/appkit.sh"

RUN=$AK_RUN_DIR
UNTIL=$RUN/awake.until     # deadline in epoch seconds, or "inf"
LABEL=$RUN/awake.label     # what was asked for: 4h, 90m, inf, until 18:00
ENDED=$RUN/awake.ended     # why the last mode ended: time, battery, off
PIDF=$RUN/watch.pid
MAX_SECONDS=86400
BATTERY_STEPS="off 10 15 20 30"

app_valid_setting() {
    case "$1" in
        battery_min)
            for _s in $BATTERY_STEPS; do [ "$2" = "$_s" ] && return 0; done
            return 1 ;;
    esac
    return 1
}

now() { sys date +%s; }

# strip0 N prints N without leading zeros (08 is not a valid number in sh).
strip0() {
    _z=$1
    while :; do
        case "$_z" in 0?*) _z=${_z#0} ;; *) break ;; esac
    done
    echo "${_z:-0}"
}

# seconds_of DURATION prints the seconds of 30m, 4h, 90s or 90 (seconds).
# Empty means the default of 4 h.
seconds_of() {
    case "$1" in
        "") echo 14400 ;;
        *[!0-9mhs]*|m*|h*|s*|*[mhs]*[0-9mhs]) return 1 ;;
        *m) echo $(( $(strip0 "${1%m}") * 60 )) ;;
        *h) echo $(( $(strip0 "${1%h}") * 3600 )) ;;
        *s) strip0 "${1%s}" ;;
        *) strip0 "$1" ;;
    esac
}

# clock_hm TIME prints a time of day as HH:MM, from 18:00, 8:30 or 1800.
clock_hm() {
    case "$1" in
        [0-9]:[0-5][0-9]|[0-9][0-9]:[0-5][0-9]) _h=${1%%:*}; _m=${1#*:} ;;
        [0-9][0-9][0-5][0-9]) _h=${1%??}; _m=${1#??} ;;
        *) return 1 ;;
    esac
    _h=$(strip0 "$_h")
    _m=$(strip0 "$_m")
    [ "$_h" -le 23 ] || return 1
    printf '%02d:%02d\n' "$_h" "$_m"
}

# seconds_until HH:MM prints the seconds from now to the next HH:MM in the
# Kindle's time: today, or tomorrow if HH:MM has passed.
seconds_until() {
    _hm=$(clock_hm "$1") || return 1
    # One call to date, so the time of day and the epoch belong together.
    # shellcheck disable=SC2046
    set -- $(sys date '+%H %M %S')
    _d=$(( $(strip0 "${_hm%:*}") * 3600 + $(strip0 "${_hm#*:}") * 60 \
        - ($(strip0 "$1") * 3600 + $(strip0 "$2") * 60 + $(strip0 "$3")) ))
    [ "$_d" -le 0 ] && _d=$((_d + 86400))
    echo "$_d"
}

# hm_of EPOCH prints the time of day of EPOCH as HH:MM; day_of EPOCH the date.
hm_of() { sys date -d "@$1" +%H:%M 2>/dev/null; }
day_of() { sys date -d "@$1" +%Y%m%d 2>/dev/null; }

# battery prints "PERCENT CHARGING" (CHARGING: true or false), or nothing.
battery() {
    sys lipc-get-prop com.lab126.powerd battStateInfo 2>/dev/null |
        sed -n 's/.*"cap":\([0-9]*\),"charging":\([a-z]*\).*/\1 \2/p' | head -n 1
}

# battery_low "PERCENT CHARGING" returns 0 if the battery guard ends the
# mode: below the threshold and no charger connected.
battery_low() {
    _min=$(get battery_min)
    [ "$_min" = off ] && return 1
    [ -n "$1" ] || return 1
    [ "${1#* }" = false ] && [ "${1% *}" -lt "$_min" ]
}

prevent() {
    sys lipc-set-prop com.lab126.powerd preventScreenSaver "$1" >/dev/null 2>&1
}

watcher_running() {
    _p=$(cat "$PIDF" 2>/dev/null)
    [ "$_p" = starting ] && return 0
    case "$_p" in ""|*[!0-9]*) return 1 ;; esac
    kill -0 "$_p" 2>/dev/null
}

awake_on() {
    [ -n "$(cat "$UNTIL" 2>/dev/null)" ] && watcher_running
}

start_watcher() {
    watcher_running && return 0
    # The watcher writes its PID itself; a placeholder avoids a second
    # watcher when awake-on is called twice in a row.
    echo starting >"$PIDF"
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$AK_LAUNCH" watch </dev/null >/dev/null 2>&1 &
    else
        sh "$AK_LAUNCH" watch </dev/null >/dev/null 2>&1 &
    fi
}

stop_watcher() {
    _p=$(cat "$PIDF" 2>/dev/null)
    case "$_p" in ""|*[!0-9]*) ;; *) kill "$_p" 2>/dev/null ;; esac
    rm -f "$PIDF"
}

# wifi_address prints the IPv4 address of wlan0, or nothing.
wifi_address() {
    sys ip -4 addr show wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\).*/\1/p' | head -n 1
}

# ssh_port prints the port of the running SSH server (dropbear of Jobman or
# another dropbear), or nothing if none runs.
ssh_port() {
    for _p in $(sys pidof dropbearmulti dropbear 2>/dev/null); do
        _cmd=$(tr '\000' ' ' <"$KT_ROOT/proc/$_p/cmdline" 2>/dev/null)
        [ -n "$_cmd" ] || continue
        case " $_cmd" in *" -p"*) ;; *) echo 22; return 0 ;; esac
        _port=$(printf '%s\n' "$_cmd" | sed -n 's/.* -p *\([0-9.]*:\)\{0,1\}\([0-9][0-9]*\).*/\2/p' | head -n 1)
        [ -n "$_port" ] && { echo "$_port"; return 0; }
    done
    return 1
}
