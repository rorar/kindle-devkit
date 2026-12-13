# shellcheck shell=bash
# vm.sh - start, reach and stop one emulated Kindle (eink-emulator) for tests.
#
# Sourced by setup.sh and run.sh. The same file is in kindle-tailscale and
# kindle-devkit (tests/emulator/vm.sh); change both.
#
# Settings (environment):
#   KINDLE_EMU_CACHE  cache folder with the emulator, firmware and logs
#                     (default: ~/.cache/kindle-emu)
#   VM_NAME           instance name (set by the caller)
#   VM_SSH_PORT       host port for SSH (default: the first free even port
#                     from 4200; the next port is used for the second NIC)
#   VM_MEM_MAX        cgroup memory cap for QEMU (default: guest RAM of the
#                     model + 1 GiB, e.g. 1536M for 512 MB guests)
#   VM_TB_SIZE        TCG translation cache in MiB (default: 256; QEMU's own
#                     default of 1 GiB made QEMU grow to 1.6 GB RSS)
#   VM_SNAPSHOT       1 (default): all guest writes are thrown away at exit
#   VM_BIND_UNIT      systemd user unit that owns this run (a service sets
#                     it to its own name): QEMU's scope stops with that unit
#   LOG_DIR           where serial log copies, screenshots and outputs go
#
# The guest network is QEMU user mode with restrict=on: the guest reaches
# nothing outside the VM (no Internet, no LAN); only the host port forward
# for SSH works. vm_start refuses to start if it cannot restrict every NIC.

KINDLE_EMU_CACHE=${KINDLE_EMU_CACHE:-$HOME/.cache/kindle-emu}
EINK_DIR=${EINK_DIR:-$KINDLE_EMU_CACHE/eink-emulator}
VM_TB_SIZE=${VM_TB_SIZE:-256}
VM_SNAPSHOT=${VM_SNAPSHOT:-1}
VM_KEY=$EINK_DIR/build/ssh/id_ed25519
VM_PID=""
VM_PORT_FD=""

# Firmware rows: firmware.tsv of the repository, then the rows that
# "matrix.py nightly" pinned on this machine (never in the repository).
FIRMWARE_AUTO=${FIRMWARE_AUTO:-$KINDLE_EMU_CACHE/firmware-auto.tsv}

# fw_rows: every row (tab-separated), the repository's first; a key that
# is in both files counts once. The second file need not exist.
fw_rows() {
    local f
    for f in "$FIRMWARE_TSV" "$FIRMWARE_AUTO"; do
        [ -f "$f" ] && cat "$f"
    done | awk -F'\t' '!/^#/ && NF && !seen[$1]++'
    return 0
}

# fw_row KEY: the line of KEY, empty if there is none.
fw_row() {
    fw_rows | awk -F'\t' -v k="$1" '$1 == k'
}

# free_port sets VM_PORT_FREE to the first even port from 4200 on where
# this and the next port are free on 127.0.0.1. A lock file per port, held
# while this shell lives, keeps two parallel runs from taking the same port.
free_port() {
    local p fd
    mkdir -p "$KINDLE_EMU_CACHE/ports"
    for p in $(seq 4200 2 4398); do
        exec {fd}>"$KINDLE_EMU_CACHE/ports/$p.lock"
        if flock -n "$fd"; then
            if ! ss -Hltn "( sport = :$p or sport = :$((p + 1)) )" 2>/dev/null | grep -q .; then
                VM_PORT_FREE=$p
                VM_PORT_FD=$fd
                return 0
            fi
            flock -u "$fd"
        fi
        exec {fd}>&-
    done
    return 1
}

