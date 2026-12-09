# kindle-devkit

[Deutsch](README.md)

Development helper for a jailbroken Kindle. The app "Kindle Devkit" keeps the Kindle awake, so Wi-Fi and SSH stay reachable while you develop, and shows battery, Wi-Fi address and SSH at a glance. With `kdev` you control the Kindle from your computer.

This project is not made by Amazon. It is meant for developers, not for everyday use: an awake Kindle uses much more battery.

## Parts

| Part | Where | Purpose |
| --- | --- | --- |
| KPM package `kindle-devkit` | `package/` | keep-awake mode on the Kindle: no screen saver, no sleep |
| App "Kindle Devkit" | library | status and control of the keep-awake mode, battery guard, language |
| Quick actions | library | **Dev: keep awake on (4 h)** and **Dev: keep awake off** |
| `kdev` | `host/kdev` | control over SSH from your computer: keep-awake, status, screenshot, copy files, install KPM packages, rescan the library, logs |
| App kit | `package/appkit/` | shared part for Kindle apps, see [docs/appkit.md](docs/appkit.md) |

## The app "Kindle Devkit"

Open the entry **Kindle Devkit** in the library.

- **Status:** keep-awake on or off with an icon, time left and end ("3 h 12 min left · until 19:16") or "Infinite", battery in percent, whether it charges, Wi-Fi address, whether the SSH server of Jobman runs and on which port. After the end it says why the mode ended: time was up, battery guard, or by hand.
- **Keep awake:** 15 min, 1 h, 4 h, 8 h, 24 h or "Infinite". The chosen button is black.
- **Custom duration …:** a number in minutes or hours, from 1 minute to 24 hours. - and + change it in steps of 5 minutes or 1 hour.
- **Until a time …:** choose hour and minute (in steps of 5 minutes). The Kindle's time counts, the same as in its title bar. If the time has passed today, it means tomorrow; the dialog shows "today" or "tomorrow".
- **Turn off:** ends keep-awake, the Kindle saves power again.
- **Battery guard:** Off, 10, 15, 20 or 30 %. Below this level every mode ends, also "Infinite", but only when no charger is connected. If the battery is already too low, the Kindle refuses the mode. Default: 15 %.
- **Language:** German or English, by default like the Kindle.

Keep-awake runs on without the app, also after you close it. "Infinite" ends only with **Turn off**, the battery guard or a restart of the Kindle. Every restart ends keep-awake.

## Setup

1. Create the configuration and enter the Wi-Fi address of the Kindle, for example `KINDLE_HOST=192.0.2.17`:
   ```sh
   host/kdev config
   ```
2. On the Kindle, turn on SSH over Wi-Fi in Jobman.
3. Allow the login with your SSH key. The Kindle asks once for the SSH password:
   ```sh
   host/kdev setup-key
   ```
4. Install the package on the Kindle:
   ```sh
   host/kdev install-devkit
   ```

Optional: put `host/kdev` into your `PATH`, for example with `ln -s "$PWD/host/kdev" ~/.local/bin/kdev`.

An update with `kdev install-devkit` does not interrupt a running keep-awake mode.

## Use from your computer

```sh
kdev awake on 6h            # awake for 6 hours (at most 24 h)
kdev awake on inf           # awake until "awake off", battery guard or restart
kdev awake on until 18:00   # awake until 18:00 Kindle time, else tomorrow
kdev status                 # keep-awake, battery, battery guard, SSH, address
kdev app                    # open the app on the Kindle
kdev screenshot             # screen as PNG
kdev wait                   # wait until the Kindle answers
kdev awake off              # save power again
kdev help                   # all commands
```

`kdev status` prints one `name=value` line per fact, for example `awake=on`, `awake_mode=timed` or `infinite`, `awake_left_min=95` or `inf`, `awake_until=18:00`, `battery=58`, `charging=false`, `battery_guard=15`, `ssh=on`, `ssh_port=22`, `wifi_address=192.0.2.17`. After a mode ended it shows `awake_ended=time`, `battery` or `off`.

On the Kindle itself the same works with `kpm launch kindle-devkit awake-on 4h`, `awake-on inf`, `awake-on until 18:00`, `awake-off` and `status`.

## Settings

The app changes the settings itself. You can also edit `/mnt/us/kindle-devkit/settings.txt` (over USB: `kindle-devkit/settings.txt`), one setting per line:

| Setting | Values | Default |
| --- | --- | --- |
| `lang` | `auto`, `de`, `en` | `auto` (like the Kindle) |
| `battery_min` | `off`, `10`, `15`, `20`, `30` | `15` |

Invalid values count as the default. Uninstalling keeps the file.

## What the package creates on the Kindle

| Place | Content |
| --- | --- |
| `/mnt/us/kmc/kpm/packages/kindle-devkit/` | the package (KPM) |
| `/mnt/us/kindle-devkit/settings.txt` | settings |
| `/mnt/us/documents/kdev-*.sh` | the library entries |
| `/var/local/mesquite/kindle-devkit/` and an entry in `/var/local/appreg.db` | the app page and its registration with the Kindle (as for every Kindle web app) |
| `/tmp/kindle-devkit/` | keep-awake mode, log, app session; gone after every restart |

The package writes nothing to the root file system and nothing to `/etc`. Uninstalling ends keep-awake and removes the app and the library entries.

## Security

The small server of the app listens only on `127.0.0.1` and only while the app is in front. Every session has a random port and a random token. The server accepts only `GET`, checks `Host`, refuses requests with `Origin` (pages in the Kindle browser always send one), and knows only a fixed list of actions with checked values. Details: [docs/appkit.md](docs/appkit.md).

## When the user interface hangs

If the Kindle shows an app without a title bar, or no home screen, the interface service (`lab126_gui`, `framework`) has often stopped, for example after the X server crashed. A restart of the Kindle is not needed.

1. Check the state:
   ```sh
   kdev checkup
   ```
   Each line starts with `ok` or `FAIL`. On a `FAIL`, the command ends with code 1.
2. Start the user interface again:
   ```sh
   kdev ui-restart
   ```
   The command checks before and after. If everything runs, it does nothing. `--force` restarts the interface anyway.

Running programs such as Tailscale keep running.

## Limits

- A sleeping Kindle has no Wi-Fi. `kdev` cannot wake it. Turn keep-awake on while the Kindle is awake.
- "Until a time" uses the Kindle's clock. If the Kindle is set to another time zone than your computer, the times differ. A daylight saving change during the night can move the end by one hour.
- `kdev screenshot` needs `python3` with Pillow and an 8-bit framebuffer, as on the Paperwhite 4.
- Keep-awake uses the property `preventScreenSaver` of the Kindle service `powerd`. Tested on a Paperwhite 4 with firmware 5.18.1.

## Tests

```sh
sh tests/run.sh             # device logic, app server, session, texts; also runs on the Kindle
sh tests/check-i18n.sh      # language files complete
shellcheck host/kdev tools/build.sh
shellcheck -s sh -x package/*.sh package/app/api.sh package/appkit/*.sh package/scriptlets/*.sh tests/*.sh
```

`tests/run.sh` checks the JavaScript files with `node` if it is installed.

## License

MIT, see [LICENSE](LICENSE).
