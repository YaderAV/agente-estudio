"""
Endpoints del panel web: tablero, calendario, cursos, clases, archivos,
palacios mentales, tarjetas de repaso, cronometro y control de acceso.

Igual que el resto de la API, casi todo es una linea que llama una
funcion o lee una vista de PostgreSQL (db/init/08_estudio.sql y
09_panel.sql). Lo unico que se decide aqui es como servir un archivo
de la carpeta del semestre sin dejar salir nada mas.
"""

import mimetypes
import os
import re
from datetime import date
from pathlib import Path
from typing import Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException, Query
from fastapi.responses import FileResponse
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from bd import filas, fn_escalar, fn_tabla, resolver_materia, una
from carga import PREFIJO, ruta_subida

router = APIRouter()

DATOS = Path(os.environ.get("DATOS_DIR", "/datos")).resolve()


def _materia(codigo: str) -> dict:
    m = una("""select m.id, m.codigo, m.nombre from materias m
               join semestres s on s.id = m.semestre_id
               where s.activo and m.id = resolver_materia(%s)""", (codigo,))
    if not m:
        raise HTTPException(404, f'No hay ninguna materia "{codigo}" en el semestre activo.')
    return m


# =============================================================
# Tablero y calendario
# =============================================================

@router.get("/tablero", tags=["panel"])
def tablero():
    """La pantalla Hoy completa en una sola consulta (funcion tablero())."""
    return una("select tablero() as r")["r"]


@router.get("/calendario", tags=["panel"])
def calendario(desde: date, hasta: date):
    if (hasta - desde).days > 62 or hasta < desde:
        raise HTTPException(400, "El rango debe ser de 1 a 62 dias.")
    return fn_tabla("calendario", {"desde": "date", "hasta": "date"}, desde=desde, hasta=hasta)


# =============================================================
# Cursos
# =============================================================

@router.get("/cursos", tags=["cursos"])
def cursos():
    return filas("select * from v_cursos")


@router.get("/cursos/{codigo}", tags=["cursos"])
def curso(codigo: str):
    m = _materia(codigo)
    c = una("select * from v_cursos where materia_id = %s", (m["id"],))
    c["horario"] = filas("""select dia, dia_semana, hora_inicio, hora_fin, salon, modalidad
                            from v_horario where materia_id = %s""", (m["id"],))
    c["proxima_clase"] = una("select inicio, fin, salon, modalidad from proxima_clase(%s)",
                             (m["id"],))
    c["recorrido"] = una("""select r.id, r.nombre, cardinality(r.lugares) as lugares
                            from recorridos r
                            where r.id = coalesce(%s, (select id from recorridos
                                                       where predeterminado limit 1))""",
                         (c["recorrido_id"],))
    return c


@router.get("/cursos/{codigo}/clases", tags=["cursos"])
def clases_del_curso(codigo: str):
    m = _materia(codigo)
    return filas("""
        select sc.id, sc.fecha, sc.corte, sc.tema_principal, sc.resumen,
               t.palabras, t.duracion_seg,
               (select array_agg(te.nombre order by te.nombre)
                  from sesion_temas st join temas te on te.id = st.tema_id
                 where st.sesion_clase_id = sc.id) as temas,
               p.id as palacio_id,
               (select count(*) from palacio_estaciones e where e.palacio_id = p.id) as estaciones
        from sesiones_clase sc
        left join transcripciones t on t.sesion_clase_id = sc.id
        left join palacios p on p.sesion_clase_id = sc.id
        where sc.materia_id = %s
        order by sc.fecha desc""", (m["id"],))


@router.get("/cursos/{codigo}/temas", tags=["cursos"])
def temas_del_curso(codigo: str):
    """Temas con su dominio: cuantas tarjetas tienen y que tan frescas estan."""
    m = _materia(codigo)
    return filas("""select * from v_dominio_temas where materia_id = %s
                    order by primera_clase nulls last, tema""", (m["id"],))


