#!/bin/bash
# Prepara y arranca el servidor de Kanban Center. La app lo hace sola al abrirse; esto sirve para usarlo
# desde Terminal (por ejemplo, para tener el MCP sin abrir la app).
#   ./arrancar_servidor.sh             prepara lo que falte y arranca el servidor (Ctrl+C lo apaga)
#   ./arrancar_servidor.sh --preparar  solo prepara: entorno de Python, dependencias, token y tablero de ejemplo
# Variables opcionales: TABLERO_DIR (datos; por defecto ~/.kanban-center) y TABLERO_PUERTO (si no, config.json).
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
export TABLERO_DIR="${TABLERO_DIR:-$HOME/.kanban-center}"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin"
export PYTHONDONTWRITEBYTECODE=1
VENV="$TABLERO_DIR/.venv"
REQ="$AQUI/servidor/requirements.txt"
LLAVERO=(-s kanban-center-mcp -a kanban-center)

mkdir -p "$TABLERO_DIR"
chmod 700 "$TABLERO_DIR"

# 1) Puertos (editables): si "puerto" está ocupado por otro programa, la app usa "puerto_alterno".
[ -f "$TABLERO_DIR/config.json" ] || printf '{\n  "puerto": 4791,\n  "puerto_alterno": 4792\n}\n' > "$TABLERO_DIR/config.json"

# 2) Entorno de Python (solo la primera vez)
if [ ! -x "$VENV/bin/python" ]; then
  echo "Creando el entorno de Python…"
  PY=""
  for c in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
    p="$(command -v "$c" || true)"
    if [ -n "$p" ] && "$p" -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; then PY="$p"; break; fi
  done
  if [ -n "$PY" ]; then
    "$PY" -m venv "$VENV"
  elif command -v uv >/dev/null; then
    uv venv --quiet --seed --python 3.12 "$VENV"
  else
    echo "Kanban Center necesita Python 3.10 o superior (el que trae macOS es 3.9). Instálalo desde https://www.python.org/downloads/ o con: brew install python" >&2
    exit 2
  fi
fi

# 3) Dependencias (solo si cambió requirements.txt)
if ! cmp -s "$REQ" "$VENV/.requisitos"; then
  echo "Instalando dependencias (mcp, uvicorn)…"
  "$VENV/bin/python" -m pip install --quiet --disable-pip-version-check -r "$REQ"
  cp "$REQ" "$VENV/.requisitos"
fi

# 4) Token del MCP, guardado en el Llavero de macOS (nunca en un archivo)
if [ -z "${TABLERO_TOKEN:-}" ] && ! /usr/bin/security find-generic-password "${LLAVERO[@]}" >/dev/null 2>&1; then
  /usr/bin/security add-generic-password "${LLAVERO[@]}" -l "Kanban Center MCP" -w "$(/usr/bin/openssl rand -hex 32)"
  echo "Token del MCP creado en el Llavero (servicio kanban-center-mcp)."
fi

# 5) Tablero de ejemplo la primera vez, y el ayudante que le pasa el token a Claude Code
if [ ! -f "$TABLERO_DIR/tablero.json" ]; then
  cp "$AQUI/servidor/tablero.example.json" "$TABLERO_DIR/tablero.json"
  chmod 600 "$TABLERO_DIR/tablero.json"
  echo "Tablero nuevo con 3 tarjetas de ejemplo: $TABLERO_DIR/tablero.json"
fi
cp "$AQUI/cabeceras_mcp.sh" "$TABLERO_DIR/cabeceras_mcp.sh"
chmod 700 "$TABLERO_DIR/cabeceras_mcp.sh"

if [ "${1:-}" = "--preparar" ]; then echo "Listo."; exit 0; fi

# 6) Arrancar
PUERTO="${TABLERO_PUERTO:-$("$VENV/bin/python" -c 'import json,os; print(json.load(open(os.environ["TABLERO_DIR"] + "/config.json")).get("puerto", 4791))' 2>/dev/null || echo 4791)}"
if curl -fsS --max-time 2 "http://127.0.0.1:$PUERTO/salud" 2>/dev/null | grep -q '"tarjetas"'; then
  echo "Ya hay un servidor del tablero en http://127.0.0.1:$PUERTO/"
  exit 0
fi
export TABLERO_PUERTO="$PUERTO"
echo "$PUERTO" > "$TABLERO_DIR/puerto_actual"
exec "$VENV/bin/python" "$AQUI/servidor/servidor.py"
