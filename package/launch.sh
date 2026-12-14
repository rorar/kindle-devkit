#!/bin/sh
# launch.sh - kindle-devkit actions. KPM runs it with
# "kpm launch kindle-devkit ACTION [ARG ...]".
#
#   app                      open the app "Kindle Devkit"
#   app-reload               load the open app page again (it reads its
#                            session anew), without closing the app; exit
#                            1 if the app is not open, 2 if the page did
#                            not ask within 40 s
#   awake-on [DURATION]      keep the Kindle awake: no screen saver, no sleep,
#                            so Wi-Fi and SSH stay up. DURATION: 30m, 4h, 90s
#                            (default 4h, at most 24h)
#   awake-on inf             keep awake until awake-off, the battery guard or
#                            a restart
#   awake-on until HH:MM     keep awake until HH:MM in the Kindle's time
#                            (today, or tomorrow if the time has passed)
#   awake-off                normal power saving again
#   light LEVEL              set the frontlight to LEVEL (0-24, or off); the
#                            level before is kept for "light restore"
#   light restore            back to the level from before kindle-devkit
#                            changed the light
#   light status             frontlight state as name=value lines
#   power ui                 restart the user interface (lab126_gui; start it
#                            if it is down). Apps close; keep-awake and other
#                            programs such as Tailscale keep running.
#   power refresh            full e-ink refresh of the screen (one flash)
#   power reboot             end keep-awake, restore the light, restart the
#                            Kindle
#   power poweroff           end keep-awake, restore the light, shut the
#                            Kindle down
#                            Power actions run detached after a short delay
#                            (1 s for refresh, else 3 s), so the caller (the
#                            app, an SSH session) gets its answer first.
#   status                   one name=value line per fact, for people and
#                            scripts
#   remember on|off|status   on: keep-awake and the light come back after a
#                            restart of the Kindle (state.txt and the upstart
#                            job /etc/upstart/kindle-devkit.conf); off: job
#                            and state.txt are removed
#   quick off|on|LIST        quick actions in the library, LIST: comma list
#                            of awake-1h, awake-4h, awake-inf, awake-off,
#                            refresh, ui-restart. The app entry always stays.
#   reset                    keep-awake off, light back, settings.txt new from
#                            settings.default (the language stays), state.txt
#                            and the autostart job removed, quick actions off,
#                            dialog watcher off
#   dismiss [app-error]      close the known blocking dialogs on the screen
#                            once ("Cloud ist nicht verfügbar", "Softwarefehler",
#                            see dialogs.sh). One line per modal window:
#                            dismissed NAME, failed NAME or unknown KIND W H X Y.
#                            Exit code 0 closed, 1 none there, 2 only unknown
#                            ones, 3 a known one did not close. With
#                            app-error only "Application Error" (the app kit
#                            of another package calls it when its app did
#                            not start)
#   dialogs on|off|status    on: a watcher closes "Cloud ist nicht verfügbar"
#                            whenever it appears, also after a restart (the
#                            autostart job); off: the watcher stops
#   crash-capture on|off|status
#                            on: keep a core of the X server when it crashes
#                            (changes the kernel setting core_pattern, see
#                            capture.sh); off: the setting from before
#   ui-watchdog on|off|status
#                            on: when the user interface stays stopped (a
#                            white screen after a crash of X), start it
#                            again. A crash log is written either way while
#                            a watcher of kindle-devkit runs (dialogs.sh)
#   boot-restore             run by the autostart job once per boot: brings
#                            back the remembered mode and light level
#
# Internal: watch (the watcher), awake-pause and awake-resume (upgrade),
# app-watch (the app session watcher), power-run (a delayed power action),
# dialog-watch (the dialog watcher).
#
# The battery guard (setting battery_min, default 15 %) ends every mode
# when the battery falls below the threshold and no charger is connected.
# The frontlight settings (light_awake, light_dim_after, light_dim) apply
# while a mode runs; when it ends, the user's level comes back.
# Nothing is written outside /tmp and the package and data folders, with
# one exception: remember=on, auto_dismiss_dialogs=on or ui_watchdog=on
# writes the upstart job /etc/upstart/kindle-devkit.conf. Without it a
# restart ends the mode. The UI guard writes crash-*.log into the data
# folder /mnt/us/kindle-devkit.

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
    awake_start "$_until" "$_label" || return
    case "$_label" in
        inf) if remember_on; then msg awake_on_inf_remember; else msg awake_on_inf; fi ;;
        until*) msg awake_on_until "${_label#until }" "$(( _secs / 60 ))" ;;
        *) msg awake_on_min "$(( _secs / 60 ))" ;;
    esac
}

