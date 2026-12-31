"""
Herramientas del agente.

Cada herramienta es un endpoint de la API, que a su vez es una
funcion/vista/procedimiento de PostgreSQL. El LLM nunca ve SQL ni
tiene acceso directo a la base: solo puede hacer lo que esta lista
permite, y cada operacion se valida en la base.

Tres decisiones para que alcance con un modelo pequeno (o con poca
cuota):

1. El modelo se refiere a las cosas como lo hace el usuario ("el
   taller de redes") o con el id corto que ve entre corchetes. La base
   resuelve la referencia. No tiene que listar primero para copiar un
   UUID: una llamada al modelo menos por cada accion.
2. Los resultados vuelven como texto compacto, no como JSON crudo: la
   mitad de tokens y mucho mas faciles de leer para un modelo chico.
3. Las fechas son locales y sin zona ("2026-11-20T15:00"). La base
   sabe que es Bogota.
"""

import difflib
import os
import re
from datetime import date, datetime, timedelta
from typing import Any
from urllib.parse import quote
from zoneinfo import ZoneInfo

import httpx

API = os.environ.get("API_URL", "http://api:8000")
TZ = ZoneInfo("America/Bogota")
MAX_RESULTADO = int(os.environ.get("MAX_RESULTADO_CHARS", "5000"))

_http = httpx.Client(base_url=API, timeout=60)

DIAS = ["lun", "mar", "mie", "jue", "vie", "sab", "dom"]


# =============================================================
# Definicion de las herramientas (lo que ve el modelo)
# =============================================================

def _s(desc: str = "") -> dict:
    return {"type": "string", "description": desc} if desc else {"type": "string"}


def _i(desc: str = "") -> dict:
    return {"type": "integer", "description": desc} if desc else {"type": "integer"}


FECHA = "YYYY-MM-DD"
HORA = "YYYY-MM-DDTHH:MM"
TIPOS_TAREA = ["parcial", "quiz", "taller", "proyecto", "lectura",
               "entrega", "exposicion", "pendiente", "personal"]

