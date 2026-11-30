#!/bin/bash
# Registra el MCP de Kanban Center en Claude Code para todas tus sesiones (alcance "user").
# El token no se escribe en la configuración: Claude se lo pide al Llavero en cada conexión.
# Uso: ./conectar_claude.sh   (con la app abierta, o con ./arrancar_servidor.sh corriendo)
set -euo pipefail
export TABLERO_DIR="${TABLERO_DIR:-$HOME/.kanban-center}"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/.claude/local"
PUERTO="${TABLERO_PUERTO:-$(cat "$TABLERO_DIR/puerto_actual" 2>/dev/null || echo 4791)}"
CLAUDE="$(command -v claude || true)"
if [ -z "$CLAUDE" ]; then
  echo "No encuentro Claude Code (el comando claude). Instálalo desde https://claude.com/claude-code y vuelve a correr esto." >&2
  exit 1
fi
if [ ! -x "$TABLERO_DIR/cabeceras_mcp.sh" ]; then
  echo "Primero abre la app Kanban Center (o corre ./arrancar_servidor.sh) para que prepare el token." >&2
  exit 1
fi
"$CLAUDE" mcp remove kanban-center --scope user >/dev/null 2>&1 || true
"$CLAUDE" mcp add-json kanban-center "{\"type\":\"http\",\"url\":\"http://127.0.0.1:$PUERTO/mcp\",\"headersHelper\":\"$TABLERO_DIR/cabeceras_mcp.sh\"}" --scope user
"$CLAUDE" mcp get kanban-center
