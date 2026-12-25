"""
Endpoints del grafo de prerrequisitos (Neo4j). Los usan el agente
(herramientas ruta_de_aprendizaje, temas_clave, orden_de_estudio) y el
panel (pestana "Prerrequisitos" de cada curso).

Antes de cada consulta se aplica la cola de cambios de temas
(grafo_cola): si alguien renombro o borro un tema en PostgreSQL, el
grafo ya lo sabe. Si Neo4j no responde, estos endpoints dan 503 y el
resto de la API sigue igual.

Cada respuesta cruza los dos motores: el orden sale del grafo y "hace
cuanto no lo tocas" sale de PostgreSQL (temas.ultimo_contacto).
"""

from typing import Optional

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel, Field

import grafo as G
from bd import filas, fn_escalar, pool

router = APIRouter(prefix="/grafo", tags=["grafo"])


def _al_dia() -> None:
    try:
        with pool.connection() as c:
            G.sincronizar(c)
    except G.GrafoNoDisponible as e:
        raise HTTPException(503, str(e))


def _consultar(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except G.GrafoNoDisponible as e:
        raise HTTPException(503, str(e))


def _copiar() -> None:
    with pool.connection() as c:
        _consultar(G.copiar_relaciones, c)


def _tema(ref: str) -> dict:
    return fn_escalar("resolver_tema", {"ref": "text"}, ref=ref)


def _sin_repasar(ids: list[str]) -> dict[str, Optional[int]]:
    """Dias desde la ultima vez que se toco cada tema (clase, sesion o repaso)."""
    if not ids:
        return {}
    return {f["id"]: f["dias"] for f in filas("""
        select id::text as id,
               (extract(epoch from now() - ultimo_contacto) / 86400)::int as dias
        from temas where id = any(%s::uuid[])""", (ids,))}


@router.get("/ruta")
def ruta(tema: str):
    """Todo lo que hay que entender antes de un tema, a cualquier profundidad, en orden."""
    _al_dia()
    t = _tema(tema)
    if not t.get("ok"):
        return t
    r = _consultar(G.ruta, str(t["id"]))
    if r is None:
        return {"ok": False, "error": "Ese tema todavia no esta en el grafo."}
    dias = _sin_repasar([p["id"] for p in r["ruta"]])
    for p in r["ruta"]:
        p["dias_sin_repasar"] = dias.get(p["id"])
    return {"ok": True, **r}


@router.get("/clave")
def clave(materia: Optional[str] = None, limite: int = Query(10, ge=1, le=50)):
    """Temas que sostienen a mas temas (PageRank sobre los prerrequisitos)."""
    _al_dia()
    codigo = None
    if materia:
        f = filas("select codigo from materias where id = resolver_materia(%s)", (materia,))
        if not f:
            return {"ok": False, "error": f'No encontre la materia "{materia}".'}
        codigo = f[0]["codigo"]
    temas = _consultar(G.clave, codigo, limite)
    dias = _sin_repasar([t["id"] for t in temas])
    for t in temas:
        t["dias_sin_repasar"] = dias.get(t["id"])
    return {"ok": True, "materia": codigo, "temas": temas}


@router.get("/bloques")
def bloques(materia: Optional[str] = None):
    """Grupos de temas muy conectados (Louvain), aunque crucen materias."""
    _al_dia()
    return {"ok": True, "bloques": _consultar(G.bloques, (materia or "").upper() or None)}


@router.get("/orden")
def orden(tarea: str):
    """Para una evaluacion: lo que entra y sus prerrequisitos, en el orden en que conviene estudiarlos."""
    _al_dia()
    r = fn_escalar("que_repasar_para", {"ref": "text"}, ref=tarea)
    if not r.get("ok"):
        return r
    ids = [t["id"] for t in r.get("temas") or []]
    pasos = _consultar(G.orden_para, ids)
    dias = _sin_repasar([p["id"] for p in pasos])
    for p in pasos:
        p["dias_sin_repasar"] = dias.get(p["id"])
    return {"ok": True, "tarea": r["tarea"], "materia": r["materia"], "fecha": r.get("fecha"),
            "pasos": pasos}


@router.get("/mapa")
def mapa(materia: str):
    """Nodos y relaciones de una materia para dibujarlos en el panel."""
    _al_dia()
    return _consultar(G.mapa, materia.upper())


@router.get("/resumen")
def resumen():
    _al_dia()
    return _consultar(G.resumen)


class Relacion(BaseModel):
    tema: str = Field(..., description="El tema que necesita el otro (nombre o id)")
    requiere: str = Field(..., description="El prerrequisito (nombre o id)")
    por_que: Optional[str] = None


@router.post("/relaciones")
def crear_relacion(r: Relacion):
    """Agrega "para entender TEMA necesitas REQUIERE". Rechaza ciclos."""
    _al_dia()
    a, b = _tema(r.tema), _tema(r.requiere)
    for x in (a, b):
        if not x.get("ok"):
            return x
    if a["id"] == b["id"]:
        return {"ok": False, "error": "Un tema no puede ser prerrequisito de si mismo."}
    if _consultar(G.crearia_ciclo, str(a["id"]), str(b["id"])):
        return {"ok": False, "error": f'"{b["titulo"]}" ya depende de "{a["titulo"]}": '
                                      "agregar esa relacion cerraria un ciclo."}
    _consultar(G.guardar_relaciones, [{"a": str(a["id"]), "b": str(b["id"]), "por_que": r.por_que,
                                       "fuente": "manual", "modelo": None}])
    _consultar(G.marcar_revisados, [str(a["id"])], "manual")
    _copiar()
    return {"ok": True, "mensaje": f'Ahora "{a["titulo"]}" requiere "{b["titulo"]}".'}


@router.delete("/relaciones")
def borrar_relacion(tema: str, requiere: str):
    _al_dia()
    a, b = _tema(tema), _tema(requiere)
    for x in (a, b):
        if not x.get("ok"):
            return x
    n = _consultar(G.borrar_relacion, str(a["id"]), str(b["id"]))
    if not n:
        return {"ok": False, "error": f'"{a["titulo"]}" no requeria "{b["titulo"]}".'}
    _copiar()
    return {"ok": True, "mensaje": f'Quite que "{a["titulo"]}" requiere "{b["titulo"]}".'}
