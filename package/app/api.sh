# shellcheck shell=sh
# app/api.sh - the actions of the app "Kindle Devkit".
#
# Sourced by appkit/server.sh for each request, after the request passed
# the checks of the kit (GET, Host, no Origin, token). app_route ACTION
# answers with reply or fail; reply and fail end the request.
#
#   status                 JSON with everything the page shows
#   awake?d=DURATION       15m, 1h, 4h, 8h, 24h, inf, or N m / N h up to 24 h
#   awake-until?at=HHMM    keep awake until HH:MM (Kindle time)
#   awake-off              normal power saving
#   light?v=LEVEL          frontlight 0-24, or "restore"
#   set?k=KEY&v=VALUE      KEY: lang, battery_min, light_awake,
#                          light_dim_after, light_dim, remember,
#                          auto_dismiss_dialogs, ui_watchdog,
#                          crash_capture (sets core_pattern, capture.sh).
#                          remember=on writes the autostart job
#                          /etc/upstart/kindle-devkit.conf and state.txt;
#                          500 autostart if the job cannot be written (the
#                          setting stays off). remember=off removes both
#                          (the job stays while auto_dismiss_dialogs=on).
#                          auto_dismiss_dialogs=on starts the dialog watcher
#                          and needs the same job (500 autostart likewise).
#   quick?v=LIST           quick actions in the library: off, on, or a comma
#                          list of awake-1h, awake-4h, awake-inf, awake-off,
#                          refresh, ui-restart; the library is scanned again
#   reset                  launch.sh reset: keep-awake off, light back,
#                          settings from settings.default (the language
#                          stays), state.txt and autostart job removed,
#                          quick actions off
#   update-*               update check and self-update of the app kit:
#                          update-status, update-check, update-install,
#                          update-set?k=update_auto|update_check&v=,
#                          update-dismiss (reply_update, appkit/server.sh)
#   power?v=ACTION         ui, refresh, reboot or poweroff (launch.sh power).
#                          Answers 202 at once; the action runs detached
#                          after 1-3 s, so this answer goes out first.
#                          409 busy while another power action is pending.

PKG_DIR=${PKG_DIR:?}
# shellcheck source=package/lib.sh
. "$PKG_DIR/lib.sh"

status_json() {
    _b=$(battery)
    _now=$(now)
    _until=$(cat "$UNTIL" 2>/dev/null)
    _awake=false
    _inf=false
    _left=null
    _hm=""
    _day=""
    if awake_on; then
        _awake=true
        if [ "$_until" = inf ]; then
            _inf=true
        else
            _left=$((_until - _now))
            [ "$_left" -lt 0 ] && _left=0
            _hm=$(hm_of "$_until")
            if [ "$(day_of "$_until")" = "$(day_of "$_now")" ]; then _day=today; else _day=tomorrow; fi
        fi
    fi
    _charging=false
    [ "${_b#* }" = true ] && _charging=true
    _port=$(ssh_port)
    _lu=$(cat "$LIGHT_USER" 2>/dev/null)
    _touch=false
    touch_read && _touch=true
    _quick=$(ak_quick_selected | tr '\n' ',' | sed 's/,$//')
    printf '{"ok":true,%s,"awake":%s,"infinite":%s,"label":%s,"left_s":%s,"until_hm":%s,"until_day":%s,"ended":%s,"now_hm":%s,"battery":%s,"charging":%s,"battery_min":%s,"wifi_ip":%s,"ssh":%s,"ssh_port":%s,"light":%s,"light_max":%s,"light_user":%s,"light_dimmed":%s,"light_awake":%s,"light_dim_after":%s,"light_dim":%s,"touch_detect":%s,"remember":%s,"autostart":%s,"no_autostart":%s,"quick_actions":%s,"auto_dismiss_dialogs":%s,"dialogs_dismissed":%s,"dialog_last":%s,"ui_watchdog":%s,"x_restarts":%s,"crash_capture":%s}' \
        "$(kit_status_fields)" "$_awake" "$_inf" \
        "$(json_str "$([ "$_awake" = true ] && cat "$LABEL" 2>/dev/null)")" "$_left" \
        "$(json_str "$_hm")" "$(json_str "$_day")" \
        "$(json_str "$([ "$_awake" = false ] && cat "$ENDED" 2>/dev/null)")" \
        "$(json_str "$(hm_of "$_now")")" "$(json_num "${_b% *}")" "$_charging" \
        "$(json_str "$(get battery_min)")" "$(json_str "$(wifi_address)")" \
        "$([ -n "$_port" ] && echo true || echo false)" "$(json_str "$_port")" \
        "$(json_num "$(fl_get)")" "$(json_num "$(fl_max)")" "$(json_num "$_lu")" \
        "$([ -f "$LIGHT_DIMMED" ] && echo true || echo false)" \
        "$(json_str "$(get light_awake)")" "$(json_str "$(get light_dim_after)")" \
        "$(json_str "$(get light_dim)")" "$_touch" \
        "$(json_str "$(get remember)")" "$(json_bool ak_autostart_enabled)" \
        "$([ -e "$AK_NO_AUTOSTART" ] && echo true || echo false)" "$(json_str "$_quick")" \
        "$(json_str "$(get auto_dismiss_dialogs)")" "$(json_num "$(cat "$DLG_COUNT" 2>/dev/null || echo 0)")" \
        "$(json_str "$(_dl=$(cat "$DLG_LAST" 2>/dev/null); [ -n "$_dl" ] && echo "$(hm_of "${_dl%% *}") ${_dl#* }")")" \
        "$(json_str "$(get ui_watchdog)")" "$(json_num "$(x_restarts)")" "$(json_str "$(get crash_capture)")"
}

