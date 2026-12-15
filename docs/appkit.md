# App kit

The app kit is the shared part of a Kindle app: a KPM package with a page that mesquite shows (a WAF app), and a small HTTP server on `127.0.0.1` that runs only while the page is in front. kindle-devkit uses it for the app "Kindle Devkit". It is written so that other packages, for example kindle-tailscale, can copy the folder `package/appkit/` unchanged and keep only their own actions, texts and page.

The kit grew out of the app of kindle-tailscale: server rules, session watcher, registry entry, language files and the touch handling are the same, with names that do not depend on one app. Every app built on the kit gets the [touch rules](#touch-rules-required), the [loading screen](#loading-screen), an [autostart](#autostart), [quick actions](#quick-actions), a [folder picker](#folder-picker), [hex parameters](#hex-parameters) and a generated [icon](#icon) without own code, and since kit 3 an [update check and self-update](#updates) with a few lines.

## Kit versions

| Kit | Shipped with | Changes for an app that copies `package/appkit/` |
| --- | --- | --- |
| 1 | kindle-devkit 0.5.0 | first version |
| 2 | kindle-devkit 0.6.0 | loading screen in the HTML (`<body class="ak-busy">` and the block, see [Loading screen](#loading-screen)); cancel callbacks `onCancel` of `AK.langDialog`, `AK.quickDialog`, `AK.folderPicker`; folder picker `o.edit` with **New folder** and **Rename** (`mkdir) reply_mkdir ;;`, `rename) reply_rename ;;`), `ak_mkdir`, `ak_rename`, `ak_valid_name`, `ak_name_chars`, `ak_resolve`, `ak_is_fixed`, `AK_FIXED_DIRS`, `AK_NAME_MAX`, field `fixed` in the `dirs` answer; folder names up to 40 characters with a live counter (`AK.NAME_MAX`); icon `folder-new.svg`; 14 kit texts; `make-icon.py --badge`. Nothing of kit 1 was removed or renamed. |
| 2.1 | kindle-devkit 0.6.1 | Additions (nothing removed or renamed): `app_open` keeps a running page instead of unloading it, waits for the end of an earlier instance before a new start, and retries a failed start once after closing "Application Error" (see [Session](#session); new `app_running`, `waf_sum`, `app_wait_stopped`, `app_failed`, `ak_dismiss_app_error`, hook `app_dismiss_error`, `AK_STOP_WAIT`, `AK_FRONT_WAIT`, `AK_SYSLOG`); every dialog scrolls with the finger (the overlay is an `ak-scroll` box; a redraw with the same title keeps the position, see [Long dialogs](#long-dialogs)); `AK_AUTOTEST` `scroll-N` scrolls the open dialog; icons `folder.svg` and `up.svg` (**One level up** of the folder picker has the arrow); class `next` for the button of the next step. Fixes: **New folder** and **Rename** of the folder picker refused every name ("This name is not allowed"): `AK.api` sent its cache buster as `n`, the name parameter of `mkdir` and `rename`, and `param` took the last one. The cache buster is `_` now, and `param` refuses a name given twice instead of guessing; an app that used `_` as a parameter name must rename it. `set_setting` writes the value as it is (it used a sed replacement, so `&` in a value became the old line). `msg` fills `{1}`, `{2}` also in busybox ash 1.28 (firmware 5.12 and 5.13, for example Paperwhite 2 and 3, Voyage, Kindle 7), which printed the raw text before; new `ak_spawn CMD ARGS` starts a program detached from the caller's output; `app_open` starts the session watcher with it, so `launch.sh app` no longer keeps the caller's output open while the watcher runs. See [Background programs](#background-programs). Page sessions (finger test of 2026-12-13 on a Paperwhite 4: "No connection to the app", also after reopening): `app_running` reads `/proc/PID/cmdline` of `pidof mesquite` instead of `ps` (the Kindle's `ps` run as root does not list mesquite, which runs as `framework`, so a paused page was never kept nor stopped and held an old port and token); `app_watch` knows its session by the server PID; `AK.api` reads `session.js` again when a request gets no answer or the token is refused, and reloads the page once (at most once in 30 s, else it takes the new port and token at once), see [Session](#session); new `AK.reload()`, `AK.readSession(cb)`, text `kit.reload`, `app_reload` (launch action `app-reload`, `kdev app reload ID`), answer `205` of `server.sh`. An app maps `app-reload) app_reload ;;` in its `launch.sh` and shows a **Reload** button with its connection error. Finger test of 2026-12-13 evening: a reopened app comes back with the [loading screen](#pause-and-resume) until its first answer (`kindle.appmgr.onpause` covers the page, `ongo` shows the loading screen again; requests of a paused page wait), never with its old page or "No connection to the app"; a request that still waits for its answer keeps the loading screen up to three times `lostAfter` (still connecting, not lost); the icon of an inactive button is grey (`button.inactive img`, **One level up** at the top folder, **Rename**); `app_open` runs one at a time (a second tap on the tile waits and does nothing, `AK_OPEN_WAIT`) and waits `AK_RESTART_GAP` seconds (2) after a stop, every step logged with its time; links: `AK.openUrl(url)`, `AK.linkButtons(links)`, `AK.linkText(text, links)` (links in the words of a text, class `ilink`), `AK.repoFile`, `AK.repoLinks`, `AK.linkAction(a, links, back)` open a web page in the Kindle's browser after a question (texts `kit.linkTitle`, `kit.linkHint`, `kit.linkOpen`; class `linkrow`, `lurl`). |
| 3 | kindle-devkit 0.7.0 | Additions (nothing removed or renamed): [updates](#updates): `appkit/update.sh` (sourced by `appkit.sh`) and `appkit/updater.sh`; `AK_UPDATE_URL`, `AK_SCRIPTLET_PREFIX`; settings `update_auto`, `update_check`, `update_url` (added to `AK_DEFAULTS` and checked by the kit); `kit_status_fields` has the field `update`; `app_open` calls `ak_update_seen` and `ak_update_tick`; launch action `ak-update` (`ak_update_cmd`), server actions `update-*` (`reply_update`); `ak_update_after_install` (install.sh), `ak_update_keep_on_uninstall`, `ak_update_busy`, `ak_update_remove` (uninstall.sh); hooks `app_update_busy`, `app_update_snapshot`, `app_update_health`; `AK.updateNote`, `AK.updateDialog`, 46 kit texts `kit.upd*`; `make-icon.py --status STATE --icon-line FILE` and `scriptlets/badges/STATE.icon`. An app that does not set `AK_UPDATE_URL` behaves as with kit 2.1 (the status has `"update":{"enabled":false}`). |
| 3.1 | kindle-devkit 0.8.0 | Additions (nothing removed or renamed): [actions after an update](#actions-after-an-update): header lines in `changes-VERSION.txt` from a marker in `CHANGELOG.md` (`tools/build.sh`), `restart-device` or `restart-app` with a reason; the status field `update` has `action`, `reason`, `pending`, `pending_version`, `pending_reason`; a notice before the install, a question before an install with an action, a pending action until it is done (another boot id, or the app opened again) with a button that does it (server action `update-act`, `ak_update_act`; hook `app_device_restart`, else `ak_update_reboot_run`; `AK_APP_ACTION`), the tile badge `attention` (`make-icon.py --status attention`, `scriptlets/badges/attention.icon`); `app_open` calls `ak_update_opened`, `ak_update_tick` ends a pending action that is done. `AK.updateNote` draws a banner (state icon, one line, buttons) for the top of the page; `AK.toast(text, icon, ms)`, `AK.toastHide()`, `AK.ibutton(action, label, icon, cls, id)` (a button with a kit icon, centred); "Starting the update …" and "Update started" as toasts; the buttons of **App updates** have icons. Icons `notes`, `search`, `download`, `retry`, `check`, `close`, `restart`, `attention`, `upd-available`, `upd-failed`. 16 kit texts. An app needs: `attention` in its badges (`tools/icons.sh`), the banner cell at the top of the page; optional `app_device_restart`. |
| 3.2 | kindle-devkit 0.8.1 | Additions (nothing removed or renamed): **Updating to X** in the banner and in **App updates**, and **Checking** after **Check now**, end in three dots that appear one after the other (one timer, stopped as soon as the state changes, the dialog closes or the app is paused; classes `akdots`, `akd`, `ds1` to `ds3`). **App updates** says what the app really knows: **Not checked yet.**, **The app is up to date.** only after a check that worked (with its time), or **The check on TIME did not work.** with the reason and the last successful check. `ak_update_check` records a check that did not work (`check_error`: `wifi` for **Check now** without Wi-Fi, `fetch`, `source`, and `check_failed`, its time; `ak_update_check_failed`); the status field `update` has `check_error` and `check_failed`; result word `source` (the source does not list the app; it was `fetch`). 4 kit texts (`kit.updNotChecked`, `kit.updCheckFailed`, `kit.updLastOk`, `kit.updWhySource`). Fix: the session of an app in front never ends (`app_watch`; `AK_APP_MAX_SECONDS` counts only while appmgrd gives no answer), a server that ends while the app is in front starts again on the same port (`app_watch_restart`, `AK_SERVER_RESTARTS`, new `app_server_start`), a page without a server shows only its error card and Reload (body class `ak-lost`, classes `ak-lost-show`, `ak-lost-hide`) in the app's language (`window.name`), and its Reload opens the app again (`AK_RELAUNCH` in `i18n.js`, `ak_relaunch_url`). An app marks its error card and Reload button with `ak-lost-show`. |
| 3.3 | kindle-devkit 0.8.2 | Additions (nothing removed or renamed): **App updates** checks when it opens, if there is Wi-Fi (`update-check?why=open`, `ak_update_check open`): it shows **Checking** with the moving dots at once and the result afterwards, so **The app is up to date.** is about now, not about a check hours or days ago. Not again within 60 s of a check that worked (`UPD_FRESH_S`), not while an update runs, and never a second check while one runs (the dialog follows it, also after Close and open again). Without Wi-Fi it starts nothing and records nothing, and the line says **At the last check on TIME the app was up to date.** with the hint **No Wi-Fi. Switch Wi-Fi on to check.** The status field `update` has `wifi` (a check can reach the source now: Wi-Fi, or a `file://` source; `ak_update_reachable`). `checked` is now the time the answer was read (it was the start of the check). 2 kit texts (`kit.updLatestAt`, `kit.updNoWifi`). |
| 3.4 | kindle-devkit 0.8.3 | Additions (nothing removed or renamed): the moving dots work in any cell of the page, not only in the open dialog and the update banner: `AK.dotsHtml(text)` (exported) gives a text whose "…" or "..." at the end becomes the three dots, and a cell that gets it through `AK.setHtml` steps with the same one timer (`ak-udots`), for example a state line or a button "Please wait …". The timer runs only while dots are in sight (no element up to `<body>` has the class `hidden`, no dialog over the page, the app not paused, loading or without a server) and stops at once when the last cell gets content without dots (`setHtml`, `setText`) or is hidden (`AK.show`); `AK.syncDots()` (exported) checks again after an app hid an element in another way. Fix: `AK.setText` on a cell that `AK.setHtml` filled before forgets the HTML it remembered, so the next `setHtml` with the same HTML draws it again (it was skipped and the text of `setText` stayed). |

## Files

| File | Runs | Purpose |
| --- | --- | --- |
| `appkit/appkit.sh` | sourced by the package scripts | system tool hook, i18n, settings, JSON, WAF registration, app session, scriptlets |
| `appkit/server.sh` | by `tcpsvd`, once per request | HTTP checks, parameters, jobs; hands the action to the app |
| `appkit/update.sh` | sourced by `appkit.sh` | update check, library tile badge, start of the self-update, health check (kit 3) |
| `appkit/updater.sh` | as a copy in `AK_RUN_DIR`, detached | the self-update through KPM with the way back (kit 3) |
| `appkit/web/appkit.js` | in the page | global `AK`: touch and buttons, loading screen, dialogs, server calls, texts, chrome |
| `appkit/web/appkit.css` | in the page | base e-ink styles |
| `appkit/web/icons/state-*.svg` | in the page | status icons `ok`, `off`, `wait`, `login` |
| `appkit/web/icons/edit.svg`, `reset.svg`, `folder-new.svg`, `folder.svg`, `up.svg` | in the page | action icons: pencil (edit, rename), circular arrow (reset), folder with plus (new folder), folder (choose a folder), arrow up (one level up). Drawn black with white inside, so they show on white and on black (`next`) buttons |
| `appkit/web/icons/notes.svg`, `search.svg`, `download.svg`, `retry.svg`, `check.svg`, `close.svg`, `restart.svg` | in the page | icons of the update buttons (kit 3.1): list (what is new), magnifier (check now), arrow into a tray (install), circular arrow (try again, restart the app), check mark (OK), cross (close, cancel), power sign (restart the Kindle). Black on a white disc, so they show on black (`next`) buttons |
| `appkit/web/icons/upd-available.svg`, `upd-failed.svg`, `attention.svg` | in the page | state icons of the update banner (with `state-wait` and `state-ok`): arrow down, exclamation mark, warning sign |
| `appkit/web/flags/*.svg` | in the page | flags for the language button (`de`, `gb`, `none`) |
| `appkit/i18n/en.txt`, `de.txt` | merged into the page texts | texts of the kit (keys `kit.*`), see [Texts](#texts) |
| `tools/make-icon.py` | on the build machine | library tile and app icon from one symbol, quick action tiles with a badge, app tiles with an update badge, see [Icon](#icon) |

## How an app uses the kit

A package has this layout:

```
package/
  appkit/                 the kit, unchanged
  lib.sh                  sets AK_* and sources appkit/appkit.sh
  launch.sh               actions; must map "app" and "app-watch"
  app/api.sh              app_route ACTION: the server actions
  app/waf/                index.html, app.js, app.css, config.xml, own icons,
                          icons/app.png (app icon for the loading screen)
  i18n/en.txt, de.txt     texts of scripts (KEY=) and page (app.KEY=)
  settings.default        commented defaults, copied once to the data folder
  scriptlets/             library entries
```

`lib.sh` of the app:

```sh
AK_APP=kindle-example                    # package id
AK_WAF_ID=io.github.example.kindleexample # unique app id
PKG_DIR=${PKG_DIR:-$KT_ROOT/mnt/us/kmc/kpm/packages/$AK_APP}
AK_DEFAULTS="lang=auto color=black"      # every setting with its default
. "$PKG_DIR/appkit/appkit.sh"

app_valid_setting() {                    # all settings except lang
    case "$1" in
        color) case "$2" in black|white) return 0 ;; esac ;;
    esac
    return 1
}
```

`launch.sh` must offer the two kit actions:

```sh
case "$1" in
    app) app_open ;;
    app-watch) app_watch "$2" "$3" ;;
    ...
esac
```

`app/api.sh` sources `lib.sh` and defines `app_route`:

```sh
. "$PKG_DIR/lib.sh"
app_route() {
    case "$1" in
        status) reply "200 OK" "{\"ok\":true,$(kit_status_fields),\"color\":$(json_str "$(get color)")}" ;;
        set) set_from_query lang color; reply "200 OK" "{\"ok\":true}" ;;
        update) start_job update ;;
    esac
}
```

## Shell API (`appkit.sh`)

### Configuration

Set before sourcing. Only `AK_APP` and `AK_WAF_ID` are required.

| Variable | Default | Meaning |
| --- | --- | --- |
| `AK_APP` | none | package id; also the name of the log file |
| `AK_WAF_ID` | none | app id in the registry and in `config.xml`; must be unique on the Kindle |
| `PKG_DIR` | `/mnt/us/kmc/kpm/packages/$AK_APP` | package folder |
| `AK_DEFAULTS` | `lang=auto` | `name=value` list of all settings |
| `AK_WAF_NAME` | `$AK_APP` | page folder `/var/local/mesquite/$AK_WAF_NAME/` |
| `AK_DATA_DIR` | `/mnt/us/$AK_APP` | folder of `settings.txt` on USB storage |
| `AK_RUN_DIR` | `/tmp/$AK_APP` | runtime files, log, server PID, jobs |
| `AK_SETTINGS_FILE` | `$AK_DATA_DIR/settings.txt` | settings file |
| `AK_SETTINGS_DEFAULT` | `$PKG_DIR/settings.default` | copied when the settings file is missing |
| `AK_API` | `$PKG_DIR/app/api.sh` | file with `app_route` |
| `AK_LAUNCH` | `$PKG_DIR/launch.sh` | target of jobs and of the session watcher |
| `AK_WAF_SRC` | `$PKG_DIR/app/waf` | page files of the app |
| `AK_APP_MAX_SECONDS` | `1800` | since kit 3.2 only while appmgrd gives no answer about the app in front: the session ends after this time (kit 3.1 and older: the server stopped after this time even with the app in front) |
| `AK_SERVER_RESTARTS` | `5` | how often `app_watch` starts a server that ended while the app is in front again (kit 3.2) |
| `I18N_DIR` | `$PKG_DIR/i18n` | language files |
| `AK_KIT_I18N_DIR` | `$PKG_DIR/appkit/i18n` | language files of the kit |
| `AK_QUICK_ACTIONS` | empty | names of the [quick actions](#quick-actions), e.g. `start stop status` |
| `AK_QUICK_SETTING` | `quick_actions` | setting that holds the chosen quick actions |
| `AK_AUTOSTART_NOTE` | `# Written by the app $AK_APP. Emergency stop: create the file` | comment lines in the middle of the [autostart](#autostart) job |
| `AK_UPSTART_JOB` | `/etc/upstart/$AK_APP.conf` | the autostart job |
| `AK_NO_AUTOSTART` | `$AK_DATA_DIR/NO_AUTOSTART` | kill switch of the autostart |
| `AK_US_ROOT` | `/mnt/us` | the only folder tree that `ak_list_dirs`, `ak_mkdir` and `ak_rename` touch |
| `AK_FIXED_DIRS` | `documents system kmc extensions jobman libkh koreader audible fonts screensaver linkss linkfonts mrpackages backups` | folders directly in `/mnt/us` that `ak_rename` refuses |
| `KT_ROOT` | empty | prefix of all absolute paths; tests set a temporary folder |
| `KT_STUBS` | empty | folder with stand-in programs for `sys` (tests) |

Test and development variables: `AK_AUTOTEST` (see [Test hooks](#test-hooks)), `AK_WATCH_WAIT` (seconds the watcher waits for the app to come to the front, default 20), `AK_APPREG_WAIT` (pause between registry retries, default 1), `AK_LIST_MAX` (most folders `ak_list_dirs` lists, default 200), `AK_RELOAD_WAIT` (seconds `app_reload` waits for the page, default 40), `AK_OPEN_WAIT` (seconds a second `app_open` waits for the running one, default 45), `AK_RESTART_GAP` (seconds between the end of a stopped instance and the new start, default 2).

### Functions

| Function | Does |
| --- | --- |
| `sys CMD ARGS` | runs a system tool, or `$KT_STUBS/CMD` if it exists. busybox ash runs its applets before `PATH`, so tests need this hook. |
| `log TEXT` | one time-stamped line in `$AK_RUN_DIR/$AK_APP.log`; the log is emptied above 64 KB |
| `run_limited SECONDS CMD` | runs CMD and kills it after SECONDS |
| `ak_spawn CMD ARGS` | starts CMD with `setsid` in the background, stdin, stdout and stderr `/dev/null`, no other descriptor of the caller (kit 2.1), see [Background programs](#background-programs) |
| `random_hex BYTES` | random hex digits from `/dev/urandom` |
| `package_version` | version from `manifest.json`, e.g. `0.2.0` |
| `rescan_library` | asks the Kindle to index `documents/` again |
| `system_lang` | Kindle language from `/var/local/system/locale`, e.g. `de_DE` |
| `resolve_lang CODE` | best language file: `de_AT`, else `de`, else `en` |
| `lang` | language in use (setting `lang`, `auto` follows the Kindle) |
| `msg KEY ARGS` | prints the text of KEY with `{1}`, `{2}` replaced (also in busybox ash 1.28 since kit 2.1); a key the app lacks comes from the kit's language file; falls back to English, then to KEY |
| `languages` | one line per language file: code, flag, name |
| `write_i18n_js` | all language files as `var AK_I18N = {...}`; the kit texts first, a key of the app wins |
| `setting NAME DEFAULT` | raw value from the settings file (never sourced; BOM and CR removed) |
| `valid_setting NAME VALUE` | `lang` is checked by the kit, everything else by `app_valid_setting`; names without a default are refused |
| `default_of NAME` | default from `AK_DEFAULTS` |
| `get NAME` | validated value, invalid values give the default |
| `check_settings` | prints `setting_is_invalid_using_default` for each invalid value |
| `set_setting NAME VALUE` | writes one validated value exactly as it is (spaces, umlauts, `&`; since kit 2.1); comments and other lines stay |
| `install_settings` | copies `settings.default` if there is no settings file yet |
| `json_str TEXT` | TEXT as a JSON string with quotes |
| `json_bool CMD` | `true` if CMD succeeds, else `false` |
| `json_num VALUE` | VALUE if it is a whole number, else `null` |
| `kit_status_fields` | JSON fields `package`, `lang`, `lang_setting`, `system_lang` (without braces) |
| `appreg SQL` | runs SQL on `/var/local/appreg.db` with `PRAGMA busy_timeout=3000`, up to 5 tries |
| `register_waf` | copies `appkit/web/` and then `app/waf/` into the page folder, writes `i18n.js`, registers the app |
| `unregister_waf` | removes the registry entries, the page folder and the mesquite data folder of the app |
| `active_app` | id of the app in front |
| `app_open` | opens the app: see [Session](#session) |
| `app_running`, `app_wait_stopped`, `ak_dismiss_app_error` | the mesquite process of the app runs; wait until it ended (`AK_STOP_WAIT`); close "Application Error" once (hook `app_dismiss_error` of the app, else kindle-devkit's `dismiss app-error`) |
| `app_watch SERVER_PID PORT` | stops the server of one session when the app leaves the screen |
| `app_reload` | asks the open page to load again (kit 2.1): exit 0 done, 1 no open session, 2 the page did not ask within `AK_RELOAD_WAIT` seconds (40); see [Session](#session). Map it as `app-reload) app_reload ;;` in `launch.sh` |
| `stop_app_server` | stops the server and removes `session.js` |
| `install_scriptlets PREFIX [LIST]` | without LIST: copies `scriptlets/PREFIX*.sh` to `/mnt/us/documents` (each as a new file, then `mv`; during a self-update `PREFIXapp.sh` with the `running` mark). With LIST: `PREFIXapp.sh` and the chosen quick actions, removes the others, see [Quick actions](#quick-actions) |
| `remove_scriptlets PREFIX` | removes them and their `.sdr` folders |
| `ak_is_quick NAME` | 0 if NAME is one of `AK_QUICK_ACTIONS` |
| `ak_quick_valid VALUE` | 0 for `on`, `off` or a comma list of quick actions; `valid_setting` uses it for `AK_QUICK_SETTING` |
| `ak_quick_selected` | the chosen quick actions, one per line |
| `mntroot_rw`, `mntroot_ro` | root file system writable / read-only (`mntroot`, else `mount -o remount`); `mntroot_ro` remounts `/` read-only itself if it was read-only before and `mntroot ro` left it writable |
| `ak_root_ro` | 0 if `/` is mounted read-only (`/proc/mounts`) |
| `ak_autostart_job_text RUN_ACTION` | prints the upstart job |
| `ak_autostart_on RUN_ACTION` | writes the job, checks it and rolls back; 0 ok, 1 failed, 2 bad action, see [Autostart](#autostart) |
| `ak_autostart_off` | removes the job; without a job the root file system stays untouched |
| `ak_autostart_enabled` | 0 if the job exists |
| `ak_autostart_allowed` | 1 if the kill switch `NO_AUTOSTART` exists |
| `ak_remove_upstart_job` | removes the job (root file system rw only if there is one) |
| `hex_decode HEX` | text of a hex string; 1 and no output for bad input, see [Hex parameters](#hex-parameters) |
| `ak_list_dirs PATH` | subfolders of PATH below `/mnt/us` as JSON, see [Folder picker](#folder-picker) |
| `ak_resolve PATH` | checks a folder below `/mnt/us` and sets `_ak_real` (on disk) and `_ak_shown` (as the page sees it); 1 if refused |
| `ak_is_fixed PATH` | 0 for `/mnt/us` and the `AK_FIXED_DIRS` directly in it |
| `ak_valid_name NAME` | 0 for a valid name of a new folder, 1 not allowed, 2 too long (over 40 characters), see [Folder picker](#folder-picker) |
| `ak_name_chars TEXT` | number of UTF-8 characters |
| `ak_mkdir PARENT NAME` | creates a folder; prints `{"ok":true,"path":…}`; 1 bad parent, 2 bad name, 3 exists, 4 failed, 6 too long |
| `ak_rename PATH NAME` | renames a folder in its parent; 1 bad path, 2 bad name, 3 exists, 4 failed, 5 fixed, 6 too long |

The kit uses the message key `setting_is_invalid_using_default` (placeholders `{1}` name, `{2}` default); the app's language files must contain it. All other kit texts are in `appkit/i18n`.

### Session

`app_open`:

1. `register_waf`, so the page is always the one of the installed package, and a checksum of the page files (`waf_sum`, without `session.js`).
2. Stops an older server; removes results of finished jobs.
3. **Keeps a running page** when the mesquite process of the app still runs (a closed app stays paused), its page files did not change and `AK_AUTOTEST` is not set: the same port and token as last time (`$AK_RUN_DIR/app.last`), so the page needs no reload, and only `start`, which brings it to the front. On a Paperwhite 4, X crashed once in the second in which appmgrd unloaded a kit app; opening no longer unloads it. `app_running` finds the process by `pidof mesquite` and the command line in `/proc/PID/cmdline` (`-l APP_ID`), not by `ps`: the Kindle's `ps` (procps) run as root by the library tile lists only root's processes, and mesquite runs as `framework`. With `ps`, kit 2.1 before the fix never saw the paused page: it wrote a new session, did not stop the page, and `start` brought back the page with its old port and token ("No connection to the app", also after reopening; Paperwhite 4, 2026-12-13).
4. Otherwise: a new token (16 random bytes) and port (40000 to 49999). If the app runs, `stop`, then wait until its mesquite process ended and it is not in front (`app_wait_stopped`, at most `AK_STOP_WAIT` seconds, default 15). Starting it again before that made appmgrd wait in vain for the lipc id of the new instance and show "Application Error" (seen on a Paperwhite 4).
5. Writes `session.js`: `var AK_SESSION = {"port": …, "token": "…", "autotest": "…", "lang": "…"};`, starts `tcpsvd -c 4 -E 127.0.0.1 PORT sh appkit/server.sh` in its own session and `launch.sh app-watch SERVER_PID PORT`.
6. Starts the app and waits up to `AK_FRONT_WAIT` seconds (20) until it is in front, because the scriptlet launcher shows the home screen as soon as the script ends.

One opening at a time (kit 2.1): `app_open` holds `$AK_RUN_DIR/open.lock`, a symbolic link to its PID (made in one step, `ln -s`). A second `app_open` while one runs (a quick second tap on the tile, a close and reopen in the same seconds) stops, starts and writes nothing: it waits until the first one ended (at most `AK_OPEN_WAIT` seconds, 45), so its library launcher also ends only then, and logs it. A lock whose process ended is taken over. After a stop of the earlier instance (step 4) the start waits `AK_RESTART_GAP` seconds (2) more. The log has a line with the time for each step: "stop sent to the earlier instance", "waited Ns for the earlier instance to end", "start sent, in front after Ns", "opening done in Ns". Two X crashes of a Paperwhite 4 fell into app transitions (2026-12-09 an unload, 2026-12-13 21:03 the user interface restart of kindle-devkit); X aborted with heap damage while it closed a client. The damage of 2026-12-13 came from a synthetic tap of kindle-devkit 0.7.0 (tracking ID out of range, fixed in 0.7.1; README, "Synthetic taps and the X server"), not from the transition; these steps keep the app from being stopped and started twice at once.
7. If appmgrd logs that the app did not start (`timeout_check:lipc_id=ID` or `default_alert_displayed:app_lipc_id=ID` in `/var/log/messages`): it closes the alert "Application Error" once (`ak_dismiss_app_error`: the app's own `app_dismiss_error` if it defines one, else `launch.sh dismiss app-error` of an installed kindle-devkit), waits until the failed instance ended, and starts once more. Both are logged; there is never a third start.

`app_watch` waits up to 20 seconds for the app to come to the front, then checks every 2 seconds. When another app is in front, or when a newer session replaced its own (another server PID in `app-server.pid`; a kept page has the same port again), it stops its server and removes `session.js` only if it still belongs to its session. While the app is in front the server never stops (kit 3.2). Kit 3.1 and older stopped it after `AK_APP_MAX_SECONDS` (30 minutes) also in front; the open page then had no server, and Reload showed "No connection to the app" until the app was opened again from the library (finger test of 2026-12-14, kindle-tailscale 0.11.0). If the server ends while the app is in front (a crash, a kill), `app_watch` starts it again on the same port with the same token (from `app.last`) and logs "the server on port P ended while the app is in front; started again (pid N, restart K)", at most `AK_SERVER_RESTARTS` times (5). The one time limit left is narrow: while `activeApp` of appmgrd is empty (no answer, for example while appmgrd restarts), the session ends after `AK_APP_MAX_SECONDS`. `stop_app_server` removes the PID file before it ends the server, so the watcher never starts a server that `app_open` stopped.

**The page checks its session.** A page that still holds another session than `session.js` must not stay without connection. When a request of `AK.api` gets no answer (status 0) or 403 `token`, the kit loads `session.js?_=TIME` once more (`AK.readSession`, 3 s at most). If it names another port or token, the page loads again (`location.reload(true)`), so it reads its session, texts and scripts anew; the app does not see the failed request. An automatic reload happens at most once in 30 s: its time is kept in `window.name` across the reload (no storage API needed). Within those 30 s (for example when a reloaded page still got an old `session.js`), the kit takes the new port and token at once and sends the request again, once. If `session.js` is missing (the app closed) or names the same session, the app gets the failure as before.

**Reload.** `AK.reload()` loads the page again without closing the app; an app offers it as a **Reload** button with its connection error (text `AK.kt("reload")`) and in a menu or dialog. `app_reload` (launch action `app-reload`, from the computer `kdev app reload ID`) asks the open page to reload: it writes `$AK_RUN_DIR/reload`, and the next request of the page with a valid token gets `205 Reset Content` (exactly one: `mv` is atomic), on which `AK.api` reloads the page. It waits up to `AK_RELOAD_WAIT` seconds (40); exit 0 the page got it, 1 no open session, 2 the page did not ask in time (the request is withdrawn). `app_open` and the end of a session remove a request that is left.

**A page without a server (kit 3.2).** When the kit gives up (`AK.offline()` true, or `onLost`), `<body>` gets the class `ak-lost`, and `appkit.css` shows only the children of `<body>` with the class `ak-lost-show` (the error card and the **Reload** button; `ak-lost-show hidden` stays hidden) and hides elements with `ak-lost-hide` inside them (a button that needs the server); the first good answer (`AK.online()`) takes the class away. Without it the page showed its empty rows and button frames below the error, which looked half broken. The language of the page survives a reload: `AK.setLang` keeps it in `window.name` (`ak;reload=TIME;lang=de`; kit 3.1 wrote `ak-reload:TIME`, which is still read), so a page that loads again without `session.js` still speaks the app's language (it fell back to English). **Reload opens the app again:** `register_waf` writes `var AK_RELAUNCH = "app://HANDLER/mnt/us/documents/PREFIXapp.sh";` into `i18n.js` (`ak_relaunch_url`: the app's library entry `AK_SCRIPTLET_PREFIX` + `app.sh`, and the handler of `MT:text/x-shellscript` in the application registry, on the jailbreak `tech.hackerdude.shell_integration.launcher`). `AK.reload()` of a lost page calls `kindle.appmgr.start(AK_RELAUNCH)`: the same path as a tap on the tile, so `app_open` starts the server again and keeps the page (same port and token), and a page that had no session reads `session.js` again when it comes back to the front and loads with it. Without `AK_RELAUNCH` (no library entry, no such handler) `AK.reload()` loads the page as before. Checked in the emulator (Paperwhite 4, 5.18.1, scenario `dk_session`).

### Background programs

A program that keeps running after the action ends (a watcher, a keeper) must start with `ak_spawn` (kit 2.1):

```sh
ak_spawn sh "$AK_LAUNCH" app-watch "$pid" "$port"                                   # right
sys setsid sh "$AK_LAUNCH" app-watch "$pid" "$port" </dev/null >/dev/null 2>&1 &   # wrong
```

The library launcher of the jailbreak reads the output of a tile to the end (`sh -l tile.sh 2>&1 | fbink …`). A program that holds a copy of that output keeps the tile from finishing. busybox ash makes such copies in two ways:

- A function in the background (`sys … &`) runs in a forked shell that waits for the program with a saved copy of the caller's stdout.
- busybox 1.28 (firmware 5.12 and 5.13) saves a descriptor for every redirection without close-on-exec, also in the forked child: even `setsid prog </dev/null >/dev/null 2>&1 &` passes copies to `prog`. busybox 1.34 (firmware 5.16 and later) and 1.36 do not.

`ak_spawn` forks a subshell that closes the descriptors 3 to 19, sets stdin, stdout and stderr to `/dev/null` and replaces itself with `setsid prog` (with `KT_STUBS`, the stand-in). `$!` is the PID of the program. bash shows neither trap, so the test needs busybox: `tests/run.sh` runs `launch.sh app` through a pipe with busybox ash if one is found (`BUSYBOX`, `busybox` on `PATH`, `/usr/lib/initcpio/busybox`; set `BUSYBOX` to a busybox 1.28 to check the second trap), and it checks that no package script starts `sys`, `msg`, `log` or `get` in the background.

## Server API (`server.sh`)

Every request must pass these checks, in this order; the kit answers with JSON `{"ok":false,"error":"…"}`:

| Check | Answer if it fails |
| --- | --- |
| method is `GET` | 405 |
| `Host` is `127.0.0.1:<port of the session>` | 403 `host` |
| no `Origin` header (pages in the Kindle browser send one) | 403 `origin` |
| `t=<token of the session>` | 403 `token` |
| no reload asked by `app_reload` (kit 2.1); else this one request | 205, empty |
| path is `/api/ACTION`, ACTION only `a-z 0-9 -` | 404 `path` / `action` |
| `app_route ACTION` answers | 404 `action` |

Functions for `app_route`:

| Function | Does |
| --- | --- |
| `reply STATUS JSON` | answers and ends the request |
| `fail STATUS ERROR` | answers `{"ok":false,"error":ERROR}` and ends the request |
| `param NAME` | value of NAME from the query, or nothing if missing, given more than once (kit 2.1), or if it has other characters than `A-Z a-z 0-9 . _ , -`. The names `t` (token) and `_` (cache buster of `AK.api`) are reserved |
| `param_hex NAME` | text of a hex-encoded parameter, for paths and other text; 1 and no output if missing or invalid, see [Hex parameters](#hex-parameters) |
| `reply_dirs` | answers the subfolders of `p` (hex, default `/mnt/us`) for `AK.folderPicker`, or 400 `path` |
| `reply_mkdir`, `reply_rename` | create the folder `n` (hex) in `p` (hex), or rename the folder `p` to `n`, for **New folder** and **Rename** of `AK.folderPicker`; 400 `path` / `name` / `long` (more than 40 characters), 403 `fixed`, 409 `exists`, 500 `failed` |
| `set_from_query KEY…` | stores `k`=`v` if `k` is one of KEY and `v` is valid; 400 `key` / `value` otherwise |
| `start_job ACTION [ARG]` | runs `launch.sh ACTION ARG` in the background, answers 202, or 409 `busy` while a job runs |
| `job_running` | 0 while the job runs |
| `job_fields` | JSON fields `job`, `job_running`, `job_output` (last 4 lines) |

Validate every parameter in `app_route` before use. A parameter never reaches a shell command unchecked.

## Web API (`appkit.js`)

The page loads, in this order: `session.js`, `i18n.js`, `appkit.js`, the app's script. ES5 only (WebKit 534).

| Member | Does |
| --- | --- |
| `AK.init({appId, prefix, onShow, name, icon, lostAfter, onLost})` | sets the app id for the chrome, the text prefix (default `app.`), and handlers for `kindle.appmgr.ongo` (then `onShow`) and `kindle.appmgr.onpause`; with `name` or `icon`, or with `<body class="ak-busy">` in the page, it shows the [loading screen](#loading-screen), also each time the app comes back ([Pause and resume](#pause-and-resume)); starts the test hook |
| `AK.online()`, `AK.offline()`, `AK.isLoading()` | connection state for the loading screen, see [Loading screen](#loading-screen) |
| `AK.$(id)` | `document.getElementById`; elements pass through |
| `AK.bindPress(el, fn)` | tap handler, see [Touch rules](#touch-rules-required); `fn(el)` runs after the finger lifts |
| `AK.setActive(el, on)` | class `inactive`: dashed, ignores taps |
| `AK.show(el, on)` | class `hidden` |
| `AK.setText(el, text)`, `AK.setHtml(el, html)` | change the page only when the content changed (each change costs an e-ink refresh) |
| `AK.esc(text)`, `AK.fmt(text, a1, …)` | HTML escaping; `{1}`, `{2}` placeholders |
| `AK.t(key, a1, …)` | text of `prefix + key` in the language in use, else English, else the key |
| `AK.kt(key, a1, …)` | the same for the kit texts `kit.key` |
| `AK.lang()`, `AK.setLang(code)` | language in use; the app sets it from its status (`lang`) |
| `AK.langName(code)`, `AK.flagImg(code)`, `AK.languages()`, `AK.systemLangCode(sys)` | language helpers |
| `AK.api(path, done)` | `GET /api/PATH` with token; `done(data, httpStatus)`, data `null` if not JSON. No answer or 403 `token`: reads `session.js` again first, see [Session](#session); 205 reloads the page |
| `AK.reload()` | loads the page again (it reads `session.js` anew) without closing the app; for a **Reload** button. Kit 3.2: on a page without a server it opens the app again through its library entry (`AK_RELAUNCH`), see [Session](#session) |
| `AK.readSession(cb)` | loads `session.js` past the cache; `cb(session)` or `cb(null)` |
| `AK.hex(text)` | text as UTF-8 bytes in hex digits, for `param_hex` |
| `AK.chrome(title)` | title bar with close button |
| `AK.segmented(cell, value, options, onPick)` | row of buttons; ids `CELLID-VALUE` |
| `AK.iconImg(name)`, `AK.setIcon(el, name)` | `icons/state-NAME.svg`; the app may add own icons |
| `AK.dialog(html, handler)` | full-screen dialog; each button with `data-a="NAME"` calls `handler(NAME, button)`; scrolls with the finger, see [Long dialogs](#long-dialogs) |
| `AK.closeDialog()`, `AK.dialogOpen()` | |
| `AK.button(action, label, cls, id)`, `AK.buttonPair(left, right)` | dialog buttons (`cls`: `ok`, `cancel`, `danger`, `sel`, `next`) |
| `AK.langDialog({setting, systemLang, title, autoLabel, cancel, onPick, onCancel})` | language choice with "automatic" first; `onCancel()` runs after **Cancel** |
| `AK.langButton(cell, code, setting, autoLabel, onPress)` | button that shows the language in use (id `ak-lang`) |
| `AK.quickDialog(list, labels, selected, onSave, o)` | checkbox list of the quick actions, see [Quick actions](#quick-actions); `o.onCancel()` runs after **Cancel** |
| `AK.folderPicker(start, onPick, o)` | folder choice below `/mnt/us`, with `o.edit` also **New folder** and **Rename**, see [Folder picker](#folder-picker); `o.onCancel()` runs after **Cancel** |
| `AK.folderNameError(name)` | `""` for a valid folder name, else the key of a kit text (`folderNameEmpty`, `folderNameLong`, `folderNameBad`); `AK.NAME_MAX` is the limit (40 characters) |
| `AK.openUrl(url)` | opens `url` in the Kindle's browser: `kindle.appmgr.start("app://com.lab126.browser?view=URL")` (firmware 5.18.1, checked in the emulator); the app is paused meanwhile and comes back when the browser closes. `false` outside the Kindle. Plain `https` addresses of the app only (no spaces, no `#`). The browser needs Wi-Fi |
| `AK.linkButtons(links)` | HTML of one button per link (`[{label, url}]`): the label and the address small below it; ids `ak-link-N` |
| `AK.linkText(text, links)` | HTML of a text with links in its words: each `[words](name)` becomes an inline link button (class `ilink`, bold and underlined) for the address `links[name]` (`{name: url}`), the rest is escaped; a name without address stays plain text. Ids `ak-link-NAME`, `ak-link-NAME-2` … for a name that comes again in the same dialog. For the notice lines of an info dialog, for example `app.infoLicense=… [MIT license](license) …`; `tests/check-i18n.sh` checks that every language has the same link names |
| `AK.repoFile(repo, path)`, `AK.repoLinks(repo)` | the address of a file of a GitHub repository on `main`; the files of an info dialog for `linkText`: `license` (LICENSE), `notice` (NOTICE.md), `third` (THIRD_PARTY.md), `changes` (CHANGELOG.md) |
| `AK.linkAction(a, links, back)` | in the handler of a dialog with `linkButtons` (`links` a list) or `linkText` (`links` an object): for a link of `links` it asks first (**Open in the browser?**, the address, "needs Wi-Fi"; ids `ak-link-ok`, `ak-link-cancel`), then `openUrl`; both buttons call `back()`, which draws the dialog again. `true` if `a` was a link of `links`, else `false`, so a dialog with both kinds calls it once per kind: `AK.linkAction(a, list, back) \|\| AK.linkAction(a, files, back)` |
| `AK.updateNote(cell, status, o)`, `AK.updateDialog(status, o)` | the banner of an offered, running, failed or finished update or of a pending action after an update (kit 3.1; at the top of the page), and the dialog **App updates** (kit 3); `o.done(data)` runs after each answer. See [Updates](#updates) |
| `AK.toast(text, icon, ms)`, `AK.toastHide()` | a short message at the bottom (kit 3.1), over page and dialogs; it blocks nothing and goes after `ms` (4000). Id `ak-toast` |
| `AK.ibutton(action, label, icon, cls, id)` | a dialog button like `AK.button` with the kit icon `icons/ICON.svg` in front of its label, both centred (class `ibtn`, kit 3.1) |
| `AK.schedule(name, fn, ms)` | one timer per name; a new call replaces the old one |
| `AK.dotsHtml(text)`, `AK.syncDots()` | HTML of `text` (escaped) with its "…" or "..." at the end as three dots that appear one after the other while something runs (kit 3.4; classes `akdots`, `akd`). Put it into a cell with `AK.setHtml` or into a dialog; one timer steps all dots in sight and stops when none are left. `syncDots` checks again after the app hid an element without `AK.show` |
| `AK.press(id)` | sends `mousedown` and `mouseup` to an element, like a tap |

### Touch rules (required)

These rules come from crashes and slow scrolling on a Kindle Paperwhite 4 (firmware 5.18.1, WebKit 534 in mesquite). The kit follows them; an app must not break them.

1. **No `<kindle:gestures>` in `config.xml`.** With gestures on and no gesture handler in the page, a real finger tap crashes mesquite with SIGSEGV ("Softwarefehler"). Plain mouse events from the touch screen work. `tests/run.sh` checks this.
2. **The page scrolls itself (`bindTouch`).** The touch driver sends a finger as a mouse: button down, moves, button up. WebKit 534 does not scroll for that. For a swipe the driver also sends ONE mouse-wheel tick, and WebKit scrolls 40 px for it, however far the finger moved. So `appkit.js` installs document handlers when it loads:
   - Between `mousedown` and `mouseup` the page follows the finger with `window.scrollTo`, at most every 100 ms (the touch screen sends about 50 moves a second; the single CPU core cannot redraw that fast).
   - The wheel tick of a swipe is cancelled (`preventDefault`). If only the tick arrives and no moves after it, the page moves 75 % of a screen in the direction of the swipe.
   - An open dialog or the loading screen blocks page scroll; the page below stays where it is. The dialog itself scrolls (see [Long dialogs](#long-dialogs)).
   - A box with the class `ak-scroll` (fixed height, `overflow: hidden`) scrolls the same way, by `scrollTop`, when the finger starts in it, also inside a dialog. A wheel tick without moves moves it 75 % of its height. The folder picker uses it. Never `overflow: auto`: WebKit would scroll it 40 px per tick.
   - Text fields (`input`, `textarea`, `select`) keep the normal mouse behaviour: caret, selection, keyboard.
3. **Buttons act on `mouseup` (`bindPress`).** `mousedown` calls `preventDefault` (no focus, no click) and marks the button (`pressed`). The action runs after `mouseup`, at least 120 ms after the press, and only if the finger moved less than 30 px. A swipe that starts on a button scrolls and presses nothing. Kindle WebKit 534 crashed (SIGSEGV) when a tapped `<button>` got focus and the page then changed or disabled it; running the action after the event has ended avoids that.
4. **Never `disabled`.** `AK.setActive(el, false)` makes a button dashed, and it ignores taps. `tests/run.sh` checks that the scripts do not set `disabled`.
5. **ES5 only.** No `let`, `const`, arrow functions, template strings or classes. `tests/run.sh` checks this and parses the files with `node`.
6. **Characters the Kindle font has.** Checked on a Paperwhite 4: → × „ “ … · ✓ exist; U+22EE (⋮) and U+270E (✎) do not. Use an SVG instead, for example `icons/edit.svg` and `icons/reset.svg` of the kit.

Use only `AK.bindPress` for taps, never own `click`, `mousedown` or `touchstart` handlers on buttons.

### Loading screen

Until the first answer of the server, an app shows a loading screen instead of a connection error: the app icon, the app name, and three dots below. The dots grow one after the other like a spinner. On e-ink this is one class change every 600 ms (`ldots step0` to `step3`), no animation.

The screen is a normal block, and the class `ak-busy` on `<body>` hides everything else. A fixed overlay shown while the page loads was not painted by WebKit 534 on the Kindle (the page showed through).

**Put the loading screen into the HTML.** mesquite paints the page while it loads, before the scripts at the end of `<body>` run. If only `AK.init` creates the loading screen, the empty page shows first, then the loading screen, then the app. With the loading screen in the HTML it shows from the first paint and stays until the first status (`AK.online()`); the page below never shows unloaded. Since kit 2 (kindle-devkit 0.6.0) this is the pattern:

```html
<body class="ak-busy">
<div id="ak-loading" class="loading"><table class="lbox"><tr><td>
  <img class="licon" src="icons/app.png" alt="">
  <div id="ak-ltitle" class="ltitle">App Name</div>
  <table id="ak-dots" class="ldots step0"><tr><td><span class="ldot ldot0"></span></td><td><span class="ldot ldot1"></span></td><td><span class="ldot ldot2"></span></td></tr></table>
</td></tr></table></div>
... the page ...
<script ...>
</body>
```

- The block must be the first child of `<body>`, with exactly these ids and classes. `appkit.css` centers it without a script (`html` and `body.ak-busy` get `height: 100%`).
- `AK.init` finds it and keeps it as it is (no second paint); it only sets `#ak-ltitle` if `name` differs, and starts the dots. `body class="ak-busy"` alone (without `name` or `icon`) also starts the loading state.
- Call `AK.online()` in the same handler that draws the first status: the class change and the drawing happen before the next paint, so the app appears complete.
- Without the block in the HTML, `AK.init({name, icon})` creates it as before (kit 1 pages keep working).

The app reports each answer:

```js
AK.init({ appId: APP_ID, name: t("title"), icon: "icons/app.png", lostAfter: 10000,
          onLost: function () { status = null; render(); } });

function poll() {
    AK.api("status", function (data) {
        if (data && data.ok) { AK.online(); status = data; render(); schedule(15000); }
        else if (AK.offline()) { status = null; render(); schedule(15000); }   // show the error
        else { schedule(1000); }                                          // still loading: try again soon
    });
}
```

- `AK.online()` hides the loading screen.
- Show a **Reload** button (`AK.reload()`) with the connection error: the page loads again without closing the app.
- `AK.offline()` returns `false` while the loading screen shows and `lostAfter` (default 10 s) has not passed: the app tries again and shows no error. It returns `true` after `lostAfter` without any answer, or at once when the server stops answering after it had answered. Since kit 2.1: while a request still waits for its answer, the server got it (a port without a server fails at once), so the app is still connecting: the loading screen stays up to three times `lostAfter`. Never while the app is paused.
- `onLost` runs when that time passes while still loading, also when a request hangs and never returns.

#### Pause and resume

A closed app stays paused in the background, and the next opening brings the same page back (kit 2.1 keeps it). Before, it came back with what it showed when it closed: an old status, or "No connection to the app", because `app_watch` stops the server when the app leaves the screen and the requests of the paused page failed (finger test of kindle-tailscale, 2026-12-13 evening). mesquite calls `kindle.appmgr.onload`, `ongo`, `onpause` and `onunload` (names in the mesquite binary of 5.18.1; its log line "cannot find callback function for [2]" was the missing `onpause`). With a loading screen the kit now:

- on `onpause` covers the page with the loading screen at once, so the page comes back with it; no dot steps, no timeout while nobody sees the page; `AK.api` keeps requests until the app is back; `online()` and `offline()` change nothing.
- on `ongo` after a pause, and on every `ongo` after the first one (for a mesquite without `onpause`), shows the loading screen again, sends the requests that waited and starts `lostAfter` anew; then the app's `onShow` runs. The first answer (`AK.online()`) ends it as at the start. The first `ongo` after the page loaded does not show it again.

Apps need no code for this; their `onShow` asks for the status as before.

The icon `app/waf/icons/app.png` is 240 x 240 px. Since 0.5.0, kindle-devkit makes it and the portrait tile in the `# Icon:` line of the library entry from one symbol, `tools/icons/kindle-devkit.svg`, and `tests/run.sh` checks that a new run of `make-icon.py` gives the same bytes as the committed files. [`tools/make-icon.py`](#icon) makes both from one symbol: the square icon without text for the loading screen, and a portrait tile with the name for the library.

### Styles (`appkit.css`)

Classes: `card`, `state-line`, `dot`, `details`, `primary`, `small`, `seg` (`first`, `last`, `sel`), `inactive`, `pressed`, `rows` with `label`, `sub`, `ctl`, `note`, `job`, `foot`, `flag`, `lang`, `overlay`, `dialog`, `dtitle`, `dhint`, `dline`, `dtext`, `lrow`, `dbuttons`, `textin`, `link`, `hidden`; loading screen: `ak-busy` (on `body`), `loading`, `lbox`, `licon`, `ltitle`, `ldots`, `ldot`, `step0` to `step3`; busy dots (kit 3.2): `akdots` with `ds1` to `ds3`, `akd`; quick actions: `lrow check`, `box` (`on`); scroll box: `ak-scroll`; folder picker: `fpath`, `fup`, `flist`, `fdir`, `fedit`, `ficon`, `fcount` (`full`, `over`); links: `linkrow`, `lurl`; an `inactive` button shows its icon grey too (`button.inactive img`, opacity 0.35; WebKit 534 has no `filter`); the next step: `next` (any button: filled black, bold, white when pressed; put `<img class="ficon" src="icons/folder.svg">` or another kit icon in front of the text). Black on white, no animation, tap targets at least 100 px high.

### Long dialogs

A dialog can be longer than the screen (a Paperwhite 4 shows 1448 px; the settings of kindle-tailscale are longer). The overlay of `AK.dialog` is therefore an `ak-scroll` box: a swipe that starts anywhere in the dialog scrolls it with the finger, a wheel tick without moves scrolls 75 % of the screen, and a swipe that starts on a button presses nothing. A box with `ak-scroll` inside the dialog (the folder list) scrolls first. `AK.dialog` with the title (first `dtitle`) of the dialog on the screen is a redraw and keeps the position (a checkbox, a chosen option); any other title, and every dialog after `AK.closeDialog`, starts at the top. Apps need no code for this.

## Autostart

An app can start an action once at every boot of the Kindle. The kit writes an upstart job `/etc/upstart/AK_APP.conf` on the root file system:

```
# kindle-example autostart.
# Written by the app kindle-example. Emergency stop: create the file
# /mnt/us/kindle-example/NO_AUTOSTART over USB.
start on framework_ready

script
    [ -e /mnt/us/kindle-example/NO_AUTOSTART ] && exit 0
    L=/mnt/us/kmc/kpm/packages/kindle-example/launch.sh
    [ -f "$L" ] || exit 0
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$L" boot-run </dev/null >/dev/null 2>&1 &
    else
        sh "$L" boot-run </dev/null >/dev/null 2>&1 &
    fi
end script
```

- `start on framework_ready`, no `respawn`: the action runs once, after the Kindle framework is up. It runs detached, so a slow action does not hold up the boot.
- The job does nothing if the kill switch `NO_AUTOSTART` exists in the data folder (create it over USB, also when the Kindle no longer starts the app), or if the package is gone (the job outlives a removal that did not clean up).
- `ak_autostart_on RUN_ACTION` makes the root file system writable (`mntroot rw`) only for the write and sets it back to read-only at once. A trap sets it back also when the script exits or gets HUP, INT or TERM; the trap replaces EXIT, HUP, INT and TERM traps of the caller. Then it reads the job back. If the job is not exactly the text, it removes the job again and returns 1. A job with the same text stays as it is, without touching the root file system. RUN_ACTION must be `a-z 0-9 -` (else 2).
- If `/` was read-only before and is still writable after `mntroot ro`, `mntroot_ro` remounts it read-only itself (`mount -o remount,ro /`) and logs it ("root file system still writable after mntroot ro: remounted read-only", or that the remount failed). Amazon's `mntroot` of firmware 5.14 and older takes `/` for read-only when "ro" is anywhere in its options, and the kernel shows `errors=remount-ro` there, so `mntroot ro` did nothing (Paperwhite 5 with 5.14.1.1, seen in the emulator). A `/` that was writable before stays writable: the kit leaves it as it found it. `ak_root_ro` tells whether `/` is read-only (first option of the last `/` line of `/proc/mounts`).
- `ak_autostart_off` and `ak_remove_upstart_job` touch the root file system only if there is a job. Call `ak_remove_upstart_job` in the full uninstall (not in `uninstall.sh upgrade`, so the autostart survives an upgrade).
- `AK_AUTOSTART_NOTE` replaces the middle comment lines. The kit writes, for kindle-tailscale's values, byte for byte the job that kindle-tailscale writes today (`tests/fixtures/kts-autostart.conf`, checked by `tests/run.sh`), so the jobs on the Kindles stay valid when it moves to the kit.

`launch.sh` of the app:

```sh
case "$1" in
    autostart-on) ak_autostart_on boot-run ;;
    autostart-off) ak_autostart_off ;;
    boot-run) ak_autostart_allowed || exit 0; ... ;;
esac
```

## Quick actions

Quick actions are single library entries next to the app entry, one scriptlet each: `scriptlets/PREFIXNAME.sh`; `scriptlets/PREFIXapp.sh` is the app entry and always stays. The app names them and keeps the choice in a setting:

```sh
AK_QUICK_ACTIONS="start stop status"
AK_DEFAULTS="lang=auto quick_actions=off"     # on = all, off = none, or start,status
```

The kit checks the setting (`ak_quick_valid`, through `valid_setting`); `app_valid_setting` does not need to. After a change, and in `install.sh`:

```sh
install_scriptlets kx- "$(ak_quick_selected)"
rescan_library
```

This copies `kx-app.sh` and the chosen `kx-NAME.sh`, and removes the other `kx-*.sh` and their `.sdr` folders from `/mnt/us/documents`. `install_scriptlets kx-` without a list copies all, as before.

In the page:

```js
AK.quickDialog(["start", "stop", "status"], { start: t("qa.start"), stop: t("qa.stop"), status: t("qa.status") },
               status.quick_actions.split(","), function (list) {
    AK.api("set?k=quick_actions&v=" + (list.length ? list.join(",") : "off"), took);
});
```

One row per action with a checkbox; a tap switches it, **Save** calls `onSave(list)` with the chosen names in the order of `list`, **Cancel** closes and calls `onCancel()` if given. An optional fifth argument `{title, hint, save, cancel, onCancel}` replaces the kit texts. Ids for `AK_AUTOTEST`: `ak-quick-NAME`, `ak-quick-ok`, `ak-quick-cancel`.

Since kit 2 every dialog of the kit has a cancel callback (`AK.langDialog` `o.onCancel`, `AK.quickDialog` `o.onCancel`, `AK.folderPicker` `o.onCancel`), so an app does not need to poll `AK.dialogOpen()` to learn that the user closed a dialog.

## Icon

`tools/make-icon.py` makes the two pictures of an app from one symbol source in the repository (SVG, or PNG):

```sh
python3 tools/make-icon.py --symbol tools/icons/example.svg --name "Example" \
    --scriptlet package/scriptlets/kx-app.sh --tile tile.png --square package/app/waf/icons/app.png
```

- **Tile** (`--tile`, and with `--scriptlet` the `# Icon: data:image/png;base64,…` line of the library entry): portrait, 477 x 729 px, like the entry of Jobman. The symbol in a 340 px box at the top, the name centered below in a serif font, one line as large as fits (up to 92 px), or two lines if one line would be smaller than 66 px. A name that does not fit is an error. The line in the scriptlet is replaced, or added after the header comments.
- **Square** (`--square`): 240 x 240 px, the symbol only, for the loading screen.

- **Quick action tile** (`--badge APP_SYMBOL` with `--tile` or `--scriptlet`): the action symbol large on top (380 px box), the name below left of the badge (up to 150 px, two lines if needed), and the app's symbol small (130 px) at the bottom right. The library of a Paperwhite 4 (5.18.1) draws over a tile, in tile pixels measured from a screenshot: a check mark at x 19-105, y 624-710, menu dots at x 425-456, y 629-711, a reading flag at x 338-450, y 0-92. The badge sits at x 329-459, y 480-610, above the menu dots; nothing is drawn below y 610. `tests/run.sh` checks these places.

- **Update badge** (`--status STATE` with `--tile`, `--scriptlet` or `--icon-line FILE`; kit 3): the app tile with a black disc at the bottom right, in the place of the quick action badge (x 329-459, y 480-610, above the menu dots): `available` (arrow down), `running` (three dots), `failed` (exclamation mark), `updated` (check mark). The name moves to the left of the badge, above the check mark of the library. `--icon-line FILE` writes only the `# Icon:` line; the kit reads it from `scriptlets/badges/STATE.icon` (see [Updates](#updates)).

kindle-devkit makes all its tiles with `sh tools/icons.sh` (symbols in `tools/icons/`: `kindle-devkit.svg` and `qa-*.svg`); the test compares a new run with the committed scriptlets.

Both are greyscale PNGs (mode `L`) on white, snapped to the 16 grey levels of the e-ink screen, without time stamp, text or size chunks. The same input with the same tool versions gives byte-identical files (`tests/run.sh` checks this). A tile with a simple line symbol is about 6 KB, about 9 KB in the scriptlet; the tool warns above 60 KB, because the Kindle reads the scriptlet header.

Requirements on the build machine: Python 3 with Pillow; for SVG sources `rsvg-convert` (librsvg), which draws the symbol at the final size so the lines stay sharp. PNG sources are scaled with Pillow. The font is DejaVu Serif Bold of the system (else Liberation Serif Bold, or `--font FILE`); it is not part of the repository, see `THIRD_PARTY.md`.

## Updates

Since kit 3 an app can check for a newer version of itself and update itself through KPM, with the way back to the version before. The app needs:

1. In `lib.sh`, before sourcing `appkit.sh`: `AK_UPDATE_URL` (the `manifest.v2.json` of its KPM repository; for a GitHub release `https://github.com/OWNER/REPO/releases/latest/download/manifest.v2.json`) and `AK_SCRIPTLET_PREFIX` (for example `kts-`; the badge goes on `PREFIXapp.sh`).
2. In `launch.sh`: `ak-update) shift; ak_update_cmd "$@" ;;` and `app-reload) app_reload ;;`.
3. In `app/api.sh`: `update-*) reply_update "$1" ;;`.
4. In `install.sh`, after `install_scriptlets`: `ak_update_after_install`.
5. In `uninstall.sh`: `[ "$1" != upgrade ] && ak_update_keep_on_uninstall` makes the full uninstall act like `upgrade`; `ak_update_busy || stop_app_server`; `ak_update_remove` in the full uninstall.
6. The badges: `make-icon.py --status STATE --icon-line package/scriptlets/badges/STATE.icon` for `available`, `running`, `failed`, `updated` and (kit 3.1) `attention`.
7. In the page: `AK.updateNote(cell, status, {done})` in `render`, with the cell at the top of the page (kit 3.1: the banner), and a row that opens `AK.updateDialog(status, {done})`.
8. Optional hooks in `lib.sh`: `app_update_busy` (prints a reason, 0 while an action must not be cut), `app_update_snapshot` (key=value lines before the update), `app_update_health SNAPSHOT` (0 if the state is as before).
9. Optional: call `ak_update_tick` where the app runs anyway (a watcher loop, the boot action, a connect). `app_open` calls it. After a restart of the Kindle it ends a pending `restart-device` and takes the attention off the tile; an app without a job at boot does that when it is opened next.
10. Optional (kit 3.1): `app_device_restart` in `lib.sh`, the app's own restart of the Kindle (kindle-devkit: `launch.sh power reboot`); without it the kit restarts the Kindle itself (`ak_update_reboot_run`). `AK_APP_ACTION` (default `app`) is the launch action that opens the app.

### Settings

| Setting | Values | Default | Meaning |
| --- | --- | --- | --- |
| `update_auto` | `off`, `check`, `install` | `check` | what happens in the background: nothing (the app can still check on request), check and show, or check and install |
| `update_check` | `daily`, `weekly`, `monthly` (`off` = like `update_auto=off`) | `weekly` | how often the background check runs |
| `update_url` | empty, `https://…/manifest.v2.json`, `file:///…/manifest.v2.json` | empty | another update source; empty is `AK_UPDATE_URL` |

### Check

`ak_update_check [force]` reads the manifest (`ak_fetch`: `curl`, else `wget`; `file://` copies), takes the highest version of `AK_APP` from its `artifacts` (`ak_repo_versions`, plain awk, any layout of the JSON) and compares it with `manifest.json` of the package. A newer one is "available": state, the file `changes-VERSION.txt` next to the manifest (what is new, optional, at most 4 KB) and the badge `available`. Without `force` it runs only when due (`update_check` since the last successful check; a check without answer again after an hour) and only with Wi-Fi (`lipc-get-prop com.lab126.wifid cmState` = `CONNECTED`); a `file://` source needs no Wi-Fi.

Since kit 3.2 a check that was tried and did not work is recorded in the state (`ak_update_check_failed`): `check_error` is `fetch` (no answer), `source` (the answer does not list the app) or `wifi` (**Check now** without Wi-Fi; the background step without Wi-Fi tries nothing and records nothing), and `check_failed` its time. `checked` stays the time of the last check that worked, and such a check clears `check_error`. So the page never says "up to date" because of a check that did not happen.

Since kit 3.3 **App updates** checks when it opens (`update-check?why=open`, `ak_update_check open`): with Wi-Fi it is a check like **Check now**, also when not due, and it installs nothing; an automatic install still waits for the background step and its rules. Without Wi-Fi the server starts nothing and records nothing (answer 200 with `"wifi":false`), unlike **Check now**, which records the missing Wi-Fi as a check that did not work. The page leaves the check out when a check that worked ended less than 60 s ago (the dialog opened again at once: the same answer for the price of Wi-Fi, a download and two e-ink redraws; the line still shows its time) and while an update runs; a check that runs (the lock `update-check.lock`, status `checking`, or the one the page started) is followed, never started twice. `ak_update_check open` while another check holds the lock waits for its answer like `force`.

The background step: `ak_update_tick` is cheap (it reads a few small files) and starts `launch.sh ak-update auto` detached (`ak_spawn`) when a check is due, or when `update_auto=install` and a version is offered (at most every 10 minutes). `ak_update_auto` checks and, with `update_auto=install`, installs. A version whose automatic install failed is not installed on its own again (`failed_auto`); a tap in the app still can.

### Install

`ak_update_start MODE` (a tap: `manual`; the background: `auto`) refuses, with a reason the page shows, when an update runs (`running`), KPM is missing (`kpm`), a shutdown or firmware update runs (`system`: `/tmp/shutdown_in_progress`, upstart job `ota-update` or `otaupd`), there is no Wi-Fi for a network source (`wifi`), a job of the app server runs or `app_update_busy` says so (`busy`); `auto` also needs a battery of at least 20 % or the charger (`battery`, `battLevel`, `isCharging` of powerd) and an app that is not in front (`front`). Then it:

1. makes a `.kpkg` of the installed package from the package folder (`AK_DATA_DIR/update/backup/APP_VERSION.kpkg`, member names without `./`, which KPM 0.2.2 needs; one is kept),
2. writes the app's snapshot (`app_update_snapshot`) to `AK_RUN_DIR/update.before`,
3. copies `updater.sh` and the badges to `AK_RUN_DIR/updater/` (KPM deletes and replaces the package folder while the update runs), sets the state `running` and the badge, and starts the copy with `ak_spawn`.

The updater (`updater.sh`):

1. adds the update source to KPM if `kpm list-repo` does not list it (`kpm -y add-repo URL`; a repository with the same id and another address is replaced),
2. `kpm update`, and checks in KPM's index (`kpm.db`) that the new version is there; if not, nothing is changed (`repo`),
3. `kpm -y install APP`. KPM runs the old `uninstall.sh upgrade`, deletes the folder, unpacks the new version and runs its `install.sh upgrade`. When that fails, KPM runs the new `uninstall.sh` without `upgrade` and deletes the folder; `ak_update_keep_on_uninstall` makes it keep settings, programs, library entries and the autostart job while the updater runs,
4. checks the new package (`launch.sh ak-update health VERSION SNAPSHOT`, run by the new code): the package has the new version, its app server answers `/api/status` with `ok` and the version (one request through `server.sh`, without `tcpsvd`), `app_update_health` passes,
5. on a failure (`install`, `version`, `health`): `kpm -y install file://BACKUP` (KPM installs the lower version: new files, `install.sh` without `upgrade`), state `failed` with the reason and `back` (the version that is installed again),
6. the badge (`updated` or `failed`), and `launch.sh app-reload`, so an open page loads again (`205`). The app server of an open page keeps running during the update (`ak_update_busy || stop_app_server`); its next request runs the new files.

Everything is logged in `AK_DATA_DIR/update/update.log` (on USB storage, it survives a restart) and in the app log.

### Badge

`ak_badge STATE` replaces the `# Icon:` line of `documents/PREFIXapp.sh` (a new file, moved over the old one) and asks the library to scan again; the library reads the new icon (checked in the emulator and on a Paperwhite 4 with firmware 5.18.1: the tile changed within about a minute and moved to the front of the library, as a changed file does). Measured on a screenshot of the Paperwhite 4 library, in tile pixels: the badge disc at x 332-456, y 483-607; the library's check mark at x 22-105, y 622-704 and its menu dots at x 427-449, y 622-706, so 15 px below the badge and never over it. `none` takes the line of the package's own scriptlet. The tile shows `available` while a version is offered, `running` during the update, `failed` after a failure, and `updated` until the app is opened (`ak_update_seen`) or for a day at most. Since kit 3.1 `attention` (a black warning triangle with a white exclamation mark, in the place of the disc) wins over all but `running` while an [action after an update](#actions-after-an-update) is pending. `install.sh` sets it again after `install_scriptlets` copied the plain one (`ak_update_after_install`). While an update runs, `install_scriptlets` already writes `PREFIXapp.sh` with the `running` line (every entry is written as a new file and moved over the old one), so the tile never shows without its mark during the update. KPM's output goes into `update.log` without its colour codes (awk; busybox sed knows no `\x1b`).

### Page

`kit_status_fields` adds `"update":{"enabled","state","version","from","error","checked","latest","auto","interval","custom_url","changes","waiting","checking","action","reason","pending","pending_version","pending_reason","check_error","check_failed","wifi"}` (`action` to `pending_reason` since kit 3.1, `check_error` and `check_failed` since kit 3.2, `wifi` since kit 3.3). `AK.updateNote(cell, status, o)` draws the update banner (kit 3.1; the app puts the cell at the top of its page): a state icon, one bold line (a smaller line below) and its buttons on the right, each with a kit icon and centred text. **Update available: X** (arrow down) with **Install** and **What is new** (all lines in a dialog), and the black notice of an [action after the update](#actions-after-an-update); **Updating to X** (three dots) while it runs, its three dots appearing one after the other (kit 3.2); **The update to X did not work.** (exclamation mark) with the reason and whether the old version is back, **Try again** and **OK**; **Updated to X.** (check mark) with **OK** and **What is new**; a pending action (warning sign, thick frame) with its instruction, the reason and **Restart** or **Restart app**; nothing else. A tap on **Install** shows the toast **Starting the update …** at once and **Update started** when the server started it (`AK.toast`: at the bottom, over the page, blocks nothing, gone after 4 s); a version with an action asks first (**Install X?** with the notice, **Cancel**, **Install**). **Restart** asks (**Restart the Kindle now?**), then `update-act` and the toast **The Kindle restarts …**; **Restart app** sends `update-act` at once. When the package version changes under the page, it loads again. `AK.updateDialog(status, o)` (title **App updates**): installed version, the pending action with its button, one bold status line (id `ak-upd-status`, kit 3.2) with what the app knows, the notice, **What is new** and **Install now** when a version is offered, **Try again** after a failure, **Automatic update** (Off, Check only, Install), **How often** (Daily, Weekly, Monthly; inactive with Off), **Close** and **Check now**. When it opens with Wi-Fi (status `"wifi":true`) it checks at once (kit 3.3, see [Updates](#updates)); with `"wifi":false` it asks `update-status` once more, in case Wi-Fi came since the app's last status. The status line is, in this order: **Checking** with the moving dots (when the dialog opens with Wi-Fi, after **Check now**, or a check that runs in the background: the dialog asks `update-status` until its result is there), **Update available: X**, **Updating to X** with the dots, **The update to X did not work.**, **The check on TIME did not work.** (below it the reason and **Last successful check: TIME** or **never**), **The app is up to date.** (only after a check that worked; below it **Last check: TIME**), without Wi-Fi instead **At the last check on TIME the app was up to date.** (kit 3.3), **Not checked yet.** Without Wi-Fi a hint **No Wi-Fi. Switch Wi-Fi on to check.** follows (not after a check that failed for want of Wi-Fi: its reason says so). A failed check after an offered version shows below the offer. Element ids for `AK_AUTOTEST`: `ak-upd-changes`, `ak-upd-install`, `ak-upd-ok`, `ak-upd-retry`, `ak-upd-act`, `ak-upd-back`, `ak-upd-why-ok`, `ak-upd-c-ok|cancel` (the question before an install with an action), `ak-upd-r-ok|cancel` (the question before a restart), `ak-upd-auto-off|check|install`, `ak-upd-interval-daily|weekly|monthly`, `ak-upd-check`, `ak-upd-close`, `ak-upd-d-changes`, `ak-upd-d-install`, `ak-upd-d-retry`, `ak-upd-d-act`, `ak-toast`.

Server actions (`reply_update`): `update-status`, `update-check` (in the background, 202), `update-install` (202, or 409 with the reason), `update-set?k=update_auto|update_check&v=`, `update-dismiss`, `update-act` (kit 3.1: the pending action, 202, or 409 `none` or `system`).

### Actions after an update

Since kit 3.1 a release can tell the app what the user must do after the update: restart the Kindle (`restart-device`) or the app (`restart-app`). The maintainer writes it into the version's section of `CHANGELOG.md`, as HTML comments (GitHub does not show them):

```markdown
## [0.9.0] - 2027-01-10

<!-- update-action: restart-device -->
<!-- update-reason: The new kernel module is loaded only at the start. -->
<!-- update-reason-de: Das neue Kernelmodul wird erst beim Start geladen. -->

### Changed
...
```

- `update-action`: `restart-device`, `restart-app` or `none` (the same as no marker). Anything else stops `tools/build.sh`.
- `update-reason` (English) and `update-reason-LL` (two letters, the language of the app): one short line each, optional; a reason without an action stops the build.
- The marker counts only in a released section (`## [X.Y.Z]`), not in `[Unreleased]`.

`tools/build.sh` writes a header in front of the text of `changes-VERSION.txt`, one `Action:` line per released version up to this one with an action other than none, the newest first, each with its `Reason:` lines, and an empty line:

```text
Action: restart-device 0.9.0
Reason: The new kernel module is loaded only at the start.
Reason-de: Das neue Kernelmodul wird erst beim Start geladen.
Action: restart-app 0.8.3

Changed
...
```

Without any marker there is no header, as before. The kit (`ak_changes_split`, `ak_update_action`) keeps the header apart (`changes.head`) and takes for an update from A to B the strongest action (restart-device, then restart-app) of the versions after A up to B, so a user who skips a version still gets its action. No header, an unknown action or a bad version is `none`. A kit before 3.1 shows the header lines as the first lines of "What is new"; they are plain English.

What the user sees: before the install a black notice under **Update available** ("After this update, restart the Kindle.", with the reason in the language of the app), and **Install** asks first. After the install the update becomes pending (`AK_DATA_DIR/update/pending`, with the boot id of that moment, `/proc/sys/kernel/random/boot_id`, else `btime` of `/proc/stat`): the banner at the top of the page says **Restart the Kindle to finish the update to X.** with **Restart**, the dialog **App updates** says it too, and the library tile shows the badge `attention`. It ends by itself: `restart-device` when the boot id changed (`ak_update_tick`, which the boot job of an app runs, or the next opening of the app), `restart-app` when the app is opened again (`ak_update_opened` in `app_open`) or the Kindle restarted. **Restart** runs the app's `app_device_restart` (kindle-devkit: its **Power > Restart**), else the kit's `ak_update_reboot_run` (the powerd property `deviceRestart`, after 30 s without a shutdown `reboot`); **Restart app** closes the app and opens it again with a new session. The update log names each step.

#### Aktionen nach einem Update (Deutsch)

Seit Baukasten 3.1 kann ein Release der App sagen, was nach dem Update zu tun ist: den Kindle neu starten (`restart-device`) oder die App (`restart-app`). Die Maintainerin oder der Maintainer schreibt es in den Abschnitt der Version in `CHANGELOG.md`, als HTML-Kommentar (GitHub zeigt ihn nicht an):

```markdown
<!-- update-action: restart-device -->
<!-- update-reason: The new kernel module is loaded only at the start. -->
<!-- update-reason-de: Das neue Kernelmodul wird erst beim Start geladen. -->
```

- `update-action`: `restart-device`, `restart-app` oder `none` (wie keine Markierung). Alles andere bricht `tools/build.sh` ab.
- `update-reason` (Englisch) und `update-reason-LL` (zwei Buchstaben, die Sprache der App): je eine kurze Zeile, freiwillig; ein Grund ohne Aktion bricht den Build ab.
- Die Markierung zählt nur in einem veröffentlichten Abschnitt (`## [X.Y.Z]`), nicht in `[Unreleased]`.

`tools/build.sh` setzt vor den Text von `changes-VERSION.txt` einen Kopf: eine Zeile `Action: AKTION X.Y.Z` je veröffentlichter Version bis zu dieser mit einer anderen Aktion als none, die neueste zuerst, mit ihren `Reason:`-Zeilen, dann eine Leerzeile. Ohne Markierung gibt es keinen Kopf. Die App nimmt für ein Update von A auf B die stärkste Aktion der Versionen nach A bis B (erst restart-device, dann restart-app); ohne Kopf, bei unbekannter Aktion oder falscher Version gilt `none`. Vor dem Installieren zeigt die App einen schwarzen Hinweis ("Nach diesem Update den Kindle neu starten.") und fragt nach; danach steht oben auf der Seite **Bitte den Kindle neu starten, um das Update auf X abzuschließen.** mit **Neu starten**, und die Kachel in der Bibliothek trägt ein Warnzeichen, bis der Kindle neu gestartet wurde (eine andere Boot-ID) bzw. die App neu geöffnet wurde.

### Releases

`tools/build.sh` writes everything a release needs into `dist/repo/`: `manifest.v2.json`, the `.kpkg`, `changes-VERSION.txt` (the section of the version in `CHANGELOG.md` as plain text) and `SHA256SUMS`. To publish a version:

1. Set the version in `package/manifest.json`, write its section in `CHANGELOG.md` (`## [X.Y.Z] - DATE`; with the marker of an [action after the update](#actions-after-an-update) if the user must restart the Kindle or the app), commit.
2. `sh tools/build.sh`, then `cd dist/repo && sha256sum -c SHA256SUMS`.
3. Tag `vX.Y.Z`, create a GitHub release for the tag, upload all files of `dist/repo/` as its assets, and mark it as the latest release. The address `https://github.com/rorar/kindle-devkit/releases/latest/download/manifest.v2.json` then serves the new manifest, and KPM finds the `.kpkg` next to it (the URL in the manifest is relative).
4. Check: `curl -fsSL https://github.com/rorar/kindle-devkit/releases/latest/download/manifest.v2.json` shows the new version; on a Kindle, **Check now** in **App updates** offers it.

A test source on USB storage works the same: copy `dist/repo/` to the Kindle and set `update_url=file:///mnt/us/FOLDER/manifest.v2.json`.

### Testing on a Kindle

`kdev update-test APP` (kindle-devkit's `host/kdev`, see its README) does this for any kit app and checks every step on the real device: a test version that differs from the installed real build only in the version of `manifest.json`; **Check now** and **Install now** through the app server of the open app (`update-check`, `update-install`); the states, the `# Icon:` line of the library entry, the update log and `ak-update health`; while the update runs, samples every 2 s on the Kindle (for kindle-tailscale: tailscaled's PID, `BackendState`, `tailscale0` and a page through its proxy). The way back to the version before is the updater's rollback (`updater.sh`, `fail`): with a live `update.pid`, `uninstall.sh` keeps settings, programs and the autostart job (`ak_update_keep_on_uninstall`); then `kpm -y uninstall APP` and `kpm -y install file://BACKUP` with the backup the update made, and `ak-update health`. KPM 0.2.4 does not install a lower version over a higher one, so there is no shorter way back. `restore` checks the installed files byte for byte against the real build.

## Folder picker

`AK.folderPicker(start, onPick, o)` lets the user choose a folder on the USB storage: the path, **One level up** (with `icons/up.svg`), the subfolders (a tap opens one; the list scrolls with the finger in an `ak-scroll` box), **Cancel** and **Choose this folder**, which calls `onPick(path)`. Ids: `ak-folder-up`, `ak-folder-N` (row N), `ak-folder-ok`, `ak-folder-cancel`. A start folder that cannot be read falls back to `/mnt/us`. `o` (optional): `{action, title, onCancel, edit, mkdirAction, renameAction}`.

With `o.edit: true` two buttons sit below the list: **New folder** (`icons/folder-new.svg`, id `ak-folder-new`) and **Rename** (`icons/edit.svg`, id `ak-folder-rename`; it renames the shown folder and is inactive at `/mnt/us` and for the folders in `AK_FIXED_DIRS`). Each opens a name dialog in the picker: the folder, a text field (`ak-folder-name`, empty for a new folder, the current name for rename), a character counter below it (`ak-folder-count`, "12 / 40 characters"; black at 40, struck out above), a hint with the characters that are not allowed, **Cancel** (`ak-folder-name-cancel`, back to the list) and **Create** / **Rename** (`ak-folder-name-ok`). The counter follows the field on `input` and `keyup` and every 500 ms (the Kindle keyboard in mesquite sends `keydown`, `keypress`, `textInput`, `input` and `keyup` per key, checked in the emulator with the stock 5.18.1 firmware). The field has no `maxlength`: **Create** / **Rename** stay tappable and say "The name is too long. Please shorten it to 40 characters." The page checks the name first (`AK.folderNameError`), then asks `mkdir?p=HEX&n=HEX` or `rename?p=HEX&n=HEX`; on success the picker shows the new folder, on an error the dialog stays with its text (exists, not allowed, cannot be renamed, failed).

The page asks the app server `dirs?p=HEX`. The app offers it with one line in `app_route`:

```sh
app_route() {
    case "$1" in
        dirs) reply_dirs ;;
        ...
    esac
}
```

For **New folder** and **Rename** (`o.edit`) the app adds two more lines:

```sh
        mkdir) reply_mkdir ;;
        rename) reply_rename ;;
```

`reply_dirs` decodes `p` with `param_hex` and answers with `ak_list_dirs PATH`:

```json
{"ok":true,"path":"/mnt/us/documents","parent":"/mnt/us","fixed":true,"dirs":["Books","Comics"],"more":false}
```

`fixed` (since kit 2) is `true` for `/mnt/us` and the `AK_FIXED_DIRS` directly in it; the picker greys out **Rename** for them.

`ak_list_dirs` shows only folders below `/mnt/us`, also after resolving symbolic links. It refuses (400 `path`) other paths, `.` and `..` parts, hidden parts (starting with `.`), `//`, control characters and paths over 512 bytes. It lists folders only, without hidden ones, symbolic links and names with control characters, sorted by bytes, at most 200 (`"more":true` if there are more). `parent` is `null` at `/mnt/us`. The chosen path still needs a check by the app before use (for example: still a folder).

`reply_mkdir` and `reply_rename` call `ak_mkdir PARENT NAME` and `ak_rename PATH NAME`. Rules:

- The folder (`PARENT`, `PATH`) passes the same checks as `ak_list_dirs` (`ak_resolve`): below `/mnt/us` also after resolving links, no `.`/`..`/hidden parts, no control characters, at most 512 bytes.
- The name (`ak_valid_name`): 1 to 40 characters (`AK_NAME_MAX`; UTF-8 characters, an umlaut counts once, the same count as `AK.NAME_MAX` in the page) and at most 160 bytes (4 bytes per character at most; FAT and the Kindle's FUSE allow 255), no control characters, none of `/ \ : * ? " < > |` (FAT on `/mnt/us`), no dot or space at the start or at the end (so no `.`, `..` or hidden names, and nothing FAT would cut off). UTF-8 letters pass.
- Nothing is overwritten: a file, folder or link with the new name gives `exists` (409). `/mnt/us` ignores case, so a change of case only (`books` → `Books`) also gives `exists`; rename to another name first. (A detour over a temporary name failed on the Kindle's FUSE file system `fsp`.)
- `ak_rename` refuses `/mnt/us` itself and the folders of `AK_FIXED_DIRS` directly in it (403 `fixed`), and renames only within the same parent folder.
- Each change is logged (`folder created: …`, `folder renamed: … -> …`).

## Hex parameters

`param` refuses every value with other characters than `A-Z a-z 0-9 . _ , -`, so no value reaches a shell command with `/`, spaces or quotes. It also refuses a name that the query has twice (`n=1&n=2`), so a value is never guessed. `AK.api` adds `t=TOKEN&_=TIME` to every request: do not use `t` or `_` as names of your own parameters. For paths and other text, the page sends the value as hex digits of its UTF-8 bytes, `AK.hex("/mnt/us/Bücher")` = `2f6d6e742f75732f42c3bc63686572`, and the app reads it with `param_hex NAME`:

```sh
_dir=$(param_hex d) || fail "400 Bad Request" "value"
```

`param_hex` (and `hex_decode` in `appkit.sh`) return 1 and print nothing for: an odd number of digits, other characters than `0-9 a-f A-F`, more than 512 bytes, and control characters (bytes `00`-`1f` and `7f`: no NUL, no new line). Bytes from `80` up pass, so UTF-8 names work. The decoded text is still unchecked text: validate it like every parameter.

## Texts

One file per language in `i18n/`, `KEY=text`, `#` for comments. `_name` and `_flag` name the language and its flag (`appkit/web/flags/FLAG.svg`). Keys without prefix are messages of the scripts (`msg KEY`); keys with `app.` are texts of the page (`AK.t("KEY")`). English is the fallback. `tests/check-i18n.sh` checks that every language has every English key with the same placeholders, and that every key used in the scripts and in `app.js` exists. Use only literal keys in `t("…")`, so the check sees them.

The kit brings its own texts in `appkit/i18n/LANG.txt`, keys `kit.*` (`kit.cancel`, `kit.save`, `kit.loading`, `kit.quickTitle`, `kit.quickHint`, `kit.folderTitle`, `kit.folderUp`, `kit.folderChoose`, `kit.folderEmpty`, `kit.folderMore`, `kit.folderError`; since kit 2 `kit.folderNew`, `kit.folderRename`, `kit.folderNewTitle`, `kit.folderRenameTitle`, `kit.folderCreate`, `kit.folderRenameOk`, `kit.folderNameHint`, `kit.folderCount`, `kit.folderNameEmpty`, `kit.folderNameBad`, `kit.folderNameLong`, `kit.folderExists`, `kit.folderFixed`, `kit.folderFailed`; since kit 2.1 `kit.reload`, `kit.linkTitle`, `kit.linkHint`, `kit.linkOpen`; since kit 3 the texts of [Updates](#updates), `kit.upd*`). `write_i18n_js` merges them into each language of the app; the page reads them with `AK.kt("KEY")`. A key with the same name in the app's own file wins, so an app can change a kit text. A language that the kit lacks gets the English kit texts. `tests/check-i18n.sh` checks the kit files the same way and also that each app language has a kit file and that every `kt("…")` in `appkit.js` exists.

The Kindle font has no glyph for some characters, see [Touch rules](#touch-rules-required).

## Test hooks

- `KT_ROOT` and `KT_STUBS`: see the configuration. `tests/run.sh` builds a fake Kindle with stand-ins for `lipc-set-prop`, `lipc-get-prop`, `sqlite3`, `tcpsvd`, `pidof` and `ip`.
- `AK_AUTOTEST=id1,id2` for `launch.sh app`: the page taps these elements one after the other (`mousedown` and `mouseup`), 4 seconds after loading and then every 3 seconds. `scroll-N` scrolls to N px instead, to see the lower part of a long page or dialog in a screenshot: the open dialog if there is one, else the page (N beyond the end goes to the end). Only `A-Z a-z 0-9 , -` are accepted. Dialog buttons and segmented buttons have ids for this.
- `tests/kit-web.js` runs `appkit.js` in `node` with a small stand-in for the page and a virtual clock: taps, swipes, the wheel tick, text fields, dialogs and the loading screen. `tests/run.sh` calls it when `node` is installed.

On-device UI tests of a kit page use `AK_AUTOTEST`. (An earlier note here said that touch events written to `/dev/input/event*` do not reach the page; in the emulator with the stock 5.18.1 firmware and on a Paperwhite 4 with 5.18.1, a tap written to the touch screen device (`goodix-ts`) as multitouch protocol B with a slot and a tracking id does reach X and closes system dialogs, see `package/dialogs.sh` of kindle-devkit. The tracking id must stay within 0–15: Amazon's `multitouch.so` indexes arrays of 16 entries with it without a range check, and a larger id corrupts the X server's heap (kindle-devkit 0.7.1 fixed this; `TOUCH_TAP_ID`). Page tests stay with `AK_AUTOTEST`, which needs no coordinates.)

## Adopting the kit in kindle-tailscale

kindle-tailscale does not use the kit yet. The kit keeps its function names (`sys`, `msg`, `get`, `set_setting`, `json_str`, `register_waf`, …), so the steps are:

1. Copy `package/appkit/` into the package.
2. In `lib.sh`: set `AK_APP=kindle-tailscale`, `AK_WAF_ID=io.github.rorar.kindletailscale`, `AK_DEFAULTS`, map `DATA_DIR`, `RUN_DIR` and `SETTINGS_FILE` to the `AK_*` names, source `appkit.sh`, move the app-specific part of `valid_setting` into `app_valid_setting`, and delete the functions that the kit now provides (`mntroot_rw`, `mntroot_ro`, `hex_decode`, `remove_upstart_job` → `ak_remove_upstart_job`, `quick_selected` → `ak_quick_selected`, `install_scriptlets` → `install_scriptlets kts- "$(ak_quick_selected)"`, `is_quick_action` and the `quick_actions` check → `AK_QUICK_ACTIONS`).
   - Autostart: `autostart_job_text` and the writing part of `do_autostart_on` become `ak_autostart_on autostart-run` with
     ```sh
     AK_AUTOSTART_NOTE='# Written by the scriptlet "Tailscale Autostart on". Remove it with
     # "Tailscale Autostart off". Emergency stop: create the file'
     ```
     The kit then writes byte for byte the job of today; existing jobs stay valid and are not rewritten. `do_autostart_run` starts with `ak_autostart_allowed || exit 0`.
3. Move the actions of `app/server.sh` into `app/api.sh` as `app_route`.
4. In the page: `KTS_SESSION` becomes `AK_SESSION`, `KTS_I18N` becomes `AK_I18N`; use `AK.bindPress`, `AK.api`, `AK.t` and the dialogs of the kit; load `appkit.css` and `appkit.js`. Delete the own `bindTouch` and `bindPress`: the kit has the same touch handling. Pass `name` and `icon` to `AK.init` and call `AK.online()` / `AK.offline()` for the loading screen.
5. `KTS_AUTOTEST` becomes `AK_AUTOTEST`; `KTS_WATCH_WAIT` becomes `AK_WATCH_WAIT`.
