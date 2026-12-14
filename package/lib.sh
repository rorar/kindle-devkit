# shellcheck shell=sh disable=SC2034
# (SC2034: the path variables are used by the scripts that source this file.)
# lib.sh - device logic of kindle-devkit. Sourced by launch.sh, install.sh,
# uninstall.sh and app/api.sh. POSIX sh only.
#
# Keep-awake mode: the property preventScreenSaver of powerd stops the
# screen saver and with it the sleep, so Wi-Fi and SSH stay up. A watcher
# process ends the mode at its deadline or when the battery guard fires,
# and sets the property again if another program reset it. The mode lives
# in /tmp, so a restart of the Kindle ends it, unless the setting remember
# is on: then state.txt in the data folder keeps it, and the autostart job
# brings it back after the restart (launch.sh boot-restore, see "Remember").

KT_ROOT=${KT_ROOT:-}
AK_APP=kindle-devkit
AK_WAF_ID=io.github.rorar.kindledevkit
PKG_DIR=${PKG_DIR:-$KT_ROOT/mnt/us/kmc/kpm/packages/$AK_APP}
AK_DEFAULTS="lang=auto battery_min=15 light_awake=keep light_dim_after=off light_dim=0 remember=off quick_actions=off auto_dismiss_dialogs=off ui_watchdog=on crash_capture=off"
# Quick actions: library entries scriptlets/kdev-NAME.sh next to the app entry.
AK_QUICK_ACTIONS="awake-1h awake-4h awake-inf awake-off refresh ui-restart"
# The app may stay open for a long session while the Kindle is kept awake.
AK_APP_MAX_SECONDS=${AK_APP_MAX_SECONDS:-28800}
# Updates (app kit 3): the KPM repository of the releases, and the prefix of
# the library entries (the update badge goes on kdev-app.sh).
AK_UPDATE_URL=${AK_UPDATE_URL:-https://github.com/rorar/kindle-devkit/releases/latest/download/manifest.v2.json}
AK_SCRIPTLET_PREFIX=kdev-
# shellcheck source=package/appkit/appkit.sh
. "$PKG_DIR/appkit/appkit.sh"
# Known blocking dialogs of the Kindle and their watcher.
# shellcheck source=package/dialogs.sh
. "$PKG_DIR/dialogs.sh"
# Crash capture of X (setting crash_capture).
# shellcheck source=package/capture.sh
. "$PKG_DIR/capture.sh"

RUN=$AK_RUN_DIR
UNTIL=$RUN/awake.until     # deadline in epoch seconds, or "inf"
LABEL=$RUN/awake.label     # what was asked for: 4h, 90m, inf, until 18:00
ENDED=$RUN/awake.ended     # why the last mode ended: time, battery, off
PIDF=$RUN/watch.pid
MAX_SECONDS=86400
BATTERY_STEPS="off 10 15 20 30"
DIM_STEPS="off 1 5 15"
# Frontlight state of the keep-awake mode (see "Frontlight" below).
LIGHT_USER=$RUN/light.user     # level the user had before kindle-devkit changed it
LIGHT_SET=$RUN/light.set       # level kindle-devkit set last
LIGHT_DIMMED=$RUN/light.dimmed # while dimmed: the level before dimming
TOUCH_FILE=$KT_ROOT/proc/interrupts
# Power actions (launch.sh power): the pending action and the files of the
# Kindle that the actions read.
POWER_PID=$RUN/power.pid
# Written by the Kindle's upstart job "shutdown" as soon as a reboot or
# shutdown begins (/etc/upstart/shutdown.conf).
SHUTDOWN_FLAG=$KT_ROOT/tmp/shutdown_in_progress
# FBInk of KMC (KPM) and of libkh; either can refresh the screen.
FBINK_PATHS="$KT_ROOT/var/local/kmc/bin/fbink $KT_ROOT/mnt/us/libkh/bin/fbink"
FB_MODES=$KT_ROOT/sys/class/graphics/fb0/modes
# Remembered state (setting remember=on), on USB storage: survives a restart.
STATE_FILE=$AK_DATA_DIR/state.txt
# Library entries of older versions that a quick action replaced.
LEGACY_SCRIPTLETS="kdev-awake-on.sh"

# light_level VALUE returns 0 for a whole number from 0 to 24.
light_level() {
    case "$1" in [0-9]|1[0-9]|2[0-4]) return 0 ;; esac
    return 1
}

