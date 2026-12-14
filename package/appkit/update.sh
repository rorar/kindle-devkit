# shellcheck shell=sh disable=SC2034,SC2153
# (SC2034, SC2153: names of appkit.sh and of the app, set before sourcing.)
# appkit/update.sh - update check and self-update of a kit app (kit 3).
# Sourced by appkit.sh. See "Updates" in docs/appkit.md.
#
# The app names its update source before sourcing appkit.sh:
#   AK_UPDATE_URL        the manifest.v2.json of the app's KPM repository
#                        (empty: no update feature, no settings)
#   AK_SCRIPTLET_PREFIX  prefix of the library entries, e.g. kts- (the badge
#                        goes on PREFIXapp.sh)
# Optional hooks of the app (in its lib.sh):
#   app_update_busy      prints a reason and returns 0 while an action of
#                        the app runs that an update must not interrupt
#   app_update_snapshot  prints key=value lines of the state that must
#                        survive an update (before it starts, old package)
#   app_update_health F  returns 0 if the state is fine after the update
#                        (new package; F is the snapshot file)
#
# The launch script maps one action:  ak-update) shift; ak_update_cmd "$@" ;;
# The app server maps:                update-*) reply_update "$1" ;;
#
# Settings (added to AK_DEFAULTS when AK_UPDATE_URL is set):
#   update_auto   off | check | install   what happens in the background
#   update_check  daily | weekly | monthly how often (off: like update_auto=off)
#   update_url    empty (the app's source) or another manifest.v2.json
#
# State in AK_UPDATE_DIR (USB storage, survives a restart): "state" with
# key=value lines, changes.txt (what is new in the offered version),
# changes.head (its header: the actions after the update, kit 3.1),
# pending (an action after an update that the user still has to do, kit
# 3.1), update.log, backup/ (the .kpkg of the version before the last
# update).
#
# Actions after an update (kit 3.1): changes-VERSION.txt may start with
# header lines, written by tools/build.sh from a marker in CHANGELOG.md:
#   Action: restart-device|restart-app [VERSION]
#   Reason: one line in English
#   Reason-de: the same in another language (two letters)
# and an empty line before the text. An Action line without VERSION is the
# offered version. The action of an update from A to B is the strongest one
# (restart-device, then restart-app) of the versions after A up to B; none
# without a header (older releases) or with an unknown action.

AK_UPDATE_URL=${AK_UPDATE_URL:-}
AK_SCRIPTLET_PREFIX=${AK_SCRIPTLET_PREFIX:-}
AK_UPDATE_DIR=${AK_UPDATE_DIR:-$AK_DATA_DIR/update}
AK_UPDATE_STATE=$AK_UPDATE_DIR/state
AK_UPDATE_LOG=$AK_UPDATE_DIR/update.log
AK_UPDATE_PID=$AK_RUN_DIR/update.pid
AK_UPDATE_PENDING=$AK_UPDATE_DIR/pending
# The launch action that opens the app (a restart of the app runs it).
AK_APP_ACTION=${AK_APP_ACTION:-app}
AK_BADGE_DIR=${AK_BADGE_DIR:-$PKG_DIR/scriptlets/badges}
AK_KPM=${AK_KPM:-$KT_ROOT/var/local/kmc/bin/kpm}
AK_KPM_DB=${AK_KPM_DB:-$KT_ROOT/mnt/us/kmc/kpm/kpm.db}
# Battery level below which an automatic install waits for the charger.
AK_UPDATE_BATTERY=${AK_UPDATE_BATTERY:-20}
if [ -n "$AK_UPDATE_URL" ]; then
    case " $AK_DEFAULTS " in
        *" update_auto="*) ;;
        *) AK_DEFAULTS="$AK_DEFAULTS update_auto=check update_check=weekly update_url=" ;;
    esac
fi

ak_update_enabled() { [ -n "$AK_UPDATE_URL" ]; }

# ak_update_valid NAME VALUE: the kit's check of the three update settings
# (valid_setting calls it). 2: NAME is not an update setting.
ak_update_valid() {
    case "$1" in
        update_auto) case "$2" in off|check|install) return 0 ;; esac; return 1 ;;
        update_check) case "$2" in off|daily|weekly|monthly) return 0 ;; esac; return 1 ;;
        update_url)
            # empty, https://… or file:///…, no spaces or shell characters
            case "$2" in
                "") return 0 ;;
                *[!A-Za-z0-9._~:/?\&=%+-]*) return 1 ;;
                https://?*/manifest.v2.json|file:///?*/manifest.v2.json) return 0 ;;
            esac
            return 1 ;;
    esac
    return 2
}

# ak_update_url prints the manifest URL in use.
ak_update_url() {
    _au_u=$(get update_url)
    [ -n "$_au_u" ] || _au_u=$AK_UPDATE_URL
    printf '%s\n' "$_au_u"
}

# ---------------------------------------------------------------- state

# ak_upd_get KEY prints one value of the state file.
ak_upd_get() {
    sed -n "s/^$1=//p" "$AK_UPDATE_STATE" 2>/dev/null | tail -n 1
}

# ak_upd_set KEY VALUE [KEY VALUE ...] writes values into the state file
# (one write, other keys stay). Values are single lines.
ak_upd_set() {
    mkdir -p "$AK_UPDATE_DIR" 2>/dev/null || return 1
    _au_new=$AK_UPDATE_STATE.$$
    cp "$AK_UPDATE_STATE" "$_au_new" 2>/dev/null || : >"$_au_new"
    while [ "$#" -ge 2 ]; do
        _au_v=$(printf '%s' "$2" | tr -d '\r\n')
        grep -v "^$1=" "$_au_new" >"$_au_new.x" 2>/dev/null
        printf '%s=%s\n' "$1" "$_au_v" >>"$_au_new.x"
        mv -f "$_au_new.x" "$_au_new"
        shift 2
    done
    mv -f "$_au_new" "$AK_UPDATE_STATE"
}

