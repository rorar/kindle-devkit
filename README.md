# kindle-devkit

[English](README.en.md)

Entwicklungshelfer für einen Kindle mit Jailbreak. Die App „Kindle Devkit“ hält den Kindle wach, damit WLAN und SSH während der Entwicklung erreichbar bleiben, und zeigt Akku, WLAN-Adresse und SSH auf einen Blick. Mit `kdev` steuerst du den Kindle vom Computer aus.

Das Projekt stammt nicht von Amazon. Es ist für Entwickler gedacht, nicht für den Alltag: Ein wacher Kindle braucht deutlich mehr Akku.

## Teile

| Teil | Wo | Aufgabe |
| --- | --- | --- |
| KPM-Paket `kindle-devkit` | `package/` | Wach-Modus auf dem Kindle: kein Bildschirmschoner, kein Ruhezustand |
| App „Kindle Devkit“ | Bibliothek | Status und Bedienung des Wach-Modus, Akku-Schutz, Sprache |
| Quick Actions | Bibliothek | **Dev: keep awake on (4 h)** und **Dev: keep awake off** |
| `kdev` | `host/kdev` | Steuerung vom Computer per SSH: Wach-Modus, Status, Screenshot, Dateien kopieren, KPM-Pakete installieren, Bibliothek neu einlesen, Logs |
| App-Baukasten | `package/appkit/` | gemeinsamer Teil für Kindle-Apps, siehe [docs/appkit.md](docs/appkit.md) |

## Die App „Kindle Devkit“

Öffne in der Bibliothek den Eintrag **Kindle Devkit**.

- **Status:** Wach-Modus an oder aus mit Symbol, verbleibende Zeit und Ende („Noch 3 h 12 min · bis 19:16“) oder „Unendlich“, Akku in Prozent, ob er lädt, WLAN-Adresse, ob der SSH-Server von Jobman läuft und auf welchem Port. Nach dem Ende steht dort, warum der Modus endete: Zeit abgelaufen, Akku-Schutz oder von Hand.
- **Wach halten:** 15 min, 1 h, 4 h, 8 h, 24 h oder „Unendlich“. Der gewählte Knopf ist schwarz.
- **Eigene Dauer …:** eine Zahl in Minuten oder Stunden, von 1 Minute bis 24 Stunden. Mit - und + änderst du sie in Schritten von 5 Minuten oder 1 Stunde.
- **Bis Uhrzeit …:** Stunde und Minute (in 5-Minuten-Schritten) wählen. Es gilt die Uhrzeit des Kindle, die auch in seiner Titelleiste steht. Ist die Uhrzeit heute schon vorbei, gilt sie für morgen; der Dialog zeigt „heute“ oder „morgen“.
- **Ausschalten:** beendet den Wach-Modus, der Kindle spart wieder Energie.
- **Akku-Schutz:** Aus, 10, 15, 20 oder 30 %. Unter dieser Grenze endet jeder Wach-Modus, auch „Unendlich“, aber nur, wenn kein Ladegerät angeschlossen ist. Ist der Akku schon zu schwach, lehnt der Kindle den Wach-Modus ab. Standard: 15 %.
- **Sprache:** Deutsch oder Englisch, Standard wie der Kindle.

Der Wach-Modus läuft unabhängig von der App weiter, auch wenn du sie schließt. „Unendlich“ endet nur durch **Ausschalten**, den Akku-Schutz oder einen Neustart des Kindle. Jeder Neustart beendet den Wach-Modus.

## Einrichten

1. Lege die Konfiguration an und trage die WLAN-Adresse des Kindle ein, zum Beispiel `KINDLE_HOST=192.0.2.17`:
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

Ein Update mit `kdev install-devkit` unterbricht einen laufenden Wach-Modus nicht.

## Benutzen vom Computer

```sh
kdev awake on 6h            # 6 Stunden wach (höchstens 24 h)
kdev awake on inf           # wach bis "awake off", Akku-Schutz oder Neustart
kdev awake on until 18:00   # wach bis 18:00 Uhr Kindle-Zeit, sonst morgen
kdev status                 # Wach-Modus, Akku, Akku-Schutz, SSH, Adresse
kdev app                    # die App auf dem Kindle öffnen
kdev screenshot             # Bildschirm als PNG
kdev wait                   # warten, bis der Kindle antwortet
kdev awake off              # wieder Energie sparen
kdev help                   # alle Befehle
```

`kdev status` gibt eine Zeile `name=wert` pro Angabe aus, zum Beispiel `awake=on`, `awake_mode=timed` oder `infinite`, `awake_left_min=95` oder `inf`, `awake_until=18:00`, `battery=58`, `charging=false`, `battery_guard=15`, `ssh=on`, `ssh_port=22`, `wifi_address=192.0.2.17`. Nach dem Ende eines Wach-Modus steht dort `awake_ended=time`, `battery` oder `off`.

