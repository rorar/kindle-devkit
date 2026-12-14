# shellcheck shell=sh
# dialogs.sh - find and close known blocking dialogs of the Kindle.
# Sourced by lib.sh. POSIX sh only (busybox ash on the Kindle).
#
# How the dialogs appear (Paperwhite 4, firmware 5.18.1, found in the
# emulator with the stock firmware; the German cloud dialog was then
# recognized and closed on a Paperwhite 4 with the same window and pixels):
#
#   "Cloud ist nicht verfügbar" / "Cloud Not Available" is drawn by the
#   home and library app KPPMainApp (React Native, /app/KPPMainApp) as its
#   own X window "L:D_N:overlay_..._ID:com.lab126.KPPMainApp_A:Modal
#   Window_..._M:true", 864 x 371 at +104+508. It comes every time the
#   library opens on a Kindle that is not registered with an Amazon
#   account (text keys library.dialog.error.cloud_not_available.*), and
#   it stays on top when the view changes to the home screen. No log line
#   and no lipc event names it. Suppressing it needs a registered Kindle
#   or a change of the firmware app, so the package only closes it.
#
#   "Softwarefehler" / "Application Error" is a simple alert of pillowd
#   ("L:D_N:pillowAlert_ID:system_PILLOW:simple-alert_M:true"), 900 x 448
#   at +81+495, for example when an app could not start. Only the command
#   "dismiss" closes it (not the watcher): it can report a crash.
#
# A dialog counts as known only if all of this matches: the kind of window
# (owner and modal name), its exact size and place, and the MD5 sum of the
# framebuffer pixels of its title (and for the cloud dialog also its text)
# in one language. So only exactly these texts are closed; any other
# window or a changed firmware is left alone. The page tap goes to the
# Cancel / Close button, as a touch written to the touch screen device
# (multitouch protocol B), the same way a finger arrives.
#
# KNOWN_DIALOGS: one line per dialog and language:
#   NAME AUTO KIND W H X Y FX FY FW FH MD5 TAPX TAPY
#   AUTO   auto: the watcher closes it; manual: only "dismiss"
#   KIND   kppmodal or pillowalert (see dlg_kind)
#   W H X Y          window size and place on the screen
#   FX FY FW FH      the fingerprint rectangle, relative to the window
#   TAPX TAPY        the button that closes it, relative to the window
# KDEV_KNOWN_DIALOGS replaces the list (tests).
KNOWN_DIALOGS=${KDEV_KNOWN_DIALOGS:-'cloud-not-available-de auto kppmodal 864 371 104 508 20 60 824 140 87a4fa8e4f6a054bc1b718049e2baad9 437 278
cloud-not-available-en auto kppmodal 864 371 104 508 20 60 824 140 b42fb78eef1084ebdf321af90847eb99 484 278
application-error-de manual pillowalert 900 448 81 495 20 60 860 60 f86cfc5b0a8137e531d7523854b52b36 714 367
application-error-en manual pillowalert 900 448 81 495 20 60 860 60 203ba80c6ea8b6c64f5e975435e8777f 762 367'}

FB_DEV=${KDEV_FB_DEV:-$KT_ROOT/dev/fb0}
FB_SYS=${KDEV_FB_SYS:-$KT_ROOT/sys/class/graphics/fb0}
INPUT_DEVICES=$KT_ROOT/proc/bus/input/devices
XORG_LOG=$KT_ROOT/var/log/Xorg.0.log
DLG_PIDF=$AK_RUN_DIR/dialogs.pid
DLG_LAST=$AK_RUN_DIR/dialogs.last      # "EPOCH NAME" of the last dismissal
DLG_COUNT=$AK_RUN_DIR/dialogs.count    # dismissals since the start of the Kindle
DLG_WIN=$AK_RUN_DIR/dialogs.windows    # the window list of the last look
DLG_TAPS=$AK_RUN_DIR/dialogs.taps      # time of each tap in the last hour
# Watcher limits: the screen must stay the same for DLG_STABLE seconds
# before a tap, at least DLG_GAP seconds lie between two taps, and at most
# DLG_PER_HOUR taps happen in one hour.
DLG_STABLE=${KDEV_DIALOG_STABLE:-2}
DLG_GAP=${KDEV_DIALOG_GAP:-20}
DLG_PER_HOUR=${KDEV_DIALOG_PER_HOUR:-10}

# dlg_kind WINDOW_LINE prints the kind of a modal window of xwininfo, or
# nothing for any other window.
dlg_kind() {
    case "$1" in
        *MapState=IsViewable*) ;;
        *) return 1 ;;
    esac
    case "$1" in
        *'_ID:com.lab126.KPPMainApp_A:Modal Window_'*'_M:true_'*) echo kppmodal ;;
        *'N:pillowAlert_ID:system_PILLOW:simple-alert_M:true'*) echo pillowalert ;;
        *) return 1 ;;
    esac
}

