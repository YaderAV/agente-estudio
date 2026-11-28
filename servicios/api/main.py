"""
API REST del agente secretario.

Es una capa delgada: cada endpoint llama una funcion, vista o
procedimiento de PostgreSQL. La logica vive en la base de datos, asi
que esta API no decide nada; solo traduce HTTP <-> SQL.

Se conecta como agente_app (sin permisos de DDL). La documentacion
interactiva queda en http://localhost:8000/docs
"""

import os
from contextlib import asynccontextmanager
from datetime import date
from functools import lru_cache
from typing import Optional
from uuid import UUID

import httpx
import psycopg
from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

import carga
import panel
from bd import filas, fn_escalar, fn_tabla, pool, procedimiento, resolver_materia, una

EMBEDDINGS_URL = os.environ.get("EMBEDDINGS_URL", "http://embeddings:8001")
NEO4J_URL = os.environ.get("NEO4J_URL", "")
NEO4J_USER = os.environ.get("NEO4J_USER", "neo4j")
NEO4J_PASSWORD = os.environ.get("NEO4J_PASSWORD", "")


@asynccontextmanager
async def lifespan(app: FastAPI):
    pool.open(wait=True, timeout=60)
    if not os.access(carga.SUBIDOS, os.W_OK):
        print(f"No puedo escribir en {carga.SUBIDOS}: subir archivos desde el panel va a fallar. "
              "Arreglalo con: docker compose run --rm --no-deps --user root "
              "--entrypoint chown api -R 10001 /subidos", flush=True)
    yield
    pool.close()


app = FastAPI(
    title="Agente secretario - API",
    version="3.0",
    description="Capa REST sobre las funciones, vistas y procedimientos de PostgreSQL.",
    lifespan=lifespan,
)


# =============================================================
# Errores: siempre en prosa, para que el LLM los pueda leer
# =============================================================

@app.exception_handler(psycopg.Error)
async def error_bd(request: Request, exc: psycopg.Error):
    # Sin conexion no es culpa del pedido: 503, no 400.
    if isinstance(exc, (psycopg.OperationalError, psycopg.InterfaceError)):
        return JSONResponse(status_code=503, content={
            "ok": False, "error": "La base de datos no esta disponible en este momento."})
    msg = getattr(exc.diag, "message_primary", None) or str(exc)
    hint = getattr(exc.diag, "message_hint", None)
    return JSONResponse(status_code=400, content={
        "ok": False, "error": msg + (f" ({hint})" if hint else "")})


# Lo que usa el panel web (cursos, palacios, tarjetas, acceso): panel.py
app.include_router(panel.router)
# Cargar a mano semestre, materias, horario, clases y materiales: carga.py
app.include_router(carga.router)


# =============================================================
# Estado
# =============================================================

@app.get("/salud", tags=["estado"])
def salud():
    r = una("select now() as hora, (select nombre from semestres where activo) as semestre_activo")
    return {"ok": True, **r}


# =============================================================
# Semestres y materias
# =============================================================

@app.get("/semestres", tags=["semestres"])
def listar_semestres():
    return filas("select * from v_semestres")


@app.get("/semestres/activo", tags=["semestres"])
def semestre_activo():
    return una("select * from semestres where activo")


@app.post("/semestres/{nombre}/activar", tags=["semestres"])
def activar_semestre(nombre: str):
    return procedimiento("call sp_activar_semestre(%s)", (nombre,))


@app.post("/semestres/{nombre}/cerrar", tags=["semestres"])
def cerrar_semestre(nombre: str):
    return procedimiento("call sp_cerrar_semestre(%s)", (nombre,))


@app.get("/materias", tags=["semestres"])
def materias():
    return filas("""
        select m.codigo, m.nrc, m.nombre, m.profesor, m.carpeta, m.color, m.creditos, m.id
        from materias m join semestres s on s.id = m.semestre_id
        where s.activo order by m.codigo""")


