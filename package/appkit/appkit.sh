# shellcheck shell=sh disable=SC2034
# (SC2034: the path variables are used by the scripts that source this file.)
# appkit.sh - shell part of the Kindle app kit. See docs/appkit.md.
#
# A kit app is a KPM package with a WAF page (HTML/JS, shown by mesquite)
# and a small HTTP server on 127.0.0.1 that runs only while the page is in
# front. This file holds everything that does not depend on the app:
# system tool hook, i18n, settings, JSON, WAF registration, app session.
#
# POSIX sh only (busybox ash on the Kindle). Every absolute path starts with
# ${KT_ROOT}: empty on the Kindle, a temporary folder in tests.
#
# Set before sourcing (AK_APP and AK_WAF_ID are required):
#   AK_APP              package id, e.g. kindle-devkit
#   AK_WAF_ID           unique app id, e.g. io.github.rorar.kindledevkit
#   PKG_DIR             package folder
#   AK_DEFAULTS         "name=value ..." defaults of all settings
#   AK_WAF_NAME         folder below /var/local/mesquite (default: $AK_APP)
#   AK_DATA_DIR         settings folder on USB storage (default: /mnt/us/$AK_APP)
#   AK_RUN_DIR          runtime folder in tmpfs (default: /tmp/$AK_APP)
#   AK_APP_MAX_SECONDS  how long the app server stays while appmgrd gives no
#                       answer about the app in front (default 1800); while
#                       the app is in front it never stops (kit 3.2)
#   AK_SERVER_RESTARTS  how often app_watch starts a server that ended while
#                       the app is in front again (default 5)
#   AK_QUICK_ACTIONS    names of the quick actions, e.g. "start stop status"
#   AK_AUTOSTART_NOTE   comment lines of the autostart job (see ak_autostart_on)
#   AK_UPDATE_URL       manifest.v2.json of the app's KPM repository: update
#                       check and self-update (update.sh, kit 3)
#   AK_SCRIPTLET_PREFIX prefix of the library entries, e.g. kts- (kit 3)
# Optional hook, defined by the app:
#   app_valid_setting NAME VALUE   returns 0 if VALUE is allowed for NAME

KT_ROOT=${KT_ROOT:-}
AK_APP=${AK_APP:?AK_APP must be set before sourcing appkit.sh}
AK_WAF_ID=${AK_WAF_ID:?AK_WAF_ID must be set before sourcing appkit.sh}
PKG_DIR=${PKG_DIR:-$KT_ROOT/mnt/us/kmc/kpm/packages/$AK_APP}
AK_KIT_DIR=${AK_KIT_DIR:-$PKG_DIR/appkit}
AK_WAF_NAME=${AK_WAF_NAME:-$AK_APP}
AK_DATA_DIR=${AK_DATA_DIR:-$KT_ROOT/mnt/us/$AK_APP}
AK_RUN_DIR=${AK_RUN_DIR:-$KT_ROOT/tmp/$AK_APP}
AK_SETTINGS_FILE=${AK_SETTINGS_FILE:-$AK_DATA_DIR/settings.txt}
AK_SETTINGS_DEFAULT=${AK_SETTINGS_DEFAULT:-$PKG_DIR/settings.default}
AK_DEFAULTS=${AK_DEFAULTS:-lang=auto}
AK_API=${AK_API:-$PKG_DIR/app/api.sh}
AK_LAUNCH=${AK_LAUNCH:-$PKG_DIR/launch.sh}
AK_WAF_SRC=${AK_WAF_SRC:-$PKG_DIR/app/waf}
AK_APP_MAX_SECONDS=${AK_APP_MAX_SECONDS:-1800}
AK_LOG=${AK_LOG:-$AK_RUN_DIR/$AK_APP.log}
AK_LOG_MAX_BYTES=${AK_LOG_MAX_BYTES:-65536}
I18N_DIR=${I18N_DIR:-$PKG_DIR/i18n}
AK_KIT_I18N_DIR=${AK_KIT_I18N_DIR:-$AK_KIT_DIR/i18n}
AK_UPSTART_JOB=${AK_UPSTART_JOB:-$KT_ROOT/etc/upstart/$AK_APP.conf}
AK_NO_AUTOSTART=${AK_NO_AUTOSTART:-$AK_DATA_DIR/NO_AUTOSTART}
AK_QUICK_ACTIONS=${AK_QUICK_ACTIONS:-}
AK_QUICK_SETTING=${AK_QUICK_SETTING:-quick_actions}
AK_US_ROOT=${AK_US_ROOT:-/mnt/us}
# Folders directly in AK_US_ROOT that the folder picker never renames:
# folders of the Kindle, of the jailbreak and of common packages.
AK_FIXED_DIRS=${AK_FIXED_DIRS:-"documents system kmc extensions jobman libkh koreader audible fonts screensaver linkss linkfonts mrpackages backups"}
SYSTEM_LOCALE_FILE=$KT_ROOT/var/local/system/locale

WAF_DIR=$KT_ROOT/var/local/mesquite/$AK_WAF_NAME
WAF_DATA_DIR=$KT_ROOT/var/local/mesquite/$AK_WAF_ID
APPREG=$KT_ROOT/var/local/appreg.db
APP_SERVER_PID=$AK_RUN_DIR/app-server.pid
APP_SESSION=$WAF_DIR/session.js
APP_LAST=$AK_RUN_DIR/app.last      # "WAF_SUM PORT TOKEN" of the last session
AK_SYSLOG=${AK_SYSLOG:-$KT_ROOT/var/log/messages}

# ---------------------------------------------------------------- system tools

# sys CMD ARGS... runs a system tool. Tests put stand-ins into $KT_STUBS,
# because busybox ash runs its own applets (date, pidof, ip ...) before it
# searches PATH. On the Kindle KT_STUBS is empty.
sys() {
    if [ -n "${KT_STUBS:-}" ] && [ -x "$KT_STUBS/$1" ]; then
        _ak_cmd=$1
        shift
        "$KT_STUBS/$_ak_cmd" "$@"
    else
        "$@"
    fi
}

# ak_spawn CMD [ARG ...] starts CMD in its own session (setsid) in the
# background, detached from the caller: stdin, stdout and stderr are
# /dev/null, and no other descriptor of the caller stays open in it. A
# program that runs on after an action (a watcher, a keeper) must start this
# way. Two traps of busybox ash make the obvious forms keep the caller's
# output open, so a library tile, whose launcher reads the output to the
# end, does not finish while the program runs:
#   - "sys setsid CMD ... &": a function in the background runs in a forked
#     shell that waits for CMD with a saved copy of the caller's output.
#   - busybox 1.28 (firmware 5.12, 5.13) saves descriptors for every
#     redirection without close-on-exec, also in the forked child, so even
#     "setsid CMD </dev/null >/dev/null 2>&1 &" passes copies to CMD.
# So the child closes descriptors 3 to 19 itself and then replaces itself
# with setsid (or the stand-in in KT_STUBS). $! is the PID of CMD.
ak_spawn() {
    _ak_sid=setsid
    [ -n "${KT_STUBS:-}" ] && [ -x "$KT_STUBS/setsid" ] && _ak_sid=$KT_STUBS/setsid
    command -v "$_ak_sid" >/dev/null 2>&1 || _ak_sid=""
    (
        for _ak_fd in 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19; do
            eval "exec $_ak_fd>&-"
        done
        exec </dev/null >/dev/null 2>&1
        exec ${_ak_sid:+"$_ak_sid"} "$@"
    ) &
}

# log TEXT appends one line to the app log in tmpfs.
log() {
    mkdir -p "$AK_RUN_DIR" 2>/dev/null
    roll_log "$AK_LOG"
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >>"$AK_LOG" 2>/dev/null
}

