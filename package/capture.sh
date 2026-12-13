# shellcheck shell=sh
# capture.sh - crash capture of X (setting crash_capture, default off).
# Sourced by lib.sh. POSIX sh only (busybox ash on the Kindle).
#
# The X server of the Kindle (Xorg 1.8.2) crashed three times in five days
# on a Paperwhite 4 with firmware 5.18.1, and each crash left only one line
# ("Segmentation fault at address 0x316"): Xorg catches the signal itself,
# prints no backtrace, and its core size limit is 0. A pipe handler in the
# kernel setting /proc/sys/kernel/core_pattern gets the core in spite of
# the limit 0 (tested in the emulator with the same Xorg binary).
#
# crash_capture=on: the setting core_pattern of the kernel is saved to
# AK_DATA_DIR/core_pattern.saved and replaced by a pipe to corecatch.sh of
# the package. corecatch.sh keeps cores of Xorg only (gzip, size cap, the
# newest few, in AK_DATA_DIR/cores/), and passes every other core on as
# before: to the previous pipe handler, or to the previous file name with
# the size limit of the crashed program (limit 0: nothing, as before).
# crash_capture=off, reset, uninstall and every upgrade write the saved
# setting back, byte for byte. The kernel forgets the setting at every
# restart; boot-restore sets it again while crash_capture=on.
#
# This changes a setting of the whole system. It is for troubleshooting;
# switch it off afterwards.

CORE_PATTERN=${KDEV_CORE_PATTERN:-$KT_ROOT/proc/sys/kernel/core_pattern}
CAPTURE_SAVED=$AK_DATA_DIR/core_pattern.saved
CAPTURE_HANDLER=$PKG_DIR/corecatch.sh
# The kernel passes: pid, name, signal, core size limit, time, global pid,
# uid, gid, host name (corecatch.sh needs them to pass other cores on).
CAPTURE_PATTERN="|$CAPTURE_HANDLER %p %e %s %c %t %P %u %g %h"

# capture_ours returns 0 if core_pattern is the pipe of this package (also
# of another install path of it).
capture_ours() {
    case "$(cat "$CORE_PATTERN" 2>/dev/null)" in
        "|"*/corecatch.sh" "*) return 0 ;;
    esac
    return 1
}

# capture_on saves core_pattern and sets the pipe. 1: it could not be set
# (nothing changed then).
capture_on() {
    [ -w "$CORE_PATTERN" ] || { log "crash capture: $CORE_PATTERN is not writable"; return 1; }
    if capture_ours; then
        # The handler path may have changed (another install folder).
        [ "$(cat "$CORE_PATTERN")" = "$CAPTURE_PATTERN" ] && return 0
    else
        mkdir -p "$AK_DATA_DIR"
        cat "$CORE_PATTERN" >"$CAPTURE_SAVED.tmp" 2>/dev/null && mv -f "$CAPTURE_SAVED.tmp" "$CAPTURE_SAVED" || return 1
    fi
    chmod 755 "$CAPTURE_HANDLER" 2>/dev/null
    printf '%s\n' "$CAPTURE_PATTERN" >"$CORE_PATTERN" 2>/dev/null
    if [ "$(cat "$CORE_PATTERN" 2>/dev/null)" != "$CAPTURE_PATTERN" ]; then
        capture_restore
        log "crash capture: could not set core_pattern"
        return 1
    fi
    log "crash capture on (before: $(cat "$CAPTURE_SAVED" 2>/dev/null))"
    return 0
}

# capture_restore writes the saved core_pattern back if the pipe of this
# package is set; a setting someone else made since stays.
capture_restore() {
    if capture_ours; then
        if [ -f "$CAPTURE_SAVED" ]; then
            cat "$CAPTURE_SAVED" >"$CORE_PATTERN" 2>/dev/null
        else
            echo core >"$CORE_PATTERN" 2>/dev/null
        fi
        if capture_ours; then log "crash capture: could not restore core_pattern"; return 1; fi
        log "crash capture off (core_pattern: $(cat "$CORE_PATTERN" 2>/dev/null))"
    fi
    rm -f "$CAPTURE_SAVED"
    return 0
}

# capture_apply makes core_pattern follow the setting crash_capture.
capture_apply() {
    if [ "$(get crash_capture)" = on ]; then capture_on; else capture_restore; fi
}

# capture_lines prints the state as name=value lines.
capture_lines() {
    echo "crash_capture=$(get crash_capture)"
    if capture_ours; then echo "core_pattern=ours"; else echo "core_pattern=system"; fi
    _cc=0
    for _cf in "$AK_DATA_DIR"/cores/*.core.gz; do [ -f "$_cf" ] && _cc=$((_cc + 1)); done
    echo "cores=$_cc"
}
