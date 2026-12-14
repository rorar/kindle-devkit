# shellcheck shell=bash
# harness.sh - assertions, package build and KPM helpers for run.sh.
#
# Sourced by run.sh after vm.sh. The same file is in kindle-tailscale and
# kindle-devkit (tests/emulator/harness.sh); change both.

KPM=/var/local/kmc/bin/kpm
LAUNCHER_ID=tech.hackerdude.shell_integration.launcher

# ---------------------------------------------------------------- output

say() { printf '%s\n' "$*" | tee -a "$LOG_DIR/run.log"; }

# check DESCRIPTION GUEST_SHELL_CONDITION: one assertion in the guest.
check() {
    local desc=$1
    shift
    if vm_ssh "$*" >>"$SC_LOG" 2>&1; then
        say "    ok    $desc"
    else
        say "    FAIL  $desc"
        SC_FAILS=$((SC_FAILS + 1))
    fi
}

# hcheck DESCRIPTION HOST_COMMAND...: one assertion on the host.
hcheck() {
    local desc=$1
    shift
    if "$@" >>"$SC_LOG" 2>&1; then
        say "    ok    $desc"
    else
        say "    FAIL  $desc"
        SC_FAILS=$((SC_FAILS + 1))
    fi
}

info() { say "    info  $*"; }

# g CMD: run CMD in the guest, output into the scenario log and stdout.
# The output goes to a file first and is read after the command ended, so a
# background process that keeps stdout open cannot block the test.
g() {
    vm_ssh "( $* ) >/tmp/g.out 2>&1 </dev/null; cat /tmp/g.out" 2>&1 | tee -a "$SC_LOG"
}

# ---------------------------------------------------------------- packages

