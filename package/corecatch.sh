#!/bin/sh
# corecatch.sh - core handler of kindle-devkit (setting crash_capture=on,
# see capture.sh). The kernel runs it as root for every program that dumps
# core, with the core on stdin:
#
#   corecatch.sh PID NAME SIGNAL LIMIT TIME GPID UID GID HOST
#
# Cores of Xorg: gzip, at most KDEV_CORE_MAX bytes (16 MB) per file, the
# newest KDEV_CORE_KEEP (3) in /mnt/us/kindle-devkit/cores/. Every other
# core goes on as before this handler was set: to the previous pipe
# handler with its % fields filled in, or to the previous file name (in
# the folder of the program, as the kernel does) with the program's core
# size limit; limit 0 means no core, as before.
# Based on the test handler of the investigation of 2026-12-13.

DATA=${KDEV_DATA_DIR:-/mnt/us/kindle-devkit}
CORES=$DATA/cores
SAVED=$DATA/core_pattern.saved
PROC=${KDEV_PROC:-/proc}

pid=$1 name=$2 sig=$3 limit=$4 when=$5 gpid=$6 uid=$7 gid=$8 host=$9
# Only safe characters go into file names and the sed below.
safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
name=$(safe "$name") host=$(safe "$host")

case "$name" in
    Xorg)
        mkdir -p "$CORES"
        f=$CORES/Xorg-$(date +%Y%m%d-%H%M%S)-sig$sig-pid$pid.core.gz
        gzip -1 | head -c "${KDEV_CORE_MAX:-16777216}" >"$f"
        # shellcheck disable=SC2012 # our own file names
        ls -t "$CORES"/*.core.gz 2>/dev/null | sed "1,${KDEV_CORE_KEEP:-3}d" | while IFS= read -r o; do rm -f "$o"; done
        logger -t kindle-devkit "core of $name pid $pid signal $sig saved in $f" 2>/dev/null
        exit 0 ;;
esac

prev=$(cat "$SAVED" 2>/dev/null)
case "$prev" in
    "|"*)
        # Fill in the % fields we know, then run the previous handler.
        cmd=$(printf '%s\n' "${prev#|}" | sed -e 's/%%/@KDEVPCT@/g' -e "s/%p/$(safe "$pid")/g" -e "s/%P/$(safe "$gpid")/g" \
            -e "s/%e/$name/g" -e "s/%s/$(safe "$sig")/g" -e "s/%c/$(safe "$limit")/g" -e "s/%t/$(safe "$when")/g" \
            -e "s/%u/$(safe "$uid")/g" -e "s/%g/$(safe "$gid")/g" -e "s/%h/$host/g" -e 's/@KDEVPCT@/%/g')
        # shellcheck disable=SC2086 # the handler and its arguments
        exec $cmd ;;
    ""|*%*)
        # No saved setting, or a file name with % fields: drop the core.
        cat >/dev/null ;;
    *)
        case "$limit" in ""|0|*[!0-9]*) cat >/dev/null; exit 0 ;; esac
        case "$prev" in /*) out=$prev ;; *) out=$PROC/$pid/cwd/$prev ;; esac
        [ "$(cat "$PROC/sys/kernel/core_uses_pid" 2>/dev/null)" = 1 ] && out=$out.$pid
        head -c "$limit" >"$out" 2>/dev/null || cat >/dev/null ;;
esac
exit 0