@app.get("/materias/resumen", tags=["semestres"])
def resumen_materias():
    return filas("select * from v_resumen_materias")


@app.get("/horario", tags=["agenda"])
def horario():
    return filas("select * from v_horario")


# =============================================================
# Agenda
# =============================================================

@app.get("/agenda", tags=["agenda"])
def agenda(desde: Optional[date] = None, hasta: Optional[date] = None):
    return fn_tabla("agenda", {"desde": "date", "hasta": "date"}, desde=desde, hasta=hasta)


@app.get("/resumen-diario", tags=["agenda"])
def resumen_diario(fecha: Optional[date] = None):
    """Parte del dia: agenda, entregas cercanas, vencidas y bandeja. Sin LLM."""
    return fn_escalar("resumen_diario", {"fecha": "date"}, fecha=fecha)


@app.get("/proxima-clase", tags=["agenda"])
def proxima_clase(materia: Optional[str] = None):
    r = fn_tabla("proxima_clase", {"materia_id": "uuid"}, materia_id=resolver_materia(materia))
    return r[0] if r else None


@app.get("/huecos", tags=["agenda"])
def huecos(desde: date, hasta: date, min_minutos: int = Query(45, ge=5, le=600)):
    if (hasta - desde).days > 60:
        raise HTTPException(400, "El rango maximo es de 60 dias.")
    return fn_tabla("huecos_libres",
                    {"desde": "date", "hasta": "date", "min_minutos": "int"},
                    desde=desde, hasta=hasta, min_minutos=min_minutos)


class EventoNuevo(BaseModel):
    titulo: str
    inicio: str = Field(..., description="YYYY-MM-DDTHH:MM (hora de Bogota) o ISO con offset")
    fin: str
    tipo: Optional[str] = None
    ubicacion: Optional[str] = None
    descripcion: Optional[str] = None
    materia: Optional[str] = None
    bloquea: Optional[bool] = None


@app.post("/eventos", tags=["agenda"])
def crear_evento(e: EventoNuevo):
    return fn_escalar("crear_evento", {
        "titulo": "text", "inicio": "fecha", "fin": "fecha", "tipo": "text",
        "ubicacion": "text", "descripcion": "text", "materia": "text", "bloquea": "boolean",
    }, **e.model_dump())


@app.get("/eventos/resolver", tags=["agenda"])
def resolver_evento(ref: str):
    """Evento por id, prefijo de id o titulo aproximado."""
    return fn_escalar("resolver_evento", {"ref": "text"}, ref=ref)


class EventoCambios(BaseModel):
    titulo: Optional[str] = None
    inicio: Optional[str] = None
    fin: Optional[str] = None
    ubicacion: Optional[str] = None
    descripcion: Optional[str] = None
    tipo: Optional[str] = None


@app.patch("/eventos/{evento_id}", tags=["agenda"])
def actualizar_evento(evento_id: UUID, c: EventoCambios):
    return fn_escalar("actualizar_evento", {
        "evento_id": "uuid", "titulo": "text", "inicio": "fecha", "fin": "fecha",
        "ubicacion": "text", "descripcion": "text", "tipo": "text",
    }, evento_id=evento_id, **c.model_dump())


@app.delete("/eventos/{evento_id}", tags=["agenda"])
def eliminar_evento(evento_id: UUID):
    return fn_escalar("eliminar_evento", {"evento_id": "uuid"}, evento_id=evento_id)


# =============================================================
# Tareas
# =============================================================

@app.get("/pendientes", tags=["tareas"])
def pendientes(materia: Optional[str] = None, limite: int = Query(15, ge=1, le=100)):
    if materia:
        return filas("""
            select * from v_pendientes
            where upper(codigo) = upper(%(m)s) or materia ilike '%%' || %(m)s || '%%'
               or codigo = (select codigo from materias where id = resolver_materia(%(m)s))
            limit %(l)s""", {"m": materia, "l": limite})
    return filas("select * from v_pendientes limit %s", (limite,))


