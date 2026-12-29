#!/usr/bin/env python3
"""
CLI del agente secretario: configura semestres e ingiere la carpeta
de cada semestre (transcripciones de clase y materiales).

Se corre dentro de Docker:

    docker compose run --rm cli configurar /config/mi-semestre.yaml
    docker compose run --rm cli inspeccionar
    docker compose run --rm cli materiales
    docker compose run --rm cli ingestar [--materia IST7111] [--sin-extraccion]
    docker compose run --rm cli extraer  [--materia IST7111] [--todas] [--limite N]
    docker compose run --rm cli revisar  [--descartar-vencidas]
    docker compose run --rm cli buscar "que es una forma normal" --materia IST7111
    docker compose run --rm cli puentes  [--umbral 0.80] [--solo-vectores]
    docker compose run --rm cli grafo cargar | extraer [--proveedor nube|local] | exportar | estado
    docker compose run --rm cli brightspace [--ver]
    docker compose run --rm cli uso
    docker compose run --rm cli estado

La carpeta raiz de semestres (SEMESTRES_DIR en .env) se monta en
/datos en modo solo lectura. Cada semestre apunta a su subcarpeta con
el campo "carpeta" del YAML.
"""

import argparse
import fnmatch
import json
import os
import re
import sys
import time
import unicodedata
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, time as dtime, timedelta, timezone
from difflib import SequenceMatcher
from pathlib import Path

import httpx
import psycopg
import yaml
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

import brightspace
import documentos
from llm import ClienteLLM, LLMNoDisponible, cargar_cadena, json_de_respuesta
from transcripcion import chunkear, detectar_formato, parsear_contenido, unir_partes

DATOS = Path(os.environ.get("DATOS_DIR", "/datos"))
SUBIDOS = Path(os.environ.get("SUBIDOS_DIR", "/subidos"))
EMBEDDINGS_URL = os.environ.get("EMBEDDINGS_URL", "http://embeddings:8001")

# Espanol: ~1.6 tokens por palabra en los tokenizadores de Gemini y Qwen.
TOKENS_POR_PALABRA = 1.6
TOKENS_RESERVA = 1900      # instrucciones + la respuesta JSON

DIAS = ["lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"]
TIPOS_TAREA = {"parcial", "quiz", "taller", "proyecto", "lectura", "entrega", "exposicion"}


# =============================================================
# Conexion
# =============================================================

def conectar() -> psycopg.Connection:
    # conninfo vacio: toma PGHOST, PGUSER, PGPASSWORD... del entorno.
    conn = psycopg.connect("", row_factory=dict_row, autocommit=True)
    conn.add_notice_handler(lambda d: print(f"    [bd] {d.message_primary}"))
    return conn


def una(conn, sql, params=None):
    cur = conn.execute(sql, params)
    return cur.fetchone() if cur.description else None


def todas(conn, sql, params=None):
    return conn.execute(sql, params).fetchall()


def semestre(conn, nombre: str | None = None) -> dict:
    if nombre:
        s = una(conn, "select * from semestres where nombre = %s", (nombre,))
    else:
        s = una(conn, "select * from semestres where activo")
    if not s:
        sys.exit("No hay semestre activo. Corre primero: cli configurar /config/<archivo>.yaml")
    return s


def carpeta_semestre(s: dict) -> Path:
    if not s.get("carpeta"):
        sys.exit(f'El semestre "{s["nombre"]}" no tiene "carpeta" en su configuracion.')
    raiz = DATOS / s["carpeta"]
    if not raiz.is_dir():
        sys.exit(f"No encuentro {raiz}. Revisa SEMESTRES_DIR en .env y 'carpeta' en el YAML.")
    return raiz


# =============================================================
# 1. CONFIGURAR SEMESTRE (YAML -> procedimientos almacenados)
# =============================================================

def _hora(v) -> str:
    # YAML 1.1 lee 12:00 sin comillas como el entero 720 (base 60).
    if isinstance(v, int):
        return f"{v // 60:02d}:{v % 60:02d}"
    return str(v)


def configurar(conn, ruta: Path):
    if not ruta.is_file():
        sys.exit(f"No encuentro {ruta}. Los YAML de semestres/ se montan en /config.")
    cfg = yaml.safe_load(ruta.read_text(encoding="utf-8")) or {}
    if "semestre" not in cfg:
        sys.exit(f'{ruta} no tiene la seccion "semestre".')
    s = cfg["semestre"]
    nombre = s["nombre"]
    print(f"Configurando {nombre}")

    # Todo o nada: si algo del YAML falla, no queda un semestre a medias.
    with conn.transaction():
        conn.execute("call sp_configurar_semestre(%s, %s, %s, %s, %s, %s, null)",
                     (nombre, s["fecha_inicio"], s["fecha_fin"], s.get("numero"),
                      s.get("periodo"), s.get("carpeta")))

        for m in cfg.get("materias") or []:
            conn.execute("call sp_registrar_materia(%s, %s, %s, %s, %s, %s, %s, %s, null)",
                         (nombre, m["codigo"], str(m["nrc"]), m["nombre"], m.get("profesor"),
                          m.get("color"), m.get("carpeta"), m.get("creditos")))
            bloques = [{**b, "inicio": _hora(b["inicio"]), "fin": _hora(b["fin"])}
                       for b in m.get("horario") or []]
            conn.execute("call sp_reemplazar_horario(%s, %s, %s)",
                         (nombre, m["codigo"], Jsonb(bloques)))
            print(f"  materia {m['codigo']:8} {m['nombre']} ({len(bloques)} bloques)")

        if s.get("activo", False):
            conn.execute("call sp_activar_semestre(%s)", (nombre,))

        for clave, valor in (cfg.get("preferencias") or {}).items():
            # Solo las horas pasan por _hora: max_min_dia: 300 son minutos, no "05:00".
            texto = _hora(valor) if clave in ("estudio_desde", "estudio_hasta") else str(valor)
            r = una(conn, "select fijar_preferencia(%s, %s) as r", (clave, texto))["r"]
            print(f"  preferencia {clave} = {valor}: {'ok' if r['ok'] else r['error']}")

        for p in cfg.get("proyectos") or []:
            _crear_tarea_cfg(conn, p, None)

        for i in cfg.get("ideas") or []:
            r = una(conn, "select crear_idea(%s, %s, %s, %s) as r",
                    (i["titulo"], i.get("descripcion"), i.get("materia"),
                     i.get("etiquetas", [])))["r"]
            print(f"  idea     {i['titulo']}: "
                  f"{'ya existia' if r.get('duplicado') else 'ok' if r['ok'] else r['error']}")

        for e in cfg.get("eventos") or []:
            existe = una(conn, "select 1 from eventos where titulo = %s and inicio = "
                               "a_timestamp_local(%s)", (e["titulo"], str(e["inicio"])))
            if existe:
                print(f"  evento   {e['titulo']}: ya existia")
                continue
            r = una(conn, """select crear_evento(p_titulo => %s,
                               p_inicio => a_timestamp_local(%s),
                               p_fin => a_timestamp_local(%s), p_tipo => %s,
                               p_ubicacion => %s, p_materia => %s) as r""",
                    (e["titulo"], str(e["inicio"]), str(e["fin"]), e.get("tipo", "academico"),
                     e.get("ubicacion"), e.get("materia")))["r"]
            print(f"  evento   {e['titulo']}: {'ok' if r['ok'] else r['error']}")

    print("\nListo. Horario cargado:")
    for b in todas(conn, "select dia, hora_inicio, hora_fin, codigo, salon from v_horario"):
        print(f"  {b['dia']:10} {b['hora_inicio']:%H:%M}-{b['hora_fin']:%H:%M}  "
              f"{b['codigo']:8} {b['salon'] or ''}")


def _crear_tarea_cfg(conn, t: dict, parent_id, nivel=1):
    fecha = t.get("fecha_limite")
    # Una fecha ya vencida en el YAML es historial (un semestre que se carga a
    # mitad de camino): crear_tarea solo la acepta con origen 'importado'.
    pasada = bool(fecha) and str(fecha)[:10] < date.today().isoformat()
    r = una(conn, """
        select crear_tarea(
          p_titulo => %(titulo)s, p_materia => %(materia)s,
          p_tipo => coalesce(%(tipo)s, 'proyecto'),
          p_fecha_limite => a_timestamp_local(%(fecha)s),
          p_esfuerzo_est_min => %(esfuerzo)s, p_prioridad => coalesce(%(prioridad)s, 3),
          p_peso_nota => %(peso)s, p_descripcion => %(desc)s,
          p_origen => %(origen)s, p_parent_id => %(padre)s) as r""",
        {"titulo": t["titulo"], "materia": t.get("materia"), "tipo": t.get("tipo"),
         "fecha": str(fecha) if fecha else None, "esfuerzo": t.get("esfuerzo_est_min"),
         "prioridad": t.get("prioridad"), "peso": t.get("peso_nota"),
         "desc": t.get("descripcion"), "padre": parent_id,
         "origen": "importado" if pasada else "configuracion"})["r"]
    estado = "ok" if r["ok"] else r["error"]
    if r.get("duplicado"):
        estado = "ya existia"
    elif r["ok"] and pasada:
        estado = "ok (fecha pasada: cargada como historial)"
    print(f"  {'  ' * (nivel - 1)}tarea    {t['titulo']}: {estado}")
    if r["ok"]:
        for sub in t.get("subtareas") or []:
            _crear_tarea_cfg(conn, {"materia": t.get("materia"), **sub}, r["id"], nivel + 1)


# =============================================================
# 2. RECORRER LA CARPETA DEL SEMESTRE
# =============================================================

# Solo el formato estricto CODIGO_YYYY-MM-DD[_HHMM][_ParteN][_descripcion]
RE_TRANSCRIPCION = re.compile(
    r"^(?P<codigo>[A-Za-z]{3}\d{4})_(?P<fecha>\d{4}-\d{2}-\d{2})(?:_(?P<hora>\d{4})(?!\d))?")
RE_PARTE = re.compile(r"[_-](?:parte|part|pt)\s*(\d+)", re.I)
EXT_TRANSCRIPCION = {".txt", ".srt", ".vtt"}

DIRS_IGNORADOS = {"node_modules", "__pycache__", ".venv", "venv", "dist", "build", "db",
                  "incremental_db", "greybox_tmp", "output_files", "simulation", "certs",
                  ".git", ".idea", ".vscode"}
EXT_MATERIAL = {
    ".pdf": "documento", ".doc": "documento", ".docx": "documento", ".md": "documento",
    ".txt": "documento", ".xlsx": "documento", ".xls": "documento", ".csv": "documento",
    ".ppt": "diapositivas", ".pptx": "diapositivas", ".key": "diapositivas",
    ".sql": "codigo", ".py": "codigo", ".ipynb": "codigo", ".vhd": "codigo",
    ".vhdl": "codigo", ".circ": "codigo", ".drawio": "codigo", ".c": "codigo",
    ".java": "codigo", ".asm": "codigo", ".s": "codigo", ".m": "codigo",
    ".m4a": "audio", ".mp3": "audio", ".wav": "audio", ".ogg": "audio",
    ".mp4": "video", ".mkv": "video", ".webm": "video",
    ".zip": "otro",
    # Las imagenes no se indexan: casi siempre son fotogramas o capturas
    # sueltas que llenan la tabla sin aportar.
}


def es_transcripcion(p: Path) -> bool:
    return (p.suffix.lower() in EXT_TRANSCRIPCION
            and RE_TRANSCRIPCION.match(p.stem) is not None
            and any(parte.lower() == "clases" for parte in p.parts))


CARPETA_ENTRADA = "grabaciones"


def es_entrada(rel: Path) -> bool:
    """Audios sueltos en <semestre>/Grabaciones: la materia sale del horario."""
    return (len(rel.parts) == 2 and rel.parts[0].lower() == CARPETA_ENTRADA
            and EXT_MATERIAL.get(rel.suffix.lower()) in ("audio", "video"))


# 2027-02-03 10-05-22, 20270203_100522, Grabacion 2027-02-03 a las 10.05...
RE_FECHA_HORA = re.compile(r"(?<!\d)(20\d{2})[-_.]?(\d{2})[-_.]?(\d{2})\D{1,9}(\d{2})\D?(\d{2})")


def momento_grabacion(nombre: str):
    m = RE_FECHA_HORA.search(nombre)
    if not m:
        return None
    a, mes, d, h, mi = map(int, m.groups())
    try:
        return date(a, mes, d), dtime(h, mi)
    except ValueError:
        return None


def parsear_nombre(p: Path):
    m = RE_TRANSCRIPCION.match(p.stem)
    if not m:
        return None
    h = m.group("hora")
    try:
        return (m.group("codigo").upper(), date.fromisoformat(m.group("fecha")),
                dtime(int(h[:2]), int(h[2:])) if h else None)
    except ValueError:
        return None          # 2026-02-31, o una "hora" 9999 que era otra cosa


def parsear_parte(p: Path) -> int:
    m = RE_PARTE.search(p.stem)
    return int(m.group(1)) if m else 0


def corte_de(rel: Path) -> str | None:
    for parte in rel.parts:
        if parte.lower().startswith("corte"):
            return parte
    return None


def recorrer(raiz: Path, ignorar: list[str]):
    """Genera (ruta, ruta_relativa_a_la_raiz) saltando carpetas basura y repos."""
    for dirpath, dirnames, filenames in os.walk(raiz):
        d = Path(dirpath)
        rel_dir = d.relative_to(raiz)
        # Un repositorio git es una unidad: se registran sus archivos de
        # primer nivel (README, informes) pero no se desciende al codigo.
        es_repo = ".git" in dirnames
        dirnames[:] = [] if es_repo else sorted(
            n for n in dirnames
            if n not in DIRS_IGNORADOS and not n.startswith(".")
            and not any(fnmatch.fnmatch(str(rel_dir / n), pat) for pat in ignorar))
        for f in sorted(filenames):
            rel = rel_dir / f
            if any(fnmatch.fnmatch(str(rel), pat) for pat in ignorar):
                continue
            yield d / f, rel


def mapa_carpetas(conn, semestre_id) -> dict[str, dict]:
    return {m["carpeta"].lower(): m for m in todas(conn,
            "select id, codigo, nombre, carpeta from materias "
            "where semestre_id = %s and carpeta is not null", (semestre_id,))}


def tipo_material(rel: Path) -> str | None:
    tipo = EXT_MATERIAL.get(rel.suffix.lower())
    if tipo is None:
        return None
    # La carpeta del corte ("Corte 1 - Parcial 1 (...)") no dice que es el
    # archivo: contarla volvia "evaluacion" todo lo que hubiera dentro.
    partes = [p.lower() for p in rel.parts if not p.lower().startswith("corte")]
    if tipo in ("documento", "otro") and any("diapositiva" in p for p in partes):
        return "diapositivas"
    if tipo == "documento":
        # Manda el nombre del archivo y despues la carpeta mas cercana.
        for p in reversed(partes):
            if re.search(r"taller|\blabs?\b|laboratorio", p):
                return "taller"
            if re.search(r"parcial|examen|quiz|\beva\d|preguntas", p):
                return "evaluacion"
    return tipo


