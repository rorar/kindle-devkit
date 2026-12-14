#!/bin/sh
# shellcheck disable=SC2153 # the U_* names come from the environment
# appkit/updater.sh - the self-update of a kit app (kit 3), started by
# ak_update_start (update.sh) as a copy in AK_RUN_DIR/updater/, detached
# (setsid). It must not run from the package folder: KPM deletes and
# replaces that folder while the update runs. It reads no package file
# until KPM is done; then it asks the installed package (launch.sh
# ak-update health) whether the new version works.
#
#   1. The update source in KPM: add the repository if it is missing.
#   2. kpm update; the new version must be in KPM's index.
#   3. kpm -y install APP (KPM: old uninstall.sh upgrade, new files, new
#      install.sh upgrade; a failing install.sh makes KPM remove the
#      package, and the kit's uninstall.sh keeps all data while this runs).
#   4. Health: the package has the new version, its app server answers,
#      the app's own check passes (launch.sh ak-update health).
#   5. On a failure: kpm -y install file://BACKUP (the .kpkg of the old
#      version, made before the update), state "failed".
#   6. The library tile and, if the app is open, a reload of its page.
#
# Environment (set by ak_update_start): U_APP U_PKG U_DIR U_RUN U_LOG U_URL
# U_TO U_FROM U_BACKUP U_KPM U_KPM_DB U_DOC U_PREFIX; KT_ROOT and KT_STUBS
# in tests.

HERE=$(cd "$(dirname "$0")" && pwd)
U_STATE=$U_DIR/state
ULOG=$U_DIR/update.log
OUT=$U_RUN/update.out

sys() {
    if [ -n "${KT_STUBS:-}" ] && [ -x "$KT_STUBS/$1" ]; then
        _c=$1; shift; "$KT_STUBS/$_c" "$@"
    else
        "$@"
    fi
}

ulog() {
    _l="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$_l" >>"$ULOG" 2>/dev/null
    echo "$(date '+%Y-%m-%d %H:%M:%S') update: $1" >>"$U_LOG" 2>/dev/null
}

# st KEY VALUE ...: write values into the state file (as ak_upd_set).
st() {
    _n=$U_STATE.$$
    cp "$U_STATE" "$_n" 2>/dev/null || : >"$_n"
    while [ "$#" -ge 2 ]; do
        grep -v "^$1=" "$_n" >"$_n.x" 2>/dev/null
        printf '%s=%s\n' "$1" "$2" >>"$_n.x"
        mv -f "$_n.x" "$_n"
        shift 2
    done
    mv -f "$_n" "$U_STATE"
}

pkg_version() {
    tr -d ' \t\r\n' <"$U_PKG/manifest.json" 2>/dev/null |
        sed -n 's/.*"version":\[\([0-9]*\),\([0-9]*\),\([0-9]*\)\].*/\1.\2.\3/p'
}

