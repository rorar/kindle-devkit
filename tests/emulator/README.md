# Emulator tests

These tests run the real package on emulated Kindles: Amazon's firmware
(U-Boot, the Kindle kernel, the stock root file system with upstart, lipc,
powerd, appmgrd, X and the mesquite WebKit), jailbroken with jb.sh, booted in
[eink-emulator](https://github.com/katadelos/eink-emulator) (a QEMU fork).
`tests/run.sh` tests the shell code with stubs; these tests check what the
stubs cannot: KPM, powerd, the library launcher, the app in the firmware's
browser.

The same `setup.sh`, `vm.sh`, `harness.sh`, `matrix.py`, `firmware.tsv` and
`firmware-candidates.tsv` are in kindle-tailscale and kindle-devkit. Only
`run.sh` (the scenarios) differs.

## Nothing of the emulator is in this repository

eink-emulator has no license file. This repository therefore contains no code,
image or firmware from it: `setup.sh` fetches it at a pinned commit into a
cache folder and runs it as an external program. Amazon's firmware is
downloaded from Amazon by pinned URL and SHA-256 into the same cache. The
cache is `~/.cache/kindle-emu`; set `KINDLE_EMU_CACHE` to use another folder.
Logs are written to `$KINDLE_EMU_CACHE/logs/`, never into the repository.

## Requirements

- Linux on x86-64 or arm64, about 1.5 GB free RAM per running VM (QEMU with
  `tb-size=256` uses about 600 MB), 10 GB disk for the two default instances.
- `git`, `python3` (3.10 or newer), a C compiler, `make`, `ninja`, `pkg-config`,
  the GLib, Pixman and slirp build dependencies of QEMU, `e2fsprogs`, OpenSSH
  (`ssh`, `ssh-keygen`), `curl`, `flock`, `ss`.
- KindleTool on `PATH`, or the libarchive and nettle headers so `setup.sh` can
  build it (pinned commit of github.com/NiLuJe/KindleTool).
- No root rights. With `systemd-run --user`, QEMU runs under a memory cap.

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

The scenario `kpkg` installs the package exactly as `tools/build.sh` packs it.
KPM 0.2.2 cannot read archive members named `./manifest.json`; for the other
scenarios on that instance the runner packs the same files without `./`.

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
| `dk_uninstall` | package, app and scriptlets gone, keep-awake off |

kindle-devkit is plain shell, so the scenario sets `device` and `oldkernel`
of `firmware.tsv` both run install, awake, light and uninstall.

Run time on a 16-thread desktop: boot to the framework about 2 min, all
scenarios on `pw4-5.18.1-jb260` about 6 min, the default run (both
instances) about 12 min. `setup.sh` takes about 6 min for the tools and
3-8 min per instance plus the download.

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

`run` is resumable: a row that already has a result for the same state of
`package/` and `tools/` (commit plus a hash of uncommitted changes) is
skipped. The newest version of each model runs first, so every distinct
kernel is tested early. `--keep instance` deletes each download after the
import, `--keep none` also deletes the instance after its row. A row whose
jailbreak does not complete in the emulator is recorded as SKIP with the
reason. Models whose guest needs more than 2 GB RAM (Scribe 3, Scribe
Colorsoft) are not pinned by default (`EMU_MAX_GUEST_MB`).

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