# awake_start UNTIL LABEL starts or extends a mode with the deadline UNTIL
# (epoch seconds or inf). 3: the battery guard refuses (message printed).
awake_start() {
    _b=$(battery)
    if battery_low "$_b"; then
        msg battery_too_low "${_b% *}" "$(get battery_min)"
        return 3
    fi
    _was_on=false
    awake_on && _was_on=true
    mkdir -p "$RUN"
    echo "$1" >"$UNTIL"
    echo "$2" >"$LABEL"
    rm -f "$ENDED"
    prevent 1
    # The light of the mode is set when a mode starts, not when it is
    # extended: the user may have changed it since.
    [ "$_was_on" = true ] || light_apply
    start_watcher
    log "awake on: $2 ($1)"
    state_save
    return 0
}

do_awake_off() {
    stop_watcher
    [ -f "$UNTIL" ] && { mkdir -p "$RUN"; echo off >"$ENDED"; }
    rm -f "$UNTIL" "$LABEL"
    prevent 0
    light_restore end >/dev/null
    state_save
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
    light_lines
    echo "remember=$(get remember)"
    if ak_autostart_enabled; then echo "autostart=on"; else echo "autostart=off"; fi
    ak_autostart_allowed || echo "no_autostart=true"
    echo "quick_actions=$(ak_quick_selected | tr '\n' ',' | sed 's/,$//')"
    dialog_lines
    ui_lines
    capture_lines
}

# ui_lines prints the watchdog setting and the newest crash log of the UI
# guard, if any.
ui_lines() {
    echo "ui_watchdog=$(get ui_watchdog)"
    _uxr=$(x_restarts)
    [ "$_uxr" = 0 ] || echo "x_restarts=$_uxr"
    # shellcheck disable=SC2012 # names of our own files
    _uc=$(ls -t "$AK_DATA_DIR"/crash-*.log 2>/dev/null | head -n 1)
    [ -n "$_uc" ] && echo "ui_crash_last=$_uc"
    return 0
}

# do_ui_watchdog on|off|status switches the watchdog of the user interface
# (dialogs.sh, "UI guard"). on also writes the autostart job. 1: the job
# could not be written (the setting stays off).
do_ui_watchdog() {
    case "${1:-status}" in
        status) ui_lines; return 0 ;;
        on|off) set_setting ui_watchdog "$1" || return 1 ;;
        *) msg bad_watchdog "$1"; return 2 ;;
    esac
    if ! remember_apply; then
        set_setting ui_watchdog off
        remember_apply
        dialogs_apply
        msg watchdog_failed
        return 1
    fi
    dialogs_apply
    if [ "$1" = on ]; then msg watchdog_on; else msg watchdog_off; fi
}

# do_crash_capture on|off|status switches the crash capture of X
# (capture.sh). on also writes the autostart job (the kernel forgets the
# setting at a restart). 1: it could not be set (the setting stays off).
do_crash_capture() {
    case "${1:-status}" in
        status) capture_lines; return 0 ;;
        on|off) set_setting crash_capture "$1" || return 1 ;;
        *) msg bad_capture "$1"; return 2 ;;
    esac
    if ! capture_apply || ! remember_apply; then
        set_setting crash_capture off
        capture_apply
        remember_apply
        msg capture_failed
        return 1
    fi
    if [ "$1" = on ]; then msg capture_on; else msg capture_off; fi
}