app_valid_setting() {
    case "$1" in
        battery_min)
            for _s in $BATTERY_STEPS; do [ "$2" = "$_s" ] && return 0; done
            return 1 ;;
        light_awake) [ "$2" = keep ] || [ "$2" = off ] || light_level "$2"; return ;;
        light_dim_after)
            for _s in $DIM_STEPS; do [ "$2" = "$_s" ] && return 0; done
            return 1 ;;
        light_dim) light_level "$2"; return ;;
        remember|auto_dismiss_dialogs|ui_watchdog|crash_capture) [ "$2" = on ] || [ "$2" = off ]; return ;;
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

# power_pending returns 0 while a power action waits or runs.
power_pending() {
    _pp=$(cat "$POWER_PID" 2>/dev/null)
    case "$_pp" in ""|*[!0-9]*) return 1 ;; esac
    kill -0 "$_pp" 2>/dev/null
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

# ---------------------------------------------------------------- frontlight
#
# The light is the powerd property flIntensity: 0 (off) to flMaxIntensity
# (24 on a Paperwhite 4); the kernel device below is /sys/class/backlight.
# The keep-awake mode can set a level of its own (light_awake) and dim the
# light after some minutes without a touch (light_dim_after, light_dim).
# The level the user had before is kept in $LIGHT_USER and comes back when
# the mode ends. If the light is not at the level kindle-devkit set last
# ($LIGHT_SET), the user changed it by hand in the Kindle menu: that level
# then counts as the user's level and stays.

# fl_get prints the light level, or fails if powerd has no such property.
fl_get() {
    _fl=$(sys lipc-get-prop com.lab126.powerd flIntensity 2>/dev/null)
    case "$_fl" in ""|*[!0-9]*) return 1 ;; esac
    echo "$_fl"
}

fl_max() {
    _fm=$(sys lipc-get-prop com.lab126.powerd flMaxIntensity 2>/dev/null)
    case "$_fm" in ""|*[!0-9]*) echo 24 ;; *) echo "$_fm" ;; esac
}

# fl_set LEVEL sets the light and notes the level in $LIGHT_SET.
fl_set() {
    _fs=$1
    _fm=$(fl_max)
    [ "$_fs" -gt "$_fm" ] && _fs=$_fm
    mkdir -p "$RUN"
    echo "$_fs" >"$LIGHT_SET"
    sys lipc-set-prop com.lab126.powerd flIntensity "$_fs" >/dev/null 2>&1
}

# One change of the light state at a time: the watcher, the app and the
# command line can act at the same moment. A lock older than 5 s is stale.
light_lock() {
    mkdir -p "$RUN"
    _lk=0
    while ! mkdir "$RUN/light.lock" 2>/dev/null; do
        _lk=$((_lk + 1))
        [ "$_lk" -ge 5 ] && rmdir "$RUN/light.lock" 2>/dev/null
        sleep 1
    done
}
light_unlock() { rmdir "$RUN/light.lock" 2>/dev/null; }
locked() { light_lock; "$@"; _lrc=$?; light_unlock; return $_lrc; }

# _light_sync takes a level that the user set by hand as the user's level.
_light_sync() {
    _ls=$(cat "$LIGHT_SET" 2>/dev/null)
    [ -n "$_ls" ] || return 0
    _lc=$(fl_get) || return 0
    [ "$_lc" = "$_ls" ] && return 0
    echo "$_lc" >"$LIGHT_USER"
    echo "$_lc" >"$LIGHT_SET"
    rm -f "$LIGHT_DIMMED"
    log "light: changed by hand to $_lc"
    state_save
}
light_sync() { locked _light_sync; }

# light_to LEVEL sets the light; the user's level is kept for later.
_light_to() {
    _light_sync
    _lc=$(fl_get) || return 1
    [ -f "$LIGHT_USER" ] || echo "$_lc" >"$LIGHT_USER"
    rm -f "$LIGHT_DIMMED"
    fl_set "$1"
    log "light: $1 (user level $(cat "$LIGHT_USER" 2>/dev/null))"
    state_save
}
light_to() {
    light_level "$1" || return 2
    locked _light_to "$1"
}

# light_restore end|force puts the user's level back and forgets the state.
# It prints the level, or fails if kindle-devkit did not change the light.
# "end" (end of a mode): a level the user set by hand stays. "force"
# (command line, app): back to the saved level in any case.
_light_restore() {
    [ "$1" = force ] || _light_sync
    _lu=$(cat "$LIGHT_USER" 2>/dev/null)
    rm -f "$LIGHT_USER" "$LIGHT_SET" "$LIGHT_DIMMED"
    state_save
    light_level "$_lu" || return 1
    sys lipc-set-prop com.lab126.powerd flIntensity "$_lu" >/dev/null 2>&1
    log "light: back to $_lu"
    echo "$_lu"
}
light_restore() { locked _light_restore "$@"; }