# roll_log FILE empties FILE if it is larger than AK_LOG_MAX_BYTES.
roll_log() {
    if [ -f "$1" ] && [ "$(wc -c <"$1" | tr -d ' ')" -gt "$AK_LOG_MAX_BYTES" ]; then
        : >"$1"
    fi
}

# run_limited SECONDS CMD... runs CMD and kills it after SECONDS.
# busybox timeout differs between Kindle generations, so this is portable.
run_limited() {
    _ak_secs=$1
    shift
    "$@" &
    _ak_pid=$!
    ( sleep "$_ak_secs"; kill "$_ak_pid" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
    _ak_watch=$!
    wait "$_ak_pid"
    _ak_rc=$?
    kill "$_ak_watch" 2>/dev/null
    return $_ak_rc
}

# random_hex BYTES prints BYTES random bytes as hex digits.
random_hex() {
    od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'
}

# package_version prints the version from manifest.json, e.g. 0.2.0. The
# array may span lines (a manifest written by another JSON tool).
package_version() {
    tr -d ' \t\r\n' <"$PKG_DIR/manifest.json" 2>/dev/null |
        sed -n 's/.*"version":\[\([0-9]*\),\([0-9]*\),\([0-9]*\)\].*/\1.\2.\3/p'
}

# rescan_library makes the Kindle index new or removed files in documents/.
rescan_library() {
    sys lipc-set-prop com.lab126.scanner doFullScan 1 >/dev/null 2>&1 || true
}

# ---------------------------------------------------------------- i18n

# system_lang prints the Kindle language, for example de_DE.
system_lang() {
    sed -n 's/^LANG=\([A-Za-z_]*\).*/\1/p' "$SYSTEM_LOCALE_FILE" 2>/dev/null | head -n 1
}

# resolve_lang CODE prints the best language file for CODE:
# de_AT -> de_AT, else de, else en.
resolve_lang() {
    _ak_c=$1
    [ -n "$_ak_c" ] && [ -f "$I18N_DIR/$_ak_c.txt" ] && { echo "$_ak_c"; return; }
    _ak_c=${_ak_c%%_*}
    [ -n "$_ak_c" ] && [ -f "$I18N_DIR/$_ak_c.txt" ] && { echo "$_ak_c"; return; }
    echo en
}

# lang prints the language in use. lang=auto follows the Kindle language.
lang() {
    _ak_l=$(get lang)
    case "$_ak_l" in
        auto|"") resolve_lang "$(system_lang)" ;;
        *) resolve_lang "$_ak_l" ;;
    esac
}

# catalog_text LANG KEY prints the text of KEY from one language file.
# Keys the app does not have come from the kit catalog appkit/i18n/LANG.txt.
catalog_text() {
    _ak_ct=$(sed -n "s/^$2=//p" "$I18N_DIR/$1.txt" 2>/dev/null | head -n 1)
    [ -z "$_ak_ct" ] && _ak_ct=$(sed -n "s/^$2=//p" "$AK_KIT_I18N_DIR/$1.txt" 2>/dev/null | head -n 1)
    printf '%s\n' "$_ak_ct"
}

# msg KEY [ARG ...] prints one message in the language in use. {1}, {2} ...
# are replaced by the arguments. A missing key falls back to English, then
# to the key itself.
msg() {
    _ak_key=$1
    shift
    _ak_l=$(lang)
    _ak_t=$(catalog_text "$_ak_l" "$_ak_key")
    [ -z "$_ak_t" ] && _ak_t=$(catalog_text en "$_ak_key")
    [ -z "$_ak_t" ] && _ak_t=$_ak_key
    _ak_i=1
    for _ak_a in "$@"; do
        # The placeholder goes into a variable first: busybox ash 1.28
        # (firmware 5.12 and 5.13: Paperwhite 2 and 3, Voyage, Kindle 7)
        # misreads "{$_ak_i}" inside ${...%%...} and printed the raw text.
        _ak_p="{$_ak_i}"
        _ak_out=""
        while :; do
            case "$_ak_t" in
                *"$_ak_p"*)
                    _ak_out=$_ak_out${_ak_t%%"$_ak_p"*}$_ak_a
                    _ak_t=${_ak_t#*"$_ak_p"} ;;
                *) break ;;
            esac
        done
        _ak_t=$_ak_out$_ak_t
        _ak_i=$((_ak_i + 1))
    done
    printf '%s\n' "$_ak_t"
}

# languages prints one line per language file: code, flag, name.
languages() {
    for _ak_f in "$I18N_DIR"/*.txt; do
        [ -f "$_ak_f" ] || continue
        _ak_c=${_ak_f##*/}
        _ak_c=${_ak_c%.txt}
        printf '%s %s %s\n' "$_ak_c" "$(catalog_text "$_ak_c" _flag)" "$(catalog_text "$_ak_c" _name)"
    done
}

# write_i18n_js prints all language files as one JavaScript object for the
# page: AK_I18N[code][key] = text. The texts of the kit (appkit/i18n, keys
# kit.*) come first; a key in the app's file wins.
write_i18n_js() {
    printf 'var AK_I18N = {'
    _ak_first=1
    for _ak_f in "$I18N_DIR"/*.txt; do
        [ -f "$_ak_f" ] || continue
        _ak_c=${_ak_f##*/}
        _ak_c=${_ak_c%.txt}
        [ "$_ak_first" = 1 ] || printf ','
        _ak_first=0
        printf '"%s":' "$_ak_c"
        { cat "$AK_KIT_I18N_DIR/$_ak_c.txt" 2>/dev/null; echo; cat "$_ak_f"; } | tr -d '\r' | awk '
            BEGIN { n = 0 }
            /^#/ || !/=/ { next }
            { k = $0; sub(/=.*/, "", k); v = $0; sub(/^[^=]*=/, "", v)
              if (!(k in val)) { order[n++] = k }
              val[k] = v }
            END {
              printf "{"
              for (i = 0; i < n; i++) {
                  v = val[order[i]]
                  gsub(/\\/, "\\\\", v); gsub(/"/, "\\\"", v)
                  printf "%s\"%s\":\"%s\"", (i ? "," : ""), order[i], v
              }
              printf "}" }'
    done
    printf '};\n'
}

# ---------------------------------------------------------------- settings

# clean_text FILE prints FILE without UTF-8 byte order mark and carriage
# returns. Files edited on Windows carry both.
clean_text() {
    _ak_bom=$(printf '\357\273\277')
    sed "1s/^$_ak_bom//" "$1" 2>/dev/null | tr -d '\r'
}

# setting NAME DEFAULT prints the raw value of NAME from the settings file.
# The file lies on USB storage and every script runs as root, so it is read
# as name=value lines and never sourced.
setting() {
    _ak_val=""
    if [ -f "$AK_SETTINGS_FILE" ]; then
        _ak_val=$(clean_text "$AK_SETTINGS_FILE" | sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" | tail -n 1 | sed 's/[[:space:]]*$//')
    fi
    if [ -n "$_ak_val" ]; then
        echo "$_ak_val"
    else
        echo "$2"
    fi
}

# valid_setting NAME VALUE returns 0 if VALUE is safe and allowed for NAME.
# The kit knows "lang"; all other names go to the hook app_valid_setting.
valid_setting() {
    case "$1" in
        lang)
            case "$2" in
                auto) return 0 ;;
                [a-z][a-z]|[a-z][a-z]_[A-Z][A-Z]) [ -f "$I18N_DIR/$2.txt" ] ;;
                *) return 1 ;;
            esac ;;
        *)
            # Only names with a default exist.
            case " $AK_DEFAULTS " in *" $1="*) ;; *) return 1 ;; esac
            ak_update_valid "$1" "$2"
            case $? in 0) return 0 ;; 1) return 1 ;; esac
            if [ -n "$AK_QUICK_ACTIONS" ] && [ "$1" = "$AK_QUICK_SETTING" ]; then
                ak_quick_valid "$2"
                return
            fi
            command -v app_valid_setting >/dev/null 2>&1 || return 1
            app_valid_setting "$1" "$2" ;;
    esac
}

