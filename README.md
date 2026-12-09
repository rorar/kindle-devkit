# kindle-devkit

Entwicklungshelfer für einen Kindle mit Jailbreak. Er hält den Kindle wach, damit WLAN und SSH während der Entwicklung erreichbar bleiben, und steuert den Kindle vom Computer aus.

Das Projekt stammt nicht von Amazon. Es ist für Entwickler gedacht, nicht für den Alltag: Ein wacher Kindle braucht deutlich mehr Akku.

## Teile

| Teil | Wo | Aufgabe |
| --- | --- | --- |
| KPM-Paket `kindle-devkit` | `package/` | Wach-Modus auf dem Kindle: kein Bildschirmschoner, kein Ruhezustand. Endet von selbst nach der gewählten Zeit (Standard 4 h, höchstens 24 h), bei weniger als 15 % Akku ohne Ladegerät und bei jedem Neustart. Schreibt nur nach `/tmp`. |
| Scriptlets | Bibliothek | **Dev: keep awake on (4 h)** und **Dev: keep awake off** |
| `kdev` | `host/kdev` | Steuerung vom Computer per SSH: Wach-Modus, Status, Screenshot, Dateien kopieren, KPM-Pakete installieren, Bibliothek neu einlesen, Logs |

## Einrichten

1. Lege die Konfiguration an und trage die WLAN-Adresse des Kindle ein:
   ```sh
   host/kdev config
   ```
2. Schalte auf dem Kindle in Jobman SSH über WLAN ein.
3. Erlaube die Anmeldung mit deinem SSH-Schlüssel. Der Kindle fragt dabei einmal nach dem SSH-Passwort:
   ```sh
   host/kdev setup-key
   ```
4. Installiere das Paket auf dem Kindle:
   ```sh
   host/kdev install-devkit
   ```

Optional: Lege `host/kdev` in deinen `PATH`, zum Beispiel mit `ln -s "$PWD/host/kdev" ~/.local/bin/kdev`.

## Benutzen

```sh
kdev awake on 6h      # 6 Stunden wach
kdev status           # Wach-Modus, Akku, Energiezustand, Adresse
kdev screenshot       # Bildschirm als PNG
kdev wait             # warten, bis der Kindle antwortet
kdev awake off        # wieder Energie sparen
kdev help             # alle Befehle
```

## Grenzen

- Ein Kindle im Ruhezustand hat kein WLAN. `kdev` kann ihn nicht aufwecken. Schalte den Wach-Modus ein, solange der Kindle wach ist.
- `kdev screenshot` braucht `python3` mit Pillow und einen Framebuffer mit 8 Bit, wie beim Paperwhite 4.
- Der Wach-Modus nutzt die Eigenschaft `preventScreenSaver` des Kindle-Dienstes `powerd`. Getestet auf einem Paperwhite 4 mit Firmware 5.18.1.

## Tests

```sh
sh tests/run.sh       # Gerätelogik mit Platzhaltern, auch auf dem Kindle lauffähig
shellcheck host/kdev tools/build.sh
shellcheck -s sh package/*.sh package/scriptlets/*.sh
```

## Lizenz

MIT, siehe [LICENSE](LICENSE).
