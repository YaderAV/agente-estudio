"""
Carga manual desde el panel: semestre, materias, horario, clases y
materiales, sin archivo YAML ni carpeta del semestre.

Igual que el resto de la API, cada endpoint llama una funcion de la
base (db/init/10_carga_manual.sql) y las reglas viven alli. Aqui solo
esta lo que la base no puede hacer sola:

  - trocear y vectorizar el texto de una clase (transcripcion.py y el
    microservicio de embeddings, los mismos que usa "cli ingestar");
  - guardar en disco los archivos que se suben (volumen agente_subidos).
"""

import os
import re
import shutil
import time
import uuid
from datetime import date
from pathlib import Path
from typing import Optional
from uuid import UUID

import httpx
from fastapi import APIRouter, HTTPException, Query, Request
from pydantic import BaseModel, Field
from starlette.concurrency import run_in_threadpool

from bd import armar_llamada, filas, fn_escalar, pool, una
from transcripcion import chunkear, duracion, unir_partes

router = APIRouter()

EMBEDDINGS_URL = os.environ.get("EMBEDDINGS_URL", "http://embeddings:8001")
SUBIDOS = Path(os.environ.get("SUBIDOS_DIR", "/subidos")).resolve()
PREFIJO = "@subidos/"               # asi empieza materiales.ruta_archivo de lo subido
MAX_SUBIDA = int(os.environ.get("MAX_SUBIDA_MB", "200") or 200) * 1024 * 1024


def ruta_subida(ruta: str) -> Optional[Path]:
    """Ruta en disco de un archivo subido, o None si la ruta saldria del volumen."""
    if not ruta.startswith(PREFIJO):
        return None
    p = (SUBIDOS / ruta[len(PREFIJO):]).resolve()
    return p if SUBIDOS in p.parents else None


def borrar_subida(ruta: Optional[str]) -> None:
    """Borra un archivo subido y su carpeta (una por archivo)."""
    p = ruta_subida(ruta or "")
    if p is None:
        return
    shutil.rmtree(p.parent, ignore_errors=True)


# =============================================================
# Semestre
# =============================================================

class SemestreDatos(BaseModel):
    nombre: str = Field(..., max_length=120)
    fecha_inicio: date
    fecha_fin: date
    activar: bool = True
    periodo: Optional[str] = Field(None, max_length=40)


FIRMA_SEMESTRE = {"nombre": "text", "fecha_inicio": "date", "fecha_fin": "date",
                  "activar": "boolean", "periodo": "text", "id": "uuid"}


@router.post("/semestres", tags=["carga manual"])
def crear_semestre(s: SemestreDatos):
    """Crea un semestre y, si activar, lo deja activo (el anterior queda archivado)."""
    return fn_escalar("guardar_semestre", FIRMA_SEMESTRE, **s.model_dump())


@router.put("/semestres/{semestre_id}", tags=["carga manual"])
def editar_semestre(semestre_id: UUID, s: SemestreDatos):
    return fn_escalar("guardar_semestre", FIRMA_SEMESTRE, id=semestre_id, **s.model_dump())


# =============================================================
# Materias
# =============================================================

class MateriaDatos(BaseModel):
    codigo: str = Field(..., max_length=15)
    nombre: str = Field(..., max_length=120)
    nrc: Optional[str] = Field(None, max_length=20)
    profesor: Optional[str] = Field(None, max_length=120)
    color: Optional[str] = Field(None, max_length=7)
    creditos: Optional[int] = None
    carpeta: Optional[str] = Field(None, max_length=200)


FIRMA_MATERIA = {"codigo": "text", "nombre": "text", "nrc": "text", "profesor": "text",
                 "color": "text", "creditos": "int", "carpeta": "text", "id": "uuid"}


@router.post("/materias", tags=["carga manual"])
def crear_materia(m: MateriaDatos):
    """Materia nueva en el semestre activo. Sin color, se elige uno libre."""
    return fn_escalar("guardar_materia", FIRMA_MATERIA, **m.model_dump())


@router.put("/materias/{materia_id}", tags=["carga manual"])
def editar_materia(materia_id: UUID, m: MateriaDatos):
    return fn_escalar("guardar_materia", FIRMA_MATERIA, id=materia_id, **m.model_dump())


@router.delete("/materias/{materia_id}", tags=["carga manual"])
def eliminar_materia(materia_id: UUID):
    """Borra la materia con sus clases, tareas, temas y materiales."""
    r = fn_escalar("eliminar_materia", {"id": "uuid"}, id=materia_id)
    for ruta in r.pop("archivos", None) or []:
        borrar_subida(ruta)
    return r