# default_of NAME prints the default value of NAME.
default_of() {
    for _ak_pair in $AK_DEFAULTS; do
        case "$_ak_pair" in "$1="*) echo "${_ak_pair#*=}"; return 0 ;; esac
    done
    echo ""
}

# get NAME prints a validated setting. An invalid value falls back to the
# default; check_settings reports it.
get() {
    _ak_v=$(setting "$1" "$(default_of "$1")")
    if valid_setting "$1" "$_ak_v"; then
        echo "$_ak_v"
    else
        default_of "$1"
    fi
}

# check_settings prints one line for each invalid setting (message key
# setting_is_invalid_using_default).
check_settings() {
    for _ak_pair in $AK_DEFAULTS; do
        _ak_name=${_ak_pair%%=*}
        _ak_v=$(setting "$_ak_name" "$(default_of "$_ak_name")")
        valid_setting "$_ak_name" "$_ak_v" && continue
        msg setting_is_invalid_using_default "$_ak_name" "$(default_of "$_ak_name")"
    done
}

# set_setting NAME VALUE writes one validated setting. Other lines and
# comments stay as they are. The value is written as it is (awk reads it
# from the environment): before kit 2.1 a sed replacement turned "&" in a
# value into the whole old line, and "|" or "\" broke it.
set_setting() {
    valid_setting "$1" "$2" || return 1
    mkdir -p "$AK_DATA_DIR" || return 1
    if [ ! -f "$AK_SETTINGS_FILE" ]; then
        cp "$AK_SETTINGS_DEFAULT" "$AK_SETTINGS_FILE" 2>/dev/null || : >"$AK_SETTINGS_FILE"
    fi
    _ak_tmp=$AK_SETTINGS_FILE.tmp
    if clean_text "$AK_SETTINGS_FILE" | grep -q "^[[:space:]]*$1[[:space:]]*="; then
        clean_text "$AK_SETTINGS_FILE" | AK_SET_NAME=$1 AK_SET_LINE="$1=$2" awk '{
            n = $0
            sub(/^[ \t]+/, "", n)
            k = ENVIRON["AK_SET_NAME"]
            if (index(n, k) == 1) {
                r = substr(n, length(k) + 1)
                sub(/^[ \t]+/, "", r)
                if (substr(r, 1, 1) == "=") { print ENVIRON["AK_SET_LINE"]; next }
            }
            print }' >"$_ak_tmp"
    else
        { clean_text "$AK_SETTINGS_FILE"; printf '%s=%s\n' "$1" "$2"; } >"$_ak_tmp"
    fi
    mv -f "$_ak_tmp" "$AK_SETTINGS_FILE" || return 1
    log "setting $1=$2"
}

# install_settings copies settings.default to the settings file if there is
# none yet.
install_settings() {
    mkdir -p "$AK_DATA_DIR" 2>/dev/null || return 1
    [ -f "$AK_SETTINGS_FILE" ] || cp "$AK_SETTINGS_DEFAULT" "$AK_SETTINGS_FILE" 2>/dev/null
}

# ---------------------------------------------------------------- JSON

# json_str TEXT prints TEXT as a JSON string, quotes included.
json_str() {
    printf '%s' "$1" | tr -d '\000-\010\013-\037' | awk '
        BEGIN { ORS = ""; print "\"" }
        { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, " ")
          if (NR > 1) print "\\n"; print }
        END { print "\"" }'
}

# json_bool CMD... prints true if CMD succeeds, else false.
json_bool() {
    if "$@"; then echo true; else echo false; fi
}

# json_num VALUE prints VALUE if it is a whole number, else null.
json_num() {
    case "$1" in
        ""|-|*[!0-9-]*|?*-*) echo null ;;
        *) echo "$1" ;;
    esac
}

# kit_status_fields prints the JSON fields every kit app reports, without
# braces: package, lang, lang_setting, system_lang and (kit 3) update.
kit_status_fields() {
    printf '"package":%s,"lang":%s,"lang_setting":%s,"system_lang":%s,%s' \
        "$(json_str "$(package_version)")" "$(json_str "$(lang)")" \
        "$(json_str "$(get lang)")" "$(json_str "$(system_lang)")" "$(ak_update_fields)"
}

# hex_decode HEX prints the text of a hex string such as 2f6d6e74 ("/mnt").
# The page sends values with "/" or spaces this way (AK.hex), because param
# refuses them. Returns 1 and prints nothing for: odd length, other
# characters than 0-9 a-f A-F, more than 512 bytes, and control
# characters (bytes 00-1f and 7f: no NUL, no new line). Bytes from 80 up
# pass, so UTF-8 names work.
hex_decode() {
    case "$1" in *[!0-9a-fA-F]*) return 1 ;; esac
    [ "${#1}" -le 1024 ] && [ $((${#1} % 2)) -eq 0 ] || return 1
    _ak_fmt=$(printf '%s\n' "$1" | tr 'A-F' 'a-f' | awk '{
        h = "0123456789abcdef"
        for (i = 1; i < length($0); i += 2) {
            v = (index(h, substr($0, i, 1)) - 1) * 16 + index(h, substr($0, i + 1, 1)) - 1
            if (v < 32 || v == 127) { exit 1 }
            out = out sprintf("\\%03o", v)
        }
        printf "%s", out }') || return 1
    # The format holds only octal escapes \NNN, made above.
    # shellcheck disable=SC2059
    printf "$_ak_fmt"
}

# ---------------------------------------------------------------- WAF app

# appreg SQL runs SQL on the Kindle application registry. The framework can
# hold a lock for a moment, so the call waits and tries again.
appreg() {
    _ak_try=0
    while [ "$_ak_try" -lt 5 ]; do
        sys sqlite3 "$APPREG" "PRAGMA busy_timeout=3000; $1" >/dev/null 2>&1 && return 0
        _ak_try=$((_ak_try + 1))
        sleep "${AK_APPREG_WAIT:-1}"
    done
    log "appreg failed: $1"
    return 1
}

# ak_relaunch_url prints the address that opens the app's library entry
# (documents/PREFIXapp.sh, AK_SCRIPTLET_PREFIX) through the handler of
# shell scripts in the application registry (the jailbreak's launcher, for
# example tech.hackerdude.shell_integration.launcher), or nothing.
ak_relaunch_url() {
    [ -n "${AK_SCRIPTLET_PREFIX:-}" ] || return 0
    [ -f "$KT_ROOT/mnt/us/documents/${AK_SCRIPTLET_PREFIX}app.sh" ] || return 0
    _ak_h=$(sys sqlite3 "$APPREG" "PRAGMA busy_timeout=3000; SELECT handlerId FROM associations WHERE interface='application' AND contentId='MT:text/x-shellscript' LIMIT 1;" 2>/dev/null | tail -n 1)
    case "$_ak_h" in ""|*[!A-Za-z0-9._-]*) return 0 ;; esac
    printf 'app://%s/mnt/us/documents/%sapp.sh\n' "$_ak_h" "$AK_SCRIPTLET_PREFIX"
}

# ak_relaunch_js prints the line of i18n.js that names it for the page
# (kit 3.2): AK.reload() of a page without a server opens the app through
# its library entry, which starts the server again (see app_open).
ak_relaunch_js() {
    _ak_u=$(ak_relaunch_url)
    [ -n "$_ak_u" ] && printf 'var AK_RELAUNCH = "%s";\n' "$_ak_u"
    return 0
}

# register_waf installs the page and registers the app with the Kindle
# application manager. Both live in /var/local, not in the root file
# system. Kit files come first, so the app can replace any of them.
register_waf() {
    mkdir -p "$WAF_DIR" || return 1
    cp -R "$AK_KIT_DIR"/web/. "$WAF_DIR/" 2>/dev/null || return 1
    cp -R "$AK_WAF_SRC"/. "$WAF_DIR/" 2>/dev/null || return 1
    { write_i18n_js && ak_relaunch_js; } >"$WAF_DIR/i18n.js" || return 1
    chmod -R a+rX "$WAF_DIR"
    appreg "INSERT OR IGNORE INTO interfaces(interface) VALUES('application');
INSERT OR IGNORE INTO handlerIds(handlerId) VALUES('$AK_WAF_ID');
INSERT OR REPLACE INTO properties(handlerId,name,value) VALUES('$AK_WAF_ID','lipcId','$AK_WAF_ID');
INSERT OR REPLACE INTO properties(handlerId,name,value) VALUES('$AK_WAF_ID','command','/usr/bin/mesquite -l $AK_WAF_ID -c file:///var/local/mesquite/$AK_WAF_NAME/');
INSERT OR REPLACE INTO properties(handlerId,name,value) VALUES('$AK_WAF_ID','supportedOrientation','U');"
}

# unregister_waf removes the app from the registry and deletes its page and
# the mesquite data folder of the app.
unregister_waf() {
    appreg "DELETE FROM properties WHERE handlerId='$AK_WAF_ID'; DELETE FROM handlerIds WHERE handlerId='$AK_WAF_ID';"
    rm -rf "$WAF_DIR" "$WAF_DATA_DIR"
}

active_app() {
    sys lipc-get-prop com.lab126.appmgrd activeApp 2>/dev/null
}

# stop_app_server ends the server of the session. The PID file goes first:
# the session watcher (app_watch) sees at once that its session ended and
# does not start the server again.
stop_app_server() {
    _ak_p=$(cat "$APP_SERVER_PID" 2>/dev/null)
    rm -f "$APP_SERVER_PID" "$APP_SESSION"
    case "$_ak_p" in ""|*[!0-9]*) ;; *) kill "$_ak_p" 2>/dev/null ;; esac
}

