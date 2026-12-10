#!/usr/bin/env bash
# setup.sh - prepare the Kindle emulator for tests/emulator/run.sh.
#
#   tests/emulator/setup.sh               tools + the two Paperwhite 4 baselines
#   tests/emulator/setup.sh KEY...        tools + these instances (firmware.tsv)
#   tests/emulator/setup.sh --tools       only emulator, QEMU and KindleTool
#   tests/emulator/setup.sh --list        the instances of firmware.tsv
#
# Everything goes to KINDLE_EMU_CACHE (default ~/.cache/kindle-emu), never
# into the repository: the emulator checkout with its QEMU build, KindleTool,
# Amazon's firmware packages, jb.sh, the disk images and the test logs.
# Nothing of it is published; the firmware is Amazon's.
#
# Pinned sources (a download that does not match is deleted, nothing is used):
#   eink-emulator  github.com/katadelos/eink-emulator, commit EINK_COMMIT.
#                  It has no license file, so this project copies none of its
#                  code; it is fetched and run as an external tool.
#   QEMU fork      github.com/katadelos/qemu, the submodule commit of that
#                  eink-emulator commit (QEMU_COMMIT, checked).
#   KindleTool     github.com/NiLuJe/KindleTool (GPL-3.0), commit KT_COMMIT,
#                  only if no kindletool is on PATH. Imports the firmware.
#   firmware       Amazon's update packages: URL and SHA-256 in firmware.tsv
#                  (and in $KINDLE_EMU_CACHE/firmware-auto.tsv for rows that
#                  "matrix.py nightly" pinned on this machine).
#                  "matrix.py pin" adds a row only after the download matched
#                  the MD5 of the FTVDB record of the same package.
#   jb.sh          KindleModding jb.sh 2.6.0 release asset, SHA-256 below
#                  (GitHub's asset digest). The emulator itself pins 2.2.1.
#
# Each instance is booted once without -snapshot so that the jailbreak is
# stored in its disk overlay (file .baseline-ok marks it as ready). run.sh
# boots it with -snapshot, so every run starts from this same state.
# Run time: tools about 6 min (QEMU build), each instance 3-8 min plus the
# firmware download.
#
# KINDLE_EMU_KEEP_BIN=0 deletes the downloaded .bin after the import.

set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KINDLE_EMU_CACHE=${KINDLE_EMU_CACHE:-$HOME/.cache/kindle-emu}
EINK_DIR=$KINDLE_EMU_CACHE/eink-emulator
export VM_SNAPSHOT=0
LOG_DIR=${EMU_LOG_DIR:-$KINDLE_EMU_CACHE/logs/setup/$(date +%Y%m%d-%H%M%S)-$$}
# shellcheck source=vm.sh
. "$HERE/vm.sh"

EINK_REPO=https://github.com/katadelos/eink-emulator.git
EINK_COMMIT=a991abe423b6f01eb46abe8b36aa759d77ff5d56
QEMU_REPO=https://github.com/katadelos/qemu.git
QEMU_COMMIT=8e2b371ddf45231f499e320dff6cc53e16847952
KT_REPO=https://github.com/NiLuJe/KindleTool.git
KT_COMMIT=f31462807b2d50c6ecf2ab4357446b14b882068b
JBSH_URL=https://github.com/KindleModding/jb.sh/releases/download/v2.6.0/jb.sh
JBSH_SHA256=6af197346ba6cb43352f240324456255065d95cc6d000cda5b1d2d33816c3420
FIRMWARE_TSV=$HERE/firmware.tsv
DEFAULT_MACHINES="pw4-5.18.1-jb260 pw4-5.18.1"

say() { printf 'setup: %s\n' "$*"; }
die() { printf 'setup: error: %s\n' "$*" >&2; exit 1; }

need() {
    local t missing=""
    for t in "$@"; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
    [ -z "$missing" ] || die "missing on PATH:$missing"
}

# row KEY: the firmware line of KEY (tab-separated), see vm.sh.
row() {
    fw_row "$1"
}

field() { # LINE N
    printf '%s\n' "$1" | cut -f"$2"
}

# fetch URL DIR FILE SHA256: download into its own folder, check, keep.
fetch() {
    local url=$1 dir=$2 file=$3 sum=$4
    mkdir -p "$dir"
    if [ -f "$dir/$file" ] && [ "$(sha256sum "$dir/$file" | cut -d' ' -f1)" = "$sum" ]; then
        return 0
    fi
    say "download $url"
    curl -fsSL --retry 3 -C - -o "$dir/$file.part" "$url" || die "download failed: $url"
    if [ "$(sha256sum "$dir/$file.part" | cut -d' ' -f1)" != "$sum" ]; then
        rm -f "$dir/$file.part"
        die "SHA-256 mismatch: $url"
    fi
    mv "$dir/$file.part" "$dir/$file"
}