# ak_update_log TEXT: one line in the update log (USB storage) and the app log.
ak_update_log() {
    mkdir -p "$AK_UPDATE_DIR" 2>/dev/null
    if [ -f "$AK_UPDATE_LOG" ] && [ "$(wc -c <"$AK_UPDATE_LOG" | tr -d ' ')" -gt 32768 ]; then
        tail -n 100 "$AK_UPDATE_LOG" >"$AK_UPDATE_LOG.x" && mv -f "$AK_UPDATE_LOG.x" "$AK_UPDATE_LOG"
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >>"$AK_UPDATE_LOG" 2>/dev/null
    log "update: $1"
}

# ak_version_gt A B: 0 if version A (a.b.c) is newer than B.
ak_version_gt() {
    [ "$1" != "$2" ] || return 1
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" = "$1" ]
}

ak_valid_version() {
    case "$1" in [0-9]*.[0-9]*.[0-9]*) ;; *) return 1 ;; esac
    case "$1" in *[!0-9.]*|*..*|*.*.*.*) return 1 ;; esac
    return 0
}

# ak_update_busy: 0 while an updater runs (its PID file and process).
ak_update_busy() {
    _au_p=$(cat "$AK_UPDATE_PID" 2>/dev/null)
    case "$_au_p" in ""|*[!0-9]*) return 1 ;; esac
    kill -0 "$_au_p" 2>/dev/null
}

# ---------------------------------------------------------------- conditions