# app_server_start PORT TOKEN starts the HTTP server of a session on
# 127.0.0.1:PORT in the background and writes its PID to APP_SERVER_PID.
app_server_start() {
    (
        AK_TOKEN=$2
        AK_PORT=$1
        export AK_TOKEN AK_PORT PKG_DIR KT_ROOT AK_API
        if [ -n "${KT_STUBS:-}" ]; then
            exec "$KT_STUBS/tcpsvd" -c 4 -E 127.0.0.1 "$1" sh "$AK_KIT_DIR/server.sh"
        fi
        exec setsid tcpsvd -c 4 -E 127.0.0.1 "$1" sh "$AK_KIT_DIR/server.sh"
    ) </dev/null >/dev/null 2>&1 &
    echo $! >"$APP_SERVER_PID"
}

# app_running returns 0 while a mesquite process of this app runs (in front
# or paused in the background). It reads the command lines in /proc: the
# Kindle's ps (procps) lists only processes of the caller's user, and
# mesquite runs as the user framework, so "ps | grep" never saw it when
# the library tile ran app_open as root (kit 2.1 on a Paperwhite 4).
app_running() {
    for _ak_p in $(sys pidof mesquite 2>/dev/null); do
        case "$_ak_p" in ""|*[!0-9]*) continue ;; esac
        case " $(tr '\000' ' ' 2>/dev/null <"$KT_ROOT/proc/$_ak_p/cmdline")" in
            *" -l $AK_WAF_ID "*) return 0 ;;
        esac
    done
    return 1
}

# waf_sum prints one checksum of the page files (not session.js): it
# changes when an install or a new language wrote other files.
waf_sum() {
    ( cd "$WAF_DIR" 2>/dev/null && find . -type f ! -name session.js | LC_ALL=C sort | xargs cat 2>/dev/null ) | md5sum | cut -d' ' -f1
}

# app_wait_stopped waits until appmgrd ended the earlier instance of this
# app (no mesquite process of it, not in front), at most AK_STOP_WAIT
# seconds (15). Starting it again before that made appmgrd wait in vain
# for the lipc id of the new instance and show "Application Error"
# (Paperwhite 4, 5.18.1). 1: still there after the wait.
app_wait_stopped() {
    _ak_w=0
    while app_running || [ "$(active_app)" = "$AK_WAF_ID" ]; do
        [ "$_ak_w" -ge "$((${AK_STOP_WAIT:-15} * 2))" ] && return 1
        sys usleep 500000 2>/dev/null || sleep 1
        _ak_w=$((_ak_w + 1))
    done
    [ "$_ak_w" -gt 0 ] && log "app: waited $((_ak_w / 2))s for the earlier instance to end"
    return 0
}

# app_failed MARK returns 0 if appmgrd reported since line MARK of the
# system log that this app did not start (no lipc id in time, or its error
# alert).
app_failed() {
    _ak_ml=$AK_SYSLOG
    [ -f "$_ak_ml" ] || return 1
    tail -n +"$(($1 + 1))" "$_ak_ml" 2>/dev/null |
        grep -q -e "timeout_check:lipc_id=$AK_WAF_ID," -e "default_alert_displayed:app_lipc_id=$AK_WAF_ID:"
}

# ak_dismiss_app_error closes the alert "Application Error" once: with the
# app's own app_dismiss_error if it has one (kindle-devkit), else with the
# command "dismiss app-error" of an installed kindle-devkit. Returns 1 if
# nothing could close it.
ak_dismiss_app_error() {
    if command -v app_dismiss_error >/dev/null 2>&1; then
        app_dismiss_error
        return
    fi
    _ak_dk=$KT_ROOT/mnt/us/kmc/kpm/packages/kindle-devkit/launch.sh
    [ -f "$_ak_dk" ] || return 1
    sh "$_ak_dk" dismiss app-error >/dev/null 2>&1
}

# app_start_front starts the app and waits until it is in front, at most
# AK_FRONT_WAIT seconds (20). 0: in front; 1: not in front; 2: appmgrd
# reported that it failed to start.
app_start_front() {
    _ak_mark=0
    [ -f "$AK_SYSLOG" ] && _ak_mark=$(wc -l <"$AK_SYSLOG" | tr -d ' ')
    sys lipc-set-prop com.lab126.appmgrd start "app://$AK_WAF_ID" >/dev/null 2>&1
    _ak_n=0
    while [ "$_ak_n" -lt "${AK_FRONT_WAIT:-20}" ]; do
        if [ "$(active_app)" = "$AK_WAF_ID" ]; then log "app: start sent, in front after ${_ak_n}s"; return 0; fi
        if app_failed "$_ak_mark"; then log "app: start sent, appmgrd reported a failure after ${_ak_n}s"; return 2; fi
        sleep 1
        _ak_n=$((_ak_n + 1))
    done
    log "app: start sent, not in front after ${_ak_n}s"
    return 1
}