# dialog_lines prints the dialog setting, whether its watcher runs, and the
# last dismissal.
dialog_lines() {
    echo "auto_dismiss_dialogs=$(get auto_dismiss_dialogs)"
    if dialog_watcher_running; then echo "dialog_watcher=on"; else echo "dialog_watcher=off"; fi
    echo "dialogs_dismissed=$(cat "$DLG_COUNT" 2>/dev/null || echo 0)"
    _dl=$(cat "$DLG_LAST" 2>/dev/null)
    [ -n "$_dl" ] && echo "dialog_last=$(hm_of "${_dl%% *}") ${_dl#* }"
    return 0
}

# do_dismiss [app-error] closes the known dialogs once (see dialogs.sh);
# with app-error only "Application Error" (used by the app kit of other
# packages when their app did not start).
do_dismiss() {
    case "${1:-}" in ""|app-error) ;; *) msg usage; return 2 ;; esac
    _out=$(dlg_dismiss "${1:-}")
    _rc=$?
    [ -n "$_out" ] && echo "$_out"
    [ "$_rc" = 1 ] && echo "none"
    return "$_rc"
}

# do_dialogs on|off|status switches the dialog watcher. on also writes the
# autostart job, so the watcher starts after a restart. 1: the job could
# not be written (the setting stays off).
do_dialogs() {
    case "${1:-status}" in
        status) dialog_lines; return 0 ;;
        on|off) set_setting auto_dismiss_dialogs "$1" || return 1 ;;
        *) msg bad_dialogs "$1"; return 2 ;;
    esac
    if ! remember_apply; then
        set_setting auto_dismiss_dialogs off
        remember_apply
        dialogs_apply
        msg dialogs_failed
        return 1
    fi
    dialogs_apply
    if [ "$1" = on ]; then msg dialogs_on; else msg dialogs_off; fi
}

# ---------------------------------------------------------------- remember

# do_remember on|off|status switches the remembered state and its autostart
# job. 1: the job could not be written (remember stays off).
do_remember() {
    case "${1:-status}" in
        status)
            echo "remember=$(get remember)"
            if ak_autostart_enabled; then echo "autostart=on"; else echo "autostart=off"; fi
            [ -f "$STATE_FILE" ] && clean_text "$STATE_FILE" | grep -v "^#"
            return 0 ;;
        on|off) set_setting remember "$1" || return 1 ;;
        *) msg bad_remember "$1"; return 2 ;;
    esac
    if remember_apply; then
        if [ "$1" = on ]; then msg remember_on; else msg remember_off; fi
        return 0
    fi
    set_setting remember off
    remember_apply
    msg remember_failed
    return 1
}

# do_quick off|on|LIST chooses the quick actions in the library.
do_quick() {
    set_setting quick_actions "${1:-}" || { msg bad_quick "${1:-}"; return 2; }
    quick_install
    rescan_library
    msg quick_set "$(get quick_actions)"
}

# do_reset puts kindle-devkit back to the state after a new install, but
# keeps the language: keep-awake off, the user's light level back, settings
# from settings.default, no remembered state, no autostart job, no quick
# actions in the library. The kill switch NO_AUTOSTART, if any, stays.
do_reset() {
    _lang=$(get lang)
    do_awake_off >/dev/null
    light_restore force >/dev/null
    stop_dialog_watcher
    ak_autostart_off
    rm -f "$STATE_FILE"
    mkdir -p "$AK_DATA_DIR"
    if sed "s/^lang=.*/lang=$_lang/" "$AK_SETTINGS_DEFAULT" >"$AK_SETTINGS_FILE.tmp"; then
        mv -f "$AK_SETTINGS_FILE.tmp" "$AK_SETTINGS_FILE"
    fi
    quick_install
    rescan_library
    # The defaults: crash capture off, the watchdog on.
    capture_apply
    remember_apply || log "reset: could not write the autostart job"
    dialogs_apply
    log "reset (lang=$_lang)"
    msg reset_done
}

