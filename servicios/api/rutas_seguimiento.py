"""Notas, cierre del dia (19_notas_y_cierre.sql), revision semanal (20) y tiempos (15)."""

from datetime import date
from typing import Literal, Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from bd import resolver_materia, una

router = APIRouter()


def _materia(texto: str) -> UUID:
    m = resolver_materia(texto)
    if not m:
        raise HTTPException(404, f'No hay ninguna materia "{texto}" en el semestre activo.')
    return m


@router.get("/notas", tags=["notas"])
def notas():
    """Como va cada materia del semestre activo, la mas delicada primero."""
    return una("select resumen_notas() as r")["r"]


@router.get("/notas/{materia}", tags=["notas"])
def notas_de(materia: str):
    return una("select notas_de(%s) as r", (_materia(materia),))["r"]


class Nota(BaseModel):
    nota: Optional[float] = Field(None, description="De 0 a 5. Vacia: borra la nota.")
    peso: Optional[float] = Field(None, description="Porcentaje de la nota final, si cambia")


@router.post("/tareas/{tarea_id}/nota", tags=["notas"])
def calificar(tarea_id: UUID, n: Nota):
    return una("select calificar_tarea(%s, %s::numeric, %s::numeric) as r", (tarea_id, n.nota, n.peso))["r"]


class NotaEsperada(BaseModel):
    nota: Optional[float] = Field(None, description="De 0 a 5. Vacia: la borra.")


@router.post("/tareas/{tarea_id}/nota-esperada", tags=["notas"])
def esperar(tarea_id: UUID, n: NotaEsperada):
    """La que cree que saco, antes de ver la real: despues se comparan."""
    return una("select esperar_nota(%s, %s::numeric) as r", (tarea_id, n.nota))["r"]


class Meta(BaseModel):
    meta: Optional[float] = None


@router.put("/notas/{materia}/meta", tags=["notas"])
def fijar_meta(materia: str, m: Meta):
    return una("select fijar_meta(%s, %s::numeric) as r", (_materia(materia), m.meta))["r"]


@router.get("/cierre", tags=["cierre"])
def cierre():
    return una("select cierre_dia() as r")["r"]


@router.post("/sesiones/al-dia", tags=["estudio"])
def sesiones_al_dia():
    """Antes de planear: marca lo que ya se practico y dice por que sesiones preguntar."""
    return una("select sesiones_al_dia() as r")["r"]


class SesionCerrada(BaseModel):
    id: UUID
    estado: Literal["completada", "omitida"]
    minutos: Optional[int] = Field(None, ge=1, le=720)


class Cierre(BaseModel):
    texto: Optional[str] = Field(None, max_length=2000)
    sesiones: list[SesionCerrada] = []


@router.post("/cierre", tags=["cierre"])
def cerrar(c: Cierre):
    return una("select cerrar_dia(%s) as r", (Jsonb(c.model_dump(mode="json")),))["r"]


@router.get("/revision", tags=["cierre"])
def revision(semana: Optional[date] = None):
    """La semana de esa fecha; sin fecha, la que toca revisar."""
    return una("select revision_semanal(%s::date) as r", (semana,))["r"]


class Revision(BaseModel):
    semana: date
    ajuste: Optional[str] = Field(None, max_length=300)


@router.post("/revision", tags=["cierre"])
def guardar_revision(r: Revision):
    return una("select guardar_revision(%s::date, %s) as r", (r.semana, r.ajuste))["r"]


@router.get("/estimacion", tags=["agenda"])
def estimacion(tipo: str, peso: Optional[float] = None, materia: Optional[str] = None):
    """Minutos que pide una tarea, segun lo que tardaste en las parecidas."""
    m = resolver_materia(materia) if materia else None
    return una("select estimar_tiempo(%s, %s::numeric, %s::uuid) as r", (tipo, peso, m))["r"]
