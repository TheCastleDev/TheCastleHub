#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${1:-}"
if [[ -z "$SOURCE" ]]; then
  if [[ -d "${HOME}/MacProt/Sources/Millennium" ]]; then
    SOURCE="${HOME}/MacProt/Sources/Millennium"
  elif [[ -d "$ROOT/../Millennium" ]]; then
    SOURCE="$(cd "$ROOT/../Millennium" && pwd)"
  else
    echo "Error: No se encontró la carpeta fuente de Millennium. Pásala como argumento: bash tools/package-millennium.sh /ruta/a/Millennium" >&2
    exit 1
  fi
fi

DEST="$ROOT/Resources/Millennium"
BUILD="$SOURCE/build/osx-release"

for artifact in steam_osx libmillennium_bootstrap.dylib libmillennium.dylib libmillennium_hhx64.dylib libmillennium_child_hook.dylib libmillennium_luavm_x86; do
  [[ -f "$BUILD/$artifact" ]] || { echo "Falta el artefacto de Millennium: $BUILD/$artifact" >&2; exit 1; }
done
[[ -f "$SOURCE/src/typescript/.frontend.bin" ]] || { echo "Falta el frontend compilado de Millennium." >&2; exit 1; }
[[ -f "$SOURCE/src/typescript/sdk/build/millennium.js" ]] || { echo "Falta el loader compilado de Millennium." >&2; exit 1; }

rm -rf "$DEST"
mkdir -p "$DEST/Runtime/Frameworks" "$DEST/Assets/loader/chunks"

for artifact in steam_osx libmillennium_bootstrap.dylib libmillennium.dylib libmillennium_hhx64.dylib libmillennium_child_hook.dylib libmillennium_luavm_x86; do
  /usr/bin/ditto "$BUILD/$artifact" "$DEST/Runtime/$artifact"
done
/usr/bin/ditto "$SOURCE/src/typescript/.frontend.bin" "$DEST/Assets/millennium-frontend.js"
/usr/bin/ditto "$SOURCE/src/typescript/sdk/build/millennium.js" "$DEST/Assets/loader/millennium.js"

# Parche fallback para PanelSection / PanelSectionRow (evita React Error #130).
# El SDK ya lo instala en loadMillennium() y startBrowser(); esto cubre loaders
# preconstruidos y tolera el orden en que el minificador emita las imports.
/usr/bin/python3 - "$DEST/Assets/loader/millennium.js" << 'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
if "PanelSection??=" not in txt:
    fallback = ('const R=window.SP_REACT;R&&(window.MILLENNIUM_API.PanelSection??=({title:n,children:i})=>'
                'R.createElement("div",{className:"PanelSection",style:{marginBottom:"16px"}},'
                'n?R.createElement("div",{className:"PanelSectionTitle",style:{fontWeight:"bold",marginBottom:"8px",'
                'fontSize:"12px",opacity:.7,textTransform:"uppercase"}},n):null,i),'
                'window.MILLENNIUM_API.PanelSectionRow??=({children:n})=>'
                'R.createElement("div",{className:"PanelSectionRow",style:{padding:"6px 0"}},n));')
    for pattern in (r'Object\.assign\(window\.MILLENNIUM_API\?\?=\{\},[^;]+;', r'window\.MILLENNIUM_API=\{[^;]+\};'):
        txt, count = re.subn(pattern, lambda m: m.group(0) + fallback, txt, count=1)
        if count:
            break
    p.write_text(txt)
PY

for chunk in "$SOURCE"/src/typescript/sdk/build/chunks/chunk-*.js; do
  [[ -f "$chunk" ]] && /usr/bin/ditto "$chunk" "$DEST/Assets/loader/chunks/$(basename "$chunk")"
done
/usr/bin/ditto "$SOURCE/src/bootstrap/macos/Info.plist.xml" "$DEST/SteamMillennium-Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :LSArchitecturePriority' -c 'Add :LSArchitecturePriority array' -c 'Add :LSArchitecturePriority:0 string x86_64' "$DEST/SteamMillennium-Info.plist"
/usr/bin/ditto "$SOURCE/src/bootstrap/macos/AppIcon.icns" "$DEST/AppIcon.icns"

BASE_VERSION="$(git -C "$SOURCE" describe --tags --always --dirty 2>/dev/null || git -C "$SOURCE" rev-parse --short HEAD)"
PORT_HASH="$(
  {
    git -C "$SOURCE" diff --binary HEAD
    /usr/bin/shasum -a 256 \
      "$BUILD/libmillennium.dylib" \
      "$DEST/Assets/millennium-frontend.js" \
      "$DEST/Assets/loader/millennium.js"
  } | /usr/bin/shasum -a 256 | /usr/bin/cut -c1-8
)"
VERSION="${BASE_VERSION}-macos-${PORT_HASH}"
printf '%s\n' "$VERSION" > "$DEST/Version"
printf '%s\n' "$(/usr/bin/uname -m)" > "$DEST/Architecture"

# Bundle Homebrew-linked dylibs recursively so the installed runtime needs only macOS libraries.
QUEUE="$DEST/.dependency-queue"
: > "$QUEUE"
echo "$DEST/Runtime/libmillennium.dylib" >> "$QUEUE"
while IFS= read -r target; do
  [[ -f "$target" ]] || continue
  if ! /usr/bin/otool -l "$target" | /usr/bin/grep -A2 LC_RPATH | /usr/bin/grep -q '@loader_path/Frameworks'; then
    /usr/bin/install_name_tool -add_rpath '@loader_path/Frameworks' "$target"
  fi
  while IFS= read -r dependency; do
    case "$dependency" in
      /usr/local/*|/opt/homebrew/*)
        [[ -f "$dependency" ]] || { echo "No se encuentra una dependencia enlazada: $dependency" >&2; exit 1; }
        name="$(basename "$dependency")"
        bundled="$DEST/Runtime/Frameworks/$name"
        if [[ ! -f "$bundled" ]]; then
          /usr/bin/ditto "$dependency" "$bundled"
          /usr/bin/install_name_tool -id "@rpath/$name" "$bundled"
          echo "$bundled" >> "$QUEUE"
        fi
        /usr/bin/install_name_tool -change "$dependency" "@rpath/$name" "$target"
        ;;
    esac
  done < <(/usr/bin/otool -L "$target" | /usr/bin/awk 'NR > 1 {print $1}')
done < "$QUEUE"
rm -f "$QUEUE"

if /usr/bin/find "$DEST/Runtime" -type f -print0 | while IFS= read -r -d '' binary; do
  /usr/bin/codesign --force --sign - --timestamp=none "$binary" >/dev/null 2>&1 || exit 1
done; then :; else
  echo "No se pudieron firmar los binarios empaquetados." >&2
  exit 1
fi

echo "Payload Millennium empaquetado: $DEST ($VERSION, $(cat "$DEST/Architecture"))."