# do_boot_restore brings back the remembered mode and light level after a
# restart. The autostart job runs it detached once per boot, so it never
# holds up the boot; it waits for powerd at most KDEV_BOOT_WAIT seconds.
# A timed mode comes back only if its end still lies ahead (never longer),
# and not if that end is more than 24 h away (clock wrong, or a file edited
# by hand). The light goes back to the user's level first; a mode that
# comes back then sets the light of the mode again (light_awake).
do_boot_restore() {
    if ! ak_autostart_allowed; then
        log "boot-restore: kill switch NO_AUTOSTART, nothing done"
        return 0
    fi
    # An update check may be due (it waits for Wi-Fi by itself).
    ak_update_tick
    dialogs_apply
    # The kernel forgot core_pattern at the restart: set it again if wanted.
    capture_apply
    if ! autostart_wanted; then
        log "boot-restore: remember, auto_dismiss_dialogs, ui_watchdog and crash_capture are off, removing the autostart job"
        ak_autostart_off
        rm -f "$STATE_FILE"
        return 0
    fi
    if ! remember_on; then
        rm -f "$STATE_FILE"
        return 0
    fi
    if [ ! -f "$STATE_FILE" ]; then
        log "boot-restore: nothing remembered"
        return 0
    fi
    _ra=$(state_get awake)
    _rl=$(state_get awake_label)
    _ru=$(state_get light_user)
    log "boot-restore: awake=$_ra light_user=$_ru"
    if ! wait_powerd; then
        log "boot-restore: powerd did not answer within ${KDEV_BOOT_WAIT:-120}s, nothing done"
        return 1
    fi
    # Write the file once at the end, not after every single step.
    KDEV_NO_STATE_SAVE=1
    if light_level "$_ru"; then
        mkdir -p "$RUN"
        echo "$_ru" >"$LIGHT_USER"
        light_restore force >/dev/null
    fi
    case "$_rl" in ""|*[!0-9a-z:\ ]*) _rl="" ;; esac
    case "$_ra" in
        inf)
            awake_start inf inf >/dev/null && log "boot-restore: keep-awake infinite again" ;;
        "until "*)
            _re=${_ra#until }
            case "$_re" in ""|*[!0-9]*) _re=0 ;; esac
            _rn=$(now)
            if [ "$_re" -le "$_rn" ]; then
                log "boot-restore: the timed mode ended while the Kindle was off"
            elif [ $((_re - _rn)) -gt "$MAX_SECONDS" ]; then
                log "boot-restore: end $_re lies more than 24 h ahead, not restored"
            else
                awake_start "$_re" "${_rl:-$(hm_of "$_re")}" >/dev/null &&
                    log "boot-restore: keep-awake until $(hm_of "$_re") again"
            fi ;;
    esac
    KDEV_NO_STATE_SAVE=""
    state_save
    return 0
}

do_light() {
    case "${1:-status}" in
        status) light_lines ;;
        restore)
            if _l=$(light_restore force); then msg light_restored "$_l"; else msg light_nothing_to_restore; fi ;;
        off) light_to 0 && msg light_set 0 ;;
        *)
            light_level "$1" || { msg bad_light "$1"; return 2; }
            light_to "$1" || { msg light_failed; return 1; }
            msg light_set "$1" ;;
    esac
}

