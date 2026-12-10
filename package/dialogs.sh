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

# dlg_windows prints "KIND W H X Y" for each modal window on the screen.
dlg_windows() {
    sys xwininfo -root -tree -display :0 2>/dev/null | while IFS= read -r _dl; do
        _dk=$(dlg_kind "$_dl") || continue
        # "...)  864x371+104+508  +104+508  MapState=IsViewable"
        _dg=$(printf '%s\n' "$_dl" | sed -n 's/.*)  *\([0-9]*\)x\([0-9]*\)+\([0-9-]*\)+\([0-9-]*\)  .*/\1 \2 \3 \4/p')
        [ -n "$_dg" ] && echo "$_dk $_dg"
    done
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

# dlg_find prints one line per modal window on the screen:
#   known NAME AUTO TAPX TAPY     (absolute screen position of the button)
#   unknown KIND W H X Y
dlg_find() {
    dlg_windows | while read -r _wk _ww _wh _wx _wy; do
        _found=""
        while read -r _n _a _k _w _h _x _y _fx _fy _fw _fh _md5 _tx _ty; do
            [ "$_k $_w $_h $_x $_y" = "$_wk $_ww $_wh $_wx $_wy" ] || continue
            [ "$(fb_sum $((_x + _fx)) $((_y + _fy)) "$_fw" "$_fh")" = "$_md5" ] || continue
            _found="known $_n $_a $((_x + _tx)) $((_y + _ty))"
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

# touch_tap X Y taps the screen at X Y (screen pixels): finger down in slot
# 0 with a new tracking id, 100 ms, finger up. The touch axes of the
# Paperwhite 4 are screen pixels (Xorg log: 0-1072 and 0-1448).
touch_tap() {
    _td=$(touch_dev) || return 1
    [ -e "$_td" ] || return 1   # never create a file in /dev/input
    _tid=$(( $(now) % 30000 + 1 ))
    # EV_ABS 3: ABS_MT_SLOT 47, ABS_MT_TRACKING_ID 57, ABS_MT_POSITION_X 53,
    # ABS_MT_POSITION_Y 54; EV_SYN 0.
    # shellcheck disable=SC2059 # the format is built from escapes on purpose
    printf "$(_ev 3 47 0; _ev 3 57 "$_tid"; _ev 3 53 "$1"; _ev 3 54 "$2"; _ev 0 0 0)" >>"$_td" || return 1
    sys usleep 100000 2>/dev/null || sleep 1
    # shellcheck disable=SC2059
    printf "$(_ev 3 47 0; _ev 3 57 -1; _ev 0 0 0)" >>"$_td"
}

# dlg_dismiss [auto] closes the known dialogs on the screen (with "auto"
# only those the watcher may close). It prints one line per modal window:
#   dismissed NAME | failed NAME | skipped NAME | unknown KIND W H X Y
# Return: 0 one or more closed, 1 no modal window, 2 only unknown or
# skipped ones, 3 a known one did not close after two taps.
dlg_dismiss() {
    _dr=1
    _dout=$(dlg_find)
    [ -n "$_dout" ] || return 1
    _dr=2
    while read -r _s _n _a _tx _ty; do
        case "$_s" in
            known) ;;
            *) echo "$_s $_n $_a $_tx $_ty"; continue ;;
        esac
        if [ "${1:-}" = auto ] && [ "$_a" != auto ]; then
            echo "skipped $_n"
            continue
        fi
        _ok=1
        for _try in 1 2; do
            touch_tap "$_tx" "$_ty" || break
            sleep "${KDEV_DIALOG_SETTLE:-3}"
            if ! dlg_find | grep -q "^known $_n "; then _ok=0; break; fi
        done
        if [ "$_ok" = 0 ]; then
            echo "dismissed $_n"
            log "dialog dismissed: $_n${1:+ ($1)}"
            echo "$(now) $_n" >"$DLG_LAST"
            echo $(( $(cat "$DLG_COUNT" 2>/dev/null || echo 0) + 1 )) >"$DLG_COUNT"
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

# ---------------------------------------------------------------- watcher
#
# With the setting auto_dismiss_dialogs=on a watcher looks every
# KDEV_DIALOG_INTERVAL seconds (5) for the "auto" dialogs and closes them.
# One xwininfo call per look; the pixels are read only when a modal window
# of the right size is there. After a dialog that would not close, it waits
# a minute before it tries again.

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

# dialogs_apply starts or stops the watcher to follow the setting.
dialogs_apply() {
    if [ "$(get auto_dismiss_dialogs)" = on ]; then start_dialog_watcher; else stop_dialog_watcher; fi
}

do_dialog_watch() {
    echo $$ >"$DLG_PIDF"
    log "dialog watcher on"
    while [ "$(cat "$DLG_PIDF" 2>/dev/null)" = "$$" ] && [ "$(get auto_dismiss_dialogs)" = on ]; do
        dlg_dismiss auto >/dev/null
        if [ $? = 3 ]; then sleep 60; fi
        sleep "${KDEV_DIALOG_INTERVAL:-5}"
    done
    [ "$(cat "$DLG_PIDF" 2>/dev/null)" = "$$" ] && rm -f "$DLG_PIDF"
    log "dialog watcher off"
}
