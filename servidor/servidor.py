"""Servidor de Kanban Center. Solo escucha en 127.0.0.1 (puerto 4791, o el de TABLERO_PUERTO).

- /       → la página del tablero (solo lectura), la que muestra la app y cualquier navegador del Mac.
- /salud  → {"ok": true, "tarjetas": N}
- /mcp    → MCP (Streamable HTTP) para Claude Code u otro cliente; exige token Bearer. El token vive en el
            Llavero de macOS (servicio "kanban-center-mcp"); lo crea arrancar_servidor.sh la primera vez.
Los datos viven en $TABLERO_DIR (por defecto ~/.kanban-center). Lo arranca la app Kanban Center al abrirse
(y lo apaga al cerrarse); desde Terminal: ./arrancar_servidor.sh. Si TABLERO_PADRE trae el pid de la app,
el servidor se apaga solo cuando ese proceso desaparece (por ejemplo, si la app se cierra a la fuerza).
"""
from __future__ import annotations

import base64
import hmac
import json
import os
import signal
import subprocess
import threading
import time

import uvicorn
from mcp.server.mcpserver import MCPServer
from mcp.server.transport_security import TransportSecuritySettings
from mcp.types import BlobResourceContents, EmbeddedResource, TextContent, ToolAnnotations
from starlette.requests import Request
from starlette.responses import HTMLResponse, JSONResponse

import tablero as tb

PUERTO = int(os.environ.get("TABLERO_PUERTO") or 4791)
HOSTS = [f"127.0.0.1:{PUERTO}", f"localhost:{PUERTO}"]
QUIEN = "mcp"
LLAVERO = ["-s", "kanban-center-mcp", "-a", "kanban-center"]


def token() -> str:
    """Token del MCP: TABLERO_TOKEN si está definido; si no, el del Llavero."""
    if os.environ.get("TABLERO_TOKEN"):
        return os.environ["TABLERO_TOKEN"]
    leido = subprocess.run(["/usr/bin/security", "find-generic-password", *LLAVERO, "-w"],
                           capture_output=True, text=True)
    if leido.returncode != 0 or not leido.stdout.strip():
        raise SystemExit("No hay token del MCP en el Llavero (servicio kanban-center-mcp). "
                         "Corre ./arrancar_servidor.sh --preparar o abre la app.")
    return leido.stdout.strip()


def vigilar_padre() -> None:
    """Si la app que nos arrancó desaparece, nos apagamos de forma ordenada."""
    padre = os.environ.get("TABLERO_PADRE")
    if not padre:
        return

    def bucle():
        while os.getppid() == int(padre):
            time.sleep(2)
        os.kill(os.getpid(), signal.SIGTERM)

    threading.Thread(target=bucle, daemon=True).start()


mcp = MCPServer(
    name="kanban-center",
    title="Kanban Center",
    instructions=(
        "Tablero kanban con todo lo que el usuario está trabajando en sus proyectos, con lo que está bloqueado y por "
        "qué, y un puntaje de plata (probabilidad de cobrar × rapidez). Para MOSTRAR el tablero usa ver_tablero: "
        "devuelve tablero.html y un resumen; en el chat resume solo lo bloqueado y las 3 tarjetas de mayor puntaje. "
        "Para cambiar tarjetas usa mover_tarjeta, editar_tarjeta o agregar_tarjeta, siempre con una nota que diga "
        "por qué. Nunca inventes montos ni probabilidades: si el usuario no los dio, déjalos vacíos."),
)


@mcp.tool(annotations=ToolAnnotations(readOnlyHint=True))
def ver_tablero(proyecto: str | None = None) -> list:
    """Devuelve el tablero kanban como página HTML (tablero.html) y un resumen en texto:
    lo que más rápido trae plata y lo bloqueado con su motivo. `proyecto` filtra por un proyecto."""
    tab = tb.cargar()
    pagina = tb.render_html(tab, proyecto).encode("utf-8")
    return [
        TextContent(type="text", text=tb.resumen(tab, proyecto)),
        EmbeddedResource(type="resource", resource=BlobResourceContents(
            uri="tablero://local/tablero.html", mime_type="text/html", blob=base64.b64encode(pagina).decode())),
    ]


