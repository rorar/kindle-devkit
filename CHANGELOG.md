# Changelog

## [Unreleased]

## [0.6.1] - 2026-12-13

### Added

- **UI guard and UI watchdog** (white screen of 2026-12-13). On a Paperwhite 4 with firmware 5.18.1 the X server crashed (`Segmentation fault at address 0x316`, `Xorg.0.log.old`); the Kindle starts X again (`x_monitor`) but not `lab126_gui` and `framework`, so the screen stayed white until `kdev ui-restart`. The same chain is in the Kindle's crash reports of 2026-12-09 (an app closing) and 2026-12-11 (KOReader starting). While keep-awake, the dialog watcher or the watchdog runs, the guard knows an X crash by the firmware's counter `/var/run/upstart/x.restarts` (grown since the interface ran, X running again, `lab126_gui` stopped): after 15 s it writes `/mnt/us/kindle-devkit/crash-DATE-TIME.log` (reason, `x_restarts`, job states, the end of `Xorg.0.log.old`, X/upstart lines and the last 50 lines of `/var/log/messages`, the devkit log, memory, the Kindle's newest crash reports and rotated logs; the newest 10 are kept) and, with the new setting `ui_watchdog` (**default `on`**; app row **Restart after a white screen**; `launch.sh ui-watchdog on|off|status`), starts `lab126_gui` again: at most 3 times an hour, not while KOReader runs, not during a shutdown or firmware update, not when X does not run, not with `/mnt/us/DONT_START_FRAMEWORK`. Any other stop of 45 s is only logged. `status` shows `x_restarts`, `ui_crash_last`. Because the watchdog is on by default, the autostart job now exists by default. Checked in the emulator: Xorg killed with SIGSEGV, the home screen came back by itself.
- **Record display crashes** (setting `crash_capture`, default `off`; app row with a warning; `launch.sh crash-capture on|off|status`, `kdev crash capture`, `kdev crash pull`): saves `/proc/sys/kernel/core_pattern` and sets a pipe to the new handler `corecatch.sh`, which keeps only cores of Xorg (gzip, 16 MB cap, newest 3, `/mnt/us/kindle-devkit/cores/`) and passes every other core on as before. `off`, reset, uninstall and every upgrade restore the saved setting byte for byte; boot-restore sets it again after a restart while `on`. `kdev crash pull` copies the cores and prints the signal frame with `host/sigframe.py` (pc, lr, fault address). Based on the handler and tool of the investigation of 2026-12-13, tested in the emulator.
- `kdev checkup` reads the crashed server's `Xorg.0.log.old` and `x.restarts` (`warn x_restarts_since_boot N` after an X crash), counts the Kindle's crash reports and the devkit crash logs, and shows the end of `Xorg.0.log.old` and the newest rotated syslog while the interface is down; it printed `xorg_segfault_lines=0` right after the crash of 2026-12-13. `kdev ui-restart` first saves the traces to `kdev-evidence-<time>.txt`.
- App kit 2.1: every dialog scrolls with the finger: the overlay of `AK.dialog` is an `ak-scroll` box (a box inside scrolls first; a redraw with the same title keeps the position, another dialog starts at the top). Found in kindle-tailscale, whose settings were longer than the screen and could not be scrolled. `AK_AUTOTEST` `scroll-N` scrolls the open dialog. New tests in `tests/kit-web.js` (long dialog: swipe, wheel tick, tap after scrolling, redraw, new dialog, inner box, quick dialog, autotest).
- App kit 2.1: **Reload** without closing the app. `AK.reload()` loads the page again, so it reads `session.js` anew; the devkit page shows a **Reload** button with "No connection to the app" and has **Reload** in its info dialog (text `kit.reload`: Reload / Neu laden). `app_reload` (launch action `app-reload`) asks the open page to reload: the next request with a valid token gets `205 Reset Content` (exactly one) and the page reloads; exit 0 done, 1 no open app, 2 the page did not ask within 40 s. From the computer: `kdev app reload [ID]`, for example `kdev app reload kindle-tailscale`; `kdev app [ID]` opens another package's app. Tests: one 205 only, a wrong token does not take it, the request is withdrawn after the wait, no open app gives 1.
- App kit 2.1: icons `folder.svg` (choose a folder) and `up.svg`; **One level up** of the folder picker has the arrow. Class `next` for the button of the next step (filled black, bold, white when pressed); the kit's icons are white inside, so they show on it.
- Emulator tests in `tests/emulator/`: the package built from the working tree runs on emulated Kindles (eink-emulator, Amazon's firmware, jb.sh with KPM 0.2.2 and a newer KPM) through install, keep-awake, light, app, the library tiles through the jailbreak's launcher, and uninstall; `matrix.py` runs the scenarios over the pinned firmware rows of `firmware.tsv`. The emulator and the firmware are fetched into `~/.cache/kindle-emu`, not into the repository.

### Changed

- App kit 2.1: `app_open` no longer unloads a running app page on every opening: a paused page with unchanged files is kept (same port and token, only `start`). Otherwise it waits until appmgrd ended the earlier instance (at most 15 s) before it starts the app again; if appmgrd still reports that the app did not start, it closes "Application Error" once (new `launch.sh dismiss app-error`, hook `app_dismiss_error`) and starts once more, never a third time; all logged. On 2026-12-13 16:15 a quick reopening of kindle-tailscale showed "Application Error" because mesquite did not register its lipc id within 12 s. The X crash of 2026-12-09 fell into the second of such an unload. Tests with stubs (kept page, changed files, waiting, one retry, never two).
- The dialog watcher does not tap while a finger touches the screen (the touch interrupts counted up within a second): the injected tap shares slot 0 with the real finger. The tap log line has `x.restarts` and the Xorg PID.
- The dialog watcher taps only when the screen is still. The tap of 2026-12-13 came 3 s before the X crash, in the moment the library settled after an app had closed; the watcher's re-check (`xwininfo -tree` while the dialog closed) fell into the same second. Whether either played a part is not proven (X wrote no backtrace), so the watcher now: taps only while `lab126_gui` runs and no shutdown has begun; needs the same dialog, the same visible windows and the same app in front at two looks 2 s apart (`KDEV_DIALOG_STABLE`); reads the window list once more right before the tap and leaves it if it changed; taps at most once per 20 s and 10 times per hour (`KDEV_DIALOG_GAP`, `KDEV_DIALOG_PER_HOUR`); checks after the tap only the framebuffer pixels, no X request while the dialog closes; logs each decision with the visible windows and the app in front. `dlg_find` lines of a known dialog also carry the fingerprint rectangle. Tests for each rule (still screen, changing windows, change right before the tap, UI stopped or starting, shutdown, both limits, the tap position, no X request after the tap).

### Fixed

- App kit 2.1: **"No connection to the app", also after closing and opening it again** (finger test of kindle-tailscale on a Paperwhite 4, 2026-12-13 19:35), and with it **the gear did nothing** (the settings need a status). `app_running` looked for the page with `ps | grep "mesquite -l ID"`; the Kindle's `ps` (procps), run as root by the library tile, lists only root's processes, and mesquite runs as `framework`. So the kit never saw the paused page: it wrote a new `session.js` (new port and token) and started a new server, but neither kept nor stopped the page, and `start` brought back the page from 16:19 with its old session. Proof on the device: the page asked `127.0.0.1:46367` with the token of 16:19 (a listener on that port got the request), while `session.js` and the server had port 40919. Now `app_running` reads `/proc/PID/cmdline` of `pidof mesquite` (`-l ID` exactly), so a paused page is kept with its session or stopped before the start; `app_watch` knows its session by the server PID, since a kept page gets the same port again. Second layer in the page: when a request gets no answer or the token is refused, `AK.api` reads `session.js` again (past the cache) and, if it names another session, reloads the page once (at most once in 30 s, `window.name`; within that time it takes the new port and token at once). The stub tests had hidden the bug: their `ps` stand-in listed mesquite. They now use a `ps` that lists only root's processes, `pidof` and `/proc`; new tests: another app's mesquite does not count, five reopenings always leave the running page with the session of `session.js`, and in `tests/kit-web.js` the stale page reloads once, a loop of stale loads reloads only once, same or missing `session.js` changes nothing, refused token, one retry only, the devkit page after reopening.
- App kit 2.1: **New folder** and **Rename** in the folder picker answered every name with "This name is not allowed" (finger test on a Paperwhite 4, names like `test`). The page sent its cache buster as `n=<time>`, the same name as the folder name `n`, and the server's `param` took the last one: 13 digits, no valid hex. The cache buster is `_` now (`AK.api`), and `param` refuses a parameter given twice instead of taking one. The unit tests of `reply_mkdir` had built their URLs without the cache buster, and the page tests cut it off, so neither saw the clash. New tests send the URLs that `appkit.js` builds for New folder and Rename (`tests/kit-web.js` with `KIT_URL_LOG`) through the real `appkit/server.sh`, with busybox ash, for `test`, `Testordner` and a rename to `Neue Bücher 2`; `tests/kit-web.js` checks that no URL of the page has a parameter twice.
- App kit 2.1: `set_setting` wrote values through a sed replacement, so `&` in a value turned into the old line and `|` or `\` broke it. It now writes the value exactly (awk, value from the environment); a test writes and reads back a value with spaces, umlauts, `&`, `|` and `\`. Needed for Taildrop folders with spaces in kindle-tailscale 0.9.1.
- `kdev kpm-install` (and `kdev install-devkit`) left the repository copy in `/mnt/us/documents/ID-repo` and its entry in KPM. The copy now goes to `/mnt/us/.kdev-kpm/ID` (outside `documents/`, so the library never indexes it) and is removed after the install, together with the KPM entry if kdev added it. A copy and entry left in `documents/` by an older kdev are removed too. Repositories the user added stay.
- `tests/run.sh` left its temporary folders in `/tmp` when a run ended early. It now cleans up on every exit (trap), ends every process whose command line has its temporary folder, and checks at the end that none is left.
- App kit 2.1: `msg` printed the raw text with `{1}` on busybox ash 1.28 (Kindle firmware 5.12 and 5.13: Paperwhite 2 and 3, Voyage, Kindle 7, found in the emulator with kindle-tailscale's "kernel too old" message): that ash misreads `"{$i}"` inside `${var%%…}`. The placeholder is now in a variable. A test checks the pattern, runs `msg` with characters of shell patterns in the argument, and with `BUSYBOX=<busybox>` also in that shell.
- App kit 2.1: `app_open` started the session watcher with `sys setsid … &`. busybox ash runs a function in the background in a forked shell that kept a copy of the caller's output while the watcher ran, so the library tile of the app did not finish (an orphaned `fbink` stayed, seen in the emulator). busybox 1.28 also passes saved descriptors to every background program, even without a function. New kit function `ak_spawn CMD ARGS`: a subshell closes the descriptors 3 to 19, sets stdin, stdout and stderr to `/dev/null` and execs `setsid CMD`; `app_open` starts the watcher with it. Checked with busybox 1.28.1 and 1.36.1. A test runs `launch.sh app` through a pipe with busybox ash and checks that no script starts a shell function in the background. `docs/appkit.md`: "Background programs".

## [0.6.0] - 2026-12-10

### Added

- **Close blocking dialogs.** Setting `auto_dismiss_dialogs` (`off`, `on`; default `off`), app row **Close blocking dialogs**, `launch.sh dialogs on|off|status`, `kdev dialogs`. With `on` a watcher closes "Cloud ist nicht verfügbar" / "Cloud Not Available" whenever it appears: the library app (KPPMainApp) shows this dialog each time the library opens on a Kindle that is not registered with an Amazon account, and it stays on top across views. The watcher runs at every start through the autostart job, which now exists while `remember` or `auto_dismiss_dialogs` is on.
- `launch.sh dismiss` and `kdev dismiss` close the known dialogs once, also "Softwarefehler" / "Application Error" of pillowd (only by command, not by the watcher: it can report a crash). Output per modal window: `dismissed NAME`, `failed NAME`, `skipped NAME` or `unknown KIND W H X Y`; exit code 0 closed, 1 none, 2 only unknown, 3 did not close.
- `package/dialogs.sh`: a dialog is known only by the kind of its X window (owner and modal name from `xwininfo`), its exact size and place, and the MD5 sum of the framebuffer pixels of its title (cloud dialog: title and text), in German and English. Anything else is left alone. The close button is tapped by writing a multitouch protocol B touch to the touch screen device that X uses; after the tap the dialog must be gone (one second tap, then `failed`). Each dismissal is logged and counted (`dialogs_dismissed`, `dialog_last` in `status` and in the app).
- Library tiles for the quick actions: the action symbol large, a short name, and the Devkit symbol small at the bottom right, above the check mark and menu dots that the library draws over a tile (measured on a Paperwhite 4). Symbols `tools/icons/qa-*.svg`; `tools/icons.sh` makes all tiles and `app.png`.
- `tools/make-icon.py --badge APP_SYMBOL`: quick action tiles, deterministic like the other pictures.
- App kit 2: loading screen in the HTML (`<body class="ak-busy">` with the loading block), so the loading screen shows from the first paint until the first status, and the page never shows unloaded; the devkit page uses it.
- App kit 2: cancel callbacks `onCancel` for `AK.langDialog`, `AK.quickDialog` and `AK.folderPicker`.
- App kit 2: folder picker with **New folder** and **Rename** (`AK.folderPicker(..., {edit: true})`, icon `icons/folder-new.svg`), server helpers `reply_mkdir`, `reply_rename`, shell `ak_mkdir`, `ak_rename`, `ak_valid_name`, `ak_resolve`, `ak_is_fixed`, `AK_FIXED_DIRS`. Only below `/mnt/us`; names of 1 to 40 characters (an umlaut counts once; at most 160 bytes, `ak_name_chars`, `AK_NAME_MAX`, answer 400 `long` above) with a live counter under the field ("12 / 40 Zeichen", on `input` and `keyup`, which the Kindle keyboard sends; checked in the emulator), marked at the limit; the button stays tappable and says "Der Name ist zu lang. Bitte kürze ihn auf 40 Zeichen."; no text mentions bytes; no control characters, none of `/ \ : * ? " < > |`, no dot or space at the start or end; nothing is overwritten; the folders of the Kindle directly in `/mnt/us` are not renamed. The `dirs` answer has the new field `fixed`.
- Tests: the dialog module with stand-ins (window list, framebuffer, touch device: known, unknown by place and by one pixel, the written touch events, failed, manual, the watcher, autostart, boot, upgrade, reset), the build (no `./` members, owner 0/0, two builds equal), the quick tiles (`tools/icons.sh` against the committed files, badge place, determinism), `ak_mkdir`/`ak_rename`/`ak_valid_name` and the server helpers, and in `tests/kit-web.js` the HTML loading screen, cancel callbacks, new folder and rename, the dialogs row of the app.

### Fixed

- `tools/build.sh` packed the members as `./manifest.json` etc. KPM 0.2.2, which the jailbreak jb.sh 2.2.1 installs, refuses that ("Could not load manifest ... (8)"); KPM 0.2.3 and later accept both. The members are now named without `./`, and the build checks it. Found with the emulator.
- The app showed its unloaded page for a moment before the loading screen.

### Changed

- The autostart job `/etc/upstart/kindle-devkit.conf` exists while `remember=on` or `auto_dismiss_dialogs=on` (same text as in 0.5.0, so existing jobs stay). `boot-restore` starts the dialog watcher first, then restores the state only with `remember=on`.
- `docs/appkit.md`: kit versions, the HTML loading screen, cancel callbacks, new folder and rename, the badge tiles.

## [0.5.0] - 2026-12-10

### Added

- App: **Reset** button (circular arrow of the kit, top right next to the power button). It asks once, with the buttons low on the screen, away from the button: keep-awake ends, the light goes back, `settings.txt` is made new from `settings.default` keeping only `lang`, the remembered state and the autostart job are removed, the quick actions leave the library. `launch.sh reset`, app server action `reset`, `kdev reset [-y]` (asks "Really? [y/N]" unless `-y`).
- Setting `remember` (`off`, `on`; default `off`) and app row **Remember after restart**. With `on`, every change of keep-awake and of the user's light level writes `/mnt/us/kindle-devkit/state.txt` (`awake=inf|until EPOCH|off`, `awake_label`, `light_user`; written to a file per process, then renamed). `on` also writes the upstart job `/etc/upstart/kindle-devkit.conf` through the kit's autostart; `off` removes job and file. A job that cannot be written leaves `remember` off (app: 500 `autostart`).
- `launch.sh boot-restore`, run detached by the job once per boot: kill switch `NO_AUTOSTART` first; removes the job if `remember` is off by now; waits at most 120 s for powerd (`KDEV_BOOT_WAIT`); puts the light back to `light_user`; brings back "infinite", and a timed mode only if its end still lies ahead (same end, never extended, not if more than 24 h ahead). The battery guard applies. Each step is logged.
- **Restart** and **Shut down** keep the remembered state, so the mode comes back after the start; the confirmation says so when `remember` is on.
- Quick actions to choose: setting `quick_actions` (`off`, `on` or a comma list of `awake-1h`, `awake-4h`, `awake-inf`, `awake-off`, `refresh`, `ui-restart`), app row **Quick Actions** with the kit's quick dialog, app server action `quick?v=`, `launch.sh quick`, `kdev quick`. Only the app entry and the chosen entries are in the library; the library is scanned again after a change.
- `launch.sh remember on|off|status`, `kdev remember`; `status` prints `remember`, `autostart`, `no_autostart` and `quick_actions`; the app status has the same fields.
- Library tile "Devkit" from `tools/make-icon.py` and the symbol `tools/icons/kindle-devkit.svg` (terminal window): portrait 477 x 729 with the name in a serif font, like the Jobman entry. One word in one line: the library draws its check mark and menu dots over the lower part of a tile, and the second line of "Kindle Devkit" ran under them. The loading screen shows the square icon of the same symbol.
- Tests: remember and boot-restore (infinite, timed ahead, timed over, more than 24 h ahead, damaged file, battery guard, powerd late and missing, kill switch, `remember=off` by hand, power reboot keeps the state), install and uninstall with the job, the upgrade from 0.4.0, quick actions and reset in `launch.sh`, server and `kdev`, the icon files against a new run of `make-icon.py`.
- App kit: autostart. `ak_autostart_on RUN_ACTION` writes the upstart job `/etc/upstart/<app>.conf` (`start on framework_ready`, no `respawn`, runs `launch.sh RUN_ACTION` detached). It does nothing if the kill switch `/mnt/us/<app>/NO_AUTOSTART` exists or the package is gone. The root file system is writable only for the write; a trap sets it back to read-only also on exit, HUP, INT and TERM. The job is read back and removed again if it is not exactly the text. Also `ak_autostart_off`, `ak_autostart_enabled`, `ak_autostart_allowed`, `ak_remove_upstart_job`, `ak_autostart_job_text`, `mntroot_rw`, `mntroot_ro`. For kindle-tailscale's values the job is byte for byte the job that kindle-tailscale writes today (test fixture `tests/fixtures/kts-autostart.conf`).
- App kit: quick actions. `AK_QUICK_ACTIONS`, the setting `quick_actions` (`on`, `off` or a comma list, checked by the kit), `ak_quick_selected`, `ak_quick_valid`, and `install_scriptlets PREFIX LIST`: the app entry `PREFIXapp.sh` always, the chosen quick actions, the others removed with their `.sdr` folders. In the page `AK.quickDialog(list, labels, selected, onSave)`, a checkbox list.
- App kit: folder picker. `ak_list_dirs PATH` lists the subfolders below `/mnt/us` as JSON (no `..`, no hidden folders, no symbolic links out of `/mnt/us`, at most 200, sorted). The server helper `reply_dirs` answers it for an app with one line `dirs) reply_dirs ;;`. In the page `AK.folderPicker(start, onPick)`: path, one level up, a list that scrolls with the finger, choose this folder.
- App kit: hex parameters. `param_hex NAME` in the server and `hex_decode HEX` read values that `param` refuses, such as paths; refused are odd length, non-hex digits, more than 512 bytes and control characters (NUL, new line). `AK.hex(text)` encodes UTF-8 text in the page.
- App kit: scroll boxes. A box with the class `ak-scroll` scrolls with the finger like the page, also inside a dialog.
- App kit: own texts in `package/appkit/i18n/` (keys `kit.*`, English and German), merged into the page texts of every app; `AK.kt(key)`. A key in the app's file wins.
- App kit: icons `icons/edit.svg` (pencil) and `icons/reset.svg` (circular arrow).
- `tools/make-icon.py`: portrait library tile (477 x 729, symbol on top, app name in DejaVu Serif Bold below, like the Jobman entry) and square app icon (240 x 240) from one SVG or PNG symbol; writes the `# Icon:` line of a scriptlet. Greyscale with the 16 e-ink grey levels, byte-identical on every run.
- Tests: autostart with a `mntroot` stand-in (read-only until `mntroot rw`; failed write, damaged write, TERM during the write, the job script itself), quick actions, `hex_decode` and `param_hex` edge cases, `ak_list_dirs` and `reply_dirs` (paths outside `/mnt/us`, `..`, links, hidden folders, the limit), the kit texts, `make-icon.py` determinism; in `tests/kit-web.js` the quick dialog, the folder picker, scroll boxes and `AK.hex`. `tests/check-i18n.sh` checks the kit texts.

### Changed

- A new install puts only the app entry into the library (`quick_actions=off`). An update from 0.4.0 keeps the two entries it had: `quick_actions=awake-4h,awake-off` is written once into the settings, and `kdev-awake-on.sh` becomes `kdev-awake-4h.sh` ("Dev: keep awake 4 h").
- The package writes to `/etc` only with `remember=on`, and only the job `/etc/upstart/kindle-devkit.conf`. A full uninstall removes it and `state.txt`; an update keeps both. `install.sh` writes the job again if `remember` is on and it is missing or has an older text.
- `launch.sh`: the start of a mode is the function `awake_start UNTIL LABEL`, shared by `awake-on` and `boot-restore`.
- `install_scriptlets PREFIX` without a list works as before.
- `docs/appkit.md`: sections Autostart, Quick actions, Icon, Folder picker, Hex parameters; the kit texts; the steps for kindle-tailscale.

## [0.4.0] - 2026-12-09

### Added

- App: power button (power symbol, top right of the page, 100 x 100 px) with the menu "Power": **Restart user interface**, **Refresh screen**, **Restart**, **Shut down**, **Cancel**. Restart user interface, Restart and Shut down ask once more and name what happens: apps close (user interface); SSH and Wi-Fi go away, keep-awake ends and the light comes back, SSH must be switched on again in Jobman after the start, the power button starts a Kindle that was shut down. The confirm button sits below all rows of the menu.
- `launch.sh power ui|refresh|reboot|poweroff`. The action runs detached (`setsid`) after 3 s (refresh: 1 s), so the caller gets its answer first; a second action while one is pending is refused (exit code 4). Reboot and poweroff end keep-awake like `awake-off` first, which brings the light back to the user's level.
  - `ui`: `initctl restart lab126_gui`, or `start` if it is down.
  - `refresh`: `fbink -q -f -s` (FBInk of KMC, else of libkh), else `eips -s w=W,h=H -f`.
  - `reboot`: the powerd property `deviceRestart`, as the Kindle's update job does; plain `reboot` if no shutdown has begun after 30 s.
  - `poweroff`: `poweroff` without `-f`, so upstart's job `shutdown` stops the services and syncs before it powers off.
- App server action `power?v=ui|refresh|reboot|poweroff`: answers 202 at once, 400 for any other value, 409 `busy` while a power action is pending.
- `kdev power ui|refresh|reboot|poweroff [-y]`. Reboot and poweroff ask "Really …? [y/N]" unless `-y` is given; `ui` works like `ui-restart` and asks before it restarts a running user interface. `kdev help` lists the commands.
- Tests: launch and server validation of the power actions, the detached and delayed run with stand-ins for `reboot`, `poweroff`, `initctl`, `fbink` and `eips`, keep-awake end and light restore before the restart, the fallback to `reboot`, and the argument check and question of `kdev power`.

### Changed

- The app page has a header row: "Status" and the power button.

## [0.3.0] - 2026-12-09

### Added

- Frontlight while keep-awake runs. Setting `light_awake` (`keep`, `off`, `1`-`24`; default `keep`) applies when a mode starts, and at once when it changes during a mode. `light_dim_after` (`off`, `1`, `5`, `15` minutes; default `off`) dims the light to `light_dim` (`0`-`24`; default 0) after that time without a touch; the next touch brings it back. The level from before is kept in `/tmp/kindle-devkit/light.user` and comes back on `awake-off`, at the end of the time, on the battery guard and on uninstall. A level the user sets by hand in the Kindle menu during the mode stays.
- Touches are seen by the interrupt counter of the touch screen controller in `/proc/interrupts` (Paperwhite 4: `gt9xx-ts`). On the device the counter stayed still without a touch. Without such a counter, dimming is a plain timer, and opening the app brings the light back.
- `launch.sh light LEVEL|off|restore|status`, `kdev light LEVEL|off|restore|status`; `status` prints `light`, `light_max`, `light_user`, `light_dimmed`, the light settings and `touch_detect`.
- App: controls "Light while awake", "Dim when not touched" and "Dim to"; a status line for the light; button **Info** with the unofficial note, trademarks, license and version.
- App kit: loading screen with the app icon, name and three dots that grow one after the other (one class change every 600 ms). The connection error shows only after 10 s without an answer, or at once when the server stops answering later. `AK.init({name, icon, lostAfter, onLost})`, `AK.online()`, `AK.offline()`, `AK.isLoading()`.
- App icon `package/app/waf/icons/app.png`, the same image as in the library entry.
- `NOTICE.md` and `THIRD_PARTY.md` (in the repository and in the package), and a legal section in both READMEs.
- `tests/kit-web.js`: touch, buttons and loading screen of `appkit.js` in `node`; light tests with stand-ins in `tests/run.sh` (set, restore, dim, undim on touch, plain timer, end by time, battery guard, `awake-off` and uninstall, server actions).
- Test hook `AK_AUTOTEST`: `scroll-N` scrolls the page.

### Fixed

- Scrolling the app with a finger was very slow. The Kindle touch driver sends a swipe as one mouse-wheel tick, and WebKit 534 scrolled only 40 px for it. The kit now scrolls the page with the finger (redraw at most every 100 ms), cancels the wheel tick, and moves 75 % of a screen if only the tick arrives. Same fix as in kindle-tailscale 0.6.0.
- A swipe that started on a button also pressed the button. Buttons now act on `mouseup`, and only if the finger moved less than 30 px. Dialogs block page scroll; text fields keep the normal mouse behaviour.
- The app showed "No connection" right after opening, until the first status arrived.

### Changed

- `AK.press` (test hook) sends `mousedown` and `mouseup`.
- `docs/appkit.md` has the section "Touch rules (required)".
- The package contains `LICENSE`, `NOTICE.md` and `THIRD_PARTY.md`.

## [0.2.0] - 2026-12-09

### Added

- App "Kindle Devkit" in the library (`kdev-app.sh`, with an icon): status with icon (awake, time left and end or "Infinite", battery, charging, battery guard, Wi-Fi address, SSH server of Jobman and its port, why the last mode ended), presets 15 min, 1 h, 4 h, 8 h, 24 h and "Infinite", a custom duration in minutes or hours, "Until a time" (HH:MM in the Kindle's time, today or tomorrow), Turn off, battery guard and language.
- Keep-awake `awake-on inf`: ends only with `awake-off`, the battery guard or a restart, and runs on after the app closes.
- Keep-awake `awake-on until HH:MM` (also `awake-on HH:MM`).
- Setting `battery_min` (`off`, `10`, `15`, `20`, `30`; default 15) in `/mnt/us/kindle-devkit/settings.txt`. It applies to every mode, also "Infinite", and only when no charger is connected. `awake-on` refuses to start below the threshold (exit code 3).
- Setting `lang` and language files `package/i18n/de.txt` and `en.txt`; the default follows the Kindle language.
- `status` prints `awake_mode`, `awake_until`, `awake_ended`, `battery_guard`, `ssh`, `ssh_port` and `wifi_address`.
- `kdev awake on inf`, `kdev awake on until 18:00`, `kdev app`; `kdev awake` checks its arguments before it calls the Kindle.
- App kit `package/appkit/`: shared shell and web part for Kindle apps (server, session watcher, registry, i18n, settings, dialogs, tap handling), described in `docs/appkit.md`. It is based on the app of kindle-tailscale.
- `README.en.md`, `docs/appkit.md`, `tests/check-i18n.sh`; `tests/run.sh` now also tests the app server (token, Host, Origin, unknown actions, bad values), the session watcher, install, upgrade and uninstall.

### Changed

- An upgrade keeps a running keep-awake mode: `uninstall.sh upgrade` only pauses the watcher, `install.sh` resumes it.
- The log is now `/tmp/kindle-devkit/kindle-devkit.log`.
- Messages of `launch.sh` are translated; the `status` lines stay in English for scripts.

## [0.1.0] - 2026-12-09

### Added

- KPM package with keep-awake mode (time limit, battery limit, watcher).
- `kdev` host tool: config, setup-key, ssh, wait, status, awake, screenshot, push, kpm-install, install-devkit, launch, rescan, home, crashes, log.
- Tests for the device logic.