# dlg_snapshot asks X once for its window tree and keeps it in DLG_WIN for
# the functions below. 1: X did not answer.
dlg_snapshot() {
    mkdir -p "$AK_RUN_DIR"
    if sys xwininfo -root -tree -display :0 >"$DLG_WIN.tmp" 2>/dev/null && [ -s "$DLG_WIN.tmp" ]; then
        mv -f "$DLG_WIN.tmp" "$DLG_WIN"
        return 0
    fi
    rm -f "$DLG_WIN.tmp" "$DLG_WIN"
    return 1
}

# dlg_windows prints "KIND W H X Y" for each modal window of the snapshot.
dlg_windows() {
    [ -f "$DLG_WIN" ] || return 0
    while IFS= read -r _dl; do
        _dk=$(dlg_kind "$_dl") || continue
        # "...)  864x371+104+508  +104+508  MapState=IsViewable"
        _dg=$(printf '%s\n' "$_dl" | sed -n 's/.*)  *\([0-9]*\)x\([0-9]*\)+\([0-9-]*\)+\([0-9-]*\)  .*/\1 \2 \3 \4/p')
        [ -n "$_dg" ] && echo "$_dk $_dg"
    done <"$DLG_WIN"
}

# dlg_signature prints one checksum of all visible windows of the snapshot
# (names, sizes, places). It changes when any window opens, closes or moves.
dlg_signature() {
    grep 'MapState=IsViewable' "$DLG_WIN" 2>/dev/null | md5sum | cut -d' ' -f1
}

# dlg_window_names prints the visible windows of the snapshot in short, for
# the log: NAME@ID WxH+X+Y, separated by blanks.
dlg_window_names() {
    sed -n '/MapState=IsViewable/s/.*"L:[^"]*_N:\([^_"]*\)[^"]*_ID:\([^_"]*\)[^"]*".*)  *\([0-9]*x[0-9]*+[0-9-]*+[0-9-]*\)  .*/\1@\2 \3/p' \
        "$DLG_WIN" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'
}

# fb_sum X Y W H prints the MD5 sum of the framebuffer bytes of a
# rectangle (8 bits per pixel, one dd per row).
fb_sum() {
    _fs=$(cat "$FB_SYS/stride" 2>/dev/null)
    case "$_fs" in ""|*[!0-9]*) return 1 ;; esac
    _fp=$(cut -d, -f2 "$FB_SYS/pan" 2>/dev/null)
    case "$_fp" in ""|*[!0-9]*) _fp=0 ;; esac
    _fr=0
    while [ "$_fr" -lt "$4" ]; do
        dd if="$FB_DEV" bs="$3" count=1 skip=$(( ($2 + _fp + _fr) * _fs + $1 )) iflag=skip_bytes 2>/dev/null
        _fr=$((_fr + 1))
    done | md5sum | cut -d' ' -f1
}

# fb_still X Y W H MD5 returns 0 while the rectangle still shows MD5.
fb_still() { [ "$(fb_sum "$1" "$2" "$3" "$4")" = "$5" ]; }

# dlg_find prints one line per modal window of the snapshot:
#   known NAME AUTO TAPX TAPY FX FY FW FH MD5
#         (absolute screen positions of the button and of the fingerprint)
#   unknown KIND W H X Y
dlg_find() {
    dlg_windows | while read -r _wk _ww _wh _wx _wy; do
        _found=""
        while read -r _n _a _k _w _h _x _y _fx _fy _fw _fh _md5 _tx _ty; do
            [ "$_k $_w $_h $_x $_y" = "$_wk $_ww $_wh $_wx $_wy" ] || continue
            [ "$(fb_sum $((_x + _fx)) $((_y + _fy)) "$_fw" "$_fh")" = "$_md5" ] || continue
            _found="known $_n $_a $((_x + _tx)) $((_y + _ty)) $((_x + _fx)) $((_y + _fy)) $_fw $_fh $_md5"
            break
        done <<EOF
$KNOWN_DIALOGS
EOF
        echo "${_found:-unknown $_wk $_ww $_wh $_wx $_wy}"
    done
}

