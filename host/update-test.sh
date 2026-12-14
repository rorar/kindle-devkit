# shellcheck shell=bash disable=SC2029,SC2016
# (SC2029: the commands are built on this side on purpose; SC2016: the
# remote scripts expand on the Kindle.)
# host/update-test.sh - "kdev update-test": the self-update of a kit app
# (app kit 3) on a real Kindle, step by step, with checks. Sourced by kdev.
#
#   kdev update-test APP [setup|check|install|downgrade|restore|all]
#                        [--repo DIR] [--shots DIR] [--to VERSION]
#
# setup      the test version: the installed version's real build from
#            DIR/dist/repo with only the version raised (patch + 1, or
#            --to) and a "What is new" text, as a KPM repository on the
#            Kindle (/mnt/us/update-test/APP); the settings, the update
#            state, the library entry and the state around it are saved
#            first; update_url points to the test repository.
# check      "Check now": opens the app and asks its app server
#            update-check, like the button; the state must become
#            "available" with the test version, the library tile must
#            show the badge. Screenshots of the page and the library.
# install    "Install now": update-install through the app server, like
#            the button; the updater runs; state running -> updated, the
#            new version, the health check of the kit, the tile "updated".
#            A loop on the Kindle samples every 2 s (state, tile, version;
#            kindle-tailscale: tailscaled PID, BackendState, tailscale0,
#            a page through its proxy; kindle-devkit: keep-awake, watchers).
# downgrade  back to the version before, the way the updater's rollback
#            goes (updater.sh, fail): while a live update.pid makes
#            uninstall.sh keep everything, "kpm -y uninstall APP" and
#            "kpm -y install file://BACKUP" with the backup the update
#            made, then the kit's health check. Same samples.
# restore    update_url, the update state and KPM's repositories as before,
#            /mnt/us/update-test removed; then the installed files must be
#            byte-identical to the real build, the settings and the
#            library entry to the saved ones, and "kdev checkup" ok.
# all        setup, check, install, downgrade, restore; a summary; exit 0
#            only if every step passed. restore runs also after a failure.
#
# Host files: KDEV_UPDATE_TEST_DIR (default ~/.local/state/kindle-devkit/
# update-test)/APP: the plan, the saved state (backup/), the real build,
# the test repository, the samples of each run (runs/). Screenshots:
# --shots DIR (or KDEV_UPDATE_TEST_SHOTS), default the folder shots there.
# APP's checkout: --repo DIR (or KDEV_UPDATE_TEST_REPO), default this
# repository for kindle-devkit and the folder APP next to it for others.
# KDEV_LOCK: a lock directory shared with other tools; each step takes it
# (mkdir; tries every 30 s for KDEV_LOCK_WAIT seconds, default 1200).

UT_STEPS="setup check install downgrade restore"
UT_USAGE="usage: kdev update-test APP [setup|check|install|downgrade|restore|all] [--repo DIR] [--shots DIR] [--to VERSION]"

ut_die() { echo "kdev: $*" >&2; exit 1; }

# ---------------------------------------------------------------- checks

UT_FAILS=0
ut_ok() { echo "ok   $*"; }
ut_bad() { echo "FAIL $*"; UT_FAILS=$((UT_FAILS + 1)); }
ut_info() { echo "info $*"; }
# ut_check NAME CMD...: ok or FAIL by the exit code of CMD; [Ns] when it
# took a second or more.
ut_check() {
    local n=$1 t0 d
    shift
    t0=$(date +%s)
    if "$@"; then d=ok; else d=bad; fi
    t0=$(( $(date +%s) - t0 ))
    (( t0 > 0 )) && n="$n [${t0}s]"
    if [[ $d == ok ]]; then ut_ok "$n"; else ut_bad "$n"; fi
}
# ut_eq NAME WANT GOT
ut_eq() { if [[ $2 == "$3" ]]; then ut_ok "$1 ($3)"; else ut_bad "$1 (want '$2', got '$3')"; fi; }
ut_t() { echo "$(( $(date +%s) - UT_T0 ))s"; }

# ---------------------------------------------------------------- lock

UT_LOCKED=0
ut_lock() {
    [[ -n ${KDEV_LOCK:-} ]] || return 0
    [[ -d $(dirname "$KDEV_LOCK") ]] || { echo "kdev: the folder of KDEV_LOCK does not exist: $KDEV_LOCK" >&2; return 1; }
    local waited=0 limit=${KDEV_LOCK_WAIT:-1200}
    until mkdir "$KDEV_LOCK" 2>/dev/null; do
        (( waited >= limit )) && { echo "kdev: device lock busy for ${waited}s: $KDEV_LOCK" >&2; return 1; }
        (( waited == 0 )) && echo "waiting for the device lock $KDEV_LOCK"
        sleep 30
        waited=$((waited + 30))
    done
    UT_LOCKED=1
}
ut_unlock() {
    if [[ $UT_LOCKED == 1 ]]; then rmdir "$KDEV_LOCK" 2>/dev/null; UT_LOCKED=0; fi
    return 0
}

# ---------------------------------------------------------------- Kindle

