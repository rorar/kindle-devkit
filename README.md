# kindle-devkit

[Deutsch](README.de.md)

Development helper for a jailbroken Kindle. The app "Kindle Devkit" keeps the Kindle awake, so Wi-Fi and SSH stay reachable while you develop, and shows battery, Wi-Fi address and SSH at a glance. With `kdev` you control the Kindle from your computer.

"Kindle Devkit" is an unofficial developer helper, not an official Kindle or Amazon development kit, and not made, endorsed or supported by Amazon (see [Legal](#legal)). It is meant for developers, not for everyday use: an awake Kindle uses much more battery.

<p>
<img src="docs/images/app/main.png" width="260" alt="The app Kindle Devkit: keep-awake off, battery, Wi-Fi address, SSH and light, buttons for 15 min to Infinite, battery guard">
<img src="docs/images/app/power-menu.png" width="260" alt="Power menu: Reload, Restart user interface, Refresh screen, Restart, Shut down">
<img src="docs/images/library/tiles.png" width="260" alt="Library tiles of Kindle Devkit and Tailscale; the round mark at the bottom right shows an app update (check mark: updated, arrow: available)">
</p>

<sub>Screenshots from the emulator (Paperwhite 4, firmware 5.18.1, no network; 10.0.2.15 is the emulator's own address).</sub>

<p>
<img src="docs/images/app/scroll.gif" width="300" alt="Animation: the app page from top to bottom: status, keep awake, battery guard, light while awake, dim when not touched, remember after restart, close blocking dialogs, restart after a white screen, record display crashes, quick actions, app updates, language">
</p>

## Parts

| Part | Where | Purpose |
| --- | --- | --- |
| KPM package `kindle-devkit` | `package/` | keep-awake mode on the Kindle: no screen saver, no sleep |
| App "Kindle Devkit" | library | status and control of the keep-awake mode, battery guard, light, remember after restart, close blocking dialogs, quick actions, language, reset, power menu |
| Quick actions | library | single entries to choose, each with its own tile: awake 1 h, 4 h, infinite, off, refresh screen, restart user interface (default: none) |
| `kdev` | `host/kdev` | control over SSH from your computer: keep-awake, status, remember, close dialogs, quick actions, reset, power, screenshot, copy files, install KPM packages, rescan the library, logs |
| App kit | `package/appkit/` | shared part for Kindle apps, see [docs/appkit.md](docs/appkit.md) |

## The app "Kindle Devkit"

Open the entry **Kindle Devkit** in the library (a tile with a terminal symbol and "Devkit" below it).

- **Status:** keep-awake on or off with an icon, time left and end ("3 h 12 min left · until 19:16") or "Infinite", battery in percent, whether it charges, Wi-Fi address, whether the SSH server of Jobman runs and on which port. After the end it says why the mode ended: time was up, battery guard, or by hand.
- **Keep awake:** 15 min, 1 h, 4 h, 8 h, 24 h or "Infinite". The chosen button is black.
- **Custom duration …:** a number in minutes or hours, from 1 minute to 24 hours. - and + change it in steps of 5 minutes or 1 hour.
- **Until a time …:** choose hour and minute (in steps of 5 minutes). The Kindle's time counts, the same as in its title bar. If the time has passed today, it means tomorrow; the dialog shows "today" or "tomorrow".
- **Turn off:** ends keep-awake, the Kindle saves power again.
- **Battery guard:** Off, 10, 15, 20 or 30 %. Below this level every mode ends, also "Infinite", but only when no charger is connected. If the battery is already too low, the Kindle refuses the mode. Default: 15 %.
- **Light while awake:** "Unchanged", "Off" or a level (4, 8, 12; 1 to 24 in the settings file). Applied when keep-awake starts; a change during keep-awake applies at once. When keep-awake ends, the level from before comes back. See [Light](#light).
- **Dim when not touched:** Off, 1, 5 or 15 min. After this time without a touch, the light goes to the level **Dim to** (default: off); the next touch brings it back.
- **Remember after restart:** Off or On. With On, keep-awake and the light come back after a restart of the Kindle, see [Remember after restart](#remember-after-restart). Default: Off.
- **Close blocking dialogs:** Off or On. With On the Kindle closes the dialog "Cloud Not Available" by itself whenever it appears, see [Blocking dialogs](#blocking-dialogs). The row counts how often it was closed since the start. Default: Off.
- **Restart after a white screen:** On or Off. With On the interface starts again by itself when the display server (X) crashed, see [White screen](#white-screen-ui-guard-and-watchdog). The row says how often X restarted since the start. Default: On.
- **Record display crashes (for troubleshooting):** Off or On, with a warning: On changes a setting of the whole Kindle (where crash data goes), and Amazon's own crash reports may change. Only for troubleshooting; switch it off afterwards. Default: Off.
- **Quick Actions:** **Choose …** opens a list with check boxes: keep awake 1 h, keep awake 4 h, keep awake infinite, keep awake off, refresh screen, restart user interface. Each chosen action becomes its own entry in the library and runs with one tap, without the app. Its tile shows the symbol of the action large (an eye for awake, a closed eye for off, a Kindle with an arrow for refresh, an arrow in a circle for restart), a short name below ("1 h", "4 h", "always", "off", "Refresh", "Restart UI") and the Devkit symbol small at the bottom right. The row names the chosen actions. Default: none, only the app.
- **App updates:** **Updates …** opens the dialog: installed version, what the app knows; with Wi-Fi it checks at once when it opens (**Checking** with moving dots, then **The app is up to date.** with the time of that check, or why the check did not work), without Wi-Fi it says **At the last check on TIME the app was up to date.** and **No Wi-Fi** (or **Not checked yet.**), **Automatic update** (Off, Check only, Install; default Check only), **How often** (daily, weekly, monthly; default weekly) and **Check now** (while it checks, **Checking** with three dots that appear one after the other). The app checks only with Wi-Fi, against the releases of kindle-devkit on GitHub. A newer version shows as **Update available: X** at the top of the app, with **Install** and **What is new**, and as a small arrow at the bottom right of the library tile. The update runs through KPM in the background; the tile shows three dots meanwhile, the app reloads by itself when it is done, and keep-awake, settings and the autostart go on as before. If the new version does not install or does not answer, the version before comes back by itself (tile with an exclamation mark). The state of an update shows as a banner at the very top of the app (state icon, one line, a button), and a tap on **Install** shows "Update started" at the bottom. If a release needs a restart of the Kindle or the app afterwards, the app says so before the install and asks; afterwards the banner says **Restart the Kindle to finish the update** with a **Restart** button, and the tile shows a warning sign until the Kindle was restarted. "Install" installs on its own only when no action of the app runs, the battery has at least 20 % or the charger is connected, and no firmware update runs.
- **Language:** German or English, by default like the Kindle.
- **Info** (at the foot): unofficial note, trademarks, MIT license and version; **Reload** (black button: loads this page again without closing the app, when it hangs); links to the source code and this guide on GitHub, which open in the Kindle's browser after a question (needs Wi-Fi).
- **Reset** (button with the circular arrow, top right, left of the power button): see [Reset](#reset).
- **Power** (button with the power symbol, top right): see [Power](#power).

When the app opens, it shows the app icon with three growing dots at once, until the Kindle sends the first status; only then the finished page appears. "No connection" shows only when no answer came within 10 seconds, or when the server stops answering later; then only the error and **Reload** show, and **Reload** opens the app again. The server of the app runs as long as the app is on the screen, and starts again by itself if it ends. The page follows the finger when you swipe; a button acts only when the finger lifts, and only if the finger did not swipe.

Keep-awake runs on without the app, also after you close it. "Infinite" ends only with **Turn off**, the battery guard or a restart of the Kindle. A restart ends keep-awake, unless **Remember after restart** is on.

### Reset

The button with the circular arrow asks once and names what happens; the confirm buttons sit low on the screen, far from the button at the top. Then:

- keep-awake ends, and the light goes back to the level from before,
- `settings.txt` is made new from `settings.default`; only the language stays,
- the remembered state (`state.txt`) and the autostart job are removed,
- the quick actions leave the library; the app stays.

The kill switch `NO_AUTOSTART` stays if you created it. From the computer: `kdev reset` (asks "Really? [y/N]", `-y` without asking).

### Remember after restart

With **Remember after restart** on (`remember=on`), kindle-devkit writes the file `/mnt/us/kindle-devkit/state.txt` on every change of keep-awake and the light:

```
awake=inf               # or: until 1765400000 (end in epoch seconds), or: off
awake_label=inf         # what was chosen, for the app
light_user=15           # your level, if kindle-devkit changed the light
```

The file is written as a file of its own and then renamed, so it is never half written. The dim settings are in `settings.txt` anyway.

kindle-devkit also writes the upstart job `/etc/upstart/kindle-devkit.conf`. It runs once per start, when the Kindle interface is ready (`framework_ready`), and starts `launch.sh boot-restore` in the background, so it does not hold up the start. `boot-restore`:

1. does nothing if the file `/mnt/us/kindle-devkit/NO_AUTOSTART` exists (kill switch, can be created over USB),
2. starts the watcher for blocking dialogs if `auto_dismiss_dialogs=on` or `ui_watchdog=on`; removes the job if `remember`, `auto_dismiss_dialogs` and `ui_watchdog` are all `off` by now, and `state.txt` if `remember` is `off`,
3. waits at most 120 seconds until `powerd` answers,
4. puts the light back to `light_user`,
5. turns "Infinite" on again. A mode with an end only goes on if the end still lies ahead, and ends at the same time as before; it is never extended. If the end lies more than 24 hours ahead (wrong clock), it stays off. The battery guard applies here too.

When keep-awake runs again, it sets the light of the mode (`light_awake`) as at every start. Each step is in the log `/tmp/kindle-devkit/kindle-devkit.log`.

**Restart** and **Shut down** in the power menu end keep-awake first as before, but keep the remembered state: it comes back after the start. With **Off**, kindle-devkit removes the job and `state.txt` at once.

### Power

The button at the top right opens the menu **Power**:

- **Reload:** loads only this page again, without a question; the app stays open and the Kindle's interface keeps running. Use it when the page hangs or says "No connection to the app".
- **Restart user interface:** restarts the Kindle user interface (`lab126_gui`), like `kdev ui-restart --force`. All apps close; keep-awake, Wi-Fi, SSH and Tailscale keep running. The home screen takes about two minutes; until then the old picture stays on the screen. Not needed to reload the page: that is **Reload**. On 2026-12-13 the X server of a Paperwhite 4 that had run for 6 hours aborted during this restart (heap damage found while it closed a client; the damage came from a dialog tap of kindle-devkit 0.7.0 1½ hours earlier, see [Synthetic taps](#synthetic-taps-and-the-x-server)); the UI watchdog brought the interface back. Since then kindle-devkit watches the restart: if X is restarted during it, it starts the interface itself at once and writes a crash log.
- **Refresh screen:** a full refresh of the e-ink screen (one black flash) with the FBInk of KMC (`/var/local/kmc/bin/fbink -f -s`), else with `eips`. It clears leftovers of old pictures; the content stays.
- **Restart:** restarts the Kindle.
- **Shut down:** turns the Kindle off completely. Press the power button to start it again.
- **Cancel.**

**Restart user interface**, **Restart** and **Shut down** ask once more and name what happens. The confirm button sits below all rows of the menu, never where you just tapped. Before a restart or shutdown, kindle-devkit ends keep-awake like **Turn off** and puts the light back to the level from before. The action starts 3 seconds after the answer to the app (refresh: 1 second).

Afterwards SSH and Wi-Fi are gone. Jobman does not start its SSH server by itself: after every start, switch SSH on again in Jobman on the Kindle. The Kindle's own service `sshd` starts no SSH server, because its program `/usr/local/sbin/dropbear` is missing.

How the Kindle does it (Paperwhite 4, firmware 5.18.1):

| Action | Command |
| --- | --- |
| User interface | `initctl restart lab126_gui`, or `start` if it is down |
| Refresh | `fbink -q -f -s` (FBInk of KMC or libkh); without FBInk `eips -s w=…,h=… -f` |
| Restart | the powerd property `deviceRestart` (the Kindle's update job restarts this way, `ota-update.conf`); if no shutdown has begun after 30 seconds, `reboot` |
| Shut down | `poweroff` without `-f`: upstart runs `shutdown -h -P now` |

With **Remember after restart** on, the question also says that keep-awake and the light come back after the start.

Restart and shutdown therefore go through the Kindle's upstart job `shutdown`: it shows the shutdown picture, stops the services, finishes writing the file systems and ends with `reboot -f` or `poweroff -f` (as on a shutdown with an empty battery).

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

An update with `kdev install-devkit` does not interrupt a running keep-awake mode. The autostart job and `state.txt` stay over an update.

Quick actions on an update from 0.4.0: up to 0.4.0, **Dev: keep awake on (4 h)** and **Dev: keep awake off** were always in the library. An update from 0.4.0 keeps exactly these two (`quick_actions=awake-4h,awake-off`; the entry is now called **Dev: keep awake 4 h**). A new install puts only the app into the library.

### Blocking dialogs

A Kindle without an Amazon account (not registered) shows the dialog "Cloud Not Available – You must register your Kindle to view and download items from the Cloud" with **Cancel** and **Register** each time the library opens. It stays on top, also over the home screen, until someone taps **Cancel**; screenshots and tests then get stuck on it.

How it appears: the library app of the Kindle (`KPPMainApp`, React Native) shows it as its own X window ("Modal Window", 864 × 371 pixels). No log line and no lipc event names it. It could only be suppressed by registering the Kindle or by changing the firmware app; kindle-devkit does neither. It closes the dialog instead, once on request or with a watcher:

- **Agents and scripts: use `kdev dismiss`** when a screenshot shows a blocking dialog over the page, and leave the watcher off. It closes the known dialogs once, with the same safety rules as the watcher (below), but without its limit per hour: only while the user interface runs, only when the dialog and all visible windows are the same at two looks 2 seconds apart, not while a finger touches the screen, and only when the window list right before the tap is still the same. Otherwise it taps nothing and prints `wait changing`, `wait finger` or `wait ui` (exit code 4); ask again a few seconds later. `kdev update-test` does this.
- **Close blocking dialogs** (`auto_dismiss_dialogs`, **default `off`**) is for unattended test setups only. The X crashes that came after automatic closings up to 0.7.0 were caused by the tap itself and are fixed in 0.7.1 (see [Synthetic taps](#synthetic-taps-and-the-x-server)); the default stays `off`.
- With `on` it starts a watcher. Every 5 seconds it looks at the window list (`xwininfo`). Only when a modal window of the library app stands exactly at this place in this size, and the pixels of its title and text are exactly those of "Cloud Not Available" (English) or "Cloud ist nicht verfügbar" (German), it taps **Cancel**: it writes a finger tap to the touch device, the same events a finger makes. If the dialog is still there, it taps once more, else it waits a minute. Each closing is logged in `/tmp/kindle-devkit/kindle-devkit.log`.
- It taps only when the screen is still: the user interface runs, no shutdown has begun, and at two looks 2 seconds apart the dialog, all visible windows and the app in front are the same (an app that opens or closes changes the window list). Right before the tap it reads the window list once more. It does not tap while a finger touches the screen (the touch screen sent interrupts within the last second), and never when X gives no answer. At most one tap every 20 seconds and 10 per hour. After the tap it checks only the pixels, without asking X while the dialog closes. Each decision is in the log with the visible windows, for example `dialog seen: cloud-not-available-de; app com.lab126.KPPMainApp; windows: …`, `dialog …: not tapped, the screen changed` or `dialog …: tap at 541,786 (x.restarts 0, Xorg 3178)`.
- So that the watcher also runs after a restart, **On** writes the same autostart job as **Remember after restart**. An update keeps the setting as it is.
- `kdev dismiss` also closes "Application Error" (an app could not start); the watcher leaves that one, because it can report a crash. Other dialogs stay; `kdev dismiss` only names their window (`unknown …`). `kpm launch kindle-devkit dismiss app-error` closes only "Application Error"; the app kit of other packages (kindle-tailscale) uses it when its app did not start.

A dialog that kindle-devkit does not know exactly like this (another language, firmware or text) is never tapped.

#### Synthetic taps and the X server

A tap is written to the touch screen device as multitouch protocol B: slot 0, a tracking ID, x, y; 100 ms later the same slot with the tracking ID -1 (finger up). Amazon's X input driver (`multitouch.so`) stores the start point and start time of each finger in arrays of 16 entries indexed by the tracking ID, **without a range check**. kindle-devkit 0.7.0 and older sent the ID `seconds % 30000 + 1`; each tap wrote its x, y and time up to 240 kB behind the driver's data into the X server's memory, and X crashed later (seconds to hours) when it used what was hit. All three crash cores of a Paperwhite 4 (2026-12-13 21:03, 2026-12-14 12:04 and 13:38) hold the tap position 541,786 exactly where the ID of a tap points; the emulator with the same `Xorg` and `multitouch.so` shows the same. Since 0.7.1 every tap uses the tracking ID 9 (`TOUCH_TAP_ID` in `package/dialogs.sh`): inside 0–15 and clear of the IDs 0 and 1 the touch panel gives real fingers; an ID outside 0–15 is refused. **After updating from 0.7.0, restart the Kindle once**: damage from earlier taps that X has not noticed yet stays in the running X server. Anything else that writes touch events (own scripts, other tools) must keep the tracking ID within 0–15 too.

### White screen: UI guard and watchdog

On 13 December 2026 a Paperwhite 4 (firmware 5.18.1) showed only a white screen. The X server of the Kindle had crashed (`Segmentation fault` in `/var/log/Xorg.0.log.old`). The Kindle starts X again by itself (upstart job `x_monitor`), but not its user interface (`lab126_gui` and `framework`): that starts only at boot. The same happened on 9 and 11 December, when an app closed and when KOReader started. On the 13th the crash came 3 seconds after the dialog watcher had tapped **Cancel**, on 14 December again seconds after an automatic closing. The cause was the tap's tracking ID, fixed in 0.7.1 (see [Synthetic taps](#synthetic-taps-and-the-x-server)); whether the crashes of 9 and 11 December had the same cause is open. The watcher taps only when the screen is still (see above), and it stays off by default, meant only for unattended test setups.

- **UI guard** (always on while keep-awake, the dialog watcher or the watchdog runs). It knows an X crash by the firmware's counter `/var/run/upstart/x.restarts`: when it grew since the interface last ran, X runs again and `lab126_gui` is stopped, it waits 15 seconds and then writes `/mnt/us/kindle-devkit/crash-DATE-TIME.log`. Any other stop of `lab126_gui` or `framework` that lasts 45 seconds after they ran is logged too (someone may have stopped the interface on purpose, so only logged). The log has the reason, `x_restarts`, the state of the jobs, the end of `Xorg.0.log.old` (the X server that crashed), the X and upstart lines and the last 50 lines of `/var/log/messages`, the end of the kindle-devkit log, memory, and the names of the Kindle's newest crash reports and rotated system logs. The newest 10 logs are kept, on the USB storage. `kdev status` shows the newest as `ui_crash_last`, and `x_restarts=N` when X was restarted since the start of the Kindle.
- **UI watchdog** (setting `ui_watchdog`, default `on`; app row **Restart after a white screen**): after an X crash the guard starts the user interface again (`initctl start lab126_gui`), like **Restart the interface** in the power menu. At most 3 times an hour; not while KOReader runs (it may stop the interface itself), not during a shutdown or a firmware update, not when X does not run, not when `/mnt/us/DONT_START_FRAMEWORK` exists. The watchdog runs in the dialog watcher process; because it is on by default, the autostart job exists by default, so it runs after a restart too. Switch it with `kpm launch kindle-devkit ui-watchdog on|off|status`. Checked in the emulator: X killed with SIGSEGV, the home screen came back by itself.
- **Record display crashes** (setting `crash_capture`, default `off`; `kdev crash capture on|off`): for troubleshooting only. X crashes without a backtrace and with a core size limit of 0, so nothing shows where it crashed. With `on`, kindle-devkit saves the kernel setting `/proc/sys/kernel/core_pattern` (to `/mnt/us/kindle-devkit/core_pattern.saved`) and sets a pipe to its handler `corecatch.sh`. The kernel then gives every core to the handler, also with the limit 0. The handler keeps only cores of X (gzip, at most 16 MB, the newest 3, in `/mnt/us/kindle-devkit/cores/`) and passes every other core on as before (to the previous pipe handler, or as a file with the program's own size limit; limit 0: no core, as before). **This changes a setting of the whole Kindle**; Amazon's own crash reports may change while it is on. `off`, **Reset**, uninstalling and every update put the saved setting back byte for byte. The kernel forgets the setting at a restart; while `on`, the autostart job sets it again. `kdev crash pull` copies the cores to your computer and prints where X stopped (`sigframe.py`: program counter, link register, fault address, with the library and offset). Switch it off when you are done.

## Use from your computer

```sh
kdev awake on 6h            # awake for 6 hours (at most 24 h)
kdev awake on inf           # awake until "awake off", battery guard or restart
kdev awake on until 18:00   # awake until 18:00 Kindle time, else tomorrow
kdev status                 # keep-awake, battery, battery guard, SSH, address
kdev app                    # open the app on the Kindle
kdev app reload kindle-tailscale  # load an open kit app page again
kdev screenshot             # screen as PNG
kdev wait                   # wait until the Kindle answers
kdev awake off              # save power again
kdev light 5                # light at level 5 (0 to 24, or off)
kdev light restore          # light as before kindle-devkit changed it
kdev light status           # light, saved level, dim settings
kdev power refresh         # one full refresh of the screen
kdev power ui              # restart the user interface (asks if it runs)
kdev power reboot          # restart the Kindle (asks "Really? [y/N]")
kdev power poweroff -y     # shut the Kindle down without asking
kdev remember on            # bring keep-awake and the light back after a restart
kdev remember               # setting, job and remembered state
kdev quick awake-4h,awake-off  # these quick actions in the library (off, on or a list)
kdev dismiss                # close known blocking dialogs once (agents: use this)
kdev dialogs on             # always close "Cloud Not Available" by itself (unattended tests only)
kdev crash capture on       # record X crashes (troubleshooting; changes core_pattern)
kdev crash pull             # copy the X cores here and show where X stopped
kdev reset                  # back to the start, the language stays (asks "Really? [y/N]")
kdev update-test kindle-tailscale  # test an app update on this Kindle and go back (see below)
kdev help                   # all commands
```

`kdev status` prints one `name=value` line per fact, for example `awake=on`, `awake_mode=timed` or `infinite`, `awake_left_min=95` or `inf`, `awake_until=18:00`, `battery=58`, `charging=false`, `battery_guard=15`, `ssh=on`, `ssh_port=22`, `wifi_address=192.0.2.17`. After a mode ended it shows `awake_ended=time`, `battery` or `off`. For the light: `light=15`, `light_max=24`, `light_user=15` (the saved level, only when kindle-devkit changed the light), `light_dimmed=true` or `false`, `light_awake`, `light_dim_after`, `light_dim` and `touch_detect=true` (the Kindle reports touches). At the end: `remember=on` or `off`, `autostart=on` or `off` (the job exists), `no_autostart=true` (only if the kill switch exists) and `quick_actions=awake-4h,awake-off` (the entries in the library), then `auto_dismiss_dialogs=on` or `off`, `dialog_watcher=on` or `off` (the watcher runs), `dialogs_dismissed=2` (closed since the start) and `dialog_last=11:02 cloud-not-available-en`, then `ui_watchdog=on` or `off`, `x_restarts=1` (only after an X crash), `ui_crash_last=/mnt/us/kindle-devkit/crash-20261213-151045.log` (only if there is one), and last `crash_capture=on` or `off`, `core_pattern=ours` or `system` and `cores=0`.

On the Kindle itself the same works with `kpm launch kindle-devkit awake-on 4h`, `awake-on inf`, `awake-on until 18:00`, `awake-off`, `light 5`, `light restore`, `light status`, `power ui`, `power refresh`, `power reboot`, `power poweroff`, `remember on`, `remember off`, `remember status`, `quick LIST`, `dismiss`, `dialogs on`, `dialogs off`, `dialogs status`, `ui-watchdog on`, `ui-watchdog off`, `ui-watchdog status`, `reset` and `status`.

### Test an app update on the Kindle

`kdev update-test APP [STEP]` runs the self-update of a kit app (app kit 3; `kindle-tailscale`, `kindle-devkit` or another) on the connected Kindle and puts everything back. The test version is the real build of the installed version from `dist/repo/` of the app's checkout (`--repo DIR`; default: the folder next to kindle-devkit) with only the version raised and a "What is new" text; it is never published.

| Step | What it does and checks |
| --- | --- |
| `setup` | Checks that the installed files are the real build, makes the test version (patch + 1, or `--to X.Y.Z`), saves settings, update state, library entry, KPM repositories, autostart job, `core_pattern` and (kindle-tailscale) tailscaled with a hash of its login, copies the test repository to `/mnt/us/update-test/APP` and sets `update_url` to it. |
| `check` | Opens the app and asks its app server `update-check`, as **Check now** does. State `available` with the test version, "What is new", the `# Icon:` line of the library entry is the badge; screenshots of the page and the library. |
| `install` | `update-install`, as **Install now** does; follows `running` to `updated`, the new version, the update log, the kit's health check again, the tile `updated`. A loop on the Kindle samples every 2 s: state, tile, version; kindle-tailscale: tailscaled's PID, `BackendState`, `tailscale0`, a page through its proxy; kindle-devkit: keep-awake and its watchers. |
| `downgrade` | **OK** on the note, then the updater's way back: a live `update.pid` makes `uninstall.sh` keep everything, `kpm -y uninstall APP`, `kpm -y install file://BACKUP` (the backup the update made, if it has the files of the real build), the kit's health check. Same samples. |
| `restore` | `update_url`, update state and KPM repositories as saved, `/mnt/us/update-test` removed; checks the installed files byte for byte against the real build, settings and library entry against the saved ones, and `kdev checkup`. |
| `all` | The five steps (default); `restore` also after a failure. A summary, exit code 0 only if all passed. |

Each step waits until the user interface runs and prints `ok`, `FAIL` and `info` lines with times; a crash of X during a step (the firmware counter `x.restarts` grew) is a `FAIL`, because the interface restarted under the test. The files (plan, saved state, the samples of each run) are in `~/.local/state/kindle-devkit/update-test/APP`, screenshots in `shots/` there or in `--shots DIR`. `KDEV_LOCK=DIR` makes each step take a lock directory shared with other tools (tries every 30 s for `KDEV_LOCK_WAIT` seconds, default 1200). Tailscale stays logged in; the Kindle does not restart.

## Settings

The app changes the settings itself. You can also edit `/mnt/us/kindle-devkit/settings.txt` (over USB: `kindle-devkit/settings.txt`), one setting per line:

| Setting | Values | Default |
| --- | --- | --- |
| `lang` | `auto`, `de`, `en` | `auto` (like the Kindle) |
| `battery_min` | `off`, `10`, `15`, `20`, `30` | `15` |
| `light_awake` | `keep` (unchanged), `off`, `1` to `24` | `keep` |
| `light_dim_after` | `off`, `1`, `5`, `15` (minutes) | `off` |
| `light_dim` | `0` (off) to `24` | `0` |
| `remember` | `off`, `on` (keep-awake and light come back after a restart) | `off` |
| `quick_actions` | `off`, `on` (all) or a comma list of `awake-1h`, `awake-4h`, `awake-inf`, `awake-off`, `refresh`, `ui-restart` | `off` |
| `auto_dismiss_dialogs` | `off`, `on` (close "Cloud Not Available" by itself; unattended test setups only) | `off` |
| `ui_watchdog` | `off`, `on` (start the user interface again after an X crash, see [UI guard](#white-screen-ui-guard-and-watchdog)) | `on` |
| `crash_capture` | `off`, `on` (keep cores of X; changes the kernel setting `core_pattern`, see [UI guard](#white-screen-ui-guard-and-watchdog)) | `off` |
| `update_auto` | `off`, `check`, `install` (app updates in the background) | `check` |
| `update_check` | `daily`, `weekly`, `monthly` | `weekly` |
| `update_url` | empty (the GitHub releases), or a `manifest.v2.json` of another KPM repository (`https://` or `file:///`) | empty |

Invalid values count as the default. Uninstalling keeps the file. `remember` and `quick_actions` change the job and the library when you change them in the app, with `kdev` or with `kpm launch kindle-devkit remember|quick`; changed by hand in the file they apply at the next install (`remember=off` also at the next start).

## What the package creates on the Kindle

| Place | Content |
| --- | --- |
| `/mnt/us/kmc/kpm/packages/kindle-devkit/` | the package (KPM) |
| `/mnt/us/kindle-devkit/settings.txt` | settings |
| `/mnt/us/kindle-devkit/state.txt` | remembered state, only with `remember=on` |
| `/mnt/us/kindle-devkit/crash-*.log` | crash logs of the UI guard, the newest 10 |
| `/mnt/us/kindle-devkit/cores/`, `core_pattern.saved` | cores of X and the saved kernel setting, only with `crash_capture=on` |
| `/etc/upstart/kindle-devkit.conf` | autostart job for `boot-restore`, while `remember`, `auto_dismiss_dialogs`, `ui_watchdog` (default) or `crash_capture` is `on` |
| `/mnt/us/documents/kdev-*.sh` | the library entries: `kdev-app.sh` and the chosen quick actions |
| `/var/local/mesquite/kindle-devkit/` and an entry in `/var/local/appreg.db` | the app page and its registration with the Kindle (as for every Kindle web app) |
| `/tmp/kindle-devkit/` | keep-awake mode, saved light level, log, app session; gone after every restart |

The package writes one file to the root file system and `/etc`, while `remember`, `auto_dismiss_dialogs`, `ui_watchdog` (on by default) or `crash_capture` is `on`: the job `/etc/upstart/kindle-devkit.conf`. For it, the root file system is writable for a moment (`mntroot rw`) and read-only again at once (where Amazon's `mntroot ro` leaves it writable, as on firmware 5.14 and older, the package remounts it read-only itself and logs it); the job is read back and removed again if it is wrong. When all of them are off, kindle-devkit removes the job; so do **Reset** and uninstalling; an update keeps it. Kill switch: the file `/mnt/us/kindle-devkit/NO_AUTOSTART` (can be created over USB); then the job does nothing. Uninstalling ends keep-awake, brings the light back to the level from before, and removes the app, the library entries, the job and `state.txt`.

## Light

An awake Kindle keeps its light on the whole time. To spare it, keep-awake can turn the light off, set a level, or dim it after some minutes without a touch.

- The light is the property `flIntensity` of the Kindle service `powerd`: 0 (off) to `flMaxIntensity` (24 on a Paperwhite 4). Below it is `/sys/class/backlight/bl/brightness` (0 to 2047).
- Before kindle-devkit changes the light for the first time, it saves the level in `/tmp/kindle-devkit/light.user`. **Turn off**, the end of the time, the battery guard and uninstalling bring this level back.
- If you set the light yourself in the Kindle menu during keep-awake, your level counts: it stays at the end too.
- kindle-devkit sees touches by the counter of the touch screen controller in `/proc/interrupts` (`gt9xx-ts` on a Paperwhite 4). The counter grows only with touches. While the light is dimmed, the watcher reads it every second, otherwise every 10 seconds; this costs almost no CPU time. The Kindle interface holds the input devices themselves, hence this way.
- If kindle-devkit finds no such counter (`touch_detect=false`), dimming is a plain timer from the start of keep-awake. Then opening the app brings the light back, as do `kdev light restore` and **Turn off**.

## Security

The small server of the app listens only on `127.0.0.1` and only while the app is in front. Every session has a random port and a random token. The server accepts only `GET`, checks `Host`, refuses requests with `Origin` (pages in the Kindle browser always send one), and knows only a fixed list of actions with checked values. Details: [docs/appkit.md](docs/appkit.md).

## When the user interface hangs

If the Kindle shows an app without a title bar, or no home screen, the interface service (`lab126_gui`, `framework`) has often stopped, for example after the X server crashed. A restart of the Kindle is not needed.

1. Check the state:
   ```sh
   kdev checkup
   ```
   Each line starts with `ok` or `FAIL`. On a `FAIL`, the command ends with code 1. `x_restarts_since_boot` is a `warn` line when X crashed since the start (only `FAIL` lines, a stopped interface, give code 1); `xorg_crash_lines` counts crash lines in `Xorg.0.log` and `Xorg.0.log.old`, `crash_reports_in_documents` the Kindle's crash reports, `devkit_crash_logs` the logs of the UI guard. While the interface is down it also shows the end of `Xorg.0.log.old` and the newest rotated system log in `/var/local/log/`.
2. Start the user interface again:
   ```sh
   kdev ui-restart
   ```
   The command checks before and after. If everything runs, it does nothing. `--force` restarts the interface anyway. Before it starts the interface, it copies the traces to `kdev-evidence-<time>.txt` in the current folder (end of `Xorg.0.log.old`, `x.restarts`, the last 300 lines of `/var/log/messages`, memory, the devkit log): they are gone once the log rotates. `kdev power ui` does the same through the package and asks before it restarts a running interface.

Running programs such as Tailscale keep running.

## Limits

- A sleeping Kindle has no Wi-Fi. `kdev` cannot wake it. Turn keep-awake on while the Kindle is awake.
- "Until a time" uses the Kindle's clock. If the Kindle is set to another time zone than your computer, the times differ. A daylight saving change during the night can move the end by one hour.
- `kdev screenshot` needs `python3` with Pillow and an 8-bit framebuffer, as on the Paperwhite 4.
- Keep-awake uses the property `preventScreenSaver` of the Kindle service `powerd`. Tested on a Paperwhite 4 with firmware 5.18.1.
- The touch that brings back a dimmed light also acts on the screen, for example on a button of the app.
- **Restart** and **Shut down** are checked against the Kindle's code (upstart, powerd) and with stand-ins in the tests, but were not triggered on a device. **Restart user interface** and **Refresh screen** are checked on a Paperwhite 4.
- `boot-restore` is checked on a Paperwhite 4 without a real restart: watcher stopped, state in `/tmp` deleted, then `launch.sh boot-restore`. That upstart runs the job at the start is checked by the kit test of the job script.
- Closing dialogs knows only the Paperwhite 4 with firmware 5.18.1 in German and English; windows and pixels come from the emulator with the stock firmware; the German "Cloud ist nicht verfügbar" was recognized and closed on a Paperwhite 4. On other models, firmwares or languages it does not recognize the dialogs and taps nothing.
- Touch detection is checked only on a Paperwhite 4. Other Kindle models have other touch controllers; their names are guesses (`cyttsp`, `zforce`, `elan`, `goodix`).

## Tests

```sh
sh tests/run.sh             # device logic, app server, session, texts; also runs on the Kindle
sh tests/check-i18n.sh      # language files complete
node tests/kit-web.js package/appkit/web/appkit.js package/app/waf/app.js package/app/waf/index.html   # touch and loading screen of the kit, buttons of the app
sh tools/icons.sh           # all tiles and app.png again from tools/icons/ (needs Pillow and rsvg-convert)
shellcheck host/kdev host/update-test.sh tools/build.sh tools/icons.sh
shellcheck -s sh -x package/*.sh package/app/api.sh package/appkit/*.sh package/scriptlets/*.sh tests/*.sh
```

`tests/run.sh` checks the JavaScript files with `node` if it is installed, and then also runs `tests/kit-web.js`. Each block of tests that cannot run prints `skip - GROUP: needs TOOL`; the last line counts them ("693 passed, 0 failed, 0 skipped").

### All checks in one run

```sh
sh tools/dev-check.sh            # which tools are there, which tests are skipped without the others
sh tools/check-all.sh --fast     # static checks: shellcheck, ruff, actionlint, texts, shared files, about 15 s
sh tools/check-all.sh            # --full: also tests/run.sh with busybox 1.28.3 and 1.34.1, about 6 min
sh tools/check-all.sh --strict   # a skipped test counts as a failure (CI)
```

`tools/dev-requirements.tsv` lists every tool with its lowest version, the version of the development container, what is skipped without it, and the Arch and Debian packages. `tools/dev-check.sh` exits with 1 if a required tool is missing. `tools/check-all.sh` ends with each step, its time, and the reason of each skip; `--emu` adds `tests/emulator/run.sh` (not in CI: too heavy; the nightly timer of `tests/emulator/ci/` runs it).

Kindles with firmware 5.11 to 5.15 have busybox 1.28.3, firmware 5.16 to 5.19 has 1.34.1 (read in the emulator). `--full` runs `tests/run.sh` once with each as `BUSYBOX`; `sh tools/dev/build-busybox.sh 1.28.3 ~/.local/opt/busybox-1.28.3` builds one (static, from busybox.net, checked by SHA-256). Some tests also need the kindle-tailscale checkout next to this one (or `KTS_REPO`) and a user other than root.

The icon tests compare PNG files byte for byte; the committed PNGs were made on Arch Linux (Pillow 13, zlib-ng-compat 2.3.3, DejaVu Serif Bold of `ttf-dejavu` 2.37+18+g9b5d1b2f). Another zlib gives the same pixels in other bytes, and Pillow 10.2 (Ubuntu 24.04) draws "always" one sub-pixel off, so these tests fail there; `tools/dev-check.sh` shows it (`pillow`, `zlib-ng-compat`, `dejavu-arch-build`).

`tools/dev/Containerfile` (Ubuntu 24.04) has every tool at a fixed version (a dated Ubuntu snapshot; release downloads and source builds checked by SHA-256). In it, `tools/check-all.sh --strict` runs with nothing skipped:

```sh
podman build -t kindle-dev -f tools/dev/Containerfile tools/dev
podman run --rm --userns=keep-id -v "$PWD:/src/kindle-devkit:Z" -v "$PWD/../kindle-tailscale:/src/kindle-tailscale:Z" \
    -w /src/kindle-devkit kindle-dev sh tools/check-all.sh --strict
```

`.github/workflows/check.yml` does the same on every push to `main` and every pull request. `tools/dev-check.sh`, `tools/check-all.sh`, `tools/dev-requirements.tsv`, `tools/sync-devtools.sh`, `tools/dev/` and `.github/workflows/check.yml` are the same in kindle-tailscale; this repository is their source. After a change run `sh tools/sync-devtools.sh --write`, commit, and copy them into kindle-tailscale with its `tools/sync-devtools.sh`. `sh tools/sync-devtools.sh --check [<kindle-tailscale checkout>]` (part of `--fast`) fails if a file was changed in one repository only.

Emulator tests run the package on emulated Kindles with Amazon's firmware and a real jailbreak. The emulator and the firmware are not in this repository; `tests/emulator/setup.sh` fetches them at pinned versions into `~/.cache/kindle-emu`:

```sh
tests/emulator/setup.sh     # once, about 20 min
tests/emulator/run.sh       # about 12 min, exit 0 = all passed
```

Requirements, scenarios and the firmware matrix: `tests/emulator/README.md`.

## Legal

"Kindle Devkit" is an unofficial developer helper. It is not an official Kindle or Amazon development kit, and it is not made, endorsed, or supported by Amazon.

"Kindle" and "Amazon" are trademarks of Amazon.com, Inc. or its affiliates. Other names and trademarks belong to their owners. The names are used only to say which device the tool works with.

kindle-devkit is published under the MIT license, see [LICENSE](LICENSE). [NOTICE.md](NOTICE.md) has this notice in English and German, [THIRD_PARTY.md](THIRD_PARTY.md) lists the parts of third parties with author, license and source. All three files are also in the package on the Kindle (`kmc/kpm/packages/kindle-devkit/`).