# touch_dev prints the event device of the touch screen: the one X uses
# (Xorg log "multitouch: devname: NAME"), else the first device whose name
# ends in -ts or contains "touch". KDEV_TOUCH_DEV overrides it.
touch_dev() {
    if [ -n "${KDEV_TOUCH_DEV:-}" ]; then echo "$KDEV_TOUCH_DEV"; return 0; fi
    _tn=$(sed -n 's/.*multitouch: devname: //p' "$XORG_LOG" 2>/dev/null | tail -n 1)
    _te=$(awk -v want="$_tn" '
        /^N: Name=/ { name = $0; sub(/^N: Name="/, "", name); sub(/"$/, "", name) }
        /^H: Handlers=/ {
            ev = ""
            sub(/^H: Handlers=/, "")
            for (i = 1; i <= NF; i++) if ($i ~ /^event[0-9]+$/) ev = $i
            if (ev != "" && ((want != "" && name == want) || (want == "" && (name ~ /-ts$/ || tolower(name) ~ /touch/)))) { print ev; exit }
        }' "$INPUT_DEVICES" 2>/dev/null)
    [ -n "$_te" ] || return 1
    echo "$KT_ROOT/dev/input/$_te"
}

# _ev TYPE CODE VALUE prints one struct input_event (16 bytes, 32-bit ARM,
# little endian) as printf escapes; the time stays 0 (the kernel sets it).
_ev() {
    printf '\\000\\000\\000\\000\\000\\000\\000\\000'
    _le "$1" 2
    _le "$2" 2
    if [ "$3" -lt 0 ]; then printf '\\377\\377\\377\\377'; else _le "$3" 4; fi
}
_le() {
    _lv=$1
    _li=0
    while [ "$_li" -lt "$2" ]; do
        printf '\\%03o' $((_lv & 255))
        _lv=$((_lv >> 8))
        _li=$((_li + 1))
    done
}

# TOUCH_TAP_ID is the tracking id (ABS_MT_TRACKING_ID) of every synthetic
# finger. It must stay within 0..TOUCH_ID_MAX: Amazon's X input driver
# (multitouch.so, function refresh_memory) stores the start point and start
# time of each new finger in arrays of 16 entries indexed by the tracking
# id, without a range check. A larger id writes 16 bytes into the driver's
# own state (16-42) or into the X server heap behind it (43 and up), and X
# crashes later, seconds to hours after the tap. kindle-devkit 0.7.0 and
# older sent "seconds % 30000 + 1" here: the X crashes of a Paperwhite 4 on
# 2026-12-13 and 2026-12-14. The touch panel gives its fingers the ids 0
# and 1; 9 keeps clear of them and of the last entry of the arrays. One
# fixed id is enough: the synthetic finger is up before the next tap.
TOUCH_TAP_ID=9
TOUCH_ID_MAX=15

# touch_tap X Y taps the screen at X Y (screen pixels): finger down in slot
# 0 with the tracking id TOUCH_TAP_ID, 100 ms, finger up. The touch axes of
# the Paperwhite 4 are screen pixels (Xorg log: 0-1072 and 0-1448).
touch_tap() {
    _tid=$TOUCH_TAP_ID
    case "$_tid" in ""|*[!0-9]*) return 1 ;; esac
    [ "$_tid" -le "$TOUCH_ID_MAX" ] || return 1   # see TOUCH_TAP_ID
    _td=$(touch_dev) || return 1
    [ -e "$_td" ] || return 1   # never create a file in /dev/input
    # EV_ABS 3: ABS_MT_SLOT 47, ABS_MT_TRACKING_ID 57, ABS_MT_POSITION_X 53,
    # ABS_MT_POSITION_Y 54; EV_SYN 0.
    # shellcheck disable=SC2059 # the format is built from escapes on purpose
    printf "$(_ev 3 47 0; _ev 3 57 "$_tid"; _ev 3 53 "$1"; _ev 3 54 "$2"; _ev 0 0 0)" >>"$_td" || return 1
    sys usleep 100000 2>/dev/null || sleep 1
    # shellcheck disable=SC2059
    printf "$(_ev 3 47 0; _ev 3 57 -1; _ev 0 0 0)" >>"$_td"
}

# dlg_rate_ok returns 0 if the watcher may tap now: the last tap is at least
# DLG_GAP seconds ago and there were fewer than DLG_PER_HOUR in the last hour.
dlg_rate_ok() {
    _rn=$(now)
    _rc=0
    _rl=0
    if [ -f "$DLG_TAPS" ]; then
        while read -r _rt; do
            case "$_rt" in ""|*[!0-9]*) continue ;; esac
            [ $((_rn - _rt)) -lt 3600 ] && _rc=$((_rc + 1))
            [ "$_rt" -gt "$_rl" ] && _rl=$_rt
        done <"$DLG_TAPS"
    fi
    [ $((_rn - _rl)) -ge "$DLG_GAP" ] && [ "$_rc" -lt "$DLG_PER_HOUR" ]
}