# ut_lib: the shell functions of the remote scripts. Everything runs as
# a file on the Kindle (stdin stays free for KPM).
ut_lib() {
    printf 'APP=%s\n' "$UT_APP"
    cat <<'EOF'
PKG=/mnt/us/kmc/kpm/packages/$APP
DATA=/mnt/us/$APP
RUN=/tmp/$APP
KPM=/var/local/kmc/bin/kpm
UT=/tmp/update-test
TREPO=/mnt/us/update-test/$APP
TURL=file://$TREPO/manifest.v2.json
DOCS=/mnt/us/documents
TS=/mnt/us/kindle-tailscale/bin/tailscale
TS_SOCK=/var/run/tailscale/tailscaled.sock
mkdir -p "$UT"
cd /tmp || exit 1
ver() { { tr -d ' \t\r\n' <"$PKG/manifest.json"; } 2>/dev/null | sed -n 's/.*"version":\[\([0-9]*\),\([0-9]*\),\([0-9]*\)\].*/\1.\2.\3/p'; }
st() { sed -n "s/^$1=//p" "$DATA/update/state" 2>/dev/null | tail -n 1; }
busy() { _p=$(cat "$RUN/update.pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null; }
prefix() { sed -n 's/^AK_SCRIPTLET_PREFIX=\([a-z0-9-]*\).*/\1/p' "$PKG/lib.sh" 2>/dev/null | head -n 1; }
lib() { PKG_DIR=$PKG sh -c ". $PKG/lib.sh && $1"; }
# (busybox sed knows no \x1b: tr takes the escape character away first)
nocolor() { tr -d '\033' | sed 's/\[[0-9;]*m//g'; }
# tiles_save DIR: the icon lines of the plain tile and of the badges (the
# package folder is away for a moment during an update)
tiles_save() {
    _x=$(prefix)
    [ -n "$_x" ] && [ -f "$PKG/scriptlets/${_x}app.sh" ] || return 1
    mkdir -p "$1"
    echo "$_x" >"$1/prefix"
    grep '^# Icon:' "$PKG/scriptlets/${_x}app.sh" >"$1/none"
    for _s in available running failed updated; do grep '^# Icon:' "$PKG/scriptlets/badges/$_s.icon" >"$1/$_s"; done
}
# tile DIR: what the library entry shows: none, available, running,
# failed, updated, other or missing
tile() {
    _l=$(grep '^# Icon:' "$DOCS/$(cat "$1/prefix" 2>/dev/null)app.sh" 2>/dev/null)
    [ -n "$_l" ] || { echo missing; return; }
    for _s in none available running failed updated; do
        [ "$_l" = "$(cat "$1/$_s" 2>/dev/null)" ] && { echo "$_s"; return; }
    done
    echo other
}
# tsd_pid: the PID of the tailscaled daemon. With Tailscale SSH on, the
# daemon starts children of the same program ("tailscaled be-child
# ssh-monitor", one per SSH login, and for a moment a plain fork before
# that), which pidof lists too. A child of a tailscaled is never a second
# daemon, and neither is one that ended meanwhile (no command line). Two
# daemons still show as two PIDs.
tsd_pid() {
    _all=" $(pidof tailscaled) "
    for _p in $_all; do
        _pp=$(sed -n 's/^PPid:[[:space:]]*//p' /proc/$_p/status 2>/dev/null)
        [ -n "$_pp" ] && case "$_all" in *" $_pp "*) continue ;; esac
        case " $(tr '\000' ' ' </proc/$_p/cmdline 2>/dev/null)" in " "|*" be-child "*) ;; *) echo "$_p" ;; esac
    done | sort -n | tr '\n' ' ' | sed 's/ $//'
}
ts_json() { "$TS" --socket="$TS_SOCK" status --json --peers=false 2>/dev/null; }
ts_backend() { ts_json | sed -n 's/^  "BackendState": *"\([A-Za-z]*\)".*/\1/p'; }
# ts_login: a short hash of the node and user ids (the login), no ids
ts_login() { ts_json | grep -E '^    "(ID|PublicKey|UserID)":' | md5sum | cut -c1-12; }
md5() { if [ -f "$1" ]; then md5sum "$1" | cut -c1-32; else echo none; fi; }
# pkg_sums: md5 of every file of the installed package
pkg_sums() { (cd "$PKG" && find . -type f | LC_ALL=C sort | xargs md5sum); }
# meta: the state around the app that the test must not change
meta() {
    echo "version=$(ver)"
    echo "update_ls=$(ls "$DATA/update" 2>/dev/null | tr '\n' ' ')"
    echo "repos=$("$KPM" list-repo 2>&1 | nocolor | grep '^ *- ' | tr '\n' ';')"
    echo "upstart=$(md5 /etc/upstart/$APP.conf)"
    echo "core_pattern=$(md5sum </proc/sys/kernel/core_pattern | cut -c1-32)"
    "$KPM" launch kindle-devkit status 2>/dev/null |
        grep -E '^(awake|remember|autostart|dialog_watcher|ui_watchdog|crash_capture|core_pattern)=' | sed 's/^/dk_/'
    if [ -x "$TS" ]; then
        echo "ts_pid=$(tsd_pid)"
        echo "ts_backend=$(ts_backend)"
        echo "ts_login=$(ts_login)"
        echo "ts_mode=$(cat /tmp/kindle-tailscale/mode 2>/dev/null)"
    fi
}
EOF
}

# ut_sh [NAME=VALUE ...] <SCRIPT: run SCRIPT after ut_lib on the Kindle.
# The values are plain words (checked).
ut_sh() {
    local a f
    f=/tmp/update-test/run-$$-$RANDOM.sh
    for a in "$@"; do
        [[ $a =~ ^[A-Z_]+=[A-Za-z0-9._/:,=+-]*$ ]] || ut_die "bad remote value: $a"
    done
    { ut_lib; for a in "$@"; do printf '%s\n' "$a"; done; cat; } |
        k "mkdir -p /tmp/update-test && cat >$f && sh $f </dev/null; r=\$?; rm -f $f; exit \$r"
}

# ut_kpkg_sums KPKG: md5 of every file of a .kpkg, the format of pkg_sums.
ut_kpkg_sums() {
    local d
    d=$(mktemp -d)
    tar -xzf "$1" -C "$d" && (cd "$d" && find . -type f | LC_ALL=C sort | xargs md5sum)
    rm -rf "$d"
}

ut_shot() {
    local f=$UT_SHOTS/$UT_APP-$UT_STAMP-$1.png
    mkdir -p "$UT_SHOTS"
    if (cmd_screenshot "$f") >"$UT_RUN/shot.err" 2>&1; then
        ut_info "screenshot $f"
    else
        ut_info "no screenshot ($1): $(tail -n 1 "$UT_RUN/shot.err")"
    fi
}

# ut_dismiss: close a known blocking dialog with the one-shot "kdev
# dismiss" (the test never relies on the dialog watcher, which is off by
# default). Exit 4 (not now: the screen changed, a finger) is asked again
# up to 3 times.
ut_dismiss() {
    local n=0 rc
    while :; do
        rc=0
        (cmd_dismiss) >"$UT_RUN/dismiss.out" 2>&1 || rc=$?
        [[ $rc == 0 ]] && ut_info "dialog closed: $(grep '^dismissed ' "$UT_RUN/dismiss.out" | tr '\n' ' ')"
        (( rc == 4 && n < 3 )) || return 0
        n=$((n + 1))
        sleep 4
    done
}

# ut_library: the library, as the user sees it, with the known dialogs closed.
ut_library() {
    k "lipc-set-prop com.lab126.appmgrd start 'app://com.lab126.booklet.home/?viewRequest=VIEW_REQUEST_ID_LIBRARY' >/dev/null 2>&1; true"
    sleep "${1:-25}"
    # "Cloud Not Available" may come a few seconds after the library
    ut_dismiss
    sleep 6
    ut_dismiss
    sleep 3
}

