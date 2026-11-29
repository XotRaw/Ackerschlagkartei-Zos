# 🧹 Mac-Aufräumer

Ein kleines Werkzeug, das zeigt, **wofür der Speicher auf deinem Mac draufgeht**, und beim Aufräumen hilft.

**🔒 Alles bleibt auf deinem Mac:** Das Programm baut keine Internetverbindung auf und lädt nichts hoch.
Die Oberfläche öffnet sich im Browser, aber der eingebaute Mini-Server ist nur von deinem eigenen Mac aus
erreichbar (`127.0.0.1`) und durch ein zufälliges Zugangs-Token geschützt. Es werden keine Zusatzpakete
installiert. Es läuft nur Python mit seiner Standardbibliothek und Programme, die in macOS eingebaut sind (`sips`, `mdls`, `ps` …).

## Was es kann

| Reiter | Inhalt |
|---|---|
| **Übersicht** | Freier Speicher und Aufteilung nach Kategorien (Bilder, Videos, Musik, Dokumente, Installer, Programme, App-Daten, Papierkorb …), dazu die größten Ordner und Programme sowie das, was sich schnell freimachen lässt |
| **Größte Dateien** | Die 600 größten Dateien, filterbar nach Kategorie, Name, Alter („älter als 2 Jahre“) und Größe |
| **Ordner** | Durch die Ordner klicken und sehen, welcher Unterordner wie viel belegt |
| **Programme** | Alle Apps nach Größe, **inklusive ihrer versteckten Daten** in ~/Library und wann sie zuletzt geöffnet wurden |
| **Duplikate** | Byte-genau identische Dateien (per Prüfsumme verglichen). Ein Klick wählt alle Kopien aus und lässt das Original stehen |
| **Ähnliche Bilder** | Optisch gleiche Fotos, auch in anderer Größe oder einem anderen Format (mit Vorschaubildern) |
| **Aufräum-Tipps** | Caches, Downloads, alte Installer, iPhone-Backups, Mail-Anhänge, Xcode-, Homebrew-, npm- und Docker-Daten, node_modules, Time-Machine-Schnappschüsse, jeweils mit Erklärung |
| **Leistung** | Arbeitsspeicher, Speicherdruck, Swap, Laufzeit seit dem letzten Neustart, welche Apps am meisten RAM/CPU brauchen, Hintergrund- und Startobjekte |

**Löschen ist sicher:** Ausgewähltes wird nur **in den Papierkorb** gelegt. Im Finder holst du es mit
„Zurücklegen“ wieder heraus. Wichtige Ordner (Benutzerordner, Dokumente, Library usw.) kann das Programm
gar nicht löschen.

## Als App starten (empfohlen)

1. **`Mac-Aufräumer-App.zip`** herunterladen, per Doppelklick entpacken und **`Mac-Aufräumer.app`** in den
   Ordner **Programme** ziehen.
2. Die App öffnen. Weil sie nicht aus dem App Store kommt, warnt macOS beim **ersten** Start:
   * Auf **Fertig** klicken (nicht auf Papierkorb).
   * **Systemeinstellungen → Datenschutz & Sicherheit** öffnen, ganz nach unten scrollen und bei „Mac-Aufräumer“
     auf **Dennoch öffnen** klicken. Mit Passwort oder Touch ID bestätigen.
   * Die App noch einmal öffnen und **Öffnen** wählen. Ab dann startet sie ohne Nachfrage.
   * *Alternativ* gibst du die App einmalig im Terminal frei:
     `xattr -dr com.apple.quarantine /Applications/Mac-Aufräumer.app`
3. Der Browser öffnet sich mit der Übersicht. Klicke auf **„Scan starten“**.

So verhält sich die App:
* Sie hat kein eigenes Fenster und kein Dock-Symbol. Die Oberfläche ist der Browser-Tab.
* Öffnest du die App erneut, holt sie den laufenden Mac-Aufräumer wieder in den Browser, statt einen zweiten zu starten.
* **Beenden** geht über den Knopf oben rechts. Schließt du einfach den Tab, beendet sie sich nach 10 Minuten von selbst.
* Fehlt Python, bietet die App die kostenlosen „Command Line Tools“ von Apple an. Einmal installieren und dann die App neu öffnen.

### App selbst bauen (ohne Warnmeldung)

Eine App, die auf dem eigenen Mac gebaut wurde, startet ohne Gatekeeper-Warnung. Im Terminal:

```bash
cd ~/Downloads/mac-aufraeumer        # dort, wo der Ordner liegt
python3 app/app_bauen.py ~/Applications
```

### Ohne App im Terminal starten

```bash
python3 mac_aufraeumer.py
```

Oder `Mac-Aufräumer starten.command` doppelklicken. Dabei erscheint dieselbe Warnung wie oben und wird genauso gelöst.

### Berechtigungen

* Beim ersten Scan fragt macOS eventuell, ob der **Mac-Aufräumer** (bzw. das Terminal) auf Schreibtisch, Dokumente, Downloads oder Daten
  anderer Apps zugreifen darf. Bitte **erlauben**, sonst fehlen diese Ordner in der Auswertung.
* Für einen **vollständigen** Scan (inkl. Mail, Nachrichten, Safari …):
  Systemeinstellungen → Datenschutz & Sicherheit → **Festplattenvollzugriff** → mit **+** die App *Mac-Aufräumer* hinzufügen (bzw. *Terminal*, wenn du im Terminal startest).
* Beim ersten Löschen fragt macOS, ob die App den **Finder steuern** darf. Bitte erlauben, denn nur so landen
  die Dateien im Papierkorb mit der Funktion „Zurücklegen“.

## Gut zu wissen

* **iCloud-Dateien**, die nur in der Cloud liegen, werden nicht heruntergeladen und belegen auch keinen lokalen Platz.
  Sie werden deshalb bei Duplikaten ignoriert.
* **Fotos-Mediathek:** Wird als ein Block angezeigt. Löschen innerhalb der Mediathek bitte nur über die Fotos-App;
  dort gibt es das Album **„Duplikate“**.
* **Duplikate in ~/Library** sind standardmäßig ausgeblendet, weil dort Programm-Daten liegen. Mit dem Haken
  „Duplikate auch in App-Daten“ kannst du sie einblenden. Dann aber vorsichtig sein.
* Die Größen sind der **tatsächlich belegte** Platz auf der Festplatte (wie im Finder unter „Informationen“, in 1000er-Einheiten).
* Der Scan dauert je nach Datenmenge ein paar Sekunden bis wenige Minuten. Die Suche nach ähnlichen Bildern dauert
  bei vielen Fotos länger und lässt sich oben abschalten.