# dlg_tap_note adds this moment to DLG_TAPS and drops taps older than an hour.
dlg_tap_note() {
    _rn=$(now)
    mkdir -p "$AK_RUN_DIR"
    { [ -f "$DLG_TAPS" ] && awk -v n="$_rn" '$1 ~ /^[0-9]+$/ && n - $1 < 3600' "$DLG_TAPS"; echo "$_rn"; } >"$DLG_TAPS.tmp" &&
        mv -f "$DLG_TAPS.tmp" "$DLG_TAPS"
}

# dlg_tap TAPX TAPY FX FY FW FH MD5 taps the button and checks after
# KDEV_DIALOG_SETTLE seconds (3) whether the fingerprint left the screen;
# if not, it taps once more. The check reads only the framebuffer: no
# request to X while the dialog closes and the screen below is drawn.
# Return: 0 closed, 1 still there after two taps, 2 no touch device.
dlg_tap() {
    _try=0
    while [ "$_try" -lt 2 ]; do
        _try=$((_try + 1))
        dlg_tap_note
        touch_tap "$1" "$2" || return 2
        sleep "${KDEV_DIALOG_SETTLE:-3}"
        fb_still "$3" "$4" "$5" "$6" "$7" || return 0
    done
    return 1
}

# dlg_done NAME [MODE] logs and counts one dismissal.
dlg_done() {
    log "dialog dismissed: $1${2:+ ($2)}"
    echo "$(now) $1" >"$DLG_LAST"
    echo $(( $(cat "$DLG_COUNT" 2>/dev/null || echo 0) + 1 )) >"$DLG_COUNT"
}

# dlg_dismiss [auto|app-error] looks at the screen and closes the known
# dialogs on it once (with "auto" only those the watcher may close, with
# "app-error" only "Application Error"). It is what "kdev dismiss" runs for
# agents and tests, so it keeps the safety rules of the watcher (see
# below), without its tap limit: it taps only while the user interface
# runs and no shutdown has begun, when the windows and dialogs are the same
# at two looks DLG_STABLE seconds apart, when no finger touches the screen,
# and when the window list right before the first tap is still the same.
# Otherwise it prints "wait REASON" and taps nothing; ask again a few
# seconds later. It prints one line per modal window:
#   dismissed NAME | failed NAME | skipped NAME | unknown KIND W H X Y
# Return: 0 one or more closed, 1 no modal window, 2 only unknown or
# skipped ones, 3 a known one did not close after two taps, 4 not now
# ("wait ui", "wait changing", "wait finger").
dlg_dismiss() {
    _dm=${1:-}
    if ! dlg_ui_ready; then
        echo "wait ui"
        log "dismiss: not now, the user interface does not run"
        return 4
    fi
    dlg_snapshot || return 1
    _dout=$(dlg_find)
    [ -n "$_dout" ] || return 1
    _dkey="$(dlg_signature) $_dout"
    sleep "$DLG_STABLE"
    dlg_snapshot || return 1
    _dout=$(dlg_find)
    [ -n "$_dout" ] || return 1
    _dsig=$(dlg_signature)
    if [ "$_dsig $_dout" != "$_dkey" ]; then
        echo "wait changing"
        log "dismiss: not now, the screen changed (windows: $(dlg_window_names))"
        return 4
    fi
    _dtap=0
    _dr=2
    while read -r _s _drest; do
        case "$_s" in
            known) ;;
            *) echo "$_s $_drest"; continue ;;
        esac
        read -r _n _a _tx _ty _fx _fy _fw _fh _md5 <<EOF
$_drest
EOF
        if { [ "$_dm" = auto ] && [ "$_a" != auto ]; } ||
            { [ "$_dm" = app-error ] && case "$_n" in application-error-*) false ;; *) true ;; esac; }; then
            echo "skipped $_n"
            continue
        fi
        if [ "$_dtap" = 0 ]; then
            # Right before the first tap: no finger, the same windows.
            if finger_on_screen; then
                echo "wait finger"
                log "dismiss $_n: not now, a finger touches the screen"
                return 4
            fi
            if ! dlg_snapshot || [ "$(dlg_signature)" != "$_dsig" ]; then
                echo "wait changing"
                log "dismiss $_n: not now, the windows changed just before the tap"
                return 4
            fi
            log "dismiss $_n: tap at $_tx,$_ty (x.restarts $(x_restarts), Xorg $(sys pidof Xorg 2>/dev/null))"
        fi
        _dtap=1
        if dlg_tap "$_tx" "$_ty" "$_fx" "$_fy" "$_fw" "$_fh" "$_md5"; then
            echo "dismissed $_n"
            dlg_done "$_n" "$_dm"
            [ "$_dr" = 3 ] || _dr=0
        else
            echo "failed $_n"
            log "dialog did not close: $_n"
            _dr=3
        fi
    done <<EOF
$_dout
EOF
    return "$_dr"
}

