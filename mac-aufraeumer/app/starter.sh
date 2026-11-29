#!/bin/bash
# Startprogramm der App "Mac-Aufräumer".
# Startet den lokalen Auswertungs-Dienst (nur 127.0.0.1) im Hintergrund und öffnet die Oberfläche im Browser.
# Läuft er schon, wird nur das vorhandene Fenster wieder geöffnet.

RES="$(cd "$(dirname "$0")/../Resources" && pwd)"
STATE_DIR="$HOME/Library/Application Support/Mac-Aufraeumer"
STATE="$STATE_DIR/instanz"
mkdir -p "$STATE_DIR" && chmod 700 "$STATE_DIR"

# 1) Läuft schon eine Instanz? Dann nur das Fenster öffnen.
if [ -f "$STATE" ]; then
  BASE="$(sed -n 1p "$STATE")"
  TOKEN="$(sed -n 2p "$STATE")"
  if [ -n "$BASE" ] && curl -fs -m 2 -H "X-Token: $TOKEN" "$BASE/api/ping" >/dev/null 2>&1; then
    open "$BASE/?t=$TOKEN"
    exit 0
  fi
  rm -f "$STATE"
fi

# 2) Passendes Python 3.8+ suchen (Homebrew, python.org, Apple Command Line Tools)
PY=""
for c in /opt/homebrew/bin/python3 /usr/local/bin/python3 /Library/Frameworks/Python.framework/Versions/Current/bin/python3 /usr/bin/python3; do
  if [ -x "$c" ] && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
    PY="$c"
    break
  fi
done

if [ -z "$PY" ]; then
  osascript -e 'display dialog "Für den Mac-Aufräumer wird Python 3 benötigt.\n\nmacOS bietet dir an, die kostenlosen „Command Line Tools“ von Apple zu installieren. Bitte auf „Installieren“ klicken und danach den Mac-Aufräumer noch einmal öffnen." buttons {"OK"} default button 1 with title "Mac-Aufräumer" with icon caution' >/dev/null 2>&1
  xcode-select --install >/dev/null 2>&1
  exit 1
fi

# 3) Dienst im Hintergrund starten. Er beendet sich von selbst, wenn 10 Minuten lang kein Fenster offen ist.
nohup "$PY" "$RES/mac_aufraeumer.py" --state-file "$STATE" --idle-minutes 10 >"$STATE_DIR/protokoll.txt" 2>&1 &
disown
exit 0
