#!/bin/sh
# shellcheck disable=SC2329 # the job and set helpers are called by app_route
# appkit/server.sh - answers one HTTP request of a kit app.
#
# busybox tcpsvd runs this script once per connection, only on 127.0.0.1
# and only while the app is open (see app_open in appkit.sh). The request
# arrives on stdin, the answer goes to stdout.
#
# Rules for every request:
#   - GET only
#   - Host must be 127.0.0.1:<port of this session>
#   - no Origin header (pages in the Kindle browser always send one)
#   - t=<token of this session>
#   - the path is /api/ACTION, and the app's app_route must know ACTION
# Parameter values are refused unless they consist of A-Z a-z 0-9 . _ , -
# Other values (paths, text) come hex-encoded: param_hex.
#
# The app file $AK_API sources the app library (and with it appkit.sh) and
# defines app_route ACTION. app_route answers with reply or fail; if it
# returns, the action is unknown.

PKG_DIR=${PKG_DIR:?}
AK_API=${AK_API:?}
# shellcheck source=/dev/null
. "$AK_API"

# reply STATUS JSON
reply() {
    printf 'HTTP/1.0 %s\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
        "$1" "$(printf '%s' "$2" | wc -c | tr -d ' ')" "$2"
    exit 0
}

# fail STATUS ERROR
fail() {
    reply "$1" "{\"ok\":false,\"error\":$(json_str "$2")}"
}

IFS= read -r REQUEST_LINE || exit 0
REQUEST_LINE=$(printf '%s' "$REQUEST_LINE" | tr -d '\r')
HOST=""
ORIGIN=""
while IFS= read -r _h; do
    _h=$(printf '%s' "$_h" | tr -d '\r')
    [ -z "$_h" ] && break
    case "$_h" in
        [Hh][Oo][Ss][Tt]:*) HOST=$(printf '%s' "${_h#*:}" | tr -d ' ') ;;
        [Oo][Rr][Ii][Gg][Ii][Nn]:*) ORIGIN=$(printf '%s' "${_h#*:}" | tr -d ' ') ;;
    esac
done

METHOD=${REQUEST_LINE%% *}
TARGET=${REQUEST_LINE#* }
TARGET=${TARGET%% *}
[ "$METHOD" = GET ] || fail "405 Method Not Allowed" "GET only"
[ "$HOST" = "127.0.0.1:${AK_PORT:?}" ] || fail "403 Forbidden" "host"
[ -z "$ORIGIN" ] || fail "403 Forbidden" "origin"

PATH_PART=${TARGET%%\?*}
QUERY=""
case "$TARGET" in *\?*) QUERY=${TARGET#*\?} ;; esac

# param NAME prints the value of NAME from the query, or nothing if it is
# missing, given more than once, or has other characters than
# A-Z a-z 0-9 . _ , -
# A name given twice is refused, not guessed: before kit 2.1 the page's
# cache buster "n" also matched the name parameter n of mkdir and rename,
# and the last one won. The page sends the cache buster as "_" now; "t"
# (the token) and "_" are reserved, an app uses other names.
param() {
    _pv=$(printf '%s\n' "$QUERY" | awk -v k="$1=" '{
        c = split($0, a, "&")
        for (i = 1; i <= c; i++) if (index(a[i], k) == 1) { n++; v = substr(a[i], length(k) + 1) }
    } END { if (n == 1) printf "%s", v }')
    case "$_pv" in *[!A-Za-z0-9._,-]*) _pv="" ;; esac
    printf '%s' "$_pv"
}

# param_hex NAME prints the text of a hex-encoded parameter (AK.hex in the
# page), for values that param refuses, such as paths. It returns 1 and
# prints nothing if NAME is missing or not valid for hex_decode (odd
# length, not hex, over 512 bytes, NUL, new line or other control
# characters). Check the text before use, like every parameter.
param_hex() {
    _ph=$(param "$1")
    [ -n "$_ph" ] || return 1
    hex_decode "$_ph"
}

[ -n "${AK_TOKEN:-}" ] && [ "$(param t)" = "$AK_TOKEN" ] || fail "403 Forbidden" "token"