# app_dismiss_error is the hook of the app kit (app_open): it closes the
# alert "Application Error" when an app of the kit did not start.
app_dismiss_error() {
    dlg_dismiss app-error >/dev/null
}

# ---------------------------------------------------------------- watcher
#
# With the setting auto_dismiss_dialogs=on a watcher looks every
# KDEV_DIALOG_INTERVAL seconds (5) for the "auto" dialogs and closes them.
# One xwininfo call per look; the pixels are read only when a modal window
# of the right size is there.
#
# On 2026-12-13 the X server of a Paperwhite 4 crashed (SIGSEGV) 3 s after
# such a tap, while the library was still settling after an app had
# closed; X had crashed the same way twice before without any tap (an app
# closing, KOReader starting). So the watcher taps only when the screen is
# still:
#   - the user interface runs (lab126_gui start/running) and no shutdown
#     has begun;
#   - the same dialog, the same visible windows and the same app in front
#     at two looks DLG_STABLE seconds apart (an app that opens or closes
#     changes the window list);
#   - the window list once more right before the tap, unchanged;
#   - at most one tap per DLG_GAP seconds and DLG_PER_HOUR per hour;
#   - after the tap it checks the pixels only, no request to X while the
#     dialog closes.
# Each decision is logged with the visible windows. After a dialog that
# would not close, it waits a minute before it looks again.

# ui_job_state JOB prints running, down (stop/waiting), changing (any
# other state of upstart) or unknown (no initctl, no answer).
ui_job_state() {
    _us=$(sys initctl status "$1" 2>/dev/null)
    case "$_us" in
        *start/running*) echo running ;;
        *stop/waiting*) echo down ;;
        "") echo unknown ;;
        *) echo changing ;;
    esac
}

# dlg_ui_ready returns 0 if a tap is allowed: no shutdown, and the user
# interface runs (or upstart cannot be asked, as in tests).
dlg_ui_ready() {
    [ -f "$SHUTDOWN_FLAG" ] && return 1
    case "$(ui_job_state lab126_gui)" in running|unknown) return 0 ;; esac
    return 1
}

# finger_on_screen returns 0 if the touch screen sent interrupts within
# KDEV_FINGER_WAIT seconds (1): a real finger touches it. An injected tap
# then would share slot 0 with that finger. 1 also when the count cannot
# be read.
finger_on_screen() {
    touch_read || return 1
    _ft=$TOUCH_LINE
    sleep "${KDEV_FINGER_WAIT:-1}"
    touch_read && [ "$TOUCH_LINE" != "$_ft" ]
}

# x_restarts prints how often the firmware restarted X since the boot
# (/var/run/upstart/x.restarts of x_monitor, 0 if missing).
x_restarts() {
    _xr=$(cat "$KT_ROOT/var/run/upstart/x.restarts" 2>/dev/null)
    case "$_xr" in ""|*[!0-9]*) echo 0 ;; *) echo "$_xr" ;; esac
}

# dlg_look sets _dw_line (the first auto dialog of a fresh look, empty if
# none) and _dw_key (dialog, windows and app in front). 1: no look possible.
dlg_look() {
    _dw_line=""
    _dw_key=""
    dlg_ui_ready || return 1
    dlg_snapshot || return 1
    _dw_line=$(dlg_find | grep '^known [^ ]* auto ' | head -n 1)
    [ -n "$_dw_line" ] || return 0
    _dw_key="${_dw_line#known } $(dlg_signature) $(sys lipc-get-prop com.lab126.appmgrd activeApp 2>/dev/null)"
}

# dlg_watch_once is one look of the watcher. Return 3: a dialog did not
# close. The watcher's own variables: _dw_seen (key of the dialog waited
# for), _dw_said (key of the last "not now" log line).
dlg_watch_once() {
    dlg_look || return 0
    [ -n "$_dw_line" ] || { _dw_seen=""; return 0; }
    # shellcheck disable=SC2086 # the fields of one dlg_find line
    set -- $_dw_line
    _dwn=$2
    shift 3     # now: TAPX TAPY FX FY FW FH MD5
    if [ "$_dw_key" != "${_dw_seen:-}" ]; then
        # New, or the screen changed since the last look: wait, look again.
        _dw_seen=$_dw_key
        log "dialog seen: $_dwn; app $(sys lipc-get-prop com.lab126.appmgrd activeApp 2>/dev/null); windows: $(dlg_window_names)"
        sleep "$DLG_STABLE"
        _dw_first=$_dw_key
        dlg_look || return 0
        if [ "$_dw_key" != "$_dw_first" ]; then
            log "dialog $_dwn: not tapped, the screen changed (windows: $(dlg_window_names))"
            _dw_seen=$_dw_key
            return 0
        fi
    fi
    if ! dlg_rate_ok; then
        [ "${_dw_said:-}" = "$_dw_key" ] || log "dialog $_dwn: not tapped, tap limit (one per ${DLG_GAP}s, $DLG_PER_HOUR per hour)"
        _dw_said=$_dw_key
        return 0
    fi
    if finger_on_screen; then
        log "dialog $_dwn: not tapped, a finger touches the screen"
        _dw_seen=""
        return 0
    fi
    # Right before the tap: the same windows as at the look.
    _dw_sig=$(dlg_signature)
    if ! dlg_snapshot || [ "$(dlg_signature)" != "$_dw_sig" ]; then
        log "dialog $_dwn: not tapped, the windows changed just before the tap"
        _dw_seen=""
        return 0
    fi
    log "dialog $_dwn: tap at $1,$2 (x.restarts $(x_restarts), Xorg $(sys pidof Xorg 2>/dev/null))"
    _dw_seen=""
    if dlg_tap "$1" "$2" "$3" "$4" "$5" "$6" "$7"; then
        dlg_done "$_dwn" auto
        return 0
    fi
    log "dialog did not close: $_dwn"
    return 3
}