@mcp.tool(annotations=ToolAnnotations(readOnlyHint=True))
def listar_tarjetas(columna: str | None = None, proyecto: str | None = None) -> str:
    """Lista las tarjetas en JSON, con su puntaje de plata. Filtros opcionales: columna (bloqueado, por_hacer,
    en_curso, esperando, hecho) y proyecto."""
    ts = [t for t in tb.cargar()["tarjetas"]
          if (not columna or t.get("columna") == columna) and (not proyecto or t.get("proyecto") == proyecto)]
    return json.dumps([{**t, "puntaje": tb.puntaje(t)} for t in sorted(ts, key=tb.orden)], ensure_ascii=False, indent=1)


@mcp.tool(annotations=ToolAnnotations(readOnlyHint=False, destructiveHint=False))
def mover_tarjeta(id: str, columna: str, nota: str) -> str:
    """Mueve una tarjeta a otra columna (bloqueado, por_hacer, en_curso, esperando, hecho). `nota` dice por qué."""
    return json.dumps(tb.mover(id, columna, nota, QUIEN), ensure_ascii=False, indent=1)


@mcp.tool(annotations=ToolAnnotations(readOnlyHint=False, destructiveHint=False))
def editar_tarjeta(id: str, cambios: dict, nota: str) -> str:
    """Cambia campos de una tarjeta. Campos: titulo, proyecto, columna, bloqueo {motivo, destraba, tipo},
    inversion {monto, en_que}, dinero {monto, cuando, probabilidad, razon}, siguiente_paso, dueno,
    prioridad_manual (1 = lo primero), nota_confianza. `nota` dice por qué."""
    return json.dumps(tb.editar(id, cambios, nota, QUIEN), ensure_ascii=False, indent=1)


@mcp.tool(annotations=ToolAnnotations(readOnlyHint=False, destructiveHint=False))
def agregar_tarjeta(tarjeta: dict, nota: str) -> str:
    """Agrega una tarjeta. Requiere id (slug único), proyecto, titulo y columna; el resto como en editar_tarjeta."""
    return json.dumps(tb.agregar(tarjeta, nota, QUIEN), ensure_ascii=False, indent=1)


@mcp.custom_route("/", methods=["GET"])
async def pagina(_: Request) -> HTMLResponse:
    return HTMLResponse(tb.render_html(tb.cargar()))


@mcp.custom_route("/salud", methods=["GET"])
async def salud(_: Request) -> JSONResponse:
    return JSONResponse({"ok": True, "app": "kanban-center", "tarjetas": len(tb.cargar()["tarjetas"])})


class Guardia:
    """Solo hosts locales; /mcp exige el token (Authorization: Bearer <token>, o x-api-key)."""

    def __init__(self, app, clave: str):
        self.app, self.clave = app, clave

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        h = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
        if h.get("host") not in HOSTS:
            return await JSONResponse({"error": "host no permitido"}, 403)(scope, receive, send)
        if scope["path"].startswith("/mcp"):
            dado = h.get("authorization", "").removeprefix("Bearer ").strip() or h.get("x-api-key", "")
            if not hmac.compare_digest(dado.encode(), self.clave.encode()):
                return await JSONResponse({"error": "token inválido"}, 401)(scope, receive, send)
        return await self.app(scope, receive, send)


if __name__ == "__main__":
    clave = token()
    app = mcp.streamable_http_app(
        host="127.0.0.1",
        transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=True, allowed_hosts=HOSTS,
                                                     allowed_origins=[f"http://{h}" for h in HOSTS]))
    vigilar_padre()
    print(f"Kanban Center: http://127.0.0.1:{PUERTO}/  (datos en {tb.ARCHIVO})", flush=True)
    uvicorn.run(Guardia(app, clave), host="127.0.0.1", port=PUERTO, log_level="warning",
                timeout_graceful_shutdown=3)
