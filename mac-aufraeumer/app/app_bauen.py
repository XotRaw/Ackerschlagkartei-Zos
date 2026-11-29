#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Baut "Mac-Aufräumer.app" aus den Dateien in diesem Ordner.

    python3 app/app_bauen.py            -> legt Mac-Aufräumer.app im Ordner mac-aufraeumer an
    python3 app/app_bauen.py ZIELORDNER -> legt die App dort an (z. B. ~/Applications)

Wird die App direkt auf dem eigenen Mac gebaut, erscheint beim Öffnen keine
Gatekeeper-Warnung, weil sie nicht aus dem Internet stammt.
"""
import os
import plistlib
import shutil
import stat
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
APP_NAME = "Mac-Aufräumer"
EXE = "Mac-Aufraeumer"


def version():
    with open(os.path.join(SRC, "mac_aufraeumer.py"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("VERSION"):
                return line.split("=")[1].strip().strip('"')
    return "1.0"


def build(out_dir):
    app = os.path.join(out_dir, APP_NAME + ".app")
    if os.path.exists(app):
        shutil.rmtree(app)
    macos = os.path.join(app, "Contents", "MacOS")
    res = os.path.join(app, "Contents", "Resources")
    os.makedirs(macos)
    os.makedirs(res)

    exe = os.path.join(macos, EXE)
    shutil.copyfile(os.path.join(HERE, "starter.sh"), exe)
    for name in ("mac_aufraeumer.py", "oberflaeche.html"):
        shutil.copyfile(os.path.join(SRC, name), os.path.join(res, name))
    shutil.copyfile(os.path.join(HERE, "AppIcon.icns"), os.path.join(res, "AppIcon.icns"))
    for p in (exe, os.path.join(res, "mac_aufraeumer.py")):
        os.chmod(p, 0o755)

    v = version()
    info = {
        "CFBundleName": APP_NAME,
        "CFBundleDisplayName": APP_NAME,
        "CFBundleIdentifier": "local.mac-aufraeumer",
        "CFBundleExecutable": EXE,
        "CFBundleIconFile": "AppIcon",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": v,
        "CFBundleVersion": v,
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleDevelopmentRegion": "de",
        "LSMinimumSystemVersion": "10.15",
        "LSApplicationCategoryType": "public.app-category.utilities",
        # Die Oberfläche läuft im Browser, daher kein eigenes Dock-Symbol
        "LSUIElement": True,
        "NSHighResolutionCapable": True,
        "NSHumanReadableCopyright": "Läuft komplett lokal – keine Daten verlassen den Mac.",
        "NSAppleEventsUsageDescription":
            "Der Mac-Aufräumer bittet den Finder, ausgewählte Dateien in den Papierkorb zu legen "
            "(dort mit „Zurücklegen“ wiederherstellbar).",
        "NSDesktopFolderUsageDescription": "Um zu zeigen, wie viel Platz die Dateien auf dem Schreibtisch belegen.",
        "NSDocumentsFolderUsageDescription": "Um zu zeigen, wie viel Platz deine Dokumente belegen.",
        "NSDownloadsFolderUsageDescription": "Um große und doppelte Dateien in Downloads zu finden.",
        "NSRemovableVolumesUsageDescription": "Um Ordner auf externen Laufwerken auszuwerten, falls du einen auswählst.",
    }
    with open(os.path.join(app, "Contents", "Info.plist"), "wb") as f:
        plistlib.dump(info, f)
    with open(os.path.join(app, "Contents", "PkgInfo"), "w") as f:
        f.write("APPL????")
    return app


if __name__ == "__main__":
    out = os.path.abspath(os.path.expanduser(sys.argv[1])) if len(sys.argv) > 1 else SRC
    os.makedirs(out, exist_ok=True)
    path = build(out)
    print("Fertig: " + path)
    if sys.platform == "darwin":
        os.system('touch "%s"' % path)  # Finder zeigt das neue Symbol sofort