dialog_watcher_running() {
    _dp=$(cat "$DLG_PIDF" 2>/dev/null)
    [ "$_dp" = starting ] && return 0
    case "$_dp" in ""|*[!0-9]*) return 1 ;; esac
    kill -0 "$_dp" 2>/dev/null
}

start_dialog_watcher() {
    dialog_watcher_running && return 0
    mkdir -p "$AK_RUN_DIR"
    echo starting >"$DLG_PIDF"
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$AK_LAUNCH" dialog-watch </dev/null >/dev/null 2>&1 &
    else
        sh "$AK_LAUNCH" dialog-watch </dev/null >/dev/null 2>&1 &
    fi
}

stop_dialog_watcher() {
    _dp=$(cat "$DLG_PIDF" 2>/dev/null)
    case "$_dp" in ""|*[!0-9]*) ;; *) kill "$_dp" 2>/dev/null ;; esac
    rm -f "$DLG_PIDF"
}

# guard_wanted returns 0 if the watcher process has work: closing dialogs
# or the watchdog of the user interface.
guard_wanted() { [ "$(get auto_dismiss_dialogs)" = on ] || [ "$(get ui_watchdog)" = on ]; }

# dialogs_apply starts or stops the watcher to follow the settings.
dialogs_apply() {
    if guard_wanted; then start_dialog_watcher; else stop_dialog_watcher; fi
}

do_dialog_watch() {
    echo $$ >"$DLG_PIDF"
    log "dialog watcher on (auto_dismiss_dialogs=$(get auto_dismiss_dialogs), ui_watchdog=$(get ui_watchdog))"
    _dw_seen=""
    _dw_said=""
    _dw_n=0
    while [ "$(cat "$DLG_PIDF" 2>/dev/null)" = "$$" ] && guard_wanted; do
        ui_guard_check
        # About every 10 minutes: an update check may be due (app kit 3).
        _dw_n=$((_dw_n + 1))
        if [ "$_dw_n" -ge 120 ]; then _dw_n=0; ak_update_tick; fi
        if [ "$(get auto_dismiss_dialogs)" = on ]; then
            dlg_watch_once
            if [ $? = 3 ]; then sleep 60; fi
        fi
        sleep "${KDEV_DIALOG_INTERVAL:-5}"
    done
    [ "$(cat "$DLG_PIDF" 2>/dev/null)" = "$$" ] && rm -f "$DLG_PIDF"
    log "dialog watcher off"
}

# ---------------------------------------------------------------- UI guard
#
# The Kindle restarts X by itself when X crashes (upstart job x_monitor,
# which counts in /var/run/upstart/x.restarts), but not the user
# interface: lab126_gui starts only on events of the boot, and its monitor
# gives up when X goes down. The screen then stays white until the next
# restart (seen 2026-12-09, -11 and -13 on a Paperwhite 4 with firmware
# 5.18.1; reproduced in the emulator with a SIGSEGV for Xorg). The watchers
# of kindle-devkit (keep-awake and the dialog watcher) call ui_guard_check:
#
#   X crashed: x.restarts grew since the UI last ran, x runs again, and
#     lab126_gui is stop/waiting for UI_X_GRACE seconds (15). It writes
#     /mnt/us/kindle-devkit/crash-DATE-TIME.log and, with ui_watchdog=on
#     (the default), starts lab126_gui again: at most UI_MAX_RESTARTS
#     times per hour, not while KOReader runs, not during a shutdown or a
#     firmware update, not with /mnt/us/DONT_START_FRAMEWORK.
#   Any other stop: lab126_gui or framework stopped for UI_GRACE seconds
#     (45) after they ran: only the crash log. Someone may have stopped the
#     interface on purpose.