# ak_wifi_up: 0 if wifid reports a connection.
ak_wifi_up() {
    [ "$(sys lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = CONNECTED ]
}

# ak_battery_ok: 0 if the battery has AK_UPDATE_BATTERY % or more, or the
# charger is connected. Unknown counts as fine (no powerd property).
ak_battery_ok() {
    [ "$(sys lipc-get-prop com.lab126.powerd isCharging 2>/dev/null)" = 1 ] && return 0
    _au_b=$(sys lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
    case "$_au_b" in ""|*[!0-9]*) return 0 ;; esac
    [ "$_au_b" -ge "$AK_UPDATE_BATTERY" ]
}

# ak_system_busy: 0 during a shutdown or restart (upstart's shutdown job
# writes /tmp/shutdown_in_progress) or while the firmware updates.
ak_system_busy() {
    [ -e "$KT_ROOT/tmp/shutdown_in_progress" ] && return 0
    case "$(sys initctl status ota-update 2>/dev/null)" in *start/*) return 0 ;; esac
    case "$(sys initctl status otaupd 2>/dev/null)" in *start/*) return 0 ;; esac
    return 1
}

# ak_update_needs_wifi: 1 for a file:// source (USB storage, tests).
ak_update_needs_wifi() {
    case "$(ak_update_url)" in file://*) return 1 ;; esac
    return 0
}

# ak_update_guard MODE prints why an update cannot start now and returns
# 1, or returns 0. MODE auto (in the background) also needs the battery
# and an app that is not in front; manual (a tap in the app) does not.
ak_update_guard() {
    if ak_update_busy; then echo running; return 1; fi
    if [ ! -x "$AK_KPM" ]; then echo kpm; return 1; fi
    if ak_system_busy; then echo system; return 1; fi
    if ak_update_needs_wifi && ! ak_wifi_up; then echo wifi; return 1; fi
    if [ -f "$AK_RUN_DIR/job.pid" ] && kill -0 "$(cat "$AK_RUN_DIR/job.pid" 2>/dev/null)" 2>/dev/null; then
        echo busy; return 1
    fi
    if command -v app_update_busy >/dev/null 2>&1 && _au_why=$(app_update_busy); then
        log "update: app busy: $_au_why"
        echo busy; return 1
    fi
    [ "$1" = auto ] || return 0
    if ! ak_battery_ok; then echo battery; return 1; fi
    if [ "$(active_app)" = "$AK_WAF_ID" ]; then echo front; return 1; fi
    return 0
}

# ---------------------------------------------------------------- check

# ak_fetch URL FILE downloads URL (https://, or file:/// copies a file).
ak_fetch() {
    case "$1" in
        file:///*) cp "${1#file://}" "$2" 2>/dev/null; return ;;
    esac
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 1 --connect-timeout 20 --max-time 120 -o "$2" "$1"
    else
        wget -q -T 60 -O "$2" "$1"
    fi
}

# ak_repo_versions FILE ID prints the versions (a.b.c) of package ID in a
# KPM repository manifest (format 2), one per line.
ak_repo_versions() {
    tr '\r\n\t' '   ' <"$1" 2>/dev/null | awk -v k="\"$2\"" 'BEGIN { RS = "\001" } {
        s = $0
        while ((p = index(s, k)) > 0) {
            s = substr(s, p + length(k))
            if (s ~ /^ *: *\{/) { found = 1; break }
        }
        if (!found) exit 1
        a = index(s, "\"artifacts\""); if (!a) exit 1
        s = substr(s, a); b = index(s, "["); if (!b) exit 1
        s = substr(s, b); d = 0
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (c == "[") d++
            else if (c == "]") { d--; if (d == 0) { s = substr(s, 1, i); break } }
        }
        while (match(s, /"version" *: *\[ *[0-9]+ *, *[0-9]+ *, *[0-9]+ *\]/)) {
            v = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
            sub(/^[^[]*\[/, "", v); sub(/\].*$/, "", v); gsub(/ /, "", v); gsub(/,/, ".", v)
            print v
        }
    }'
}

# ak_repo_id FILE prints the id of a KPM repository manifest (the first
# "id" of the file: the repository's own, written before "packages").
ak_repo_id() {
    tr '\r\n\t' '   ' <"$1" 2>/dev/null | awk 'BEGIN { RS = "\001" } {
        if (match($0, /"id" *: *"[A-Za-z0-9._-]+"/)) {
            v = substr($0, RSTART, RLENGTH); sub(/^"id" *: *"/, "", v); sub(/"$/, "", v); print v
        } }'
}

# ak_update_interval prints the seconds between automatic checks, or
# nothing if the app does not check in the background.
ak_update_interval() {
    [ "$(get update_auto)" = off ] && return 0
    case "$(get update_check)" in
        daily) echo 86400 ;;
        weekly) echo 604800 ;;
        monthly) echo 2592000 ;;
    esac
}

# ak_update_due: 0 if an automatic check is due. A failed check (no
# answer) is tried again after an hour.
ak_update_due() {
    _au_i=$(ak_update_interval)
    [ -n "$_au_i" ] || return 1
    _au_now=$(date +%s)
    _au_c=$(ak_upd_get checked); case "$_au_c" in ""|*[!0-9]*) _au_c=0 ;; esac
    _au_t=$(ak_upd_get tried); case "$_au_t" in ""|*[!0-9]*) _au_t=0 ;; esac
    [ $((_au_now - _au_c)) -ge "$_au_i" ] && [ $((_au_now - _au_t)) -ge 3600 ]
}

# ak_update_check_failed CODE records a check that did not work (kit
# 3.2: check_error and check_failed, its time; App updates says so with
# the reason) and prints CODE. A successful check clears check_error.
ak_update_check_failed() {
    ak_upd_set check_error "$1" check_failed "$(date +%s)"
    echo "$1"
}

# ak_update_check [force|open]: reads the update source and records the
# newest version. Without an argument (the background step) only when due
# and with Wi-Fi (a file:// source needs none); "force" ("Check now") and
# "open" (kit 3.3: App updates was opened) also when not due. Prints a
# result word: available, latest, wifi, fetch, source, notdue, busy. 0 on
# a successful check. A check that was tried and did not work is recorded
# (ak_update_check_failed): no answer (fetch), no version of the app in
# the answer (source), and no Wi-Fi for "Check now" (force; the
# background step and "open" without Wi-Fi did not try anything). A check
# never installs. "checked" is the time the answer was read (kit 3.3; it
# was the start of the check).
ak_update_check() {
    ak_update_enabled || { echo off; return 1; }
    case "${1:-}" in
        force|open) ;;
        *) ak_update_due || { echo notdue; return 1; } ;;
    esac
    if ak_update_busy; then echo busy; return 1; fi
    if ak_update_needs_wifi && ! ak_wifi_up; then
        if [ "${1:-}" = force ]; then ak_update_check_failed wifi; else echo wifi; fi
        return 1
    fi
    mkdir -p "$AK_UPDATE_DIR" "$AK_RUN_DIR" 2>/dev/null
    _au_lock=$AK_RUN_DIR/update-check.lock
    if ! mkdir "$_au_lock" 2>/dev/null; then
        # a check that ended without cleaning up (killed) leaves the lock
        if [ -n "$(find "$_au_lock" -prune -mmin +5 2>/dev/null)" ]; then
            rm -rf "$_au_lock"; mkdir "$_au_lock" 2>/dev/null || { echo busy; return 1; }
        elif [ "${1:-}" = force ] || [ "${1:-}" = open ]; then
            # "Check now" while a background check runs: its answer counts.
            _au_w=0
            while [ -d "$_au_lock" ] && [ "$_au_w" -lt 180 ]; do sleep 1; _au_w=$((_au_w + 1)); done
            case "$(ak_upd_get state)" in
                available|running) echo available; return 0 ;;
            esac
            [ -d "$_au_lock" ] && { echo busy; return 1; }
            echo latest; return 0
        else
            echo busy; return 1
        fi
    fi
    _au_now=$(date +%s)
    ak_upd_set tried "$_au_now"
    _au_url=$(ak_update_url)
    _au_m=$AK_RUN_DIR/update-manifest.json
    rm -f "$_au_m"
    if ! run_limited 150 ak_fetch "$_au_url" "$_au_m" || [ ! -s "$_au_m" ]; then
        rmdir "$_au_lock"
        ak_update_log "check: no answer from $_au_url"
        ak_update_check_failed fetch; return 1
    fi
    _au_latest=$(ak_repo_versions "$_au_m" "$AK_APP" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
    if ! ak_valid_version "$_au_latest"; then
        rmdir "$_au_lock"
        ak_update_log "check: no version of $AK_APP in $_au_url"
        ak_update_check_failed source; return 1
    fi
    cp -f "$_au_m" "$AK_UPDATE_DIR/manifest.json" 2>/dev/null
    _au_now=$(date +%s)
    _au_cur=$(package_version)
    _au_state=$(ak_upd_get state)
    ak_upd_set checked "$_au_now" latest "$_au_latest" check_error ""
    if ak_version_gt "$_au_latest" "$_au_cur"; then
        if [ "$(ak_upd_get version)" != "$_au_latest" ] || [ ! -s "$AK_UPDATE_DIR/changes.txt" ]; then
            # What is new: changes-VERSION.txt next to the manifest (optional).
            _au_c=$AK_RUN_DIR/update-changes.txt
            rm -f "$_au_c"
            if run_limited 60 ak_fetch "${_au_url%/*}/changes-$_au_latest.txt" "$_au_c" && [ -s "$_au_c" ]; then
                head -c 4096 "$_au_c" | tr -d '\000-\010\013-\037' | ak_changes_split "$AK_UPDATE_DIR/changes.head" "$AK_UPDATE_DIR/changes.txt"
            else
                rm -f "$AK_UPDATE_DIR/changes.txt" "$AK_UPDATE_DIR/changes.head"
            fi
            rm -f "$_au_c"
        fi
        case "$_au_state" in
            running) ;;
            failed) [ "$(ak_upd_get version)" = "$_au_latest" ] || ak_upd_set state available version "$_au_latest" from "$_au_cur" error "" time "$_au_now" ;;
            *) ak_upd_set state available version "$_au_latest" from "$_au_cur" error "" time "$_au_now" ;;
        esac
        [ "$_au_state" = available ] && [ "$(ak_upd_get version)" = "$_au_latest" ] ||
            ak_update_log "check: $_au_latest is available (installed: $_au_cur)"
        rmdir "$_au_lock"
        ak_update_badge
        echo available
        return 0
    fi
    case "$_au_state" in
        available|failed) ak_upd_set state none version "" error "" time "$_au_now"; rm -f "$AK_UPDATE_DIR/changes.txt" "$AK_UPDATE_DIR/changes.head" ;;
    esac
    rmdir "$_au_lock"
    ak_update_badge
    echo latest
    return 0
}

# ---------------------------------------------------------------- actions after an update (kit 3.1)

# ak_changes_split HEAD BODY: what is new (stdin) into its header lines
# (HEAD, maybe empty) and the text (BODY). The header is the lines at the
# top that start with "Action: " or "Reason: " / "Reason-xx: ", and the
# empty line after them.
ak_changes_split() {
    : >"$1.new"
    awk -v hf="$1.new" -v bf="$2.new" '
        st == 0 && /^(Action|Reason|Reason-[a-z][a-z]): / { print > hf; got = 1; next }
        st == 0 && got && /^[ \t]*$/ { st = 1; next }
        { st = 1; print > bf }
        END { if (!st) printf "" > bf }'
    mv -f "$1.new" "$1"
    mv -f "$2.new" "$2"
    [ -s "$1" ] || rm -f "$1"
}

# ak_update_header prints the header of what is new: changes.head, or the
# header lines at the top of a changes.txt that a kit before 3.1 kept whole.
ak_update_header() {
    if [ -f "$AK_UPDATE_DIR/changes.head" ]; then
        cat "$AK_UPDATE_DIR/changes.head"
        return 0
    fi
    awk '/^(Action|Reason|Reason-[a-z][a-z]): / { print; next } { exit }' "$AK_UPDATE_DIR/changes.txt" 2>/dev/null
}

# ak_update_changes prints the text of what is new, without a header.
ak_update_changes() {
    if [ -f "$AK_UPDATE_DIR/changes.head" ]; then
        cat "$AK_UPDATE_DIR/changes.txt" 2>/dev/null
        return 0
    fi
    awk 'st == 0 && /^(Action|Reason|Reason-[a-z][a-z]): / { got = 1; next }
         st == 0 && got && /^[ \t]*$/ { st = 1; next }
         { st = 1; print }' "$AK_UPDATE_DIR/changes.txt" 2>/dev/null
}

# ak_action_rank ACTION: 2 restart-device, 1 restart-app, 0 anything else.
ak_action_rank() {
    case "$1" in
        restart-device) echo 2 ;;
        restart-app) echo 1 ;;
        *) echo 0 ;;
    esac
}

# ak_update_action FROM TO reads header lines (stdin) and prints the action
# of an update from FROM to TO as key=value lines: action, version (of the
# Action line), reason, reason_xx. Nothing for none. The strongest action
# of the versions after FROM up to TO counts; of two equal ones the first
# (tools/build.sh writes the newest first). Unknown actions count as none.
ak_update_action() {
    awk -v from="$1" -v to="$2" '
        function vcmp(a, b,   x, y, i) {
            split(a, x, "."); split(b, y, ".")
            for (i = 1; i <= 3; i++) {
                if (x[i] + 0 > y[i] + 0) return 1
                if (x[i] + 0 < y[i] + 0) return -1
            }
            return 0
        }
        function rank(a) { return a == "restart-device" ? 2 : (a == "restart-app" ? 1 : 0) }
        /^Action: / {
            cur = 0
            n = split(substr($0, 9), f, " ")
            v = n > 1 ? f[2] : to
            if (v !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) next
            if (vcmp(v, from) > 0 && vcmp(v, to) <= 0 && rank(f[1]) > best) {
                best = rank(f[1]); act = f[1]; ver = v; rs = ""; cur = 1
            }
            next
        }
        /^Reason(-[a-z][a-z])?: / {
            if (!cur) next
            k = $0; sub(/:.*/, "", k); k = tolower(k); sub(/-/, "_", k)
            t = $0; sub(/^[^:]*: */, "", t)
            rs = rs k "=" t "\n"
        }
        END { if (best) printf "action=%s\nversion=%s\n%s", act, ver, rs }'
}