@router.get("/cursos/{codigo}/materiales", tags=["cursos"])
def materiales_del_curso(codigo: str):
    m = _materia(codigo)
    return filas("""select id, titulo, tipo, corte, extension, tamano_bytes, ruta_archivo,
                           url_externa, (ruta_archivo like '@subidos/%%' or url_externa is not null)
                             as manual
                    from materiales where materia_id = %s
                    order by corte nulls last, tipo, titulo""", (m["id"],))


@router.get("/cursos/{codigo}/tareas", tags=["cursos"])
def tareas_del_curso(codigo: str):
    """Todas, tambien las hechas: el curso muestra su historial de evaluaciones."""
    m = _materia(codigo)
    return filas("""select id, titulo, tipo, estado, prioridad, fecha_limite, peso_nota,
                           esfuerzo_est_min, esfuerzo_real_min, parent_id, completada_en
                    from tareas where materia_id = %s and estado <> 'cancelada'
                    order by fecha_limite nulls last""", (m["id"],))


class RecorridoDeCurso(BaseModel):
    recorrido_id: Optional[UUID] = None


@router.put("/cursos/{codigo}/recorrido", tags=["cursos"])
def fijar_recorrido_del_curso(codigo: str, r: RecorridoDeCurso):
    m = _materia(codigo)
    if r.recorrido_id and not una("select 1 from recorridos where id = %s", (r.recorrido_id,)):
        raise HTTPException(404, "No existe ese recorrido.")
    filas("update materias set recorrido_id = %s where id = %s", (r.recorrido_id, m["id"]))
    return {"ok": True, "mensaje": "Recorrido del curso actualizado."}


# =============================================================
# Clases: detalle, transcripcion y material para generar
# =============================================================

def _clase(clase_id: UUID) -> dict:
    c = una("""
        select sc.id, sc.fecha, sc.hora_inicio, sc.corte, sc.tema_principal, sc.resumen,
               sc.materia_id, m.codigo, m.nombre as materia, m.color, m.profesor,
               t.id as transcripcion_id, t.palabras, t.duracion_seg,
               (select p.id from palacios p where p.sesion_clase_id = sc.id) as palacio_id
        from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        left join transcripciones t on t.sesion_clase_id = sc.id
        where sc.id = %s""", (clase_id,))
    if not c:
        raise HTTPException(404, "No existe esa clase.")
    return c


@router.get("/clases/{clase_id}", tags=["clases"])
def clase(clase_id: UUID):
    c = _clase(clase_id)
    c["temas"] = filas("""
        select te.id, te.nombre, te.descripcion from sesion_temas st
        join temas te on te.id = st.tema_id
        where st.sesion_clase_id = %s order by te.nombre""", (clase_id,))
    # El audio de la clase se reconoce por el nombre: CODIGO_FECHA...
    c["grabaciones"] = filas("""
        select id, titulo, extension, tamano_bytes from materiales
        where materia_id = %s and tipo in ('audio', 'video')
          and titulo like %s order by titulo""",
                             (c["materia_id"], f"{c['codigo']}\\_{c['fecha']}%"))
    c["compromisos"] = filas("""
        select p.id, coalesce(p.payload->>'titulo', p.payload->>'nombre') as titulo,
               p.payload->>'tipo' as tipo, p.estado, p.cita_texto, k.inicio_seg,
               fecha_segura(p.payload->>'fecha_limite') as fecha
        from propuestas p
        join transcripcion_chunks k on k.id = p.chunk_id
        where k.transcripcion_id = %s
        order by k.inicio_seg nulls last""", (c["transcripcion_id"],))
    c["anterior"] = una("""select id, fecha from sesiones_clase
                           where materia_id = %s and fecha < %s order by fecha desc limit 1""",
                        (c["materia_id"], c["fecha"]))
    c["siguiente"] = una("""select id, fecha from sesiones_clase
                            where materia_id = %s and fecha > %s order by fecha limit 1""",
                         (c["materia_id"], c["fecha"]))
    return c


RE_SEGMENTO = re.compile(r"^\[(\d+(?:\.\d+)?)s\s*->\s*(\d+(?:\.\d+)?)s\]\s*(.*)$")