# app_reload (kit 2.1) asked the page to load again: exactly one request
# (mv is atomic) gets "205 Reset Content", and appkit.js reloads the page.
if [ -e "$AK_RUN_DIR/reload" ] && mv "$AK_RUN_DIR/reload" "$AK_RUN_DIR/reload.$$" 2>/dev/null; then
    rm -f "$AK_RUN_DIR/reload.$$"
    log "app: page asked to reload"
    printf 'HTTP/1.0 205 Reset Content\r\nCache-Control: no-store\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'
    exit 0
fi

ACTION=${PATH_PART#/api/}
[ "$ACTION" != "$PATH_PART" ] || fail "404 Not Found" "path"
case "$ACTION" in ""|*[!a-z0-9-]*) fail "404 Not Found" "action" ;; esac

# ---------------------------------------------------------------- jobs
#
# A job is a launch.sh action that runs longer than one request. Only one
# job runs at a time; the page polls job_fields to follow it.

JOB_PID_FILE=$AK_RUN_DIR/job.pid
JOB_NAME_FILE=$AK_RUN_DIR/job.name
JOB_OUT_FILE=$AK_RUN_DIR/job.out

job_running() {
    _jp=$(cat "$JOB_PID_FILE" 2>/dev/null)
    [ -n "$_jp" ] && kill -0 "$_jp" 2>/dev/null
}

# job_fields prints "job", "job_running" and "job_output" as JSON fields.
job_fields() {
    _jr=false
    job_running && _jr=true
    printf '"job":%s,"job_running":%s,"job_output":%s' \
        "$(json_str "$(cat "$JOB_NAME_FILE" 2>/dev/null)")" "$_jr" \
        "$(json_str "$(tail -n 4 "$JOB_OUT_FILE" 2>/dev/null)")"
}

# start_job ACTION [ARG] runs "launch.sh ACTION ARG" in the background and
# answers 202, or 409 while another job runs. The caller validates ARG.
start_job() {
    job_running && fail "409 Conflict" "busy"
    mkdir -p "$AK_RUN_DIR"
    echo "$1" >"$JOB_NAME_FILE"
    : >"$JOB_OUT_FILE"
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$AK_LAUNCH" "$1" ${2:+"$2"} </dev/null >"$JOB_OUT_FILE" 2>&1 &
    else
        sh "$AK_LAUNCH" "$1" ${2:+"$2"} </dev/null >"$JOB_OUT_FILE" 2>&1 &
    fi
    echo $! >"$JOB_PID_FILE"
    log "app: job $1"
    reply "202 Accepted" "{\"ok\":true,\"job\":$(json_str "$1")}"
}

# set_from_query KEY... stores setting k=v from the query if k is one of
# KEY and v is valid. It answers 400 otherwise and returns on success.
set_from_query() {
    _sk=$(param k)
    _sv=$(param v)
    case " $* " in *" $_sk "*) [ -n "$_sk" ] || fail "400 Bad Request" "key" ;; *) fail "400 Bad Request" "key" ;; esac
    set_setting "$_sk" "$_sv" || fail "400 Bad Request" "value"
}

# ---------------------------------------------------------------- folders

# reply_dirs answers the subfolders of the folder p (hex, see param_hex;
# default /mnt/us) with the JSON of ak_list_dirs, or 400 "path". An app
# offers the folder picker (AK.folderPicker) with one line in app_route:
#   dirs) reply_dirs ;;
reply_dirs() {
    if [ -n "$(param p)" ]; then
        _rd=$(param_hex p) || fail "400 Bad Request" "path"
    else
        _rd=$AK_US_ROOT
    fi
    _rj=$(ak_list_dirs "$_rd") || fail "400 Bad Request" "path"
    reply "200 OK" "$_rj"
}