# ak_update_offer prints the action of the offered version (from the
# installed one), as ak_update_action.
ak_update_offer() {
    ak_update_header | ak_update_action "$(package_version)" "$(ak_upd_get version)"
}

# ak_boot_id prints what tells this run of the Kindle from the next one:
# the kernel's boot_id, else the boot time of /proc/stat.
ak_boot_id() {
    _au_bi=$(cat "$KT_ROOT/proc/sys/kernel/random/boot_id" 2>/dev/null)
    [ -n "$_au_bi" ] || _au_bi=$(sed -n 's/^btime /btime-/p' "$KT_ROOT/proc/stat" 2>/dev/null)
    printf '%s\n' "$_au_bi"
}

# ak_pend_get KEY prints one value of the pending action (file "pending":
# action, version, boot, time, reason, reason_xx).
ak_pend_get() {
    sed -n "s/^$1=//p" "$AK_UPDATE_PENDING" 2>/dev/null | head -n 1
}

# ak_update_pending prints the action the user still has to do after an
# update (restart-device, restart-app), or nothing. A restart of the Kindle
# since the update (another boot id) has done both.
ak_update_pending() {
    [ -f "$AK_UPDATE_PENDING" ] || return 0
    _au_pa=$(ak_pend_get action)
    case "$_au_pa" in
        restart-device|restart-app)
            _au_bi=$(ak_boot_id)
            if [ -n "$_au_bi" ] && [ "$_au_bi" != "$(ak_pend_get boot)" ]; then
                ak_update_pending_done "the Kindle was restarted"
                return 0
            fi
            echo "$_au_pa" ;;
        *) rm -f "$AK_UPDATE_PENDING" ;;
    esac
}