class TareaNueva(BaseModel):
    titulo: str
    materia: Optional[str] = None
    tipo: Optional[str] = None
    fecha_limite: Optional[str] = Field(
        None, description="YYYY-MM-DD (fin de ese dia), YYYY-MM-DDTHH:MM o ISO con offset")
    esfuerzo_est_min: Optional[int] = None
    prioridad: Optional[int] = None
    peso_nota: Optional[float] = None
    descripcion: Optional[str] = None
    parent_id: Optional[UUID] = None
    origen: Optional[str] = None


@app.post("/tareas", tags=["tareas"])
def crear_tarea(t: TareaNueva):
    return fn_escalar("crear_tarea", {
        "titulo": "text", "materia": "text", "tipo": "text",
        "fecha_limite": "fecha", "esfuerzo_est_min": "int", "prioridad": "int",
        "peso_nota": "numeric", "descripcion": "text", "origen": "text", "parent_id": "uuid",
    }, **t.model_dump())


@app.get("/tareas/resolver", tags=["tareas"])
def resolver_tarea(ref: str, incluir_cerradas: bool = False):
    """Tarea por id, prefijo de id o titulo aproximado. Si es ambigua, lo dice."""
    return fn_escalar("resolver_tarea", {"ref": "text", "incluir_cerradas": "boolean"},
                      ref=ref, incluir_cerradas=incluir_cerradas)


@app.get("/tareas/{tarea_id}", tags=["tareas"])
def ver_tarea(tarea_id: UUID):
    t = una("select * from tareas where id = %s", (tarea_id,))
    if not t:
        raise HTTPException(404, "No existe esa tarea.")
    t["subtareas"] = filas(
        "select id, titulo, estado, fecha_limite from tareas where parent_id = %s "
        "order by fecha_limite nulls last", (tarea_id,))
    return t


class TareaCambios(BaseModel):
    titulo: Optional[str] = None
    fecha_limite: Optional[str] = None
    prioridad: Optional[int] = None
    esfuerzo_est_min: Optional[int] = None
    peso_nota: Optional[float] = None
    estado: Optional[str] = None
    descripcion: Optional[str] = None
    tipo: Optional[str] = None


@app.patch("/tareas/{tarea_id}", tags=["tareas"])
def actualizar_tarea(tarea_id: UUID, c: TareaCambios):
    """Mover la entrega, cambiar prioridad, cancelar o reabrir."""
    return fn_escalar("actualizar_tarea", {
        "tarea_id": "uuid", "titulo": "text", "fecha_limite": "fecha", "prioridad": "int",
        "esfuerzo_est_min": "int", "peso_nota": "numeric", "estado": "text",
        "descripcion": "text", "tipo": "text",
    }, tarea_id=tarea_id, **c.model_dump())


class Completar(BaseModel):
    esfuerzo_real_min: Optional[int] = None


@app.post("/tareas/{tarea_id}/completar", tags=["tareas"])
def completar_tarea(tarea_id: UUID, c: Completar = Completar()):
    return fn_escalar("completar_tarea", {"tarea_id": "uuid", "esfuerzo_real_min": "int"},
                      tarea_id=tarea_id, esfuerzo_real_min=c.esfuerzo_real_min)


# =============================================================
# Sesiones de estudio y planificador
# =============================================================

class SesionNueva(BaseModel):
    inicio: str
    fin: str
    tarea_id: Optional[UUID] = None
    tema_id: Optional[UUID] = None
    motivo: Optional[str] = None


@app.post("/sesiones", tags=["estudio"])
def agendar_sesion(s: SesionNueva):
    return fn_escalar("agendar_sesion", {
        "inicio": "fecha", "fin": "fecha", "tarea_id": "uuid",
        "tema_id": "uuid", "motivo": "text"}, **s.model_dump())


