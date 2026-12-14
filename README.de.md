# kindle-devkit

[English](README.md)

Entwicklungshelfer für einen Kindle mit Jailbreak. Die App „Kindle Devkit“ hält den Kindle wach, damit WLAN und SSH während der Entwicklung erreichbar bleiben, und zeigt Akku, WLAN-Adresse und SSH auf einen Blick. Mit `kdev` steuerst du den Kindle vom Computer aus.

„Kindle Devkit“ ist ein inoffizieller Entwicklerhelfer, kein offizielles Entwicklungskit für Kindle oder von Amazon. Es stammt nicht von Amazon und wird von Amazon weder empfohlen noch unterstützt (siehe [Rechtliches](#rechtliches)). Es ist für Entwickler gedacht, nicht für den Alltag: Ein wacher Kindle braucht deutlich mehr Akku.

<p>
<img src="docs/images/app/main.de.png" width="260" alt="Die App Kindle Devkit: Wach-Modus aus, Akku, WLAN-Adresse, SSH und Licht, Knöpfe von 15 min bis Unendlich, Akku-Schutz">
<img src="docs/images/app/power-menu.de.png" width="260" alt="Menü Ein/Aus: Neu laden, Oberfläche neu starten, Bildschirm auffrischen, Neustart, Ausschalten">
<img src="docs/images/library/tiles.png" width="260" alt="Kacheln von Kindle Devkit und Tailscale in der Bibliothek; die runde Marke unten rechts zeigt ein App-Update (Haken: aktualisiert, Pfeil: verfügbar)">
</p>

<sub>Bildschirmfotos aus dem Emulator (Paperwhite 4, Firmware 5.18.1, ohne Netz; 10.0.2.15 ist die Adresse des Emulators). Die Bibliothek zeigt der Kindle in seiner Sprache, hier Englisch.</sub>

<p>
<img src="docs/images/app/scroll.de.gif" width="300" alt="Animation: die Seite der App von oben bis unten: Status, Wach halten, Akku-Schutz, Licht im Wach-Modus, Dimmen ohne Berührung, Nach Neustart merken, Störende Dialoge schließen, Neustart nach weißem Bildschirm, Abstürze der Anzeige aufzeichnen, Quick Actions, App-Updates, Sprache">
</p>

## Teile

| Teil | Wo | Aufgabe |
| --- | --- | --- |
| KPM-Paket `kindle-devkit` | `package/` | Wach-Modus auf dem Kindle: kein Bildschirmschoner, kein Ruhezustand |
| App „Kindle Devkit“ | Bibliothek | Status und Bedienung des Wach-Modus, Akku-Schutz, Licht, Merken nach Neustart, störende Dialoge schließen, Quick Actions, Sprache, Zurücksetzen, Ein/Aus-Menü |
| Quick Actions | Bibliothek | wählbare Einzeleinträge mit eigener Kachel: wach 1 h, 4 h, unendlich, aus, Bildschirm auffrischen, Oberfläche neu starten (Standard: keine) |
| `kdev` | `host/kdev` | Steuerung vom Computer per SSH: Wach-Modus, Status, Merken, Dialoge schließen, Quick Actions, Zurücksetzen, Ein/Aus, Screenshot, Dateien kopieren, KPM-Pakete installieren, Bibliothek neu einlesen, Logs |
| App-Baukasten | `package/appkit/` | gemeinsamer Teil für Kindle-Apps, siehe [docs/appkit.md](docs/appkit.md) |

## Die App „Kindle Devkit“

Öffne in der Bibliothek den Eintrag **Kindle Devkit** (Kachel mit Terminal-Symbol und „Devkit“ darunter).

- **Status:** Wach-Modus an oder aus mit Symbol, verbleibende Zeit und Ende („Noch 3 h 12 min · bis 19:16“) oder „Unendlich“, Akku in Prozent, ob er lädt, WLAN-Adresse, ob der SSH-Server von Jobman läuft und auf welchem Port. Nach dem Ende steht dort, warum der Modus endete: Zeit abgelaufen, Akku-Schutz oder von Hand.
- **Wach halten:** 15 min, 1 h, 4 h, 8 h, 24 h oder „Unendlich“. Der gewählte Knopf ist schwarz.
- **Eigene Dauer …:** eine Zahl in Minuten oder Stunden, von 1 Minute bis 24 Stunden. Mit - und + änderst du sie in Schritten von 5 Minuten oder 1 Stunde.
- **Bis Uhrzeit …:** Stunde und Minute (in 5-Minuten-Schritten) wählen. Es gilt die Uhrzeit des Kindle, die auch in seiner Titelleiste steht. Ist die Uhrzeit heute schon vorbei, gilt sie für morgen; der Dialog zeigt „heute“ oder „morgen“.
- **Ausschalten:** beendet den Wach-Modus, der Kindle spart wieder Energie.
- **Akku-Schutz:** Aus, 10, 15, 20 oder 30 %. Unter dieser Grenze endet jeder Wach-Modus, auch „Unendlich“, aber nur, wenn kein Ladegerät angeschlossen ist. Ist der Akku schon zu schwach, lehnt der Kindle den Wach-Modus ab. Standard: 15 %.
- **Licht im Wach-Modus:** „Wie bisher“, „Aus“ oder eine Stufe (4, 8, 12; in den Einstellungen 1 bis 24). Gilt ab dem Start des Wach-Modus; ändert sich die Einstellung während des Wach-Modus, gilt sie sofort. Endet der Wach-Modus, kommt die Helligkeit von vorher zurück. Siehe [Licht](#licht).
- **Dimmen ohne Berührung:** Aus, 1, 5 oder 15 min. Nach dieser Zeit ohne Berührung geht das Licht auf die Stufe **Dimmen auf** (Standard: aus); die nächste Berührung holt es zurück.
- **Nach Neustart merken:** Aus oder An. Bei An kommen Wach-Modus und Licht nach einem Neustart des Kindle zurück, siehe [Nach Neustart merken](#nach-neustart-merken). Standard: Aus.
- **Störende Dialoge schließen:** Aus oder An. Bei An schließt der Kindle den Dialog „Cloud ist nicht verfügbar“ selbst, sobald er erscheint, siehe [Störende Dialoge](#störende-dialoge). Die Zeile zählt, wie oft er seit dem Start geschlossen wurde. Standard: Aus.
- **Neustart nach weißem Bildschirm:** An oder Aus. Bei An startet die Oberfläche von selbst wieder, wenn die Anzeige (X) abgestürzt ist, siehe [Weißer Bildschirm](#weißer-bildschirm-ui-schutz-und-ui-wächter). Die Zeile sagt, wie oft X seit dem Start neu gestartet wurde. Standard: An.
- **Abstürze der Anzeige aufzeichnen (zur Fehlersuche):** Aus oder An, mit einer Warnung: An ändert eine Einstellung des ganzen Kindle (wohin Absturzdaten gehen), und Amazons eigene Absturzberichte können sich ändern. Nur zur Fehlersuche; danach wieder ausschalten. Standard: Aus.
- **Quick Actions:** **Wählen …** öffnet eine Liste mit Häkchen: wach 1 h, wach 4 h, wach unendlich, Wach-Modus aus, Bildschirm auffrischen, Oberfläche neu starten. Jede gewählte Aktion erscheint als eigener Eintrag in der Bibliothek und läuft mit einem Tippen, ohne App. Ihre Kachel zeigt das Symbol der Aktion groß (Auge für wach, geschlossenes Auge für aus, Kindle mit Pfeil für auffrischen, Pfeil im Kreis für Oberfläche neu starten), darunter einen kurzen Namen („1 h“, „4 h“, „always“, „off“, „Refresh“, „Restart UI“) und unten rechts klein das Devkit-Symbol. Die Zeile nennt die gewählten Aktionen. Standard: keine, nur die App.
- **App-Updates:** **Updates …** öffnet den Dialog: installierte Version, was die App weiß; mit WLAN prüft sie beim Öffnen sofort (**Prüfe** mit wandernden Punkten, dann **Die App ist aktuell.** mit der Zeit dieser Prüfung, oder warum die Prüfung nicht geklappt hat), ohne WLAN steht dort **Beim letzten Prüfen am ZEIT war die App aktuell.** und **Kein WLAN** (oder **Noch nicht geprüft.**), **Automatisches Update** (Aus, Nur prüfen, Installieren; Standard Nur prüfen), **Wie oft** (täglich, wöchentlich, monatlich; Standard wöchentlich) und **Jetzt prüfen** (während der Prüfung **Prüfe** mit drei Punkten, die nacheinander erscheinen). Die App prüft nur mit WLAN, gegen die Releases von kindle-devkit auf GitHub. Eine neuere Version erscheint oben in der App als **Update verfügbar: X** mit **Installieren** und **Was ist neu**, und als kleiner Pfeil unten rechts auf der Kachel in der Bibliothek. Das Update läuft über KPM im Hintergrund; die Kachel zeigt solange drei Punkte, die App lädt danach von selbst neu, und Wach-Modus, Einstellungen und Autostart laufen weiter wie vorher. Lässt sich die neue Version nicht installieren oder antwortet sie nicht, kommt die vorige Version von selbst zurück (Kachel mit Ausrufezeichen). Der Stand eines Updates steht als Banner ganz oben in der App (Zustands-Symbol, eine Zeile, ein Knopf), und ein Tipp auf **Installieren** zeigt unten „Update gestartet“. Braucht ein Release danach einen Neustart des Kindle oder der App, sagt die App das vor dem Installieren und fragt nach; danach steht im Banner **Bitte den Kindle neu starten, um das Update abzuschließen** mit dem Knopf **Neu starten**, und die Kachel trägt ein Warnzeichen, bis der Kindle neu gestartet wurde. „Installieren“ installiert von selbst nur, wenn keine Aktion der App läuft, der Akku mindestens 20 % hat oder das Ladegerät steckt und kein Firmware-Update läuft.
- **Sprache:** Deutsch oder Englisch, Standard wie der Kindle.
- **Über** (unten): inoffizieller Hinweis, Marken, MIT-Lizenz und Version; **Neu laden** (schwarzer Knopf: lädt diese Seite neu, ohne die App zu schließen, wenn sie hängt); Links zum Quellcode und zu dieser Anleitung auf GitHub, die sich nach einer Rückfrage im Browser des Kindle öffnen (braucht WLAN).
- **Zurücksetzen** (Knopf mit dem Pfeil im Kreis oben rechts, links vom Ein/Aus-Knopf): siehe [Zurücksetzen](#zurücksetzen).
- **Ein/Aus** (Knopf mit dem Ein/Aus-Symbol oben rechts): siehe [Ein/Aus](#einaus).

Beim Öffnen zeigt die App sofort das App-Symbol mit drei wachsenden Punkten, bis der Kindle den ersten Status liefert; erst dann erscheint die fertige Seite. „Keine Verbindung“ erscheint erst, wenn nach 10 Sekunden keine Antwort kam oder der Server später nicht mehr antwortet; dann stehen nur der Fehler und **Neu laden** da, und **Neu laden** öffnet die App erneut. Der Server der App läuft, solange die App auf dem Bildschirm ist, und startet von selbst neu, wenn er endet. Die Seite folgt beim Wischen dem Finger; ein Knopf löst erst beim Loslassen aus und nur, wenn der Finger nicht gewischt hat.

Der Wach-Modus läuft unabhängig von der App weiter, auch wenn du sie schließt. „Unendlich“ endet nur durch **Ausschalten**, den Akku-Schutz oder einen Neustart des Kindle. Ein Neustart beendet den Wach-Modus, außer **Nach Neustart merken** ist an.

### Zurücksetzen

Der Knopf mit dem Pfeil im Kreis fragt einmal nach und nennt die Folgen; die Knöpfe zum Bestätigen liegen unten, weit weg vom Knopf oben. Dann:

- endet der Wach-Modus, und das Licht geht auf die Stufe von vorher zurück,
- entsteht `settings.txt` neu aus `settings.default`; nur die Sprache bleibt,
- verschwinden der gemerkte Zustand (`state.txt`) und der Autostart-Job,
- verschwinden die Quick Actions aus der Bibliothek; die App bleibt.

Der Notschalter `NO_AUTOSTART` bleibt, wenn du ihn angelegt hast. Vom Computer: `kdev reset` (fragt „Really? [y/N]“, `-y` ohne Frage).

### Nach Neustart merken

Ist **Nach Neustart merken** an (`remember=on`), schreibt kindle-devkit bei jeder Änderung von Wach-Modus und Licht die Datei `/mnt/us/kindle-devkit/state.txt`:

```
awake=inf               # oder: until 1765400000 (Ende in Epoch-Sekunden), oder: off
awake_label=inf         # was gewählt war, für die App
light_user=15           # deine Helligkeit, wenn kindle-devkit das Licht verändert hat
```

Die Datei entsteht erst als eigene Datei und wird dann umbenannt; sie ist nie halb geschrieben. Die Dimm-Einstellungen stehen ohnehin in `settings.txt`.

Dazu legt kindle-devkit den upstart-Job `/etc/upstart/kindle-devkit.conf` an. Er läuft einmal je Start, wenn die Kindle-Oberfläche bereit ist (`framework_ready`), und startet `launch.sh boot-restore` im Hintergrund, damit er den Start nicht aufhält. `boot-restore`:

1. tut nichts, wenn die Datei `/mnt/us/kindle-devkit/NO_AUTOSTART` existiert (Notschalter, über USB anlegbar),
2. startet den Wächter für störende Dialoge, wenn `auto_dismiss_dialogs=on` oder `ui_watchdog=on` ist; entfernt den Job, wenn `remember`, `auto_dismiss_dialogs` und `ui_watchdog` inzwischen alle `off` sind, und `state.txt`, wenn `remember` `off` ist,
3. wartet höchstens 120 Sekunden, bis `powerd` antwortet,
4. setzt das Licht auf `light_user` zurück,
5. schaltet „Unendlich“ wieder ein. Ein Wach-Modus mit Ende läuft nur weiter, wenn das Ende noch in der Zukunft liegt, und endet zur selben Zeit wie vorher; er wird nie verlängert. Liegt das Ende mehr als 24 Stunden in der Zukunft (falsche Uhr), bleibt er aus. Der Akku-Schutz gilt auch hier.

Läuft der Wach-Modus wieder, setzt er das Licht des Wach-Modus (`light_awake`) wie bei jedem Start. Jeder Schritt steht im Log `/tmp/kindle-devkit/kindle-devkit.log`.

**Neustart** und **Ausschalten** im Ein/Aus-Menü beenden den Wach-Modus vorher wie bisher, lassen den gemerkten Zustand aber stehen: Nach dem Start kommt er zurück. Bei **Aus** entfernt kindle-devkit Job und `state.txt` sofort.

### Ein/Aus

Der Knopf oben rechts öffnet das Menü **Ein/Aus**:

- **Neu laden:** lädt nur diese Seite neu, ohne Rückfrage; die App bleibt offen, die Oberfläche des Kindle läuft weiter. Hilft, wenn die Seite hängt oder „Keine Verbindung zur App“ zeigt.
- **Oberfläche neu starten:** startet die Kindle-Oberfläche (`lab126_gui`) neu, wie `kdev ui-restart --force`. Alle Apps schließen sich; Wach-Modus, WLAN, SSH und Tailscale laufen weiter. Der Startbildschirm braucht etwa zwei Minuten, bis dahin bleibt das alte Bild stehen. Zum Neuladen der Seite nicht nötig: dafür gibt es **Neu laden**. Am 2026-12-13 brach der X-Server eines Paperwhite 4, der 6 Stunden lief, bei diesem Neustart ab (beschädigter Speicher, entdeckt beim Schließen eines Programms; den Schaden hatte 1½ Stunden vorher ein Dialog-Tipp von kindle-devkit 0.7.0 angerichtet, siehe [Künstliche Tipps](#künstliche-tipps-und-der-x-server)); der UI-Wächter holte die Oberfläche zurück. Seitdem überwacht kindle-devkit den Neustart: Startet X dabei neu, startet es die Oberfläche sofort selbst und schreibt ein Absturzprotokoll.
- **Bildschirm auffrischen:** ein volles Auffrischen des E-Ink-Bildschirms (einmal schwarz blinken) mit FBInk von KMC (`/var/local/kmc/bin/fbink -f -s`), sonst mit `eips`. Es entfernt Reste alter Bilder; der Inhalt bleibt.
- **Neustart:** startet den Kindle neu.
- **Ausschalten:** schaltet den Kindle ganz aus. Zum Einschalten den Ein-/Aus-Knopf drücken.
- **Abbrechen.**

**Oberfläche neu starten**, **Neustart** und **Ausschalten** fragen noch einmal nach und nennen die Folgen. Der Knopf zum Bestätigen liegt unter allen Zeilen des Menüs, nie dort, wo du gerade getippt hast. Vor Neustart und Ausschalten beendet kindle-devkit den Wach-Modus wie **Ausschalten** des Wach-Modus und stellt das Licht auf die Stufe von vorher zurück. Die Aktion beginnt 3 Sekunden nach der Antwort an die App (Bildschirm auffrischen: 1 Sekunde).

Danach sind SSH und WLAN weg. Jobman startet seinen SSH-Server nicht von selbst: Nach jedem Start musst du SSH in Jobman auf dem Kindle wieder einschalten. Der Systemdienst `sshd` des Kindle startet keinen SSH-Server, weil sein Programm `/usr/local/sbin/dropbear` fehlt.

So macht es der Kindle (Paperwhite 4, Firmware 5.18.1):

| Aktion | Befehl |
| --- | --- |
| Oberfläche | `initctl restart lab126_gui`, oder `start`, wenn sie nicht läuft |
| Auffrischen | `fbink -q -f -s` (FBInk von KMC oder libkh); ohne FBInk `eips -s w=…,h=… -f` |
| Neustart | die powerd-Eigenschaft `deviceRestart` (so startet das Update-Programm des Kindle neu, `ota-update.conf`); hat nach 30 Sekunden kein Herunterfahren begonnen, `reboot` |
| Ausschalten | `poweroff` ohne `-f`: upstart führt `shutdown -h -P now` aus |

Mit **Nach Neustart merken** nennt die Rückfrage zusätzlich, dass Wach-Modus und Licht nach dem Start zurückkommen.

Neustart und Ausschalten laufen damit über den upstart-Job `shutdown` des Kindle: Er zeigt das Bild zum Herunterfahren, beendet die Dienste, schreibt die Dateisysteme fertig und endet mit `reboot -f` oder `poweroff -f` (wie beim Abschalten mit leerem Akku).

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

Ein Update mit `kdev install-devkit` unterbricht einen laufenden Wach-Modus nicht. Der Autostart-Job und `state.txt` bleiben bei einem Update erhalten.

Quick Actions beim Update von 0.4.0: Bis 0.4.0 standen immer **Dev: keep awake on (4 h)** und **Dev: keep awake off** in der Bibliothek. Ein Update von 0.4.0 behält genau diese beiden (`quick_actions=awake-4h,awake-off`; der Eintrag heißt jetzt **Dev: keep awake 4 h**). Eine neue Installation legt nur die App an.

### Störende Dialoge

Ein Kindle ohne Amazon-Konto (nicht angemeldet) zeigt bei jedem Öffnen der Bibliothek den Dialog „Cloud ist nicht verfügbar – Du musst deinen Kindle anmelden, um Inhalte aus der Cloud anzuzeigen oder herunterzuladen“ mit **Abbrechen** und **Anmelden**. Er bleibt auch über dem Startbildschirm stehen, bis jemand **Abbrechen** tippt; Screenshots und Tests hängen dann an ihm.

So entsteht er: Die Bibliotheks-App des Kindle (`KPPMainApp`, React Native) zeigt ihn als eigenes X-Fenster („Modal Window“, 864 × 371 Pixel). Kein Log-Eintrag und kein lipc-Ereignis nennt ihn. Unterdrücken ließe er sich nur durch Anmelden des Kindle oder durch eine Änderung an der Firmware-App; das tut kindle-devkit nicht. Es schließt ihn stattdessen, einmal auf Anfrage oder mit einem Wächter:

- **Agenten und Skripte: `kdev dismiss` verwenden**, wenn ein Screenshot einen störenden Dialog über der Seite zeigt, und den Wächter aus lassen. Es schließt die bekannten Dialoge einmal, mit denselben Sicherheitsregeln wie der Wächter (unten), aber ohne seine Grenze pro Stunde: nur während die Oberfläche läuft, nur wenn Dialog und alle sichtbaren Fenster bei zwei Blicken im Abstand von 2 Sekunden gleich sind, nicht während ein Finger den Bildschirm berührt, und nur wenn die Fensterliste direkt vor dem Tipp noch dieselbe ist. Sonst tippt es nichts und gibt `wait changing`, `wait finger` oder `wait ui` aus (Exit-Code 4); dann ein paar Sekunden später noch einmal fragen. `kdev update-test` macht es so.
- **Störende Dialoge schließen** (`auto_dismiss_dialogs`, **Standard `off`**) ist nur für unbeaufsichtigte Testaufbauten gedacht. Die X-Abstürze nach automatischem Schließen bis 0.7.0 kamen vom Tipp selbst und sind in 0.7.1 behoben (siehe [Künstliche Tipps](#künstliche-tipps-und-der-x-server)); der Standard bleibt `off`.
- Mit `on` startet es einen Wächter. Er sieht alle 5 Sekunden in der Fensterliste nach (`xwininfo`). Nur wenn ein modales Fenster der Bibliotheks-App genau an dieser Stelle und in dieser Größe steht und die Pixel seines Titels und Textes genau denen von „Cloud ist nicht verfügbar“ (Deutsch) oder „Cloud Not Available“ (Englisch) gleichen, tippt er auf **Abbrechen**: Er schreibt einen Fingertipp auf das Touch-Gerät, wie ihn der Finger erzeugt. Ist der Dialog danach noch da, tippt er einmal nach und wartet sonst eine Minute. Jedes Schließen steht im Log `/tmp/kindle-devkit/kindle-devkit.log`.
- Er tippt nur, wenn der Bildschirm ruhig ist: Die Oberfläche läuft, kein Herunterfahren hat begonnen, und bei zwei Blicken im Abstand von 2 Sekunden sind der Dialog, alle sichtbaren Fenster und die App im Vordergrund gleich (öffnet oder schließt sich eine App, ändert sich die Fensterliste). Direkt vor dem Tipp liest er die Fensterliste noch einmal. Er tippt nicht, solange ein Finger den Bildschirm berührt (der Touchscreen meldete in der letzten Sekunde Interrupts), und nie, wenn X nicht antwortet. Höchstens ein Tipp alle 20 Sekunden und 10 pro Stunde. Nach dem Tipp prüft er nur die Pixel und fragt X nicht, während der Dialog schließt. Jede Entscheidung steht mit den sichtbaren Fenstern im Log, zum Beispiel `dialog seen: cloud-not-available-de; app com.lab126.KPPMainApp; windows: …`, `dialog …: not tapped, the screen changed` oder `dialog …: tap at 541,786 (x.restarts 0, Xorg 3178)`.
- Damit der Wächter auch nach einem Neustart läuft, legt **An** denselben Autostart-Job an wie **Nach Neustart merken**. Ein Update lässt die Einstellung, wie sie ist.
- `kdev dismiss` schließt auch „Softwarefehler“ (die Meldung, dass eine App nicht starten konnte); diesen schließt der Wächter nicht, weil er einen Absturz melden kann. Andere Dialoge bleiben, `kdev dismiss` nennt nur ihr Fenster (`unknown …`). `kpm launch kindle-devkit dismiss app-error` schließt nur „Softwarefehler“; der Baukasten anderer Pakete (kindle-tailscale) nutzt das, wenn seine App nicht startete.

Ein Dialog, den kindle-devkit nicht genau so kennt (andere Sprache, andere Firmware, anderer Text), wird nie angetippt.

#### Künstliche Tipps und der X-Server

Ein Tipp wird als Multitouch-Protokoll B in das Gerät des Touchscreens geschrieben: Slot 0, eine Tracking-ID, x, y; 100 ms später derselbe Slot mit der Tracking-ID -1 (Finger hoch). Amazons Eingabetreiber für X (`multitouch.so`) speichert Startpunkt und Startzeit jedes Fingers in Feldern mit 16 Einträgen, die er mit der Tracking-ID adressiert, **ohne Bereichsprüfung**. kindle-devkit 0.7.0 und älter schickte die ID `Sekunden % 30000 + 1`; jeder Tipp schrieb sein x, y und seine Zeit bis zu 240 kB hinter die Daten des Treibers in den Speicher des X-Servers, und X stürzte später ab (Sekunden bis Stunden), sobald es das Getroffene benutzte. Alle drei Absturz-Cores eines Paperwhite 4 (2026-12-13 21:03, 2026-12-14 12:04 und 13:38) enthalten die Tipp-Position 541,786 genau dort, wohin die ID eines Tipps zeigt; der Emulator mit demselben `Xorg` und `multitouch.so` zeigt dasselbe. Seit 0.7.1 nutzt jeder Tipp die Tracking-ID 9 (`TOUCH_TAP_ID` in `package/dialogs.sh`): innerhalb von 0–15 und weit weg von den IDs 0 und 1, die der Touchscreen echten Fingern gibt; eine ID außerhalb von 0–15 wird abgelehnt. **Nach dem Update von 0.7.0 den Kindle einmal neu starten**: Schäden früherer Tipps, die X noch nicht bemerkt hat, bleiben im laufenden X-Server. Alles andere, was Touch-Ereignisse schreibt (eigene Skripte, andere Werkzeuge), muss die Tracking-ID ebenfalls in 0–15 halten.

### Weißer Bildschirm: UI-Schutz und UI-Wächter

Am 13. Dezember 2026 zeigte ein Paperwhite 4 (Firmware 5.18.1) nur noch einen weißen Bildschirm. Der X-Server des Kindle war abgestürzt (`Segmentation fault` in `/var/log/Xorg.0.log.old`). X startet der Kindle selbst neu (upstart-Job `x_monitor`), seine Oberfläche (`lab126_gui` und `framework`) aber nicht: Die startet nur beim Hochfahren. Dasselbe geschah am 9. und 11. Dezember, als sich eine App schloss und als KOReader startete. Am 13. kam der Absturz 3 Sekunden, nachdem der Dialog-Wächter **Abbrechen** getippt hatte, am 14. Dezember wieder Sekunden nach einem automatischen Schließen. Die Ursache war die Tracking-ID des Tipps, behoben in 0.7.1 (siehe [Künstliche Tipps](#künstliche-tipps-und-der-x-server)); ob die Abstürze vom 9. und 11. Dezember dieselbe Ursache hatten, ist offen. Der Wächter tippt nur bei ruhigem Bildschirm (siehe oben) und bleibt standardmäßig aus, nur für unbeaufsichtigte Testaufbauten gedacht.

- **UI-Schutz** (immer an, solange der Wach-Modus, der Dialog-Wächter oder der UI-Wächter läuft). Einen Absturz von X erkennt er am Zähler der Firmware `/var/run/upstart/x.restarts`: Ist er gewachsen, seit die Oberfläche zuletzt lief, läuft X wieder und ist `lab126_gui` gestoppt, wartet er 15 Sekunden und schreibt dann `/mnt/us/kindle-devkit/crash-DATUM-ZEIT.log`. Jeder andere Stopp von `lab126_gui` oder `framework`, der 45 Sekunden dauert, nachdem sie liefen, wird auch protokolliert (vielleicht hat jemand die Oberfläche absichtlich angehalten, daher nur protokolliert). Das Protokoll enthält den Grund, `x_restarts`, den Zustand der Jobs, das Ende von `Xorg.0.log.old` (der abgestürzte X-Server), die X- und upstart-Zeilen und die letzten 50 Zeilen von `/var/log/messages`, das Ende des kindle-devkit-Logs, den Speicher und die Namen der neuesten Absturzberichte und rotierten Systemlogs des Kindle. Die neuesten 10 Protokolle bleiben, im USB-Speicher. `kdev status` zeigt das neueste als `ui_crash_last` und `x_restarts=N`, wenn X seit dem Start des Kindle neu gestartet wurde.
- **UI-Wächter** (Einstellung `ui_watchdog`, Standard `on`; App-Zeile **Neustart nach weißem Bildschirm**): Nach einem Absturz von X startet der Schutz die Oberfläche wieder (`initctl start lab126_gui`), wie **Oberfläche neu starten** im Ein/Aus-Menü. Höchstens 3-mal pro Stunde; nicht, solange KOReader läuft (der die Oberfläche selbst anhalten kann), nicht beim Herunterfahren oder einem Firmware-Update, nicht, wenn X nicht läuft, und nicht, wenn `/mnt/us/DONT_START_FRAMEWORK` existiert. Der Wächter läuft im Prozess des Dialog-Wächters; weil er standardmäßig an ist, gibt es standardmäßig den Autostart-Job, er läuft also auch nach einem Neustart. Umschalten mit `kpm launch kindle-devkit ui-watchdog on|off|status`. Im Emulator geprüft: X mit SIGSEGV beendet, der Startbildschirm kam von selbst zurück.
- **Abstürze der Anzeige aufzeichnen** (Einstellung `crash_capture`, Standard `off`; `kdev crash capture on|off`): nur zur Fehlersuche. X stürzt ohne Backtrace und mit einer Core-Größe von 0 ab, nichts zeigt also, wo es abstürzte. Mit `on` sichert kindle-devkit die Kernel-Einstellung `/proc/sys/kernel/core_pattern` (nach `/mnt/us/kindle-devkit/core_pattern.saved`) und setzt eine Pipe zu seinem Handler `corecatch.sh`. Der Kernel gibt dann jeden Core an den Handler, auch bei Grenze 0. Der Handler behält nur Cores von X (gzip, höchstens 16 MB, die neuesten 3, in `/mnt/us/kindle-devkit/cores/`) und gibt jeden anderen Core weiter wie vorher (an den vorherigen Pipe-Handler, oder als Datei mit der Größengrenze des Programms; Grenze 0: kein Core, wie vorher). **Das ändert eine Einstellung des ganzen Kindle**; Amazons eigene Absturzberichte können sich ändern, solange es an ist. `off`, **Zurücksetzen**, Deinstallieren und jedes Update schreiben die gesicherte Einstellung Byte für Byte zurück. Der Kernel vergisst die Einstellung bei einem Neustart; solange `on`, setzt der Autostart-Job sie wieder. `kdev crash pull` kopiert die Cores auf den Computer und zeigt, wo X stehen blieb (`sigframe.py`: Programmzähler, Link-Register, Fehleradresse, mit Bibliothek und Offset). Schalte es aus, wenn du fertig bist.

## Benutzen vom Computer

```sh
kdev awake on 6h            # 6 Stunden wach (höchstens 24 h)
kdev awake on inf           # wach bis "awake off", Akku-Schutz oder Neustart
kdev awake on until 18:00   # wach bis 18:00 Uhr Kindle-Zeit, sonst morgen
kdev status                 # Wach-Modus, Akku, Akku-Schutz, SSH, Adresse
kdev app                    # die App auf dem Kindle öffnen
kdev app reload kindle-tailscale  # offene Seite einer Kit-App neu laden
kdev screenshot             # Bildschirm als PNG
kdev wait                   # warten, bis der Kindle antwortet
kdev awake off              # wieder Energie sparen
kdev light 5                # Licht auf Stufe 5 (0 bis 24, oder off)
kdev light restore          # Licht wie vor der Änderung durch kindle-devkit
kdev light status           # Licht, gemerkte Stufe, Dimm-Einstellungen
kdev power refresh         # Bildschirm einmal voll auffrischen
kdev power ui              # Oberfläche neu starten (fragt, wenn sie läuft)
kdev power reboot          # Kindle neu starten (fragt „Really? [y/N]“)
kdev power poweroff -y     # Kindle ausschalten, ohne zu fragen
kdev remember on            # Wach-Modus und Licht nach einem Neustart zurückholen
kdev remember               # Einstellung, Job und gemerkter Zustand
kdev quick awake-4h,awake-off  # diese Quick Actions in die Bibliothek (off, on oder Liste)
kdev dismiss                # bekannte störende Dialoge einmal schließen (Agenten: das hier)
kdev crash capture on       # Abstürze von X aufzeichnen (Fehlersuche; ändert core_pattern)
kdev crash pull             # Cores von X hierher kopieren, zeigen, wo X stehen blieb
kdev dialogs on             # „Cloud ist nicht verfügbar“ immer selbst schließen (nur unbeaufsichtigte Tests)
kdev reset                  # alles auf Anfang, Sprache bleibt (fragt „Really? [y/N]“)
kdev update-test kindle-tailscale  # ein App-Update auf diesem Kindle testen und zurück (siehe unten)
kdev help                   # alle Befehle
```

`kdev status` gibt eine Zeile `name=wert` pro Angabe aus, zum Beispiel `awake=on`, `awake_mode=timed` oder `infinite`, `awake_left_min=95` oder `inf`, `awake_until=18:00`, `battery=58`, `charging=false`, `battery_guard=15`, `ssh=on`, `ssh_port=22`, `wifi_address=192.0.2.17`. Nach dem Ende eines Wach-Modus steht dort `awake_ended=time`, `battery` oder `off`. Zum Licht: `light=15`, `light_max=24`, `light_user=15` (die gemerkte Stufe, nur wenn kindle-devkit das Licht verändert hat), `light_dimmed=true` oder `false`, `light_awake`, `light_dim_after`, `light_dim` und `touch_detect=true` (der Kindle meldet Berührungen). Am Ende: `remember=on` oder `off`, `autostart=on` oder `off` (der Job existiert), `no_autostart=true` (nur, wenn der Notschalter existiert) und `quick_actions=awake-4h,awake-off` (die Einträge in der Bibliothek), dann `auto_dismiss_dialogs=on` oder `off`, `dialog_watcher=on` oder `off` (der Wächter läuft), `dialogs_dismissed=2` (seit dem Start geschlossen) und `dialog_last=11:02 cloud-not-available-de`, dann `ui_watchdog=on` oder `off`, `x_restarts=1` (nur nach einem Absturz von X), `ui_crash_last=/mnt/us/kindle-devkit/crash-20261213-151045.log` (nur, wenn es eins gibt) und zuletzt `crash_capture=on` oder `off`, `core_pattern=ours` oder `system` und `cores=0`.

Auf dem Kindle selbst gilt dasselbe mit `kpm launch kindle-devkit awake-on 4h`, `awake-on inf`, `awake-on until 18:00`, `awake-off`, `light 5`, `light restore`, `light status`, `power ui`, `power refresh`, `power reboot`, `power poweroff`, `remember on`, `remember off`, `remember status`, `quick LIST`, `dismiss`, `dialogs on`, `dialogs off`, `dialogs status`, `ui-watchdog on`, `ui-watchdog off`, `ui-watchdog status`, `reset` und `status`.

### Ein App-Update auf dem Kindle testen

`kdev update-test APP [SCHRITT]` führt das Selbst-Update einer Baukasten-App (App-Baukasten 3; `kindle-tailscale`, `kindle-devkit` oder eine andere) auf dem verbundenen Kindle aus und stellt danach alles wieder her. Die Testversion ist der echte Build der installierten Version aus `dist/repo/` des Checkouts der App (`--repo ORDNER`; Standard: der Ordner neben kindle-devkit), nur mit höherer Versionsnummer und einem Text für „Was ist neu“; sie wird nie veröffentlicht.

| Schritt | Was er tut und prüft |
| --- | --- |
| `setup` | Prüft, dass die installierten Dateien der echte Build sind, baut die Testversion (Patch + 1, oder `--to X.Y.Z`), sichert Einstellungen, Update-Zustand, Bibliothekseintrag, KPM-Quellen, Autostart-Job, `core_pattern` und (kindle-tailscale) tailscaled mit einem Hash seiner Anmeldung, kopiert die Test-Quelle nach `/mnt/us/update-test/APP` und setzt `update_url` darauf. |
| `check` | Öffnet die App und fragt ihren App-Server `update-check`, wie **Jetzt prüfen**. Zustand `available` mit der Testversion, „Was ist neu“, die `# Icon:`-Zeile des Bibliothekseintrags ist das Abzeichen; Bildschirmfotos der Seite und der Bibliothek. |
| `install` | `update-install`, wie **Jetzt installieren**; verfolgt `running` bis `updated`, die neue Version, das Update-Protokoll, noch einmal die Gesundheitsprüfung des Baukastens, die Kachel `updated`. Eine Schleife auf dem Kindle misst alle 2 s: Zustand, Kachel, Version; kindle-tailscale: PID von tailscaled, `BackendState`, `tailscale0`, eine Seite über seinen Proxy; kindle-devkit: Wach-Modus und seine Wächter. |
| `downgrade` | **OK** auf dem Hinweis, dann der Rückweg des Updaters: Eine lebende `update.pid` lässt `uninstall.sh` alles behalten, `kpm -y uninstall APP`, `kpm -y install file://SICHERUNG` (die Sicherung, die das Update anlegte, wenn sie die Dateien des echten Builds hat), die Gesundheitsprüfung. Dieselben Messungen. |
| `restore` | `update_url`, Update-Zustand und KPM-Quellen wie gesichert, `/mnt/us/update-test` entfernt; prüft die installierten Dateien Byte für Byte gegen den echten Build, Einstellungen und Bibliothekseintrag gegen die gesicherten, und `kdev checkup`. |
| `all` | Die fünf Schritte (Standard); `restore` auch nach einem Fehler. Eine Zusammenfassung, Exit-Code 0 nur, wenn alle bestanden. |

Jeder Schritt wartet, bis die Oberfläche läuft, und schreibt Zeilen `ok`, `FAIL` und `info` mit Zeiten; stürzt X während eines Schritts ab (der Zähler `x.restarts` der Firmware wuchs), ist das ein `FAIL`, weil die Oberfläche unter dem Test neu startete. Die Dateien (Plan, Sicherung, die Messungen jedes Laufs) liegen in `~/.local/state/kindle-devkit/update-test/APP`, Bildschirmfotos dort in `shots/` oder in `--shots ORDNER`. Mit `KDEV_LOCK=ORDNER` nimmt jeder Schritt ein Sperrverzeichnis, das er mit anderen Werkzeugen teilt (versucht es alle 30 s, `KDEV_LOCK_WAIT` Sekunden lang, Standard 1200). Tailscale bleibt angemeldet; der Kindle startet nicht neu.

## Einstellungen

Die App ändert die Einstellungen selbst. Du kannst sie auch in `/mnt/us/kindle-devkit/settings.txt` bearbeiten (über USB: `kindle-devkit/settings.txt`), eine Einstellung pro Zeile:

| Einstellung | Werte | Standard |
| --- | --- | --- |
| `lang` | `auto`, `de`, `en` | `auto` (wie der Kindle) |
| `battery_min` | `off`, `10`, `15`, `20`, `30` | `15` |
| `light_awake` | `keep` (wie bisher), `off`, `1` bis `24` | `keep` |
| `light_dim_after` | `off`, `1`, `5`, `15` (Minuten) | `off` |
| `light_dim` | `0` (aus) bis `24` | `0` |
| `remember` | `off`, `on` (Wach-Modus und Licht nach Neustart zurück) | `off` |
| `quick_actions` | `off`, `on` (alle) oder eine Liste mit Kommas aus `awake-1h`, `awake-4h`, `awake-inf`, `awake-off`, `refresh`, `ui-restart` | `off` |
| `auto_dismiss_dialogs` | `off`, `on` („Cloud ist nicht verfügbar“ selbst schließen; nur unbeaufsichtigte Testaufbauten) | `off` |
| `ui_watchdog` | `off`, `on` (Oberfläche nach einem Absturz von X neu starten, siehe [UI-Schutz](#weißer-bildschirm-ui-schutz-und-ui-wächter)) | `on` |
| `crash_capture` | `off`, `on` (Cores von X behalten; ändert die Kernel-Einstellung `core_pattern`, siehe [UI-Schutz](#weißer-bildschirm-ui-schutz-und-ui-wächter)) | `off` |
| `update_auto` | `off`, `check`, `install` (App-Updates im Hintergrund) | `check` |
| `update_check` | `daily`, `weekly`, `monthly` | `weekly` |
| `update_url` | leer (die Releases auf GitHub) oder eine `manifest.v2.json` eines anderen KPM-Repositorys (`https://` oder `file:///`) | leer |

Ungültige Werte gelten als Standard. Beim Deinstallieren bleibt die Datei erhalten. `remember` und `quick_actions` ändern Job und Bibliothek, wenn du sie in der App, mit `kdev` oder `kpm launch kindle-devkit remember|quick` änderst; von Hand in der Datei geändert gelten sie ab der nächsten Installation (`remember=off` auch beim nächsten Start).

## Was das Paket auf dem Kindle anlegt

| Ort | Inhalt |
| --- | --- |
| `/mnt/us/kmc/kpm/packages/kindle-devkit/` | das Paket (KPM) |
| `/mnt/us/kindle-devkit/settings.txt` | Einstellungen |
| `/mnt/us/kindle-devkit/state.txt` | gemerkter Zustand, nur bei `remember=on` |
| `/mnt/us/kindle-devkit/crash-*.log` | Absturzprotokolle des UI-Schutzes, die neuesten 10 |
| `/mnt/us/kindle-devkit/cores/`, `core_pattern.saved` | Cores von X und die gesicherte Kernel-Einstellung, nur bei `crash_capture=on` |
| `/etc/upstart/kindle-devkit.conf` | Autostart-Job für `boot-restore`, solange `remember`, `auto_dismiss_dialogs`, `ui_watchdog` (Standard) oder `crash_capture` `on` ist |
| `/mnt/us/documents/kdev-*.sh` | die Einträge in der Bibliothek: `kdev-app.sh` und die gewählten Quick Actions |
| `/var/local/mesquite/kindle-devkit/` und ein Eintrag in `/var/local/appreg.db` | die App-Seite und ihre Anmeldung beim Kindle (wie bei jeder Kindle-Web-App) |
| `/tmp/kindle-devkit/` | Wach-Modus, gemerkte Lichtstufe, Log, App-Sitzung; weg nach jedem Neustart |

Ins Root-Dateisystem und nach `/etc` schreibt das Paket nur eine Datei, solange `remember`, `auto_dismiss_dialogs`, `ui_watchdog` (standardmäßig an) oder `crash_capture` `on` ist: den Job `/etc/upstart/kindle-devkit.conf`. Dafür macht es das Root-Dateisystem kurz beschreibbar (`mntroot rw`) und gleich wieder schreibgeschützt (wo Amazons `mntroot ro` es beschreibbar lässt, wie bei Firmware 5.14 und älter, hängt das Paket es selbst schreibgeschützt ein und schreibt das ins Log), liest den Job zurück und entfernt ihn wieder, wenn er nicht stimmt. Sind alle aus, entfernt kindle-devkit den Job; ebenso **Zurücksetzen** und das Deinstallieren; ein Update behält ihn. Notschalter: die Datei `/mnt/us/kindle-devkit/NO_AUTOSTART` (über USB anlegbar); dann tut der Job nichts. Beim Deinstallieren endet der Wach-Modus, das Licht kommt auf die Stufe von vorher zurück, und App, Bibliothekseinträge, Job und `state.txt` verschwinden.

## Licht

Ein wacher Kindle lässt das Licht an, solange er wach ist. Um es zu schonen, kann der Wach-Modus das Licht ausschalten, auf eine Stufe setzen oder nach einigen Minuten ohne Berührung dimmen.

- Das Licht ist die Eigenschaft `flIntensity` des Kindle-Dienstes `powerd`: 0 (aus) bis `flMaxIntensity` (24 beim Paperwhite 4). Darunter liegt `/sys/class/backlight/bl/brightness` (0 bis 2047).
- Bevor kindle-devkit das Licht zum ersten Mal ändert, merkt es sich die Stufe in `/tmp/kindle-devkit/light.user`. Bei **Ausschalten**, am Ende der Zeit, beim Akku-Schutz und beim Deinstallieren kommt diese Stufe zurück.
- Stellst du das Licht während des Wach-Modus selbst im Kindle-Menü ein, gilt deine Stufe: Sie bleibt auch am Ende.
- Berührungen erkennt kindle-devkit am Zähler des Touchscreen-Controllers in `/proc/interrupts` (beim Paperwhite 4 `gt9xx-ts`). Der Zähler steigt nur bei Berührungen. Ist das Licht gedimmt, liest der Wächter ihn jede Sekunde, sonst alle 10 Sekunden; das kostet kaum Rechenzeit. Die Eingabegeräte selbst hält die Kindle-Oberfläche fest, daher dieser Weg.
- Findet kindle-devkit keinen solchen Zähler (`touch_detect=false`), ist das Dimmen ein einfacher Zeitgeber ab dem Start des Wach-Modus. Dann holt das Öffnen der App das Licht zurück, ebenso `kdev light restore` oder **Ausschalten**.

## Sicherheit

Der kleine Server der App lauscht nur auf `127.0.0.1` und nur, solange die App vorne ist. Jede Sitzung hat einen zufälligen Port und ein zufälliges Token. Der Server nimmt nur `GET` an, prüft `Host`, lehnt Anfragen mit `Origin` ab (Webseiten im Kindle-Browser schicken immer einen) und kennt nur eine feste Liste von Aktionen mit geprüften Werten. Einzelheiten: [docs/appkit.md](docs/appkit.md).

## Wenn die Oberfläche hängt

Zeigt der Kindle eine App ohne Titelleiste oder keinen Startbildschirm, ist oft der Dienst für die Oberfläche (`lab126_gui`, `framework`) beendet, etwa nach einem Absturz des X-Servers. Ein Neustart des Kindle ist dann nicht nötig.

1. Prüfe den Zustand:
   ```sh
   kdev checkup
   ```
   Jede Zeile beginnt mit `ok` oder `FAIL`. Bei einem `FAIL` endet der Befehl mit Code 1. `x_restarts_since_boot` ist eine `warn`-Zeile, wenn X seit dem Start abstürzte (nur `FAIL`-Zeilen, eine stehende Oberfläche, ergeben Code 1); `xorg_crash_lines` zählt Absturzzeilen in `Xorg.0.log` und `Xorg.0.log.old`, `crash_reports_in_documents` die Absturzberichte des Kindle, `devkit_crash_logs` die Protokolle des UI-Schutzes. Solange die Oberfläche steht, zeigt er auch das Ende von `Xorg.0.log.old` und das neueste rotierte Systemlog in `/var/local/log/`.
2. Starte die Oberfläche wieder:
   ```sh
   kdev ui-restart
   ```
   Der Befehl prüft vorher und nachher. Läuft alles, tut er nichts. `--force` startet die Oberfläche trotzdem neu. Bevor er die Oberfläche startet, kopiert er die Spuren nach `kdev-evidence-<zeit>.txt` im aktuellen Ordner (Ende von `Xorg.0.log.old`, `x.restarts`, die letzten 300 Zeilen von `/var/log/messages`, Speicher, das devkit-Log): Sie sind weg, sobald das Log rotiert. `kdev power ui` macht dasselbe über das Paket und fragt, bevor es eine laufende Oberfläche neu startet.

Laufende Programme wie Tailscale laufen dabei weiter.

## Grenzen

- Ein Kindle im Ruhezustand hat kein WLAN. `kdev` kann ihn nicht aufwecken. Schalte den Wach-Modus ein, solange der Kindle wach ist.
- „Bis Uhrzeit“ nutzt die Uhr des Kindle. Steht der Kindle auf einer anderen Zeitzone als dein Computer, unterscheiden sich die Uhrzeiten. Bei einer Zeitumstellung in der Nacht kann das Ende um eine Stunde abweichen.
- `kdev screenshot` braucht `python3` mit Pillow und einen Framebuffer mit 8 Bit, wie beim Paperwhite 4.
- Der Wach-Modus nutzt die Eigenschaft `preventScreenSaver` des Kindle-Dienstes `powerd`. Getestet auf einem Paperwhite 4 mit Firmware 5.18.1.
- Die Berührung, die gedimmtes Licht zurückholt, wirkt auch auf dem Bildschirm, zum Beispiel auf einen Knopf der App.
- **Neustart** und **Ausschalten** sind am Code des Kindle (upstart, powerd) und mit Stand-ins in den Tests geprüft, aber nicht auf dem Gerät ausgelöst worden. **Oberfläche neu starten** und **Bildschirm auffrischen** sind auf einem Paperwhite 4 geprüft.
- `boot-restore` ist auf einem Paperwhite 4 ohne echten Neustart geprüft: Wächter beendet, Zustand in `/tmp` gelöscht, dann `launch.sh boot-restore`. Dass upstart den Job beim Start ausführt, ist mit dem Kit-Test des Job-Skripts geprüft.
- Das Schließen von Dialogen kennt nur den Paperwhite 4 mit Firmware 5.18.1 in Deutsch und Englisch; Fenster und Pixel stammen aus dem Emulator mit der Original-Firmware; der deutsche Dialog „Cloud ist nicht verfügbar“ ist auf einem Paperwhite 4 erkannt und geschlossen worden. Auf anderen Modellen, Firmwares oder Sprachen erkennt es die Dialoge nicht und tippt nichts an.
- Die Erkennung von Berührungen ist nur auf dem Paperwhite 4 geprüft. Andere Kindle-Modelle haben andere Touch-Controller; ihre Namen sind geraten (`cyttsp`, `zforce`, `elan`, `goodix`).

## Tests

```sh
sh tests/run.sh             # Gerätelogik, App-Server, Sitzung, Texte; auch auf dem Kindle lauffähig
sh tests/check-i18n.sh      # Sprachdateien vollständig
node tests/kit-web.js package/appkit/web/appkit.js package/app/waf/app.js package/app/waf/index.html   # Touch und Ladebildschirm des Baukastens, Knöpfe der App
sh tools/icons.sh           # alle Kacheln und app.png neu aus tools/icons/ (braucht Pillow und rsvg-convert)
shellcheck host/kdev host/update-test.sh tools/build.sh tools/icons.sh
shellcheck -s sh -x package/*.sh package/app/api.sh package/appkit/*.sh package/scriptlets/*.sh tests/*.sh
```

`tests/run.sh` prüft die JavaScript-Dateien mit `node`, wenn es installiert ist, und ruft dann auch `tests/kit-web.js` auf. Jeder Testblock, der nicht laufen kann, schreibt `skip - GRUPPE: needs WERKZEUG`; die letzte Zeile zählt sie („693 passed, 0 failed, 0 skipped“).

### Alle Prüfungen in einem Lauf

```sh
sh tools/dev-check.sh            # welche Werkzeuge da sind, welche Tests ohne die anderen entfallen
sh tools/check-all.sh --fast     # statische Prüfungen: shellcheck, ruff, actionlint, Texte, gemeinsame Dateien, etwa 15 s
sh tools/check-all.sh            # --full: auch tests/run.sh mit busybox 1.28.3 und 1.34.1, etwa 6 min
sh tools/check-all.sh --strict   # ein übersprungener Test zählt als Fehler (CI)
```

`tools/dev-requirements.tsv` nennt jedes Werkzeug mit der niedrigsten Version, der Version im Entwicklungs-Container, was ohne es übersprungen wird, und den Paketen für Arch und Debian. `tools/dev-check.sh` endet mit 1, wenn ein Pflicht-Werkzeug fehlt. `tools/check-all.sh` endet mit jedem Schritt, seiner Zeit und dem Grund jedes Überspringens; `--emu` nimmt `tests/emulator/run.sh` dazu (nicht in der CI: zu schwer; der nächtliche Timer aus `tests/emulator/ci/` führt es aus).

Kindles mit Firmware 5.11 bis 5.15 haben busybox 1.28.3, Firmware 5.16 bis 5.19 hat 1.34.1 (im Emulator gelesen). `--full` führt `tests/run.sh` mit jeder davon als `BUSYBOX` aus; `sh tools/dev/build-busybox.sh 1.28.3 ~/.local/opt/busybox-1.28.3` baut eine (statisch, von busybox.net, per SHA-256 geprüft). Manche Tests brauchen außerdem den kindle-tailscale-Checkout daneben (oder `KTS_REPO`) und einen anderen Benutzer als root.

Die Symbol-Tests vergleichen PNG-Dateien Byte für Byte; die eingecheckten PNGs entstanden unter Arch Linux (Pillow 13, zlib-ng-compat 2.3.3, DejaVu Serif Bold aus `ttf-dejavu` 2.37+18+g9b5d1b2f). Eine andere zlib ergibt dieselben Pixel in anderen Bytes, und Pillow 10.2 (Ubuntu 24.04) zeichnet „always“ um einen Bruchteil eines Pixels verschoben, dort schlagen diese Tests fehl; `tools/dev-check.sh` zeigt es (`pillow`, `zlib-ng-compat`, `dejavu-arch-build`).

`tools/dev/Containerfile` (Ubuntu 24.04) hat jedes Werkzeug in einer festen Version (ein datierter Ubuntu-Snapshot; Release-Downloads und Quell-Builds per SHA-256 geprüft). Darin läuft `tools/check-all.sh --strict` ohne übersprungenen Test:

```sh
podman build -t kindle-dev -f tools/dev/Containerfile tools/dev
podman run --rm --userns=keep-id -v "$PWD:/src/kindle-devkit:Z" -v "$PWD/../kindle-tailscale:/src/kindle-tailscale:Z" \
    -w /src/kindle-devkit kindle-dev sh tools/check-all.sh --strict
```

`.github/workflows/check.yml` macht dasselbe bei jedem Push auf `main` und jedem Pull Request. `tools/dev-check.sh`, `tools/check-all.sh`, `tools/dev-requirements.tsv`, `tools/sync-devtools.sh`, `tools/dev/` und `.github/workflows/check.yml` sind in kindle-tailscale gleich; dieses Repository ist ihre Quelle. Nach einer Änderung `sh tools/sync-devtools.sh --write` ausführen, committen und sie mit dem `tools/sync-devtools.sh` von kindle-tailscale dorthin kopieren. `sh tools/sync-devtools.sh --check [<kindle-tailscale-Checkout>]` (Teil von `--fast`) schlägt fehl, wenn eine Datei nur in einem Repository geändert wurde.

Emulator-Tests führen das Paket auf emulierten Kindles mit Amazons Firmware und einem echten Jailbreak aus. Emulator und Firmware sind nicht in diesem Repository; `tests/emulator/setup.sh` holt sie in festgelegten Versionen nach `~/.cache/kindle-emu`:

```sh
tests/emulator/setup.sh     # einmal, etwa 20 min
tests/emulator/run.sh       # etwa 12 min, Exit 0 = alles bestanden
```

Voraussetzungen, Szenarien und die Firmware-Matrix: `tests/emulator/README.md` (Englisch).

## Rechtliches

„Kindle Devkit“ ist ein inoffizieller Entwicklerhelfer. Es ist kein offizielles Entwicklungskit für Kindle oder von Amazon. Es stammt nicht von Amazon und wird von Amazon weder empfohlen noch unterstützt.

„Kindle“ und „Amazon“ sind Marken von Amazon.com, Inc. oder verbundenen Unternehmen. Andere Namen und Marken gehören ihren Inhabern. Die Namen stehen nur hier, um zu sagen, mit welchem Gerät das Werkzeug arbeitet.

kindle-devkit steht unter der MIT-Lizenz, siehe [LICENSE](LICENSE). [NOTICE.md](NOTICE.md) enthält diesen Hinweis auf Deutsch und Englisch, [THIRD_PARTY.md](THIRD_PARTY.md) nennt die Teile Dritter mit Urheber, Lizenz und Quelle. Alle drei Dateien liegen auch im Paket auf dem Kindle (`kmc/kpm/packages/kindle-devkit/`).