TOOLS = [
    {"name": "agenda",
     "description": "Clases, eventos, entregas y sesiones de estudio entre dos fechas. "
                    "Para 'que tengo hoy' o 'como viene la semana'.",
     "parameters": {"type": "object", "properties": {
         "desde": _s(FECHA), "hasta": _s(FECHA + ". Omitir para un solo dia.")},
         "required": ["desde"]}},

    {"name": "listar_pendientes",
     "description": "Tareas abiertas ordenadas por urgencia, con su id.",
     "parameters": {"type": "object", "properties": {
         "materia": _s("Nombre de la materia como lo dijo el usuario"), "limite": _i()},
         "required": []}},

    {"name": "crear_tarea",
     "description": "Registra un pendiente, parcial, taller, proyecto o entrega.",
     "parameters": {"type": "object", "properties": {
         "titulo": _s(),
         "materia": _s("Nombre de la materia como lo dijo el usuario. Omitir si es personal."),
         "tipo": {"type": "string", "enum": TIPOS_TAREA},
         "fecha_limite": _s(f"{FECHA} o {HORA}"),
         "esfuerzo_est_min": _i("Minutos, SOLO si el usuario dice cuanto le toma. Si no, omitir: "
                                "se calcula con su historial."),
         "prioridad": _i("1 baja a 5 critica"),
         "peso_nota": {"type": "number", "description": "Porcentaje de la nota"},
         "descripcion": _s(),
         "proyecto": _s("Titulo o id del proyecto padre, si es una subtarea")},
         "required": ["titulo"]}},

    {"name": "completar_tarea",
     "description": "Marca una tarea como hecha.",
     "parameters": {"type": "object", "properties": {
         "tarea": _s("Titulo o id de la tarea"),
         "minutos_reales": _i("Cuanto tardo de verdad, si lo dice")},
         "required": ["tarea"]}},

    {"name": "editar_tarea",
     "description": "Cambia una tarea existente: mover la fecha, prioridad, esfuerzo, "
                    "cancelarla o reabrirla. Pasa solo lo que cambia.",
     "parameters": {"type": "object", "properties": {
         "tarea": _s("Titulo o id de la tarea"),
         "titulo": _s("Nuevo titulo"),
         "fecha_limite": _s(f"{FECHA} o {HORA}"),
         "prioridad": _i("1 a 5"),
         "esfuerzo_est_min": _i(),
         "peso_nota": {"type": "number"},
         "estado": {"type": "string", "enum": ["pendiente", "en_progreso", "cancelada"]},
         "descripcion": _s()},
         "required": ["tarea"]}},

    {"name": "poner_nota",
     "description": "Anota la nota que saco en una evaluacion ya creada: 'me saque 4.2 en el "
                    "parcial de redes'. Responde como queda la materia. Si la nota no ha salido y "
                    "solo dice cuanto cree que saco, esperada=true.",
     "parameters": {"type": "object", "properties": {
         "evaluacion": _s("Titulo o id de la tarea, con la materia si la dijo"),
         "nota": {"type": "number", "description": "De 0 a 5"},
         "esperada": {"type": "boolean", "description": "true si es la que cree o espera, no la real"},
         "peso_nota": {"type": "number", "description": "Porcentaje, solo si lo dice"}},
         "required": ["evaluacion", "nota"]}},

    {"name": "mis_notas",
     "description": "Como va en las materias: nota actual, cuanto necesita en lo que falta para "
                    "pasar y para su meta, y cual esta en riesgo.",
     "parameters": {"type": "object", "properties": {
         "materia": _s("Nombre de la materia como lo dijo el usuario. Omitir para todas.")},
         "required": []}},

    {"name": "programa_materia",
     "description": "El programa de una materia: unidades y puntos, cuales se han visto en clase, "
                    "que falta por ver y como se evalua (porcentajes y semanas).",
     "parameters": {"type": "object", "properties": {
         "materia": _s("Nombre de la materia como lo dijo el usuario")},
         "required": ["materia"]}},

    {"name": "mi_semana",
     "description": "Balance de la semana: cuanto estudio, sesiones cumplidas, preguntas acertadas, "
                    "que le falla y que conviene cambiar. Para 'como me fue esta semana'.",
     "parameters": {"type": "object", "properties": {
         "fecha": _s(f"Un dia de esa semana, {FECHA}. Omitir para la actual o la que acaba de terminar.")},
         "required": []}},

    {"name": "crear_evento",
     "description": "Agrega un evento con hora (cita, reunion, viaje). Bloquea ese tiempo.",
     "parameters": {"type": "object", "properties": {
         "titulo": _s(), "inicio": _s(HORA), "fin": _s(HORA),
         "tipo": {"type": "string", "enum": [
             "personal", "academico", "trabajo", "salud", "viaje", "otro"]},
         "ubicacion": _s(), "materia": _s()},
         "required": ["titulo", "inicio", "fin"]}},

    {"name": "editar_evento",
     "description": "Mueve, corrige o elimina un evento. Si solo pasas inicio, conserva la duracion.",
     "parameters": {"type": "object", "properties": {
         "evento": _s("Titulo o id del evento"),
         "inicio": _s(HORA), "fin": _s(HORA), "titulo": _s(), "ubicacion": _s(),
         "eliminar": {"type": "boolean", "description": "true para borrarlo"}},
         "required": ["evento"]}},

    {"name": "huecos_libres",
     "description": "Tiempo libre entre dos fechas, descontando clases, eventos y estudio ya "
                    "agendado. Llamala SIEMPRE antes de proponer un horario.",
     "parameters": {"type": "object", "properties": {
         "desde": _s(FECHA), "hasta": _s(FECHA), "min_minutos": _i("Por defecto 45")},
         "required": ["desde", "hasta"]}},

    {"name": "agendar_sesion",
     "description": "Reserva un bloque de estudio para una tarea o un tema. Si choca con algo, "
                    "el error dice con que: reintenta en otro hueco.",
     "parameters": {"type": "object", "properties": {
         "inicio": _s(HORA), "fin": _s(HORA),
         "tarea": _s("Titulo o id de la tarea"),
         "tema": _s("Nombre o id del tema, si es repaso"),
         "motivo": _s()},
         "required": ["inicio", "fin"]}},

    {"name": "marcar_sesion",
     "description": "Registra que una sesion de estudio se hizo o no. El id sale de agenda.",
     "parameters": {"type": "object", "properties": {
         "sesion": _s("id de la sesion"),
         "estado": {"type": "string", "enum": ["completada", "omitida"]},
         "minutos": _i("Minutos reales estudiados")},
         "required": ["sesion", "estado"]}},

    {"name": "planificar",
     "description": "Reparte las tareas abiertas en los huecos libres segun urgencia y devuelve "
                    "el plan como PROPUESTA (aun no agendado). Por defecto, 14 dias desde hoy.",
     "parameters": {"type": "object", "properties": {
         "desde": _s(FECHA), "hasta": _s(FECHA)}, "required": []}},

    {"name": "confirmar_plan",
     "description": "Agenda las sesiones propuestas por planificar. SOLO si el usuario acaba de "
                    "aprobar el plan.",
     "parameters": {"type": "object", "properties": {
         "desde": _s(FECHA), "hasta": _s(FECHA)}, "required": []}},

    {"name": "buscar_en_clases",
     "description": "Busca lo que se dijo en clase y lo que dicen las diapositivas, talleres, "
                    "parciales, codigo (Python, SQL, ensamblador, VHDL) y circuitos de Logisim "
                    "sobre algo. Devuelve fragmentos con materia, fecha y minuto, o con archivo "
                    "y pagina o linea.",
     "parameters": {"type": "object", "properties": {
         "consulta": _s("Lo que se busca, con palabras clave"),
         "materia": _s("Nombre de la materia como lo dijo el usuario, para acotar. Opcional."),
         "limite": _i("Fragmentos a traer. Por defecto 5")},
         "required": ["consulta"]}},

    {"name": "clases_recientes",
     "description": "Clases registradas con su tema y resumen. Para 'que vimos la ultima clase de X'.",
     "parameters": {"type": "object", "properties": {
         "materia": _s(), "desde": _s(FECHA), "hasta": _s(FECHA),
         "limite": _i("Por defecto 3")}, "required": []}},

    {"name": "buscar_materiales",
     "description": "Archivos de la carpeta del semestre (diapositivas, parciales, talleres, "
                    "codigo). Devuelve la ruta.",
     "parameters": {"type": "object", "properties": {
         "texto": _s("Parte del nombre"), "materia": _s(),
         "tipo": {"type": "string", "enum": [
             "documento", "diapositivas", "video", "audio", "codigo",
             "evaluacion", "taller", "otro"]}}, "required": []}},

    {"name": "temas_a_repasar",
     "description": "Temas vistos en clase que llevan mas tiempo sin repasarse.",
     "parameters": {"type": "object", "properties": {"materia": _s()}, "required": []}},

    {"name": "mapa_de_tema",
     "description": "Mapa de un tema: en que clases se vio, con que otros temas va y con que "
                    "temas de OTRAS materias se conecta.",
     "parameters": {"type": "object", "properties": {"tema": _s("Nombre del tema")},
                    "required": ["tema"]}},

    {"name": "que_repasar_para",
     "description": "Temas, clases y materiales que entran en un parcial, quiz o entrega "
                    "ya registrado.",
     "parameters": {"type": "object", "properties": {
         "tarea": _s("Titulo o id de la evaluacion")}, "required": ["tarea"]}},

    # --- Grafo de prerrequisitos (Neo4j) ---
    {"name": "ruta_de_aprendizaje",
     "description": "Que hay que entender ANTES de un tema, a cualquier profundidad y en el "
                    "orden en que conviene estudiarlo, con los dias que lleva cada uno sin "
                    "repasarse. Para 'no entiendo X', 'que necesito para X', 'por donde empiezo'.",
     "parameters": {"type": "object", "properties": {"tema": _s("Nombre del tema")},
                    "required": ["tema"]}},

    {"name": "temas_clave",
     "description": "Temas que sostienen a mas temas (PageRank sobre los prerrequisitos): "
                    "los que conviene dominar primero. Opcional: de una materia.",
     "parameters": {"type": "object", "properties": {"materia": _s()}, "required": []}},

    {"name": "orden_de_estudio",
     "description": "Para un parcial o entrega ya registrado: los temas que entran y sus "
                    "prerrequisitos, en el orden en que conviene estudiarlos.",
     "parameters": {"type": "object", "properties": {
         "tarea": _s("Titulo o id de la evaluacion")}, "required": ["tarea"]}},

    {"name": "consultar_horario",
     "description": "Horario fijo de clases con salones.",
     "parameters": {"type": "object", "properties": {}, "required": []}},

    {"name": "proxima_clase",
     "description": "La siguiente clase; con materia, la siguiente de esa materia.",
     "parameters": {"type": "object", "properties": {"materia": _s()}, "required": []}},

    {"name": "resumen_semestre",
     "description": "Tablero por materia: clases, tareas abiertas y hechas, proxima entrega, "
                    "horas estudiadas.",
     "parameters": {"type": "object", "properties": {}, "required": []}},

    {"name": "anotar_idea",
     "description": "Guarda una idea suelta sin volverla tarea.",
     "parameters": {"type": "object", "properties": {
         "titulo": _s(), "descripcion": _s(), "materia": _s(),
         "etiquetas": {"type": "array", "items": {"type": "string"}}},
         "required": ["titulo"]}},

    {"name": "listar_ideas",
     "description": "Ideas anotadas.",
     "parameters": {"type": "object", "properties": {
         "estado": {"type": "string",
                    "enum": ["nueva", "explorando", "convertida", "descartada"]}},
         "required": []}},

    {"name": "propuestas_pendientes",
     "description": "Compromisos (parciales, talleres) que esperan aprobacion: los detectados en las "
                    "clases, con la cita del profesor, y los que llegaron de Brightspace.",
     "parameters": {"type": "object", "properties": {}, "required": []}},

    {"name": "resolver_propuestas",
     "description": "Acepta o rechaza propuestas por id. SOLO si el usuario lo acaba de pedir.",
     "parameters": {"type": "object", "properties": {
         "aceptar": {"type": "array", "items": {"type": "string"}},
         "rechazar": {"type": "array", "items": {"type": "string"}}},
         "required": []}},

    {"name": "preferencias",
     "description": "Ve o cambia las preferencias de estudio: estudio_desde y estudio_hasta "
                    "(HH:MM), max_min_dia, descanso_min, bloque_min, bloque_max (minutos), "
                    "tarjetas_nuevas_dia, nota_minima, nota_meta. Sin argumentos, las muestra.",
     "parameters": {"type": "object", "properties": {
         "clave": _s(), "valor": _s()}, "required": []}},

    {"name": "crear_palacio",
     "description": "Genera el palacio mental (metodo de loci) de una clase: una imagen por "
                    "idea clave, cada una en un lugar del recorrido, con tarjetas de repaso. "
                    "Para 'ayudame a memorizar la clase de X'. Tarda unos segundos.",
     "parameters": {"type": "object", "properties": {
         "materia": _s("Nombre de la materia como lo dijo el usuario"),
         "fecha": _s(FECHA + " de la clase. Omitir para la ultima clase de la materia.")},
         "required": ["materia"]}},

    {"name": "crear_quiz",
     "description": "Crea un quiz de practica con preguntas nuevas sacadas de las clases y los "
                    "materiales. Para 'hazme un quiz de X', 'ponme a prueba', 'practicar lo que "
                    "fallo' o 'un simulacro del parcial'. Tarda unos segundos.",
     "parameters": {"type": "object", "properties": {
         "materia": _s("Nombre de la materia como lo dijo el usuario"),
         "tema": _s("Tema concreto, si lo dijo. Opcional."),
         "examen": _s("Titulo del parcial, si es un simulacro. Opcional."),
         "tipo": {"type": "string", "enum": ["quiz", "flojos", "simulacro"],
                  "description": "flojos: solo lo que ha fallado. Por defecto quiz."}},
         "required": ["materia"]}},

    {"name": "ver_palacio",
     "description": "Trae el palacio mental ya creado de una clase, estacion por estacion, "
                    "para recorrerlo o preguntarle al usuario.",
     "parameters": {"type": "object", "properties": {
         "materia": _s(), "fecha": _s(FECHA + ". Omitir para la ultima clase.")},
         "required": ["materia"]}},
]