def _segmentos(texto: str) -> list[tuple[Optional[int], str]]:
    """
    (segundo, frase) de una transcripcion. Las partes de una misma clase
    vienen pegadas y cada una vuelve a empezar en 0: se desplazan igual
    que al ingerirlas (cli: leer_partes), para que el minuto coincida
    con el de los fragmentos guardados.
    """
    segs: list[tuple[Optional[int], str]] = []
    desplazamiento, ultimo_fin, anterior = 0.0, 0.0, -1.0
    for linea in texto.splitlines():
        m = RE_SEGMENTO.match(linea.strip())
        if not m:
            continue
        ini, fin, frase = float(m.group(1)), float(m.group(2)), m.group(3).strip()
        if ini + 30 < anterior:                 # el reloj retrocedio: empieza otra parte
            desplazamiento += ultimo_fin + 5
            ultimo_fin = 0.0
        anterior, ultimo_fin = ini, max(ultimo_fin, fin)
        if frase:
            segs.append((int(ini + desplazamiento), frase))
    if segs:
        return segs
    # Sin marcas de tiempo: parrafos tal cual.
    return [(None, p.strip()) for p in re.split(r"\n\s*\n", texto) if p.strip()]


@router.get("/clases/{clase_id}/transcripcion", tags=["clases"])
def transcripcion(clase_id: UUID):
    """La clase en parrafos de ~1 minuto, cada uno con el segundo en que empieza."""
    c = _clase(clase_id)
    t = una("select texto from transcripciones where id = %s", (c["transcripcion_id"],))
    if not t or not t["texto"]:
        return []
    parrafos, actual, inicio, palabras = [], [], None, 0
    for seg, frase in _segmentos(t["texto"]):
        if not actual:
            inicio = seg
        actual.append(frase)
        palabras += len(frase.split())
        if palabras >= 110 or (seg is not None and inicio is not None and seg - inicio >= 75):
            parrafos.append({"inicio_seg": inicio, "texto": " ".join(actual)})
            actual, palabras = [], 0
    if actual:
        parrafos.append({"inicio_seg": inicio, "texto": " ".join(actual)})
    return parrafos


