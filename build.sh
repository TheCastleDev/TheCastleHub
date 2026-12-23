#!/bin/bash
# Compila TheCastleHub (SwiftUI + CLI) con Command Line Tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/TheCastleHub.app"
BIN="$APP/Contents/MacOS/TheCastleHub"
SDK="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
CLI="$OUT/thecastlehub"
MODULE_CACHE="$OUT/swift-module-cache"
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || true)"
if [[ -z "$BUILD_COMMIT" ]]; then BUILD_COMMIT="source"; fi
if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
  BUILD_COMMIT+="+local"
fi

RELEASE_TAG="${THECASTLEHUB_RELEASE_TAG:-${GITHUB_REF_NAME:-}}"
BUILD_VERSION="${THECASTLEHUB_VERSION:-0.1}"
UPDATE_MANIFEST_URL="${THECASTLEHUB_UPDATE_MANIFEST_URL:-https://github.com/TheCastleDev/TheCastleHub/releases/latest/download/version.json}"
# Si viene tag tipo v1.2.3, úsalo como versión visible.
if [[ -z "${THECASTLEHUB_VERSION:-}" && "$RELEASE_TAG" =~ ^v[0-9]+(\.[0-9]+)*([-.].*)?$ ]]; then
  BUILD_VERSION="${RELEASE_TAG#v}"
fi

mkdir -p "$APP/Contents/MacOS" "$OUT"
rm -f "$BIN" "$CLI"

echo "Compilando con Swift $(swift --version 2>&1 | head -1)…"

swiftc -O -parse-as-library -swift-version 5 \
  -module-cache-path "$MODULE_CACHE" \
  -sdk "$SDK" \
  -framework SwiftUI -framework Combine -framework AppKit \
  -o "$BIN" \
  "$ROOT"/Sources/Core/*.swift "$ROOT"/Sources/App/*.swift

swiftc -O -swift-version 5 -sdk "$SDK" \
  -module-cache-path "$MODULE_CACHE" \
  -o "$CLI" \
  "$ROOT"/Sources/Core/*.swift "$ROOT"/tools/cli.swift

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>es</string>
  <key>CFBundleExecutable</key><string>TheCastleHub</string>
  <key>CFBundleIdentifier</key><string>dev.thecastle.hub</string>
  <key>CFBundleName</key><string>TheCastleHub</string>
  <key>CFBundleDisplayName</key><string>TheCastleHub</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$BUILD_VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>TheCastleHubBuild</key><string>$BUILD_COMMIT</string>
  <key>TheCastleHubReleaseTag</key><string>$RELEASE_TAG</string>
  <key>TheCastleHubUpdateManifestURL</key><string>$UPDATE_MANIFEST_URL</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

PAYLOAD="$ROOT/Resources/Millennium"
if [[ ! -f "$PAYLOAD/Runtime/steam_osx" || ! -f "$PAYLOAD/Runtime/libmillennium.dylib" || ! -f "$PAYLOAD/Assets/millennium-frontend.js" ]]; then
  echo "Falta Resources/Millennium empaquetado. Ejecuta tools/package-millennium.sh al preparar una distribución." >&2
  exit 1
fi
mkdir -p "$APP/Contents/Resources"
rm -rf "$APP/Contents/Resources/Millennium"
ditto "$PAYLOAD" "$APP/Contents/Resources/Millennium"

touch "$APP"

DMG_NAME="TheCastleHub-${BUILD_VERSION}.dmg"
DMG="$OUT/$DMG_NAME"
DMG_ROOT="$OUT/dmg-root"
rm -rf "$DMG_ROOT" "$DMG"
mkdir -p "$DMG_ROOT"
ditto "$APP" "$DMG_ROOT/TheCastleHub.app"
ln -s /Applications "$DMG_ROOT/Applications"
/usr/bin/hdiutil create -volname TheCastleHub -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$DMG_ROOT"

echo "App: $APP"
echo "CLI: $CLI"
echo "DMG: $DMG"

if [[ "${1:-}" == "--install" ]]; then
  echo "Instalando en /Applications (se puede pedir contraseña)…"
  /usr/bin/osascript -e "do shell script \"rm -rf '/Applications/TheCastleHub.app' && ditto '$APP' '/Applications/TheCastleHub.app' && xattr -cr '/Applications/TheCastleHub.app' && touch '/Applications/TheCastleHub.app'\" with administrator privileges"
  echo "Listo: /Applications/TheCastleHub.app"
fi
