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

## Installieren (empfohlen: die native Mac-App)

Die App **`Mac-Aufräumer.app`** ist eine eigenständige Mac-App mit eigenem Fenster. Sie braucht **kein Python und
keine weitere Installation** und läuft auf Apple-Silicon- und Intel-Macs ab macOS 11.

1. **`Mac-Aufraeumer.zip`** herunterladen. Sie liegt im Ordner `mac-aufraeumer/download/` im Repository:
   die Datei anklicken und dann auf „Download raw file“.
2. Die ZIP doppelklicken. Dabei entsteht **Mac-Aufräumer.app**, die du in den Ordner **Programme** ziehst.
3. Die App öffnen. Weil sie nicht aus dem App Store kommt, warnt macOS beim **ersten** Start:
   * Auf **Fertig** klicken (nicht auf Papierkorb).
   * **Systemeinstellungen → Datenschutz & Sicherheit** öffnen, ganz nach unten scrollen und bei
     „Mac-Aufräumer“ auf **Dennoch öffnen** klicken. Mit Passwort oder Touch ID bestätigen.
   * Die App noch einmal öffnen und **Öffnen** wählen. Ab dann startet sie wie jede andere App.
4. Klicke auf **„Scan starten“**. Beenden kannst du mit **⌘Q** oder indem du das Fenster schließt.

Die App wird bei jeder Änderung automatisch von GitHub auf einem Mac gebaut und getestet
(`.github/workflows/mac-aufraeumer.yml`). Der Quellcode liegt in `native/Sources/main.swift`.
Auf einem Mac mit Xcode kannst du sie auch selbst bauen: `bash native/build.sh`.

## Alternative: Python-Version

Die ursprüngliche Version (`mac_aufraeumer.py`) zeigt die Oberfläche im Browser an und braucht Python 3
(macOS bietet die Installation der „Command Line Tools“ automatisch an). Daraus lässt sich auch eine einfache
App bauen: `python3 app/app_bauen.py ~/Applications`.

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