@router.get("/clases/{clase_id}/material", tags=["clases"])
def material_de_clase(clase_id: UUID, max_palabras: int = Query(0, ge=0, le=60000)):
    """
    Lo que necesita el agente para generar un palacio mental: datos de
    la clase, temas, recorrido y el texto. Con max_palabras > 0 no
    devuelve la transcripcion entera sino los fragmentos mas cercanos a
    cada tema (por similitud de vectores, pgvector), que es lo que cabe
    en la ventana de un modelo local.
    """
    c = _clase(clase_id)
    temas = filas("""select te.nombre, te.descripcion from sesion_temas st
                     join temas te on te.id = st.tema_id
                     where st.sesion_clase_id = %s order by te.nombre""", (clase_id,))
    recorrido = una("select recorrido_para_clase(%s) as r", (clase_id,))["r"]
    t = una("select texto from transcripciones where id = %s", (c["transcripcion_id"],))
    completo = " ".join(f for _, f in _segmentos((t or {}).get("texto") or ""))
    total = len(completo.split())

    if max_palabras and total > max_palabras:
        por_tema = max(1, min(4, max_palabras // 280 // max(len(temas), 1)))
        trozos = filas("""
            select distinct on (k.orden) k.orden, k.texto
            from sesion_temas st
            join temas te on te.id = st.tema_id and te.embedding is not null
            cross join lateral (
              select c.orden, c.texto from transcripcion_chunks c
              where c.transcripcion_id = %(t)s
              order by c.embedding <=> te.embedding limit %(n)s) k
            where st.sesion_clase_id = %(c)s
            order by k.orden""", {"t": c["transcripcion_id"], "c": clase_id, "n": por_tema})
        if not trozos:      # clase sin temas extraidos: fragmentos repartidos
            trozos = filas("""select orden, texto from transcripcion_chunks
                              where transcripcion_id = %s and orden %% 4 = 0
                              order by orden""", (c["transcripcion_id"],))
        palabras, elegidos = 0, []
        for tr in trozos:
            n = len(tr["texto"].split())
            if palabras + n > max_palabras:
                break
            elegidos.append(tr["texto"])
            palabras += n
        texto, modo = "\n...\n".join(elegidos), "fragmentos"
    else:
        texto, modo = completo, "completa"

    return {"clase": {k: c[k] for k in ("id", "fecha", "corte", "tema_principal", "resumen",
                                         "codigo", "materia", "profesor")},
            "temas": temas, "recorrido": recorrido, "texto": texto, "modo": modo,
            "palabras": len(texto.split()), "palabras_clase": total}


# =============================================================
# Archivos de la carpeta del semestre
# =============================================================

TIPOS_MIME = {".m4a": "audio/mp4", ".mp3": "audio/mpeg", ".wav": "audio/wav", ".ogg": "audio/ogg",
              ".mp4": "video/mp4", ".webm": "video/webm", ".mkv": "video/x-matroska",
              ".pdf": "application/pdf", ".md": "text/plain; charset=utf-8",
              ".txt": "text/plain; charset=utf-8", ".sql": "text/plain; charset=utf-8",
              ".py": "text/plain; charset=utf-8", ".vhd": "text/plain; charset=utf-8",
              ".vhdl": "text/plain; charset=utf-8", ".s": "text/plain; charset=utf-8",
              ".asm": "text/plain; charset=utf-8", ".c": "text/plain; charset=utf-8",
              ".java": "text/plain; charset=utf-8", ".csv": "text/plain; charset=utf-8"}


@router.get("/materiales/{material_id}/archivo", tags=["clases"])
def archivo_de_material(material_id: UUID, descargar: bool = False):
    """
    El archivo tal cual esta en disco. La ruta sale de la base (nunca
    del pedido) y aun asi se comprueba que quede DENTRO de la carpeta
    de semestres: un "../" en una ruta registrada no saca nada de ahi.
    Acepta Range, asi que el audio de una clase se puede adelantar.
    """
    m = una("select titulo, extension, ruta_archivo from materiales where id = %s", (material_id,))
    if not m or not m["ruta_archivo"]:
        raise HTTPException(404, "No existe ese material.")
    if m["ruta_archivo"].startswith(PREFIJO):
        # Subido desde el panel: vive en el volumen agente_subidos.
        ruta = ruta_subida(m["ruta_archivo"])
        if ruta is None or not ruta.is_file():
            raise HTTPException(404, "El archivo subido ya no esta en el volumen agente_subidos.")
    else:
        ruta = (DATOS / m["ruta_archivo"]).resolve()
        if DATOS not in ruta.parents or not ruta.is_file():
            raise HTTPException(404, "El archivo ya no esta en la carpeta del semestre. "
                                     "Actualiza la lista con: docker compose run --rm cli materiales")
    ext = ruta.suffix.lower()
    tipo = TIPOS_MIME.get(ext) or mimetypes.guess_type(ruta.name)[0] or "application/octet-stream"
    # Un SVG o un HTML pueden traer scripts: esos siempre se descargan.
    en_linea = not descargar and (ext in TIPOS_MIME
                                  or (tipo.startswith("image/") and "svg" not in tipo))
    return FileResponse(ruta, media_type=tipo, filename=ruta.name,
                        content_disposition_type="inline" if en_linea else "attachment",
                        headers={"X-Content-Type-Options": "nosniff"})


# =============================================================
# Recorridos y palacios mentales
# =============================================================

@router.get("/recorridos", tags=["palacios"])
def recorridos():
    return filas("""
        select r.*, (select count(*) from palacios p where p.recorrido_id = r.id) as palacios,
               (select array_agg(m.codigo order by m.codigo) from materias m
                 where m.recorrido_id = r.id) as materias
        from recorridos r order by r.predeterminado desc, r.nombre""")


class Recorrido(BaseModel):
    nombre: str
    lugares: list[str]
    descripcion: Optional[str] = None
    predeterminado: Optional[bool] = None


def _guardar_recorrido(r: Recorrido, rid: Optional[UUID] = None):
    return fn_escalar("guardar_recorrido", {
        "nombre": "text", "lugares": "text[]", "descripcion": "text", "id": "uuid",
        "predeterminado": "boolean"}, id=rid, **r.model_dump())


@router.post("/recorridos", tags=["palacios"])
def crear_recorrido(r: Recorrido):
    return _guardar_recorrido(r)


@router.put("/recorridos/{recorrido_id}", tags=["palacios"])
def actualizar_recorrido(recorrido_id: UUID, r: Recorrido):
    return _guardar_recorrido(r, recorrido_id)


@router.delete("/recorridos/{recorrido_id}", tags=["palacios"])
def eliminar_recorrido(recorrido_id: UUID):
    return fn_escalar("eliminar_recorrido", {"id": "uuid"}, id=recorrido_id)


@router.get("/palacios", tags=["palacios"])
def palacios(materia: Optional[str] = None):
    return filas("""select * from v_palacios
                    where %(m)s::uuid is null or materia_id = %(m)s
                    order by fecha_clase desc nulls last, creado_en desc""",
                 {"m": resolver_materia(materia)})


@router.get("/palacios/de-clase", tags=["palacios"])
def palacio_de_clase(materia: str, fecha: Optional[date] = None):
    """Para el agente: la clase (y su palacio, si existe) de una materia en una fecha,
    o la ultima clase de esa materia."""
    mid = resolver_materia(materia)
    if not mid:
        return {"ok": False, "error": f'No reconozco la materia "{materia}".'}
    c = una("""select sc.id, sc.fecha, sc.tema_principal, m.codigo,
                      (select p.id from palacios p where p.sesion_clase_id = sc.id) as palacio_id
               from sesiones_clase sc join materias m on m.id = sc.materia_id
               where sc.materia_id = %(m)s and (%(f)s::date is null or sc.fecha = %(f)s)
               order by sc.fecha desc limit 1""", {"m": mid, "f": fecha})
    if not c:
        cerca = filas("""select fecha from sesiones_clase where materia_id = %s
                         order by fecha desc limit 6""", (mid,))
        return {"ok": False, "error": "No hay una clase registrada de esa materia"
                + (f" el {fecha}" if fecha else "") + ". Las ultimas son del: "
                + ", ".join(str(x["fecha"]) for x in cerca) + "."}
    return {"ok": True, **c}


@router.get("/palacios/{palacio_id}", tags=["palacios"])
def palacio(palacio_id: UUID):
    p = una("select * from v_palacios where id = %s", (palacio_id,))
    if not p:
        raise HTTPException(404, "No existe ese palacio.")
    p["estaciones"] = filas("""
        select e.id, e.orden, e.lugar, e.concepto, e.imagen, e.explicacion,
               te.nombre as tema, t.id as tarjeta_id, t.frente as pregunta, t.reverso as respuesta,
               t.reps, t.due,
               round(retencion(t.stability,
                     extract(epoch from now() - t.ultimo_repaso) / 86400.0)::numeric, 2) as retencion
        from palacio_estaciones e
        left join temas te on te.id = e.tema_id
        left join tarjetas t on t.estacion_id = e.id
        where e.palacio_id = %s order by e.orden""", (palacio_id,))
    return p


@router.post("/palacios", tags=["palacios"])
def guardar_palacio(p: dict):
    """Cabecera + estaciones + tarjetas en una transaccion (funcion guardar_palacio)."""
    # El parametro de la funcion se llama "p" (no "p_p"): va por posicion.
    return una("select guardar_palacio(%s::jsonb) as r", (Jsonb(p),))["r"]


@router.delete("/palacios/{palacio_id}", tags=["palacios"])
def eliminar_palacio(palacio_id: UUID):
    return fn_escalar("eliminar_palacio", {"palacio_id": "uuid"}, palacio_id=palacio_id)


class EstacionCambios(BaseModel):
    lugar: Optional[str] = None
    concepto: Optional[str] = None
    imagen: Optional[str] = None
    explicacion: Optional[str] = None


@router.patch("/palacios/estaciones/{estacion_id}", tags=["palacios"])
def actualizar_estacion(estacion_id: UUID, c: EstacionCambios):
    return fn_escalar("actualizar_estacion", {
        "estacion_id": "uuid", "lugar": "text", "concepto": "text", "imagen": "text",
        "explicacion": "text"}, estacion_id=estacion_id, **c.model_dump())


@router.delete("/palacios/estaciones/{estacion_id}", tags=["palacios"])
def eliminar_estacion(estacion_id: UUID):
    """El trigger trg_estacion_renumerar corre las estaciones siguientes."""
    r = filas("delete from palacio_estaciones where id = %s returning id", (estacion_id,))
    if not r:
        raise HTTPException(404, "No existe esa estacion.")
    return {"ok": True, "mensaje": "Estacion eliminada."}


# =============================================================
# Tarjetas de repaso
# =============================================================

@router.get("/tarjetas/cola", tags=["repaso"])
def cola_de_repaso(materia: Optional[str] = None, palacio: Optional[UUID] = None,
                   limite: int = Query(30, ge=1, le=200)):
    """Lo que toca hoy: repasos vencidos y tarjetas nuevas hasta el cupo diario."""
    return fn_tabla("tarjetas_para_repasar",
                    {"materia_id": "uuid", "palacio_id": "uuid", "limite": "int"},
                    materia_id=resolver_materia(materia), palacio_id=palacio, limite=limite)


@router.get("/tarjetas/resumen", tags=["repaso"])
def resumen_de_repaso(materia: Optional[str] = None):
    return fn_escalar("resumen_repaso", {"materia_id": "uuid"},
                      materia_id=resolver_materia(materia))


@router.get("/tarjetas", tags=["repaso"])
def tarjetas(materia: Optional[str] = None, limite: int = Query(200, ge=1, le=1000)):
    return filas("""select * from v_tarjetas
                    where %(m)s::uuid is null or materia_id = %(m)s
                    order by due limit %(l)s""", {"m": resolver_materia(materia), "l": limite})


class Repaso(BaseModel):
    calificacion: int = Field(..., description="1 otra vez, 2 dificil, 3 bien, 4 facil")
    duracion_ms: Optional[int] = None


@router.post("/tarjetas/{tarjeta_id}/repasar", tags=["repaso"])
def repasar(tarjeta_id: UUID, r: Repaso):
    """Recalcula estabilidad y dificultad (FSRS) y programa el proximo repaso."""
    return fn_escalar("repasar_tarjeta",
                      {"tarjeta_id": "uuid", "calificacion": "int", "duracion_ms": "int"},
                      tarjeta_id=tarjeta_id, **r.model_dump())


class TarjetaNueva(BaseModel):
    frente: str
    reverso: str
    materia: Optional[str] = None
    tema: Optional[str] = None


@router.post("/tarjetas", tags=["repaso"])
def crear_tarjeta(t: TarjetaNueva):
    return fn_escalar("crear_tarjeta", {"frente": "text", "reverso": "text",
                                        "materia": "text", "tema": "text"}, **t.model_dump())


class TarjetaCambios(BaseModel):
    frente: Optional[str] = None
    reverso: Optional[str] = None
    suspendida: Optional[bool] = None


@router.patch("/tarjetas/{tarjeta_id}", tags=["repaso"])
def actualizar_tarjeta(tarjeta_id: UUID, c: TarjetaCambios):
    r = filas("""update tarjetas
                 set frente = coalesce(nullif(btrim(%(f)s), ''), frente),
                     reverso = coalesce(nullif(btrim(%(r)s), ''), reverso),
                     suspendida = coalesce(%(s)s, suspendida)
                 where id = %(id)s returning id""",
              {"f": c.frente, "r": c.reverso, "s": c.suspendida, "id": tarjeta_id})
    if not r:
        raise HTTPException(404, "No existe esa tarjeta.")
    return {"ok": True, "mensaje": "Tarjeta actualizada."}


@router.delete("/tarjetas/{tarjeta_id}", tags=["repaso"])
def eliminar_tarjeta(tarjeta_id: UUID):
    if not filas("delete from tarjetas where id = %s returning id", (tarjeta_id,)):
        raise HTTPException(404, "No existe esa tarjeta.")
    return {"ok": True, "mensaje": "Tarjeta eliminada."}


# =============================================================
# Cronometro de estudio
# =============================================================

class EstudioAhora(BaseModel):
    tarea_id: Optional[UUID] = None
    tema_id: Optional[UUID] = None
    minutos: Optional[int] = None


@router.post("/estudio/iniciar", tags=["estudio"])
def iniciar_estudio(e: EstudioAhora):
    """Sentarse a estudiar algo ahora, sin haberlo agendado."""
    return fn_escalar("iniciar_estudio", {"tarea_id": "uuid", "tema_id": "uuid",
                                          "minutos": "int"}, **e.model_dump())


@router.post("/sesiones/{sesion_id}/iniciar", tags=["estudio"])
def iniciar_sesion(sesion_id: UUID):
    return fn_escalar("iniciar_sesion", {"sesion_id": "uuid"}, sesion_id=sesion_id)


@router.post("/sesiones/{sesion_id}/terminar", tags=["estudio"])
def terminar_sesion(sesion_id: UUID):
    """Cierra la sesion con el tiempo real; el trigger lo suma a la tarea."""
    return fn_escalar("terminar_sesion", {"sesion_id": "uuid"}, sesion_id=sesion_id)


@router.get("/llm/uso/proposito", tags=["administracion"])
def uso_por_proposito(dias: int = Query(7, ge=1, le=90)):
    """Que modelo hizo cada clase de trabajo y cuanto tardo (mediana y p90)."""
    return fn_tabla("uso_llm_por_proposito", {"dias": "int"}, dias=dias)


# =============================================================
# Control de acceso del panel (lo llama solo el servicio web)
# =============================================================
# El servicio web es el unico publicado en internet y a proposito NO
# tiene credenciales de la base: guarda y valida sus sesiones por aqui.

class Intento(BaseModel):
    ip: str
    exito: Optional[bool] = None
    dispositivo: Optional[str] = None


@router.post("/acceso/puede", tags=["acceso"])
def puede_intentar(i: Intento):
    return fn_escalar("panel_puede_intentar", {"ip": "text"}, ip=i.ip)


@router.post("/acceso/intento", tags=["acceso"])
def registrar_intento(i: Intento):
    filas("select panel_registrar_intento(%s, %s, %s)", (i.ip, bool(i.exito), i.dispositivo))
    return {"ok": True}


class Sesion(BaseModel):
    token_hash: str = Field(..., pattern=r"^[0-9a-f]{64}$")
    ip: Optional[str] = None
    dispositivo: Optional[str] = None
    dias: Optional[int] = None


@router.post("/acceso/sesion", tags=["acceso"])
def abrir_sesion(s: Sesion):
    return {"ok": True, "id": fn_escalar("panel_abrir_sesion", {
        "token_hash": "text", "ip": "text", "dispositivo": "text", "dias": "int"},
        **s.model_dump())}


@router.post("/acceso/validar", tags=["acceso"])
def validar_sesion(s: Sesion):
    return {"ok": una("select panel_validar_sesion(%s) as r", (s.token_hash,))["r"]}


@router.post("/acceso/cerrar", tags=["acceso"])
def cerrar_sesion(s: Sesion):
    return {"ok": una("select panel_cerrar_sesion(%s) as r", (s.token_hash,))["r"]}


class Revocar(BaseModel):
    id: Optional[UUID] = None
    excepto_hash: Optional[str] = Field(None, pattern=r"^[0-9a-f]{64}$")


@router.post("/acceso/revocar", tags=["acceso"])
def revocar(r: Revocar):
    n = una("select panel_revocar(%s, %s) as n", (r.id, r.excepto_hash))["n"]
    return {"ok": True, "cerradas": n}


@router.get("/acceso/sesiones", tags=["acceso"])
def sesiones_abiertas(actual: Optional[str] = Query(None, pattern=r"^[0-9a-f]{64}$")):
    """Dispositivos con sesion abierta. 'actual' marca cual es el que pregunta."""
    return filas("""select v.*, (s.token_hash = %s) as actual
                    from v_panel_sesiones v join panel_sesiones s on s.id = v.id
                    order by v.ultimo_uso desc""", (actual,))


@router.get("/acceso/intentos", tags=["acceso"])
def intentos(limite: int = Query(30, ge=1, le=200)):
    return filas("select * from v_panel_accesos limit %s", (limite,))