# ut_open_app: open the app like its tile, then wait until its app server
# answers. Sets UT_PORT and UT_TOKEN.
ut_open_app() {
    local s n=0
    k "$KPM launch $UT_APP app >/dev/null 2>&1; true"
    while (( n < 30 )); do
        s=$(k "sed -n 's/.*\"port\": *\\([0-9]*\\).*\"token\": *\"\\([0-9a-f]*\\)\".*/\\1 \\2/p' /var/local/mesquite/$UT_APP/session.js 2>/dev/null")
        UT_PORT=${s% *} UT_TOKEN=${s#* }
        if [[ $UT_PORT =~ ^[0-9]+$ && $UT_TOKEN =~ ^[0-9a-f]+$ ]] && [[ $(ut_api status) == 200 ]]; then
            return 0
        fi
        sleep 2
        n=$((n + 1))
    done
    return 1
}

# ut_api ACTION: a request of the page to the app server; prints the HTTP
# code, the body is in /tmp/update-test/api.body on the Kindle.
ut_api() {
    k "mkdir -p /tmp/update-test; curl -s -m 180 -o /tmp/update-test/api.body -w '%{http_code}' 'http://127.0.0.1:$UT_PORT/api/$1?t=$UT_TOKEN&_=$(date +%s)'"
}

# ---------------------------------------------------------------- samples

# ut_mon_start PHASE: a loop on the Kindle, one line every 2 s.
ut_mon_start() {
    ut_sh "PHASE=$1" <<'EOF'
cat >"$UT/mon-$APP.sh" <<'EOS'
OUT=$UT/$APP-$PHASE.mon
rm -f "$OUT" "$OUT.stop" "$OUT.end"
HELLO=""
if [ "$APP" = kindle-tailscale ]; then
    PROXY=$(sed -n 's/^proxy=//p' "$DATA/settings.txt" 2>/dev/null | tail -n 1)
    [ -n "$PROXY" ] || PROXY=127.0.0.1:1055
    printf 'HTTP/1.0 200 OK\r\nContent-Length: 6\r\n\r\nhello\n' >"$UT/hello.txt"
    if ! netstat -ltn 2>/dev/null | grep -q '127.0.0.1:8099 '; then
        tcpsvd -E 127.0.0.1 8099 cat "$UT/hello.txt" </dev/null >/dev/null 2>&1 &
        HELLO=$!
    fi
fi
while [ ! -e "$OUT.stop" ]; do
    t=$(date +%s)
    b=0; busy && b=1
    line="$t ver=$(ver) state=$(st state) busy=$b tile=$(tile "$UT/$APP.tiles")"
    case "$APP" in
        kindle-tailscale)
            m=$(cat "$RUN/mode" 2>/dev/null)
            n=-
            if [ "$m" = tun ]; then ip link show tailscale0 2>/dev/null | grep -q ',UP' && n=up || n=down; fi
            o=$(curl -s -m 5 -x "http://$PROXY" http://127.0.0.1:8099/x 2>/dev/null); c=$?
            [ "$o" = hello ] && px=ok || px=curl$c
            j=$(ts_json)
            bs=$(printf '%s\n' "$j" | sed -n 's/^  "BackendState": *"\([A-Za-z]*\)".*/\1/p')
            on=$(printf '%s\n' "$j" | sed -n 's/^    "Online": *\([a-z]*\).*/\1/p' | head -n 1)
            line="$line pid=$(tsd_pid | tr ' ' ,) backend=${bs:-none} online=${on:-none} mode=${m:-none} tun=$n proxy=$px" ;;
        kindle-devkit)
            w=0; kill -0 "$(cat "$RUN/watch.pid" 2>/dev/null)" 2>/dev/null && w=1
            d=0; kill -0 "$(cat "$RUN/dialogs.pid" 2>/dev/null)" 2>/dev/null && d=1
            line="$line pss=$(lipc-get-prop com.lab126.powerd preventScreenSaver 2>/dev/null) watch=$w dialogs=$d" ;;
    esac
    echo "$line" >>"$OUT"
    # every 2 s: the time of the sample counts
    t=$(( $(date +%s) - t ))
    [ "$t" -lt 2 ] && sleep $(( 2 - t ))
done
[ -n "$HELLO" ] && kill "$HELLO" 2>/dev/null
touch "$OUT.end"
EOS
tiles_save "$UT/$APP.tiles"
EOF
    # the loop needs the functions: a copy of ut_lib in front of it
    { ut_lib; printf 'PHASE=%s\n' "$1"; } |
        k "cat - /tmp/update-test/mon-$UT_APP.sh >/tmp/update-test/mon-$UT_APP.run && (setsid sh /tmp/update-test/mon-$UT_APP.run </dev/null >/dev/null 2>&1 &)"
    # the first line comes after the first round of probes (a busy Kindle: seconds)
    k "n=0; while [ ! -s /tmp/update-test/$UT_APP-$1.mon ] && [ \$n -lt 30 ]; do sleep 1; n=\$((n + 1)); done; test -s /tmp/update-test/$UT_APP-$1.mon" ||
        ut_bad "the sampling loop on the Kindle did not start within 30 s"
}

# ut_mon_stop PHASE: stop the loop, copy its lines to the run folder.
ut_mon_stop() {
    local f=$UT_RUN/$1.mon
    k "touch /tmp/update-test/$UT_APP-$1.mon.stop; n=0; while [ ! -e /tmp/update-test/$UT_APP-$1.mon.end ] && [ \$n -lt 30 ]; do sleep 1; n=\$((n + 1)); done; cat /tmp/update-test/$UT_APP-$1.mon" >"$f"
    echo "$f"
}

