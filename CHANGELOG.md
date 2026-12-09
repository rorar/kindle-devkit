# Changelog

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