# ak_update_pending_done WHY: the pending action is done.
ak_update_pending_done() {
    [ -f "$AK_UPDATE_PENDING" ] || return 0
    ak_update_log "$(ak_pend_get action) after the update to $(ak_pend_get version) is done: $1"
    rm -f "$AK_UPDATE_PENDING"
}

# ak_update_settle: once per finished update (state updated, key "acted"),
# the action of the update becomes pending, with the boot id of now. A
# weaker action does not replace a stronger one that is still pending.
# ak_update_badge calls it, so the updater of any kit 3 version (it runs
# "ak-update badge" of the new package at its end) records it.
ak_update_settle() {
    [ "$(ak_upd_get state)" = updated ] || return 0
    _au_sv=$(ak_upd_get version)
    [ -n "$_au_sv" ] && [ "$(ak_upd_get acted)" != "$_au_sv" ] || return 0
    ak_upd_set acted "$_au_sv"
    _au_sa=$(ak_update_header | ak_update_action "$(ak_upd_get from)" "$_au_sv")
    _au_act=$(printf '%s\n' "$_au_sa" | sed -n 's/^action=//p')
    [ -n "$_au_act" ] || return 0
    [ "$(ak_action_rank "$_au_act")" -ge "$(ak_action_rank "$(ak_update_pending)")" ] || return 0
    {
        printf '%s\n' "$_au_sa" | grep -v '^version='
        echo "version=$_au_sv"
        echo "boot=$(ak_boot_id)"
        echo "time=$(date +%s)"
    } >"$AK_UPDATE_PENDING.new" && mv -f "$AK_UPDATE_PENDING.new" "$AK_UPDATE_PENDING"
    ak_update_log "after the update to $_au_sv: $_au_act (the tile shows attention until it is done)"
}

# ak_update_opened: app_open calls it. Opening the app starts it anew, so
# a pending restart-app is done.
ak_update_opened() {
    ak_update_enabled || return 0
    [ -f "$AK_UPDATE_PENDING" ] || return 0
    [ "$(ak_update_pending)" = restart-app ] && ak_update_pending_done "the app was opened again"
    [ -f "$AK_UPDATE_PENDING" ] || ak_update_badge
}

# ak_update_act does the pending action (the button of the page): a restart
# of the Kindle (the app's hook app_device_restart, else ak_device_restart)
# or of the app (closed and opened again, AK_APP_ACTION). Prints a reason
# and returns 1 if it cannot now (system), 3 if nothing is pending.
ak_update_act() {
    case "$(ak_update_pending)" in
        restart-device)
            if ak_system_busy; then echo system; return 1; fi
            ak_update_log "restart of the Kindle, asked in the app"
            if command -v app_device_restart >/dev/null 2>&1; then
                app_device_restart >/dev/null 2>&1 || { echo failed; return 1; }
            else
                ak_spawn sh "$AK_LAUNCH" ak-update reboot-run
            fi ;;
        restart-app)
            ak_update_log "restart of the app, asked in the app"
            ak_spawn sh "$AK_LAUNCH" ak-update app-restart-run ;;
        *) echo none; return 3 ;;
    esac
    echo started
    return 0
}

# ak_update_reboot_run: the restart of the Kindle (detached): after
# AK_REBOOT_DELAY seconds (3, so the page gets its answer) the powerd
# property deviceRestart, as the Kindle's own update job does; powerd runs
# "reboot" through upstart's shutdown job. If no shutdown has begun after
# AK_REBOOT_WAIT seconds (30), plain "reboot".
ak_update_reboot_run() {
    sleep "${AK_REBOOT_DELAY:-3}"
    log "update: restarting the Kindle (powerd deviceRestart)"
    sync
    sys lipc-set-prop com.lab126.powerd deviceRestart 1 >/dev/null 2>&1
    _au_n=0
    while [ "$_au_n" -lt "${AK_REBOOT_WAIT:-30}" ]; do
        [ -e "$KT_ROOT/tmp/shutdown_in_progress" ] && return 0
        sleep 1
        _au_n=$((_au_n + 1))
    done
    log "update: no shutdown after deviceRestart; reboot"
    sys reboot
}

# ak_update_app_restart_run: the restart of the app (detached): after 2 s
# (the page gets its answer) the app opens as from the library, without
# keeping the running page (a new session), so app_open stops the old
# instance first.
ak_update_app_restart_run() {
    sleep "${AK_REBOOT_DELAY:-2}"
    rm -f "$APP_LAST"
    sh "$AK_LAUNCH" "$AK_APP_ACTION"
}

# ---------------------------------------------------------------- badge

