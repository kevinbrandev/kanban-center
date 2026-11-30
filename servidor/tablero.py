"""Kanban Center: tablero kanban con todo lo que tienes en curso, qué lo bloquea y qué trae plata más rápido.

- Fuente de verdad: $TABLERO_DIR/tablero.json (por defecto ~/.kanban-center/tablero.json). Lo leen y lo
  escriben el MCP (servidor.py) y este CLI. Toda escritura pasa por _escribir(), con candado.
- Prioridad: puntaje 0-100 = probabilidad de cobrar x rapidez del cobro (ver PUNTAJE). Se puede
  forzar con "prioridad_manual" (1 = lo primero).

CLI (desde la carpeta del repo, con el python del venv):
  .venv/bin/python servidor/tablero.py ver [--proyecto X]
  .venv/bin/python servidor/tablero.py mover <id> <columna> "nota"
  .venv/bin/python servidor/tablero.py editar <id> '<json con los campos a cambiar>' "nota"
  .venv/bin/python servidor/tablero.py agregar '<json de la tarjeta>' "nota"
  .venv/bin/python servidor/tablero.py html <salida.html>
"""
from __future__ import annotations

import datetime as dt
import fcntl
import html
import json
import os
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

CARPETA = Path(os.environ.get("TABLERO_DIR") or "~/.kanban-center").expanduser()
ARCHIVO = CARPETA / "tablero.json"
CANDADO = CARPETA / ".tablero.lock"

COLUMNAS = [  # Por hacer a la izquierda del todo y Bloqueado justo a su derecha
    ("por_hacer", "Por hacer"),
    ("bloqueado", "Bloqueado"),
    ("en_curso", "En curso"),
    ("esperando", "Esperando a otro"),
    ("hecho", "Hecho"),
]
NOMBRE_COLUMNA = dict(COLUMNAS)
TIPOS_BLOQUEO = {
    "decision": "Decisión tuya",
    "inversion": "Falta inversión",
    "riesgo": "Riesgo",
    "tercero": "Depende de otro",
    "tecnico": "Técnico",
    "tiempo": "Falta tiempo",
}
PROBABILIDAD = {"alta": 0.7, "media": 0.4, "baja": 0.15}
RAPIDEZ = {"días": 1.0, "dias": 1.0, "semanas": 0.6, "meses": 0.25, "incierto": 0.15}
PUNTAJE = "probabilidad (alta 0,7 · media 0,4 · baja 0,15 · sin dato 0,25) × rapidez (días 1 · semanas 0,6 · meses 0,25 · incierto 0,15 · sin dato 0,2) × 100"
CAMPOS_EDITABLES = {"titulo", "proyecto", "columna", "bloqueo", "inversion", "dinero", "siguiente_paso",
                    "dueno", "prioridad_manual", "nota_confianza"}


def ahora() -> str:
    return dt.datetime.now().astimezone().isoformat(timespec="minutes")