@app.get("/sesiones/resolver", tags=["estudio"])
def resolver_sesion(ref: str):
    return fn_escalar("resolver_sesion", {"ref": "text"}, ref=ref)


@app.post("/sesiones/{sesion_id}/completar", tags=["estudio"])
def completar_sesion(sesion_id: UUID):
    return fn_escalar("completar_sesion", {"sesion_id": "uuid"}, sesion_id=sesion_id)


class MarcaSesion(BaseModel):
    estado: str = Field(..., description="completada u omitida")
    minutos: Optional[int] = None


@app.post("/sesiones/{sesion_id}/marcar", tags=["estudio"])
def marcar_sesion(sesion_id: UUID, m: MarcaSesion):
    """Estudie / no pude. Dispara el trigger que suma el esfuerzo real a la tarea."""
    return fn_escalar("marcar_sesion", {"sesion_id": "uuid", "estado": "text", "minutos": "int"},
                      sesion_id=sesion_id, estado=m.estado, minutos=m.minutos)


class Plan(BaseModel):
    desde: Optional[date] = None
    hasta: Optional[date] = None
    max_bloque: Optional[int] = None
    max_dia: Optional[int] = None


@app.post("/plan", tags=["estudio"])
def planificar(p: Plan = Plan()):
    return fn_escalar("planificar", {"desde": "date", "hasta": "date",
                                     "max_bloque": "int", "max_dia": "int"},
                      **p.model_dump())


@app.post("/plan/confirmar", tags=["estudio"])
def confirmar_plan(p: Plan = Plan()):
    return fn_escalar("confirmar_plan", {"desde": "date", "hasta": "date"},
                      desde=p.desde, hasta=p.hasta)


@app.get("/temas/repasar", tags=["estudio"])
def temas_a_repasar(materia: Optional[str] = None, limite: int = Query(10, ge=1, le=100)):
    if materia:
        return filas("""
            select * from v_temas_a_repasar
            where codigo = (select codigo from materias where id = resolver_materia(%s))
            limit %s""", (materia, limite))
    return filas("select * from v_temas_a_repasar limit %s", (limite,))


@app.get("/temas/resolver", tags=["estudio"])
def resolver_tema(ref: str):
    return fn_escalar("resolver_tema", {"ref": "text"}, ref=ref)


@app.get("/temas", tags=["estudio"])
def temas(materia: Optional[str] = None):
    """Mapa de temas del semestre activo: en cuantas clases se vio cada uno."""
    return filas("""
        select t.* from v_temas t
        join semestres s on s.nombre = t.semestre and s.activo
        where %(m)s::uuid is null
           or t.codigo = (select codigo from materias where id = %(m)s)
        order by t.codigo, t.primera_clase nulls last, t.tema""",
                 {"m": resolver_materia(materia)})


@app.get("/carga-semanal", tags=["estudio"])
def carga_semanal():
    return filas("select * from mv_carga_semanal where semana >= date_trunc('week', now())::date "
                 "order by semana, codigo")


# =============================================================
# Preferencias
# =============================================================

@app.get("/preferencias", tags=["preferencias"])
def preferencias():
    return una("select preferencias_efectivas() as r")["r"]


class Preferencia(BaseModel):
    valor: str


@app.put("/preferencias/{clave}", tags=["preferencias"])
def fijar_preferencia(clave: str, p: Preferencia):
    return fn_escalar("fijar_preferencia", {"clave": "text", "valor": "text"},
                      clave=clave, valor=p.valor)


# =============================================================
# Ideas
# =============================================================

class IdeaNueva(BaseModel):
    titulo: str
    descripcion: Optional[str] = None
    materia: Optional[str] = None
    etiquetas: Optional[list[str]] = None


@app.get("/ideas", tags=["ideas"])
def ideas(estado: Optional[str] = None):
    return filas("""
        select i.id, i.titulo, i.descripcion, i.etiquetas, i.estado, m.codigo as materia,
               i.tarea_id, i.creado_en
        from ideas i left join materias m on m.id = i.materia_id
        where %(e)s::text is null or i.estado = %(e)s
        order by i.creado_en desc""", {"e": estado})