# app_open_lock takes the lock of app_open: a symbolic link
# $AK_RUN_DIR/open.lock to the PID of the opening (made in one step).
# Returns 1 while another app_open of this app runs, for example after a
# second tap on the library tile while the first one still opens the app.
# A lock whose process has ended is taken over.
app_open_lock() {
    mkdir -p "$AK_RUN_DIR"
    _ak_lk=$AK_RUN_DIR/open.lock
    ln -s "$$" "$_ak_lk" 2>/dev/null && return 0
    _ak_lp=$(readlink "$_ak_lk" 2>/dev/null)
    case "$_ak_lp" in ""|*[!0-9]*) ;; *) kill -0 "$_ak_lp" 2>/dev/null && return 1 ;; esac
    rm -f "$_ak_lk"
    ln -s "$$" "$_ak_lk" 2>/dev/null
}

app_open_unlock() {
    [ "$(readlink "$AK_RUN_DIR/open.lock" 2>/dev/null)" = "$$" ] && rm -f "$AK_RUN_DIR/open.lock"
    return 0
}

# app_open opens the app: page and registry up to date, a session (port
# and token) for the page, the HTTP server on 127.0.0.1 and a watcher that
# stops the server when the app leaves the screen. The launch script must
# map its action "app-watch SERVER_PID PORT" to app_watch.
#
# If the page of the app still runs (closed apps stay paused) and its files
# did not change, it is kept: same port and token, only "start", which
# brings it to the front (no unload of mesquite: X of a Paperwhite 4
# crashed once in the second of such an unload). Otherwise the old
# instance is stopped, and started again only after it ended. If appmgrd
# still reports that the app failed to start, the kit closes the error
# alert once (ak_dismiss_app_error) and tries once more; both are logged.
#
# One opening at a time: a second app_open while one runs (a quick second
# tap on the tile) does not stop, start or write anything. It waits until
# the first one ended (at most AK_OPEN_WAIT seconds, 45), so the library
# launcher of the second tap also ends only then, and logs it. After a
# stop of the earlier instance the start waits AK_RESTART_GAP seconds
# (2) more. Every step is logged with its time (kit 2.1: two X crashes
# of a Paperwhite 4 fell into app transitions; see docs/appkit.md).
app_open() {
    _ak_t0=$(date +%s)
    if ! app_open_lock; then
        _ak_lp=$(readlink "$AK_RUN_DIR/open.lock" 2>/dev/null)
        log "app: another opening runs (pid $_ak_lp); this one waits and does nothing"
        _ak_w=0
        while [ -L "$AK_RUN_DIR/open.lock" ] && kill -0 "$_ak_lp" 2>/dev/null && [ "$_ak_w" -lt "${AK_OPEN_WAIT:-45}" ]; do
            sleep 1
            _ak_w=$((_ak_w + 1))
        done
        log "app: the other opening ended after ${_ak_w}s"
        return 0
    fi
    app_open_run
    _ak_rc=$?
    app_open_unlock
    log "app: opening done in $(($(date +%s) - _ak_t0))s"
    # Updates (kit 3): a pending restart of the app is done (kit 3.1); the
    # tile no longer says "updated"; a check may be due.
    ak_update_opened
    ak_update_seen
    ak_update_tick
    return $_ak_rc
}

app_open_run() {
    register_waf || return 1
    _ak_sum=$(waf_sum)
    stop_app_server
    mkdir -p "$AK_RUN_DIR"
    # Results of jobs from an earlier session would confuse the new one.
    _ak_j=$(cat "$AK_RUN_DIR/job.pid" 2>/dev/null)
    if [ -z "$_ak_j" ] || ! kill -0 "$_ak_j" 2>/dev/null; then
        rm -f "$AK_RUN_DIR/job.pid" "$AK_RUN_DIR/job.name" "$AK_RUN_DIR/job.out"
    fi
    rm -f "$AK_RUN_DIR/reload"
    _ak_keep=false
    _ak_last=$(cat "$APP_LAST" 2>/dev/null)
    # Test hook: AK_AUTOTEST names elements that the page presses after
    # loading, like a finger (comma list of element ids). The page reads it
    # when it loads, so it always loads again.
    _ak_auto=${AK_AUTOTEST:-}
    case "$_ak_auto" in *[!A-Za-z0-9,-]*) _ak_auto="" ;; esac
    if [ -z "$_ak_auto" ] && [ -n "$_ak_last" ] && [ "${_ak_last%% *}" = "$_ak_sum" ] && app_running; then
        _ak_keep=true
        _ak_port=$(echo "$_ak_last" | cut -d' ' -f2)
        _ak_token=$(echo "$_ak_last" | cut -d' ' -f3)
    else
        _ak_token=$(random_hex 16)
        _ak_port=$((40000 + 0x$(random_hex 2) % 10000))
    fi
    printf 'var AK_SESSION = {"port": %s, "token": "%s", "autotest": "%s", "lang": "%s"};\n' \
        "$_ak_port" "$_ak_token" "$_ak_auto" "$(lang)" >"$APP_SESSION"
    chmod 644 "$APP_SESSION"
    echo "$_ak_sum $_ak_port $_ak_token" >"$APP_LAST"
    chmod 600 "$APP_LAST" 2>/dev/null

    app_server_start "$_ak_port" "$_ak_token"

    if [ "$_ak_keep" = true ]; then
        log "app: open on port $_ak_port (page kept)"
    else
        if app_running || [ "$(active_app)" = "$AK_WAF_ID" ]; then
            log "app: stop sent to the earlier instance"
            sys lipc-set-prop com.lab126.appmgrd stop "app://$AK_WAF_ID" >/dev/null 2>&1
            app_wait_stopped || log "app: the earlier instance did not end within ${AK_STOP_WAIT:-15}s"
            # Let appmgrd and X finish the unload before the new instance.
            sleep "${AK_RESTART_GAP:-2}"
        fi
        log "app: open on port $_ak_port"
    fi

    # ak_spawn, not "sys setsid ... &": the library launcher reads the
    # output of the tile to the end, and the watcher must not hold it.
    ak_spawn sh "$AK_LAUNCH" app-watch "$(cat "$APP_SERVER_PID")" "$_ak_port"

    # Stay until the app is in front. The scriptlet launcher returns to the
    # home screen as soon as this script ends.
    app_start_front
    [ $? = 2 ] || return 0
    log "app: appmgrd reports that the app did not start"
    _ak_d=0
    while [ "$_ak_d" -lt 3 ]; do
        sleep 2
        if ak_dismiss_app_error; then log "app: error alert closed"; break; fi
        _ak_d=$((_ak_d + 1))
    done
    [ "$_ak_d" -lt 3 ] || log "app: could not close the error alert"
    app_wait_stopped || log "app: the failed instance did not end within ${AK_STOP_WAIT:-15}s"
    log "app: second start"
    app_start_front
    case $? in
        0) log "app: in front after the second start" ;;
        *) log "app: the second start failed too; not trying again" ;;
    esac
    return 0
}