TOOLS_API = [{"type": "function", "function": t} for t in TOOLS]
NOMBRES = {t["name"] for t in TOOLS}

# El cliente de modelos lo pone main.py al arrancar: crear_palacio es
# la unica herramienta que, ademas de la API, necesita un modelo.
llm = None

# Herramientas que cambian el calendario en bloque: exigen que el
# usuario lo haya aprobado en su ultimo mensaje. La regla tambien esta
# en el prompt, pero un modelo pequeno se la salta; aqui no puede.
REQUIEREN_APROBACION = {"confirmar_plan", "resolver_propuestas"}
RE_APROBACION = re.compile(
    r"\b(s[ií]|sip|dale|h[aá]zlo|h[aá]gale|confirm\w*|ac[eé]pt\w*|aprueb\w*|aprob\w*|rechaz\w*|"
    r"descart\w*|ok|okay|vale|listo|de una|adelante|proced\w*|claro|perfecto|"
    r"ag[eé]nd(alo|alas|alos|ame|amelo|amelas|a todo)|me sirve|as[ií] est[aá] bien)\b", re.I)


# =============================================================
# Formato compacto de resultados
# =============================================================

def _dt(v: Any) -> datetime | None:
    if not v:
        return None
    try:
        d = datetime.fromisoformat(str(v))
        return d.astimezone(TZ) if d.tzinfo else d.replace(tzinfo=TZ)
    except ValueError:
        return None


def _dia(d: datetime | date) -> str:
    return f"{DIAS[d.weekday()]} {d.day:02d}/{d.month:02d}"


def _hm(d: datetime) -> str:
    return f"{d:%H:%M}"


def _id(v: Any) -> str:
    return f"[{str(v)[:8]}]" if v else ""


def _recorta(s: Any, n: int) -> str:
    s = re.sub(r"\s+", " ", str(s or "")).strip()
    return s if len(s) <= n else s[:n - 1].rstrip() + "…"


def _es_error(r: Any) -> str | None:
    if isinstance(r, dict) and r.get("ok") is False:
        return f"ERROR: {r.get('error') or r.get('detail') or 'fallo sin detalle'}"
    if isinstance(r, dict) and "detail" in r and "ok" not in r:
        return f"ERROR: {r['detail']}"
    return None


def _accion(r: Any) -> str:
    """Resultado de una funcion de escritura: {ok, mensaje|error, ...}."""
    e = _es_error(r)
    if e:
        return e
    if isinstance(r, dict):
        return "OK: " + str(r.get("mensaje") or "hecho.")
    return "OK"


