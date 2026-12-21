#!/bin/bash
# Monta build/Clave-<versão>.dmg a partir de build/Clave.app: o app, um atalho para Aplicativos e o LEIA-ME.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh
APP=build/Clave.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/Clave-$VERSION.dmg"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/clave-dmg-XXXXXX")
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP" "$STAGE/Clave.app"
ln -s /Applications "$STAGE/Applications"
cp scripts/dmg/LEIA-ME.txt scripts/dmg/README.txt scripts/dmg/LEEME.txt "$STAGE/"

rm -f "$DMG"
hdiutil create -volname "Clave $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null
echo "pronto: $DMG ($(du -k "$DMG" | cut -f1) KB)"
shasum -a 256 "$DMG"
