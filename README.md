# Kanban Center

Un tablero kanban para el Mac con todo lo que tienes en curso: qué está bloqueado y por qué, y qué te trae plata más rápido. Lo ves en una app propia y lo pueden leer y mover **Claude Code** u otros asistentes por **MCP**.

- **La app** (`Kanban Center.app`, en Swift): muestra el tablero. Al abrirla, arranca sola su servidor (sin Terminal) y al cerrarla lo apaga.
- **El servidor** (`servidor/`, en Python): guarda el tablero y ofrece el MCP. Solo escucha en `127.0.0.1`, así que nada sale de tu Mac.
- **Tus datos** viven fuera del repo, en `~/.kanban-center/` (puedes cambiar la carpeta con la variable `TABLERO_DIR`). El archivo `tablero.json` nunca se sube a git.

## Requisitos

- **macOS 14 (Sonoma) o más nuevo**, en Apple Silicon o Intel.
- **Herramientas de línea de comandos de Xcode**, para compilar la app y para usar git: `xcode-select --install`.
- **Python 3.10 o superior.** El `python3` que trae macOS es la 3.9 y no sirve. Instálalo desde [python.org](https://www.python.org/downloads/) o con `brew install python`. Si tienes [`uv`](https://docs.astral.sh/uv/), la app lo usa para bajar Python sola.
- **Opcional:** [Claude Code](https://claude.com/claude-code), si quieres que Claude lea y mueva tus tarjetas.

## 1. Clonar y compilar

```bash
git clone https://github.com/kevinbrandev/kanban-center.git ~/kanban-center
cd ~/kanban-center
./compilar.sh --instalar
```

`compilar.sh` deja la app en `build/`. Con `--instalar`, además la copia a `/Applications/Kanban Center.app`.

## 2. Abrir la app

Abre **Kanban Center** desde Aplicaciones o con Spotlight.

- **La primera vez** muestra «Preparando…». En ese momento crea su entorno de Python en `~/.kanban-center/.venv` e instala lo que necesita. Tarda uno o dos minutos y necesita internet.
  - También crea el token del MCP y lo guarda en el **Llavero** de macOS.
  - Por último, crea tu tablero con **3 tarjetas de ejemplo**.
- **Las siguientes veces** solo arranca el servidor, en un par de segundos.
- **Al cerrar la app**, el servidor se apaga de forma ordenada.

La barra de la ventana muestra el estado del MCP:

| Indicador | Qué significa |
|---|---|
| ● MCP conectado a Claude | El servidor y el MCP responden, y Claude Code ya está conectado. |
| ● MCP listo · Claude sin conectar | El MCP funciona, pero falta conectar Claude Code (paso 3). |
| ● Claude apunta a otro puerto | Claude Code se conectó con otro puerto. Vuelve a hacer el paso 3. |

### Puertos

La app usa el puerto **4791**.

- Si ya hay un servidor de Kanban Center en ese puerto, lo reutiliza. Por ejemplo, uno que arrancaste desde Terminal. En ese caso no lo apaga al salir.
- Si el puerto lo ocupa otro programa, usa el **puerto alterno** (4792).

Ambos se cambian en `~/.kanban-center/config.json`:

```json
{ "puerto": 4791, "puerto_alterno": 4792 }
```

Si cambias de puerto, vuelve a conectar Claude Code (paso 3).

## 3. Conectar Claude Code (MCP)

Con la app abierta, elige una de estas dos formas:

- Desde la app: **Conexiones** (⌘K) → **Conectar con Claude Code**.
- Desde Terminal:

  ```bash
  ./conectar_claude.sh
  ```

Esto registra el servidor MCP `kanban-center` para todas tus sesiones de Claude Code. El token no queda escrito en la configuración de Claude: Claude se lo pide al Llavero en cada conexión.

Para comprobarlo, corre `claude mcp get kanban-center`; debe decir «Connected». En las sesiones de Claude Code que abras después tendrás estas herramientas:

| Herramienta | Para qué |
|---|---|
| `ver_tablero` | Resumen y página del tablero. |
| `listar_tarjetas` | Tarjetas en JSON, filtrables por columna o proyecto. |
| `agregar_tarjeta` | Crea una tarjeta. |
| `mover_tarjeta` | Cambia una tarjeta de columna. |
| `editar_tarjeta` | Cambia campos de una tarjeta. |

El MCP funciona mientras la app esté abierta. Si quieres tenerlo sin abrir la app, deja corriendo `./arrancar_servidor.sh` en una Terminal.

**Otros clientes MCP** (por ejemplo Nod): en **Conexiones** están la URL (`http://127.0.0.1:4791/mcp`) y un botón para copiar el token (tipo Bearer).

## 4. Agregar tarjetas

**La forma fácil: pídeselo a Claude Code.** Por ejemplo: «agrega al tablero una tarjeta en Por hacer: llamar al contador, proyecto impuestos». También le puedes pedir: «mueve la cotización a En curso».

**Desde Terminal**, con el CLI. Corre estos comandos en la carpeta del repo y con la app abierta, o al menos con el entorno ya preparado:

```bash
PY=~/.kanban-center/.venv/bin/python
$PY servidor/tablero.py agregar '{"id":"llamar-contador","proyecto":"impuestos","titulo":"Llamar al contador","columna":"por_hacer"}' "nota: por qué la agrego"
$PY servidor/tablero.py mover llamar-contador en_curso "ya lo llamé"
$PY servidor/tablero.py ver
```

**A mano:** edita `~/.kanban-center/tablero.json`. Es JSON; usa como guía `servidor/tablero.example.json`.

Cada tarjeta lleva estos campos:

| Campo | Qué es |
|---|---|
| `id` | Obligatorio. Único, sin espacios. |
| `proyecto` | Obligatorio. |
| `titulo` | Obligatorio. |
| `columna` | Obligatorio. Una de: `por_hacer`, `bloqueado`, `en_curso`, `esperando`, `hecho`. |
| `bloqueo` | Opcional: `{motivo, destraba, tipo}`. `tipo` es uno de: `decision`, `inversion`, `riesgo`, `tercero`, `tecnico`, `tiempo`. |
| `dinero` | Opcional: `{monto, cuando, probabilidad, razon}`. `cuando` es `días`, `semanas`, `meses` o `incierto`; `probabilidad` es `alta`, `media` o `baja`. |
| `inversion` | Opcional: `{monto, en_que}`. |
| `siguiente_paso` | Opcional. |
| `dueno` | Opcional. |
| `prioridad_manual` | Opcional. `1` es lo primero. |

El número de cada tarjeta es el **puntaje de plata** (0-100): probabilidad de cobrar × rapidez del cobro.

## Archivos

| Archivo | Para qué |
|---|---|
| `Sources/main.swift`, `Info.plist` | La app. |
| `compilar.sh` | Compila la app y mete el servidor dentro de ella. |
| `servidor/servidor.py` | Servidor web y MCP. |
| `servidor/tablero.py` | Lógica del tablero y CLI. |
| `servidor/tablero.example.json` | Las tarjetas de ejemplo. |
| `arrancar_servidor.sh` | Prepara el entorno y arranca el servidor. La app lo usa; también sirve desde Terminal. |
| `conectar_claude.sh` | Conecta Claude Code al MCP. |
| `cabeceras_mcp.sh` | Le da el token a Claude Code. |
| `hacer_icono.py`, `icono_kanban.png` | El ícono. Para regenerarlo: `python3 hacer_icono.py`, con Pillow. |

## Problemas comunes

- **«Necesita Python 3.10 o superior»:** instala Python (ver Requisitos) y pulsa **Reintentar**.
- **El tablero no carga:** mira `~/.kanban-center/servidor.log` (menú **Tablero → Abrir carpeta de datos**).
- **Empezar de cero:** cierra la app y borra `~/.kanban-center/`. Esto borra tus tarjetas. Si además quieres un token nuevo, borra el ítem `kanban-center-mcp` en Acceso a Llaveros.