# =============================================================
# Horario
# =============================================================

HORA = r"^([01]\d|2[0-3]):[0-5]\d$"


class BloqueDatos(BaseModel):
    materia_id: UUID
    dia: str = Field(..., max_length=12, description="lunes..domingo o 1..7")
    inicio: str = Field(..., pattern=HORA, description="HH:MM")
    fin: str = Field(..., pattern=HORA, description="HH:MM")
    salon: Optional[str] = Field(None, max_length=60)
    modalidad: Optional[str] = Field(None, description="presencial, virtual o hibrida")


FIRMA_BLOQUE = {"materia_id": "uuid", "dia": "text", "inicio": "time", "fin": "time",
                "salon": "text", "modalidad": "text", "id": "uuid"}


@router.post("/bloques", tags=["carga manual"])
def crear_bloque(b: BloqueDatos):
    """Agrega un bloque al horario. Si se cruza con otra clase, dice con cual."""
    return fn_escalar("guardar_bloque", FIRMA_BLOQUE, **b.model_dump())


@router.put("/bloques/{bloque_id}", tags=["carga manual"])
def editar_bloque(bloque_id: UUID, b: BloqueDatos):
    return fn_escalar("guardar_bloque", FIRMA_BLOQUE, id=bloque_id, **b.model_dump())


@router.delete("/bloques/{bloque_id}", tags=["carga manual"])
def eliminar_bloque(bloque_id: UUID):
    return fn_escalar("eliminar_bloque", {"id": "uuid"}, id=bloque_id)


# =============================================================
# Clases
# =============================================================

class ClaseDatos(BaseModel):
    materia: Optional[str] = Field(None, max_length=120,
                                   description="codigo de la materia (al crear)")
    fecha: date
    hora: Optional[str] = Field(None, pattern=HORA)
    corte: Optional[str] = Field(None, max_length=120)
    tema_principal: Optional[str] = Field(None, max_length=300)
    resumen: Optional[str] = Field(None, max_length=20_000)
    temas: Optional[list[str]] = Field(None, max_length=60)
    texto: Optional[str] = Field(None, max_length=3_000_000,
                                 description="transcripcion o apuntes; vacio = no tocar la que haya")
    archivo: Optional[str] = Field(None, max_length=200,
                                   description="nombre del .txt de donde salio el texto")


FIRMA_CLASE = {"materia": "text", "fecha": "date", "hora": "time", "corte": "text",
               "tema": "text", "resumen": "text", "temas": "text[]", "id": "uuid"}


def embeber(textos: list[str], tipo: str = "passage") -> list[str]:
    """Vectores en formato pgvector. Espera si el modelo todavia esta cargando."""
    salida = []
    for i in range(0, len(textos), 64):
        for intento in range(12):
            try:
                r = httpx.post(f"{EMBEDDINGS_URL}/embed",
                               json={"textos": textos[i:i + 64], "tipo": tipo}, timeout=240)
                if r.status_code != 503:
                    r.raise_for_status()
                    break
            except httpx.ConnectError:
                pass
            time.sleep(5)
        else:
            raise HTTPException(503, "El servicio de embeddings no responde, asi que no puedo "
                                     "indexar el texto. Revisa: docker compose ps embeddings")
        salida.extend("[" + ",".join(f"{x:.6f}" for x in v) + "]"
                      for v in r.json()["vectores"])
    return salida


def preparar_texto(texto: str, materia: str, fecha: date) -> dict:
    """Trocea y vectoriza ANTES de abrir la transaccion (el modelo tarda)."""
    crudo, segmentos = unir_partes([texto.replace("\r\n", "\n")])
    if not segmentos:
        raise HTTPException(400, "El texto de la clase esta vacio o no se pudo leer.")
    chunks = chunkear(segmentos)
    contexto = f"Materia: {materia}. Clase del {fecha.isoformat()}. "
    return {"crudo": crudo, "chunks": chunks, "duracion": duracion(segmentos),
            "vectores": embeber([contexto + c["texto"] for c in chunks])}