# ak_badge STATE sets the library tile of the app (AK_SCRIPTLET_PREFIX +
# app.sh in documents/) to STATE: none (the tile of the package),
# available, running, failed, updated or attention (kit 3.1: an action
# after an update is pending) (scriptlets/badges/STATE.icon,
# one "# Icon:" line made by make-icon.py --status). The library reads the
# icon again when the file changes and is scanned again.
ak_badge() {
    [ -n "$AK_SCRIPTLET_PREFIX" ] || return 0
    _au_doc=$DOCS_DIR/${AK_SCRIPTLET_PREFIX}app.sh
    [ -f "$_au_doc" ] || return 0
    if [ "$1" = none ]; then
        _au_line=$(grep '^# Icon:' "$PKG_DIR/scriptlets/${AK_SCRIPTLET_PREFIX}app.sh" 2>/dev/null)
    else
        _au_line=$(grep '^# Icon:' "${AK_BADGE_DIR:-$PKG_DIR/scriptlets/badges}/$1.icon" 2>/dev/null)
    fi
    [ -n "$_au_line" ] || return 1
    [ "$(grep '^# Icon:' "$_au_doc")" = "$_au_line" ] && return 0
    if ! AK_ICON_LINE=$_au_line awk '/^# Icon:/ { print ENVIRON["AK_ICON_LINE"]; next } { print }' "$_au_doc" >"$_au_doc.new" ||
        ! mv -f "$_au_doc.new" "$_au_doc"; then
        rm -f "$_au_doc.new"
        return 1
    fi
    log "update: library tile $1"
    rescan_library
}

# ak_update_badge sets the tile from the state file: running while an
# updater runs, then attention while an action after an update is pending
# (kit 3.1; a package without attention.icon shows failed), then the state.
ak_update_badge() {
    ak_update_enabled || return 0
    ak_update_settle
    if ak_update_busy; then ak_badge running; return; fi
    if [ -n "$(ak_update_pending)" ]; then ak_badge attention || ak_badge failed; return; fi
    case "$(ak_upd_get state)" in
        available) ak_badge available ;;
        failed) ak_badge failed ;;
        updated) if [ -n "$(ak_upd_get seen)" ]; then ak_badge none; else ak_badge updated; fi ;;
        running) ak_badge failed ;;
        *) ak_badge none ;;
    esac
}

# ---------------------------------------------------------------- install

