"""
Sesion guiada (db/init/25_sesion_guiada.sql): un boton para estudiar sin
decidir por donde empezar. La base arma los pasos; el agente escribe las
preguntas nuevas mientras el estudiante hace lo primero.
"""

from typing import Literal, Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException, Query
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

import niveles
from bd import filas, pool, una

router = APIRouter(tags=["guiada"])


def _al_dia() -> None:
    """Los temas de una clase recien cargada ya cuentan: el plan sale del mapa."""
    with pool.connection() as c:
        for m in filas("""select m.id from materias m join semestres s on s.id = m.semestre_id
                          where s.activo and exists (select 1 from temas t where t.materia_id = m.id and t.nivel_id is null)"""):
            niveles.al_dia(c, m["id"])


@router.get("/guiada")
def plan(minutos: int = Query(25, ge=10, le=90)):
    """La que esta en curso, o que harias si empezaras ahora."""
    en_curso = una("select guiada_en_curso() as r")["r"]
    if en_curso:
        return {"en_curso": en_curso, "plan": None}
    _al_dia()
    return {"en_curso": None, "plan": una("select plan_guiada(%s) as r", (minutos,))["r"]}


class Empezar(BaseModel):
    minutos: int = Field(25, ge=10, le=90)


@router.post("/guiada")
def empezar(p: Empezar):
    _al_dia()
    return una("select empezar_guiada(%s) as r", (p.minutos,))["r"]


@router.get("/guiada/{sesion_id}")
def ver(sesion_id: UUID):
    s = una("select ver_guiada(%s) as r", (sesion_id,))["r"]
    if not s:
        raise HTTPException(404, "No existe esa sesión guiada.")
    return s


class Paso(BaseModel):
    paso: int = Field(ge=0, le=9)


@router.post("/guiada/{sesion_id}/paso")
def paso(sesion_id: UUID, p: Paso):
    """Un paso hecho o saltado."""
    return una("select paso_guiada(%s, %s) as r", (sesion_id, p.paso))["r"]


@router.post("/guiada/{sesion_id}/reserva")
def reserva(sesion_id: UUID):
    """Sin modelo no hay preguntas nuevas: la mezcla sale de las que ya viste otro dia."""
    return una("select reserva_guiada(%s) as r", (sesion_id,))["r"]


class Cierre(BaseModel):
    frase: Optional[str] = Field(None, max_length=500)


@router.post("/guiada/{sesion_id}/terminar")
def terminar(sesion_id: UUID, c: Cierre):
    return una("select terminar_guiada(%s, %s) as r", (sesion_id, c.frase))["r"]


# =============================================================
# Solo para el agente
# =============================================================

class Preparado(BaseModel):
    tipo: Literal["mezcla", "explica"]
    quices: list[dict | str] = Field(max_length=6)      # por guardar, o el id de uno que ya esta


@router.post("/interno/guiada/{sesion_id}/pasos")
def preparar(sesion_id: UUID, p: Preparado):
    return una("select preparar_guiada(%s, %s, %s) as r", (sesion_id, p.tipo, Jsonb(p.quices)))["r"]