# ---------------------------------------------------------------- power
#
# Commands, as found on a Paperwhite 4 with firmware 5.18.1:
#   ui        upstart: "initctl restart lab126_gui", or "start" if it is
#             down (the same as "kdev ui-restart"); see power_ui.
#   refresh   FBInk "-f -s": a flashing full-screen refresh of what is on
#             the screen, without drawing anything. Without FBInk: eips -f.
#   reboot    the powerd property deviceRestart, as the Kindle's own update
#             job (ota-update.conf) does; powerd then runs "reboot". If no
#             shutdown has begun after KDEV_POWER_WAIT seconds, plain
#             "reboot". Both go through upstart's job "shutdown", which
#             shows the Kindle's shutdown screen, stops the services and
#             syncs the file systems.
#   poweroff  "poweroff" without -f: upstart runs "shutdown -h -P now", the
#             same job "shutdown" ends with "poweroff -f", like the
#             Kindle's own shutdown on a critical battery.

# do_power ACTION starts a power action, detached and delayed.
# Exit codes: 2 unknown action, 4 another power action is pending.
do_power() {
    case "${1:-}" in
        ui|refresh|reboot|poweroff) ;;
        *) msg bad_power "${1:-}"; return 2 ;;
    esac
    if power_pending; then
        msg power_busy
        return 4
    fi
    _delay=${KDEV_POWER_DELAY:-3}
    [ "$1" = refresh ] && _delay=${KDEV_REFRESH_DELAY:-1}
    mkdir -p "$RUN"
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$AK_LAUNCH" power-run "$1" "$_delay" </dev/null >/dev/null 2>&1 &
    else
        sh "$AK_LAUNCH" power-run "$1" "$_delay" </dev/null >/dev/null 2>&1 &
    fi
    echo $! >"$POWER_PID"
    log "power $1 in ${_delay}s"
    case "$1" in
        ui) msg power_ui "$_delay" ;;
        refresh) msg power_refresh "$_delay" ;;
        reboot) msg power_reboot "$_delay" ;;
        poweroff) msg power_poweroff "$_delay" ;;
    esac
}

# do_power_run ACTION DELAY: the detached part of do_power.
do_power_run() {
    # do_power wrote the PID of the background job; with a forking setsid
    # that is not this process, so write our own.
    echo $$ >"$POWER_PID"
    _pd=${2:-3}
    case "$_pd" in ""|*[!0-9]*) _pd=3 ;; esac
    sleep "$_pd"
    case "$1" in
        ui) power_ui ;;
        refresh) power_refresh ;;
        reboot|poweroff) power_down "$1" ;;
    esac
    _prc=$?
    rm -f "$POWER_PID"
    return $_prc
}

# power_ui restarts the user interface: "initctl restart lab126_gui" (or
# "start" when it is down), as "kdev ui-restart". X keeps running.
#
# On 2026-12-13 21:03 (Paperwhite 4, 5.18.1) X aborted in the second of
# this restart: glibc "munmap_chunk(): invalid pointer" in FreeGC while X
# closed one of the clients that the restart ended (core of the crash
# capture). The heap of that X, then 6 hours old, was already damaged; 11
# restarts in the emulator with a fresh X did not crash. Stopping x itself
# instead (a fresh X, no count in x_monitor) was tried in the emulator:
# every open app then died with X, and appmgrd showed "Application
# Error" each time. So the restart stays, and when X dies during it,
# power_ui starts lab126_gui itself as soon as X runs again (the UI guard
# would wait 15 s and up to a watch interval more). Each step is logged
# with its time and x.restarts.
power_ui() {
    _pu0=$(now)
    _pux=$(x_restarts)
    log "power ui: restarting lab126_gui (x.restarts $_pux, Xorg $(sys pidof Xorg 2>/dev/null))"
    echo "restarted $_pu0" >"$UI_STATE"
    sys initctl restart lab126_gui >/dev/null 2>&1 || sys initctl start lab126_gui >/dev/null 2>&1
    _pun=0
    while [ "$_pun" -lt "${KDEV_UI_BACK_WAIT:-180}" ]; do
        # Done when the UI runs, X stayed, and the first 20 s are over (X
        # died 3 s into the restart on 2026-12-13). unknown: no upstart.
        case "$(ui_job_state lab126_gui)" in
            unknown) break ;;
            running) [ "$(x_restarts)" = "$_pux" ] && [ "$_pun" -ge "${KDEV_UI_WATCH:-20}" ] && break ;;
        esac
        if [ "$(x_restarts)" != "$_pux" ]; then
            log "power ui: X was restarted during the restart (x.restarts $(x_restarts)); waiting for X"
            ui_wait_job x running 60 || log "power ui: x did not start within 60s"
            log "power ui: crash log $(ui_crash_log "X crashed during power ui (x.restarts $(x_restarts))" "$_pu0")"
            sleep "${KDEV_UI_SETTLE:-5}"
            log "power ui: starting lab126_gui after $(($(now) - _pu0))s"
            echo "restarted $(now)" >"$UI_STATE"
            sys initctl start lab126_gui >/dev/null 2>&1
            _pux=$(x_restarts)
        fi
        sleep 2
        _pun=$((_pun + 2))
    done
    log "power ui: lab126_gui $(ui_job_state lab126_gui) after $(($(now) - _pu0))s (x.restarts $(x_restarts), Xorg $(sys pidof Xorg 2>/dev/null))"
}