# vm_use KEY selects the instance of a firmware.tsv row and locks it, so
# two runs never boot the same disk at once. The emulator does not allow
# dots in names: the instance of "pw4-5.18.1" is "pw4-5_18_1".
vm_use() {
    # shellcheck disable=SC2034 # VM_ROW is read by run.sh
    VM_ROW=$1
    VM_NAME=${1//./_}
    VM_MDIR=$EINK_DIR/machines/$VM_NAME
    VM_SERIAL=$VM_MDIR/$VM_NAME.serial.log
    [ -f "$VM_MDIR/machine.json" ] || { echo "vm: no instance $VM_NAME (run tests/emulator/setup.sh $VM_NAME)" >&2; return 1; }
    exec 9>"$VM_MDIR/.test-lock"
    flock -n 9 || { echo "vm: instance $VM_NAME is in use by another run" >&2; return 1; }
    if [ -n "${VM_SSH_PORT_FIXED:-}" ]; then
        VM_SSH_PORT=$VM_SSH_PORT_FIXED
    else
        free_port || { echo "vm: no free port" >&2; return 1; }
        VM_SSH_PORT=$VM_PORT_FREE
    fi
    VM_WIFI_PORT=$((VM_SSH_PORT + 1))
    VM_CAP=${VM_MEM_MAX:-$(python3 -I -c 'import json,sys
model = json.load(open(sys.argv[1]))["model"]
mem = json.load(open(sys.argv[2]))[model]["memory"]
mb = int(mem[:-1]) * (1024 if mem.endswith("G") else 1)
print(f"{mb + 1024}M")' "$VM_MDIR/machine.json" "$EINK_DIR/models.json" 2>/dev/null || echo 2048M)}
}

# vm_ssh CMD... runs CMD as root in the guest (busybox ash).
vm_ssh() {
    ssh -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=10 \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -i "$VM_KEY" -p "$VM_SSH_PORT" root@127.0.0.1 "$@"
}

# vm_put LOCAL REMOTE copies one file into the guest (no sftp; cat over ssh).
vm_put() {
    vm_ssh "mkdir -p '$(dirname "$2")' && cat > '$2'" <"$1"
}

vm_qmp() {
    python3 -I "$EINK_DIR/scripts/eink-qmp.py" --socket "$VM_SOCK_DIR/q.sock" "$@"
}

# vm_screenshot FILE (.png or .ppm)
vm_screenshot() {
    vm_qmp screendump "$1" >/dev/null 2>&1
}

# vm_start boots the instance in the background.
vm_start() {
    local cmd nics
    mkdir -p "$LOG_DIR"
    cmd=$(cd "$EINK_DIR" && python3 ./eink run "$VM_NAME" --headless --serial-socket \
        --qmp-socket --ssh-port "$VM_SSH_PORT" --wifi-ssh-port "$VM_WIFI_PORT" --dry-run) || return 1
    cmd=$(printf '%s' "$cmd" | sed -e 's/-netdev user,id=\([a-z0-9]*\),/-netdev user,id=\1,restrict=on,/g')
    nics=$(printf '%s' "$cmd" | grep -o -- '-netdev user,' | wc -l)
    if [ "$nics" -eq 0 ] || [ "$(printf '%s' "$cmd" | grep -o 'restrict=on' | wc -l)" -ne "$nics" ]; then
        echo "vm: could not restrict the network" >&2
        return 1
    fi
    # Unix socket paths must be shorter than 108 bytes; a long cache path
    # makes the emulator's own paths too long. Use a short runtime folder;
    # the checksum of the cache path keeps two caches apart.
    VM_SOCK_DIR=${XDG_RUNTIME_DIR:-/tmp}/kemu-$(printf '%s' "$KINDLE_EMU_CACHE" | cksum | cut -d' ' -f1)-$VM_NAME
    mkdir -p "$VM_SOCK_DIR"
    rm -f "$VM_SOCK_DIR/q.sock" "$VM_SOCK_DIR/s.sock"
    cmd=$(printf '%s' "$cmd" | sed -e "s|path=[^,]*\.serial\.sock,|path=$VM_SOCK_DIR/s.sock,|" \
        -e "s|-qmp unix:[^,]*\.qmp\.sock,|-qmp unix:$VM_SOCK_DIR/q.sock,|")
    # A smaller translation cache: keep the model's -accel options, set tb-size.
    case "$cmd" in
        *"-accel tcg"*)
            cmd=$(printf '%s' "$cmd" | sed -e "s/tb-size=[0-9]*/tb-size=$VM_TB_SIZE/" \
                -e "/tb-size=/!s/-accel tcg\([^ ]*\)/-accel tcg\1,tb-size=$VM_TB_SIZE/")
            ;;
        *) cmd="$cmd -accel tcg,tb-size=$VM_TB_SIZE" ;;
    esac
    [ "$VM_SNAPSHOT" = 1 ] && cmd="$cmd -snapshot"
    printf '%s\n' "$cmd" >"$LOG_DIR/qemu-cmd.txt"
    VM_T0=$(date +%s)
    local scope=0
    command -v systemd-run >/dev/null 2>&1 && systemd-run --user --scope -q true 2>/dev/null && scope=1
    # systemd-run reads C escapes in -p values: a unit name with "\x2d"
    # (an escaped path, as in the nightly service) needs its "\" doubled.
    local bind=${VM_BIND_UNIT:-}
    bind=${bind//\\/\\\\}
    (
        # QEMU must not inherit the lock files of this shell: a QEMU that
        # outlives its runner would keep the instance and the port locked.
        exec 7>&- 8>&- 9>&-
        [ -z "$VM_PORT_FD" ] || exec {VM_PORT_FD}>&-
        if [ "$scope" = 1 ]; then
            # shellcheck disable=SC2086
            exec systemd-run --user --scope -q -p MemoryMax="$VM_CAP" -p MemorySwapMax=0 \
                ${bind:+-p BindsTo="$bind"} $cmd
        fi
        # shellcheck disable=SC2086
        exec $cmd
    ) >"$LOG_DIR/qemu.out" 2>&1 &
    VM_PID=$!
}

vm_alive() {
    [ -n "$VM_PID" ] && kill -0 "$VM_PID" 2>/dev/null
}

# vm_death_reason: why QEMU is gone (the memory cap shows as "Killed").
vm_death_reason() {
    local rc
    wait "$VM_PID" 2>/dev/null
    rc=$?
    if [ "$rc" = 137 ]; then
        echo "QEMU got SIGKILL (memory cap $VM_CAP, or OOM)"
    else
        echo "QEMU exited with $rc: $(tail -n 1 "$LOG_DIR/qemu.out" 2>/dev/null)"
    fi
}

# vm_wait_ssh SECONDS
vm_wait_ssh() {
    local deadline=$(($(date +%s) + $1))
    while [ "$(date +%s)" -lt "$deadline" ]; do
        vm_alive || { echo "vm: QEMU exited" >&2; return 1; }
        vm_ssh true 2>/dev/null && return 0
        sleep 2
    done
    return 1
}

# vm_wait_guest SECONDS COND: wait until the shell condition COND is true in the guest.
vm_wait_guest() {
    local deadline=$(($(date +%s) + $1))
    while [ "$(date +%s)" -lt "$deadline" ]; do
        vm_alive || { echo "vm: QEMU exited" >&2; return 1; }
        vm_ssh "$2" >/dev/null 2>&1 && return 0
        sleep 3
    done
    return 1
}

VM_FRAMEWORK_UP='initctl status framework 2>/dev/null | grep -q running && [ -n "$(lipc-get-prop com.lab126.appmgrd activeApp 2>/dev/null)" ]'

# vm_boot: start and wait for the framework (the state a user sees).
vm_boot() {
    vm_start || return 1
    vm_wait_ssh "${VM_SSH_WAIT:-400}" || return 1
    VM_SSH_S=$(($(date +%s) - VM_T0))
    vm_wait_guest "${VM_FRAMEWORK_WAIT:-900}" "$VM_FRAMEWORK_UP" || return 1
    VM_READY_S=$(($(date +%s) - VM_T0))
    echo "vm: $VM_NAME ssh after ${VM_SSH_S}s, framework and appmgrd after ${VM_READY_S}s"
}

# vm_wait_reboot SECONDS UPTIME_BEFORE: wait until the guest uptime is
# smaller than before (the reboot happened) and the framework is up again.
vm_wait_reboot() {
    local deadline=$(($(date +%s) + $1)) now
    while [ "$(date +%s)" -lt "$deadline" ]; do
        vm_alive || return 1
        now=$(vm_ssh 'cut -d. -f1 /proc/uptime' 2>/dev/null)
        [ -n "$now" ] && [ "$now" -lt "$2" ] && break
        sleep 3
    done
    vm_wait_guest 600 "$VM_FRAMEWORK_UP"
}

# vm_reboot: guest reboot inside the same QEMU (keeps the -snapshot overlay).
vm_reboot() {
    local up
    up=$(vm_ssh 'cut -d. -f1 /proc/uptime')
    vm_ssh 'sync; reboot' >/dev/null 2>&1
    vm_wait_reboot 600 "$up"
}

# vm_stop: sync (for a persistent run) and end QEMU. Every step may fail
# (a guest that never booted has no SSH and perhaps no QMP socket); the
# function always returns 0 and never leaves a QEMU behind, also under
# "set -e" and in an EXIT trap.
vm_stop() {
    local n=0
    if vm_alive; then
        [ "$VM_SNAPSHOT" = 1 ] || vm_ssh 'sync; sync' >/dev/null 2>&1 || true
        vm_qmp quit >/dev/null 2>&1 || true
        while vm_alive && [ "$n" -lt 20 ]; do sleep 1; n=$((n + 1)); done
        if vm_alive; then kill "$VM_PID" 2>/dev/null || true; fi
        n=0
        while vm_alive && [ "$n" -lt 5 ]; do sleep 1; n=$((n + 1)); done
        if vm_alive; then kill -9 "$VM_PID" 2>/dev/null || true; fi
    fi
    if [ -n "${VM_SERIAL:-}" ] && [ -f "$VM_SERIAL" ] && [ -n "$VM_PID" ]; then
        cp -f "$VM_SERIAL" "$LOG_DIR/serial-$VM_NAME.log" 2>/dev/null || true
    fi
    VM_PID=""
    return 0
}