# build_tree REPO DIR: copy the working tree (tracked and new files that are
# not ignored, with uncommitted changes) to DIR and run tools/build.sh there.
# Prints the path of the .kpkg.
build_tree() {
    local repo=$1 dir=$2
    rm -rf "$dir"
    mkdir -p "$dir"
    (cd "$repo" && git ls-files -z --cached --others --exclude-standard |
        while IFS= read -r -d '' f; do [ -e "$f" ] && printf '%s\0' "$f"; done |
        tar --null -T - -cf -) | tar -x -C "$dir" || return 1
    (cd "$dir" && sh tools/build.sh >"$dir.build.log" 2>&1) || return 1
    ls "$dir"/dist/*.kpkg
}

# repack IN.kpkg OUT.kpkg [VERSION [MODE]]: same files, member names without
# the leading "./" (KPM 0.2.2 only finds "manifest.json" or "/manifest.json").
# With VERSION (a.b.c) the copy's manifest.json gets that version. MODE
# makes a version for the self-update tests of the app kit:
#   broken      install.sh ends with 1 at once (KPM removes it again)
#   dead        app/api.sh exits at once (the app server never answers)
#   startlogic  a line more in start_daemon of launch.sh (kindle-tailscale:
#               the start logic changed, tailscaled must start again)
repack() {
    local d
    d=$(mktemp -d "$WORK/repack.XXXX")
    tar -xzf "$1" -C "$d" || return 1
    if [ -n "${3:-}" ]; then
        python3 -I -c 'import json,sys
p=sys.argv[1]; m=json.load(open(p)); m["version"]=[int(x) for x in sys.argv[2].split(".")]
json.dump(m,open(p,"w"),indent=2)' "$d/manifest.json" "$3" || return 1
    fi
    case "${4:-}" in
        "") ;;
        broken) sed -i '2i echo "test: this install.sh fails on purpose"; exit 1' "$d/install.sh" ;;
        dead) printf 'exit 1\n' >"$d/app/api.sh" ;;
        startlogic) sed -i 's/^start_daemon() {$/start_daemon() {\n    : start logic of a test version/' "$d/launch.sh" ;;
        *) echo "repack: unknown mode $4" >&2; return 1 ;;
    esac
    (cd "$d" && find . -mindepth 1 | sed 's,^\./,,' | LC_ALL=C sort |
        tar --no-recursion --owner=0 --group=0 --numeric-owner -T - -czf "$2") || return 1
    rm -rf "$d"
}

# make_repo DIR REPO_ID KPKG...: KPM manifest_version 2 repository with one
# package and one artifact per KPKG (all of the same package), and a
# changes-VERSION.txt for each (what is new, for the app's update check).
make_repo() {
    local dir=$1 rid=$2
    shift 2
    mkdir -p "$dir"
    cp "$@" "$dir/"
    python3 -I - "$dir" "$rid" "$@" <<'EOF'
import json, sys, tarfile, os
d, rid, kpkgs = sys.argv[1], sys.argv[2], sys.argv[3:]
pkgs = {}
for k in kpkgs:
    name = os.path.basename(k)
    with tarfile.open(os.path.join(d, name)) as t:
        member = next(m for m in t.getmembers() if m.name.lstrip("./") == "manifest.json")
        pkg = json.load(t.extractfile(member))
    entry = pkgs.setdefault(pkg["id"], {"name": pkg["name"], "author": pkg["author"],
                                        "description": pkg["description"], "artifacts": []})
    entry["artifacts"].append({"url": name, "version": pkg["version"],
                               "dependencies": pkg.get("dependencies", []),
                               "supported_platforms": pkg["supported_platforms"]})
    v = ".".join(map(str, pkg["version"]))
    with open(os.path.join(d, "changes-%s.txt" % v), "w") as f:
        f.write("Test version %s\n\n- built for the emulator tests\n" % v)
repo = {"manifest_version": 2, "id": rid, "name": rid, "description": "test repo", "packages": pkgs}
json.dump(repo, open(os.path.join(d, "manifest.v2.json"), "w"), indent=2)
EOF
}

manifest_version() { # MANIFEST.json -> a.b.c
    python3 -I -c 'import json,sys; print(".".join(map(str,json.load(open(sys.argv[1]))["version"])))' "$1"
}

# upload_repos: all test repositories to /mnt/us/test-repos in the guest.
upload_repos() {
    tar -C "$WORK/repos" -cf - . | vm_ssh 'rm -rf /mnt/us/test-repos; mkdir -p /mnt/us/test-repos && tar -xf - -C /mnt/us/test-repos'
}

# kpm_use REPO: make this test repository the only extra one and update.
kpm_use() {
    local r all
    all=$(ls "$WORK/repos")
    vm_ssh "for r in $(for r in $all; do printf 't-%s ' "$r"; done); do $KPM -y remove-repo \$r >/dev/null 2>&1; done
$KPM -y add-repo file:///mnt/us/test-repos/$1/manifest.v2.json >/dev/null 2>&1 && $KPM update >/dev/null 2>&1; true"
}

# kpm_version: version of the guest's KPM (a.b.c), empty if unknown.
kpm_version() {
    vm_ssh "$KPM version 2>&1" | grep -o '[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*' | tail -1
}

# version_ge A B: A >= B for dotted numbers.
version_ge() {
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$2" ]
}

# ---------------------------------------------------------------- app updates

# Helpers for the self-update scenarios of the app kit (kit 3).
# upd_get APP KEY: a value of the update state of APP in the guest.
upd_get() {
    vm_ssh "sed -n 's/^$2=//p' /mnt/us/$1/update/state 2>/dev/null | tail -n 1"
}

# upd_wait APP SECONDS: until the updater of APP ended (no update.pid with a
# running process). 1 if it still runs.
upd_wait() {
    vm_wait_guest "$2" "p=\$(cat /tmp/$1/update.pid 2>/dev/null); [ -z \"\$p\" ] || ! kill -0 \"\$p\" 2>/dev/null"
}

# tile_is APP PREFIX STATE: the library entry PREFIXapp.sh has the icon of
# STATE (none: the package's own tile).
tile_is() {
    local src=/mnt/us/kmc/kpm/packages/$1/scriptlets/badges/$3.icon
    [ "$3" = none ] && src=/mnt/us/kmc/kpm/packages/$1/scriptlets/$2app.sh
    vm_ssh "[ \"\$(grep '^# Icon:' /mnt/us/documents/$2app.sh)\" = \"\$(grep '^# Icon:' $src)\" ]"
}

# library_shot FILE: the library as a user sees it (a screenshot).
library_shot() {
    vm_ssh "lipc-set-prop com.lab126.appmgrd start 'app://com.lab126.booklet.home/?viewRequest=VIEW_REQUEST_ID_LIBRARY' >/dev/null 2>&1; true"
    sleep 15
    vm_screenshot "$1"
}

# ---------------------------------------------------------------- launcher

# launcher_tap SCRIPTLET: open a scriptlet of documents/ the way the library
# does: appmgrd starts the sh_integration launcher of the jailbreak with the
# file. The launcher runs it with gandalf su and waits for that child.
launcher_tap() {
    vm_ssh "lipc-set-prop com.lab126.appmgrd start 'app://$LAUNCHER_ID/mnt/us/documents/$1'"
}

# launcher_child: the PIDs of processes that run SCRIPTLET for the launcher
# (the su shell, the script shell and the fbink reader of its output).
launcher_procs() {
    vm_ssh "ps -ef 2>/dev/null | grep -v grep | grep -e 'documents/$1' -e 'fbink -y 5 -r' || true"
}

# launcher_wait_done SCRIPTLET SECONDS: 0 if every process of the run ended
# within SECONDS.
launcher_wait_done() {
    local deadline=$(($(date +%s) + $2))
    while [ "$(date +%s)" -lt "$deadline" ]; do
        [ -z "$(launcher_procs "$1")" ] && return 0
        sleep 2
    done
    return 1
}

# ---------------------------------------------------------------- runner

run_scenario() {
    local name=$1 t0 dt
    SC_FAILS=0
    SC_LOG=$LOG_DIR/$VM_ROW/$name.log
    mkdir -p "$LOG_DIR/$VM_ROW"
    say "== $VM_ROW $name"
    t0=$(date +%s)
    if vm_alive; then
        "sc_$name"
    else
        say "    FAIL  VM not running"
        SC_FAILS=1
    fi
    dt=$(($(date +%s) - t0))
    if ! vm_alive; then
        # Not the package's fault: record it apart, the matrix retries it.
        printf '%-12s %-14s INFRA %4ss (%s)\n' "$VM_ROW" "$name" "$dt" "$(vm_death_reason)" | tee -a "$SUMMARY"
        FAILED=$((FAILED + 1))
        return
    fi
    if [ "$SC_FAILS" -eq 0 ]; then
        printf '%-12s %-14s PASS %4ss\n' "$VM_ROW" "$name" "$dt" | tee -a "$SUMMARY"
    else
        printf '%-12s %-14s FAIL %4ss (%s failed checks)\n' "$VM_ROW" "$name" "$dt" "$SC_FAILS" | tee -a "$SUMMARY"
        FAILED=$((FAILED + 1))
    fi
}

# fact NAME VALUE: one line for facts.txt of the running instance.
fact() { echo "$1=$2" >>"$FACTS"; }

# run_machine NAME SCENARIOS...: boot NAME with -snapshot, run, stop.
run_machine() {
    local name=$1 s
    shift
    vm_use "$name" || { printf '%-12s %-14s INFRA (instance missing or busy)\n' "$name" "-" | tee -a "$SUMMARY"; FAILED=$((FAILED + 1)); return; }
    machine_facts "$name"
    say "== boot $name (port $VM_SSH_PORT)"
    if ! vm_boot >>"$LOG_DIR/run.log" 2>&1; then
        vm_stop
        printf '%-12s %-14s INFRA (boot did not reach the framework)\n' "$name" "-" | tee -a "$SUMMARY"
        FAILED=$((FAILED + 1))
        exec 9>&-
        return
    fi
    say "   booted: ssh ${VM_SSH_S}s, framework ${VM_READY_S}s"
    upload_repos || say "   upload of the test repositories failed"
    mkdir -p "$LOG_DIR/$name"
    vm_screenshot "$LOG_DIR/$name/home.png"
    GUEST_KPM=$(kpm_version)
    FACTS=$LOG_DIR/$name/facts.txt
    {
        echo "boot_seconds=$VM_READY_S"
        echo "kpm=$GUEST_KPM"
        vm_ssh 'echo "build=$(head -1 /etc/version.txt)"; echo "kernel=$(cat /proc/version)"
echo "config_tun=$(zcat /proc/config.gz 2>/dev/null | grep -E "^CONFIG_TUN=|CONFIG_TUN is not set")"
echo "dev_net_tun=$(ls -l /dev/net/tun 2>&1)"
echo "busybox=$(busybox 2>&1 | head -1)"'
        # The state and options of / after boot, before any scenario, and
        # how the firmware's mntroot reads that state (old firmware greps
        # "ro" anywhere in the options; see mntroot-grep-ro in known-quirks.tsv).
        vm_ssh 'sh -s' <<'FACTS'
awk '$2 == "/" { o = $4 } END { split(o, a, ","); print "root_boot=" a[1]; print "root_opts=" o }' /proc/mounts
if grep -q "grep 'ro'" /usr/sbin/mntroot 2>/dev/null; then echo mntroot_test=grep-ro; else echo mntroot_test=first-field; fi
FACTS
    } >"$FACTS" 2>/dev/null
    for s in "$@"; do
        if ! vm_alive; then
            printf '%-12s %-14s INFRA    0s (not run: VM is gone)\n' "$VM_ROW" "$s" | tee -a "$SUMMARY"
            continue
        fi
        run_scenario "$s"
    done
    vm_stop
    exec 9>&-
}