# ui_wait_job JOB running|down SECONDS waits until the upstart job is in
# that state. 0 also when upstart cannot be asked (unknown).
ui_wait_job() {
    _uwn=0
    while :; do
        case "$(ui_job_state "$1")" in "$2"|unknown) return 0 ;; esac
        [ "$_uwn" -ge "$3" ] && return 1
        sleep 1
        _uwn=$((_uwn + 1))
    done
}

# power_refresh flashes the whole screen once with its current content.
power_refresh() {
    for _fb in $FBINK_PATHS; do
        [ -x "$_fb" ] || continue
        "$_fb" -q -f -s >/dev/null 2>&1 && { log "power refresh: $_fb"; return 0; }
    done
    # eips needs the size: /sys/class/graphics/fb0/modes is "U:1072x1448p-0".
    _wh=$(sed -n '1s/^[^:]*:\([0-9]*\)x\([0-9]*\).*/w=\1,h=\2/p' "$FB_MODES" 2>/dev/null)
    [ -n "$_wh" ] || { log "power refresh: no fbink and no screen size"; return 1; }
    log "power refresh: eips $_wh"
    sys eips -s "$_wh" -f >/dev/null 2>&1
}

# power_down reboot|poweroff ends keep-awake like awake-off (the light comes
# back to the user's level), then restarts or shuts down the Kindle.
power_down() {
    log "power $1: ending keep-awake"
    # The remembered state (remember=on) stays: the mode comes back after
    # the start.
    KDEV_NO_STATE_SAVE=1
    do_awake_off >/dev/null
    sync
    if [ "$1" = poweroff ]; then
        log "power poweroff"
        sys poweroff >/dev/null 2>&1 || { log "power poweroff failed"; return 1; }
        return 0
    fi
    log "power reboot: powerd deviceRestart"
    sys lipc-set-prop com.lab126.powerd deviceRestart 1 >/dev/null 2>&1
    _pw=0
    while [ "$_pw" -lt "${KDEV_POWER_WAIT:-30}" ]; do
        [ -e "$SHUTDOWN_FLAG" ] && return 0
        sleep 1
        _pw=$((_pw + 1))
    done
    [ -e "$SHUTDOWN_FLAG" ] && return 0
    log "power reboot: no shutdown after ${_pw}s, running reboot"
    sys reboot >/dev/null 2>&1 || { log "power reboot failed"; return 1; }
}

