# Emulator tests

These tests run the real package on emulated Kindles: Amazon's firmware
(U-Boot, the Kindle kernel, the stock root file system with upstart, lipc,
powerd, appmgrd, X and the mesquite WebKit), jailbroken with jb.sh, booted in
[eink-emulator](https://github.com/katadelos/eink-emulator) (a QEMU fork).
`tests/run.sh` tests the shell code with stubs; these tests check what the
stubs cannot: KPM, powerd, the library launcher, the app in the firmware's
browser.

Every file of this folder except `run.sh` (the scenarios) and this README is
the same in kindle-tailscale and kindle-devkit. `shared.sha256` lists them;
`selftest.py` fails when one differs from it. After a change:
`sh tests/emulator/sync-shared.sh --stamp`, commit, then in the other
checkout `sh tests/emulator/sync-shared.sh --from PATH_OF_THIS_CHECKOUT` and
commit there (`--compare OTHER` shows differences between two checkouts).

## Nothing of the emulator is in this repository

eink-emulator has no license file. This repository therefore contains no code,
image or firmware from it: `setup.sh` fetches it at a pinned commit into a
cache folder and runs it as an external program. Amazon's firmware is
downloaded from Amazon by pinned URL and SHA-256 into the same cache. The
cache is `~/.cache/kindle-emu`; set `KINDLE_EMU_CACHE` to use another folder.
Logs are written to `$KINDLE_EMU_CACHE/logs/`, never into the repository.

## Requirements

- Linux on x86-64 or arm64, about 1.5 GB free RAM per running VM (QEMU with
  `tb-size=256` uses about 600 MB), 2.5 GB disk for the tools and the two
  default instances (measured), 0.5-2 GB more per matrix row.
- `git`, `python3` (3.10 or newer), a C compiler, `make`, `ninja`, `pkg-config`,
  the GLib, Pixman and slirp build dependencies of QEMU, `e2fsprogs`, OpenSSH
  (`ssh`, `ssh-keygen`), `curl`, `flock`, `ss`.
- KindleTool on `PATH`, or the libarchive and nettle headers so `setup.sh` can
  build it (pinned commit of github.com/NiLuJe/KindleTool).
- No root rights. With `systemd-run --user`, QEMU runs under a memory cap.
- On Ubuntu 24.04 these packages are enough for the tools, an instance and a
  run (checked in a container): `build-essential ninja-build pkg-config python3-venv git curl
  ca-certificates libglib2.0-dev libpixman-1-dev libslirp-dev zlib1g-dev flex
  bison e2fsprogs openssh-client iproute2 util-linux libarchive-dev nettle-dev`.
- Network: github.com (emulator, QEMU fork, KindleTool, jb.sh), Amazon's
  download servers (firmware) and, for kindle-tailscale, pkgs.tailscale.com.
  After `setup.sh`, a run needs no network except that Tailscale archive once.

## Use

```sh
tests/emulator/setup.sh                 # once: emulator, QEMU, the two PW4 instances
tests/emulator/run.sh                   # both PW4 instances, exit 0 = all passed
tests/emulator/run.sh dk_app dk_launcher        # only these, on pw4-5.18.1-jb260
tests/emulator/run.sh -m pw3-5.16.2.1.1 # one row of firmware.tsv (setup.sh pw3-5.16.2.1.1 first)
tests/emulator/run.sh --list
```

`run.sh` builds the package from the working tree, also with uncommitted
changes (tracked files and new files that are not ignored), with
`tools/build.sh` in a copy. Every boot uses `-snapshot`: nothing a run does
stays on the instance.

The two default instances are Paperwhite 4 with firmware 5.18.1:

| Instance | Jailbreak | KPM |
| --- | --- | --- |
| `pw4-5.18.1-jb260` | jb.sh 2.6.0, run over SSH in the booted system (umask 022), with its own reboot | 0.2.4 (reads `./manifest.json`) |
| `pw4-5.18.1` | the emulator's `--jbsh` (jb.sh 2.2.1), before the framework starts | 0.2.2 |

All scenarios install the package exactly as `tools/build.sh` packs it. KPM
0.2.2 cannot read archive members named `./manifest.json`, so the build names
them without `./`; the scenario `kpkg` on `pw4-5.18.1` checks that.

The guest network is QEMU user mode with `restrict=on`: the guest reaches no
Internet and no LAN.

## Scenarios

| Name | Passes when |
| --- | --- |
| `env` | KPM and the launcher of the jailbreak exist, `/mnt/us` allows programs, the guest is offline |
| `kpkg` | the `.kpkg` from `tools/build.sh` installs with the guest's KPM |
| `dk_install` | `kpm install` from a `file://` repository: settings, app registered, scriptlets, root file system read-only |
| `dk_awake` | `awake-on 1h` sets powerd `preventScreenSaver` 1 and starts the watcher; `awake-off` sets 0 |
| `dk_light` | `light 5` reaches powerd `flIntensity`, and back; `light 99` exits 2 |
| `dk_app` | app server token and Origin checks, `/api/light` reaches powerd, mesquite shows the page (screenshot not blank) |
| `dk_launcher` | the tiles keep awake 1 h, keep awake off and **Kindle Devkit** opened as the library opens them (appmgrd starts the jailbreak's sh_integration launcher); the launcher's run must end |
| `dk_rootfs` | from a read-only `/`: `ui-watchdog on` writes the autostart job and `off` removes it, and `/` is read-only after each. Where the firmware's `mntroot` greps "ro" in the options and the kernel shows `errors=remount-ro` (5.14 and older), the log shows that the app kit remounted `/` itself; elsewhere that it did not need to |
| `dk_selfupdate` | the self-update of the app kit with the guest's KPM, from `file://` repositories on USB storage: a check offers the next version and the library tile shows the badge (screenshots `dk-tile-available*.png`); **Install now** of the page (`update-install`) installs it, the tile shows running and then updated, keep-awake, settings and the autostart job are as before, and the open page loads again (`205`); a version whose `install.sh` fails and one whose app server does not answer go back to the version before (`state=failed`, `back=`), with the tile failed and everything else as before |
| `dk_updstatus` | what **App updates** says and the moving dots (app kit 3.2, 3.3), in German: without Wi-Fi and before any check **Noch nicht geprüft.** and **Kein WLAN**, and no check; with a reachable source (a FIFO in `/tmp` that the test fills later) the dialog checks when it opens: **Prüfe** with dots that step (frames a few hundred ms apart must differ), the dialog opened again meanwhile follows that check (no second one); **Die App ist aktuell.** with its time afterwards, nothing moves any more, and opened again at once no new check; without Wi-Fi again **Beim letzten Prüfen am … war die App aktuell.** and **Kein WLAN**, nothing recorded; **Jetzt prüfen** without Wi-Fi recorded as `check_error=wifi`; the banner **Update auf X läuft** with stepping dots while an update runs (an updater stand-in as `update.pid`) (screenshots `dk-st-*.png`) |
| `dk_session` | the session of an open app (app kit 3.2), in German: the server of the app in front still runs and answers 45 s after the opening with `AK_APP_MAX_SECONDS=20` (kit 3.1 stopped it); a killed server is started again on the same port with the same token, logged; a page that loaded again without server and `session.js` (the finger test of 2026-12-14) shows only the error card and **Neu laden**, in German; a QMP tap on **Neu laden** opens the app again through its library entry and the session answers again (screenshots `dk-ses-*.png`) |
| `dk_updateux` | the update UX of the app kit 3.1 with a release that says "restart the Kindle afterwards" (`Action: restart-device` in its `changes-VERSION.txt`): the check keeps the header apart; the page (English) shows the banner with the notice, the dialog **App updates** and the question before the install (taps through `AK_AUTOTEST`); the install from the page; `restart-device` pending with the boot id of the run and the tile `attention`; opening the app again keeps it; the banner's **Restart** and **Restart now** restart the guest; after the restart the boot job ended the action and the tile is plain again (screenshots `dk-ux-*.png`) |
| `dk_uninstall` | package, app and scriptlets gone, keep-awake off |

kindle-devkit is plain shell, so the scenario sets `device` and `oldkernel`
of `firmware.tsv` both run install, awake, light and uninstall.

Run time on a 16-thread desktop: boot to the framework about 2 min, all
scenarios on `pw4-5.18.1-jb260` about 6 min, the default run (both
instances) about 12 min. `setup.sh` takes about 6 min for the tools and
3-8 min per instance plus the download; from an empty cache to the end of the
first default run of kindle-devkit it took 30 min (6 + 12 + 12).

## Firmware matrix

`firmware.tsv` lists pinned firmware rows: model, version, Amazon URL, SHA-256,
the MD5 of FTVDB, the jailbreak, the expected TUN result, the kernel check and
a scenario set. `firmware-candidates.tsv` lists every version FTVDB knows for
every Kindle model the emulator supports.

```sh
python3 -I tests/emulator/matrix.py candidates     # refresh the candidate list from FTVDB
python3 -I tests/emulator/matrix.py pin --next 10  # download, check MD5, add rows with SHA-256
python3 -I tests/emulator/matrix.py run --jobs 2   # setup + run for each row without a result
python3 -I tests/emulator/matrix.py status         # rows done and queued, time estimate
python3 -I tests/emulator/matrix.py report         # $KINDLE_EMU_CACHE/matrix/<package>/summary.md
```

`run` is resumable: a row whose last result for the same state of
`package/` and `tools/` (commit plus a hash of uncommitted changes) is final
is skipped. `matrix.py retest KEY` queues a row again, for example after a
fix of a scenario in `run.sh` (the tests are not part of that state). The newest version of each model runs first, so every distinct
kernel is tested early. `--keep instance` deletes each download after the
import, `--keep none` also deletes the instance after its row. A row whose
jailbreak does not complete in the emulator is recorded as SKIP with the
reason. Models whose guest needs more than 2 GB RAM (Scribe 3, Scribe
Colorsoft) are not pinned by default (`EMU_MAX_GUEST_MB`).

## Unattended runs

`matrix.py nightly` is the whole job for a timer or a CI system. It needs no
person while nothing new happens:

1. It reads FTVDB again and pins firmware that is **newer than every pinned
   version of its model** (at most `--max-pin 3` per run). The row goes to
   `$KINDLE_EMU_CACHE/firmware-auto.tsv`, not into the repository, so the
   checkout stays clean; `matrix.py pin --promote` prints these rows for a
   commit. Older candidates are pinned only by hand (`pin KEY`, `pin --next N`).
2. It runs every row that has no result for the current state of `package/`
   and `tools/`. Before each VM it waits until guest RAM + 1 GiB + 2 GiB
   (`EMU_HOST_RESERVE_MB`) are free.
3. It gives each row a class (`classify.py`, `known-quirks.tsv`) and writes
   `$KINDLE_EMU_CACHE/matrix/<package>/nightly/latest.md` and `latest.json`.

| Class | Meaning | Exit code |
| --- | --- | --- |
| `PASS` | every check passed | 0 |
| `KNOWN` | checks failed, each one is a line of `known-quirks.tsv` | 0 |
| `UNSUPPORTED` | the emulator cannot import, create, boot or jailbreak this firmware; not run again for this package state | 0 |
| `INFRA` | the VM died, a boot timed out, a download failed; run again next time | 0 |
| stuck | three `INFRA` results in a row; waits for `matrix.py retest KEY` | 3 |
| `PACKAGE` | a failed check that nobody listed: a regression or a new finding | 1 |
| `SOURCE` | a pinned download no longer has its SHA-256 | 1 |

Exit code 3 also means: FTVDB could not be read, a new firmware could not be
pinned, or FTVDB lists another MD5 for a pinned row.

What a person still does:

- **Look at a `PACKAGE` row once.** `latest.md` names the failed checks and
  the log. Then either fix the package, fix the test and run
  `matrix.py retest KEY`, or add a line to `known-quirks.tsv` (an emulator
  quirk as `EMULATOR`, behaviour of Amazon's firmware that a device shows too
  as `FIRMWARE`, a package bug that stays for now as `PACKAGE-KNOWN`).
  From then on the row is `KNOWN`. When such a check passes again, the
  summary says that the line is stale.
- **Decide about new hardware and new tools**: a Kindle model the emulator
  learns needs its expectation in `MODELS` (`matrix.py`); a newer
  eink-emulator, KindleTool or jb.sh needs a new pin in `setup.sh`. The
  summary notes both.
- **Look at a `SOURCE` row**: Amazon replaced a file, or something is wrong.

### Trust in a new firmware file

FTVDB (a community list, updated by a bot) only says which versions exist.
`pin` accepts a row when all of this holds: the URL is `https` on one of
Amazon's three download hosts (`ALLOWED_URLS` in `matrix.py`), without
redirect; the announced size is below 2 GiB and fits on the disk; the
download has the MD5 of the FTVDB record; and the file matches the `ETag`
that Amazon's server sends for it (the MD5 of the object, or the MD5 of the
part MD5s of a multipart upload). In `nightly` and with `pin --auto` an
`ETag` that cannot be compared is a reason not to pin. The SHA-256 of that
download is then pinned; a pinned row is never rewritten.

The firmware runs only as a guest without network (`restrict=on`) under a
memory cap. On the host, eink-emulator and KindleTool unpack it as the
user who runs the tests; that part has no sandbox.

### On this PC: systemd user timer

```sh
KINDLE_EMU_CACHE=~/emu-cache sh tests/emulator/ci/install-timer.sh --time 02:30 \
    [--ref main] [--verified FILE]
```

installs `kindle-emu-nightly@.service`, `.timer` and
`kindle-emu-notify@.service` from `tests/emulator/ci/` as user units, with a
drop-in per repository (time, cache, branch). Give the two repositories
different times; they share the instances. The timer has its own checkout
(`$KINDLE_EMU_CACHE/runner/<package>`, a git worktree with a detached HEAD):
before each run it checks out the branch (`--ref`, default `main`), so the
run tests what is committed there, never uncommitted work. Then:

1. `matrix.py guard` checks the disk: at least `EMU_MIN_FREE_GB` (30) free
   and the cache at most `EMU_CACHE_MAX_GB` (150). If not, it deletes
   downloads of rows whose instance is ready, then logs older than 30 days;
   if that is not enough, the run does not start (exit 3).
2. `matrix.py nightly` runs, under `MemoryMax=2G` for the runner; each QEMU
   has its own scope with a cap of guest RAM + 1 GiB, bound to the service
   (`VM_BIND_UNIT`): a stop or the 12 h timeout ends the VMs too.
   `ci/stop-vms.sh` (ExecStopPost) stops any scope still bound to it.
3. `latest.md` and `latest.json` in `$KINDLE_EMU_CACHE/matrix/<package>/nightly/`;
   with `--verified FILE` also this repository's section of FILE, between
   the lines `<!-- matrix.py report <package>: begin -->` and `... end -->`.

A failed run (exit 1 or 3) shows in `systemctl --user --failed` and as a
desktop notification. Without `loginctl enable-linger` the timer runs only
while the user is logged in. `install-timer.sh --uninstall` removes it.

### Expectations from the firmware

The columns `tun` and `kernel` of a row are what the firmware's kernel
predicts. `fwfacts.py` reads them from the imported firmware: the kernel
release and `CONFIG_TUN` from the boot image (IKCONFIG), and, in
kindle-tailscale, which bundled `tun.ko` would load by the rules of
`package/lib.sh` (exact `proc_version`, or vermagic and symbol CRCs of the
firmware's own modules from `rootfs.img`). `matrix.py derive` compares every
row with it; rows that `nightly` pins get their expectation from it before
their first run (the guess of `MODELS` only until then). A row of
`firmware.tsv` is never rewritten: a difference is part of its result.

### On GitHub

`tests/emulator/ci/github-emulator.yml` is a draft: copy it to
`.github/workflows/emulator.yml` to use it. It has not run on GitHub; its
package list and the command of its nightly job were checked in an
ubuntu:24.04 container. Regressions fail the job (GitHub mails the
watchers) and `latest.md` is the job summary.

### Tests of the tools themselves

```sh
python3 -I tests/emulator/selftest.py        # classify.py and the decisions of matrix.py, no VM
python3 -I tests/emulator/classify.py --check
python3 -I tests/emulator/classify.py LOGDIR KEY   # the verdict of one row as JSON
```

## In CI

Measured here (16 threads, 3 VMs at once): a `device` row takes 6-14 min
(firmware import and first boot with the jailbreak 2-7 min, scenarios 4-8 min),
the `full` set on `pw4-5.18.1-jb260` about 6 min. Cache per row: imported
firmware 0.45-1.6 GB, base image 0.3-0.7 GB, instance overlay 50-170 MB, the
downloaded `.bin` 0.25-1 GB (deleted with `--keep instance`). QEMU build about
550 MB (two binaries of 105 and 130 MB are enough).

A nightly GitHub Actions job is feasible for the two default instances
(about 30 min on `ubuntu-latest`, nothing needs root or KVM; the ARM guest
runs under TCG). The full matrix is not a good fit for one job: the 10 GB
Actions cache holds only a handful of rows, so each run would download and
import Amazon's packages again (about 0.35-1 GB each, 3-7 min) and stay well
under the 6 h job limit only when split into one job per row (a job matrix
of 50 rows is about 50 × 15 min = 12.5 runner hours per night: free for a
public repository, about 4-5 USD per night for a private one at 0.006 USD
per minute). A weekly matrix run, or the default instances nightly plus the
matrix on demand, is the better trade. Never publish the firmware or the
images (Amazon's copyright): no artifacts, no releases; downloading them in
the job from Amazon is fine.
