# Changelog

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
