#!/bin/sh
# tests/emulator/ci/install-timer.sh - the nightly emulator matrix of this
# repository as a systemd user timer. No root rights.
#
#   sh tests/emulator/ci/install-timer.sh [--time HH:MM] [--ref BRANCH]
#        [--verified FILE] [--runner DIR]
#   sh tests/emulator/ci/install-timer.sh --uninstall [--runner DIR]
#
#   --time      when the timer starts the run (default 02:30). Give each
#               repository its own time: both use the same instances.
#   --ref       the branch the run tests (default main)
#   --verified  a Markdown file with this repository's marker lines;
#               "matrix.py report" replaces the section between them
#   --runner    the checkout of the timer (default
#               $KINDLE_EMU_CACHE/runner/<repository>): a git worktree of this
#               repository with a detached HEAD that nobody edits
#
# KINDLE_EMU_CACHE (default ~/.cache/kindle-emu) is written into the unit.
# Installs kindle-emu-nightly@.service, .timer and kindle-emu-notify@.service
# into ~/.config/systemd/user, a drop-in with the settings, and enables the
# timer. Without "linger" the timer runs only while the user is logged in:
# loginctl enable-linger "$USER" (allowed for one's own user).

set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(git -C "$HERE" rev-parse --show-toplevel)
NAME=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["id"])' "$REPO/package/manifest.json")
CACHE=${KINDLE_EMU_CACHE:-$HOME/.cache/kindle-emu}
UNITS=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
TIME=02:30 REF=main VERIFIED="" RUNNER="" UNINSTALL=0
while [ $# -gt 0 ]; do
    case $1 in
        --time) TIME=$2; shift 2 ;;
        --ref) REF=$2; shift 2 ;;
        --verified) VERIFIED=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); shift 2 ;;
        --runner) RUNNER=$2; shift 2 ;;
        --uninstall) UNINSTALL=1; shift ;;
        *) sed -n '2,25p' "$0" >&2; exit 2 ;;
    esac
done
RUNNER=${RUNNER:-$CACHE/runner/$NAME}
case $TIME in [0-2][0-9]:[0-5][0-9]) ;; *) echo "install-timer: --time HH:MM" >&2; exit 2 ;; esac
case $CACHE$RUNNER$VERIFIED in *[[:space:]]*) echo "install-timer: paths with spaces are not supported" >&2; exit 2 ;; esac
INST=$(systemd-escape --path "$RUNNER")
SERVICE=kindle-emu-nightly@$INST.service
TIMER=kindle-emu-nightly@$INST.timer

if [ "$UNINSTALL" = 1 ]; then
    systemctl --user disable --now "$TIMER" 2>/dev/null || true
    rm -rf "$UNITS/$SERVICE.d" "$UNITS/$TIMER.d"
    systemctl --user daemon-reload
    echo "install-timer: $TIMER removed (the templates and $RUNNER stay)"
    exit 0
fi

git -C "$REPO" rev-parse --verify --quiet "$REF^{commit}" >/dev/null || { echo "install-timer: no branch $REF" >&2; exit 1; }
if [ ! -e "$RUNNER/.git" ]; then
    mkdir -p "$(dirname "$RUNNER")"
    git -C "$REPO" worktree add --detach "$RUNNER" "$REF"
fi

mkdir -p "$UNITS" "$UNITS/$SERVICE.d" "$UNITS/$TIMER.d"
cp "$HERE/kindle-emu-nightly@.service" "$HERE/kindle-emu-nightly@.timer" "$HERE/kindle-emu-notify@.service" "$UNITS/"
{
    echo "# Written by tests/emulator/ci/install-timer.sh of $NAME."
    echo "[Service]"
    echo "Environment=KINDLE_EMU_CACHE=$CACHE"
    echo "Environment=EMU_NIGHTLY_REF=$REF"
    [ -z "$VERIFIED" ] || echo "Environment=EMU_VERIFIED_MD=$VERIFIED"
} >"$UNITS/$SERVICE.d/settings.conf"
{
    echo "# Written by tests/emulator/ci/install-timer.sh of $NAME."
    echo "[Timer]"
    echo "OnCalendar="
    echo "OnCalendar=*-*-* $TIME:00"
} >"$UNITS/$TIMER.d/time.conf"
systemctl --user daemon-reload
systemctl --user enable --now "$TIMER"
echo "install-timer: $TIMER at $TIME, tests $REF in $RUNNER"
[ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" = yes ] ||
    echo "install-timer: linger is off, the timer runs only while you are logged in (loginctl enable-linger)"
systemctl --user list-timers "$TIMER" --no-pager