setup_emulator() {
    need git python3 ninja cc make pkg-config ssh ssh-keygen curl sha256sum mke2fs debugfs e2fsck flock ss
    exec 8>"$KINDLE_EMU_CACHE/.tools.lock"
    flock 8
    if [ ! -d "$EINK_DIR/.git" ]; then
        say "clone eink-emulator"
        git clone -q "$EINK_REPO" "$EINK_DIR"
    fi
    if [ "$(git -C "$EINK_DIR" rev-parse HEAD)" != "$EINK_COMMIT" ]; then
        git -C "$EINK_DIR" fetch -q origin "$EINK_COMMIT" 2>/dev/null || git -C "$EINK_DIR" fetch -q origin
        git -C "$EINK_DIR" -c advice.detachedHead=false checkout -q "$EINK_COMMIT"
    fi
    # The submodule URL in .gitmodules is SSH; use HTTPS (no GitHub key needed).
    git -C "$EINK_DIR" config submodule.qemu.url "$QEMU_REPO"
    if [ "$(git -C "$EINK_DIR/qemu" rev-parse HEAD 2>/dev/null)" != "$QEMU_COMMIT" ]; then
        say "fetch the QEMU fork (depth 1)"
        git -C "$EINK_DIR" submodule update --init --depth 1 qemu
    fi
    [ "$(git -C "$EINK_DIR/qemu" rev-parse HEAD)" = "$QEMU_COMMIT" ] || die "QEMU submodule is not $QEMU_COMMIT"
    if [ ! -x "$EINK_DIR/qemu/build/qemu-system-arm" ] || [ ! -x "$EINK_DIR/qemu/build/qemu-system-aarch64" ]; then
        say "build QEMU (a few minutes; log $LOG_DIR/qemu-build.log)"
        (
            cd "$EINK_DIR/qemu"
            # Without LTO and with -j3: the default build needs more memory
            # than a busy desktop has.
            [ -f build/build.ninja ] || ./configure --target-list=arm-softmmu,aarch64-softmmu \
                --disable-docs --disable-werror --enable-slirp --disable-pvg \
                -Dforce_fallback_for=slirp -Dqom_cast_debug=false -Db_lto=false
            ninja -C build -j"${EMU_BUILD_JOBS:-3}" qemu-system-arm qemu-system-aarch64 qemu-img
        ) >"$LOG_DIR/qemu-build.log" 2>&1 || die "QEMU build failed, see $LOG_DIR/qemu-build.log"
    fi
    setup_kindletool
    flock -u 8
}

setup_kindletool() {
    if command -v kindletool >/dev/null 2>&1; then return 0; fi
    local src=$KINDLE_EMU_CACHE/src/KindleTool
    if [ ! -x "$KINDLE_EMU_CACHE/bin/kindletool" ]; then
        say "build KindleTool $KT_COMMIT (needs the libarchive and nettle headers)"
        mkdir -p "$KINDLE_EMU_CACHE/src"
        [ -d "$src/.git" ] || git clone -q "$KT_REPO" "$src"
        git -C "$src" -c advice.detachedHead=false checkout -q "$KT_COMMIT"
        make -C "$src" >"$LOG_DIR/kindletool-build.log" 2>&1 ||
            die "KindleTool build failed, see $LOG_DIR/kindletool-build.log"
        mkdir -p "$KINDLE_EMU_CACHE/bin"
        cp "$src/KindleTool/Release/kindletool" "$KINDLE_EMU_CACHE/bin/kindletool"
    fi
}

# import_firmware MODEL VERSION URL SHA256: download if needed, import.
import_firmware() {
    local model=$1 version=$2 url=$3 sum=$4 file dir
    [ -d "$EINK_DIR/firmware/versions/$model/$version" ] && return 0
    file=$(basename "$url")
    dir=$KINDLE_EMU_CACHE/firmware/${file%.bin}
    fetch "$url" "$dir" "$file" "$sum"
    say "import $file for $model"
    # "eink download" takes a file in build/downloads if its MD5 matches the
    # FTVDB record, imports it as this version and deletes it there; a hard
    # link keeps our checked copy.
    local pkg
    pkg=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["ftvdb_package"])' \
        "$EINK_DIR/models.json" "$model")
    mkdir -p "$EINK_DIR/build/downloads"
    ln -f "$dir/$file" "$EINK_DIR/build/downloads/$pkg-$version.bin" 2>/dev/null ||
        cp "$dir/$file" "$EINK_DIR/build/downloads/$pkg-$version.bin"
    (cd "$EINK_DIR" && python3 ./eink download "$version" --model "$model") >"$LOG_DIR/import-$model-$version.log" 2>&1 ||
        die "import failed, see $LOG_DIR/import-$model-$version.log"
    grep -q '^Downloading' "$LOG_DIR/import-$model-$version.log" && die "eink downloaded $version again instead of using $file"
    [ -d "$EINK_DIR/firmware/versions/$model/$version" ] || die "import of $file did not give version $version"
    [ "${KINDLE_EMU_KEEP_BIN:-1}" = 1 ] || rm -f "$dir/$file"
}

