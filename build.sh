#!/bin/bash
# Compila TheCastle's GamingHub (SwiftUI + CLI) con Command Line Tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/TheCastlesGamingHub.app"
BIN="$APP/Contents/MacOS/TheCastlesGamingHub"
SDK="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
CLI="$OUT/thecastlegub"

mkdir -p "$APP/Contents/MacOS" "$OUT"
rm -f "$BIN" "$CLI"

echo "Compilando con Swift $(swift --version 2>&1 | head -1)…"

swiftc -O -parse-as-library -swift-version 5 \
  -sdk "$SDK" \
  -framework SwiftUI -framework Combine -framework AppKit \
  -o "$BIN" \
  "$ROOT"/Sources/Core/*.swift "$ROOT"/Sources/App/*.swift

swiftc -O -swift-version 5 -sdk "$SDK" \
  -o "$CLI" \
  "$ROOT"/Sources/Core/*.swift "$ROOT"/tools/cli.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>es</string>
  <key>CFBundleExecutable</key><string>TheCastlesGamingHub</string>
  <key>CFBundleIdentifier</key><string>dev.thecastle.gaminghub</string>
  <key>CFBundleName</key><string>TheCastle's GamingHub</string>
  <key>CFBundleDisplayName</key><string>TheCastle's GamingHub</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

touch "$APP"
echo "App: $APP"
echo "CLI: $CLI"

if [[ "${1:-}" == "--install" ]]; then
  echo "Instalando en /Applications (se puede pedir contraseña)…"
  /usr/bin/osascript -e "do shell script \"rm -rf '/Applications/TheCastlesGamingHub.app' && ditto '$APP' '/Applications/TheCastlesGamingHub.app' && xattr -cr '/Applications/TheCastlesGamingHub.app' && touch '/Applications/TheCastlesGamingHub.app'\" with administrator privileges"
  echo "Listo: /Applications/TheCastlesGamingHub.app"
fi