# app_watch SERVER_PID PORT stops the server of one session when the app
# leaves the screen. It touches only its own session, so a newer session
# stays alive. A session is known by its server PID ($APP_SERVER_PID), not
# by its port: a kept page gets the same port again.
#
# While the app is in front the server never stops (kit 3.2; kit 3.1 and
# older stopped it after AK_APP_MAX_SECONDS even in front, and the open
# page then had no server until the app was opened again from the
# library: "No connection to the app" after Reload). If the server ends
# while the app is in front (a crash, a kill), the watcher starts it again
# on the same port with the same token, so the page and Reload work on;
# at most AK_SERVER_RESTARTS times. The one time limit left is narrow:
# when appmgrd gives no answer at all (an empty activeApp, for example
# while it restarts), the session stays at most AK_APP_MAX_SECONDS.
app_watch() {
    _ak_srv=${1:-}
    _ak_port=${2:-}
    _ak_n=0
    while [ "$_ak_n" -lt "${AK_WATCH_WAIT:-20}" ] && [ "$(active_app)" != "$AK_WAF_ID" ]; do
        sleep 1
        _ak_n=$((_ak_n + 1))
    done
    _ak_t=0
    _ak_quiet=0
    _ak_re=0
    while :; do
        _ak_a=$(active_app)
        if [ "$_ak_a" = "$AK_WAF_ID" ]; then
            _ak_quiet=0
        elif [ -n "$_ak_a" ] || [ "$_ak_quiet" -ge "$AK_APP_MAX_SECONDS" ]; then
            break
        fi
        # A newer session replaced this one: leave it alone.
        [ "$(cat "$APP_SERVER_PID" 2>/dev/null)" = "$_ak_srv" ] || break
        if ! kill -0 "$_ak_srv" 2>/dev/null; then
            app_watch_restart || break
        fi
        sleep 2
        _ak_t=$((_ak_t + 2))
        [ -n "$_ak_a" ] || _ak_quiet=$((_ak_quiet + 2))
    done
    case "$_ak_srv" in ""|*[!0-9]*) ;; *) kill "$_ak_srv" 2>/dev/null ;; esac
    if [ -n "$_ak_srv" ] && [ "$(cat "$APP_SERVER_PID" 2>/dev/null)" = "$_ak_srv" ]; then
        rm -f "$APP_SESSION" "$APP_SERVER_PID" "$AK_RUN_DIR/reload"
    fi
    log "app: session on port $_ak_port closed after ${_ak_t}s"
}

# app_watch_restart (part of app_watch) starts the server of the session
# again: the same port and token (app.last). 1: not possible (another
# session, too many restarts).
app_watch_restart() {
    _ak_last=$(cat "$APP_LAST" 2>/dev/null)
    _ak_tok=$(echo "$_ak_last" | cut -d' ' -f3)
    if [ "$(echo "$_ak_last" | cut -d' ' -f2)" != "$_ak_port" ] || [ -z "$_ak_tok" ]; then
        log "app: the server on port $_ak_port ended; app.last belongs to another session, no restart"
        return 1
    fi
    if [ "$_ak_re" -ge "${AK_SERVER_RESTARTS:-5}" ]; then
        log "app: the server on port $_ak_port ended again; it was started ${_ak_re} times, no more restarts"
        return 1
    fi
    _ak_re=$((_ak_re + 1))
    app_server_start "$_ak_port" "$_ak_tok"
    _ak_srv=$(cat "$APP_SERVER_PID" 2>/dev/null)
    log "app: the server on port $_ak_port ended while the app is in front; started again (pid $_ak_srv, restart $_ak_re)"
    return 0
}

# app_reload asks the open page to load again without closing the app
# (kit 2.1; launch action "app-reload", kdev app reload ID): the next
# request of the page gets "205 Reset Content" from server.sh, and
# appkit.js reloads the page, which reads session.js again. Waits up to
# AK_RELOAD_WAIT seconds (40) for the page to ask. 0: the page got it;
# 1: no open session; 2: the page did not ask in time (the request is
# withdrawn).
app_reload() {
    _ak_srv=$(cat "$APP_SERVER_PID" 2>/dev/null)
    case "$_ak_srv" in ""|*[!0-9]*) return 1 ;; esac
    kill -0 "$_ak_srv" 2>/dev/null && [ -f "$APP_SESSION" ] || return 1
    : >"$AK_RUN_DIR/reload"
    log "app: reload of the page requested"
    _ak_n=0
    while [ -e "$AK_RUN_DIR/reload" ]; do
        if [ "$_ak_n" -ge "$((${AK_RELOAD_WAIT:-40} * 2))" ]; then
            rm -f "$AK_RUN_DIR/reload"
            log "app: the page did not ask within ${AK_RELOAD_WAIT:-40}s; reload withdrawn"
            return 2
        fi
        sys usleep 500000 2>/dev/null || sleep 1
        _ak_n=$((_ak_n + 1))
    done
    return 0
}

# ---------------------------------------------------------------- scriptlets

# install_scriptlets PREFIX [LIST] copies library entries from
# package/scriptlets to /mnt/us/documents.
#   Without LIST: every scriptlets/PREFIX*.sh.
#   With LIST (names separated by spaces, commas or new lines; may be
#   empty): PREFIXapp.sh always, and PREFIXNAME.sh only for each NAME in
#   LIST. Every other PREFIX*.sh of the package is removed from the library
#   together with its .sdr folder. With the quick actions:
#     install_scriptlets kts- "$(ak_quick_selected)"
# Each entry is written in one step (a new file, then mv). While a
# self-update of the app runs (kit 3), PREFIXapp.sh gets the "running" mark
# of its tile at once, so the library never shows the tile without its mark
# between KPM's install and ak_update_after_install.
# remove_scriptlets PREFIX deletes them all and their .sdr folders.
DOCS_DIR=${DOCS_DIR:-$KT_ROOT/mnt/us/documents}

# _ak_put_entry FILE copies one library entry into DOCS_DIR (see above).
_ak_put_entry() {
    _ak_pd=$DOCS_DIR/${1##*/}
    _ak_pl=""
    if [ -n "${AK_SCRIPTLET_PREFIX:-}" ] && [ "${1##*/}" = "${AK_SCRIPTLET_PREFIX}app.sh" ] &&
        command -v ak_update_busy >/dev/null 2>&1 && ak_update_busy; then
        _ak_pl=$(grep '^# Icon:' "${AK_BADGE_DIR:-$PKG_DIR/scriptlets/badges}/running.icon" 2>/dev/null)
    fi
    if [ -n "$_ak_pl" ]; then
        AK_ICON_LINE=$_ak_pl awk '/^# Icon:/ { print ENVIRON["AK_ICON_LINE"]; next } { print }' "$1" >"$_ak_pd.new"
    else
        cp -f "$1" "$_ak_pd.new"
    fi && mv -f "$_ak_pd.new" "$_ak_pd" && return 0
    rm -f "$_ak_pd.new"
    return 1
}

install_scriptlets() {
    mkdir -p "$DOCS_DIR" || return 1
    if [ "$#" -lt 2 ]; then
        for _ak_s in "$PKG_DIR"/scriptlets/"$1"*.sh; do
            [ -f "$_ak_s" ] && _ak_put_entry "$_ak_s"
        done
        return 0
    fi
    _ak_sel=" $(printf '%s' "$2" | tr ',\n' '  ') "
    for _ak_s in "$PKG_DIR"/scriptlets/"$1"*.sh; do
        [ -f "$_ak_s" ] || continue
        _ak_n=${_ak_s##*/}
        _ak_q=${_ak_n#"$1"}
        _ak_q=${_ak_q%.sh}
        case "$_ak_q" in
            app) _ak_put_entry "$_ak_s" ;;
            *)
                case "$_ak_sel" in
                    *" $_ak_q "*) _ak_put_entry "$_ak_s" ;;
                    *) rm -f "$DOCS_DIR/$_ak_n"
                       rm -rf "$DOCS_DIR/$_ak_n.sdr" ;;
                esac ;;
        esac
    done
    return 0
}