# do_watch keeps the mode alive and ends it at the deadline or when the
# battery guard fires. It also dims the light after light_dim_after minutes
# without a touch and brings it back on the next touch.
#
# Every KDEV_WATCH_INTERVAL seconds (30) it checks deadline, battery and
# settings. With dimming on, it looks at the touch counter every 10 s, and
# every second while the light is dimmed (shell builtins only). Without a
# touch counter, dimming is a plain timer from the start of the mode or the
# last opening of the app.
do_watch() {
    echo $$ >"$PIDF"
    _why=""
    _interval=${KDEV_WATCH_INTERVAL:-30}
    _minute=${KDEV_MINUTE:-60}
    _since=$_interval   # seconds since the last full check
    _idle=0             # seconds without a touch
    _dim_after=""       # seconds; empty: dimming is off
    _dim_level=0
    _dimmed=0           # 0 no, 1 nothing to dim (light already low), 2 dimmed
    [ -f "$LIGHT_DIMMED" ] && _dimmed=2
    touch_read
    _touch=$TOUCH_LINE
    while :; do
        [ -f "$UNTIL" ] || break
        if [ "$_since" -ge "$_interval" ]; then
            _since=0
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
            # The UI guard (dialogs.sh): a crash log when the UI stopped.
            ui_guard_check
            # An update check may be due (app kit 3; cheap when not).
            ak_update_tick
            _da=$(get light_dim_after)
            if [ "$_da" = off ]; then _dim_after=""; else _dim_after=$((_da * _minute)); fi
            _dim_level=$(get light_dim)
            [ "$_dimmed" = 2 ] || light_sync
            if [ -z "$_dim_after" ] && [ "$_dimmed" != 0 ]; then
                light_undim
                _dimmed=0
                _idle=0
            fi
        fi
        _step=$_interval
        if [ -n "$_dim_after" ]; then
            if touch_read && [ "$TOUCH_LINE" != "$_touch" ]; then
                _touch=$TOUCH_LINE
                _idle=0
                [ "$_dimmed" = 2 ] && light_undim
                _dimmed=0
            fi
            # The app or the command line brought the light back.
            if [ "$_dimmed" = 2 ] && [ ! -f "$LIGHT_DIMMED" ]; then
                _dimmed=0
                _idle=0
            fi
            if [ "$_dimmed" = 0 ] && [ "$_idle" -ge "$_dim_after" ]; then
                if light_dim "$_dim_level"; then _dimmed=2; else _dimmed=1; fi
            fi
            case "$_dimmed" in
                2) _step=1 ;;
                1) _step=10 ;;
                *) _step=$((_dim_after - _idle))
                   [ "$_step" -gt 10 ] && _step=10
                   [ "$_step" -lt 1 ] && _step=1 ;;
            esac
            [ "$_step" -gt "$_interval" ] && _step=$_interval
        fi
        sleep "$_step"
        _since=$((_since + _step))
        _idle=$((_idle + _step))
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
    light_restore end >/dev/null
    state_save
}

case "${1:-}" in
    app)
        # Opening the app counts as a touch: a dimmed light comes back.
        light_undim
        app_open || { msg could_not_install_the_app; exit 1; } ;;
    app-watch) app_watch "${2:-}" "${3:-}" ;;
    app-reload) app_reload ;;
    # Update check and self-update (app kit 3): check, install, auto, tick,
    # health, badge, dismiss, status; see "Updates" in docs/appkit.md.
    ak-update) shift; ak_update_cmd "$@" ;;
    awake-on) shift; do_awake_on "$@" ;;
    awake-off) do_awake_off ;;
    awake-pause) do_awake_pause ;;
    awake-resume) do_awake_resume ;;
    light) shift; do_light "$@" ;;
    power) do_power "${2:-}" ;;
    power-run) do_power_run "${2:-}" "${3:-}" ;;
    status) do_status ;;
    remember) do_remember "${2:-status}" ;;
    quick) do_quick "${2:-}" ;;
    reset) do_reset ;;
    boot-restore) do_boot_restore ;;
    dismiss) do_dismiss "${2:-}" ;;
    dialogs) do_dialogs "${2:-status}" ;;
    ui-watchdog) do_ui_watchdog "${2:-status}" ;;
    crash-capture) do_crash_capture "${2:-status}" ;;
    dialog-watch) do_dialog_watch ;;
    watch) do_watch ;;
    *) msg usage; exit 2 ;;
esac