def fmt_agenda(filas: list[dict]) -> str:
    if not filas:
        return "No hay nada en la agenda en esas fechas."
    out, dia_actual = [], None
    for f in filas:
        ini, fin = _dt(f["inicio"]), _dt(f["fin"])
        if ini is None:
            continue
        if ini.date() != dia_actual:
            dia_actual = ini.date()
            out.append(_dia(ini))
        tipo = f["tipo"]
        if tipo == "clase":
            out.append(f"  {_hm(ini)}-{_hm(fin)} clase {f['titulo']} ({f['detalle']})")
        elif tipo == "evento":
            out.append(f"  {_hm(ini)}-{_hm(fin)} evento: {f['titulo']}"
                       f"{' (' + f['detalle'] + ')' if f.get('detalle') else ''} {_id(f.get('id'))}")
        elif tipo.startswith("entrega"):
            out.append(f"  {_hm(ini)} vence {tipo[8:]}: {f['titulo']} "
                       f"({f['detalle']}) {_id(f.get('id'))}")
        else:   # estudio propuesta | agendada | en_progreso
            out.append(f"  {_hm(ini)}-{_hm(fin)} {tipo}: {f['titulo']} {_id(f.get('id'))}")
    return "\n".join(out)


def fmt_pendientes(filas: list[dict]) -> str:
    if not filas:
        return "No hay tareas abiertas."
    out = []
    for f in filas:
        v = _dt(f.get("fecha_limite"))
        dias = f.get("dias_restantes")
        cuando = "sin fecha"
        if v:
            cuando = f"vence {_dia(v)} {_hm(v)}"
            if dias is not None:
                d = float(dias)
                cuando += " (VENCIDA)" if d < 0 else f" (en {d:.1f} d)"
        extras = [f"prio {f['prioridad']}"]
        if f.get("esfuerzo_est_min"):
            extras.append(f"{f['esfuerzo_est_min']} min")
        if f.get("peso_nota"):
            extras.append(f"{float(f['peso_nota']):g}%")
        out.append(f"{_id(f['id'])} {f['titulo']} — {f.get('codigo') or 'personal'}, "
                   f"{f['tipo']}, {cuando}, {', '.join(extras)}")
    return "\n".join(out)


def fmt_notas(r: Any) -> str:
    if isinstance(r, dict) and not r.get("codigo"):
        return _es_error(r) or f"ERROR: {r}"
    filas = [r] if isinstance(r, dict) else _listar(r)
    out = [f"{n['materia']} ({n['codigo']}): {n['mensaje']}" for n in filas if n["estado"] != "sin_notas"]
    sin = [n["materia"] for n in filas if n["estado"] == "sin_notas"]
    if sin:
        out.append("Sin notas todavia: " + ", ".join(sin) + ".")
    return "\n".join(out) or "No hay materias en el semestre activo."


def fmt_programa(r: Any) -> str:
    p = r.get("programa") if isinstance(r, dict) else None
    if not p:
        return _es_error(r) or ("Esa materia no tiene programa. Se lee solo si el PDF esta en su carpeta, o se "
                                "escribe en el panel (Cursos, la materia, Temas).")
    out = [f"{p['materia']} ({p['codigo']}): {p['vistos']} de {p['puntos']} puntos del programa vistos en clase."]
    for u in p["unidades"]:
        faltan = [x["nombre"] for x in u["puntos"] if not x["visto"]]
        out.append(f"{u['unidad']}. {u['nombre']}: {u['vistos']} de {u['total']}"
                   + (f", dominio {u['dominio']}%" if u["dominio"] is not None else "")
                   + (". Sin ver: " + "; ".join(faltan) if faltan else ""))
    if p["evaluaciones"]:
        out.append("Se evalua con: " + "; ".join(
            f"{e['nombre']} {e['peso']:g}%" + (f" (semana {e['semana']}, desde {e['desde']})" if e["semana"] else "")
            for e in p["evaluaciones"]) + ".")
    return "\n".join(out)


def fmt_semana(r: Any) -> str:
    if not isinstance(r, dict) or "sesiones" not in r:
        return _es_error(r) or f"ERROR: {r}"
    s, p = r["sesiones"], r["practica"]
    out = [f"Semana del {r['desde']} al {r['hasta']}" + (" (en curso)" if r["en_curso"] else "") + ":",
           f"Estudio: {r['minutos']} min en {r['dias_estudio']} dias (la anterior, {r['minutos_antes']} min). "
           f"Tarjetas repasadas: {r['tarjetas']}."]
    if s["total"]:
        out.append(f"Sesiones cumplidas: {s['hechas']} de {s['total']}.")
    if p["total"]:
        out.append(f"Preguntas bien: {p['aciertos']} de {p['total']}. Cayo en {p['caidas']} de {p['trampas']} trampas.")
    if r["semanas"] and r["semanas"][0]["semana"] == r["desde"] and r["semanas"][0]["clases"]:
        out.append(f"Clases cargadas en menos de 24 horas: {r['semanas'][0]['a_tiempo']} de {r['semanas'][0]['clases']}.")
    if r["hechas"]:
        out.append("Termino: " + "; ".join(t["titulo"] for t in r["hechas"]) + ".")
    if r["ajuste_anterior"]:
        out.append(f"Lo que queria cambiar: {r['ajuste_anterior']}.")
    if r["esperadas"]["mensaje"]:
        out.append(f"Notas: {r['esperadas']['mensaje']}")
    out += [f"Sugerencia: {x['texto']}" for x in r["sugerencias"]]
    return "\n".join(out)


def fmt_huecos(filas: list[dict]) -> str:
    if not filas:
        return "No hay huecos libres de ese tamano en esas fechas."
    por_dia: dict[date, list[str]] = {}
    for f in filas:
        ini, fin = _dt(f["inicio"]), _dt(f["fin"])
        por_dia.setdefault(ini.date(), []).append(f"{_hm(ini)}-{_hm(fin)} ({f['minutos']} min)")
    return "\n".join(f"{_dia(d)}: {', '.join(v)}" for d, v in por_dia.items())


