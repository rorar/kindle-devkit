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
#   AK_APP_MAX_SECONDS  the app server stops after this time (default 1800)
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
SYSTEM_LOCALE_FILE=$KT_ROOT/var/local/system/locale

WAF_DIR=$KT_ROOT/var/local/mesquite/$AK_WAF_NAME
WAF_DATA_DIR=$KT_ROOT/var/local/mesquite/$AK_WAF_ID
APPREG=$KT_ROOT/var/local/appreg.db
APP_SERVER_PID=$AK_RUN_DIR/app-server.pid
APP_SESSION=$WAF_DIR/session.js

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

# package_version prints the version from manifest.json, e.g. 0.2.0.
package_version() {
    sed -n 's/.*"version": *\[\([0-9]*\), *\([0-9]*\), *\([0-9]*\)\].*/\1.\2.\3/p' "$PKG_DIR/manifest.json" 2>/dev/null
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
catalog_text() {
    sed -n "s/^$2=//p" "$I18N_DIR/$1.txt" 2>/dev/null | head -n 1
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
        _ak_out=""
        while :; do
            case "$_ak_t" in
                *"{$_ak_i}"*)
                    _ak_out=$_ak_out${_ak_t%%"{$_ak_i}"*}$_ak_a
                    _ak_t=${_ak_t#*"{$_ak_i}"} ;;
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
# page: AK_I18N[code][key] = text.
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
        tr -d '\r' <"$_ak_f" | awk '
            BEGIN { printf "{"; n = 0 }
            /^#/ || !/=/ { next }
            { k = $0; sub(/=.*/, "", k); v = $0; sub(/^[^=]*=/, "", v)
              gsub(/\\/, "\\\\", v); gsub(/"/, "\\\"", v)
              printf "%s\"%s\":\"%s\"", (n++ ? "," : ""), k, v }
            END { printf "}" }'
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
# comments stay as they are.
set_setting() {
    valid_setting "$1" "$2" || return 1
    mkdir -p "$AK_DATA_DIR" || return 1
    if [ ! -f "$AK_SETTINGS_FILE" ]; then
        cp "$AK_SETTINGS_DEFAULT" "$AK_SETTINGS_FILE" 2>/dev/null || : >"$AK_SETTINGS_FILE"
    fi
    _ak_tmp=$AK_SETTINGS_FILE.tmp
    if clean_text "$AK_SETTINGS_FILE" | grep -q "^[[:space:]]*$1[[:space:]]*="; then
        clean_text "$AK_SETTINGS_FILE" | sed "s|^[[:space:]]*$1[[:space:]]*=.*|$1=$2|" >"$_ak_tmp"
    else
        { clean_text "$AK_SETTINGS_FILE"; echo "$1=$2"; } >"$_ak_tmp"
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
# braces: package, lang, lang_setting, system_lang.
kit_status_fields() {
    printf '"package":%s,"lang":%s,"lang_setting":%s,"system_lang":%s' \
        "$(json_str "$(package_version)")" "$(json_str "$(lang)")" \
        "$(json_str "$(get lang)")" "$(json_str "$(system_lang)")"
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

# register_waf installs the page and registers the app with the Kindle
# application manager. Both live in /var/local, not in the root file
# system. Kit files come first, so the app can replace any of them.
register_waf() {
    mkdir -p "$WAF_DIR" || return 1
    cp -R "$AK_KIT_DIR"/web/. "$WAF_DIR/" 2>/dev/null || return 1
    cp -R "$AK_WAF_SRC"/. "$WAF_DIR/" 2>/dev/null || return 1
    write_i18n_js >"$WAF_DIR/i18n.js" || return 1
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

stop_app_server() {
    _ak_p=$(cat "$APP_SERVER_PID" 2>/dev/null)
    case "$_ak_p" in ""|*[!0-9]*) ;; *) kill "$_ak_p" 2>/dev/null ;; esac
    rm -f "$APP_SERVER_PID" "$APP_SESSION"
}

# app_open opens the app: page and registry up to date, a new session with a
# random port and token, the HTTP server on 127.0.0.1 and a watcher that
# stops the server when the app leaves the screen. The launch script must
# map its action "app-watch SERVER_PID PORT" to app_watch.
app_open() {
    register_waf || return 1
    stop_app_server
    mkdir -p "$AK_RUN_DIR"
    # Results of jobs from an earlier session would confuse the new one.
    _ak_j=$(cat "$AK_RUN_DIR/job.pid" 2>/dev/null)
    if [ -z "$_ak_j" ] || ! kill -0 "$_ak_j" 2>/dev/null; then
        rm -f "$AK_RUN_DIR/job.pid" "$AK_RUN_DIR/job.name" "$AK_RUN_DIR/job.out"
    fi
    _ak_token=$(random_hex 16)
    _ak_port=$((40000 + 0x$(random_hex 2) % 10000))
    # Test hook: AK_AUTOTEST names elements that the page presses after
    # loading, like a finger (comma list of element ids).
    _ak_auto=${AK_AUTOTEST:-}
    case "$_ak_auto" in *[!A-Za-z0-9,-]*) _ak_auto="" ;; esac
    printf 'var AK_SESSION = {"port": %s, "token": "%s", "autotest": "%s", "lang": "%s"};\n' \
        "$_ak_port" "$_ak_token" "$_ak_auto" "$(lang)" >"$APP_SESSION"
    chmod 644 "$APP_SESSION"

    (
        AK_TOKEN=$_ak_token
        AK_PORT=$_ak_port
        export AK_TOKEN AK_PORT PKG_DIR KT_ROOT AK_API
        if [ -n "${KT_STUBS:-}" ]; then
            exec "$KT_STUBS/tcpsvd" -c 4 -E 127.0.0.1 "$_ak_port" sh "$AK_KIT_DIR/server.sh"
        fi
        exec setsid tcpsvd -c 4 -E 127.0.0.1 "$_ak_port" sh "$AK_KIT_DIR/server.sh"
    ) </dev/null >/dev/null 2>&1 &
    echo $! >"$APP_SERVER_PID"

    sys lipc-set-prop com.lab126.appmgrd stop "app://$AK_WAF_ID" >/dev/null 2>&1
    sleep 1
    sys lipc-set-prop com.lab126.appmgrd start "app://$AK_WAF_ID" >/dev/null 2>&1
    log "app: open on port $_ak_port"

    sys setsid sh "$AK_LAUNCH" app-watch "$(cat "$APP_SERVER_PID")" "$_ak_port" </dev/null >/dev/null 2>&1 &

    # Stay until the app is in front. The scriptlet launcher returns to the
    # home screen as soon as this script ends.
    _ak_n=0
    while [ "$_ak_n" -lt 15 ] && [ "$(active_app)" != "$AK_WAF_ID" ]; do
        sleep 1
        _ak_n=$((_ak_n + 1))
    done
    return 0
}

# app_watch SERVER_PID PORT stops the server of one session when the app
# leaves the screen, and after AK_APP_MAX_SECONDS at the latest. It touches
# only its own session, so a newer session stays alive.
app_watch() {
    _ak_srv=${1:-}
    _ak_port=${2:-}
    _ak_n=0
    while [ "$_ak_n" -lt "${AK_WATCH_WAIT:-20}" ] && [ "$(active_app)" != "$AK_WAF_ID" ]; do
        sleep 1
        _ak_n=$((_ak_n + 1))
    done
    _ak_t=0
    while [ "$_ak_t" -lt "$AK_APP_MAX_SECONDS" ] && [ "$(active_app)" = "$AK_WAF_ID" ]; do
        sleep 2
        _ak_t=$((_ak_t + 2))
        # A newer session replaced this one: leave it alone.
        grep -q "\"port\": $_ak_port," "$APP_SESSION" 2>/dev/null || break
    done
    case "$_ak_srv" in ""|*[!0-9]*) ;; *) kill "$_ak_srv" 2>/dev/null ;; esac
    if grep -q "\"port\": $_ak_port," "$APP_SESSION" 2>/dev/null; then
        rm -f "$APP_SESSION"
        [ "$(cat "$APP_SERVER_PID" 2>/dev/null)" = "$_ak_srv" ] && rm -f "$APP_SERVER_PID"
    fi
    log "app: session on port $_ak_port closed after ${_ak_t}s"
}

# ---------------------------------------------------------------- scriptlets

# install_scriptlets PREFIX copies package/scriptlets/PREFIX*.sh to the
# library folder; remove_scriptlets PREFIX deletes them and their .sdr
# folders.
DOCS_DIR=${DOCS_DIR:-$KT_ROOT/mnt/us/documents}

install_scriptlets() {
    mkdir -p "$DOCS_DIR" || return 1
    for _ak_s in "$PKG_DIR"/scriptlets/"$1"*.sh; do
        [ -f "$_ak_s" ] && cp -f "$_ak_s" "$DOCS_DIR/"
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
