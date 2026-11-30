#!/bin/bash
# Compila Kanban Center.
#   ./compilar.sh             deja la app en build/Kanban Center.app
#   ./compilar.sh --instalar  además la copia a /Applications
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
SALIDA="$AQUI/build"
APP="$SALIDA/Kanban Center.app"
if ! command -v swiftc >/dev/null || ! xcode-select -p >/dev/null 2>&1; then
  echo "Faltan las herramientas de línea de comandos de Xcode. Instálalas con: xcode-select --install" >&2
  exit 1
fi
if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Kanban Center necesita macOS 14 (Sonoma) o más nuevo." >&2
  exit 1
fi
rm -rf "$SALIDA"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/servidor"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -o "$APP/Contents/MacOS/KanbanCenter" "$AQUI/Sources/main.swift"
cp "$AQUI/Info.plist" "$APP/Contents/Info.plist"

# El servidor viaja dentro de la app: así la app lo arranca sola, sin Terminal.
R="$APP/Contents/Resources"
cp "$AQUI/arrancar_servidor.sh" "$AQUI/conectar_claude.sh" "$AQUI/cabeceras_mcp.sh" "$R/"
cp "$AQUI/servidor/servidor.py" "$AQUI/servidor/tablero.py" "$AQUI/servidor/requirements.txt" \
   "$AQUI/servidor/tablero.example.json" "$R/servidor/"

# Ícono en todos los tamaños del .icns (16 a 1024 px)
ICONSET="$SALIDA/AppIcon.iconset"
mkdir -p "$ICONSET"
for t in 16 32 128 256 512; do
  sips -z $t $t "$AQUI/icono_kanban.png" --out "$ICONSET/icon_${t}x${t}.png" >/dev/null
  sips -z $((t * 2)) $((t * 2)) "$AQUI/icono_kanban.png" --out "$ICONSET/icon_${t}x${t}@2x.png" >/dev/null
done
iconutil -c icns -o "$R/AppIcon.icns" "$ICONSET"

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Compilada: $APP"

if [ "${1:-}" = "--instalar" ]; then
  if pgrep -fx "/Applications/Kanban Center.app/Contents/MacOS/KanbanCenter" >/dev/null; then
    osascript -e 'tell application id "local.kanban-center.app" to quit' >/dev/null 2>&1 || true
    sleep 2
  fi
  rm -rf "/Applications/Kanban Center.app"
  cp -R "$APP" "/Applications/Kanban Center.app"
  echo "Instalada: /Applications/Kanban Center.app"
fi