def insertar_texto(c, clase_id, origen: str, prep: dict, modelo: Optional[str] = None) -> None:
    """
    Guarda el texto ya preparado como la transcripcion de la clase, con
    sus fragmentos y vectores. Corre dentro de la transaccion de quien
    llama: lo usan la carga manual y el transcriptor (Whisper), para que
    una clase quede igual sin importar por donde entro su texto.
    """
    tid = c.execute("select registrar_transcripcion(%s, %s, %s, %s) as id",
                    (clase_id, origen, prep["crudo"], prep["duracion"])).fetchone()["id"]
    with c.cursor() as cur:
        cur.executemany(
            "insert into transcripcion_chunks "
            "(transcripcion_id, orden, texto, inicio_seg, fin_seg, embedding) "
            "values (%s, %s, %s, %s, %s, %s::vector)",
            [(tid, i, k["texto"], k["inicio_seg"], k["fin_seg"], v)
             for i, (k, v) in enumerate(zip(prep["chunks"], prep["vectores"]))])
    # modelo_asr: con que modelo se transcribio. Sin modelo (texto pegado) queda el que tenia.
    c.execute("update transcripciones set estado = 'lista', chunks_generados = %s, "
              "procesada_en = now(), error = null, modelo_asr = coalesce(%s, modelo_asr) "
              "where id = %s",
              (len(prep["chunks"]), modelo, tid))


def mensaje_indexado(prep: dict) -> str:
    miles = f"{len(prep['crudo'].split()):,}".replace(",", ".")
    n = len(prep["chunks"])
    return (f"Texto indexado: {miles} palabras en {n} "
            f"{'fragmento' if n == 1 else 'fragmentos'}, ya se puede buscar.")


def _vectorizar_temas() -> None:
    """Vector de los temas nuevos (lo usan los puentes y los palacios). Si falla, no importa."""
    try:
        faltan = filas("select id, nombre, descripcion from temas where embedding is null")
        if not faltan:
            return
        vectores = embeber([f"{t['nombre']}. {t['descripcion'] or ''}".strip() for t in faltan])
        with pool.connection() as c, c.cursor() as cur:
            cur.executemany("update temas set embedding = %s::vector where id = %s",
                            [(v, t["id"]) for t, v in zip(faltan, vectores)])
    except Exception as e:
        print(f"no pude vectorizar los temas nuevos: {e}", flush=True)


def _guardar_clase(d: ClaseDatos, clase_id: Optional[UUID]) -> dict:
    if clase_id:
        actual = una("""select m.nombre from sesiones_clase sc
                        join materias m on m.id = sc.materia_id where sc.id = %s""", (clase_id,))
    else:
        actual = una("""select m.nombre from materias m join semestres s on s.id = m.semestre_id
                        where s.activo and m.id = resolver_materia(%s)""", (d.materia,))
    if not actual:
        return {"ok": False, "error": "No existe esa clase." if clase_id else
                f'No existe "{d.materia}" en el semestre activo.'}

    texto = (d.texto or "").strip()
    prep = preparar_texto(texto, actual["nombre"], d.fecha) if texto else None
    temas = None if d.temas is None else [t.strip() for t in d.temas if t and t.strip()]

    # Tema, resumen y corte se guardan tal cual llegan: vacios dejan la
    # clase sin ellos (asi se borran al editar).
    llamada = {"materia": d.materia, "fecha": d.fecha, "hora": d.hora, "corte": d.corte,
               "tema": d.tema_principal, "resumen": d.resumen, "temas": temas, "id": clase_id}
    sql, params = armar_llamada("guardar_clase", FIRMA_CLASE, llamada)
    # La clase y su transcripcion entran juntas o no entra ninguna.
    with pool.connection() as c:
        with c.transaction():
            r = c.execute(f"select {sql} as r", params).fetchone()["r"]
            if not r.get("ok"):
                return r
            if prep:
                origen = "panel" + (f": {d.archivo}" if d.archivo else "")
                insertar_texto(c, r["id"], origen, prep)
    if temas:
        _vectorizar_temas()
    if prep:
        r["mensaje"] += " " + mensaje_indexado(prep)
        r["palabras"], r["fragmentos"] = len(prep["crudo"].split()), len(prep["chunks"])
    return r


@router.post("/clases", tags=["carga manual"])
def crear_clase(d: ClaseDatos):
    """
    Registra una clase con su tema, resumen y temas vistos. Si trae
    texto (transcripcion o apuntes), lo trocea y vectoriza como la
    ingesta de la cli: queda buscable desde el panel y el agente.
    """
    if not d.materia:
        raise HTTPException(400, "Indica la materia de la clase.")
    return _guardar_clase(d, None)


@router.put("/clases/{clase_id}", tags=["carga manual"])
def editar_clase(clase_id: UUID, d: ClaseDatos):
    """Edita la clase. Sin texto conserva la transcripcion que ya tiene."""
    return _guardar_clase(d, clase_id)