UI_STATE=$AK_RUN_DIR/ui.state        # running | down T | xcrash T | crashed T | xcrashed T | restarted T
UI_XR=$AK_RUN_DIR/ui.xrestarts       # x.restarts while the UI last ran
UI_RESTARTS=$AK_RUN_DIR/ui.restarts  # time of each restart by the watchdog
UI_GRACE=${KDEV_UI_GRACE:-45}
UI_X_GRACE=${KDEV_UI_X_GRACE:-15}
UI_MAX_RESTARTS=${KDEV_UI_MAX_RESTARTS:-3}
UI_CRASH_KEEP=10

# koreader_running returns 0 while KOReader runs (it may stop the UI itself).
koreader_running() {
    sys ps 2>/dev/null | grep -q '[r]eader\.lua'
}

# ui_crash_log REASON SINCE writes a crash log to the data folder and
# prints its path.
ui_crash_log() {
    mkdir -p "$AK_DATA_DIR"
    _cb=$AK_DATA_DIR/crash-$(sys date +%Y%m%d-%H%M%S)
    _cf=$_cb.log
    _cn=1
    # Two crashes in one second get their own files.
    while [ -e "$_cf" ]; do _cf=$_cb-$_cn.log; _cn=$((_cn + 1)); done
    {
        echo "# kindle-devkit: the user interface of the Kindle stopped."
        echo "# Written by the UI guard (README: ui_watchdog)."
        echo "time=$(sys date '+%Y-%m-%d %H:%M:%S')"
        echo "reason=$1"
        echo "down_since=$(hm_of "$2")"
        echo "uptime=$(cut -d' ' -f1 "$KT_ROOT/proc/uptime" 2>/dev/null)"
        echo "x_restarts=$(x_restarts)"
        for _cj in lab126_gui framework x kb pillow; do
            echo "job_$_cj=$(sys initctl status "$_cj" 2>/dev/null)"
        done
        echo "ui_watchdog=$(get ui_watchdog)"
        echo "auto_dismiss_dialogs=$(get auto_dismiss_dialogs)"
        echo "dialog_last=$(cat "$DLG_LAST" 2>/dev/null)"
        if koreader_running; then echo "koreader_running=yes"; else echo "koreader_running=no"; fi
        echo "## Xorg.0.log.old: the X server before the last restart (last 15 lines)"
        tail -n 15 "$XORG_LOG.old" 2>/dev/null
        echo "## /var/log/messages: X, upstart and crash lines (last 40)"
        grep -E 'Segmentation|XIO|x_monitor|lab126_gui|framework main|x main|terminated with|killed by|abnormal|oom|Out of memory|dump-stack' \
            "$KT_ROOT/var/log/messages" 2>/dev/null | tail -n 40
        echo "## /var/log/messages (last 50 lines)"
        tail -n 50 "$KT_ROOT/var/log/messages" 2>/dev/null
        echo "## kindle-devkit log (last 30 lines)"
        tail -n 30 "$AK_LOG" 2>/dev/null
        echo "## memory"
        head -n 4 "$KT_ROOT/proc/meminfo" 2>/dev/null
        echo "## newest crash reports of the Kindle"
        # shellcheck disable=SC2010 # names only, for people to look up
        ls -t "$KT_ROOT/mnt/us/documents" 2>/dev/null | grep '_crash_.*\.txt$' | head -n 3
        echo "## newest rotated system logs"
        # shellcheck disable=SC2012 # names only
        ls -t "$KT_ROOT"/var/local/log/messages_*.gz 2>/dev/null | head -n 2
    } >"$_cf" 2>&1
    # Keep the newest UI_CRASH_KEEP logs.
    # shellcheck disable=SC2012 # names of our own files, no odd characters
    ls -t "$AK_DATA_DIR"/crash-*.log 2>/dev/null | sed "1,${UI_CRASH_KEEP}d" | while IFS= read -r _co; do rm -f "$_co"; done
    echo "$_cf"
}

# ui_restarts_ok returns 0 if the watchdog restarted the UI fewer than
# UI_MAX_RESTARTS times in the last hour.
ui_restarts_ok() {
    _rn=$(now)
    _rc=0
    if [ -f "$UI_RESTARTS" ]; then
        while read -r _rt; do
            case "$_rt" in ""|*[!0-9]*) continue ;; esac
            [ $((_rn - _rt)) -lt 3600 ] && _rc=$((_rc + 1))
        done <"$UI_RESTARTS"
    fi
    [ "$_rc" -lt "$UI_MAX_RESTARTS" ]
}

# ui_since STATE_LINE prints the time in "WORD EPOCH", or now.
ui_since() {
    _usn=${1#* }
    case "$_usn" in ""|*[!0-9]*) now ;; *) echo "$_usn" ;; esac
}