@contextmanager
def candado():
    CARPETA.mkdir(parents=True, exist_ok=True)
    with open(CANDADO, "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)


def cargar() -> dict:
    if not ARCHIVO.exists():
        return {"actualizado": None, "tarjetas": [], "historial": []}
    return json.loads(ARCHIVO.read_text(encoding="utf-8"))


def _escribir(tablero: dict) -> None:
    CARPETA.mkdir(parents=True, exist_ok=True)
    tablero["actualizado"] = ahora()
    fd, tmp = tempfile.mkstemp(dir=CARPETA, prefix=".tablero-", suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(tablero, f, ensure_ascii=False, indent=2)
    os.replace(tmp, ARCHIVO)


def _anotar(tablero: dict, quien: str, que: str) -> None:
    tablero.setdefault("historial", []).append({"cuando": ahora(), "quien": quien, "que": que})
    tablero["historial"] = tablero["historial"][-300:]


def _buscar(tablero: dict, id_: str) -> dict:
    for t in tablero["tarjetas"]:
        if t.get("id") == id_:
            return t
    raise KeyError(f"No existe la tarjeta '{id_}'.")


def mover(id_: str, columna: str, nota: str, quien: str) -> dict:
    if columna not in NOMBRE_COLUMNA:
        raise ValueError(f"Columna inválida: {columna}. Usa una de {list(NOMBRE_COLUMNA)}.")
    with candado():
        tab = cargar()
        t = _buscar(tab, id_)
        antes = t.get("columna")
        t["columna"] = columna
        if columna != "bloqueado" and antes == "bloqueado":
            t["bloqueo_anterior"] = t.get("bloqueo")
            t["bloqueo"] = None
        t["modificado"] = ahora()
        _anotar(tab, quien, f"{id_}: {antes} → {columna}. {nota}".strip())
        _escribir(tab)
        return t


def editar(id_: str, cambios: dict, nota: str, quien: str) -> dict:
    malos = set(cambios) - CAMPOS_EDITABLES
    if malos:
        raise ValueError(f"Campos no editables: {sorted(malos)}. Editables: {sorted(CAMPOS_EDITABLES)}.")
    if "columna" in cambios and cambios["columna"] not in NOMBRE_COLUMNA:
        raise ValueError(f"Columna inválida: {cambios['columna']}.")
    with candado():
        tab = cargar()
        t = _buscar(tab, id_)
        t.update(cambios)
        t["modificado"] = ahora()
        _anotar(tab, quien, f"{id_}: editó {', '.join(sorted(cambios))}. {nota}".strip())
        _escribir(tab)
        return t


def agregar(tarjeta: dict, nota: str, quien: str) -> dict:
    for campo in ("id", "proyecto", "titulo", "columna"):
        if not tarjeta.get(campo):
            raise ValueError(f"Falta el campo '{campo}'.")
    if tarjeta["columna"] not in NOMBRE_COLUMNA:
        raise ValueError(f"Columna inválida: {tarjeta['columna']}.")
    with candado():
        tab = cargar()
        if any(t.get("id") == tarjeta["id"] for t in tab["tarjetas"]):
            raise ValueError(f"Ya existe una tarjeta con id '{tarjeta['id']}'.")
        tarjeta = {**tarjeta, "creada": ahora(), "modificado": ahora()}
        tab["tarjetas"].append(tarjeta)
        _anotar(tab, quien, f"{tarjeta['id']}: nueva en {tarjeta['columna']}. {nota}".strip())
        _escribir(tab)
        return tarjeta


def puntaje(t: dict) -> int:
    d = t.get("dinero") or {}
    p = PROBABILIDAD.get((d.get("probabilidad") or "").lower(), 0.25)
    r = RAPIDEZ.get((d.get("cuando") or "").lower(), 0.2)
    return round(100 * p * r)


def orden(t: dict) -> tuple:
    manual = t.get("prioridad_manual")
    return (0 if manual else 1, manual or 0, -puntaje(t), t.get("titulo", ""))


def resumen(tablero: dict, proyecto: str | None = None) -> str:
    ts = [t for t in tablero["tarjetas"] if not proyecto or t.get("proyecto") == proyecto]
    abiertas = [t for t in ts if t.get("columna") != "hecho"]
    lineas = [f"Tablero actualizado {tablero.get('actualizado')}. "
              + " · ".join(f"{n}: {sum(1 for t in ts if t.get('columna') == c)}" for c, n in COLUMNAS)]
    lineas.append("\nLo que más probable y rápido trae plata (abiertas):")
    for t in sorted(abiertas, key=orden)[:5]:
        d = t.get("dinero") or {}
        lineas.append(f"- [{puntaje(t)}] {t.get('titulo')} ({t.get('proyecto')}) — {NOMBRE_COLUMNA.get(t.get('columna'))}"
                      f"; plata: {d.get('monto') or 'sin monto'}, {d.get('cuando') or 'sin fecha'}, prob. {d.get('probabilidad') or 'sin dato'}")
    bloq = [t for t in ts if t.get("columna") == "bloqueado"]
    lineas.append(f"\nBloqueadas ({len(bloq)}):")
    for t in sorted(bloq, key=orden):
        b = t.get("bloqueo") or {}
        lineas.append(f"- {t.get('titulo')} ({t.get('proyecto')}) — {TIPOS_BLOQUEO.get(b.get('tipo'), b.get('tipo') or 'sin tipo')}: "
                      f"{b.get('motivo') or 'sin motivo'}. Destraba: {b.get('destraba') or '—'}")
    return "\n".join(lineas)


# ---------- página HTML autocontenida (la muestran la app y el navegador) ----------

COLORES = ["#2563eb", "#16a34a", "#d97706", "#9333ea", "#dc2626", "#0891b2", "#4f46e5", "#be185d",
           "#65a30d", "#0d9488", "#7c3aed", "#ea580c", "#475569"]


def _e(x) -> str:
    return html.escape("" if x is None else str(x))


def _tarjeta_html(t: dict, color: str) -> str:
    b = t.get("bloqueo") or {}
    d = t.get("dinero") or {}
    inv = t.get("inversion") or {}
    partes = [f'<div class="chip" style="--c:{color}">{_e(t.get("proyecto"))}</div>',
              f'<span class="pt" title="Puntaje de plata: {_e(PUNTAJE)}">{puntaje(t)}</span>']
    if t.get("prioridad_manual"):
        partes.append(f'<span class="pm" title="Prioridad que pusiste tú">P{_e(t.get("prioridad_manual"))}</span>')
    cuerpo = [f'<div class="top">{"".join(partes)}</div>', f'<h3>{_e(t.get("titulo"))}</h3>']
    if b:
        cuerpo.append(f'<div class="bloq"><b>{_e(TIPOS_BLOQUEO.get(b.get("tipo"), b.get("tipo") or "Bloqueo"))}:</b> {_e(b.get("motivo"))}'
                      + (f'<div class="dest">Destraba: {_e(b.get("destraba"))}</div>' if b.get("destraba") else "") + "</div>")
    if inv.get("monto") or inv.get("en_que"):
        cuerpo.append(f'<div class="inv">Inversión: {_e(inv.get("monto") or "¿?")} — {_e(inv.get("en_que"))}</div>')
    if d.get("monto") or d.get("cuando") or d.get("probabilidad"):
        cuerpo.append(f'<div class="plata">Plata: {_e(d.get("monto") or "monto ¿?")} · {_e(d.get("cuando") or "¿cuándo?")} · prob. {_e(d.get("probabilidad") or "¿?")}'
                      + (f'<div class="razon">{_e(d.get("razon"))}</div>' if d.get("razon") else "") + "</div>")
    if t.get("siguiente_paso"):
        cuerpo.append(f'<div class="sig">→ {_e(t.get("siguiente_paso"))}</div>')
    pie = f'{_e(t.get("dueno") or "")}'
    if t.get("nota_confianza"):
        pie += f' · <span class="conf" title="{_e(t.get("nota_confianza"))}">(estimado)</span>'
    cuerpo.append(f'<div class="pie">{pie}</div>')
    return (f'<article class="card" data-p="{_e(t.get("proyecto"))}" data-col="{_e(t.get("columna"))}">'
            + "".join(cuerpo) + "</article>")


def render_html(tablero: dict, proyecto: str | None = None) -> str:
    ts = [t for t in tablero["tarjetas"] if not proyecto or t.get("proyecto") == proyecto]
    proyectos = sorted({t.get("proyecto") or "sin proyecto" for t in ts})
    color = {p: COLORES[i % len(COLORES)] for i, p in enumerate(proyectos)}
    abiertas = sorted([t for t in ts if t.get("columna") != "hecho"], key=orden)
    foco = "".join(f'<li><span class="pt">{puntaje(t)}</span> <b>{_e(t.get("titulo"))}</b> '
                   f'<span class="muted">· {_e(t.get("proyecto"))} · {_e(NOMBRE_COLUMNA.get(t.get("columna")))}</span></li>'
                   for t in abiertas[:5])
    frenos: dict[str, list] = {}
    for t in ts:
        if t.get("columna") == "bloqueado":
            frenos.setdefault((t.get("bloqueo") or {}).get("tipo") or "sin tipo", []).append(t)
    def corto(x, n=58):
        x = x or ""
        return x if len(x) <= n else x[:n].rsplit(" ", 1)[0] + "…"
    frenos_html = "".join(
        f'<li><b>{_e(TIPOS_BLOQUEO.get(k, k))}: {len(v)}</b> <span class="muted">— '
        + "; ".join(_e(corto(t.get("titulo"))) for t in sorted(v, key=orden)[:3])
        + (f"; y {len(v) - 3} más" if len(v) > 3 else "") + "</span></li>"
        for k, v in sorted(frenos.items(), key=lambda kv: -len(kv[1])))
    columnas = []
    for c, n in COLUMNAS:
        tarjetas = sorted([t for t in ts if t.get("columna") == c], key=orden)
        columnas.append(f'<section class="col" data-c="{c}"><h2>{_e(n)} <span class="n">{len(tarjetas)}</span></h2>'
                        + "".join(_tarjeta_html(t, color.get(t.get("proyecto") or "sin proyecto", "#475569")) for t in tarjetas)
                        + "</section>")
    filtros = '<button class="f on" data-p="">Todos</button>' + "".join(
        f'<button class="f" data-p="{_e(p)}" style="--c:{color[p]}">{_e(p)}</button>' for p in proyectos)
    return f"""<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Kanban Center</title>
<style>
:root{{--bg:#ececec;--card:#fff;--ink:#141414;--muted:#6b6b6b;--line:#d4d4d4}}
*{{box-sizing:border-box}} body{{margin:0;font:14px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,sans-serif;background:var(--bg);color:var(--ink)}}
header{{padding:16px 18px 8px}} h1{{margin:0;font-size:19px}} .muted{{color:var(--muted)}}
.res{{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:10px;padding:8px 18px}}
.box{{background:var(--card);border:1.5px solid var(--ink);border-radius:12px;padding:10px 12px}} .box h4{{margin:0 0 6px;font-size:13px;text-transform:uppercase;letter-spacing:.04em}}
.box ul{{margin:0;padding-left:16px}} .box li{{margin:3px 0}}
.bar{{display:flex;flex-wrap:wrap;gap:6px;align-items:center;padding:8px 18px}}
.f{{border:1.5px solid var(--c,var(--ink));background:#fff;color:var(--ink);border-radius:999px;padding:3px 10px;font-size:12px;cursor:pointer}}
.f.on{{background:var(--c,var(--ink));color:#fff}} input{{border:1.5px solid var(--line);border-radius:8px;padding:5px 9px;min-width:180px;font:inherit}}
.board{{display:grid;grid-auto-flow:column;grid-auto-columns:minmax(270px,1fr);gap:12px;padding:8px 18px 24px;overflow-x:auto;align-items:start}}
.col{{background:#f6f6f6;border:1px solid var(--line);border-radius:14px;padding:10px}}
.col[data-c=bloqueado]{{background:#fff1f1;border-color:#f3b4b4}}
.col h2{{margin:2px 4px 10px;font-size:14px;display:flex;justify-content:space-between}} .n{{color:var(--muted);font-weight:500}}
.card{{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:9px 10px;margin-bottom:9px;box-shadow:0 1px 0 rgba(0,0,0,.04)}}
.card h3{{margin:6px 0 4px;font-size:14px;line-height:1.3}}
.top{{display:flex;gap:6px;align-items:center}} .chip{{background:var(--c);color:#fff;border-radius:6px;padding:1px 7px;font-size:11px;font-weight:600}}
.pt{{margin-left:auto;border:1.5px solid var(--ink);border-radius:999px;min-width:28px;text-align:center;font-size:11px;font-weight:700;padding:0 6px}}
.pm{{background:var(--ink);color:#fff;border-radius:6px;font-size:11px;padding:0 6px}}
.bloq{{background:#fde8e8;border-left:3px solid #dc2626;padding:5px 7px;border-radius:6px;margin:5px 0;font-size:13px}}
.dest{{color:#7f1d1d;margin-top:3px;font-size:12px}} .inv{{background:#fff7e0;border-left:3px solid #d97706;padding:4px 7px;border-radius:6px;margin:5px 0;font-size:12.5px}}
.plata{{background:#eaf7ee;border-left:3px solid #16a34a;padding:4px 7px;border-radius:6px;margin:5px 0;font-size:12.5px}} .razon{{color:var(--muted);font-size:12px}}
.sig{{font-size:12.5px;margin-top:4px}} .pie{{color:var(--muted);font-size:11.5px;margin-top:6px}} .conf{{color:#b45309;cursor:help}}
.col[data-c=hecho] .card{{opacity:.65}}
</style></head><body>
<header><h1>Kanban Center{(" · " + _e(proyecto)) if proyecto else ""}</h1>
<div class="muted">Actualizado {_e(tablero.get("actualizado"))} · el número en cada tarjeta es el puntaje de plata (más alto = más probable y más rápido)</div></header>
<div class="res"><div class="box"><h4>Lo que más rápido trae plata</h4><ul>{foco or "<li>Nada abierto</li>"}</ul></div>
<div class="box"><h4>Qué te está frenando</h4><ul>{frenos_html or "<li>Nada bloqueado</li>"}</ul></div></div>
<div class="bar">{filtros}<input id="q" placeholder="Buscar…"></div>
<main class="board">{"".join(columnas)}</main>
<script>
let p="";const q=document.getElementById("q");
function aplicar(){{const t=q.value.toLowerCase();document.querySelectorAll(".card").forEach(c=>{{c.style.display=((!p||c.dataset.p===p)&&(!t||c.textContent.toLowerCase().includes(t)))?"":"none"}});
document.querySelectorAll(".col").forEach(col=>{{col.querySelector(".n").textContent=[...col.querySelectorAll(".card")].filter(c=>c.style.display!=="none").length}})}}
document.querySelectorAll(".f").forEach(b=>b.onclick=()=>{{document.querySelectorAll(".f").forEach(x=>x.classList.remove("on"));b.classList.add("on");p=b.dataset.p;aplicar()}});
q.oninput=aplicar;
</script></body></html>"""


def _cli(argv: list[str]) -> None:
    quien = os.environ.get("TABLERO_QUIEN", "cli")
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return
    cmd, args = argv[0], argv[1:]
    if cmd == "ver":
        proy = args[1] if len(args) > 1 and args[0] == "--proyecto" else None
        print(resumen(cargar(), proy))
    elif cmd == "mover":
        print(json.dumps(mover(args[0], args[1], args[2] if len(args) > 2 else "", quien), ensure_ascii=False, indent=1))
    elif cmd == "editar":
        print(json.dumps(editar(args[0], json.loads(args[1]), args[2] if len(args) > 2 else "", quien), ensure_ascii=False, indent=1))
    elif cmd == "agregar":
        print(json.dumps(agregar(json.loads(args[0]), args[1] if len(args) > 1 else "", quien), ensure_ascii=False, indent=1))
    elif cmd == "html":
        Path(args[0]).write_text(render_html(cargar()), encoding="utf-8")
        print(args[0])
    else:
        sys.exit(f"Comando desconocido: {cmd}. Usa --help.")


if __name__ == "__main__":
    _cli(sys.argv[1:])
