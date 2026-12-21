#!/bin/bash
# Monta build/Clave.app a partir do binário otimizado. Não precisa do Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Clave

APP=build/Clave.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# As pastas de idioma dizem ao macOS em que idiomas o app existe: é por elas que os menus do sistema
# (Editar, Janela) saem no idioma escolhido. Os textos do app ficam no código (Sources/ClaveLanguage).
for IDIOMA in en pt-BR pt-PT es; do mkdir -p "$APP/Contents/Resources/$IDIOMA.lproj"; done
cp .build/release/Clave "$APP/Contents/MacOS/Clave"

# O ícone da marca (marca/icone) e o modelo de stems (modelos/, que não entra no git).
if [ -f marca/icone/Clave.icns ]; then
  cp marca/icone/Clave.icns "$APP/Contents/Resources/Clave.icns"
fi
MODELO=modelos/SCNet_fp32.mlpackage
if [ -f "$MODELO/Manifest.json" ]; then
  (cd modelos && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "erro: o modelo em modelos/ não confere com SHA256SUMS"; exit 1; }
  cp -R "$MODELO" "$APP/Contents/Resources/"
  cp modelos/LICENSE-SCNet "$APP/Contents/Resources/LICENSE-SCNet"
else
  echo "aviso: sem o modelo em $MODELO, o app sai sem stems (ver modelos/LEIA-ME.md)"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Clave</string>
    <key>CFBundleIdentifier</key><string>local.clave.app</string>
    <key>CFBundleName</key><string>Clave</string>
    <key>CFBundleDisplayName</key><string>Clave</string>
    <key>CFBundleIconFile</key><string>Clave</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.10.0</string>
    <key>CFBundleVersion</key><string>10</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key>
    <array><string>en</string><string>pt-BR</string><string>pt-PT</string><string>es</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSDesktopFolderUsageDescription</key><string>O Clave lê as músicas que você adicionar desta pasta.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>O Clave lê as músicas que você adicionar desta pasta.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>O Clave lê as músicas que você adicionar desta pasta.</string>
    <key>NSRemovableVolumesUsageDescription</key><string>O Clave lê as músicas que você adicionar deste disco.</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Audio</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array><string>public.audio</string><string>public.folder</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1
SIZE=$(du -sk "$APP" | cut -f1)
MODEL_SIZE=0
if [ -d "$APP/Contents/Resources/SCNet_fp32.mlpackage" ]; then
  MODEL_SIZE=$(du -sk "$APP/Contents/Resources/SCNet_fp32.mlpackage" | cut -f1)
fi
echo "pronto: $APP (${SIZE} KB: $((SIZE - MODEL_SIZE)) KB do app e ${MODEL_SIZE} KB do modelo de stems)"