def fmt_plan(r: dict) -> str:
    e = _es_error(r)
    if e:
        return e
    plan = r.get("plan") or []
    out = [f"Plan PROPUESTO ({r.get('rango')}): {len(plan)} sesiones. {r.get('nota', '')}"]
    dia_actual = None
    for s in plan:
        ini, fin = _dt(s["inicio"]), _dt(s["fin"])
        if ini.date() != dia_actual:
            dia_actual = ini.date()
            out.append(_dia(ini))
        foco = s.get("motivo") or ""
        out.append(f"  {_hm(ini)}-{_hm(fin)} {s['tarea']}"
                   f"{' (' + s['materia'] + ')' if s.get('materia') else ''}"
                   f"{'. ' + foco if foco.startswith('Estudia:') else ''}")
    if r.get("sin_espacio_suficiente"):
        out.append("No cupo completo: " + "; ".join(r["sin_espacio_suficiente"]))
    if r.get("vencidas"):
        out.append("Ya vencidas (no se planifican): " + "; ".join(r["vencidas"]))
    if r.get("marcadas_solas"):
        out.append("Conte como hechas, por lo que practico ese dia: " + "; ".join(
            f"{s['titulo']} ({s['minutos']} min)" for s in r["marcadas_solas"]))
    if r.get("sin_marcar"):
        out.append(f"Sesiones pasadas sin marcar ({len(r['sin_marcar'])}): "
                   + "; ".join(f"{s['titulo']} del {_dia(_dt(s['inicio']))}" for s in r["sin_marcar"][:5])
                   + ". El plan volvio a pedir ese tiempo: si ya se hicieron, hay que marcarlas y "
                     "planificar otra vez.")
    if plan:
        out.append("Pregunta al usuario si lo confirma antes de llamar confirmar_plan.")
    return "\n".join(out)


