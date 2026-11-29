#!/bin/bash
# Baut die native App "Mac-Aufräumer.app" (braucht einen Mac mit Xcode oder den Command Line Tools).
# Ergebnis: mac-aufraeumer/native/build/Mac-Aufräumer.app und build/Mac-Aufraeumer.zip
set -euo pipefail
cd "$(dirname "$0")"
OUT=build
APP="$OUT/Mac-Aufräumer.app"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

FLAGS=(-O -swift-version 5 -framework Cocoa -framework WebKit -framework CoreServices)
# Universal-App: läuft auf Apple-Silicon- (M1/M2/M3/M4…) und Intel-Macs
swiftc "${FLAGS[@]}" -target arm64-apple-macos11 -o "$OUT/arm64" Sources/main.swift
swiftc "${FLAGS[@]}" -target x86_64-apple-macos11 -o "$OUT/x86_64" Sources/main.swift
lipo -create -output "$APP/Contents/MacOS/Mac-Aufraeumer" "$OUT/arm64" "$OUT/x86_64"
rm "$OUT/arm64" "$OUT/x86_64"

cp Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp ../oberflaeche.html "$APP/Contents/Resources/oberflaeche.html"
cp ../app/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Lokale (Ad-hoc-)Signatur – nötig, damit die App auf Apple-Silicon-Macs startet
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
plutil -lint "$APP/Contents/Info.plist"

ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Mac-Aufraeumer.zip"
echo "Fertig: $APP"