# reply_mkdir and reply_rename create a folder and rename one for the
# "New folder" and "Rename" buttons of AK.folderPicker (o.edit). An app
# offers them with two lines in app_route:
#   mkdir) reply_mkdir ;;
#   rename) reply_rename ;;
# p (hex) is the parent folder (mkdir) or the folder (rename), n (hex) the
# name. They answer {"ok":true,"path":NEW_PATH}, or 400 "path" / "name" /
# "long" (more than AK_NAME_MAX characters),
# 403 "fixed" (a folder of the Kindle, see AK_FIXED_DIRS), 409 "exists",
# 500 "failed". Nothing is overwritten; only folders below /mnt/us.
_reply_folder_rc() {
    case $1 in
        0) reply "200 OK" "$2" ;;
        1) fail "400 Bad Request" "path" ;;
        2) fail "400 Bad Request" "name" ;;
        3) fail "409 Conflict" "exists" ;;
        5) fail "403 Forbidden" "fixed" ;;
        6) fail "400 Bad Request" "long" ;;
        *) fail "500 Internal Server Error" "failed" ;;
    esac
}

reply_mkdir() {
    _rp=$(param_hex p) || fail "400 Bad Request" "path"
    _rn=$(param_hex n) || fail "400 Bad Request" "name"
    _rj=$(ak_mkdir "$_rp" "$_rn")
    _reply_folder_rc $? "$_rj"
}

reply_rename() {
    _rp=$(param_hex p) || fail "400 Bad Request" "path"
    _rn=$(param_hex n) || fail "400 Bad Request" "name"
    _rj=$(ak_rename "$_rp" "$_rn")
    _reply_folder_rc $? "$_rj"
}

# ---------------------------------------------------------------- updates

# reply_update ACTION answers the update actions of the page (kit 3). An
# app offers them with one line in app_route:
#   update-*) reply_update "$1" ;;
#   update-status          {"ok":true,"update":{...}}
#   update-check           a check now, in the background (202);
#                          ?why=open: App updates was opened (kit 3.3),
#                          nothing without Wi-Fi (200)
#   update-install         start the update (202); 409 with the reason
#                          (wifi, busy, running, system, kpm, backup) or
#                          none (nothing to install)
#   update-set?k=&v=       update_auto or update_check
#   update-dismiss         OK on the note of a finished or failed update
#   update-act             do the pending action after an update (kit 3.1):
#                          restart the Kindle or the app (202); 409 none
#                          (nothing pending) or system
reply_update() {
    ak_update_enabled || fail "404 Not Found" "action"
    case "$1" in
        update-status) ;;
        update-check)
            # why=open (kit 3.3): App updates was opened. Without Wi-Fi it
            # starts nothing and records nothing (200, "wifi":false);
            # "Check now" records the missing Wi-Fi as a check that did
            # not work.
            if [ "$(param why)" = open ]; then
                ak_update_reachable || reply "200 OK" "{\"ok\":true,$(ak_update_fields)}"
                ak_spawn sh "$AK_LAUNCH" ak-update check open
            else
                ak_spawn sh "$AK_LAUNCH" ak-update check force
            fi
            sleep 1
            reply "202 Accepted" "{\"ok\":true,$(ak_update_fields)}" ;;
        update-install)
            _ru=$(sh "$AK_LAUNCH" ak-update install manual 2>/dev/null | tail -n 1)
            case "$_ru" in
                started) reply "202 Accepted" "{\"ok\":true,$(ak_update_fields)}" ;;
                ""|*[!a-z]*) fail "500 Internal Server Error" "failed" ;;
                *) fail "409 Conflict" "$_ru" ;;
            esac ;;
        update-set) set_from_query update_auto update_check ;;
        update-dismiss) ak_update_dismiss ;;
        update-act)
            _ru=$(ak_update_act 2>/dev/null | tail -n 1)
            case "$_ru" in
                started) reply "202 Accepted" "{\"ok\":true,$(ak_update_fields)}" ;;
                ""|*[!a-z]*) fail "500 Internal Server Error" "failed" ;;
                *) fail "409 Conflict" "$_ru" ;;
            esac ;;
        *) fail "404 Not Found" "action" ;;
    esac
    reply "200 OK" "{\"ok\":true,$(ak_update_fields)}"
}

app_route "$ACTION"
fail "404 Not Found" "action"