remove_scriptlets() {
    for _ak_s in "$PKG_DIR"/scriptlets/"$1"*.sh; do
        [ -f "$_ak_s" ] || continue
        _ak_n=${_ak_s##*/}
        rm -f "$DOCS_DIR/$_ak_n"
        rm -rf "$DOCS_DIR/$_ak_n.sdr"
    done
    return 0
}

# ---------------------------------------------------------------- quick actions
#
# Quick actions are single library entries next to the app entry, one
# scriptlet each. AK_QUICK_ACTIONS names them; the setting AK_QUICK_SETTING
# (default quick_actions; it needs a default in AK_DEFAULTS) holds "on"
# (all), "off" (none) or a comma list. valid_setting checks it with
# ak_quick_valid.

# ak_is_quick NAME returns 0 if NAME is one of AK_QUICK_ACTIONS.
ak_is_quick() {
    for _ak_q in $AK_QUICK_ACTIONS; do
        [ "$_ak_q" = "$1" ] && return 0
    done
    return 1
}

# ak_quick_valid VALUE returns 0 for on, off, or a comma list of quick
# action names without empty items.
ak_quick_valid() {
    case "$1" in
        on|off) return 0 ;;
        ""|,*|*,|*,,*|*[!a-z0-9,-]*) return 1 ;;
    esac
    _ak_rest=$1,
    while [ -n "$_ak_rest" ]; do
        ak_is_quick "${_ak_rest%%,*}" || return 1
        _ak_rest=${_ak_rest#*,}
    done
    return 0
}

# ak_quick_selected prints the quick actions that are switched on, one per
# line, in the order of the setting.
ak_quick_selected() {
    _ak_v=$(get "$AK_QUICK_SETTING")
    case "$_ak_v" in
        on) for _ak_q in $AK_QUICK_ACTIONS; do echo "$_ak_q"; done ;;
        off|"") ;;
        *) printf '%s\n' "$_ak_v" | tr ',' '\n' ;;
    esac
}

# ---------------------------------------------------------------- autostart
#
# The autostart is an upstart job /etc/upstart/AK_APP.conf on the root file
# system. It runs once per boot on framework_ready (no respawn) and starts
# "launch.sh RUN_ACTION" detached. It does nothing if the kill switch
# AK_DATA_DIR/NO_AUTOSTART exists (create it over USB) or if the package is
# gone. The root file system is read-only; the kit makes it writable only
# for the change and always sets it back, also on exit or a signal.

# ak_root_ro returns 0 if / is mounted read-only: the first option of the
# last "/" line of /proc/mounts (the real root, after a "rootfs" line) is
# "ro". An unreadable file counts as writable.
ak_root_ro() {
    awk '$2 == "/" { o = $4 } END { split(o, a, ","); exit (a[1] == "ro" ? 0 : 1) }' "$KT_ROOT/proc/mounts" 2>/dev/null
}

# mntroot_rw and mntroot_ro make the root file system writable and
# read-only again (mntroot of the Kindle, else mount -o remount).
# mntroot_rw remembers whether / was read-only before.
mntroot_rw() {
    if ak_root_ro; then _ak_root_was_ro=1; else _ak_root_was_ro=0; fi
    if [ -n "${KT_STUBS:-}" ] || command -v mntroot >/dev/null 2>&1; then
        sys mntroot rw >/dev/null 2>&1
    else
        mount -o remount,rw / >/dev/null 2>&1
    fi
}

# mntroot_ro: if / was read-only before mntroot_rw and is still writable
# after "mntroot ro", it remounts / read-only itself and logs it. Amazon's
# mntroot of firmware 5.14 and older takes / for read-only when "ro" is
# anywhere in its options, and the kernel shows "errors=remount-ro" there,
# so "mntroot ro" did nothing (Paperwhite 5 with 5.14.1.1). Returns 1 only
# if / stays writable although it was read-only before.
mntroot_ro() {
    if [ -n "${KT_STUBS:-}" ] || command -v mntroot >/dev/null 2>&1; then
        sys mntroot ro >/dev/null 2>&1
    else
        mount -o remount,ro / >/dev/null 2>&1
    fi
    [ "${_ak_root_was_ro:-0}" = 1 ] || return 0
    ak_root_ro && return 0
    sys mount -o remount,ro / >/dev/null 2>&1
    if ak_root_ro; then
        log "root file system still writable after mntroot ro: remounted read-only"
        return 0
    fi
    log "root file system still writable after mntroot ro; mount -o remount,ro / failed"
    return 1
}

# _ak_root_open and _ak_root_close bracket a change of the root file
# system. The traps replace EXIT, HUP, INT and TERM traps of the caller.
_ak_root_open() {
    trap 'mntroot_ro' EXIT
    trap 'mntroot_ro; exit 1' HUP INT TERM
    mntroot_rw
}

_ak_root_close() {
    mntroot_ro
    trap - EXIT HUP INT TERM
}

# ak_autostart_job_text RUN_ACTION prints the job. Its comment lines are
# "# AK_APP autostart.", AK_AUTOSTART_NOTE and the path of the kill switch.
# Paths in the job are paths on the Kindle (without KT_ROOT).
ak_autostart_job_text() {
    _ak_kill=${AK_NO_AUTOSTART#"$KT_ROOT"}
    _ak_note=${AK_AUTOSTART_NOTE:-"# Written by the app $AK_APP. Emergency stop: create the file"}
    cat <<EOF
# $AK_APP autostart.
$_ak_note
# $_ak_kill over USB.
start on framework_ready

script
    [ -e $_ak_kill ] && exit 0
    L=/mnt/us/kmc/kpm/packages/$AK_APP/launch.sh
    [ -f "\$L" ] || exit 0
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "\$L" $1 </dev/null >/dev/null 2>&1 &
    else
        sh "\$L" $1 </dev/null >/dev/null 2>&1 &
    fi
end script
EOF
}

# ak_autostart_enabled returns 0 if the job exists.
ak_autostart_enabled() {
    [ -e "$AK_UPSTART_JOB" ]
}

# ak_autostart_allowed returns 1 if the kill switch exists. The run action
# checks it first, like the job does.
ak_autostart_allowed() {
    [ ! -e "$AK_NO_AUTOSTART" ]
}

# ak_autostart_on RUN_ACTION writes the job, reads it back, and removes it
# again if it is not exactly the text. A job with the same text stays as
# it is (the root file system is not touched). Returns 0 on success, 1 if
# the job could not be written, 2 for a bad RUN_ACTION.
ak_autostart_on() {
    case "${1:-}" in ""|-*|*[!a-z0-9-]*) return 2 ;; esac
    _ak_text=$(ak_autostart_job_text "$1")
    [ -f "$AK_UPSTART_JOB" ] && [ "$(cat "$AK_UPSTART_JOB" 2>/dev/null)" = "$_ak_text" ] && return 0
    _ak_root_open
    { printf '%s\n' "$_ak_text" >"$AK_UPSTART_JOB"; } 2>/dev/null
    _ak_root_close
    if [ "$(cat "$AK_UPSTART_JOB" 2>/dev/null)" = "$_ak_text" ]; then
        log "autostart on: $1"
        return 0
    fi
    log "autostart: could not write $AK_UPSTART_JOB"
    ak_remove_upstart_job
    return 1
}

# ak_autostart_off removes the job. Without a job it does not touch the
# root file system.
ak_autostart_off() {
    ak_remove_upstart_job
}

# ak_remove_upstart_job deletes the job. It touches the root file system
# only if the job exists.
ak_remove_upstart_job() {
    [ -e "$AK_UPSTART_JOB" ] || return 0
    _ak_root_open
    rm -f "$AK_UPSTART_JOB"
    _ak_root_close
    if [ -e "$AK_UPSTART_JOB" ]; then
        log "could not remove $AK_UPSTART_JOB"
        return 1
    fi
    log "removed $AK_UPSTART_JOB"
    return 0
}

# ---------------------------------------------------------------- folders

# _ak_cc: the control characters 01-1f and 7f (NUL never reaches the shell).
_ak_cc=$(printf '\001\002\003\004\005\006\007\010\011\012\013\014\015\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037\177_')
_ak_cc=${_ak_cc%_}