# ak_update_backup prints the path of a .kpkg of the installed package,
# made from the package folder (the files KPM unpacked, without "./" in
# the member names, which KPM 0.2.2 needs). One backup is kept.
ak_update_backup() {
    _au_v=$(package_version)
    _au_b=$AK_UPDATE_DIR/backup/${AK_APP}_$_au_v.kpkg
    mkdir -p "$AK_UPDATE_DIR/backup" || return 1
    if ! ( cd "$PKG_DIR" && tar -czf "$_au_b.new" -- * ) 2>/dev/null || [ ! -s "$_au_b.new" ]; then
        rm -f "$_au_b.new"
        return 1
    fi
    for _au_f in "$AK_UPDATE_DIR"/backup/*.kpkg; do
        [ "$_au_f" = "$_au_b" ] || rm -f "$_au_f"
    done
    mv -f "$_au_b.new" "$_au_b" || return 1
    echo "$_au_b"
}

# ak_update_start MODE (auto or manual) starts the update to the version
# in the state file: backup, snapshot, then the updater in the background
# (a copy in AK_RUN_DIR, because KPM replaces the package folder). Prints
# a reason and returns 1 if it cannot start now (see ak_update_guard), 3
# if there is nothing to install.
ak_update_start() {
    ak_update_enabled || { echo off; return 1; }
    _au_to=$(ak_upd_get version)
    _au_cur=$(package_version)
    case "$(ak_upd_get state)" in available|failed) ;; *) echo none; return 3 ;; esac
    if ! ak_valid_version "$_au_to" || ! ak_version_gt "$_au_to" "$_au_cur"; then echo none; return 3; fi
    _au_why=$(ak_update_guard "$1") || { echo "$_au_why"; return 1; }
    mkdir -p "$AK_RUN_DIR/updater" || { echo failed; return 1; }
    if ! _au_bk=$(ak_update_backup); then
        ak_update_log "no backup of $_au_cur could be made; update not started"
        echo backup; return 1
    fi
    if command -v app_update_snapshot >/dev/null 2>&1; then
        app_update_snapshot >"$AK_RUN_DIR/update.before" 2>/dev/null
    else
        : >"$AK_RUN_DIR/update.before"
    fi
    cp -f "$AK_KIT_DIR/updater.sh" "$AK_RUN_DIR/updater/updater.sh" || { echo failed; return 1; }
    rm -rf "$AK_RUN_DIR/updater/badges"
    cp -R "$AK_BADGE_DIR" "$AK_RUN_DIR/updater/badges" 2>/dev/null
    grep '^# Icon:' "$PKG_DIR/scriptlets/${AK_SCRIPTLET_PREFIX}app.sh" >"$AK_RUN_DIR/updater/badges/none.icon" 2>/dev/null
    ak_upd_set state running version "$_au_to" from "$_au_cur" error "" time "$(date +%s)" mode "$1" seen ""
    ak_update_log "start ($1): $_au_cur -> $_au_to, backup $_au_bk"
    : >"$AK_UPDATE_PID"
    ak_badge running
    # The updater gets its values from the environment. A subshell exports
    # them: busybox ash 1.28 does not pass "NAME=value func" on to the
    # programs a function starts.
    (
        U_APP=$AK_APP U_PKG=$PKG_DIR U_DIR=$AK_UPDATE_DIR U_RUN=$AK_RUN_DIR U_LOG=$AK_LOG
        U_URL=$(ak_update_url) U_TO=$_au_to U_FROM=$_au_cur U_BACKUP=$_au_bk U_KPM=$AK_KPM
        U_KPM_DB=$AK_KPM_DB U_DOC=$DOCS_DIR/${AK_SCRIPTLET_PREFIX}app.sh U_PREFIX=$AK_SCRIPTLET_PREFIX
        export U_APP U_PKG U_DIR U_RUN U_LOG U_URL U_TO U_FROM U_BACKUP U_KPM U_KPM_DB U_DOC U_PREFIX
        ak_spawn sh "$AK_RUN_DIR/updater/updater.sh"
        echo "$!" >"$AK_UPDATE_PID"
    )
    echo started
    return 0
}

# ak_update_auto: the background step of update_auto: check when due,
# then install if update_auto=install and nothing speaks against it. A
# version whose automatic install failed is not tried again on its own.
ak_update_auto() {
    ak_update_enabled || return 0
    [ "$(get update_auto)" = off ] && return 0
    ak_update_check >/dev/null
    [ "$(get update_auto)" = install ] || return 0
    [ "$(ak_upd_get state)" = available ] || return 0
    _au_v=$(ak_upd_get version)
    [ "$(ak_upd_get failed_auto)" = "$_au_v" ] && return 0
    _au_r=$(ak_update_start auto)
    case $? in
        0) ;;
        *) [ "$(ak_upd_get waiting)" = "$_au_r" ] || { ak_upd_set waiting "$_au_r"; log "update: automatic install of $_au_v waits ($_au_r)"; } ;;
    esac
}

# ak_update_tick: a cheap look whether the background step is due. Apps
# call it where they run anyway (app_open, connect, watchers, boot).
ak_update_tick() {
    ak_update_enabled || return 0
    # A pending action that is done (the Kindle restarted): the tile.
    if [ -f "$AK_UPDATE_PENDING" ] && [ -z "$(ak_update_pending)" ]; then ak_update_badge; fi
    ak_update_busy && return 0
    [ "$(get update_auto)" = off ] && return 0
    _au_now=$(date +%s)
    # "updated" shows on the tile for a day at most.
    if [ "$(ak_upd_get state)" = updated ]; then
        _au_t=$(ak_upd_get time); case "$_au_t" in ""|*[!0-9]*) _au_t=0 ;; esac
        if [ $((_au_now - _au_t)) -ge 86400 ]; then
            ak_upd_set state none; ak_update_badge
        fi
    fi
    _au_go=false
    ak_update_due && _au_go=true
    if [ "$_au_go" = false ] && [ "$(get update_auto)" = install ] && [ "$(ak_upd_get state)" = available ]; then
        _au_t=$(ak_upd_get autotry); case "$_au_t" in ""|*[!0-9]*) _au_t=0 ;; esac
        [ $((_au_now - _au_t)) -ge 600 ] && [ "$(ak_upd_get failed_auto)" != "$(ak_upd_get version)" ] && _au_go=true
    fi
    [ "$_au_go" = true ] || return 0
    ak_upd_set autotry "$_au_now"
    ak_spawn sh "$AK_LAUNCH" ak-update auto
}

# ak_update_seen: the app was opened; the tile no longer says "updated".
ak_update_seen() {
    ak_update_enabled || return 0
    [ "$(ak_upd_get state)" = updated ] || return 0
    [ -n "$(ak_upd_get seen)" ] && return 0
    ak_upd_set seen 1
    ak_update_badge
}

# ak_update_after_install: install.sh calls it after install_scriptlets.
# A self-update that runs keeps its "running" tile; an update installed by
# hand (KPM) answers an offered version; an updater that died counts as
# failed. Then the tile follows the state.
ak_update_after_install() {
    ak_update_enabled || return 0
    if ! ak_update_busy; then
        _au_s=$(ak_upd_get state)
        _au_v=$(ak_upd_get version)
        _au_cur=$(package_version)
        case "$_au_s" in
            available|failed)
                ak_version_gt "$_au_v" "$_au_cur" || { ak_upd_set state none version "" error ""; rm -f "$AK_UPDATE_DIR/changes.txt" "$AK_UPDATE_DIR/changes.head"; } ;;
            running)
                ak_upd_set state failed error interrupted time "$(date +%s)"
                ak_update_log "the update to $_au_v was interrupted; $_au_cur is installed" ;;
        esac
    fi
    ak_update_badge
}

# ak_update_dismiss: "OK" on the note of a finished or failed update.
ak_update_dismiss() {
    case "$(ak_upd_get state)" in
        updated) ak_upd_set state none version "" error "" seen "" ;;
        failed)
            # The failed version stays offered when it is still the newest.
            if ak_version_gt "$(ak_upd_get version)" "$(package_version)"; then
                ak_upd_set state available error ""
            else
                ak_upd_set state none version "" error ""
            fi ;;
        *) return 0 ;;
    esac
    ak_update_badge
}

# ---------------------------------------------------------------- health

# ak_update_status_ok VERSION: the app server of the installed package
# answers /api/status with ok and VERSION (one request through
# appkit/server.sh, without tcpsvd and without the page).
ak_update_status_ok() {
    _au_tok=$(random_hex 8)
    _au_req=$AK_RUN_DIR/health.req
    printf 'GET /api/status?t=%s HTTP/1.0\r\nHost: 127.0.0.1:1\r\n\r\n' "$_au_tok" >"$_au_req"
    AK_TOKEN=$_au_tok
    AK_PORT=1
    _au_out=$(run_limited 90 _ak_health_request "$_au_req" 2>/dev/null)
    rm -f "$_au_req"
    case "$_au_out" in "HTTP/1.0 200 "*) ;; *) return 1 ;; esac
    case "$_au_out" in *'"ok":true'*) ;; *) return 1 ;; esac
    case "$_au_out" in *"\"package\":\"$1\""*) return 0 ;; esac
    return 1
}

_ak_health_request() {
    (
        export AK_TOKEN AK_PORT PKG_DIR AK_API KT_ROOT
        [ -n "${KT_STUBS:-}" ] && export KT_STUBS
        exec sh "$AK_KIT_DIR/server.sh" <"$1"
    )
}

# ak_update_health VERSION SNAPSHOT: 0 if the package is VERSION, its app
# server answers, and the app's own check (app_update_health) passes.
ak_update_health() {
    if [ "$(package_version)" != "$1" ]; then log "health: package is $(package_version), not $1"; return 1; fi
    if ! ak_update_status_ok "$1"; then log "health: the app server does not answer"; return 1; fi
    if command -v app_update_health >/dev/null 2>&1; then
        app_update_health "$2" || { log "health: the app's check failed"; return 1; }
    fi
    return 0
}

# ---------------------------------------------------------------- page

# ak_update_fields prints the JSON field "update" for the status of the
# page (kit_status_fields adds it).
ak_update_fields() {
    if ! ak_update_enabled; then printf '"update":{"enabled":false}'; return; fi
    _au_s=$(ak_upd_get state)
    ak_update_busy && _au_s=running
    [ -n "$_au_s" ] || _au_s=none
    _au_ch=""
    _au_of=""
    case "$_au_s" in available|failed|running|updated) _au_ch=$(ak_update_changes) ;; esac
    case "$_au_s" in available|failed|running) _au_of=$(ak_update_offer) ;; esac
    _au_pa=$(ak_update_pending)
    _au_pf=""
    [ -n "$_au_pa" ] && _au_pf=$(cat "$AK_UPDATE_PENDING" 2>/dev/null)
    _au_url=$(get update_url)
    _au_l=$(lang)
    printf '"update":{"enabled":true,"state":%s,"version":%s,"from":%s,"error":%s,"checked":%s,"latest":%s,"auto":%s,"interval":%s,"custom_url":%s,"changes":%s,"waiting":%s,"checking":%s,"action":%s,"reason":%s,"pending":%s,"pending_version":%s,"pending_reason":%s,"check_error":%s,"check_failed":%s,"wifi":%s}' \
        "$(json_str "$_au_s")" "$(json_str "$(ak_upd_get version)")" "$(json_str "$(ak_upd_get from)")" \
        "$(json_str "$(ak_upd_get error)")" "$(json_num "$(ak_upd_get checked)")" "$(json_str "$(ak_upd_get latest)")" \
        "$(json_str "$(get update_auto)")" "$(json_str "$(get update_check)")" "$(json_str "$_au_url")" \
        "$(json_str "$_au_ch")" "$(json_str "$(ak_upd_get waiting)")" \
        "$([ -d "$AK_RUN_DIR/update-check.lock" ] && echo true || echo false)" \
        "$(json_str "$(printf '%s\n' "$_au_of" | sed -n 's/^action=//p')")" \
        "$(json_str "$(printf '%s\n' "$_au_of" | ak_reason_of "$_au_l")")" \
        "$(json_str "$_au_pa")" "$(json_str "$(ak_pend_get version)")" \
        "$(json_str "$(printf '%s\n' "$_au_pf" | ak_reason_of "$_au_l")")" \
        "$(json_str "$(ak_upd_get check_error)")" "$(json_num "$(ak_upd_get check_failed)")" \
        "$(ak_update_reachable && echo true || echo false)"
}

# ak_update_reachable: 0 if a check could reach the update source now:
# Wi-Fi is connected, or the source is a file:// one that needs none. The
# status field "wifi" (kit 3.3): App updates checks at once when it opens
# with it, and without it says when the app was up to date.
ak_update_reachable() {
    ! ak_update_needs_wifi || ak_wifi_up
}

# ak_reason_of LANG reads key=value lines (stdin) and prints reason_LANG,
# else reason.
ak_reason_of() {
    awk -v k="reason_$1=" 'index($0, k) == 1 { l = substr($0, length(k) + 1) }
        index($0, "reason=") == 1 { e = substr($0, 8) }
        END { print (l != "" ? l : e) }'
}

# ---------------------------------------------------------------- uninstall

# ak_update_keep_on_uninstall: uninstall.sh asks it first. KPM runs the
# full uninstall.sh of a new version whose install.sh failed; during a
# self-update that must keep everything (the updater installs the old
# version again). 0: act like "uninstall.sh upgrade".
ak_update_keep_on_uninstall() {
    ak_update_busy || return 1
    log "uninstall during a self-update: settings, programs and the autostart stay"
    return 0
}

# ak_update_remove: the full uninstall removes the update state and backup.
ak_update_remove() {
    rm -rf "$AK_UPDATE_DIR"
}

# ---------------------------------------------------------------- launch

# ak_update_cmd SUB [ARG ...]: the launch action "ak-update".
#   check [force|open]  check now (force, open: also when not due)
#   install [MODE]      start the update (manual or auto)
#   auto                the background step (check, maybe install)
#   tick                start the background step if due
#   health VER FILE     check of the new package (the updater runs it)
#   badge               set the tile from the state
#   dismiss             OK on the note of a finished update
#   act                 do the pending action (restart the Kindle or app)
#   pending             print the pending action (empty: none)
#   reboot-run          restart the Kindle (detached part of act)
#   app-restart-run     restart the app (detached part of act)
#   status              the state file
ak_update_cmd() {
    case "${1:-status}" in
        check) ak_update_check "${2:-}" ;;
        install) ak_update_start "${2:-manual}" ;;
        auto) ak_update_auto ;;
        tick) ak_update_tick ;;
        health) ak_update_health "${2:-}" "${3:-}" ;;
        badge) ak_update_badge ;;
        dismiss) ak_update_dismiss ;;
        act) ak_update_act ;;
        pending) ak_update_pending ;;
        reboot-run) ak_update_reboot_run ;;
        app-restart-run) ak_update_app_restart_run ;;
        status) cat "$AK_UPDATE_STATE" 2>/dev/null; return 0 ;;
        *) return 2 ;;
    esac
}