# limited SECONDS CMD...: run CMD, kill it after SECONDS.
limited() {
    _s=$1; shift
    "$@" &
    _p=$!
    ( sleep "$_s"; kill "$_p" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
    _w=$!
    wait "$_p"
    _rc=$?
    kill "$_w" 2>/dev/null
    return $_rc
}

kpm() {
    : >"$OUT.last"
    sys "$U_KPM" "$@" </dev/null >"$OUT.last" 2>&1
    _krc=$?
    cat "$OUT.last" >>"$OUT"
    return $_krc
}

# nocolor: KPM's colour codes (ESC [ ... m) taken out. busybox sed (1.28,
# 1.34) knows no \x1b, so awk with the escape character made by sprintf.
nocolor() {
    awk 'BEGIN { e = sprintf("%c", 27) } { gsub(e "\\[[0-9;]*m", ""); print }'
}

# kpm_said: the last lines of the last KPM call, into the update log.
kpm_said() {
    _ks=$(nocolor 2>/dev/null <"$OUT.last" | grep -v '^ *$' | tail -n 3 | tr '\n' '|')
    [ -n "$_ks" ] && ulog "  kpm: $_ks"
}

# badge STATE: the tile from the copied icon lines (the package may be
# missing or another version for a moment).
badge() {
    [ -n "$U_PREFIX" ] && [ -f "$U_DOC" ] || return 0
    _line=$(grep '^# Icon:' "$HERE/badges/$1.icon" 2>/dev/null)
    [ -n "$_line" ] || return 0
    [ "$(grep '^# Icon:' "$U_DOC")" = "$_line" ] && return 0
    AK_ICON_LINE=$_line awk '/^# Icon:/ { print ENVIRON["AK_ICON_LINE"]; next } { print }' "$U_DOC" >"$U_DOC.new" &&
        mv -f "$U_DOC.new" "$U_DOC"
    sys lipc-set-prop com.lab126.scanner doFullScan 1 >/dev/null 2>&1
}

# package_run ACTION...: an action of the installed package.
package_run() {
    [ -f "$U_PKG/launch.sh" ] || return 1
    ( cd /tmp 2>/dev/null || cd /; exec sh "$U_PKG/launch.sh" "$@" ) </dev/null >>"$OUT" 2>&1
}

# known_versions: the versions of U_APP in KPM's index (its database;
# nothing if the database is not where KPM 0.2.x keeps it).
known_versions() {
    [ -f "$U_KPM_DB" ] || return 0
    sys sqlite3 "$U_KPM_DB" "SELECT version_major || '.' || version_minor || '.' || version_patch FROM artifacts WHERE id='$U_APP';" 2>/dev/null
}

# finish TILE CODE: the updater is done (no PID file), the library tile,
# and the page of an open app loads again (205 on its next request).
finish() {
    rm -f "$U_RUN/update.pid"
    badge "$1"
    package_run ak-update badge
    if [ -f "$U_PKG/launch.sh" ]; then
        ( cd /tmp 2>/dev/null || cd /; exec sh "$U_PKG/launch.sh" app-reload ) </dev/null >/dev/null 2>&1 &
    fi
    exit "$2"
}

# fail ERROR: back to the old version, state "failed".
fail() {
    _err=$1
    ulog "failed ($_err): $U_FROM -> $U_TO"
    st state failed error "$_err" time "$(date +%s)"
    [ "$(sed -n 's/^mode=//p' "$U_STATE" | tail -n 1)" = auto ] && st failed_auto "$U_TO"
    if [ "$_err" = repo ] || [ "$_err" = kpm ]; then
        # nothing was changed
        st back "$U_FROM"
    elif [ "$(pkg_version)" = "$U_FROM" ] && [ -f "$U_PKG/launch.sh" ]; then
        ulog "the old version $U_FROM is still installed"
        st back "$U_FROM"
    elif [ -s "$U_BACKUP" ]; then
        # KPM 0.2.4 does not install a lower version over a higher one
        # (emulator): a failed version that KPM kept is removed first (its
        # uninstall.sh keeps all data while this updater runs).
        if [ -f "$U_PKG/manifest.json" ]; then
            ulog "rollback: kpm uninstall $U_APP ($(pkg_version))"
            limited 300 kpm -y uninstall "$U_APP"
            kpm_said
        fi
        ulog "rollback: kpm install file://$U_BACKUP"
        limited 600 kpm -y install "file://$U_BACKUP"
        kpm_said
        if [ "$(pkg_version)" = "$U_FROM" ] && [ -f "$U_PKG/launch.sh" ]; then
            ulog "rollback done: $U_FROM is installed again"
            st back "$U_FROM"
        else
            ulog "rollback failed: installed is '$(pkg_version)'"
            st back ""
        fi
    else
        ulog "no backup to go back to"
        st back ""
    fi
    finish failed 1
}

mkdir -p "$U_DIR" "$U_RUN"
echo $$ >"$U_RUN/update.pid"
: >"$OUT"
cd /tmp 2>/dev/null || cd /
ulog "updater runs: $U_FROM -> $U_TO from $U_URL"

[ -x "$U_KPM" ] || fail kpm

# 1. The update source must be a repository of KPM. A repository with the
# same id and another address is the app's own one from an older setting:
# it is replaced.
if ! sys "$U_KPM" list-repo 2>&1 | grep -qF "($U_URL)"; then
    ulog "kpm add-repo $U_URL"
    if ! limited 180 kpm -y add-repo "$U_URL" || ! sys "$U_KPM" list-repo 2>&1 | grep -qF "($U_URL)"; then
        _rid=$(tr '\r\n\t' '   ' <"$U_DIR/manifest.json" 2>/dev/null | sed -n 's/^[^"]*"manifest_version" *: *[0-9]* *, *"id" *: *"\([A-Za-z0-9._-]*\)".*/\1/p')
        if [ -n "$_rid" ]; then
            ulog "kpm remove-repo $_rid (another address), then add-repo again"
            kpm -y remove-repo "$_rid"
            limited 180 kpm -y add-repo "$U_URL"
        fi
        sys "$U_KPM" list-repo 2>&1 | grep -qF "($U_URL)" || fail repo
    fi
fi

# 2. The index: the new version must be known, else nothing is touched.
limited 300 kpm update
_known=$(known_versions)
if [ -n "$_known" ] && ! printf '%s\n' "$_known" | grep -qx "$U_TO"; then
    ulog "KPM does not know $U_APP $U_TO (known: $(printf '%s ' "$_known" | tr '\n' ' '))"
    fail repo
fi

# 3. Install.
ulog "kpm -y install $U_APP"
limited 900 kpm -y install "$U_APP"
_rc=$?
kpm_said
_now=$(pkg_version)
ulog "kpm install ended with $_rc; installed: ${_now:-nothing}"
[ -f "$U_PKG/launch.sh" ] || fail install
[ "$_now" = "$U_TO" ] || fail version

# 4. Health, by the new package.
if ! limited 300 package_run ak-update health "$U_TO" "$U_RUN/update.before"; then
    fail health
fi

st state updated version "$U_TO" from "$U_FROM" error "" time "$(date +%s)" seen "" failed_auto "" waiting ""
ulog "done: $U_TO is installed"
finish updated 0