# awake ARG... runs launch.sh awake-on and answers with the new status.
# Exit code 3 of launch.sh: the battery guard refuses.
awake() {
    sh "$AK_LAUNCH" awake-on "$@" >/dev/null 2>&1
    case $? in
        0) reply "200 OK" "$(status_json)" ;;
        3) fail "409 Conflict" "battery" ;;
        *) fail "400 Bad Request" "value" ;;
    esac
}

# api_duration D prints D if it is a preset or N m / N h from 1 min to 24 h.
api_duration() {
    case "$1" in
        inf) echo inf; return 0 ;;
        [1-9]m|[1-9][0-9]m|[1-9][0-9][0-9]m|[1-9][0-9][0-9][0-9]m|[1-9]h|[1-9][0-9]h) ;;
        *) return 1 ;;
    esac
    _s=$(seconds_of "$1") || return 1
    [ "$_s" -ge 60 ] && [ "$_s" -le "$MAX_SECONDS" ] || return 1
    echo "$1"
}

app_route() {
    case "$1" in
        status)
            reply "200 OK" "$(status_json)" ;;
        update-*)
            reply_update "$1" ;;
        awake)
            _d=$(api_duration "$(param d)") || fail "400 Bad Request" "value"
            awake "$_d" ;;
        awake-until)
            _at=$(param at)
            case "$_at" in [0-9][0-9][0-9][0-9]) ;; *) fail "400 Bad Request" "value" ;; esac
            clock_hm "$_at" >/dev/null || fail "400 Bad Request" "value"
            awake until "$_at" ;;
        awake-off)
            sh "$AK_LAUNCH" awake-off >/dev/null 2>&1
            reply "200 OK" "$(status_json)" ;;
        light)
            _v=$(param v)
            if [ "$_v" = restore ]; then
                light_restore force >/dev/null
            else
                light_level "$_v" || fail "400 Bad Request" "value"
                light_to "$_v" || fail "409 Conflict" "light"
            fi
            reply "200 OK" "$(status_json)" ;;
        set)
            set_from_query lang battery_min light_awake light_dim_after light_dim remember auto_dismiss_dialogs ui_watchdog crash_capture
            # A new light while keep-awake runs applies at once.
            case "$(param k)" in
                light_awake) awake_on && light_apply ;;
                light_dim_after) [ "$(param v)" = off ] && light_undim ;;
                crash_capture)
                    if ! capture_apply || ! remember_apply; then
                        set_setting crash_capture off
                        capture_apply
                        remember_apply
                        fail "500 Internal Server Error" "capture"
                    fi ;;
                remember|auto_dismiss_dialogs|ui_watchdog)
                    if ! remember_apply; then
                        set_setting "$(param k)" off
                        remember_apply
                        dialogs_apply
                        fail "500 Internal Server Error" "autostart"
                    fi
                    dialogs_apply ;;
            esac
            reply "200 OK" "$(status_json)" ;;
        quick)
            set_setting quick_actions "$(param v)" || fail "400 Bad Request" "value"
            quick_install
            rescan_library
            log "app: quick actions $(get quick_actions)"
            reply "200 OK" "$(status_json)" ;;
        reset)
            sh "$AK_LAUNCH" reset >/dev/null 2>&1
            log "app: reset"
            reply "200 OK" "$(status_json)" ;;
        power)
            _v=$(param v)
            case "$_v" in ui|refresh|reboot|poweroff) ;; *) fail "400 Bad Request" "value" ;; esac
            sh "$AK_LAUNCH" power "$_v" >/dev/null 2>&1
            case $? in
                0) log "app: power $_v"
                   reply "202 Accepted" "{\"ok\":true,\"power\":$(json_str "$_v")}" ;;
                4) fail "409 Conflict" "busy" ;;
                *) fail "500 Internal Server Error" "power" ;;
            esac ;;
    esac
}