@app.post("/ideas", tags=["ideas"])
def crear_idea(i: IdeaNueva):
    return fn_escalar("crear_idea", {"titulo": "text", "descripcion": "text",
                                     "materia": "text", "etiquetas": "text[]"},
                      **i.model_dump())


class Convertir(BaseModel):
    tipo: Optional[str] = None
    fecha_limite: Optional[str] = None
    prioridad: Optional[int] = None


@app.post("/ideas/{idea_id}/convertir", tags=["ideas"])
def convertir_idea(idea_id: UUID, c: Convertir = Convertir()):
    return fn_escalar("convertir_idea", {"idea_id": "uuid", "tipo": "text",
                                         "fecha_limite": "fecha", "prioridad": "int"},
                      idea_id=idea_id, **c.model_dump())


# =============================================================
# Clases, transcripciones y materiales
# =============================================================

@lru_cache(maxsize=1024)
def _vector_de(texto: str) -> str:
    r = httpx.post(f"{EMBEDDINGS_URL}/embed",
                   json={"textos": [texto], "tipo": "query"}, timeout=30)
    r.raise_for_status()
    v = r.json()["vectores"][0]
    return "[" + ",".join(f"{x:.6f}" for x in v) + "]"


def embeber_consulta(texto: str) -> Optional[str]:
    """
    Vector de la consulta en formato pgvector, o None si el servicio no
    responde. Calcular un embedding en CPU cuesta mas que toda la
    busqueda en la base, y las consultas se repiten (el agente
    reintenta, el usuario reformula): se guardan las ultimas 1.024.
    Los fallos no se cachean: lru_cache no guarda excepciones.
    """
    try:
        return _vector_de(" ".join(texto.lower().split()))
    except Exception as e:
        print(f"embeddings no disponible, busco solo por texto: {e}", flush=True)
        return None


@app.get("/buscar", tags=["clases"])
def buscar(q: str, materia: Optional[str] = None, desde: Optional[date] = None,
           hasta: Optional[date] = None, limite: int = Query(6, ge=1, le=30)):
    """Busqueda hibrida (semantica + texto completo) en las transcripciones."""
    res = fn_tabla("buscar_transcripciones", {
        "query": "text", "embedding": "vector", "materia_id": "uuid",
        "desde": "date", "hasta": "date", "limite": "int",
    }, query=q, embedding=embeber_consulta(q), materia_id=resolver_materia(materia),
        desde=desde, hasta=hasta, limite=limite)
    # De que clase es cada fragmento: el panel enlaza el resultado con ella.
    if res:
        clase = {f["id"]: f["clase"] for f in filas(
            """select c.id, t.sesion_clase_id as clase from transcripcion_chunks c
               join transcripciones t on t.id = c.transcripcion_id
               where c.id = any(%s)""", ([r["chunk_id"] for r in res],))}
        for r in res:
            r["sesion_clase_id"] = clase.get(r["chunk_id"])
    return res


@app.get("/clases", tags=["clases"])
def clases(materia: Optional[str] = None, desde: Optional[date] = None,
           hasta: Optional[date] = None, limite: int = Query(10, ge=1, le=100)):
    """Clases registradas con su resumen: 'que vimos el martes en BD'."""
    return filas("""
        select sc.fecha, m.codigo, m.nombre as materia, sc.corte, sc.tema_principal,
               sc.resumen, t.palabras, t.duracion_seg, sc.id,
               (select array_agg(te.nombre order by te.nombre)
                  from sesion_temas st join temas te on te.id = st.tema_id
                 where st.sesion_clase_id = sc.id) as temas
        from sesiones_clase sc
        join materias m on m.id = sc.materia_id
        left join transcripciones t on t.sesion_clase_id = sc.id
        where (%(mid)s::uuid is null or m.id = %(mid)s)
          and (%(d)s::date is null or sc.fecha >= %(d)s)
          and (%(h)s::date is null or sc.fecha <= %(h)s)
        order by sc.fecha desc
        limit %(l)s""", {"mid": resolver_materia(materia), "d": desde, "h": hasta, "l": limite})