# ut_mon_report FILE PID0: the samples as a timeline of changes and counts;
# FAIL lines for kindle-tailscale when tailscaled changed or was not
# reachable. PID0: the tailscaled PID it must keep (empty: no check).
ut_mon_report() {
    local f=$1 pid0=${2:-} out
    [[ -s $f ]] || { ut_bad "no samples ($f)"; return; }
    out=$(awk -v pid0="$pid0" '
        { t = $1; if (NR == 1) t0 = t; if (NR > 1 && t - last > gap) gap = t - last; last = t
          delete f; for (i = 2; i <= NF; i++) { split($i, kv, "="); f[kv[1]] = substr($i, length(kv[1]) + 2) }
          key = "ver=" f["ver"] " state=" f["state"] " busy=" f["busy"] " tile=" f["tile"]
          if ("pid" in f) key = key " pid=" f["pid"] " backend=" f["backend"] " tun=" f["tun"] " proxy=" f["proxy"]
          if ("pss" in f) key = key " pss=" f["pss"] " watch=" f["watch"] " dialogs=" f["dialogs"]
          if (key != prev) { printf "info   t+%ds %s\n", t - t0, key; prev = key }
          if ("pid" in f) {
              pids[f["pid"]]++
              if (f["pid"] == "" || (pid0 != "" && f["pid"] != pid0)) badpid++
              if (f["backend"] != "Running") badback++
              if (f["online"] != "true") offline++
              if (f["tun"] == "down") tundown++
              if (f["proxy"] != "ok") { badproxy++; why[f["proxy"]]++ }
          }
          if ("pss" in f) { if (f["pss"] != "1") pss0++; if (f["watch"] != "1") w0++; if (f["dialogs"] != "1") d0++ }
          n++ }
        END {
          printf "info samples %d over %ds, longest gap %ds\n", n, last - t0, gap
          if (length(pids)) {
              s = ""; for (p in pids) s = s p "(" pids[p] ") "
              printf "info tailscaled pids: %s\n", s
              w = ""; for (k in why) w = w k "x" why[k] " "
              printf "%s tailscaled kept pid %s in every sample\n", (badpid ? "FAIL" : "ok  "), pid0
              printf "%s BackendState Running in every sample (%d not)\n", (badback ? "FAIL" : "ok  "), badback
              printf "%s tailscale0 up in every TUN sample (%d down)\n", (tundown ? "FAIL" : "ok  "), tundown
              printf "%s a page through the proxy in every sample (%d failed %s)\n", (badproxy ? "FAIL" : "ok  "), badproxy, w
              printf "info Self.Online false or missing in %d samples\n", offline
          }
          if (index(prev, "pss=")) printf "info keep-awake off in %d samples, its watcher away in %d, the dialog watcher away in %d\n", pss0, w0, d0
        }' "$f")
    printf '%s\n' "$out" | sed 's/^/    /;s/^    \(ok  \|FAIL\)/\1/'
    UT_FAILS=$((UT_FAILS + $(grep -c '^FAIL' <<<"$out")))
}

# ---------------------------------------------------------------- plan

ut_plan_load() {
    [[ -f $UT_DIR/plan ]] || { ut_bad "no test planned for $UT_APP: run setup first"; return 1; }
    UT_FROM=$(sed -n 's/^from=//p' "$UT_DIR/plan")
    UT_TO=$(sed -n 's/^to=//p' "$UT_DIR/plan")
    UT_REAL=$UT_DIR/real/${UT_APP}_$UT_FROM.kpkg
    [[ -f $UT_REAL ]] || { ut_bad "the real build $UT_REAL is missing"; return 1; }
}

# ut_meta_cmp KEYS...: the state around the app against the saved one.
ut_meta_cmp() {
    local now k want got
    now=$(ut_sh <<<'meta')
    for k in "$@"; do
        want=$(sed -n "s/^$k=//p" "$UT_DIR/backup/meta.txt")
        got=$(sed -n "s/^$k=//p" <<<"$now")
        grep -q "^$k=" "$UT_DIR/backup/meta.txt" || continue
        case $k in
            repos|update_ls) ut_eq "$k as before" "$want" "$got" ;;
            *) if [[ $want == "$got" ]]; then ut_ok "$k as before ($got)"; else ut_bad "$k changed ('$want' -> '$got')"; fi ;;
        esac
    done
}
UT_META_KEYS="upstart core_pattern dk_awake dk_remember dk_autostart dk_dialog_watcher dk_ui_watchdog dk_crash_capture dk_core_pattern ts_pid ts_backend ts_login ts_mode"

# ---------------------------------------------------------------- setup

ut_setup() {
    local cur turl d repo_dir
    cur=$(ut_sh <<<'if busy; then echo busy; else echo "$(ver) $(st state)"; fi') || { ut_bad "the Kindle does not answer"; return 1; }
    [[ $cur != busy ]] || { ut_bad "a self-update of $UT_APP runs"; return 1; }
    [[ -n ${cur%% *} && ${cur%% *} != " " ]] || { ut_bad "$UT_APP is not installed"; return 1; }
    UT_FROM=${cur%% *}
    if [[ -f $UT_DIR/backup/meta.txt ]]; then
        local saved
        saved=$(sed -n 's/^version=//p' "$UT_DIR/backup/meta.txt")
        if [[ $saved != "$UT_FROM" ]]; then
            ut_bad "the Kindle has $UT_APP $UT_FROM, the saved state is of $saved: run restore first"; return 1
        fi
        ut_info "the state saved by an earlier setup stays ($UT_DIR/backup)"
    fi
    UT_TO=${UT_TO_ARG:-$(awk -F. '{print $1"."$2"."$3+1}' <<<"$UT_FROM")}
    [[ $(printf '%s\n%s\n' "$UT_FROM" "$UT_TO" | sort -V | tail -n 1) == "$UT_TO" && $UT_TO != "$UT_FROM" ]] ||
        { ut_bad "the test version $UT_TO is not newer than $UT_FROM"; return 1; }
    ut_info "installed $UT_APP $UT_FROM; test version $UT_TO"

    # the real build of the installed version
    repo_dir=$UT_REPO/dist/repo
    if [[ ! -f $repo_dir/${UT_APP}_$UT_FROM.kpkg ]]; then
        ut_bad "$repo_dir has no ${UT_APP}_$UT_FROM.kpkg (build the installed version there: sh tools/build.sh, or --repo DIR)"; return 1
    fi
    (cd "$repo_dir" && sha256sum -c --quiet SHA256SUMS) || { ut_bad "$repo_dir/SHA256SUMS does not match"; return 1; }
    mkdir -p "$UT_DIR/real"
    if [[ ! -f $UT_DIR/real/${UT_APP}_$UT_FROM.kpkg ]]; then
        cp "$repo_dir/${UT_APP}_$UT_FROM.kpkg" "$repo_dir/manifest.v2.json" "$UT_DIR/real/"
    fi
    UT_REAL=$UT_DIR/real/${UT_APP}_$UT_FROM.kpkg
    cmp -s "$UT_REAL" "$repo_dir/${UT_APP}_$UT_FROM.kpkg" || ut_info "dist/repo has another build of $UT_FROM now; the saved one counts"
    ut_kpkg_sums "$UT_REAL" >"$UT_DIR/real/sums"
    ut_sh <<<'pkg_sums' >"$UT_RUN/installed-before.sums"
    if diff -q "$UT_DIR/real/sums" "$UT_RUN/installed-before.sums" >/dev/null; then
        ut_ok "the installed files are the real build of $UT_FROM ($(wc -l <"$UT_DIR/real/sums") files)"
    else
        ut_bad "the installed files differ from the real build of $UT_FROM:"
        diff "$UT_DIR/real/sums" "$UT_RUN/installed-before.sums" | head -n 8 | sed 's/^/    /'
        return 1
    fi

    # the test version: the real build, only manifest.json has another version
    d=$UT_DIR/test-repo
    rm -rf "$d" "$UT_DIR/test-pkg"
    mkdir -p "$d" "$UT_DIR/test-pkg"
    tar -xzf "$UT_REAL" -C "$UT_DIR/test-pkg"
    python3 -I - "$UT_DIR/test-pkg/manifest.json" "$UT_TO" <<'EOF' || { ut_bad "could not set the version"; return 1; }
import re, sys
p, v = sys.argv[1], sys.argv[2]
s = open(p, encoding="utf-8").read()
new, n = re.subn(r'"version"(\s*):(\s*)\[\s*\d+\s*,\s*\d+\s*,\s*\d+\s*\]',
                 lambda m: '"version"%s:%s[%s]' % (m.group(1), m.group(2), ", ".join(v.split("."))), s)
if n != 1:
    sys.exit("manifest.json: %d version fields" % n)
open(p, "w", encoding="utf-8").write(new)
EOF
    (cd "$UT_DIR/test-pkg" && find . -mindepth 1 | sed 's,^\./,,' | LC_ALL=C sort |
        tar --no-recursion --owner=0 --group=0 --numeric-owner --mtime='2026-01-01 00:00:00Z' \
            --mode='u+rwX,go+rX,go-w' -T - -cf -) | gzip -n -9 >"$d/${UT_APP}_$UT_TO.kpkg"
    rm -rf "$UT_DIR/test-pkg"
    python3 -I - "$UT_DIR/real/manifest.v2.json" "$d/manifest.v2.json" "$UT_APP" "$UT_TO" <<'EOF' || { ut_bad "could not write the test manifest"; return 1; }
import json, sys
src, dst, app, v = sys.argv[1:5]
repo = json.load(open(src))
art = dict(repo["packages"][app]["artifacts"][0])
art["url"] = "%s_%s.kpkg" % (app, v)
art["version"] = [int(x) for x in v.split(".")]
repo["packages"][app]["artifacts"] = [art]
json.dump(repo, open(dst, "w"), indent=2)
EOF
    printf '%s\n' "Testupdate / Test update" "" \
        "Testupdate von kdev update-test: nur die Versionsnummer ist anders ($UT_FROM -> $UT_TO). Nicht veröffentlicht." "" \
        "Test update by kdev update-test: only the version number differs ($UT_FROM -> $UT_TO). Not published." \
        >"$d/changes-$UT_TO.txt"
    (cd "$d" && sha256sum manifest.v2.json "${UT_APP}_$UT_TO.kpkg" "changes-$UT_TO.txt" >SHA256SUMS)
    local a b
    a=$(grep -v ' \./manifest\.json$' "$UT_DIR/real/sums")
    b=$(ut_kpkg_sums "$d/${UT_APP}_$UT_TO.kpkg" | grep -v ' \./manifest\.json$')
    ut_check "the test build $UT_TO differs from $UT_FROM only in manifest.json" test "$a" = "$b"
    printf 'from=%s\nto=%s\n' "$UT_FROM" "$UT_TO" >"$UT_DIR/plan"

    # save the state around the app (once, before the first change)
    if [[ ! -f $UT_DIR/backup/meta.txt ]]; then
        cur=$(ut_sh <<<'sed -n "s/^update_url=//p" "$DATA/settings.txt" 2>/dev/null | tail -n 1')
        if [[ $cur == *update-test* ]]; then
            ut_bad "update_url already points to a test source ($cur): set it back first"; return 1
        fi
        mkdir -p "$UT_DIR/backup.new/files"
        ut_sh <<<'f=""; for x in "$DATA/settings.txt" "$DATA/update/state" "$DOCS/$(prefix)app.sh"; do [ -f "$x" ] && f="$f ${x#/}"; done; tar -cf - -C / $f' |
            tar -xf - -C "$UT_DIR/backup.new/files" || { ut_bad "could not save the settings"; return 1; }
        ut_sh <<<'meta' >"$UT_DIR/backup.new/meta.txt"
        ut_sh <<<'echo "prefix=$(prefix)"' >>"$UT_DIR/backup.new/meta.txt"
        rm -rf "$UT_DIR/backup"
        mv "$UT_DIR/backup.new" "$UT_DIR/backup"
        ut_ok "saved: settings, update state, library entry, KPM repositories, autostart job, core_pattern$( [[ $UT_APP == kindle-tailscale ]] && echo ", tailscaled and its login")"
    fi
    grep -E '^(ts_pid|ts_backend|ts_mode|dk_awake|dk_ui_watchdog|dk_crash_capture)=' "$UT_DIR/backup/meta.txt" | sed 's/^/info   /'

    # the test repository on the Kindle, update_url to it
    tar -C "$d" -cf - . | k "rm -rf /mnt/us/update-test/$UT_APP && mkdir -p /mnt/us/update-test/$UT_APP && tar -xf - -C /mnt/us/update-test/$UT_APP" ||
        { ut_bad "could not copy the test repository"; return 1; }
    ut_check "test repository on the Kindle (/mnt/us/update-test/$UT_APP, SHA256SUMS)" \
        k "cd /mnt/us/update-test/$UT_APP && sha256sum -c SHA256SUMS >/dev/null"
    turl=file:///mnt/us/update-test/$UT_APP/manifest.v2.json
    ut_eq "update_url set with the app's set_setting" "$turl" \
        "$(ut_sh <<<'lib "set_setting update_url $TURL" >/dev/null 2>&1; lib "get update_url"')"
    k "cat /mnt/us/$UT_APP/settings.txt" >"$UT_DIR/settings.test"
    (( UT_FAILS == 0 ))
}