# ui_guard_check: one check of the UI guard (see above).
ui_guard_check() {
    [ -f "$SHUTDOWN_FLAG" ] && return 0
    _ug=$(ui_job_state lab126_gui)
    [ "$_ug" = unknown ] && return 0
    _uf=$(ui_job_state framework)
    _uo=$(cat "$UI_STATE" 2>/dev/null)
    _uxr=$(x_restarts)
    mkdir -p "$AK_RUN_DIR"
    if [ "$_ug" = running ] && [ "$_uf" = running ]; then
        case "$_uo" in
            running) ;;
            crashed*|xcrashed*|restarted*) log "ui guard: the user interface runs again"; echo running >"$UI_STATE" ;;
            *) echo running >"$UI_STATE" ;;
        esac
        echo "$_uxr" >"$UI_XR"
        rm -f "$UI_STATE.why"
        return 0
    fi
    _un=$(now)
    # The signature of an X crash: X restarted since the UI ran, X runs
    # again, lab126_gui stopped.
    _uxc=false
    [ -f "$UI_XR" ] && [ "$_uxr" != "$(cat "$UI_XR")" ] && [ "$_ug" = down ] &&
        [ "$(ui_job_state x)" = running ] && _uxc=true
    case "$_uo" in
        running|"down "*)
            if [ "$_uxc" = true ]; then
                log "ui guard: X was restarted (x.restarts $_uxr), lab126_gui stopped"
                echo "xcrash $_un" >"$UI_STATE"
                return 0
            fi
            [ "$_ug" = down ] || [ "$_uf" = down ] || return 0
            if [ "$_uo" = running ]; then echo "down $_un" >"$UI_STATE"; return 0; fi
            _ud=$(ui_since "$_uo")
            [ $((_un - _ud)) -ge "$UI_GRACE" ] || return 0
            _ucf=$(ui_crash_log "lab126_gui=$_ug framework=$_uf" "$_ud")
            log "ui guard: lab126_gui $_ug, framework $_uf since $(hm_of "$_ud"); crash log $_ucf"
            echo "crashed $_ud" >"$UI_STATE" ;;
        "xcrash "*)
            _ud=$(ui_since "$_uo")
            [ $((_un - _ud)) -ge "$UI_X_GRACE" ] || return 0
            _ucf=$(ui_crash_log "X crashed (x.restarts $_uxr): lab126_gui=$_ug framework=$_uf" "$_ud")
            log "ui guard: X crashed, lab126_gui $_ug since $(hm_of "$_ud"); crash log $_ucf"
            echo "xcrashed $_ud" >"$UI_STATE"
            ui_watchdog_restart ;;
        xcrashed*)
            # Already logged; the watchdog may have been switched on since,
            # or a reason against the restart is gone.
            [ "$_ug" = down ] && ui_watchdog_restart ;;
        "restarted "*)
            _ur=$(ui_since "$_uo")
            if [ $((_un - _ur)) -ge $((UI_GRACE * 2)) ]; then
                log "ui watchdog: the user interface did not come back"
                echo "xcrashed $_ur" >"$UI_STATE"
                ui_watchdog_restart
            fi ;;
    esac
    # crashed: a stop that was not an X crash; only logged. Never seen
    # running (the boot): nothing to do.
    return 0
}

# ui_watchdog_restart starts lab126_gui if ui_watchdog=on and nothing speaks
# against it; otherwise it logs why not (once per reason).
ui_watchdog_restart() {
    [ "$(get ui_watchdog)" = on ] || return 0
    _uwhy=""
    if koreader_running; then _uwhy="KOReader runs"
    elif [ -f "$KT_ROOT/mnt/us/DONT_START_FRAMEWORK" ]; then _uwhy="/mnt/us/DONT_START_FRAMEWORK exists"
    elif [ "$(ui_job_state ota-update)" = running ]; then _uwhy="a firmware update runs"
    elif [ "$(ui_job_state x)" != running ]; then _uwhy="X does not run"
    elif ! ui_restarts_ok; then _uwhy="$UI_MAX_RESTARTS restarts in the last hour"
    fi
    if [ -n "$_uwhy" ]; then
        [ "$(cat "$UI_STATE.why" 2>/dev/null)" = "$_uwhy" ] || log "ui watchdog: no restart, $_uwhy"
        echo "$_uwhy" >"$UI_STATE.why"
        return 0
    fi
    rm -f "$UI_STATE.why"
    log "ui watchdog: starting lab126_gui"
    now >>"$UI_RESTARTS"
    echo "restarted $(now)" >"$UI_STATE"
    sys initctl start lab126_gui >/dev/null 2>&1 || sys initctl restart lab126_gui >/dev/null 2>&1
}