def cargar_cfg_ignorar(s: dict) -> list[str]:
    """Patrones 'ignorar' del YAML del semestre, si existe en /config."""
    for p in Path("/config").glob("*.y*ml"):
        try:
            cfg = yaml.safe_load(p.read_text(encoding="utf-8"))
            if cfg.get("semestre", {}).get("nombre") == s["nombre"]:
                return cfg.get("ignorar", []) or []
        except Exception:
            pass
    return []


# =============================================================
# 3. MATERIALES
# =============================================================

def reubicar(conn, s, raiz: Path, ignorar, dry=False, listar=True):
    """
    Corrige las rutas de lo que se movio o cambio de carpeta: mismo nombre
    y mismo tamano. Solo si hay UN candidato libre; si hay varios, decide el
    que conserve mas carpetas de la ruta vieja, y con empate no toca nada.
    Asi el material conserva su id en vez de quedar duplicado.
    """
    regs = todas(conn, "select id, ruta_archivo, tamano_bytes from materiales "
                       "where semestre_id = %s and ruta_archivo is not null "
                       "and ruta_archivo not like '@subidos/%%'", (s["id"],))
    usadas = {r["ruta_archivo"] for r in regs}
    perdidos = [r for r in regs if not (DATOS / r["ruta_archivo"]).is_file()]
    if not perdidos:
        return
    libres: dict[tuple, list[str]] = {}
    for ruta, rel in recorrer(raiz, ignorar):
        nueva = str(Path(s["carpeta"]) / rel).replace("\\", "/")
        if nueva not in usadas:
            libres.setdefault((ruta.name.lower(), ruta.stat().st_size), []).append(nueva)

    movidos, sin_archivo = 0, []
    for r in perdidos:
        viejas = set(r["ruta_archivo"].lower().split("/")[1:-1])
        cands = libres.get((Path(r["ruta_archivo"]).name.lower(), r["tamano_bytes"]), [])
        puntos = sorted(((len(viejas & set(c.lower().split("/")[1:-1])), c) for c in cands),
                        reverse=True)
        if not puntos or (len(puntos) > 1 and puntos[0][0] == puntos[1][0]):
            sin_archivo.append(r["ruta_archivo"])
            continue
        nueva = puntos[0][1]
        cands.remove(nueva)
        movidos += 1
        if not dry:
            conn.execute("update materiales set ruta_archivo = %s where id = %s", (nueva, r["id"]))
    if not listar and not movidos:
        return
    print(f"{movidos} materiales {'por reubicar' if dry else 'reubicados'}; "
          f"{len(sin_archivo)} sin archivo o con varios candidatos:")
    for p in sin_archivo if listar else []:
        print(f"  {p}")


def materiales(conn, nombre_semestre=None, dry=False, listar=True):
    s = semestre(conn, nombre_semestre)
    raiz = carpeta_semestre(s)
    mapa = mapa_carpetas(conn, s["id"])
    ignorar = cargar_cfg_ignorar(s)
    reubicar(conn, s, raiz, ignorar, dry, listar)

    conteo: dict[str, int] = {}
    n = 0
    for ruta, rel in recorrer(raiz, ignorar):
        if es_transcripcion(ruta) or es_entrada(rel):
            continue
        tipo = tipo_material(rel)
        if tipo is None:
            continue
        materia = mapa.get(rel.parts[0].lower()) if len(rel.parts) > 1 else None
        etiqueta = materia["codigo"] if materia else f"({rel.parts[0]})"
        conteo[etiqueta] = conteo.get(etiqueta, 0) + 1
        n += 1
        if dry:
            continue
        conn.execute("select registrar_material(%s,%s,%s,%s,%s,%s,%s,%s)", (
            s["id"], materia["id"] if materia else None, ruta.stem, tipo,
            corte_de(rel), str(Path(s["carpeta"]) / rel).replace("\\", "/"),
            rel.suffix.lower().lstrip("."), ruta.stat().st_size))

    print(f"{n} materiales {'encontrados' if dry else 'registrados'} en {raiz}:")
    for k, v in sorted(conteo.items()) if listar else []:
        print(f"  {k:30} {v}")


def _en_disco(ruta: str) -> Path:
    if ruta.startswith("@subidos/"):           # subido desde el panel
        return SUBIDOS / ruta.removeprefix("@subidos/")
    return DATOS / ruta


def leer_materiales(conn, forzar=False, limite=None, solo=None) -> int:
    """
    Lee lo que dicen los materiales del semestre activo y lo deja listo
    para buscar. Solo lo nuevo o cambiado; un archivo que falla no se
    reintenta hasta que cambie, y no detiene a los demas.
    """
    regs = todas(conn, """
        select mt.id, mt.titulo, mt.extension, mt.ruta_archivo, l.version, l.tamano_bytes, l.modificado_en
        from materiales mt left join material_lecturas l on l.material_id = mt.id
        where mt.ruta_archivo is not null and lower(mt.extension) = any(%s)
          and mt.semestre_id = (select id from semestres where activo)
          and (%s::text is null or mt.titulo ilike '%%' || %s || '%%')
        order by mt.creado_en desc, mt.titulo""", (list(documentos.LEGIBLES), solo, solo))
    leidos = 0
    for r in regs:
        ruta = _en_disco(r["ruta_archivo"])
        if not ruta.is_file():
            continue
        est = ruta.stat()
        modificado = datetime.fromtimestamp(int(est.st_mtime), timezone.utc)
        version = documentos.version(r["extension"])
        if not forzar and (r["version"], r["tamano_bytes"], r["modificado_en"]) == (
                version, est.st_size, modificado):
            continue
        if limite and leidos >= limite:
            break
        leidos += 1
        paginas, con_ocr, trozos, error = 0, 0, [], None
        try:
            trozos, paginas, con_ocr = documentos.fragmentos(ruta)
        except Exception as e:
            error = f"{type(e).__name__}: {e}"
        if trozos:
            # El titulo da contexto al vector: una diapositiva suelta dice poco.
            vectores = embeber([f"{r['titulo']}. {t['texto']}" for t in trozos])
            for t, v in zip(trozos, vectores):
                t["embedding"] = v
        conn.execute("select guardar_lectura(%s, %s, %s, %s, %s, %s, %s, %s)", (
            r["id"], version, est.st_size, modificado, paginas, con_ocr,
            Jsonb(trozos), error))
        detalle = (f"ERROR {error}" if error else "sin texto" if not trozos else
                   f"{len(trozos)} fragmentos" + (f", {con_ocr} paginas con OCR" if con_ocr else ""))
        print(f"  {r['titulo'][:70]}: {detalle}", flush=True)
    return leidos


# =============================================================
# 4. PARSEO Y CHUNKING DE TRANSCRIPCIONES
# =============================================================
# El parseo y el troceado viven en servicios/comun/transcripcion.py:
# la API los usa igual para las clases que se cargan desde el panel.

def leer_partes(rutas):
    """Une las partes de una misma clase (ver transcripcion.unir_partes)."""
    return unir_partes([r.read_text(encoding="utf-8", errors="replace") for r in rutas])


# =============================================================
# 5. EMBEDDINGS
# =============================================================

def embeber(textos: list[str], tipo: str = "passage") -> list[str]:
    """Vectores en formato texto de pgvector, calculados por el microservicio."""
    salida = []
    for i in range(0, len(textos), 64):
        for intento in range(30):
            try:
                r = httpx.post(f"{EMBEDDINGS_URL}/embed",
                               json={"textos": textos[i:i + 64], "tipo": tipo}, timeout=300)
                if r.status_code == 503:
                    raise httpx.ConnectError("cargando modelo")
                r.raise_for_status()
                break
            except httpx.ConnectError:
                if intento == 0:
                    print("    esperando al servicio de embeddings "
                          "(docker compose up -d embeddings)...")
                time.sleep(5)
        else:
            sys.exit("El servicio de embeddings no responde. Levantalo con: "
                     "docker compose up -d embeddings")
        salida.extend("[" + ",".join(f"{x:.6f}" for x in v) + "]"
                      for v in r.json()["vectores"])
    return salida


def embeber_temas(conn) -> int:
    """Vector del nombre de cada tema: con el se buscan puentes entre materias."""
    faltan = todas(conn, "select id, nombre, descripcion from temas where embedding is null")
    if not faltan:
        return 0
    vectores = embeber([f"{t['nombre']}. {t['descripcion'] or ''}".strip() for t in faltan])
    with conn.cursor() as cur:
        cur.executemany("update temas set embedding = %s::vector where id = %s",
                        [(v, t["id"]) for t, v in zip(faltan, vectores)])
    return len(faltan)


# =============================================================
# 6. EXTRACCION CON LLM
# =============================================================
# De cada clase se saca: resumen, temas y compromisos (parciales,
# talleres...). Una clase de dos horas son ~11.000 palabras (~18.000
# tokens). En un modelo de nube con ventana de un millon entra de una
# sola vez; en un modelo local con 8.192 tokens no cabe. Por eso la
# clase se parte en ventanas del tamano que admita el modelo que hoy
# esta disponible, se extrae de cada una y al final se fusiona.

PROMPT = """Extraes informacion academica de la transcripcion automatica de una clase universitaria.

Materia: {materia} ({codigo})
Profesor: {profesor}
Fecha de la clase: {fecha} ({dia}){parte}
Calendario de los dias siguientes: {calendario}

La transcripcion viene de reconocimiento de voz: tiene errores y frases sin sentido. Se conservador.

Responde SOLO con un objeto JSON con esta forma exacta:

{{
  "resumen": "dos o tres frases sobre lo que se cubrio",
  "tema_principal": "nombre corto del tema central",
  "temas": [
    {{"nombre": "nombre corto del tema", "descripcion": "una frase"}}
  ],
  "tareas": [
    {{
      "titulo": "nombre corto del compromiso",
      "tipo": "parcial | quiz | taller | proyecto | lectura | entrega | exposicion",
      "fecha_limite": "YYYY-MM-DD o null",
      "esfuerzo_est_min": "minutos, SOLO si el profesor dice cuanto toma; si no, null",
      "peso_nota": null,
      "cita": "frase LITERAL de la transcripcion donde el profesor lo dice",
      "confianza": 0.8
    }}
  ]
}}

Reglas:
- "temas": entre 1 y 5 puntos del programa de la materia (no cada palabra tecnica).
- El nombre de un tema se copia EXACTO del PROGRAMA si esta ahi; si no, de TEMAS REGISTRADOS.
  Crea uno nuevo solo si ninguna de las dos listas lo cubre. La descripcion dice que se explico.
- "tareas": SOLO compromisos reales que el profesor asigna o anuncia (parcial, quiz, taller,
  entrega, exposicion). Un ejemplo dentro de una explicacion NO es una tarea. Si no hay,
  devuelve [].
- "fecha_limite": convierte "el jueves" o "la proxima clase" a una fecha usando el calendario
  de arriba. Si no se dice cuando, pon null. Si dudas de la fecha, confianza 0.4 o menos.
- "cita" debe aparecer tal cual en la transcripcion.
- No inventes nada.

PROGRAMA: {programa}

TEMAS REGISTRADOS: {conocidos}

TRANSCRIPCION:
{texto}
"""

PROMPT_FUSION = """Estos son resumenes de partes consecutivas de UNA misma clase de {materia}.
Fusionalos. Responde SOLO con un objeto JSON:
{{"resumen": "dos o tres frases sobre toda la clase", "tema_principal": "nombre corto"}}

{partes}
"""

_cliente: ClienteLLM | None = None


def cliente_llm(conn, proveedor: str | None = None) -> ClienteLLM:
    """
    La cadena para trabajo por lotes: LLM_CADENA_LOTE, o LLM_CADENA si no se
    define. Con proveedor ("nube", "local"...) se usa SOLO ese modelo, sin
    conmutar: sirve para comparar lo que saca cada uno.
    """
    global _cliente
    if proveedor or _cliente is None:
        def anotar(d: dict):
            conn.execute("select registrar_uso_llm(%s,%s,%s,%s,%s,%s,%s,%s,%s)",
                         (d["servicio"], d["proposito"], d["proveedor"], d["modelo"], d["estado"],
                          d["tokens_entrada"], d["tokens_salida"], d["duracion_ms"], d["error"]))
        def usado():
            d: dict[str, int] = {}
            for f in conn.execute("select proveedor, usadas from uso_llm_del_dia()").fetchall():
                d[f["proveedor"]] = d.get(f["proveedor"], 0) + int(f["usadas"])
            return d

        cadena = cargar_cadena("LLM_CADENA_LOTE")
        if proveedor:
            cadena = [p for p in cargar_cadena("LLM_CADENA") if p.nombre == proveedor.lower()]
            if not cadena:
                sys.exit(f"El proveedor '{proveedor}' no esta en LLM_CADENA del .env.")
        # Los lotes dejan libres las ultimas peticiones del dia para el chat.
        cliente = ClienteLLM(cadena, servicio="cli", registrar=anotar, uso_del_dia=usado,
                             reserva=int(os.environ.get("LLM_RESERVA_CHAT", "100") or 0))
        if proveedor:
            return cliente
        _cliente = cliente
    return _cliente