# ---------------------------------------------------------------- check

ut_check_step() {
    ut_plan_load || return 1
    local pre code s n=0
    pre=$(ut_sh <<<'echo "$(ver) $(lib "get update_url") $(busy && echo busy || echo idle)"')
    ut_eq "installed $UT_FROM, update_url the test source, no update runs" \
        "$UT_FROM file:///mnt/us/update-test/$UT_APP/manifest.v2.json idle" "$pre"
    [[ $pre == *" idle" ]] || return 1
    ut_sh <<<'tiles_save "$UT/$APP.tiles"'
    ut_check "the app opens and its app server answers" ut_open_app || return 1
    code=$(ut_api update-check)
    ut_eq "Check now: update-check answers 202 (t+$(ut_t))" 202 "$code"
    while (( n < 60 )); do
        s=$(ut_sh <<<'echo "$(st state) $([ -d "$RUN/update-check.lock" ] && echo checking || echo done)"')
        [[ $s == "available "* ]] && break
        [[ $s == *" done" && n -ge 3 ]] && break
        sleep 2
        n=$((n + 1))
    done
    ut_info "check done at t+$(ut_t)"
    s=$(ut_sh <<<'echo "state=$(st state) version=$(st version) from=$(st from) latest=$(st latest) tile=$(tile "$UT/$APP.tiles")"')
    ut_eq "state after the check" "state=available version=$UT_TO from=$UT_FROM latest=$UT_TO tile=available" "$s"
    ut_check "What is new: the test text (changes.txt)" \
        k "grep -q 'kdev update-test' /mnt/us/$UT_APP/update/changes.txt"
    ut_check "the page's status has the offer (update-status)" \
        k "curl -s -m 60 'http://127.0.0.1:$UT_PORT/api/update-status?t=$UT_TOKEN' | grep -q '\"update\":{\"enabled\":true,\"state\":\"available\",\"version\":\"$UT_TO\"'"
    ut_check "the update log has the check" \
        k "tail -n 3 /mnt/us/$UT_APP/update/update.log | grep -q 'check: $UT_TO is available (installed: $UT_FROM)'"
    # the page shows the offer after it loaded again
    k "sh /mnt/us/kmc/kpm/packages/$UT_APP/launch.sh app-reload >/dev/null 2>&1; true"
    sleep 8
    ut_shot 1-check-app
    ut_library 30
    ut_eq "the library tile still shows the badge" available "$(ut_sh <<<'tile "$UT/$APP.tiles"')"
    ut_shot 2-check-library
    (( UT_FAILS == 0 ))
}

# ---------------------------------------------------------------- install

