#!/bin/bash
# Ayudante de cabeceras (headersHelper) de Claude Code para el MCP de Kanban Center: lee el token del
# Llavero en cada conexión, así el token no queda escrito en la configuración de Claude.
t="$(/usr/bin/security find-generic-password -s kanban-center-mcp -a kanban-center -w)" || exit 1
printf '{"Authorization":"Bearer %s"}\n' "$t"