@router.delete("/clases/{clase_id}", tags=["carga manual"])
def eliminar_clase(clase_id: UUID):
    return fn_escalar("eliminar_clase", {"id": "uuid"}, id=clase_id)


# =============================================================
# Materiales: archivos y enlaces
# =============================================================

TIPO_POR_EXTENSION = {
    "ppt": "diapositivas", "pptx": "diapositivas", "key": "diapositivas", "odp": "diapositivas",
    "m4a": "audio", "mp3": "audio", "wav": "audio", "ogg": "audio", "opus": "audio",
    "mp4": "video", "mkv": "video", "webm": "video", "mov": "video",
    "sql": "codigo", "py": "codigo", "ipynb": "codigo", "c": "codigo", "java": "codigo",
    "js": "codigo", "vhd": "codigo", "vhdl": "codigo", "asm": "codigo", "s": "codigo",
    "zip": "otro", "rar": "otro", "7z": "otro",
}


def tipo_de(nombre: str) -> str:
    ext = Path(nombre).suffix.lower().lstrip(".")
    tipo = TIPO_POR_EXTENSION.get(ext, "documento")
    bajo = nombre.lower()
    if tipo == "documento" and "diapositiva" in bajo:
        return "diapositivas"
    if tipo == "documento" and re.search(r"parcial|examen|quiz", bajo):
        return "evaluacion"
    if tipo == "documento" and re.search(r"taller|lab", bajo):
        return "taller"
    return tipo


def nombre_seguro(nombre: str) -> str:
    base = Path(nombre.replace("\\", "/")).name
    base = re.sub(r"[^\w.\- ()]", "_", base).strip(" .")
    return (base or "archivo")[-120:]


FIRMA_MATERIAL = {"materia": "text", "titulo": "text", "tipo": "text", "corte": "text",
                  "ruta": "text", "url": "text", "extension": "text", "tamano": "bigint"}


@router.post("/materiales/subir", tags=["carga manual"])
async def subir_material(request: Request,
                         nombre: str = Query(..., max_length=200, description="nombre del archivo"),
                         titulo: Optional[str] = Query(None, max_length=200),
                         materia: Optional[str] = Query(None, max_length=120),
                         tipo: Optional[str] = Query(None, max_length=20),
                         corte: Optional[str] = Query(None, max_length=120)):
    """
    El cuerpo del pedido es el archivo tal cual (sin multipart). Se
    guarda en el volumen agente_subidos y se registra como material.
    """
    seguro = nombre_seguro(nombre)
    carpeta = SUBIDOS / uuid.uuid4().hex
    destino = carpeta / seguro
    tamano = 0
    try:
        carpeta.mkdir(parents=True)
        with destino.open("wb") as f:
            async for trozo in request.stream():
                tamano += len(trozo)
                if tamano > MAX_SUBIDA:
                    raise HTTPException(413, f"El archivo pasa de {MAX_SUBIDA // 1048576} MB.")
                f.write(trozo)
        if tamano == 0:
            raise HTTPException(400, "El archivo llego vacio.")
        r = await run_in_threadpool(
            fn_escalar, "registrar_material_manual", FIRMA_MATERIAL,
            materia=materia, titulo=titulo or Path(seguro).stem, tipo=tipo or tipo_de(seguro),
            corte=corte, ruta=f"{PREFIJO}{carpeta.name}/{seguro}",
            extension=Path(seguro).suffix.lstrip(".") or None, tamano=tamano)
    except BaseException:
        shutil.rmtree(carpeta, ignore_errors=True)
        raise
    if not r.get("ok"):
        shutil.rmtree(carpeta, ignore_errors=True)
    return r


class EnlaceDatos(BaseModel):
    titulo: str = Field(..., max_length=200)
    url: str = Field(..., max_length=2000)
    materia: Optional[str] = Field(None, max_length=120)
    tipo: Optional[str] = Field("enlace", max_length=20)
    corte: Optional[str] = Field(None, max_length=120)


@router.post("/materiales/enlace", tags=["carga manual"])
def agregar_enlace(e: EnlaceDatos):
    """Un material que vive en internet: un video, un libro en linea, una carpeta compartida."""
    return fn_escalar("registrar_material_manual", FIRMA_MATERIAL, **e.model_dump())


@router.delete("/materiales/{material_id}", tags=["carga manual"])
def eliminar_material(material_id: UUID):
    """Solo los cargados desde el panel; los de la carpeta se quitan de la carpeta."""
    r = fn_escalar("eliminar_material", {"id": "uuid"}, id=material_id)
    borrar_subida(r.pop("archivo", None))
    return r