ut_install() {
    ut_plan_load || return 1
    local pre code s last="" n=0 t1 mon pid0
    pre=$(ut_sh <<<'echo "$(ver) $(st state) $(st version) $(busy && echo busy || echo idle)"')
    ut_eq "installed $UT_FROM, $UT_TO offered, no update runs" "$UT_FROM available $UT_TO idle" "$pre"
    [[ $pre == "$UT_FROM available $UT_TO idle" ]] || return 1
    pid0=$(sed -n 's/^ts_pid=//p' "$UT_DIR/backup/meta.txt")
    ut_mon_start install
    ut_check "the app opens and its app server answers" ut_open_app || { ut_mon_stop install >/dev/null; return 1; }
    t1=$(date +%s)
    code=$(ut_api update-install)
    ut_eq "Install now: update-install answers 202 (t+$(ut_t))" 202 "$code"
    while (( n < 450 )); do
        s=$(ut_sh <<<'echo "state=$(st state) busy=$(busy && echo 1 || echo 0) ver=$(ver) tile=$(tile "$UT/$APP.tiles")"')
        [[ $s != "$last" ]] && { ut_info "t+$(( $(date +%s) - t1 ))s $s"; last=$s; }
        [[ $s == *busy=0* && $s != state=running* ]] && break
        sleep 2
        n=$((n + 1))
    done
    ut_info "the update took $(( $(date +%s) - t1 ))s from the tap"
    sleep 12
    ut_shot 3-install-app
    mon=$(ut_mon_stop install)
    ut_mon_report "$mon" "$pid0"
    ut_check "the samples saw the state running and the tile running" grep -q 'state=running busy=1 tile=running' "$mon"
    s=$(ut_sh <<<'echo "ver=$(ver) state=$(st state) version=$(st version) from=$(st from) error=$(st error) tile=$(tile "$UT/$APP.tiles")"')
    ut_eq "after the update" "ver=$UT_TO state=updated version=$UT_TO from=$UT_FROM error= tile=updated" "$s"
    echo "info update.log:"
    k "f=/mnt/us/$UT_APP/update/update.log; n=\$(grep -n 'start (manual): $UT_FROM -> $UT_TO' \$f | tail -n 1 | cut -d: -f1); [ -n \"\$n\" ] && tail -n +\$n \$f" | sed 's/^/info   /'
    ut_check "the update log says done" k "tail -n 1 /mnt/us/$UT_APP/update/update.log | grep -q 'done: $UT_TO is installed'"
    ut_check "the kit's health check of $UT_TO passes again (ak-update health)" \
        k "cd /tmp && sh /mnt/us/kmc/kpm/packages/$UT_APP/launch.sh ak-update health $UT_TO /tmp/$UT_APP/update.before </dev/null >/dev/null 2>&1"
    ut_check "the backup of $UT_FROM is there (update/backup)" k "test -s /mnt/us/$UT_APP/update/backup/${UT_APP}_$UT_FROM.kpkg"
    ut_check "settings unchanged by the update" test "$(k "md5sum </mnt/us/$UT_APP/settings.txt" | cut -c1-32)" = "$(md5sum <"$UT_DIR/settings.test" | cut -c1-32)"
    # shellcheck disable=SC2086
    ut_meta_cmp $UT_META_KEYS
    ut_library 30
    ut_eq "the library tile shows updated" updated "$(ut_sh <<<'tile "$UT/$APP.tiles"')"
    ut_shot 4-install-library
    (( UT_FAILS == 0 ))
}

# ---------------------------------------------------------------- downgrade

# ut_rollback SRC: the updater's way back (updater.sh, fail) to the .kpkg
# SRC on the Kindle, detached from SSH; waits and prints its log.
ut_rollback() {
    local n=0 rc
    ut_sh "SRC=$1" "FROM=$UT_FROM" <<'EOF'
cat >"$UT/rollback-$APP.sh" <<'EOS'
LOG=$UT/$APP-rollback.log
rm -f "$LOG" "$UT/$APP-rollback.done"
t0=$(date +%s)
say() { echo "$(( $(date +%s) - t0 ))s $*" >>"$LOG"; }
mkdir -p "$RUN"
lib app_update_snapshot >"$RUN/downgrade.before" 2>/dev/null || : >"$RUN/downgrade.before"
say "snapshot: $(grep -v '^stamp=' "$RUN/downgrade.before" | tr '\n' ' ')"
# a live update.pid: uninstall.sh acts like "upgrade" (ak_update_keep_on_uninstall)
sleep 3600 </dev/null >/dev/null 2>&1 &
keep=$!
echo "$keep" >"$RUN/update.pid"
say "update.pid $keep: uninstall.sh keeps settings, programs and the autostart job"
say "kpm -y uninstall $APP ($(ver))"
"$KPM" -y uninstall "$APP" </dev/null >"$UT/kpm.out" 2>&1
r=$?
say "  rc=$r $(nocolor <"$UT/kpm.out" | grep -v '^ *$' | tail -n 2 | tr '\n' '|')"
say "kpm -y install file://$SRC"
"$KPM" -y install "file://$SRC" </dev/null >"$UT/kpm.out" 2>&1
r=$?
say "  rc=$r $(nocolor <"$UT/kpm.out" | grep -v '^ *$' | tail -n 2 | tr '\n' '|')"
say "installed: $(ver)"
sh "$PKG/launch.sh" ak-update health "$FROM" "$RUN/downgrade.before" </dev/null >/dev/null 2>&1
h=$?
say "health $FROM: $h"
kill "$keep" 2>/dev/null
rm -f "$RUN/update.pid"
sh "$PKG/launch.sh" ak-update badge </dev/null >/dev/null 2>&1
say "done"
echo "$h" >"$UT/$APP-rollback.done"
EOS
EOF
    { ut_lib; printf 'SRC=%s\nFROM=%s\n' "$1" "$UT_FROM"; } |
        k "cat - /tmp/update-test/rollback-$UT_APP.sh >/tmp/update-test/rollback-$UT_APP.run && (setsid sh /tmp/update-test/rollback-$UT_APP.run </dev/null >/dev/null 2>&1 &)"
    while (( n < 600 )); do
        rc=$(k "cat /tmp/update-test/$UT_APP-rollback.done 2>/dev/null" || true)
        [[ -n $rc ]] && break
        sleep 3
        n=$((n + 1))
    done
    k "cat /tmp/update-test/$UT_APP-rollback.log" | tee "$UT_RUN/rollback.log" | sed 's/^/info   /'
    [[ $rc == 0 ]]
}