# light_apply sets the light of the keep-awake mode (setting light_awake):
# at the start of a mode, and when the setting changes during a mode.
light_apply() {
    _la=$(get light_awake)
    case "$_la" in
        keep) light_restore end >/dev/null ;;
        off) light_to 0 ;;
        *) light_to "$_la" ;;
    esac
    return 0
}

# light_dim LEVEL dims the light. It fails if the light is already at or
# below LEVEL; then there is nothing to bring back.
_light_dim() {
    _lc=$(fl_get) || return 1
    [ "$_lc" -gt "$1" ] || return 1
    [ -f "$LIGHT_USER" ] || echo "$_lc" >"$LIGHT_USER"
    echo "$_lc" >"$LIGHT_DIMMED"
    fl_set "$1"
    log "light: dimmed to $1 (was $_lc)"
    state_save
}
light_dim() { locked _light_dim "$1"; }

# light_undim brings back the level from before dimming.
_light_undim() {
    _ld=$(cat "$LIGHT_DIMMED" 2>/dev/null)
    rm -f "$LIGHT_DIMMED"
    light_level "$_ld" || return 0
    fl_set "$_ld"
    log "light: undimmed to $_ld"
}
light_undim() {
    [ -f "$LIGHT_DIMMED" ] || return 0
    locked _light_undim
}

# touch_read sets TOUCH_LINE to the line of the touch screen controller in
# /proc/interrupts. Its counter grows with every touch and stays still
# without one (Paperwhite 4: gt9xx-ts). The framework holds the touch
# device itself, but the interrupt counter is open to everyone. Shell
# builtins only: the watcher reads it every second while the light is
# dimmed. Fails if no touch controller is found.
touch_read() {
    TOUCH_LINE=""
    [ -r "$TOUCH_FILE" ] || return 1
    while IFS= read -r _tl; do
        case "$_tl" in
            *gt9xx*|*goodix*|*cyttsp*|*zforce*|*elan*|*touch*|*[_-]ts)
                TOUCH_LINE=$_tl
                return 0 ;;
        esac
    done <"$TOUCH_FILE"
    return 1
}

# light_lines prints the light state as name=value lines.
light_lines() {
    echo "light=$(fl_get)"
    echo "light_max=$(fl_max)"
    _lu=$(cat "$LIGHT_USER" 2>/dev/null)
    [ -n "$_lu" ] && echo "light_user=$_lu"
    if [ -f "$LIGHT_DIMMED" ]; then echo "light_dimmed=true"; else echo "light_dimmed=false"; fi
    echo "light_awake=$(get light_awake)"
    echo "light_dim_after=$(get light_dim_after)"
    echo "light_dim=$(get light_dim)"
    if touch_read; then echo "touch_detect=true"; else echo "touch_detect=false"; fi
}

# ---------------------------------------------------------------- remember
#
# With remember=on, every change of the keep-awake mode and of the user's
# light level writes STATE_FILE (/mnt/us/kindle-devkit/state.txt):
#
#   awake=inf | until EPOCH | off
#   awake_label=4h            what was asked for, for the app
#   light_user=15             the user's level, if kindle-devkit changed the light
#
# The dim settings are settings (settings.txt) and need no copy. remember=on
# also writes the autostart job /etc/upstart/kindle-devkit.conf (app kit,
# ak_autostart_on); it runs "launch.sh boot-restore" once per boot. remember
# =off removes the job and the file. KDEV_NO_STATE_SAVE=1 keeps the file as
# it is: power reboot and power poweroff end the mode before the restart,
# but the remembered mode shall come back after it.

remember_on() { [ "$(get remember)" = on ]; }