Auf dem Kindle selbst gilt dasselbe mit `kpm launch kindle-devkit awake-on 4h`, `awake-on inf`, `awake-on until 18:00`, `awake-off` und `status`.

## Einstellungen

Die App ändert die Einstellungen selbst. Du kannst sie auch in `/mnt/us/kindle-devkit/settings.txt` bearbeiten (über USB: `kindle-devkit/settings.txt`), eine Einstellung pro Zeile:

| Einstellung | Werte | Standard |
| --- | --- | --- |
| `lang` | `auto`, `de`, `en` | `auto` (wie der Kindle) |
| `battery_min` | `off`, `10`, `15`, `20`, `30` | `15` |

Ungültige Werte gelten als Standard. Beim Deinstallieren bleibt die Datei erhalten.

## Was das Paket auf dem Kindle anlegt

| Ort | Inhalt |
| --- | --- |
| `/mnt/us/kmc/kpm/packages/kindle-devkit/` | das Paket (KPM) |
| `/mnt/us/kindle-devkit/settings.txt` | Einstellungen |
| `/mnt/us/documents/kdev-*.sh` | die Einträge in der Bibliothek |
| `/var/local/mesquite/kindle-devkit/` und ein Eintrag in `/var/local/appreg.db` | die App-Seite und ihre Anmeldung beim Kindle (wie bei jeder Kindle-Web-App) |
| `/tmp/kindle-devkit/` | Wach-Modus, Log, App-Sitzung; weg nach jedem Neustart |

Das Paket schreibt nichts ins Root-Dateisystem und nichts nach `/etc`. Beim Deinstallieren endet der Wach-Modus, und App und Bibliothekseinträge verschwinden.

## Sicherheit

Der kleine Server der App lauscht nur auf `127.0.0.1` und nur, solange die App vorne ist. Jede Sitzung hat einen zufälligen Port und ein zufälliges Token. Der Server nimmt nur `GET` an, prüft `Host`, lehnt Anfragen mit `Origin` ab (Webseiten im Kindle-Browser schicken immer einen) und kennt nur eine feste Liste von Aktionen mit geprüften Werten. Einzelheiten: [docs/appkit.md](docs/appkit.md).

## Wenn die Oberfläche hängt

Zeigt der Kindle eine App ohne Titelleiste oder keinen Startbildschirm, ist oft der Dienst für die Oberfläche (`lab126_gui`, `framework`) beendet, etwa nach einem Absturz des X-Servers. Ein Neustart des Kindle ist dann nicht nötig.

1. Prüfe den Zustand:
   ```sh
   kdev checkup
   ```
   Jede Zeile beginnt mit `ok` oder `FAIL`. Bei einem `FAIL` endet der Befehl mit Code 1.
2. Starte die Oberfläche wieder:
   ```sh
   kdev ui-restart
   ```
   Der Befehl prüft vorher und nachher. Läuft alles, tut er nichts. `--force` startet die Oberfläche trotzdem neu.

Laufende Programme wie Tailscale laufen dabei weiter.

## Grenzen

- Ein Kindle im Ruhezustand hat kein WLAN. `kdev` kann ihn nicht aufwecken. Schalte den Wach-Modus ein, solange der Kindle wach ist.
- „Bis Uhrzeit“ nutzt die Uhr des Kindle. Steht der Kindle auf einer anderen Zeitzone als dein Computer, unterscheiden sich die Uhrzeiten. Bei einer Zeitumstellung in der Nacht kann das Ende um eine Stunde abweichen.
- `kdev screenshot` braucht `python3` mit Pillow und einen Framebuffer mit 8 Bit, wie beim Paperwhite 4.
- Der Wach-Modus nutzt die Eigenschaft `preventScreenSaver` des Kindle-Dienstes `powerd`. Getestet auf einem Paperwhite 4 mit Firmware 5.18.1.

## Tests

```sh
sh tests/run.sh             # Gerätelogik, App-Server, Sitzung, Texte; auch auf dem Kindle lauffähig
sh tests/check-i18n.sh      # Sprachdateien vollständig
shellcheck host/kdev tools/build.sh
shellcheck -s sh -x package/*.sh package/app/api.sh package/appkit/*.sh package/scriptlets/*.sh tests/*.sh
```

`tests/run.sh` prüft die JavaScript-Dateien mit `node`, wenn es installiert ist.

## Lizenz

MIT, siehe [LICENSE](LICENSE).