ut_downgrade() {
    ut_plan_load || return 1
    local pre src mon pid0 s bk
    pre=$(ut_sh <<<'echo "$(ver) $(busy && echo busy || echo idle)"')
    ut_eq "installed $UT_TO, no update runs" "$UT_TO idle" "$pre"
    [[ $pre == "$UT_TO idle" ]] || return 1
    pid0=$(sed -n 's/^ts_pid=//p' "$UT_DIR/backup/meta.txt")
    ut_sh <<<'tiles_save "$UT/$APP.tiles"'
    # OK on the note "Updated to X" (update-dismiss of the page)
    k "cd /tmp && sh /mnt/us/kmc/kpm/packages/$UT_APP/launch.sh ak-update dismiss </dev/null >/dev/null 2>&1; true"
    s=$(ut_sh <<<'echo "state=$(st state) tile=$(tile "$UT/$APP.tiles")"')
    ut_eq "OK on the note: state none, plain tile" "state=none tile=none" "$s"
    # the backup the update made, or the real build if it is not the same
    bk=/mnt/us/$UT_APP/update/backup/${UT_APP}_$UT_FROM.kpkg
    k "cat $bk" >"$UT_RUN/backup.kpkg" 2>/dev/null || : >"$UT_RUN/backup.kpkg"
    if [[ -s $UT_RUN/backup.kpkg ]] && diff -q "$UT_DIR/real/sums" <(ut_kpkg_sums "$UT_RUN/backup.kpkg") >/dev/null; then
        ut_ok "the updater's backup of $UT_FROM has the files of the real build"
        src=$bk
    else
        ut_bad "the updater's backup of $UT_FROM is missing or not the real build; going back with the real build"
        k "mkdir -p /mnt/us/update-test/$UT_APP/real && cat >/mnt/us/update-test/$UT_APP/real/${UT_APP}_$UT_FROM.kpkg" <"$UT_REAL"
        src=/mnt/us/update-test/$UT_APP/real/${UT_APP}_$UT_FROM.kpkg
    fi
    ut_mon_start downgrade
    ut_check "the way back of the updater: uninstall, install $UT_FROM, health" ut_rollback "$src"
    sleep 4
    mon=$(ut_mon_stop downgrade)
    ut_mon_report "$mon" "$pid0"
    s=$(ut_sh <<<'echo "ver=$(ver) busy=$(busy && echo 1 || echo 0) state=$(st state) tile=$(tile "$UT/$APP.tiles")"')
    ut_eq "after the way back" "ver=$UT_FROM busy=0 state=none tile=none" "$s"
    ut_check "settings unchanged by the way back" test "$(k "md5sum </mnt/us/$UT_APP/settings.txt" | cut -c1-32)" = "$(md5sum <"$UT_DIR/settings.test" | cut -c1-32)"
    # shellcheck disable=SC2086
    ut_meta_cmp $UT_META_KEYS
    ut_library 30
    ut_shot 5-downgrade-library
    (( UT_FAILS == 0 ))
}

# ---------------------------------------------------------------- restore

ut_restore() {
    ut_plan_load || return 1
    [[ -f $UT_DIR/backup/meta.txt ]] || { ut_bad "nothing saved ($UT_DIR/backup): nothing to restore"; return 1; }
    local s want got bsettings bstate prefix
    s=$(ut_sh <<<'echo "$(ver) $(busy && echo busy || echo idle)"')
    [[ $s == *" idle" ]] || { ut_bad "a self-update runs; try again later"; return 1; }
    if [[ ${s% *} != "$UT_FROM" ]]; then
        ut_info "installed is ${s% *}: back to $UT_FROM with the real build"
        k "mkdir -p /mnt/us/update-test/$UT_APP/real && cat >/mnt/us/update-test/$UT_APP/real/${UT_APP}_$UT_FROM.kpkg" <"$UT_REAL"
        ut_check "the way back to $UT_FROM" ut_rollback "/mnt/us/update-test/$UT_APP/real/${UT_APP}_$UT_FROM.kpkg"
    fi
    # update_url as saved: the saved line, or no line
    bsettings=$UT_DIR/backup/files/mnt/us/$UT_APP/settings.txt
    bstate=$UT_DIR/backup/files/mnt/us/$UT_APP/update/state
    prefix=$(sed -n 's/^prefix=//p' "$UT_DIR/backup/meta.txt")
    if grep -q '^update_url=' "$bsettings" 2>/dev/null; then
        want=$(sed -n 's/^update_url=//p' "$bsettings" | tail -n 1)
        ut_sh "URL=$want" <<<'lib "set_setting update_url \"$URL\"" >/dev/null 2>&1'
    else
        k "f=/mnt/us/$UT_APP/settings.txt; grep -v '^update_url=' \$f >\$f.ut && mv -f \$f.ut \$f"
    fi
    ut_info "update source now: $(ut_sh <<<'lib ak_update_url')"
    # the update state as saved; files the test made in update/ go
    if [[ -f $bstate ]]; then
        k "cat >/mnt/us/$UT_APP/update/state.ut && mv -f /mnt/us/$UT_APP/update/state.ut /mnt/us/$UT_APP/update/state" <"$bstate"
    else
        k "rm -f /mnt/us/$UT_APP/update/state"
    fi
    # what the test left in update/ (changes.txt, manifest.json, backup/)
    want=$(sed -n 's/^update_ls=//p' "$UT_DIR/backup/meta.txt")
    for got in $(k "ls /mnt/us/$UT_APP/update"); do
        [[ $got =~ ^[A-Za-z0-9._-]+$ && $got != update.log && " $want " != *" $got "* ]] || continue
        k "rm -rf /mnt/us/$UT_APP/update/$got" && ut_info "removed update/$got (made by the test)"
    done
    k "cd /tmp && sh /mnt/us/kmc/kpm/packages/$UT_APP/launch.sh ak-update badge </dev/null >/dev/null 2>&1; true"
    # KPM: the repositories of the test source go
    ut_sh <<<'
for id in $("$KPM" list-repo 2>&1 | nocolor | sed -n "s|^ *- \([^ ]*\) - .*(file:///mnt/us/update-test/.*|\1|p"); do
    "$KPM" -y remove-repo "$id" </dev/null >/dev/null 2>&1 && echo "info KPM repository $id removed"
done
"$KPM" update </dev/null >/dev/null 2>&1
rm -rf /mnt/us/update-test/$APP
rmdir /mnt/us/update-test 2>/dev/null
rm -f "$UT/$APP"-* "$UT/mon-$APP".* "$UT/rollback-$APP".* "$UT/api.body" "$UT/kpm.out" "$UT/hello.txt"
rm -rf "$UT/$APP.tiles"
rmdir "$UT" 2>/dev/null; true'
    # checks
    ut_sh <<<'pkg_sums' >"$UT_RUN/installed-after.sums"
    if diff -q "$UT_DIR/real/sums" "$UT_RUN/installed-after.sums" >/dev/null; then
        ut_ok "the installed files are byte-identical to the real build of $UT_FROM ($(wc -l <"$UT_RUN/installed-after.sums") files)"
    else
        ut_bad "the installed files differ from the real build of $UT_FROM:"
        diff "$UT_DIR/real/sums" "$UT_RUN/installed-after.sums" | head -n 8 | sed 's/^/    /'
    fi
    got=$(k "md5sum </mnt/us/$UT_APP/settings.txt" | cut -c1-32)
    ut_check "settings.txt byte-identical to the saved one" test "$got" = "$(md5sum <"$bsettings" | cut -c1-32)"
    if [[ -f $bstate ]]; then
        got=$(k "md5sum </mnt/us/$UT_APP/update/state" | cut -c1-32)
        ut_check "update state as saved" test "$got" = "$(md5sum <"$bstate" | cut -c1-32)"
    fi
    if [[ -n $prefix && -f $UT_DIR/backup/files/mnt/us/documents/${prefix}app.sh ]]; then
        got=$(k "md5sum </mnt/us/documents/${prefix}app.sh" | cut -c1-32)
        ut_check "library entry ${prefix}app.sh byte-identical to the saved one (plain tile)" \
            test "$got" = "$(md5sum <"$UT_DIR/backup/files/mnt/us/documents/${prefix}app.sh" | cut -c1-32)"
    fi
    ut_check "/mnt/us/update-test/$UT_APP removed" k "! test -e /mnt/us/update-test/$UT_APP"
    # shellcheck disable=SC2086
    ut_meta_cmp version repos update_ls $UT_META_KEYS
    echo "info kdev checkup:"
    if (cmd_checkup) >"$UT_RUN/checkup.txt" 2>&1; then
        sed 's/^/info   /' "$UT_RUN/checkup.txt"; ut_ok "kdev checkup"
    else
        sed 's/^/info   /' "$UT_RUN/checkup.txt"; ut_bad "kdev checkup"
    fi
    if (( UT_FAILS == 0 )); then
        mv "$UT_DIR/backup" "$UT_DIR/backup-restored-$UT_STAMP"
        rm -f "$UT_DIR/plan" "$UT_DIR/settings.test"
        ut_info "saved state moved to $UT_DIR/backup-restored-$UT_STAMP"
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------- main

# ut_ui_wait: the user interface runs (framework), at most 180 s; prints
# the X restart counter of the firmware.
ut_ui_wait() {
    local n=0 ui
    while :; do
        ui=$(k "if initctl status framework 2>/dev/null | grep -q start/running && initctl status lab126_gui 2>/dev/null | grep -q start/running; then echo up; else echo down; fi" 2>/dev/null)
        [[ $ui == down ]] || break
        (( n == 0 )) && echo "info waiting for the user interface of the Kindle" >&2
        (( n >= 36 )) && { echo "info the user interface does not run" >&2; break; }
        sleep 5
        n=$((n + 1))
    done
    [[ -n $ui ]] && k "cat /var/run/upstart/x.restarts 2>/dev/null || echo 0"
}

UT_RESULTS=()
# ut_run STEP: one step with the device lock, its time and result. A crash
# of X during the step (the firmware's counter x.restarts grew) is a FAIL:
# the user interface restarted under the test.
ut_run() {
    local step=$1 fn rc=0 t0
    case $step in check) fn=ut_check_step ;; *) fn=ut_$step ;; esac
    echo "== $UT_APP $step ($(date +%H:%M:%S))"
    ut_lock || { UT_RESULTS+=("$step FAIL (device lock)"); return 1; }
    t0=$(date +%s)
    (
        UT_FAILS=0 UT_T0=$t0
        [[ $step == setup ]] || ut_plan_load || exit 1
        xr0=$(ut_ui_wait)
        "$fn"
        r=$?
        xr1=$(k "cat /var/run/upstart/x.restarts 2>/dev/null || echo 0")
        if [[ $xr0 =~ ^[0-9]+$ && $xr1 =~ ^[0-9]+$ ]] && (( xr1 > xr0 )); then
            ut_bad "X crashed during the step (x.restarts $xr0 -> $xr1; kdev checkup, /mnt/us/kindle-devkit/crash-*.log)"
            r=1
        fi
        exit "$r"
    ) || rc=$?
    ut_unlock
    local res=PASS
    (( rc == 0 )) || res=FAIL
    echo "== $UT_APP $step: $res in $(( $(date +%s) - t0 ))s"
    UT_RESULTS+=("$step $res $(( $(date +%s) - t0 ))s")
    return "$rc"
}