@app.get("/materiales", tags=["clases"])
def materiales(q: Optional[str] = None, materia: Optional[str] = None,
               tipo: Optional[str] = None, limite: int = Query(20, ge=1, le=200)):
    return filas("""
        select * from v_materiales
        where (%(q)s::text is null or titulo ilike '%%' || %(q)s || '%%'
               or corte ilike '%%' || %(q)s || '%%')
          and (%(m)s::text is null or upper(codigo) = upper(%(m)s)
               or materia ilike '%%' || %(m)s || '%%'
               or codigo = (select codigo from materias where id = resolver_materia(%(m)s)))
          and (%(t)s::text is null or tipo = %(t)s)
        order by materia, corte nulls last, titulo
        limit %(l)s""", {"q": q, "m": materia, "t": tipo, "l": limite})


@app.get("/ingesta", tags=["clases"])
def progreso_ingesta():
    return filas("select * from v_ingesta")


# =============================================================
# Propuestas (lo que la ingesta saco de las clases)
# =============================================================

@app.get("/propuestas", tags=["propuestas"])
def propuestas():
    return filas("select * from v_propuestas")


class Ids(BaseModel):
    ids: list[str] = Field(..., min_length=1,
                           description="ids completos o sus 8 primeros caracteres")


def _ids(refs: list[str]) -> list[UUID]:
    ids = una("select resolver_propuestas(%s::text[]) as r", (refs,))["r"]
    if not ids:
        raise HTTPException(400, "Ninguno de esos ids corresponde a una propuesta. "
                                 "Consulta propuestas_pendientes para ver los ids.")
    return ids


@app.post("/propuestas/aceptar", tags=["propuestas"])
def aceptar(p: Ids):
    return fn_escalar("aceptar_propuestas", {"ids": "uuid[]"}, ids=_ids(p.ids))


@app.post("/propuestas/rechazar", tags=["propuestas"])
def rechazar(p: Ids):
    return fn_escalar("rechazar_propuestas", {"ids": "uuid[]"}, ids=_ids(p.ids))


@app.post("/propuestas/purgar-vencidas", tags=["propuestas"])
def purgar_vencidas():
    """Descarta de un golpe las propuestas cuya fecha ya paso."""
    return una("select purgar_propuestas_vencidas() as r")["r"]


@app.get("/puentes", tags=["clases"])
def puentes():
    """Temas de materias distintas que tratan el mismo concepto (validados por el LLM)."""
    return filas("select materia_a, tema_a, materia_b, tema_b, similitud, explicacion from v_puentes")


# =============================================================
# Grafo de conocimiento (Neo4j, perfil "grafo")
# =============================================================
# PostgreSQL sigue siendo la fuente de verdad. El grafo es una
# proyeccion de lectura que la cli reconstruye con "cli grafo": si se
# pierde, se vuelve a generar. Aqui solo se consulta.

def cypher(consulta: str, **params) -> list[dict]:
    if not NEO4J_URL:
        raise HTTPException(503, "El grafo no esta configurado. Levantalo con: "
                                 "docker compose --profile grafo up -d  y luego  "
                                 "docker compose run --rm cli grafo")
    try:
        r = httpx.post(f"{NEO4J_URL}/db/neo4j/query/v2", auth=(NEO4J_USER, NEO4J_PASSWORD),
                       json={"statement": consulta, "parameters": params}, timeout=20)
    except httpx.HTTPError:
        raise HTTPException(503, "El grafo no responde. Levantalo con: "
                                 "docker compose --profile grafo up -d")
    if r.status_code >= 400:
        raise HTTPException(502, f"Neo4j rechazo la consulta: {r.text[:300]}")
    d = r.json().get("data", {})
    return [dict(zip(d.get("fields", []), fila)) for fila in d.get("values", [])]


