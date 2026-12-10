# Third-party components

kindle-devkit itself is published under the MIT license, see [LICENSE](LICENSE). This file lists every part of third parties that the package contains or uses. For the trademarks, see [NOTICE.md](NOTICE.md).

| Component | Author / copyright | License | In the package? |
| --- | --- | --- | --- |
| Code adapted from kindle-tailscale | rorar | MIT | Yes, changed, in `package/appkit/` |
| BusyBox, KPM, Jobman, Dropbear, Kindle system services | see below | see below | No. Interfaces on the Kindle only. |
| Flag and icon images | rorar | MIT (own work) | Yes |
| DejaVu Serif font (used by `tools/make-icon.py`) | Bitstream, Inc.; DejaVu changes public domain | Bitstream Vera license | No. Read from the build machine; only the drawn app name can end up in a generated tile. |
| Pillow, librsvg (used by `tools/make-icon.py`) | see below | see below | No. Tools on the build machine. |

The package contains no QR code library and no other code of third parties.

## kindle-tailscale

- **What:** a KPM package and app that runs Tailscale on a Kindle. The app kit of kindle-devkit grew out of its app.
- **Author:** Copyright (c) 2026 rorar, the same author as kindle-devkit.
- **License:** MIT.
- **Source:** <https://github.com/rorar/kindle-tailscale>
- **In the package:** adapted and changed in `package/appkit/`: the app server and its request checks (`server.sh`), the session watcher, the registry entry, language files and settings (`appkit.sh`), and the tap and touch handling, dialogs and styles of the page (`web/appkit.js`, `web/appkit.css`). The flag images and status icons in `package/appkit/web/` are the same files.

## Fonts and tools of the icon generator (not in the package)

`tools/make-icon.py` runs on the build machine. It sets the app name on the library tile in a font of that machine. The font file is not part of the repository or the package; a generated tile contains only the drawn letters of the app name, as a picture.

| Component | What the tool uses | Author | License | Source |
| --- | --- | --- | --- | --- |
| DejaVu Serif Bold (`DejaVuSerif-Bold.ttf`, default) | the letters of the app name on the tile | Bitstream, Inc. (Bitstream Vera); DejaVu changes are in the public domain | Bitstream Vera Fonts license (permissive; allows use, change and redistribution; the font may not be sold by itself) | <https://dejavu-fonts.github.io/> |
| Liberation Serif Bold (fallback) | the same, if DejaVu Serif is missing | Google Corporation, Red Hat, Inc. | SIL Open Font License 1.1 | <https://github.com/liberationfonts/liberation-fonts> |
| Pillow | draws and saves the PNG files | Jeffrey A. Clark and contributors; PIL by Secret Labs AB and Fredrik Lundh | MIT-CMU (HPND) | <https://python-pillow.org/> |
| librsvg (`rsvg-convert`) | draws SVG symbols at the final size | GNOME project | LGPL-2.1-or-later | <https://gitlab.gnome.org/GNOME/librsvg> |

## Interfaces on the Kindle (not in the package)

The package calls these programs on the Kindle, or works next to them. It does not contain them and does not distribute them.

| Program | What the package uses | Author | License | Source |
| --- | --- | --- | --- | --- |
| BusyBox | `sh`, `tcpsvd`, `sed`, `awk`, `od`, and other tools of the Kindle firmware | Erik Andersen, Rob Landley, Denys Vlasenko and others | GPL-2.0 | <https://busybox.net/> |
| KPM (Kindle Package Manager) | installs, upgrades, and removes the package, runs `launch.sh` | KindleModding | GPL-3.0 | <https://github.com/KindleModding/KPM> |
| Jobman | jailbreak manager; its SSH server is shown in the app, and `kdev setup-key` adds a key to its `authorized_keys` | KindleTweaks | GPL-3.0 | <https://github.com/KindleTweaks/jobman> |
| Dropbear SSH | the SSH server that Jobman ships; `kdev` connects to it, the app reads its port | Matt Johnston and contributors | MIT-style, see its `LICENSE` | <https://matt.ucc.asn.au/dropbear/dropbear.html>, <https://github.com/mkj/dropbear> |
| Kindle system services (`lipc`, `powerd`, `appmgrd`, `mesquite`, `sqlite3`) | properties `preventScreenSaver`, `flIntensity`, `battStateInfo`; the app registry and the web app runtime | Amazon | part of the Kindle firmware | on the device |

## Own work

The terminal symbol `tools/icons/kindle-devkit.svg`, the app icon and library tile made from it (`package/app/waf/icons/app.png`, the `# Icon:` line of `package/scriptlets/kdev-app.sh`; the name on the tile is drawn in DejaVu Serif Bold, see above), the icon `package/app/waf/icons/state-inf.svg`, the flag images in `package/appkit/web/flags/`, the status icons in `package/appkit/web/icons/` (`state-*.svg`), the action icons `package/appkit/web/icons/edit.svg` (pencil) and `reset.svg` (circular arrow), the texts of the kit in `package/appkit/i18n/`, and the icon generator `tools/make-icon.py` are own work of rorar, under the MIT license of the package.