ut_all() {
    local rc=0 r
    if ut_run setup && ut_run check && ut_run install; then
        ut_run downgrade || rc=1
    else
        rc=1
    fi
    if [[ -f $UT_DIR/backup/meta.txt ]]; then ut_run restore || rc=1; else UT_RESULTS+=("restore skipped (nothing saved)"); fi
    echo "== summary $UT_APP (run $UT_STAMP, files $UT_RUN)"
    for r in "${UT_RESULTS[@]}"; do echo "   $r"; done
    if (( rc == 0 )); then echo "== PASS"; else echo "== FAIL"; fi
    return "$rc"
}

cmd_update_test() {
    local app="" step="" here
    UT_REPO=${KDEV_UPDATE_TEST_REPO:-}
    UT_SHOTS=${KDEV_UPDATE_TEST_SHOTS:-}
    UT_TO_ARG=""
    while (( $# )); do
        case $1 in
            --repo|--shots|--to)
                [[ $# -ge 2 && -n $2 ]] || ut_die "$UT_USAGE"
                case $1 in --repo) UT_REPO=$2 ;; --shots) UT_SHOTS=$2 ;; --to) UT_TO_ARG=$2 ;; esac
                shift 2 ;;
            -h|--help) echo "$UT_USAGE"; return 0 ;;
            -*) ut_die "$UT_USAGE" ;;
            *)
                if [[ -z $app ]]; then app=$1; elif [[ -z $step ]]; then step=$1; else ut_die "$UT_USAGE"; fi
                shift ;;
        esac
    done
    [[ $app =~ ^[a-z0-9][a-z0-9-]*$ ]] || ut_die "$UT_USAGE"
    step=${step:-all}
    [[ " $UT_STEPS all " == *" $step "* ]] || ut_die "$UT_USAGE"
    [[ -z $UT_TO_ARG || $UT_TO_ARG =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ut_die "$UT_USAGE (VERSION: a.b.c)"
    here=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
    if [[ -z $UT_REPO ]]; then
        if [[ $app == kindle-devkit ]]; then UT_REPO=$here; else UT_REPO=$(dirname "$here")/$app; fi
    fi
    [[ $step != setup && $step != all ]] || [[ -d $UT_REPO ]] || ut_die "no checkout of $app at $UT_REPO (--repo DIR)"
    UT_APP=$app
    UT_DIR=${KDEV_UPDATE_TEST_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/kindle-devkit/update-test}/$app
    [[ -n $UT_SHOTS ]] || UT_SHOTS=$UT_DIR/shots
    UT_STAMP=$(date +%Y%m%d-%H%M%S)
    UT_RUN=$UT_DIR/runs/$UT_STAMP
    mkdir -p "$UT_RUN"
    trap ut_unlock EXIT
    if [[ $step == all ]]; then
        ut_all
    else
        ut_run "$step"
    fi
}