def normalizar(s):
    s = unicodedata.normalize("NFKD", (s or "").lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    return re.sub(r"\s+", " ", s).strip()


def _texto(v, tope=300) -> str | None:
    if v is None or isinstance(v, (dict, list)):
        return None
    v = re.sub(r"\s+", " ", str(v)).strip()
    return v[:tope] if v and v.lower() not in ("null", "none", "n/a") else None


def _numero(v, minimo, maximo) -> float | None:
    try:
        n = float(str(v).replace(",", ".").replace("%", "").strip())
    except (TypeError, ValueError):
        return None
    return n if minimo <= n <= maximo else None


def validar(d) -> dict:
    """
    Lo que devuelve el modelo no es de fiar: campos que faltan, tipos
    inventados, "la proxima semana" donde va una fecha. Aqui se
    descarta o corrige antes de que toque la base.
    """
    if not isinstance(d, dict):
        raise ValueError("el modelo no devolvio un objeto JSON")
    temas, vistos = [], set()
    for t in d.get("temas") or []:
        if isinstance(t, str):
            t = {"nombre": t}
        if not isinstance(t, dict):
            continue
        nombre = _texto(t.get("nombre"), 120)
        if nombre and normalizar(nombre) not in vistos:
            vistos.add(normalizar(nombre))
            temas.append({"nombre": nombre, "descripcion": _texto(t.get("descripcion"), 400)})

    tareas = []
    for t in d.get("tareas") or []:
        if not isinstance(t, dict):
            continue
        titulo = _texto(t.get("titulo"), 160)
        if not titulo:
            continue
        tipo = normalizar(str(t.get("tipo") or "")).split("|")[0].strip()
        fecha = _texto(t.get("fecha_limite"), 10)
        confianza = _numero(t.get("confianza"), 0, 1)
        try:
            fecha = date.fromisoformat(fecha).isoformat() if fecha else None
        except ValueError:
            fecha, confianza = None, min(confianza or 0.4, 0.4)
        esfuerzo = _numero(t.get("esfuerzo_est_min"), 5, 6000)
        tareas.append({
            "titulo": titulo,
            "tipo": tipo if tipo in TIPOS_TAREA else "entrega",
            "fecha_limite": fecha,
            "esfuerzo_est_min": int(esfuerzo) if esfuerzo else None,
            "peso_nota": _numero(t.get("peso_nota"), 0, 100),
            "cita": _texto(t.get("cita"), 500),
            "confianza": confianza if confianza is not None else 0.5,
        })
    return {"resumen": _texto(d.get("resumen"), 900),
            "tema_principal": _texto(d.get("tema_principal"), 120),
            "temas": temas[:6], "tareas": tareas}


def ventanas(palabras: list[str], por_ventana: int) -> list[str]:
    if len(palabras) <= por_ventana:
        return [" ".join(palabras)]
    n = -(-len(palabras) // por_ventana)                 # techo
    tam = -(-len(palabras) // n)                         # ventanas parejas
    return [" ".join(palabras[i:i + tam + 80]) for i in range(0, len(palabras), tam)]


def extraer(llm: ClienteLLM, texto: str, materia, codigo, profesor, fecha: date,
            conocidos: list[str] | None = None, programa: list[str] | None = None) -> tuple[dict, dict]:
    """Devuelve (datos validados, info de como se hizo)."""
    palabras = texto.split()
    contexto = llm.contexto_disponible()
    lista = "; ".join(conocidos or []) or "ninguno todavia"
    puntos = "; ".join(programa or []) or "no lo tengo"
    if contexto < 16_000:                 # en un modelo local la ventana es para la clase
        puntos = puntos[:1500]
        lista = lista[:700 if programa else 1500]
    reserva = TOKENS_RESERVA + int(len(lista + puntos) / 3)
    por_ventana = max(600, min(60_000, int((contexto - reserva) / TOKENS_POR_PALABRA)))
    trozos = ventanas(palabras, por_ventana)
    calendario = ", ".join(f"{DIAS[(fecha + timedelta(days=i)).weekday()][:3]} "
                           f"{(fecha + timedelta(days=i)).isoformat()}" for i in range(1, 15))
    partes, modelos = [], set()

    for i, trozo in enumerate(trozos, 1):
        prompt = PROMPT.format(
            materia=materia, codigo=codigo, profesor=profesor or "desconocido",
            fecha=fecha.isoformat(), dia=DIAS[fecha.weekday()], calendario=calendario,
            parte=f"\nEsta es la parte {i} de {len(trozos)} de la clase." if len(trozos) > 1 else "",
            conocidos=lista, programa=puntos, texto=trozo)
        tokens = int(len(trozo.split()) * TOKENS_POR_PALABRA) + 700 + int(len(lista + puntos) / 3)
        ultimo_error = None
        for intento in (1, 2):                 # un reintento si el JSON llega roto
            data = llm.chat([{"role": "user", "content": prompt}], json_mode=True,
                            temperatura=0.1, proposito="extraccion", tokens_aprox=tokens,
                            paciencia=900, max_tokens=1500)
            modelos.add(data["_proveedor"]["modelo"])
            try:
                partes.append(validar(json_de_respuesta(data)))
                break
            except ValueError as e:
                ultimo_error = e
        else:
            raise RuntimeError(f"el modelo no devolvio JSON valido ({ultimo_error})")

    info = {"ventanas": len(trozos), "modelos": sorted(modelos)}
    if len(partes) == 1:
        return partes[0], info

    # --- fusion de las ventanas ---
    temas, vistos = [], set()
    for p in partes:
        for t in p["temas"]:
            if normalizar(t["nombre"]) not in vistos:
                vistos.add(normalizar(t["nombre"]))
                temas.append(t)
    tareas = []
    for p in partes:
        for t in p["tareas"]:
            repetida = next((x for x in tareas if SequenceMatcher(
                None, normalizar(x["titulo"]), normalizar(t["titulo"])).ratio() > 0.8
                and re.findall(r"\d+", x["titulo"]) == re.findall(r"\d+", t["titulo"])), None)
            if repetida is None:
                tareas.append(t)
            elif t["confianza"] > repetida["confianza"]:
                tareas[tareas.index(repetida)] = t

    resumenes = [p["resumen"] for p in partes if p["resumen"]]
    resumen = " ".join(resumenes)[:900]
    tema = next((p["tema_principal"] for p in partes if p["tema_principal"]), None)
    try:
        data = llm.chat([{"role": "user", "content": PROMPT_FUSION.format(
            materia=materia, partes="\n".join(f"Parte {i}: {r}" for i, r in enumerate(resumenes, 1)))}],
            json_mode=True, temperatura=0.1, proposito="extraccion", paciencia=600, max_tokens=400)
        f = json_de_respuesta(data)
        resumen = _texto(f.get("resumen"), 900) or resumen
        tema = _texto(f.get("tema_principal"), 120) or tema
    except (LLMNoDisponible, ValueError, KeyError):
        pass          # la concatenacion ya sirve
    return {"resumen": resumen, "tema_principal": tema, "temas": temas[:8], "tareas": tareas}, info


def chunk_de_la_cita(cita, chunks_db):
    """Encuentra de que chunk salio una cita, para poder auditarla."""
    if not cita:
        return None
    n_cita = normalizar(cita)
    for c in chunks_db:
        if n_cita[:60] and n_cita[:60] in normalizar(c["texto"]):
            return c["id"]
    mejor, puntaje = None, 0.0
    for c in chunks_db:
        r = SequenceMatcher(None, n_cita, normalizar(c["texto"])).quick_ratio()
        if r > puntaje:
            mejor, puntaje = c["id"], r
    return mejor if puntaje > 0.35 else None


def extraer_sesion(conn, sesion_id) -> str:
    """Extrae y guarda resumen, temas y propuestas de una clase ya ingerida."""
    s = una(conn, """
        select sc.id, sc.fecha, sc.materia_id, m.codigo, m.nombre, m.profesor, t.id as tid, t.texto
        from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        join transcripciones t on t.sesion_clase_id = sc.id
        where sc.id = %s""", (sesion_id,))
    if not s or not s["texto"]:
        return "sin transcripcion"
    texto = " ".join(x[2] for x in parsear_contenido(s["texto"]))
    if len(texto.split()) < 80:
        return "transcripcion demasiado corta, la salto"

    # Los nombres que ya existen, para que la clase se enganche a ellos en vez
    # de inventar "RIP v2" al lado de "Enrutamiento RIP".
    conocidos = [t["nombre"] for t in todas(conn, """
        select nombre from temas where materia_id = %s
        order by ultimo_contacto desc nulls last limit 80""", (s["materia_id"],))]
    programa = [p["nombre"] for p in todas(conn, """
        select nombre from programa_puntos where materia_id = %s and orden > 0
        order by unidad, orden""", (s["materia_id"],))]
    try:
        d, info = extraer(cliente_llm(conn), texto, s["nombre"], s["codigo"], s["profesor"],
                          s["fecha"], conocidos, programa)
    except LLMNoDisponible:
        raise
    except Exception as e:
        conn.execute("update transcripciones set error = %s where id = %s",
                     (f"extraccion: {e}"[:500], s["tid"]))
        return f"la extraccion fallo: {e}"

    chunks = todas(conn, "select id, texto from transcripcion_chunks "
                         "where transcripcion_id = %s", (s["tid"],))
    nuevas = 0
    # Resumen, temas y propuestas de una clase entran juntos o no entran.
    with conn.transaction():
        conn.execute("select guardar_resumen_sesion(%s, %s, %s)",
                     (sesion_id, d["resumen"], d["tema_principal"]))
        # Rehacer la extraccion reemplaza los temas de ESA clase.
        conn.execute("delete from sesion_temas where sesion_clase_id = %s", (sesion_id,))
        for t in d["temas"]:
            conn.execute("select registrar_tema(%s, %s, %s, null, %s::date, %s)",
                         (s["codigo"], t["nombre"], t["descripcion"], s["fecha"], sesion_id))
        for t in d["tareas"]:
            payload = {k: v for k, v in t.items() if k not in ("cita", "confianza")}
            payload["materia"] = s["codigo"]
            p = una(conn, "select registrar_propuesta(%s, %s, %s::numeric, %s::uuid, %s) as r",
                    ("tarea", Jsonb(payload), t["confianza"],
                     chunk_de_la_cita(t["cita"], chunks), t["cita"]))["r"]
            if p.get("ok") and not p.get("duplicada"):
                nuevas += 1
        conn.execute("update transcripciones set error = null where id = %s", (s["tid"],))

    partes = f", en {info['ventanas']} ventanas" if info["ventanas"] > 1 else ""
    return (f"{len(d['temas'])} temas, {nuevas} propuestas nuevas "
            f"[{', '.join(info['modelos'])}{partes}]")


def cmd_extraer(conn, args):
    """Solo la parte del LLM, para las clases ya ingeridas. Se puede cortar y retomar."""
    s = semestre(conn, args.semestre)
    llm = cliente_llm(conn)
    if not llm.configurado():
        sys.exit("No hay ningun modelo configurado (LLM_CADENA en .env).")

    pendientes = todas(conn, """
        select sc.id, sc.fecha, m.codigo, t.palabras
        from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        join transcripciones t on t.sesion_clase_id = sc.id
        where m.semestre_id = %(s)s
          and (%(todas)s or sc.resumen is null)
          and (%(m)s::text is null or m.codigo = upper(%(m)s))
        order by sc.fecha desc, m.codigo""",
                       {"s": s["id"], "todas": args.todas, "m": args.materia})
    if args.limite:
        pendientes = pendientes[:args.limite]
    if not pendientes:
        print("No hay clases pendientes de extraccion.")
        return

    print(f"{s['nombre']}: {len(pendientes)} clases por extraer")
    for e in llm.estado():
        print(f"  modelo {e['proveedor']}: {e['modelo']}")
    print()

    hechas = 0
    for i, c in enumerate(pendientes, 1):
        print(f"[{i}/{len(pendientes)}] {c['codigo']} {c['fecha']} ({c['palabras']} palabras)",
              flush=True)
        try:
            r = extraer_sesion(conn, c["id"])
        except LLMNoDisponible as e:
            print(f"\n  Me quede sin modelos: {e}")
            print(f"  Quedaron {hechas} clases hechas. Vuelve a correr 'cli extraer' para "
                  f"seguir donde quedo.")
            break
        print("   ", r, flush=True)
        hechas += not r.startswith("la extraccion fallo")

    if args.todas:
        # Rehacer deja sueltos los temas de la pasada anterior.
        for codigo in sorted({c["codigo"] for c in pendientes}):
            n = una(conn, "select podar_temas_huerfanos(%s) as n", (codigo,))["n"]
            if n:
                print(f"{codigo}: {n} temas de la extraccion anterior que ya ninguna clase cubre, "
                      f"eliminados.")

    n = embeber_temas(conn)
    if n:
        print(f"\n{n} temas nuevos vectorizados.")
    print("\nListo. Revisa la bandeja con: docker compose run --rm cli revisar")


# =============================================================
# 6b. PUENTES ENTRE MATERIAS
# =============================================================
# Dos temas de materias distintas que son el mismo concepto. Los
# embeddings son buenos para proponer candidatos y malos para decidir:
# solos unian "Transacciones" (BD) con "Anualidades" (Proyectos). Por
# eso pgvector trae los vecinos y un LLM dice cuales son de verdad.

PROMPT_PUENTES = """Cada linea es un par de temas de DOS materias universitarias distintas, y entre
parentesis los terminos que comparten. Decide si son un PUENTE real: estudiar uno le sirve
directamente al estudiante para el otro, porque es el mismo concepto tecnico, la misma tecnica,
o uno es el fundamento matematico del otro.

Se estricto: la mayoria de los pares NO son puentes. Son false las analogias vagas ("ambos
optimizan", "ambos son practicas de laboratorio", "ambos usan hardware", "ambos manejan
datos") y los pares que solo comparten una palabra con sentidos distintos.

Responde SOLO con un objeto JSON con una entrada por cada par, en el mismo orden:
{{"pares": [{{"n": 1, "relacionados": true, "por_que": "que concepto comparten, en una frase"}}, {{"n": 2, "relacionados": false, "por_que": ""}}]}}

{pares}
"""


def validar_puentes(conn, minimo: float = 0.80, por_lote: int = 20) -> None:
    candidatos = todas(conn, "select * from candidatos_puente(%s::real, 80)", (minimo,))
    if not candidatos:
        print("  puentes: no hay candidatos nuevos por revisar")
        return
    llm = cliente_llm(conn)
    if not llm.configurado():
        print("  puentes: sin modelo configurado, se omiten")
        return
    print(f"  puentes: {len(candidatos)} pares candidatos por validar con el LLM...", flush=True)
    validos = 0
    for i in range(0, len(candidatos), por_lote):
        lote = candidatos[i:i + por_lote]
        lineas = "\n".join(
            f"{n}. [{c['materia_a']}] {c['nombre_a']}: {(c['descripcion_a'] or '')[:140]}  <->  "
            f"[{c['materia_b']}] {c['nombre_b']}: {(c['descripcion_b'] or '')[:140]}"
            f"  (comparten: {c['terminos']})"
            for n, c in enumerate(lote, 1))
        try:
            data = llm.chat([{"role": "user", "content": PROMPT_PUENTES.format(pares=lineas)}],
                            json_mode=True, temperatura=0, proposito="puentes",
                            tokens_aprox=int(len(lineas.split()) * TOKENS_POR_PALABRA) + 600,
                            paciencia=600, max_tokens=2500)
            veredictos = json_de_respuesta(data).get("pares") or []
        except LLMNoDisponible as e:
            print(f"  puentes: me quede sin modelos ({e}). Lo validado queda guardado; "
                  f"el resto se retoma en la proxima corrida.")
            break
        except (ValueError, AttributeError):
            print("  puentes: un lote volvio con JSON invalido, se reintenta en la proxima corrida")
            continue
        for v in veredictos:
            if not isinstance(v, dict) or not str(v.get("n", "")).isdigit():
                continue
            n = int(v["n"])
            if not 1 <= n <= len(lote):
                continue
            c, ok = lote[n - 1], v.get("relacionados") is True
            conn.execute("select registrar_puente(%s, %s, %s, %s, %s::real)",
                         (c["tema_a"], c["tema_b"], ok,
                          _texto(v.get("por_que"), 300) if ok else None, c["similitud"]))
            validos += ok
    total = una(conn, "select count(*) as n from tema_puentes where valido")["n"]
    print(f"  puentes: {validos} nuevos validados, {total} en total")


# =============================================================
# 6b. GRAFO DE PRERREQUISITOS (Neo4j)
# =============================================================
# La semilla (grafo/prerrequisitos.json) trae los prerrequisitos de
# casi todos los temas. Los que quedan sin revisar, o los de clases
# nuevas, se los pregunta "grafo extraer" a un modelo: le da el tema y
# la lista de temas del curso, y el modelo elige cuales hay que
# entender antes. Lo que devuelve se valida (que el numero exista, que
# no cierre un ciclo) antes de tocar el grafo.

PROMPT_PRERREQUISITOS = """Eres profesor universitario de {materia}. Un estudiante va a estudiar este tema:

  {tema}: {descripcion}

Esta es la lista de temas del curso, en el orden en que se vieron (y algunos de
otras materias que se conectan con este):

{candidatos}

Indica cuales de esos temas hay que entender ANTES para poder entender el tema.
Solo prerrequisitos directos e indispensables, maximo 3. No incluyas temas que
apenas se relacionan, ni temas que se apoyan en este (esos van despues). Si
ninguno es indispensable, devuelve la lista vacia.

Responde solo JSON: {{"requiere": [{{"n": <numero de la lista>, "por_que": "<frase corta>"}}]}}"""


def _candidatos_prerrequisito(conn, tema_id: str) -> list[dict]:
    propios = todas(conn, """
        select te.id::text as id, te.nombre, m.codigo, min(sc.fecha) as fecha
        from temas te
        join materias m on m.id = te.materia_id
        left join sesion_temas st on st.tema_id = te.id
        left join sesiones_clase sc on sc.id = st.sesion_clase_id
        where te.materia_id = (select materia_id from temas where id = %(id)s)
          and te.id <> %(id)s
        group by te.id, te.nombre, m.codigo
        order by min(sc.fecha) nulls last, te.nombre""", {"id": tema_id})
    puentes = todas(conn, """
        select o.id::text as id, o.nombre, mo.codigo, null::date as fecha
        from tema_puentes p
        join temas    o  on o.id = case when p.tema_a = %(id)s then p.tema_b else p.tema_a end
        join materias mo on mo.id = o.materia_id
        where p.valido and %(id)s in (p.tema_a, p.tema_b)""", {"id": tema_id})
    return propios + puentes


def extraer_prerrequisitos(conn, G, materia=None, limite=0, proveedor=None) -> int:
    """Devuelve cuantos temas quedaban por revisar."""
    pendientes = G.cypher("""
        MATCH (t:Tema) WHERE NOT coalesce(t.revisado, false)
          AND ($m IS NULL OR t.materia = $m)
        RETURN t.id AS id ORDER BY t.materia, t.nombre""", m=(materia or "").upper() or None)
    if limite:
        pendientes = pendientes[:limite]
    llm = cliente_llm(conn, proveedor)
    if not pendientes or not llm.configurado():
        return len(pendientes)
    print(f"  Prerrequisitos de {len(pendientes)} temas nuevos...", flush=True)
    for p in pendientes:
        t = una(conn, """
            select te.nombre, coalesce(te.descripcion, '') as descripcion, m.codigo, m.nombre as materia
            from temas te join materias m on m.id = te.materia_id where te.id = %s""", (p["id"],))
        if not t:
            continue
        cands = _candidatos_prerrequisito(conn, p["id"])
        lineas = "\n".join(
            f"{i}. {c['nombre']}" + (f" (visto el {c['fecha']})" if c["fecha"] else "")
            + ("" if c["codigo"] == t["codigo"] else f" [de otra materia: {c['codigo']}]")
            for i, c in enumerate(cands, 1))
        prompt = PROMPT_PRERREQUISITOS.format(materia=t["materia"], tema=t["nombre"],
                                              descripcion=t["descripcion"], candidatos=lineas)
        try:
            data = llm.chat([{"role": "user", "content": prompt}], json_mode=True,
                            temperatura=0, proposito="grafo", paciencia=120, max_tokens=800,
                            tokens_aprox=int(len(prompt.split()) * TOKENS_POR_PALABRA) + 300)
            pedidos = json_de_respuesta(data).get("requiere") or []
        except LLMNoDisponible as e:
            print(f"  Me quede sin modelos ({e}). Lo revisado queda guardado.")
            break
        except (ValueError, AttributeError):
            print(f"  [{t['codigo']}] {t['nombre']}: el modelo no devolvio JSON valido; queda pendiente")
            continue
        prov = data.get("_proveedor", {})
        rels, nombres = [], []
        for v in pedidos[:3]:
            n = v.get("n") if isinstance(v, dict) else None
            if not str(n).isdigit() or not 1 <= int(n) <= len(cands):
                continue
            c = cands[int(n) - 1]
            if G.crearia_ciclo(p["id"], c["id"]):
                print(f"    descarto {c['nombre']}: cerraria un ciclo")
                continue
            rels.append({"a": p["id"], "b": c["id"], "por_que": _texto(v.get("por_que"), 200),
                         "fuente": prov.get("nombre"), "modelo": prov.get("modelo")})
            nombres.append(c["nombre"] + ("" if c["codigo"] == t["codigo"] else f" ({c['codigo']})"))
        G.guardar_relaciones(rels)
        G.marcar_revisados([p["id"]], prov.get("modelo") or "modelo")
        print(f"  [{t['codigo']}] {t['nombre']}  <-  {', '.join(nombres) or '(ninguno)'}"
              f"   [{prov.get('modelo')}, {prov.get('ms', 0) / 1000:.1f} s]", flush=True)
    return len(pendientes)


def grafo_al_dia(conn) -> None:
    """Lo del grafo en cada pasada automatica. Sin Neo4j queda para la siguiente."""
    import grafo as G
    try:
        G.sincronizar(conn)
        extraer_prerrequisitos(conn, G, limite=20)
        G.copiar_relaciones(conn)
    except G.GrafoNoDisponible as e:
        print(f"  {e}")


def estado_grafo(G) -> None:
    r = G.resumen()
    print(f"\n  Grafo: {r['temas']} temas, {r['revisados']} revisados, {r['relaciones']} "
          f"relaciones REQUIERE ({r['entre_materias']} entre materias)")
    print("  Por fuente: " + ", ".join(f"{k} {v}" for k, v in r["por_fuente"].items()))
    if r["pendientes"]:
        print(f"  Pendientes ({len(r['pendientes'])}): " +
              "; ".join(f"[{x['materia']}] {x['tema']}" for x in r["pendientes"][:12]))


def cmd_grafo(conn, a) -> None:
    import json
    from datetime import datetime

    import grafo as G
    try:
        match a.accion:
            case "cargar":
                s = G.sincronizar(conn, completo=True)
                print(f"  Nodos: {s['temas']} temas sincronizados desde PostgreSQL, "
                      f"{s['borrados']} nodos sin tema borrados")
                ruta = Path(a.archivo)
                if not ruta.exists():
                    sys.exit(f"No encuentro {ruta}.")
                try:
                    r = G.cargar(conn, json.loads(ruta.read_text(encoding="utf-8")))
                except ValueError as e:
                    sys.exit(f"No cargue nada: {e}")
                print(f"  {ruta.name}: {r['relaciones']} relaciones, {r['revisados']} temas revisados")
                for f in r["faltan"]:
                    print(f"    no encontre el tema: {f}")
                estado_grafo(G)
            case "extraer":
                if not cliente_llm(conn, a.proveedor).configurado():
                    sys.exit("No hay modelo configurado (LLM_CADENA en .env).")
                G.sincronizar(conn)
                if not extraer_prerrequisitos(conn, G, a.materia, a.limite, a.proveedor):
                    print("  No hay temas pendientes: todos tienen sus prerrequisitos revisados.")
                G.copiar_relaciones(conn)
                estado_grafo(G)
            case "exportar":
                destino = Path("/grafo") / f"respaldo_{datetime.now():%Y%m%d_%H%M%S}.json"
                destino.write_text(json.dumps(G.exportar(), ensure_ascii=False, indent=1),
                                   encoding="utf-8")
                print(f"  Respaldo del grafo: grafo/{destino.name}")
            case "estado":
                G.sincronizar(conn)
                estado_grafo(G)
    except G.GrafoNoDisponible as e:
        sys.exit(str(e))


# =============================================================
# 6c. PROGRAMA DE LA MATERIA
# =============================================================
# Del documento del profesor salen las unidades, sus puntos y como se
# evalua (posibles_programas() dice cual archivo es). Despues se dice que
# puntos cubre cada tema visto en clase: los que se llaman igual los
# enlaza la base; los demas, un modelo.

TIPOS_EVALUACION = ("parcial", "quiz", "taller", "proyecto", "exposicion", "entrega")

PROMPT_PROGRAMA = """Este es el texto de un documento de la materia {materia}. Viene de un PDF: en las tablas, los
numeros, los nombres y las horas pueden salir en columnas separadas; emparejalos por su orden.

Primero decide si es el PROGRAMA del curso: el documento que dice que temas se van a ver y como
se evalua. Una presentacion de clase, un taller, un libro o un trabajo no lo son.

Responde SOLO con un objeto JSON con esta forma:

{{
  "es_programa": true,
  "unidades": [
    {{"nombre": "nombre de la unidad", "horas": 6, "puntos": ["primer tema", "segundo tema"]}}
  ],
  "evaluaciones": [
    {{"nombre": "nombre de la evaluacion", "tipo": "parcial | quiz | taller | proyecto | exposicion | entrega",
      "peso": 25, "semana": 6, "temas": "que entra, como lo dice el documento"}}
  ]
}}

Reglas:
- "unidades": los capitulos o unidades del contenido, en su orden. "puntos": los temas de cada una,
  en su orden, sin la numeracion. Si un titulo solo agrupa a otros mas concretos, deja los concretos.
- Copia los nombres como estan: no los traduzcas, no los resumas y no agregues ninguno.
- "evaluaciones": cada nota del curso con su porcentaje de la nota final. Un examen final es de tipo
  "parcial". Si el documento no dice la semana, las horas o que entra, pon null.
- Si no es el programa, responde {{"es_programa": false}}.

TEXTO:
{texto}
"""

PROMPT_UBICAR = """Este es el programa de {materia}, numerado:

{puntos}

Y estos son temas que se vieron en clase, con lo que se explico de cada uno:

{temas}

Di que puntos del programa cubre cada tema: los numeros de los puntos concretos que su nombre o su
descripcion dicen que se explicaron. Casi siempre es uno; son varios cuando el tema los abarca (un
tema de "suma y resta" cubre "Suma" y "Resta"). Si encaja en la unidad pero en ninguno de sus puntos,
solo el numero de la UNIDAD. Si no es de este programa (un aviso, un trabajo, otra materia), la lista
vacia. No fuerces un parecido.

Responde SOLO con un objeto JSON, con todos los temas:
{{"temas": [{{"t": <numero del tema>, "p": [<numeros de los puntos>]}}]}}"""


def validar_programa(d, texto: str) -> dict | None:
    """None si no es un programa. Bota lo que el documento no dice."""
    if not isinstance(d, dict):
        raise ValueError("no devolvio un objeto")
    if d.get("es_programa") is False:
        return None
    en_texto = set(re.findall(r"\w+", normalizar(texto)))

    def limpio(v, tope) -> str | None:
        v = re.sub(r"^\s*(\d{1,2}(\.\d{1,2})+\.?|\d{1,2}\.)\s+", "", _texto(v, tope) or "").strip(" .:;•-")
        largas = [p for p in re.findall(r"\w+", normalizar(v)) if len(p) > 3]
        return v if v and sum(p in en_texto for p in largas) >= 0.8 * len(largas) else None

    unidades, vistos, pedidos = [], set(), 0
    for u in d.get("unidades") or []:
        nombre = limpio(u.get("nombre"), 160) if isinstance(u, dict) else None
        if not nombre:
            continue
        puntos = []
        for p in u.get("puntos") or []:
            pedidos += 1
            p = limpio(p, 200)
            if p and normalizar(p) not in vistos and normalizar(p) != normalizar(nombre):
                vistos.add(normalizar(p))
                puntos.append(p)
        unidades.append({"nombre": nombre, "horas": _numero(u.get("horas"), 0.5, 300), "puntos": puntos[:60]})
    if len(unidades) < 2 or len(vistos) < 0.7 * pedidos:
        raise ValueError(f"{len(unidades)} unidades, y {pedidos - len(vistos)} de {pedidos} puntos no estan en el documento")

    evaluaciones = []
    for e in d.get("evaluaciones") or []:
        if not isinstance(e, dict):
            continue
        nombre = (_texto(e.get("nombre"), 120) or "").strip(" *.")      # el * remite a una nota al pie
        peso = _numero(e.get("peso"), 0.5, 100)
        tipo, semana = normalizar(str(e.get("tipo") or "")), _numero(e.get("semana"), 1, 30)
        if nombre and peso:
            evaluaciones.append({"nombre": nombre, "tipo": next((t for t in TIPOS_EVALUACION if t in tipo), "entrega"),
                                 "peso": peso, "semana": int(semana) if semana else None,
                                 "temas": _texto(e.get("temas"), 300)})
    return {"unidades": unidades, "evaluaciones": evaluaciones}


def _espera_al_grande(llm: ClienteLLM) -> bool:
    """El modelo grande esta en pausa: esto se hace una vez y vale la pena esperarlo."""
    return llm.contexto_disponible() < max(p.contexto for p in llm.cadena)


def leer_programas(conn) -> int:
    """El programa de las materias que tienen el archivo y aun no lo tienen leido."""
    pendientes, leidos = todas(conn, "select * from posibles_programas()"), 0
    llm = cliente_llm(conn)
    if not pendientes or not llm.configurado() or _espera_al_grande(llm):
        return 0
    for c in pendientes:
        texto = una(conn, "select string_agg(texto, E'\\n' order by orden) as t from material_chunks where material_id = %s",
                    (c["material_id"],))["t"]
        texto = re.sub(r"\S+@\S+", "", texto)       # los correos no hacen falta y saldrian del PC
        prompt = PROMPT_PROGRAMA.format(materia=c["materia"], texto=texto)
        d, error = None, "no es el programa"
        for _ in (1, 2):
            data = llm.chat([{"role": "user", "content": prompt}], json_mode=True, temperatura=0, proposito="programa",
                            tokens_aprox=int(len(prompt.split()) * TOKENS_POR_PALABRA) + 4000, paciencia=300, max_tokens=6000)
            try:
                d = validar_programa(json_de_respuesta(data), texto)
                break
            except (ValueError, AttributeError, TypeError) as e:
                error = f"no lo pude leer ({e})"
        if d is None:
            # No se insiste con el mismo archivo hasta que cambie.
            conn.execute("""update material_lecturas set no_programa_en = coalesce(modificado_en, 'epoch')
                            where material_id = %s""", (c["material_id"],))
            print(f"  [{c['codigo']}] {c['titulo']}: {error}")
            continue
        r = una(conn, "select guardar_programa(%s, %s) as r", (c["materia_id"], Jsonb(
            {**d, "material_id": str(c["material_id"]), "archivo_en": c["archivo_en"] and c["archivo_en"].isoformat()})))["r"]
        print(f"  [{c['codigo']}] {c['titulo']}: {r.get('mensaje') or r.get('error')}", flush=True)
        leidos += bool(r.get("ok"))
    return leidos


def _ubicar_materia(conn, llm: ClienteLLM, m: dict) -> None:
    puntos = todas(conn, """select id, unidad, orden, nombre from programa_puntos
                            where materia_id = %s order by unidad, orden""", (m["id"],))
    temas = todas(conn, """select id, nombre, descripcion from temas
                           where materia_id = %s and not ubicado order by nombre""", (m["id"],))
    programa = "\n".join(f"{i}. UNIDAD {p['unidad']}: {p['nombre']}" if p["orden"] == 0 else f"  {i}. {p['nombre']}"
                         for i, p in enumerate(puntos, 1))
    con = fuera = 0
    for k in range(0, len(temas), 40):
        lote = temas[k:k + 40]
        prompt = PROMPT_UBICAR.format(materia=m["nombre"], puntos=programa, temas="\n".join(
            f"{i}. {t['nombre']}" + (f": {t['descripcion'][:220]}" if t["descripcion"] else "")
            for i, t in enumerate(lote, 1)))
        # Sin razonar, dejaba ROW_NUMBER en "Transacciones".
        data = llm.chat([{"role": "user", "content": prompt}], json_mode=True, temperatura=0, proposito="programa",
                        tokens_aprox=int(len(prompt.split()) * TOKENS_POR_PALABRA) + 1500, paciencia=300,
                        max_tokens=8000, piensa="medium")
        try:
            filas = json_de_respuesta(data).get("temas") or []
        except (ValueError, AttributeError):
            print(f"  [{m['codigo']}] un lote de temas volvio mal; queda para la proxima pasada")
            continue
        for f in filas:
            try:
                t, cubre = int(f["t"]), {int(x) for x in f["p"]}
            except (KeyError, TypeError, ValueError):
                continue
            if not 1 <= t <= len(lote) or any(not 1 <= x <= len(puntos) for x in cubre):
                continue
            conn.execute("select ubicar_tema(%s, %s::uuid[])", (lote[t - 1]["id"], [puntos[x - 1]["id"] for x in cubre]))
            con, fuera = con + bool(cubre), fuera + (not cubre)
    print(f"  [{m['codigo']}] {con} temas ubicados en el programa, {fuera} fuera de el", flush=True)


def ubicar_temas(conn) -> None:
    """Que puntos del programa cubre cada tema de clase."""
    conn.execute("select ubicar_temas()")
    materias = todas(conn, """
        select m.id, m.codigo, m.nombre from materias m join programas p on p.materia_id = m.id
        join semestres s on s.id = m.semestre_id and s.activo
        where exists (select 1 from temas t where t.materia_id = m.id and not t.ubicado)
        order by m.codigo""")
    llm = cliente_llm(conn)
    if not materias or not llm.configurado() or _espera_al_grande(llm):
        return
    with ThreadPoolExecutor(3) as ex:
        list(ex.map(lambda m: _ubicar_materia(conn, llm, m), materias))


def programas_al_dia(conn) -> int:
    try:
        leidos = leer_programas(conn)
        ubicar_temas(conn)
        return leidos
    except LLMNoDisponible as e:
        print(f"  Programas: sin modelos por ahora ({e}).")
        return 0


def cmd_programa(conn, a) -> None:
    if a.releer:
        m = una(conn, "select id, codigo from materias where id = resolver_materia(%s)", (a.materia,)) if a.materia else None
        if not m:
            sys.exit("Di que materia releer: cli programa --materia CODIGO --releer")
        conn.execute("""update material_lecturas set no_programa_en = null
                        where material_id in (select id from materiales where materia_id = %s)""", (m["id"],))
        # Uno escrito a mano, sin archivo, no se toca: no hay de donde releerlo.
        conn.execute("""update programas set archivo_en = null, a_mano = false
                        where materia_id = %s and material_id is not null""", (m["id"],))
    programas_al_dia(conn)
    for p in todas(conn, """select m.codigo, programa_de(m.id) as p from materias m
                            join semestres s on s.id = m.semestre_id and s.activo
                            where %(m)s::text is null or m.id = resolver_materia(%(m)s) order by 1""", {"m": a.materia}):
        d = p["p"]
        print(f"\n{p['codigo']}: " + (f"{d['vistos']} de {d['puntos']} puntos vistos, {len(d['fuera'])} temas fuera del programa"
                                      if d else "sin programa"))
        for u in (d or {}).get("unidades", []):
            print(f"  {u['unidad']}. {u['nombre']}: {u['vistos']}/{u['total']}")
        for e in (d or {}).get("evaluaciones", []):
            print(f"     {e['peso']:g}% {e['nombre']}" + (f", semana {e['semana']}" if e["semana"] else ""))


# =============================================================
# 6d. BANCO DE PARCIALES
# =============================================================
# Los ejercicios de cada parcial o repaso de la carpeta, con su tema
# (db/init/26_banco_parciales.sql). El modelo copia; lo que no este en el
# documento se bota. Resolver lo que viene sin solucion es otra llamada: juntas,
# copiaba peor y resolvia sin pensar.

PROMPT_EVALUACION = """Este es el texto de un archivo de la materia {materia}, llamado "{titulo}". Las paginas van
marcadas con [pagina N].

Primero di que es:
- "examen": un parcial, quiz o final, o un banco de preguntas de examen.
- "repaso": un taller, una guia de ejercicios o un simulacro para practicar.
- "solucion": las respuestas de un examen o taller, con o sin los enunciados.
- "no": no lo hizo un profesor para evaluar. Si explica la materia o cuenta lo que paso en una clase, son apuntes, un
  resumen o una guia de estudio: es "no", aunque termine con preguntas y respuestas para repasar. Tambien una
  plantilla vacia.

Despues saca TODOS sus ejercicios, uno por cada cosa que hay que responder: si el punto 2 tiene a) y b), son
dos ("2a" y "2b"). Estos son los temas que se han visto en la materia:

{temas}

Responde SOLO con un objeto JSON con esta forma:

{{
  "clase": "examen",
  "contextos": ["datos que comparten varios ejercicios"],
  "ejercicios": [
    {{"numero": "2a", "pagina": 1, "valor": 1.5, "contexto": 1, "concepto": "que mide, en menos de 8 palabras",
      "enunciado": "lo que se pide", "opciones": ["una", "otra"], "correcta": null, "solucion": null,
      "figura": false, "temas": [4, 9]}}
  ]
}}

Reglas:
- Copia "enunciado", "opciones" y los contextos como estan, sin resumir ni resolver. Corrige solo los cortes de
  linea. El codigo, las tablas y las matrices van entre ``` en sus propias lineas.
- "contexto": el numero (desde 1) del texto que hace falta para entender el ejercicio y que comparte con otros:
  el esquema de tablas, el caso, la matriz. null si el enunciado se entiende solo.
- "opciones": solo si es de seleccion, sin la letra. En uno de falso o verdadero, ["Verdadero", "Falso"].
- "correcta": el numero (desde 1) de la opcion correcta SOLO si el documento lo dice. "solucion": la que trae el
  documento. Si no las trae, null: no las resuelvas tu.
- "valor": los puntos o el porcentaje, si lo dice.
- "figura": true si para resolverlo hace falta una imagen que no esta en el texto, u otro programa distinto a
  escribir la respuesta (montar algo en un simulador, entregar un video).
- "temas": de 1 a 3 numeros de la lista, primero el principal: el que habria que estudiar para resolverlo. Lista
  vacia si ninguno sirve; no fuerces un parecido.
- Deja fuera las instrucciones, los datos personales y las notas de entrega. Tambien lo que un estudiante anoto al
  lado de una opcion ("135 ms || no espera su turno" es la opcion "135 ms"): esa nota no es del parcial.
- Si la clase es "no", "ejercicios" va vacio.

TEXTO:
{texto}
"""

PROMPT_RESOLVER = """Estos son ejercicios de parciales de {materia}. Resuelvelos.

Esto es lo que se explico en el curso sobre ellos. Si el curso usa una definicion o una convencion propia, manda la
del curso, no la de los libros:

{clase}

{ejercicios}

Responde SOLO con un objeto JSON, con todos:
{{"soluciones": [{{"n": 1, "solucion": "los pasos, cortos, y el resultado", "correcta": 2, "segura": true}}]}}

- "correcta": en los de seleccion, el numero de la opcion. En los demas, null.
- "solucion": en los de seleccion, por que es esa y no la que mas se le parece, en una o dos frases y sin nombrar
  las opciones por su numero. En los demas, la solucion completa, como la escribiria un estudiante de cinco. El
  codigo va entre ```.
- "segura": false si falta un dato, si dos opciones sirven o si no estas seguro. Es mejor decirlo que inventar."""

PROMPT_REVISAR = """Estos son ejercicios de parciales de {materia}, para calificar.

Esto es lo que se explico en el curso sobre ellos. Si el curso usa una convencion propia, manda la del curso:

{clase}

{ejercicios}

Resuelve cada uno por tu cuenta antes de responder; en los de seleccion, descarta las opciones una por una. En los
que traen una SOLUCION PROPUESTA, comparala con la tuya: puede tener errores.

Responde SOLO con un objeto JSON, con todos:
{{"revision": [{{"n": 1, "correcta": 2, "bien": null}}, {{"n": 2, "correcta": null, "bien": false}}]}}

- "correcta": en los de seleccion, el numero de la opcion; null si ninguna o varias sirven.
- "bien": en los que traen una solucion propuesta, true solo si esta completa y sin errores."""

PROMPT_ENLAZAR = """Estos son los temas que se han visto en {materia}:

{temas}

Y estos son ejercicios de parciales de esa materia:

{ejercicios}

Di que temas hay que estudiar para resolver cada uno: de 1 a 3 numeros, primero el principal. Lista vacia si
ninguno sirve; no fuerces un parecido.

Responde SOLO con un objeto JSON, con todos los ejercicios:
{{"ejercicios": [{{"n": <numero del ejercicio>, "t": [<numeros de los temas>]}}]}}"""

NO_SE_PUDO = "no se pudo leer"           # asi lo busca banco_de() para avisarlo en el panel
EVALUACIONES_POR_PASADA = 6            # cada una son una o dos peticiones: una carpeta llena se lee en varias pasadas


def _parrafos(v, tope: int) -> str:
    """Un texto con sus saltos de linea: aqui hay codigo y tablas."""
    if v is None or isinstance(v, (dict, list)):
        return ""
    v = re.sub(r"\n{3,}", "\n\n", re.sub(r"[ \t]+\n", "\n", str(v).replace("\r", ""))).strip()
    return "" if v.lower() in ("null", "none", "n/a") else v[:tope]


def validar_evaluacion(d, texto: str, temas: list) -> dict:
    """Los ejercicios que de verdad estan en el documento, con los temas por su id."""
    if isinstance(d, list) and len(d) == 1:                   # a veces mete el objeto en una lista
        d = d[0]
    if not isinstance(d, dict) or d.get("clase") not in ("examen", "repaso", "solucion", "no"):
        raise ValueError("no dijo que es")
    if d["clase"] == "no":
        return {"clase": "no", "ejercicios": []}

    def pegado(v: str) -> str:
        # Un PDF de LaTeX trae "transmisi´on" y "incum plimiento": se compara sin espacios ni signos.
        return re.sub(r"[^a-z0-9]+", "", normalizar(v).replace("ı", "i"))
    en_texto = pegado(texto)

    def copiado(v: str) -> bool:
        palabras = [p for p in map(pegado, v.split()) if len(p) > 3]
        return sum(p in en_texto for p in palabras) >= 0.85 * len(palabras)

    contextos = [_parrafos(c, 6000) for c in d.get("contextos") or []]
    salida, vistos, pedidos = [], set(), 0
    for e in d.get("ejercicios") or []:
        if not isinstance(e, dict):
            continue
        pedidos += 1
        enunciado = _parrafos(e.get("enunciado"), 6000)
        ops = [re.sub(r"^\(?[A-Ha-h][).]\s+", "", _parrafos(o, 600)) for o in e.get("opciones") or []]
        ops = list(dict.fromkeys(o for o in ops if o))
        k = _numero(e.get("contexto"), 1, len(contextos)) if contextos else None
        contexto = contextos[int(k) - 1] if k else ""
        clave = (normalizar(contexto), normalizar(enunciado), normalizar(" ".join(ops)))
        if len(enunciado) < 8 or clave in vistos or not copiado(enunciado + " " + contexto):
            continue
        if ops and (not 2 <= len(ops) <= 8 or not (copiado(" ".join(ops)) or {normalizar(o) for o in ops} == {"verdadero", "falso"})):
            continue
        vistos.add(clave)
        ok = _numero(e.get("correcta"), 1, len(ops)) if ops else None
        solucion = _parrafos(e.get("solucion"), 6000)
        if solucion and not copiado(solucion):                # la escribio el modelo, no el archivo
            solucion = ""
        pagina = _numero(e.get("pagina"), 1, 2000)
        cuales = []
        for t in e.get("temas") if isinstance(e.get("temas"), list) else []:
            t = _numero(t, 1, len(temas)) if temas else None
            if t and temas[int(t) - 1]["id"] not in cuales:
                cuales.append(temas[int(t) - 1]["id"])
        salida.append({"tipo": "opcion" if ops else "abierta", "numero": _texto(e.get("numero"), 12), "pagina": int(pagina) if pagina else None,
                       "valor": _numero(e.get("valor"), 0.01, 100), "contexto": contexto or None, "enunciado": enunciado,
                       "concepto": _texto(e.get("concepto"), 160) or enunciado[:80], "opciones": ops or None,
                       "correcta": int(ok) if ok else None, "solucion": solucion or None,
                       "solucion_de": "archivo" if ok or (solucion and not ops) else None,
                       "en_archivo": e.get("figura") is True, "temas": [str(t) for t in cuales[:3]]})
        if ops and not ok:
            salida[-1]["solucion"] = None
    if not salida or len(salida) < 0.7 * pedidos:
        raise ValueError(f"{pedidos - len(salida)} de {pedidos} ejercicios no estan en el documento")
    return {"clase": d["clase"], "ejercicios": salida}


def _pedir_filas(llm: ClienteLLM, prompt: str, clave: str, salida: int, piensa: str) -> list[dict]:
    """La lista que se pidio. Vacia si volvio mal dos veces: quien llama lo anota, para no pedirlo en cada carga."""
    for temperatura in (0, 0.4):
        try:
            filas = [f for f in _pedir_json(llm, prompt, salida, piensa, temperatura)[0].get(clave) or [] if isinstance(f, dict)]
        except (ValueError, AttributeError, TypeError):
            continue
        if filas:
            return filas
    return []


def _pedir_json(llm: ClienteLLM, prompt: str, salida: int, piensa: str | None = None, temperatura: float = 0):
    data = llm.chat([{"role": "user", "content": prompt}], json_mode=True, temperatura=temperatura, proposito="parciales",
                    tokens_aprox=int(len(prompt.split()) * TOKENS_POR_PALABRA) + salida, paciencia=300, max_tokens=salida,
                    **({"piensa": piensa} if piensa else {}))
    return json_de_respuesta(data), data["_proveedor"]


def _lista_ejercicios(ejercicios: list[dict], revisar: bool = False) -> str:
    """Numerados; el contexto se escribe una vez, donde aparece por primera vez. Para revisar, las opciones al reves."""
    partes, donde = [], {}
    for n, e in enumerate(ejercicios, 1):
        c = e.get("contexto")
        datos = "" if not c else f"(con los datos del ejercicio {donde[c]})\n" if c in donde else f"DATOS:\n{c}\n\n"
        if c:
            donde.setdefault(c, n)
        ops = "".join(f"\n  {i}. {o}" for i, o in enumerate((e.get("opciones") or [])[::-1 if revisar else 1], 1))
        if revisar and not ops:
            ops = f"\nSOLUCION PROPUESTA:\n{e['solucion']}"
        partes.append(f"--- EJERCICIO {n}\n{datos}{e['enunciado']}{ops}")
    return "\n\n".join(partes)


def _dicho_en_clase(conn, materia_id, ejercicios: list[dict], tope: int = 7000) -> str:
    """Los trozos de clase y de diapositivas mas cercanos a cada ejercicio."""
    vectores = embeber([f"{e['concepto']}. {e['enunciado'][:700]} {' / '.join(e['opciones'] or [])[:300]}" for e in ejercicios], "query")
    trozos, palabras = {}, 0
    for v in vectores:
        for t in todas(conn, """
                (select c.id, c.texto from transcripcion_chunks c join transcripciones t on t.id = c.transcripcion_id
                 join sesiones_clase sc on sc.id = t.sesion_clase_id where sc.materia_id = %(m)s
                 order by c.embedding <=> %(v)s::vector limit 2)
                union all
                (select c.id, c.texto from material_chunks c join materiales mt on mt.id = c.material_id
                 where mt.materia_id = %(m)s and mt.tipo <> 'evaluacion' order by c.embedding <=> %(v)s::vector limit 2)""",
                       {"m": materia_id, "v": v}):
            n = len(t["texto"].split())
            if t["id"] not in trozos and palabras + n <= tope:
                trozos[t["id"]], palabras = t["texto"], palabras + n
    return "\n---\n".join(trozos.values()) or "(todavia no hay clases)"


def _resolver_grupo(conn, llm: ClienteLLM, c: dict, grupo: list[dict]) -> None:
    clase = _dicho_en_clase(conn, c["materia_id"], grupo)

    def pedir(prompt: str, clave: str, ejercicios: list[dict]) -> dict[int, dict]:
        filas = _pedir_filas(llm, prompt.format(materia=c["materia"], clase=clase, ejercicios=_lista_ejercicios(
            ejercicios, revisar=prompt is PROMPT_REVISAR)), clave, 20000, "high")
        return {int(n) - 1: f for f in filas if (n := _numero(f.get("n"), 1, len(ejercicios)))}

    resueltos = []
    for i, f in pedir(PROMPT_RESOLVER, "soluciones", grupo).items():
        e, solucion = grupo[i], _parrafos(f.get("solucion"), 6000)
        ok = _numero(f.get("correcta"), 1, len(e["opciones"])) if e["opciones"] else None
        if f.get("segura") is True and solucion and (ok or not e["opciones"]):
            resueltos.append({**e, "solucion": solucion, "correcta": int(ok) if ok else None})
    # Decir que esta seguro no basta: 1 de cada 9 estaba mal. Cuenta si al resolverlo otra vez da lo mismo.
    revision, claros = pedir(PROMPT_REVISAR, "revision", resueltos) if resueltos else {}, {}
    for i, e in enumerate(resueltos):
        f = revision.get(i, {})
        ok = _numero(f.get("correcta"), 1, len(e["opciones"])) if e["opciones"] else None
        if (ok and len(e["opciones"]) + 1 - int(ok) == e["correcta"]) if e["opciones"] else f.get("bien") is True:
            claros[e["id"]] = e
    for e in grupo:
        s = claros.get(e["id"])
        conn.execute("select solucionar_ejercicio(%s, %s, %s, %s)",
                     (e["id"], s and s["correcta"], s and s["solucion"],
                      None if s else "El archivo no trae la respuesta y el modelo no la tuvo clara."))
    print(f"  [{c['codigo']}] {len(claros)} de {len(grupo)} ejercicios resueltos", flush=True)


def resolver_ejercicios(conn, lote: int = 15) -> None:
    """Escribe la solucion de los que ningun archivo trae. Lo que no queda claro lleva su duda y no se practica."""
    faltan = todas(conn, "select * from ejercicios_sin_solucion()")
    llm = cliente_llm(conn)
    if not faltan or not llm.configurado() or _espera_al_grande(llm):
        return
    grupos = []
    for m in dict.fromkeys(e["materia_id"] for e in faltan):
        suyos = [e for e in faltan if e["materia_id"] == m]
        grupos += [suyos[k:k + lote] for k in range(0, len(suyos), lote)]
    with ThreadPoolExecutor(3) as ex:
        list(ex.map(lambda g: _resolver_grupo(conn, llm, g[0], g), grupos))


def _temas_numerados(conn, materia_id) -> tuple[list[dict], str]:
    temas = todas(conn, "select id, nombre, descripcion from temas where materia_id = %s order by nombre", (materia_id,))
    return temas, "\n".join(f"{i}. {t['nombre']}" + (f": {t['descripcion'][:160]}" if t["descripcion"] else "")
                            for i, t in enumerate(temas, 1)) or "(todavia ninguno: deja \"temas\" vacio)"


def leer_evaluacion(conn, llm: ClienteLLM, c: dict) -> dict:
    """Un archivo, ya validado. ValueError si no se pudo."""
    trozos = todas(conn, "select texto, pagina from material_chunks where material_id = %s order by orden", (c["material_id"],))
    texto, pagina = "", None
    for t in trozos:
        if t["pagina"] != pagina and t["pagina"] is not None:
            texto, pagina = texto + f"\n[pagina {t['pagina']}]", t["pagina"]
        texto += "\n" + t["texto"]
    texto = re.sub(r"\S+@\S+", "", texto)           # los correos no hacen falta y saldrian del PC
    temas, lista = _temas_numerados(conn, c["materia_id"])
    prompt = PROMPT_EVALUACION.format(materia=c["materia"], titulo=c["titulo"], temas=lista, texto=texto)
    error = None
    for temperatura in (0, 0.4):                    # con 0 otra vez, saldria el mismo error
        try:
            d, quien = _pedir_json(llm, prompt, 32000, temperatura=temperatura)
            return {**validar_evaluacion(d, texto, temas), "leido_por": quien}
        except (ValueError, AttributeError, TypeError) as e:
            error = e
    raise ValueError(str(error))


def leer_evaluaciones(conn, limite: int = EVALUACIONES_POR_PASADA) -> int:
    """Pasa al banco los parciales y repasos nuevos de la carpeta."""
    pendientes, leidas = todas(conn, "select * from evaluaciones_por_leer() limit %s", (limite,)), 0
    llm = cliente_llm(conn)
    if not pendientes or not llm.configurado() or _espera_al_grande(llm):
        return 0
    for c in pendientes:
        try:
            d = leer_evaluacion(conn, llm, c)
        except ValueError as e:
            # No se insiste con el mismo archivo hasta que cambie.
            print(f"  [{c['codigo']}] {c['titulo']}: no lo pude leer ({e})")
            d = {"clase": "no", "ejercicios": [], "leido_por": NO_SE_PUDO}
        r = una(conn, "select guardar_evaluacion(%s, %s) as r",
                (c["material_id"], Jsonb({**d, "archivo_en": c["archivo_en"].isoformat()})))["r"]
        print(f"  [{c['codigo']}] {c['titulo']}: {r.get('mensaje') or r.get('error')}", flush=True)
        leidas += bool(r.get("ok"))
    return leidas


def enlazar_ejercicios(conn) -> None:
    """Tema para los ejercicios que llegaron antes que la clase."""
    sin_tema = todas(conn, "select * from ejercicios_sin_tema()")
    llm = cliente_llm(conn)
    if not sin_tema or not llm.configurado() or _espera_al_grande(llm):
        return
    for materia_id in dict.fromkeys(e["materia_id"] for e in sin_tema):
        lote = [e for e in sin_tema if e["materia_id"] == materia_id][:40]
        temas, lista = _temas_numerados(conn, materia_id)
        prompt = PROMPT_ENLAZAR.format(materia=lote[0]["materia"], temas=lista, ejercicios="\n".join(
            f"{i}. {e['concepto']}: {re.sub(r'\s+', ' ', e['enunciado'])[:300]}" for i, e in enumerate(lote, 1)))
        suyos = {}
        for f in _pedir_filas(llm, prompt, "ejercicios", 6000, "medium"):
            try:
                n, cuales = int(f["n"]), [int(t) for t in f["t"]]
            except (KeyError, TypeError, ValueError):
                continue
            if all(1 <= t <= len(temas) for t in cuales):
                suyos[n] = [temas[t - 1]["id"] for t in cuales]
        # Los que quedan sin tema tambien se anotan: se vuelve a intentar cuando haya temas nuevos.
        for n, e in enumerate(lote, 1):
            conn.execute("select enlazar_ejercicio(%s, %s::uuid[])", (e["id"], suyos.get(n, [])))
        print(f"  [{lote[0]['codigo']}] {sum(map(bool, suyos.values()))} de {len(lote)} ejercicios de parciales con tema nuevo", flush=True)


def parciales_al_dia(conn, limite: int = EVALUACIONES_POR_PASADA) -> int:
    try:
        leidas = leer_evaluaciones(conn, limite)
        resolver_ejercicios(conn)
        enlazar_ejercicios(conn)
        conn.execute("select pesar_temas(m.id) from materias m join semestres s on s.id = m.semestre_id and s.activo")
        return leidas
    except LLMNoDisponible as e:
        print(f"  Parciales: sin modelos por ahora ({e}).")
        return 0


def cmd_parciales(conn, a) -> None:
    if a.releer:
        n = conn.execute("""update evaluaciones_leidas set archivo_en = '-infinity' where material_id in (
                              select id from materiales where titulo ilike %s)""", (f"%{a.releer}%",)).rowcount
        if not n:
            sys.exit(f"No hay un parcial ya leido con '{a.releer}' en el titulo.")
        # Lo que quedo con dudas tambien se intenta otra vez.
        conn.execute("""update ejercicios e set duda = null from ejercicio_fuentes f join materiales m on m.id = f.material_id
                        where f.ejercicio_id = e.id and e.solucion_de is null and m.titulo ilike %s""", (f"%{a.releer}%",))
    parciales_al_dia(conn, a.limite)
    for m in todas(conn, """select m.codigo, banco_de(m.id) as b from materias m
                            join semestres s on s.id = m.semestre_id and s.activo
                            where %(m)s::text is null or m.id = resolver_materia(%(m)s) order by 1""", {"m": a.materia}):
        b = m["b"]
        if not b["ejercicios"]:
            continue
        print(f"\n{m['codigo']}: {b['ejercicios']} ejercicios, {b['practicables']} para practicar"
              + (f", {b['por_leer']} archivos por leer" if b["por_leer"] else ""))
        for c in b["cortes"]:
            print(f"  {c['corte'] or 'Sin corte'} ({c['examenes']} parciales, {c['repasos']} repasos)")
            for t in c["temas"][:5]:
                print(f"    {float(t['peso']):4.0%}  {t['tema']}")


# =============================================================
# 6e. ENTREGAS DE BRIGHTSPACE
# =============================================================
# El enlace del calendario lleva una clave: con el se ven las entregas sin
# iniciar sesion. Por eso vive en .env y no sale en mensajes ni en la base.

def enlaces_brightspace() -> list[str]:
    return [re.sub(r"^webcals?://", "https://", u) for u in re.split(r"[;\s]+", os.environ.get("BRIGHTSPACE_ICAL", "")) if u]


def leer_brightspace(conn) -> tuple[list[dict], list[dict]]:
    """(entregas, lo que no se reconocio). ValueError con el motivo si no se puede leer."""
    textos = []
    for url in enlaces_brightspace():
        if not url.startswith("https://"):
            raise ValueError("BRIGHTSPACE_ICAL no es un enlace https")
        try:
            r = httpx.get(url, timeout=30, follow_redirects=True,
                          headers={"Accept": "text/calendar", "User-Agent": "Mozilla/5.0 (compatible; calendario)"})
        except (httpx.HTTPError, httpx.InvalidURL) as e:
            raise ValueError(f"no respondió ({type(e).__name__})") from None      # el mensaje de httpx trae el enlace
        if r.status_code in (401, 403, 404, 410):
            raise ValueError("el enlace ya no sirve: cópialo otra vez de Brightspace")
        if r.status_code >= 400:
            raise ValueError(f"respondió con el error {r.status_code}")
        if "BEGIN:VCALENDAR" not in r.text:
            raise ValueError("el enlace no trae un calendario: revisa que esté completo en .env")
        textos.append(r.text)
    return brightspace.entregas("\n".join(textos), todas(conn, """
        select m.codigo, m.nrc, m.nombre from materias m
        join semestres s on s.id = m.semestre_id and s.activo"""))


def brightspace_al_dia(conn, forzar=False) -> bool:
    """Lo nuevo a la bandeja. En la carga automatica, una vez por hora."""
    if not enlaces_brightspace() or (not forzar and una(
            conn, "select 1 from brightspace_lectura where leido_en > now() - interval '55 minutes'")):
        return True
    try:
        si, no = leer_brightspace(conn)
    except ValueError as e:
        conn.execute("select fallo_brightspace(%s)", (str(e),))
        print(f"  Brightspace: {e}.")
        return False
    ahora = datetime.now(timezone.utc)
    resto = [x for x in no if x["motivo"] in ("materia desconocida", "no parece una entrega", "sin fecha")
             and (not x["fecha"] or x["fecha"] > ahora)][:40]

    def en_json(filas):
        return Jsonb([{**x, "fecha": x["fecha"] and x["fecha"].isoformat()} for x in filas])

    r = una(conn, "select guardar_brightspace(%s, %s) as r", (en_json(si), en_json(resto)))["r"]
    if r["nuevas"]:
        print(f"  Brightspace: {r['nuevas']} entregas nuevas en la bandeja.")
    for aviso in r["avisos"]:
        print(f"  Brightspace: {aviso}.")
    return True


def cmd_brightspace(conn, a) -> None:
    if not enlaces_brightspace():
        sys.exit("Falta BRIGHTSPACE_ICAL en .env. Los pasos estan en GUIA.md, 'Entregas de Brightspace'.")
    if not a.ver:
        if not brightspace_al_dia(conn, forzar=True):
            sys.exit(1)
        e = una(conn, "select estado_brightspace() as r")["r"]
        print(f"Leido: {e['entregas']} actividades, {len(e['resto'])} sin reconocer.")
        return
    try:
        si, no = leer_brightspace(conn)
    except ValueError as e:
        sys.exit(f"No se pudo leer: {e}.")
    ahora = datetime.now(timezone.utc)
    vienen = [x for x in si if x["fecha"] >= ahora]
    print(f"{len(vienen)} entregas por venir y {len(si) - len(vienen)} que ya pasaron. No se guardo nada.\n")
    for x in vienen:
        print(f"  {DIAS[x['fecha'].weekday()][:3]} {x['fecha']:%d/%m %H:%M}  {x['materia']:9} {x['tipo']:10} {x['titulo']}")
    for motivo in sorted({x["motivo"] for x in no}):
        grupo = [x for x in no if x["motivo"] == motivo]
        print(f"\n{len(grupo)} fuera ({motivo}):")
        for x in grupo[:15]:
            print(f"  {x['titulo']}" + (f"  [{x['curso']}]" if x["curso"] else ""))
        if len(grupo) > 15:
            print(f"  ... y {len(grupo) - 15} mas")


# =============================================================
# 7. INGESTA DE CLASES
# =============================================================

def agrupar_clases(raiz: Path, ignorar, solo_materia=None):
    grupos: dict[tuple, list[Path]] = {}
    cortes: dict[tuple, str | None] = {}
    for ruta, rel in recorrer(raiz, ignorar):
        if not es_transcripcion(ruta):
            continue
        clave = parsear_nombre(ruta)
        if clave is None:
            print(f"  nombre con fecha u hora invalida, lo salto: {ruta.name}")
            continue
        if solo_materia and clave[0] != solo_materia.upper():
            continue
        grupos.setdefault(clave, []).append(ruta)
        cortes.setdefault(clave, corte_de(rel))
    for k in grupos:
        grupos[k].sort(key=lambda r: (parsear_parte(r), r.name))
    return grupos, cortes


def inspeccionar(conn, nombre_semestre=None):
    s = semestre(conn, nombre_semestre)
    raiz = carpeta_semestre(s)
    grupos, cortes = agrupar_clases(raiz, cargar_cfg_ignorar(s))
    conocidas = {r["codigo"] for r in todas(
        conn, "select codigo from materias where semestre_id = %s", (s["id"],))}
    hechas = {(r["codigo"], r["fecha"]): r["con_resumen"] for r in todas(conn, """
        select m.codigo, sc.fecha, sc.resumen is not null as con_resumen
        from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        join transcripciones t on t.sesion_clase_id = sc.id and t.estado = 'lista'
        where m.semestre_id = %s""", (s["id"],))}

    print(f"\n{s['nombre']}  ->  {raiz}\n")
    por_materia: dict[str, int] = {}
    for (cod, f, h), rutas in sorted(grupos.items(), key=lambda kv: (kv[0][0], kv[0][1])):
        if (cod, f) in hechas:
            estado = "ingerida" if hechas[(cod, f)] else "ingerida, SIN EXTRAER (cli extraer)"
        else:
            estado = "PENDIENTE" if cod in conocidas else "materia no configurada"
        partes = f" ({len(rutas)} partes)" if len(rutas) > 1 else ""
        fmt = detectar_formato(rutas[0].read_text(encoding="utf-8", errors="replace")[:4000])
        print(f"  {cod} {f} {h or ''}{partes:12} [{fmt}]  {estado}")
        por_materia[cod] = por_materia.get(cod, 0) + 1
    print(f"\n{sum(por_materia.values())} clases: " +
          ", ".join(f"{k}={v}" for k, v in sorted(por_materia.items())))


def procesar_clase(conn, s, rutas, codigo, fecha, hora, corte, con_extraccion, forzar):
    texto_crudo, segmentos = leer_partes(rutas)
    if not segmentos:
        return "vacio o ilegible"

    res = una(conn, "select registrar_sesion_clase(%s, %s, %s, %s) as r",
              (codigo, fecha, hora, corte))["r"]
    if not res["ok"]:
        return f"ERROR: {res['error']}"
    sesion_id = res["id"]

    previa = una(conn, "select estado from transcripciones where sesion_clase_id = %s",
                 (sesion_id,))
    if previa and previa["estado"] == "lista" and not forzar:
        return "ya procesada (usa --forzar para rehacer)"

    mat = una(conn, "select nombre from materias where id = %s", (res["materia_id"],))

    # Los embeddings se calculan ANTES de abrir la transaccion para no
    # tenerla abierta mientras el modelo trabaja.
    chunks = chunkear(segmentos)
    contexto = f"Materia: {mat['nombre']}. Clase del {fecha.isoformat()}. "
    vectores = embeber([contexto + c["texto"] for c in chunks], "passage")

    rutas_rel = ";".join(str(Path(s["carpeta"]) / r.relative_to(DATOS / s["carpeta"]))
                         .replace("\\", "/") for r in rutas)
    dur = max((x[1] or 0) for x in segmentos) if segmentos[0][0] is not None else None

    # La transcripcion y sus chunks entran juntos o no entran. Queda
    # 'lista' aqui: buscar ya funciona aunque la extraccion venga despues.
    with conn.transaction():
        tid = una(conn, "select registrar_transcripcion(%s, %s, %s, %s) as id",
                  (sesion_id, rutas_rel, texto_crudo, int(dur) if dur else None))["id"]
        with conn.cursor() as cur:
            cur.executemany(
                "insert into transcripcion_chunks "
                "(transcripcion_id, orden, texto, inicio_seg, fin_seg, embedding) "
                "values (%s, %s, %s, %s, %s, %s::vector)",
                [(tid, i, c["texto"], c["inicio_seg"], c["fin_seg"], v)
                 for i, (c, v) in enumerate(zip(chunks, vectores))])
        conn.execute("update transcripciones set estado = 'lista', chunks_generados = %s, "
                     "procesada_en = now() where id = %s", (len(chunks), tid))

    resumen = f"{len(chunks)} chunks"
    if con_extraccion:
        resumen += ", " + extraer_sesion(conn, sesion_id)
    return resumen


def ingestar(conn, args):
    s = semestre(conn, args.semestre)
    raiz = carpeta_semestre(s)
    con_extraccion = not args.sin_extraccion
    if con_extraccion and not cliente_llm(conn).configurado():
        sys.exit("No hay ningun modelo configurado (LLM_CADENA en .env). O usa --sin-extraccion.")

    grupos, cortes = agrupar_clases(raiz, cargar_cfg_ignorar(s), args.materia)
    claves = sorted(grupos, key=lambda k: (k[1], k[0]))
    if args.limite:
        claves = claves[:args.limite]
    print(f"{s['nombre']}: {len(claves)} clases en la carpeta\n")

    for i, clave in enumerate(claves, 1):
        codigo, fecha, hora = clave
        print(f"[{i}/{len(claves)}] {codigo} {fecha}", flush=True)
        try:
            print("   ", procesar_clase(conn, s, grupos[clave], codigo, fecha, hora,
                                        cortes[clave], con_extraccion, args.forzar), flush=True)
        except LLMNoDisponible as e:
            print(f"    Sin modelos para extraer: {e}")
            print("    Sigo solo con chunks y embeddings; despues corre 'cli extraer'.")
            con_extraccion = False
        except Exception as e:
            print(f"    ERROR: {e}")

    embeber_temas(conn)
    # El corpus cambio: se rehace el vocabulario (IDF) y las
    # estadisticas que usa el planificador de consultas.
    conn.execute("select refrescar_lexemas()")
    conn.execute("select analizar_tablas()")
    print("\nListo. Revisa la bandeja con: docker compose run --rm cli revisar")


# =============================================================
# 7b. AUTOMATICO: lo que corre solo cuando aparece algo nuevo
# =============================================================
# Lo llama scripts/windows/agente_automatico.ps1 cada cierto tiempo. Cada
# paso mira la base para saber que falta, asi que se puede cortar y repetir:
#   1. registra los archivos nuevos
#   2. carga las transcripciones que ya vienen hechas (.txt, .srt)
#   3. crea la clase de cada grabacion sin texto y la manda a Whisper
#   4. saca resumen, temas y fechas de las clases que aun no los tienen
# Whisper trabaja aparte: lo que se encola en 3 se resume en la pasada
# siguiente.

def _encolar_audio(conn, codigo, fecha, hora, corte, material_id, nombre) -> None:
    r = una(conn, "select registrar_sesion_clase(%s, %s, %s, %s) as r",
            (codigo, fecha, hora, corte))["r"]
    if not r["ok"]:
        print(f"  {nombre}: {r['error']}")
        return
    # Con texto no hay nada que hacer; si ya fallo o la cancelaste, no se insiste.
    if una(conn, """select 1 from transcripciones where sesion_clase_id = %(c)s
                    union all
                    select 1 from trabajos_transcripcion where sesion_clase_id = %(c)s""",
           {"c": r["id"]}):
        return
    q = una(conn, "select encolar_transcripcion(%s, %s) as r", (r["id"], material_id))["r"]
    print(f"  {nombre}: {q.get('mensaje') or q.get('error')}")


def encolar_grabaciones(conn, s, raiz, ignorar) -> None:
    grupos: dict[tuple, list] = {}
    for ruta, rel in recorrer(raiz, ignorar):
        if es_entrada(rel):
            registrar_entrada(conn, s, ruta, rel)
        elif (EXT_MATERIAL.get(rel.suffix.lower()) in ("audio", "video")
              and any(x.lower() == "clases" for x in rel.parts) and parsear_nombre(ruta)):
            grupos.setdefault(parsear_nombre(ruta), []).append((ruta, rel))
    for (codigo, fecha, hora), archivos in sorted(grupos.items(), key=lambda g: (g[0][1], g[0][0])):
        # Misma materia y dia: sin hora en el nombre basta con que haya una clase con texto.
        if una(conn, """select 1 from sesiones_clase sc
                        join materias m on m.id = sc.materia_id
                        join transcripciones t on t.sesion_clase_id = sc.id
                        where m.semestre_id = %s and m.codigo = %s and sc.fecha = %s
                          and (%s::time is null or sc.hora_inicio = %s::time)""",
               (s["id"], codigo, fecha, hora, hora)):
            continue
        ruta, rel = archivos[0]
        if len(archivos) > 1:
            print(f"  {codigo} {fecha}: tiene {len(archivos)} grabaciones; unelas en una sola "
                  f"o dales la hora en el nombre (CODIGO_FECHA_HHMM).")
            continue
        m = una(conn, "select id from materiales where ruta_archivo = %s",
                (str(Path(s["carpeta"]) / rel).replace("\\", "/"),))
        if m:
            _encolar_audio(conn, codigo, fecha, hora, corte_de(rel), m["id"], ruta.name)


def registrar_entrada(conn, s, ruta, rel) -> None:
    """Una grabacion con el nombre que le puso el celular: su clase es la que toco a esa hora."""
    destino = str(Path(s["carpeta"]) / rel).replace("\\", "/")
    if una(conn, "select 1 from materiales where ruta_archivo = %s", (destino,)):
        return
    estricto, momento = parsear_nombre(ruta), momento_grabacion(ruta.stem)
    if estricto:
        codigo, fecha, hora = estricto
    elif momento:
        fecha, h = momento
        b = todas(conn, """
            select m.codigo, b.hora_inicio from bloques_horario b
            join materias m on m.id = b.materia_id
            where m.semestre_id = %(s)s and b.dia_semana = extract(isodow from %(f)s::date)
              and %(h)s::time between b.hora_inicio - interval '20 minutes' and b.hora_fin
            order by abs(extract(epoch from b.hora_inicio - %(h)s::time)) limit 1""",
                  {"s": s["id"], "f": fecha, "h": h})
        if not b:
            print(f"  {ruta.name}: a esa hora no hay clase en el horario; cargala desde el panel.")
            return
        codigo, hora = b[0]["codigo"], b[0]["hora_inicio"]
    else:
        print(f"  {ruta.name}: el nombre no trae fecha y hora, no se de que clase es.")
        return
    materia = una(conn, "select id from materias where semestre_id = %s and codigo = %s",
                  (s["id"], codigo))
    if not materia:
        print(f"  {ruta.name}: {codigo} no es una materia de este semestre.")
        return
    mid = una(conn, "select registrar_material(%s,%s,%s,%s,%s,%s,%s,%s) as id", (
        s["id"], materia["id"], f"{codigo}_{fecha.isoformat()}",
        EXT_MATERIAL[rel.suffix.lower()], None, destino,
        rel.suffix.lower().lstrip("."), ruta.stat().st_size))["id"]
    _encolar_audio(conn, codigo, fecha, hora, None, mid, ruta.name)


def hay_otra_pasada(conn) -> bool:
    # Dos pasadas a la vez se pisarian; el candado se suelta al cerrar la conexion.
    if una(conn, "select pg_try_advisory_lock(hashtext('cli-automatico')) as ok")["ok"]:
        return False
    print("Ya hay otra pasada en curso.")
    return True


def automatico(conn, args) -> None:
    if hay_otra_pasada(conn):
        return
    s = una(conn, "select * from semestres where activo")
    if s:
        brightspace_al_dia(conn)
    if not s or not s.get("carpeta"):
        print("No hay semestre activo con carpeta: nada mas que hacer.")
        return
    raiz, ignorar = carpeta_semestre(s), cargar_cfg_ignorar(s)
    print(f"== {s['nombre']}")
    materiales(conn, listar=False)

    grupos, cortes = agrupar_clases(raiz, ignorar)
    hechas = {(r["codigo"], r["fecha"]) for r in todas(conn, """
        select m.codigo, sc.fecha from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        join transcripciones t on t.sesion_clase_id = sc.id and t.estado = 'lista'
        where m.semestre_id = %s""", (s["id"],))}
    conocidas = {r["codigo"] for r in todas(
        conn, "select codigo from materias where semestre_id = %s", (s["id"],))}
    nuevas = 0
    for (codigo, fecha, hora), rutas in sorted(grupos.items(), key=lambda g: (g[0][1], g[0][0])):
        if codigo not in conocidas or (codigo, fecha) in hechas:
            continue
        try:
            print(f"  {codigo} {fecha}:", procesar_clase(
                conn, s, rutas, codigo, fecha, hora, cortes[(codigo, fecha, hora)], False, False))
            nuevas += 1
        except Exception as e:
            print(f"  {codigo} {fecha}: ERROR: {e}")

    encolar_grabaciones(conn, s, raiz, ignorar)

    pendientes = todas(conn, """
        select sc.id, sc.fecha, m.codigo from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        join transcripciones t on t.sesion_clase_id = sc.id and t.estado = 'lista'
        where m.semestre_id = %s and sc.resumen is null
          and (t.error is null or t.error not like 'extraccion:%%' or t.procesada_en > now() - interval '1 day')
        order by sc.fecha desc""", (s["id"],))
    if pendientes and cliente_llm(conn).configurado():
        for c in pendientes:
            try:
                print(f"  {c['codigo']} {c['fecha']}:", extraer_sesion(conn, c["id"]), flush=True)
                nuevas += 1
            except LLMNoDisponible as e:
                print(f"  Sin modelos por ahora: {e}. Sigo en la proxima pasada.")
                break
    # Al final: la primera vez son cientos de archivos y las clases van antes.
    nuevas += leer_materiales(conn)
    nuevas += programas_al_dia(conn)
    nuevas += parciales_al_dia(conn)
    if nuevas:
        embeber_temas(conn)
        conn.execute("select refrescar_lexemas()")
        conn.execute("select analizar_tablas()")
    grafo_al_dia(conn)
    print("Al dia." if not nuevas else f"Listo: {nuevas} pasos hechos.")


# =============================================================
# 8. REVISION, BUSQUEDA Y ESTADO
# =============================================================

def revisar(conn, descartar_vencidas=False):
    if descartar_vencidas:
        r = una(conn, "select purgar_propuestas_vencidas() as r")["r"]
        print(f"{r['purgadas']} propuestas con fecha ya pasada descartadas.")
    props = todas(conn, "select * from v_propuestas")
    if not props:
        print("Bandeja vacia.")
        return
    vencidas = sum(1 for p in props if p["vencida"])
    print(f"\n{len(props)} propuestas pendientes"
          + (f" ({vencidas} con fecha ya pasada: 'cli revisar --descartar-vencidas' "
             f"las quita de un golpe)" if vencidas else ""))
    print("  [a] aceptar   [r] rechazar   [s] saltar   [q] salir\n")
    aceptar, rechazar = [], []
    for i, p in enumerate(props, 1):
        conf = f"{float(p['confianza']):.0%}" if p["confianza"] is not None else "?"
        print(f"[{i}/{len(props)}] {p['titulo']}")
        print(f"    {p['materia'] or '?'} | {p['subtipo'] or '?'} | "
              f"fecha {p['fecha'] or 'sin fecha'}{' (YA PASO)' if p['vencida'] else ''} "
              f"| confianza {conf}")
        if p["cita_texto"]:
            print(f"    \"{p['cita_texto'][:160]}\"")
        if p["clase_origen"]:
            mins = f" min {p['inicio_seg'] // 60}" if p["inicio_seg"] else ""
            print(f"    clase del {p['clase_origen']}{mins}")
        try:
            r = input("    > ").strip().lower()
        except EOFError:
            print("\n(sin terminal interactiva: corre con 'docker compose run --rm cli revisar')")
            break
        if r == "q":
            break
        if r == "a":
            aceptar.append(p["id"])
        elif r == "r":
            rechazar.append(p["id"])
        print()

    if aceptar:
        res = una(conn, "select aceptar_propuestas(%s::uuid[]) as r", (aceptar,))["r"]
        fallos = [x for x in res if not x.get("ok")]
        print(f"{len(aceptar) - len(fallos)} aceptadas")
        for f in fallos:
            print(f"  fallo: {f.get('error')}")
    if rechazar:
        conn.execute("select rechazar_propuestas(%s::uuid[])", (rechazar,))
        print(f"{len(rechazar)} rechazadas")


def buscar(conn, consulta, materia=None):
    vec = embeber([consulta], "query")[0]
    mid = una(conn, "select resolver_materia(%s) as id", (materia,))["id"] if materia else None
    r = todas(conn, """select * from buscar_transcripciones(
                         p_query => %s, p_embedding => %s::vector,
                         p_materia_id => %s, p_limite => 6)""", (consulta, vec, mid))
    mat = todas(conn, """select * from buscar_en_materiales(
                           p_query => %s, p_embedding => %s::vector,
                           p_materia_id => %s, p_limite => 6)""", (consulta, vec, mid))
    if not r and not mat:
        print("Sin resultados.")
        return
    for i, x in enumerate(r, 1):
        marca = f" min {x['inicio_seg'] // 60}" if x["inicio_seg"] is not None else ""
        print(f"\n[{i}] {x['codigo']} | {x['fecha']}{marca} | score {x['score']:.4f}")
        print(f"    {x['texto'][:400]}")
    for i, x in enumerate(mat, 1):
        marca = f" pag. {x['pagina']}" if x["pagina"] is not None else ""
        print(f"\n[M{i}] {x['codigo'] or '-'} | {x['tipo']} | {x['titulo']}{marca} | score {x['score']:.4f}")
        print(f"    {x['texto'][:400]}")
    print()


def uso(conn, dias=7):
    filas = todas(conn, "select * from v_uso_llm where dia > current_date - %s", (dias,))
    if not filas:
        print("Todavia no hay llamadas al LLM registradas.")
        return
    print(f"\n{'dia':10} {'proveedor':8} {'modelo':26} {'ok':>5} {'429':>5} {'err':>4} "
          f"{'tokens ent.':>12} {'tokens sal.':>12} {'ms':>6}")
    for f in filas:
        print(f"{f['dia']!s:10} {f['proveedor']:8} {f['modelo'][:26]:26} {f['exitosas']:5} "
              f"{f['sin_cuota']:5} {f['errores']:4} {f['tokens_entrada']:12} "
              f"{f['tokens_salida']:12} {f['ms_promedio'] or 0:6.0f}")
    print()


def estado(conn):
    print("\nSemestres:")
    for s in todas(conn, "select * from v_semestres"):
        print(f"  {'*' if s['activo'] else ' '} {s['nombre']:28} {s['fecha_inicio']} a "
              f"{s['fecha_fin']}  materias={s['materias']} clases={s['clases_registradas']} "
              f"tareas={s['tareas']}")
    print("\nIngesta del semestre activo:")
    for r in todas(conn, """
            select v.*, (select count(*) from sesiones_clase sc join materias m
                           on m.id = sc.materia_id
                          where m.codigo = v.codigo and sc.resumen is not null
                            and m.semestre_id = (select id from semestres where activo)) as extraidas
            from v_ingesta v"""):
        print(f"  {r['codigo']:8} {r['materia'][:32]:32} clases={r['sesiones']:3} "
              f"extraidas={r['extraidas']:3} chunks={r['chunks']}")
    n = una(conn, "select count(*) as n from materiales")["n"]
    p = una(conn, "select count(*) as n from v_propuestas")["n"]
    t = una(conn, "select count(*) as n from temas")["n"]
    leido = una(conn, """select count(*) filter (where estado = 'lista') as ok,
                                count(*) filter (where estado = 'sin_texto') as vacios,
                                count(*) filter (where estado = 'error') as errores
                         from material_lecturas""")
    print(f"\nContenido leido: {leido['ok']} materiales, {leido['vacios']} sin texto, "
          f"{leido['errores']} con error")
    print(f"Materiales: {n}   Temas: {t}   Propuestas pendientes: {p}")
    print("\nModelos para trabajo por lotes:")
    for e in cliente_llm(conn).estado():
        cupo = (f"  ({e['usadas_hoy']} de {e['presupuesto_diario']} peticiones de hoy)"
                if e["presupuesto_diario"] else "")
        print(f"  {e['proveedor']}: {e['modelo']}{cupo}"
              f"{'' if e['disponible'] else '  -> ' + e['motivo']}")
    print()


# =============================================================
# main
# =============================================================

def main():
    ap = argparse.ArgumentParser(prog="cli", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    c = sub.add_parser("configurar", help="Carga un semestre desde un YAML")
    c.add_argument("yaml", type=Path)

    i = sub.add_parser("inspeccionar", help="Lista las clases encontradas, sin tocar nada")
    i.add_argument("--semestre")

    m = sub.add_parser("materiales", help="Registra los archivos de la carpeta del semestre")
    m.add_argument("--semestre")
    m.add_argument("--dry-run", action="store_true")

    le = sub.add_parser("leer", help="Lee el contenido de diapositivas, talleres, parciales, codigo y circuitos")
    le.add_argument("--forzar", action="store_true", help="Releer tambien lo ya leido")
    le.add_argument("--limite", type=int, help="Leer como maximo N archivos")
    le.add_argument("--solo", help="Solo los que tengan esto en el titulo")

    g = sub.add_parser("ingestar", help="Ingiere las transcripciones de clase")
    g.add_argument("--semestre")
    g.add_argument("--materia", help="Solo esta materia (codigo)")
    g.add_argument("--sin-extraccion", action="store_true",
                   help="Solo chunks y embeddings, sin llamar al LLM")
    g.add_argument("--forzar", action="store_true", help="Rehacer clases ya procesadas")
    g.add_argument("--limite", type=int, help="Procesar como maximo N clases")

    x = sub.add_parser("extraer", help="Resumen, temas y compromisos de las clases ya ingeridas")
    x.add_argument("--semestre")
    x.add_argument("--materia", help="Solo esta materia (codigo)")
    x.add_argument("--todas", action="store_true", help="Rehacer tambien las ya extraidas")
    x.add_argument("--limite", type=int, help="Procesar como maximo N clases")

    r = sub.add_parser("revisar", help="Aceptar o rechazar propuestas detectadas")
    r.add_argument("--descartar-vencidas", action="store_true",
                   help="Rechaza de un golpe las que tienen fecha ya pasada")

    b = sub.add_parser("buscar", help="Prueba la busqueda en transcripciones")
    b.add_argument("consulta")
    b.add_argument("--materia")

    pu = sub.add_parser("puentes",
                        help="Vectoriza los temas y valida con el LLM los puentes entre materias")
    pu.add_argument("--umbral", type=float, default=0.80,
                    help="Similitud minima para considerar un par de temas como candidato a puente")
    pu.add_argument("--solo-vectores", action="store_true",
                    help="Solo vectoriza los temas nuevos, sin llamar al LLM")

    g = sub.add_parser("grafo", help="Grafo de prerrequisitos (Neo4j)")
    g.add_argument("accion", choices=["cargar", "extraer", "exportar", "estado"],
                   help="cargar: nodos + semilla | extraer: pendientes con el LLM | "
                        "exportar: respaldo en grafo/ | estado: resumen")
    g.add_argument("--archivo", default="/grafo/prerrequisitos.json",
                   help="Para cargar: la semilla o un respaldo de 'grafo exportar'")
    g.add_argument("--proveedor", help="Para extraer: usa SOLO ese modelo (nube, local...)")
    g.add_argument("--limite", type=int, default=0, help="Para extraer: maximo de temas (0 = todos)")
    g.add_argument("--materia", help="Para extraer: solo los temas de esa materia")

    pr = sub.add_parser("programa", help="Lee el programa de cada materia y ubica en el los temas de clase")
    pr.add_argument("--materia", help="Solo mostrar o releer esta materia")
    pr.add_argument("--releer", action="store_true", help="Volver a leer el archivo de esa materia")

    pa = sub.add_parser("parciales", help="Pasa al banco los parciales viejos de la carpeta y dice que temas salen mas")
    pa.add_argument("--materia", help="Solo mostrar esta materia")
    pa.add_argument("--limite", type=int, default=EVALUACIONES_POR_PASADA, help="Leer como maximo N archivos")
    pa.add_argument("--releer", metavar="TITULO", help="Volver a leer los que tengan esto en el titulo")

    bs = sub.add_parser("brightspace", help="Lee el calendario de Brightspace y manda lo nuevo a la bandeja")
    bs.add_argument("--ver", action="store_true", help="Solo mostrar que trae y que reconocio, sin guardar nada")

    u = sub.add_parser("uso", help="Consumo del LLM por dia y proveedor")
    u.add_argument("--dias", type=int, default=7)

    sub.add_parser("estado", help="Resumen de semestres e ingesta")
    sub.add_parser("automatico", help="Carga lo nuevo de la carpeta: clases, grabaciones y materiales")

    cg = sub.add_parser("calendario", help="Imprime en JSON la agenda para el calendario de Google")
    cg.add_argument("--dias", type=int, default=60)

    a = ap.parse_args()
    conn = conectar()
    try:
        match a.cmd:
            case "configurar":
                configurar(conn, a.yaml)
            case "inspeccionar":
                inspeccionar(conn, a.semestre)
            case "materiales":
                materiales(conn, a.semestre, a.dry_run)
            case "calendario":
                print(json.dumps(una(conn, "select calendario_google(%s) as r", (a.dias,))["r"], ensure_ascii=False))
            case "leer":
                if not hay_otra_pasada(conn):
                    print(f"{leer_materiales(conn, a.forzar, a.limite, a.solo)} archivos leidos.")
            case "ingestar":
                ingestar(conn, a)
            case "extraer":
                cmd_extraer(conn, a)
            case "revisar":
                revisar(conn, a.descartar_vencidas)
            case "buscar":
                buscar(conn, a.consulta, a.materia)
            case "puentes":
                n = embeber_temas(conn)
                if n:
                    print(f"{n} temas vectorizados.")
                if not a.solo_vectores:
                    validar_puentes(conn, a.umbral)
            case "grafo":
                cmd_grafo(conn, a)
            case "programa":
                cmd_programa(conn, a)
            case "parciales":
                cmd_parciales(conn, a)
            case "brightspace":
                cmd_brightspace(conn, a)
            case "uso":
                uso(conn, a.dias)
            case "estado":
                estado(conn)
            case "automatico":
                automatico(conn, a)
    except psycopg.Error as e:
        sys.exit(f"Error de la base de datos: {e.diag.message_primary or e}")
    except KeyboardInterrupt:
        sys.exit("\nInterrumpido. Lo que ya se guardo, queda guardado.")


if __name__ == "__main__":
    main()