@app.get("/grafo/tema", tags=["grafo"])
def grafo_tema(q: str):
    """Vecindario de un tema: clases donde se vio, temas de la misma clase y puentes a otras materias."""
    t = fn_escalar("resolver_tema", {"ref": "text"}, ref=q)
    if not t.get("ok"):
        return t
    filas_ = cypher("""
        match (t:Tema {id: $id})<-[:TIENE_TEMA]-(m:Materia)
        optional match (c:Clase)-[:CUBRE]->(t)
        with t, m, collect(distinct toString(c.fecha)) as clases
        optional match (t)<-[:CUBRE]-(:Clase)-[:CUBRE]->(v:Tema) where v <> t
        with t, m, clases, v, count(*) as veces order by veces desc
        with t, m, clases, collect(distinct v.nombre)[..8] as vistos_junto
        optional match (t)-[p:PUENTE]-(o:Tema)<-[:TIENE_TEMA]-(mo:Materia)
        with t, m, clases, vistos_junto, o, mo, p order by p.score desc
        return t.nombre as tema, m.codigo as materia, clases, vistos_junto,
               collect(distinct {tema: o.nombre, materia: mo.codigo,
                                 por_que: p.explicacion})[..6] as puentes
        """, id=str(t["id"]))
    if not filas_:
        return {"ok": False, "error": "Ese tema todavia no esta en el grafo. "
                                      "Actualizalo con: docker compose run --rm cli grafo"}
    f = filas_[0]
    f["puentes"] = [p for p in f["puentes"] if p.get("tema")]
    return {"ok": True, **f}


@app.get("/grafo/repaso", tags=["grafo"])
def grafo_repaso(tarea: str):
    """Que repasar para una evaluacion: temas vistos en su materia antes de la fecha, con clases y materiales."""
    t = fn_escalar("resolver_tarea", {"ref": "text", "incluir_cerradas": "boolean"},
                   ref=tarea, incluir_cerradas=True)
    if not t.get("ok"):
        return t
    filas_ = cypher("""
        match (ta:Tarea {id: $id})-[:DE]->(m:Materia)
        optional match (ta)-[:EVALUA]->(t:Tema)<-[:CUBRE]-(c:Clase)
        with ta, m, t, collect(distinct toString(c.fecha)) as clases
        order by size(clases) desc
        with ta, m, collect({tema: t.nombre, clases: clases})[..15] as temas
        optional match (mat:Material)-[:DE]->(m)
          where mat.tipo in ['evaluacion','taller','diapositivas']
        return ta.titulo as tarea, m.codigo as materia, toString(ta.fecha_limite) as fecha,
               temas, collect(distinct mat.titulo)[..10] as materiales
        """, id=str(t["id"]))
    if not filas_:
        return {"ok": False, "error": "Esa tarea no esta en el grafo (debe tener materia). "
                                      "Actualizalo con: docker compose run --rm cli grafo"}
    f = filas_[0]
    f["temas"] = [x for x in f["temas"] if x.get("tema")]
    return {"ok": True, **f}


@app.get("/grafo/puentes", tags=["grafo"])
def grafo_puentes(limite: int = Query(15, ge=1, le=100)):
    """Temas de materias distintas que tratan el mismo concepto (arista PUENTE)."""
    return cypher("""
        match (a:Tema)-[p:PUENTE]->(b:Tema), (ma:Materia)-[:TIENE_TEMA]->(a),
              (mb:Materia)-[:TIENE_TEMA]->(b)
        return a.nombre as tema_a, ma.codigo as materia_a, b.nombre as tema_b,
               mb.codigo as materia_b, p.explicacion as por_que
        order by p.score desc limit $limite""", limite=limite)