profile_args() { # MODEL: --profile production if the model has profiles
    python3 -I -c 'import json,sys
m=json.load(open(sys.argv[1]))[sys.argv[2]]
print("--profile production" if m.get("device_profiles") else "")' "$EINK_DIR/models.json" "$1"
}

# run_jbsh260: jb.sh 2.6.0 in the running stock system; it reboots at the end.
run_jbsh260() {
    local dir=$KINDLE_EMU_CACHE/downloads/jbsh-2.6.0 up
    fetch "$JBSH_URL" "$dir" jb.sh "$JBSH_SHA256"
    vm_put "$dir/jb.sh" /mnt/us/jb.sh
    up=$(vm_ssh 'cut -d. -f1 /proc/uptime')
    say "run jb.sh 2.6.0 (it reboots the guest)"
    # umask 022 as on a device: the SSH login has 077, and jb.sh would then
    # create /var/local/kmc readable by root only; appmgrd (user framework)
    # could not start the library launcher.
    vm_ssh 'cd /mnt/us && umask 022 && (sh /mnt/us/jb.sh >/mnt/us/jb-run.log 2>&1 &) ; sleep 1' || true
    vm_wait_reboot 900 "$up" || die "guest did not come back after jb.sh"
}

create_machine() {
    local key=$1 line model version url sum jb
    line=$(row "$key")
    [ -n "$line" ] || die "unknown instance $key (see --list)"
    model=$(field "$line" 2)
    version=$(field "$line" 3)
    url=$(field "$line" 4)
    sum=$(field "$line" 5)
    jb=$(field "$line" 7)
    local inst=${key//./_}
    mkdir -p "$EINK_DIR/machines"
    exec 7>"$EINK_DIR/machines/.setup-$inst.lock"
    flock 7
    if [ -f "$EINK_DIR/machines/$inst/.baseline-ok" ]; then
        say "$key is ready"
        return 0
    fi
    case "$jb" in
        jbsh221|jbsh260) ;;
        *) die "$key: no jailbreak the emulator can apply ($jb)" ;;
    esac
    import_firmware "$model" "$version" "$url" "$sum"
    local jbarg=""
    [ "$jb" = jbsh221 ] && jbarg=--jbsh
    if [ -f "$EINK_DIR/machines/$inst/machine.json" ]; then
        (cd "$EINK_DIR" && python3 ./eink reset "$inst") >>"$LOG_DIR/create-$key.log" 2>&1
    else
        # shellcheck disable=SC2046
        (cd "$EINK_DIR" && python3 ./eink create "$inst" --model "$model" $(profile_args "$model") \
            --firmware "$version" $jbarg --no-opkg) >"$LOG_DIR/create-$key.log" 2>&1 ||
            die "create failed, see $LOG_DIR/create-$key.log"
    fi
    vm_use "$key"
    local t0
    t0=$(date +%s)
    say "first boot of $key"
    vm_boot >>"$LOG_DIR/boot-$key.log" 2>&1 || { vm_stop; die "boot of $key failed (no SSH or no framework in time), see $LOG_DIR"; }
    [ "$jb" = jbsh260 ] && run_jbsh260
    if ! vm_wait_guest 600 'test -x /var/local/kmc/bin/kpm && grep " /mnt/us " /proc/mounts | grep -qv noexec'; then
        vm_ssh 'cat /var/local/eink-addons/jbsh.log /mnt/us/jb-run.log 2>/dev/null | tail -40' >"$LOG_DIR/jailbreak-$key.log" 2>&1
        vm_stop
        die "$key: no jailbreak after the first boot (see $LOG_DIR/jailbreak-$key.log)"
    fi
    vm_ssh 'head -1 /etc/version.txt; cat /proc/version; /var/local/kmc/bin/kpm version 2>&1 | tail -1' | tee "$LOG_DIR/$key.txt"
    vm_ssh 'rm -f /mnt/us/jb.sh; sync; sync'
    vm_stop
    exec 9>&-
    touch "$EINK_DIR/machines/$inst/.baseline-ok"
    say "$key ready in $(($(date +%s) - t0))s"
}

main() {
    case "${1:-}" in
        --list) fw_rows | cut -f1; exit 0 ;;
        -h|--help) sed -n '2,33p' "$0"; exit 0 ;;
    esac
    mkdir -p "$KINDLE_EMU_CACHE" "$LOG_DIR"
    # Whatever ends this script, no QEMU stays behind.
    trap vm_stop EXIT
    setup_emulator
    PATH=$KINDLE_EMU_CACHE/bin:$PATH
    [ "${1:-}" = --tools ] && { say "tools ready in $EINK_DIR"; exit 0; }
    local m
    [ $# -gt 0 ] || set -- $DEFAULT_MACHINES
    for m in "$@"; do create_machine "$m"; done
    say "done; logs in $LOG_DIR"
}

main "$@"