# ak_resolve PATH sets _ak_real (the folder on disk, with KT_ROOT and
# symbolic links resolved) and _ak_shown (the same path as the page sees
# it, without KT_ROOT). PATH must be a folder in AK_US_ROOT (/mnt/us), also
# after resolving symbolic links. Refused (return 1): other paths, "." or
# ".." parts and other hidden parts (starting with "."), "//", control
# characters, more than 512 bytes.
ak_resolve() {
    _ak_p=$1
    [ "$(printf '%s' "$_ak_p" | wc -c)" -le 512 ] || return 1
    case "$_ak_p" in
        "$AK_US_ROOT"|"$AK_US_ROOT"/*) ;;
        *) return 1 ;;
    esac
    case "$_ak_p" in */.*|*//*) return 1 ;; esac
    case "$_ak_p" in *["$_ak_cc"]*) return 1 ;; esac
    _ak_p=${_ak_p%/}
    _ak_base=$(cd "$KT_ROOT$AK_US_ROOT" 2>/dev/null && pwd -P) || return 1
    _ak_real=$(cd "$KT_ROOT$_ak_p" 2>/dev/null && pwd -P) || return 1
    case "$_ak_real" in "$_ak_base"|"$_ak_base"/*) ;; *) return 1 ;; esac
    _ak_shown=$AK_US_ROOT${_ak_real#"$_ak_base"}
    return 0
}

# ak_is_fixed SHOWN_PATH returns 0 for a folder the picker does not
# rename: AK_US_ROOT itself and the AK_FIXED_DIRS directly in it.
ak_is_fixed() {
    [ "$1" = "$AK_US_ROOT" ] && return 0
    [ "${1%/*}" = "$AK_US_ROOT" ] || return 1
    for _ak_f in $AK_FIXED_DIRS; do
        [ "${1##*/}" = "$_ak_f" ] && return 0
    done
    return 1
}

# ak_list_dirs PATH prints the subfolders of PATH as one line of JSON:
#   {"ok":true,"path":"/mnt/us/documents","parent":"/mnt/us","fixed":true,"dirs":[...],"more":false}
# PATH is checked by ak_resolve (return 1, no output if refused). Listed:
# folders only, no hidden ones, no symbolic links, no names with control
# characters; sorted by bytes, at most AK_LIST_MAX (200); "more" is true
# if there were more. "fixed" is true if ak_rename refuses PATH.
ak_list_dirs() {
    ak_resolve "$1" || return 1
    _ak_parent=null
    [ "$_ak_shown" = "$AK_US_ROOT" ] || _ak_parent=$(json_str "${_ak_shown%/*}")
    printf '{"ok":true,"path":%s,"parent":%s,"fixed":%s,"dirs":[' "$(json_str "$_ak_shown")" "$_ak_parent" \
        "$(json_bool ak_is_fixed "$_ak_shown")"
    for _ak_d in "$_ak_real"/*; do
        [ -d "$_ak_d" ] && [ ! -L "$_ak_d" ] || continue
        _ak_n=${_ak_d##*/}
        case "$_ak_n" in *["$_ak_cc"]*) continue ;; esac
        printf '%s\n' "$_ak_n"
    done | LC_ALL=C sort | awk -v max="${AK_LIST_MAX:-200}" '
        { n++
          if (n > max) { more = 1; next }
          gsub(/\\/, "\\\\"); gsub(/"/, "\\\"")
          printf "%s\"%s\"", (n > 1 ? "," : ""), $0 }
        END { printf "],\"more\":%s}\n", (more ? "true" : "false") }'
}

# AK_NAME_MAX: most characters of a folder name (AK.folderPicker counts
# the same). A UTF-8 character has at most 4 bytes, so a name has at most
# 4 * 40 = 160 bytes, well below the 255 of FAT and of the Kindle's FUSE.
AK_NAME_MAX=40

# ak_name_chars TEXT prints the number of UTF-8 characters (bytes that are
# not continuation bytes 80-bf).
ak_name_chars() {
    printf '%s' "$1" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' '
}

# ak_valid_name NAME returns 0 for a name of a new folder: 1 to AK_NAME_MAX
# (40) characters and at most 160 bytes, no control characters, none of
# / \ : * ? " < > | (FAT on /mnt/us), no dot or space at the start or at
# the end (so no ".", ".." or hidden names, and nothing that FAT would cut
# off). UTF-8 letters pass. Returns 1 for a bad name, 2 for a name that is
# too long.
ak_valid_name() {
    [ -n "$1" ] || return 1
    [ "$(ak_name_chars "$1")" -le "$AK_NAME_MAX" ] || return 2
    [ "$(printf '%s' "$1" | wc -c)" -le $((AK_NAME_MAX * 4)) ] || return 2
    case "$1" in
        *["$_ak_cc"]*) return 1 ;;
        */*|*\\*|*:*|*\**|*\?*|*\"*|*\<*|*\>*|*\|*) return 1 ;;
        .*|" "*|*.|*" ") return 1 ;;
    esac
    return 0
}

# ak_mkdir PARENT NAME creates the folder NAME in PARENT (checked by
# ak_resolve) and prints its path as JSON {"ok":true,"path":"..."}.
# Return: 1 bad PARENT, 2 bad NAME, 3 NAME exists, 4 mkdir failed, 6 NAME
# too long. Nothing is overwritten.
ak_mkdir() {
    ak_resolve "$1" || return 1
    ak_valid_name "$2"
    case $? in 0) ;; 2) return 6 ;; *) return 2 ;; esac
    if [ -e "$_ak_real/$2" ] || [ -L "$_ak_real/$2" ]; then return 3; fi
    mkdir "$_ak_real/$2" 2>/dev/null || return 4
    log "folder created: $_ak_shown/$2"
    printf '{"ok":true,"path":%s}\n' "$(json_str "$_ak_shown/$2")"
}

# ak_rename PATH NAME gives the folder PATH (checked by ak_resolve) the
# name NAME in the same parent folder and prints the new path as JSON.
# Return: 1 bad PATH, 2 bad NAME, 3 NAME exists, 4 rename failed,
# 5 PATH is fixed (AK_US_ROOT or one of AK_FIXED_DIRS), 6 NAME too long.
# Nothing is
# overwritten. /mnt/us ignores case, so a change of case only gives 3.
ak_rename() {
    ak_resolve "$1" || return 1
    ak_valid_name "$2"
    case $? in 0) ;; 2) return 6 ;; *) return 2 ;; esac
    ak_is_fixed "$_ak_shown" && return 5
    _ak_from=$_ak_real
    _ak_to=${_ak_real%/*}/$2
    [ "$_ak_from" = "$_ak_to" ] && { printf '{"ok":true,"path":%s}\n' "$(json_str "$_ak_shown")"; return 0; }
    # /mnt/us ignores case: "books" -> "Books" finds the folder itself and
    # is refused (3) like any existing name. A detour over a temporary name
    # failed on the Kindle's FUSE file system (fsp).
    if [ -e "$_ak_to" ] || [ -L "$_ak_to" ]; then return 3; fi
    mv "$_ak_from" "$_ak_to" 2>/dev/null || return 4
    log "folder renamed: $_ak_shown -> ${_ak_shown%/*}/$2"
    printf '{"ok":true,"path":%s}\n' "$(json_str "${_ak_shown%/*}/$2")"
}

# ---------------------------------------------------------------- updates

# Update check and self-update (kit 3): appkit/update.sh.
# shellcheck source=package/appkit/update.sh
. "$AK_KIT_DIR/update.sh"