@app.get("/grafo/resumen", tags=["grafo"])
def grafo_resumen():
    nodos = cypher("match (n) return labels(n)[0] as tipo, count(*) as n order by n desc")
    aristas = cypher("match ()-[r]->() return type(r) as tipo, count(*) as n order by n desc")
    return {"nodos": nodos, "relaciones": aristas}


# =============================================================
# Auditoria, uso del LLM y mantenimiento
# =============================================================

@app.get("/auditoria", tags=["administracion"])
def auditoria(tabla: Optional[str] = None, limite: int = Query(30, ge=1, le=500)):
    return filas("""
        select * from v_auditoria
        where %(t)s::text is null or tabla = %(t)s
        limit %(l)s""", {"t": tabla, "l": limite})


class UsoLLM(BaseModel):
    servicio: str
    proposito: str
    proveedor: str
    modelo: str
    estado: int
    tokens_entrada: Optional[int] = None
    tokens_salida: Optional[int] = None
    duracion_ms: Optional[int] = None
    error: Optional[str] = None


@app.post("/llm/uso", tags=["administracion"])
def registrar_uso(u: UsoLLM):
    fn_escalar("registrar_uso_llm", {
        "servicio": "text", "proposito": "text", "proveedor": "text", "modelo": "text",
        "estado": "int", "tokens_entrada": "int", "tokens_salida": "int",
        "duracion_ms": "int", "error": "text"}, **u.model_dump())
    return {"ok": True}


@app.get("/llm/uso", tags=["administracion"])
def uso_llm(dias: int = Query(7, ge=1, le=90)):
    """Peticiones, tokens, rebotes por cuota y latencia por dia y proveedor."""
    return filas("select * from v_uso_llm where dia > current_date - %s", (dias,))


@app.get("/llm/cupo", tags=["administracion"])
def cupo_llm():
    """Peticiones exitosas por proveedor desde el ultimo reinicio de cuota."""
    return filas("select * from uso_llm_del_dia()")


# =============================================================
# Rendimiento de la base
# =============================================================

@app.get("/rendimiento/consultas", tags=["rendimiento"])
def consultas_lentas(limite: int = Query(15, ge=1, le=100)):
    """Las consultas que mas tiempo acumulan (pg_stat_statements)."""
    return filas("select * from v_consultas_lentas limit %s", (limite,))


@app.get("/rendimiento/tablas", tags=["rendimiento"])
def tamanos():
    return filas("select * from v_tamanos")


@app.get("/rendimiento/indices", tags=["rendimiento"])
def indices():
    """Uso real de cada indice: los que nunca se usan solo cuestan escrituras."""
    return filas("select * from v_indices")


@app.get("/rendimiento/cache", tags=["rendimiento"])
def cache_embeddings():
    i = _vector_de.cache_info()
    total = i.hits + i.misses
    return {"consultas": total, "aciertos": i.hits, "guardadas": i.currsize,
            "tasa_de_acierto": round(i.hits / total, 3) if total else None}


@app.post("/mantenimiento", tags=["administracion"])
def mantenimiento():
    """CALL sp_mantenimiento(): procedimiento con COMMIT entre pasos."""
    return procedimiento("call sp_mantenimiento()")


# =============================================================
# Memoria de conversacion (la usa el servicio agente)
# =============================================================

@app.get("/conversaciones/{chat_id}/historial", tags=["agente"])
def historial(chat_id: str, limite: int = Query(12, ge=1, le=200)):
    return fn_escalar("historial", {"chat_id": "text", "limite": "int"},
                      chat_id=chat_id, limite=limite)


class Turno(BaseModel):
    usuario: str
    asistente: str


@app.post("/conversaciones/{chat_id}", tags=["agente"])
def guardar_turno(chat_id: str, t: Turno):
    return fn_escalar("guardar_turno", {"chat_id": "text", "usuario": "text", "asistente": "text"},
                      chat_id=chat_id, usuario=t.usuario, asistente=t.asistente)