def fmt_busqueda(filas: list[dict], materiales: list[dict] = ()) -> str:
    if not filas and not materiales:
        return ("No aparece en las clases ni en los materiales. Dilo asi; no inventes lo que "
                "dijo el profesor.")
    tope = max(400, (MAX_RESULTADO - 200) // (len(filas) + len(materiales)))
    out = []
    for i, f in enumerate(filas, 1):
        minuto = f" min {f['inicio_seg'] // 60}" if f.get("inicio_seg") is not None else ""
        out.append(f"[{i}] {f['codigo']} {f['materia']}, clase del {f['fecha']}{minuto}:\n"
                   f"{_recorta(f['texto'], tope)}")
    unidad = {"pptx": "diapositiva", "ppt": "diapositiva", "xlsx": "hoja", "drawio": "hoja", "ipynb": "celda",
              "circ": "circuito", **dict.fromkeys(("sql", "py", "s", "asm", "vhd", "vhdl", "c", "java", "m"), "linea")}
    for i, f in enumerate(materiales, len(filas) + 1):
        pagina = (f", {unidad.get(f['extension'], 'pagina')} {f['pagina']}"
                  if f.get("pagina") is not None else "")
        # En el codigo los renglones y la sangria dicen algo: no se juntan.
        texto = f["texto"][:tope] if unidad.get(f["extension"]) in ("linea", "celda", "circuito") else _recorta(f["texto"], tope)
        out.append(f"[{i}] {f.get('codigo') or 'sin materia'}, {f['tipo']} \"{f['titulo']}\"{pagina}:\n{texto}")
    return "\n\n".join(out)


def fmt_clases(filas: list[dict]) -> str:
    if not filas:
        return "No hay clases registradas con ese filtro."
    out = []
    for f in filas:
        linea = f"{f['codigo']} {f['fecha']}: {f.get('tema_principal') or '(sin tema extraido)'}"
        if f.get("resumen"):
            linea += f"\n  {_recorta(f['resumen'], 500)}"
        if f.get("temas"):
            linea += f"\n  temas: {', '.join(f['temas'][:6])}"
        out.append(linea)
    return "\n".join(out)


def fmt_materiales(filas: list[dict]) -> str:
    if not filas:
        return "No encontre materiales con ese filtro."
    return "\n".join(
        f"{f['titulo']} ({f['tipo']}{', ' + f['corte'] if f.get('corte') else ''}, "
        f"{f.get('codigo') or 'sin materia'}) -> {f['ruta_archivo']}" for f in filas)


def fmt_temas(filas: list[dict]) -> str:
    if not filas:
        return "No hay temas registrados todavia."
    return "\n".join(
        f"{_id(f['id'])} {f['tema']} ({f['codigo']}): {float(f['dias_sin_contacto']):.0f} dias sin tocarlo"
        for f in filas)


def fmt_horario(filas: list[dict]) -> str:
    if not filas:
        return "No hay horario cargado."
    return "\n".join(
        f"{f['dia']} {str(f['hora_inicio'])[:5]}-{str(f['hora_fin'])[:5]} {f['materia']} "
        f"({f['codigo']}), {f.get('salon') or f['modalidad']}" for f in filas)


def fmt_resumen(filas: list[dict]) -> str:
    out = []
    for f in filas:
        prox = _dt(f.get("proxima_entrega"))
        out.append(f"{f['codigo']} {f['materia']}: {f['clases_registradas']} clases, "
                   f"{f['tareas_abiertas']} tareas abiertas, {f['tareas_hechas']} hechas, "
                   f"{float(f['horas_estudiadas']):g} h estudiadas"
                   + (f", proxima entrega {_dia(prox)}" if prox else ""))
    return "\n".join(out) or "No hay materias en el semestre activo."


def fmt_ideas(filas: list[dict]) -> str:
    if not filas:
        return "No hay ideas anotadas."
    return "\n".join(
        f"{_id(f['id'])} {f['titulo']} ({f['estado']})"
        + (f": {_recorta(f['descripcion'], 160)}" if f.get("descripcion") else "")
        for f in filas)


def fmt_propuestas(filas: list[dict]) -> str:
    if not filas:
        return "La bandeja de propuestas esta vacia."
    out = []
    for f in filas[:25]:
        conf = f"{float(f['confianza']):.0%}" if f.get("confianza") is not None else "?"
        datos = f.get("payload") or {}
        # En Brightspace la hora si se sabe: "2027-03-12T10:00".
        oficial, fecha = datos.get("origen") == "brightspace", f.get("fecha") or "sin fecha"
        linea = (f"{_id(f['id'])} {f['titulo']} — {f.get('materia') or '?'}, {f.get('subtipo') or f['tipo']}, "
                 f"{datos['fecha_limite'].replace('T', ' ') if oficial else fecha}"
                 f"{' (YA PASO)' if f.get('vencida') else ''}, {'de Brightspace' if oficial else f'confianza {conf}'}")
        if datos.get("cambia"):
            linea += f"\n  {f['cita_texto']} Aceptarla solo cambia la fecha."
        elif f.get("cita_texto"):
            linea += f'\n  cita: "{_recorta(f["cita_texto"], 150)}"'
        out.append(linea)
    if len(filas) > 25:
        out.append(f"... y {len(filas) - 25} mas.")
    return "\n".join(out)


def fmt_mapa(r: dict) -> str:
    e = _es_error(r)
    if e:
        return e
    out = [f"Tema: {r['tema']} ({r['materia']})"]
    out.append("Visto en clases: " + (", ".join(r.get("clases") or []) or "sin clases enlazadas"))
    if r.get("vistos_junto"):
        out.append("Se ve junto con: " + ", ".join(r["vistos_junto"]))
    if r.get("puentes"):
        out.append("Conecta con otras materias:")
        out += [f"  - {p['tema']} ({p['materia']}): {p.get('por_que') or ''}" for p in r["puentes"]]
    return "\n".join(out)


def fmt_repaso(r: dict) -> str:
    e = _es_error(r)
    if e:
        return e
    out = [f"Para: {r['tarea']} ({r['materia']}, {str(r.get('fecha') or 'sin fecha')[:10]})"]
    if r.get("temas"):
        out.append("Temas que entran (vistos antes de esa fecha):")
        out += [f"  - {t['tema']}: clases {', '.join(t['clases'][:5])}" for t in r["temas"]]
    else:
        out.append("No hay temas enlazados: falta extraer las clases de esa materia.")
    if r.get("materiales"):
        out.append("Materiales: " + "; ".join(r["materiales"]))
    return "\n".join(out)


def _hace(dias: Any) -> str:
    return "" if dias is None else f" (sin repasar hace {dias} d)"


def fmt_ruta(r: dict) -> str:
    e = _es_error(r)
    if e:
        return e
    out = [f"Tema: {r['tema']} ({r['materia']})"]
    if not r.get("ruta"):
        out.append("No tiene prerrequisitos registrados: es un tema base"
                   + ("." if r.get("revisado") else ", o aun no se le han buscado."))
    else:
        out.append(f"Para entenderlo, en este orden (primero lo mas basico; {len(r['ruta'])} temas):")
        for p in r["ruta"]:
            otra = "" if p["materia"] == r["materia"] else f" [{p['materia']}]"
            directo = f"  <- directo: {p['por_que']}" if p["directo"] and p.get("por_que") else ""
            out.append(f"  {p['nivel']:>2}. {p['tema']}{otra}{_hace(p.get('dias_sin_repasar'))}{directo}")
    if r.get("desbloquea"):
        out.append("Despues de este se puede ver: " +
                   ", ".join(d["tema"] for d in r["desbloquea"]))
    return "\n".join(out)


def fmt_clave(r: dict) -> str:
    e = _es_error(r)
    if e:
        return e
    if not r.get("temas"):
        return "El grafo de prerrequisitos esta vacio."
    out = ["Temas clave (PageRank: los que sostienen a mas temas):"]
    out += [f"  - {t['tema']} [{t['materia']}]: sostiene {t['sostiene']} temas, "
            f"puntaje {t['puntaje']}{_hace(t.get('dias_sin_repasar'))}" for t in r["temas"]]
    return "\n".join(out)


def fmt_orden(r: dict) -> str:
    e = _es_error(r)
    if e:
        return e
    pasos = r.get("pasos") or []
    if not pasos:
        return f"Para {r['tarea']}: no hay temas enlazados a esa evaluacion."
    entra = [p for p in pasos if p["en_la_evaluacion"]]
    base = [p for p in pasos if not p["en_la_evaluacion"]]
    out = [f"Para {r['tarea']} ({r['materia']}, {str(r.get('fecha') or 'sin fecha')[:10]}): "
           f"{len(entra)} temas entran y se apoyan en {len(base)} anteriores. Orden sugerido:"]
    for i, p in enumerate(pasos, 1):
        marca = "ENTRA" if p["en_la_evaluacion"] else "base "
        otra = "" if p["materia"] == r["materia"] else f" [{p['materia']}]"
        out.append(f"  {i:>2}. [{marca}] {p['tema']}{otra}{_hace(p.get('dias_sin_repasar'))}")
    return "\n".join(out)


def fmt_resumen_diario(r: dict) -> str:
    """Parte del dia. Lo usan /hoy y el mensaje de la manana: sin LLM."""
    f = date.fromisoformat(r["fecha"])
    out = [f"{_dia(f).capitalize()}"]
    ag = fmt_agenda(r.get("agenda") or [])
    out.append("\n".join(ag.splitlines()[1:]) if r.get("agenda") else "  Sin clases ni eventos.")
    if r.get("vencen_pronto"):
        out.append("Vence pronto:")
        for t in r["vencen_pronto"]:
            v = _dt(t["fecha_limite"])
            out.append(f"  {_dia(v)} {_hm(v)} {t['titulo']} ({t.get('codigo') or 'personal'})")
    if r.get("vencidas"):
        out.append("Vencidas sin cerrar:")
        out += [f"  {t['titulo']} ({t.get('codigo') or 'personal'})" for t in r["vencidas"]]
    cola = []
    if r.get("propuestas_pendientes"):
        cola.append(f"{r['propuestas_pendientes']} propuestas por revisar")
    if r.get("sesiones_sin_marcar"):
        cola.append(f"{r['sesiones_sin_marcar']} sesiones de estudio sin marcar")
    if cola:
        out.append("Pendiente de tu parte: " + ", ".join(cola) + ".")
    return "\n".join(out)


# =============================================================
# Ejecucion
# =============================================================

def _limpio(d: dict) -> dict:
    return {k: v for k, v in d.items() if v is not None and v != ""}


def _get(ruta: str, **params) -> Any:
    return _http.get(ruta, params=_limpio(params)).json()


def _post(ruta: str, cuerpo: dict | None = None) -> Any:
    return _http.post(ruta, json=_limpio(cuerpo or {})).json()


def _patch(ruta: str, cuerpo: dict) -> Any:
    return _http.patch(ruta, json=_limpio(cuerpo)).json()


class Rechazo(Exception):
    """La referencia no se pudo resolver; el mensaje va tal cual al modelo."""


def _resolver(que: str, ref: Any, **extra) -> str:
    if ref is None or str(ref).strip() == "":
        raise Rechazo(f"Falta indicar {que.rstrip('s')} (titulo o id).")
    r = _get(f"/{que}/resolver", ref=str(ref), **extra)
    if not r.get("ok"):
        raise Rechazo(r.get("error", "No pude resolver la referencia."))
    return r["id"]


def ejecutar(nombre: str, a: dict, texto_usuario: str = "") -> str:
    """Ejecuta una herramienta y devuelve texto para el modelo."""
    if nombre not in NOMBRES:
        # "confirm_plan", "listar_pendiente": el modelo quiso decir una
        # que si existe. Se acepta solo si el parecido es inequivoco.
        cerca = difflib.get_close_matches(nombre, NOMBRES, n=2, cutoff=0.8)
        if len(cerca) != 1:
            return (f"ERROR: no existe la herramienta {nombre}. "
                    f"{'Quisiste decir ' + ' o '.join(cerca) + '? ' if cerca else ''}"
                    f"Usa una de la lista.")
        nombre = cerca[0]
    if nombre in REQUIEREN_APROBACION and not RE_APROBACION.search(texto_usuario or ""):
        return ("ERROR: esto necesita la aprobacion explicita del usuario y su ultimo mensaje "
                "no la da. Muestrale lo que se va a hacer y preguntale si lo confirma.")
    try:
        salida = _despachar(nombre, a or {})
    except Rechazo as e:
        salida = f"ERROR: {e}"
    except KeyError as e:
        salida = f"ERROR: falta el parametro obligatorio {e}."
    except httpx.HTTPError as e:
        salida = f"ERROR: la API no respondio ({type(e).__name__}). Intenta de nuevo."
    except Exception as e:
        salida = f"ERROR: {e}"
    if len(salida) > MAX_RESULTADO:
        salida = salida[:MAX_RESULTADO] + "\n… (resultado recortado; acota la consulta)"
    return salida


def _despachar(nombre: str, a: dict) -> str:
    match nombre:
        case "agenda":
            return fmt_agenda(_listar(_get("/agenda", desde=a["desde"], hasta=a.get("hasta"))))
        case "listar_pendientes":
            return fmt_pendientes(_listar(_get("/pendientes", materia=a.get("materia"),
                                               limite=a.get("limite", 15))))
        case "crear_tarea":
            cuerpo = {k: a.get(k) for k in ("titulo", "materia", "tipo", "fecha_limite",
                                             "esfuerzo_est_min", "prioridad", "peso_nota",
                                             "descripcion")}
            if a.get("proyecto"):
                cuerpo["parent_id"] = _resolver("tareas", a["proyecto"])
            cuerpo["origen"] = "agente"
            return _accion(_post("/tareas", cuerpo))
        case "completar_tarea":
            tid = _resolver("tareas", a.get("tarea"))
            return _accion(_post(f"/tareas/{tid}/completar",
                                 {"esfuerzo_real_min": a.get("minutos_reales")}))
        case "editar_tarea":
            tid = _resolver("tareas", a.get("tarea"), incluir_cerradas=True)
            return _accion(_patch(f"/tareas/{tid}", {
                k: a.get(k) for k in ("titulo", "fecha_limite", "prioridad",
                                      "esfuerzo_est_min", "peso_nota", "estado", "descripcion")}))
        case "poner_nota":
            tid = _resolver("tareas", a.get("evaluacion"), incluir_cerradas=True)
            if a.get("esperada") is True:
                return _accion(_post(f"/tareas/{tid}/nota-esperada", {"nota": a["nota"]}))
            return _accion(_post(f"/tareas/{tid}/nota", {"nota": a["nota"], "peso": a.get("peso_nota")}))
        case "mis_notas":
            return fmt_notas(_get(f"/notas/{quote(a['materia'], safe='')}") if a.get("materia") else _get("/notas"))
        case "programa_materia":
            return fmt_programa(_get(f"/cursos/{quote(a['materia'], safe='')}/programa"))
        case "mi_semana":
            return fmt_semana(_get("/revision", semana=a.get("fecha")))
        case "crear_evento":
            return _accion(_post("/eventos", {k: a.get(k) for k in (
                "titulo", "inicio", "fin", "tipo", "ubicacion", "materia")}))
        case "editar_evento":
            eid = _resolver("eventos", a.get("evento"))
            if a.get("eliminar"):
                return _accion(_http.delete(f"/eventos/{eid}").json())
            return _accion(_patch(f"/eventos/{eid}", {
                k: a.get(k) for k in ("inicio", "fin", "titulo", "ubicacion")}))
        case "huecos_libres":
            return fmt_huecos(_listar(_get("/huecos", desde=a["desde"], hasta=a["hasta"],
                                           min_minutos=a.get("min_minutos", 45))))
        case "agendar_sesion":
            cuerpo = {"inicio": a["inicio"], "fin": a["fin"], "motivo": a.get("motivo")}
            if a.get("tarea"):
                cuerpo["tarea_id"] = _resolver("tareas", a["tarea"])
            if a.get("tema"):
                cuerpo["tema_id"] = _resolver("temas", a["tema"])
            return _accion(_post("/sesiones", cuerpo))
        case "marcar_sesion":
            sid = _resolver("sesiones", a.get("sesion"))
            return _accion(_post(f"/sesiones/{sid}/marcar",
                                 {"estado": a.get("estado"), "minutos": a.get("minutos")}))
        case "planificar":
            return fmt_plan(_post("/plan", {"desde": a.get("desde"), "hasta": a.get("hasta")}))
        case "confirmar_plan":
            return _accion(_post("/plan/confirmar",
                                 {"desde": a.get("desde"), "hasta": a.get("hasta")}))
        case "buscar_en_clases":
            n = min(int(a.get("limite") or 5), 8)
            return fmt_busqueda(
                _listar(_get("/buscar", q=a["consulta"], materia=a.get("materia"), limite=n)),
                _listar(_get("/buscar/materiales", q=a["consulta"], materia=a.get("materia"),
                             limite=min(n, 4))))
        case "clases_recientes":
            return fmt_clases(_listar(_get("/clases", materia=a.get("materia"),
                                           desde=a.get("desde"), hasta=a.get("hasta"),
                                           limite=a.get("limite", 3))))
        case "buscar_materiales":
            return fmt_materiales(_listar(_get("/materiales", q=a.get("texto"),
                                               materia=a.get("materia"), tipo=a.get("tipo"))))
        case "temas_a_repasar":
            return fmt_temas(_listar(_get("/temas/repasar", materia=a.get("materia"))))
        case "mapa_de_tema":
            return fmt_mapa(_get("/temas/mapa", q=a["tema"]))
        case "que_repasar_para":
            return fmt_repaso(_get("/repaso", tarea=a["tarea"]))
        case "ruta_de_aprendizaje":
            return fmt_ruta(_get("/grafo/ruta", tema=a["tema"]))
        case "temas_clave":
            return fmt_clave(_get("/grafo/clave", materia=a.get("materia")))
        case "orden_de_estudio":
            return fmt_orden(_get("/grafo/orden", tarea=a["tarea"]))
        case "consultar_horario":
            return fmt_horario(_listar(_get("/horario")))
        case "proxima_clase":
            r = _get("/proxima-clase", materia=a.get("materia"))
            if not r:
                return "No hay mas clases en los proximos 8 dias."
            ini, fin = _dt(r["inicio"]), _dt(r["fin"])
            return (f"{r['materia']} ({r['codigo']}): {_dia(ini)} de {_hm(ini)} a {_hm(fin)}, "
                    f"{r.get('salon') or r['modalidad']}")
        case "resumen_semestre":
            return fmt_resumen(_listar(_get("/materias/resumen")))
        case "anotar_idea":
            return _accion(_post("/ideas", {k: a.get(k) for k in (
                "titulo", "descripcion", "materia", "etiquetas")}))
        case "listar_ideas":
            return fmt_ideas(_listar(_get("/ideas", estado=a.get("estado"))))
        case "propuestas_pendientes":
            return fmt_propuestas(_listar(_get("/propuestas")))
        case "resolver_propuestas":
            partes = []
            if a.get("aceptar"):
                r = _post("/propuestas/aceptar", {"ids": a["aceptar"]})
                if isinstance(r, list):
                    bien = [x for x in r if x.get("ok")]
                    mal = [x for x in r if not x.get("ok")]
                    partes.append(f"{len(bien)} aceptadas"
                                  + (": " + ", ".join(str(x.get('titulo')) for x in bien)
                                     if bien else ""))
                    partes += [f"no se pudo: {x.get('error')}" for x in mal]
                else:
                    partes.append(_es_error(r) or str(r))
            if a.get("rechazar"):
                r = _post("/propuestas/rechazar", {"ids": a["rechazar"]})
                partes.append(_es_error(r) or f"{r.get('rechazadas', 0)} rechazadas")
            return "; ".join(partes) or "ERROR: no pasaste ids para aceptar ni rechazar."
        case "crear_quiz":
            import practica
            pedido = {"tipo": a.get("tipo") if a.get("tipo") in practica.MEZCLA else "quiz",
                      "materia": a["materia"]}
            if a.get("tema"):
                pedido["tema"] = _resolver("temas", a["tema"])
            elif a.get("examen"):
                pedido["tarea"] = _resolver("tareas", a["examen"])
            try:
                r = practica.generar_quiz(llm, paciencia=10, **pedido)
            except practica.QuizInvalido as e:
                return f"ERROR: {e}."
            return (f"OK: Quiz de {r['materia']} listo: {r['preguntas']} preguntas sobre "
                    f"{r['titulo']}. Esta en el panel, en Estudio > Practicar.")
        case "crear_palacio" | "ver_palacio":
            c = _get("/palacios/de-clase", materia=a["materia"], fecha=a.get("fecha"))
            if not isinstance(c, dict) or not c.get("ok"):
                return _es_error(c) or "ERROR: no encontre esa clase."
            import estudio          # aqui y no arriba: estudio importa este modulo
            de = f"la clase de {c['codigo']} del {c['fecha']} ({c.get('tema_principal') or 'sin tema'})"
            if nombre == "ver_palacio":
                if not c.get("palacio_id"):
                    return f"Todavia no hay palacio para {de}. Ofrece crearlo."
                return estudio.fmt_palacio(_get(f"/palacios/{c['palacio_id']}"))
            r = estudio.generar_palacio(llm, c["id"])
            return (f"OK: Palacio mental de {de} listo: {r['estaciones']} estaciones y "
                    f"{r['tarjetas']} tarjetas de repaso. Esta en el panel, en Estudio.")
        case "preferencias":
            if a.get("clave") and a.get("valor") is not None:
                return _accion(_http.put(f"/preferencias/{a['clave']}",
                                         json={"valor": str(a["valor"])}).json())
            p = _get("/preferencias")
            return ("Preferencias: estudio de {estudio_desde} a {estudio_hasta}, maximo "
                    "{max_min_dia} min por dia, bloques de {bloque_min} a {bloque_max} min, "
                    "descanso de {descanso_min} min, {tarjetas_nuevas_dia} tarjetas nuevas "
                    "por dia.").format(**p)
    return f"ERROR: herramienta sin implementar: {nombre}"


def _listar(r: Any) -> list[dict]:
    """La API devuelve una lista; si devuelve un error, se propaga como texto."""
    if isinstance(r, list):
        return r
    raise Rechazo((_es_error(r) or str(r)).removeprefix("ERROR: "))


# =============================================================
# Soporte del bucle del agente
# =============================================================

_cache_materias: tuple[float, str] = (0.0, "")


def materias_activas() -> str:
    """Se consulta como mucho una vez por minuto, no en cada llamada al modelo."""
    global _cache_materias
    import time
    if time.time() - _cache_materias[0] < 60 and _cache_materias[1]:
        return _cache_materias[1]
    try:
        ms = _get("/materias")
        texto = "; ".join(f"{m['nombre']} ({m['codigo']})" for m in ms) or "(ninguna configurada)"
        _cache_materias = (time.time(), texto)
        return texto
    except Exception:
        return _cache_materias[1] or "(no pude consultar las materias)"


def guardar_turno(chat_id: str, usuario: str, asistente: str) -> None:
    _post(f"/conversaciones/{chat_id}", {"usuario": usuario, "asistente": asistente})


def historial(chat_id: str, limite: int = 8) -> list:
    try:
        h = _get(f"/conversaciones/{chat_id}/historial", limite=limite)
        return h if isinstance(h, list) else []
    except Exception:
        return []


def registrar_uso(d: dict) -> None:
    _http.post("/llm/uso", json=d, timeout=5)


def uso_del_dia() -> dict[str, int]:
    """Peticiones exitosas por proveedor desde el reinicio de cuota (agente + cli)."""
    usado: dict[str, int] = {}
    for f in _http.get("/llm/cupo", timeout=5).json():
        usado[f["proveedor"]] = usado.get(f["proveedor"], 0) + int(f["usadas"])
    return usado


def resumen_diario(fecha: date | None = None) -> str:
    r = _get("/resumen-diario", fecha=fecha.isoformat() if fecha else None)
    return fmt_resumen_diario(r)


def hoy() -> date:
    return datetime.now(TZ).date()


def calendario_corto() -> str:
    """Los proximos dias con nombre y fecha: evita que el modelo calcule 'el jueves'."""
    h = hoy()
    return ", ".join(f"{'hoy ' if i == 0 else 'manana ' if i == 1 else ''}"
                     f"{DIAS[(h + timedelta(days=i)).weekday()]} {(h + timedelta(days=i)).isoformat()}"
                     for i in range(9))