# state_save writes the current mode and light level to STATE_FILE (only
# with remember=on). A file per process, then mv: a reader never sees half
# a file, and two writers at once do not mix their lines.
state_save() {
    [ -n "${KDEV_NO_STATE_SAVE:-}" ] && return 0
    remember_on || return 0
    _su=$(cat "$UNTIL" 2>/dev/null)
    case "$_su" in
        inf) _sa=inf ;;
        ""|*[!0-9]*) _sa=off ;;
        *) _sa="until $_su" ;;
    esac
    _sb=""
    [ "$_sa" = off ] || _sb=$(cat "$LABEL" 2>/dev/null)
    case "$_sb" in *[!0-9a-z:\ ]*) _sb="" ;; esac
    _sl=$(cat "$LIGHT_USER" 2>/dev/null)
    light_level "$_sl" || _sl=""
    mkdir -p "$AK_DATA_DIR" 2>/dev/null || return 1
    _st=$STATE_FILE.$$
    {
        echo "# kindle-devkit: remembered state (setting remember=on)."
        echo "# Written by kindle-devkit; read once after a restart."
        echo "awake=$_sa"
        echo "awake_label=$_sb"
        echo "light_user=$_sl"
    } >"$_st" 2>/dev/null && mv -f "$_st" "$STATE_FILE" 2>/dev/null && return 0
    rm -f "$_st" 2>/dev/null
    return 1
}

# state_get NAME prints a value from STATE_FILE (read as text, never sourced).
state_get() {
    clean_text "$STATE_FILE" | sed -n "s/^$1=//p" | tail -n 1
}

# autostart_wanted returns 0 if something must run at every start of the
# Kindle: remember=on (bring the state back), auto_dismiss_dialogs=on or
# ui_watchdog=on (start the dialog watcher), crash_capture=on (the kernel
# forgets core_pattern at a restart). All use the one job,
# launch.sh boot-restore.
autostart_wanted() { remember_on || guard_wanted || [ "$(get crash_capture)" = on ]; }

# remember_apply makes the autostart job and STATE_FILE follow the
# settings: the job exists while autostart_wanted; STATE_FILE is saved with
# remember=on and removed with off. Returns 1 if the job could not be
# written.
remember_apply() {
    if autostart_wanted; then
        ak_autostart_on boot-restore || return 1
    else
        ak_autostart_off
    fi
    if remember_on; then state_save; else rm -f "$STATE_FILE"; fi
    return 0
}

# wait_powerd waits until powerd answers, at most KDEV_BOOT_WAIT seconds
# (120). After a restart the job runs on framework_ready; powerd is usually
# up, but nothing promises it.
wait_powerd() {
    _wp=0
    _wmax=${KDEV_BOOT_WAIT:-120}
    while [ -z "$(sys lipc-get-prop com.lab126.powerd state 2>/dev/null)" ]; do
        [ "$_wp" -ge "$_wmax" ] && return 1
        sleep 2
        _wp=$((_wp + 2))
    done
    return 0
}

# ---------------------------------------------------------------- quick actions

# ---------------------------------------------------------------- updates
#
# Hooks of the kit's self-update (appkit/update.sh). A power action must
# not be cut by an update; the keep-awake mode and the dialog watcher must
# run after the update as before.

app_update_busy() {
    if power_pending; then echo "power action"; return 0; fi
    return 1
}

# app_device_restart: the restart of the Kindle after an update (app kit
# 3.1, the button of the update banner) is the app's own "power reboot":
# it ends keep-awake (the remembered mode comes back after the start) and
# falls back to "reboot" if powerd does not restart.
app_device_restart() {
    sh "$AK_LAUNCH" power reboot >/dev/null 2>&1
}

app_update_snapshot() {
    echo "awake=$(awake_on && echo on || echo off)"
    echo "until=$(cat "$UNTIL" 2>/dev/null)"
    echo "dialogs=$(dialog_watcher_running && echo on || echo off)"
    echo "autostart=$(ak_autostart_enabled && echo on || echo off)"
}

# app_update_health SNAPSHOT: keep-awake, its deadline, the dialog watcher
# and the autostart job are as before the update (install.sh resumed them).
app_update_health() {
    _uh_w=0
    while :; do
        _uh_now=$(app_update_snapshot)
        _uh_bad=""
        for _uh_k in awake until dialogs autostart; do
            [ "$(sed -n "s/^$_uh_k=//p" "$1" 2>/dev/null)" = "$(printf '%s\n' "$_uh_now" | sed -n "s/^$_uh_k=//p")" ] || _uh_bad="$_uh_bad $_uh_k"
        done
        [ -z "$_uh_bad" ] && return 0
        [ "$_uh_w" -ge 20 ] && break
        sleep 2
        _uh_w=$((_uh_w + 2))
    done
    log "health: changed by the update:$_uh_bad"
    return 1
}

# quick_install puts the app entry and the chosen quick actions into the
# library and removes the others, also those of older versions.
quick_install() {
    install_scriptlets kdev- "$(ak_quick_selected)"
    for _lg in $LEGACY_SCRIPTLETS; do
        rm -f "$DOCS_DIR/$_lg"
        rm -rf "$DOCS_DIR/$_lg.sdr"
    done
}
