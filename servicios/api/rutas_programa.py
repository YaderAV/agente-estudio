"""El programa de cada materia (21_programa.sql): unidades, puntos, lo visto y como se evalua."""

from typing import Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from bd import una
from panel import _materia

router = APIRouter(tags=["programa"])


@router.get("/cursos/{codigo}/programa")
def programa(codigo: str):
    """Null si no lo tiene; entonces "archivo" dice cual de sus documentos parece serlo."""
    m = _materia(codigo)
    p = una("select programa_de(%s) as r", (m["id"],))["r"]
    archivo = None if p else una("select titulo from posibles_programas() where materia_id = %s", (m["id"],))
    return {"programa": p, "archivo": archivo and archivo["titulo"]}


class Unidad(BaseModel):
    nombre: str = Field(max_length=200)
    horas: Optional[float] = Field(None, ge=0, le=999)
    puntos: list[str] = Field([], max_length=80)


class Programa(BaseModel):
    unidades: list[Unidad] = Field(max_length=40)


@router.put("/cursos/{codigo}/programa")
def escribir(codigo: str, p: Programa):
    """El que escribe o corrige el estudiante: la carga automatica no lo vuelve a tocar."""
    return una("select guardar_programa(%s, %s) as r",
               (_materia(codigo)["id"], Jsonb({**p.model_dump(), "a_mano": True})))["r"]


@router.delete("/cursos/{codigo}/programa")
def quitar(codigo: str):
    """Los temas se quedan. Si el archivo sigue en la carpeta, la proxima carga lo vuelve a leer."""
    m = _materia(codigo)
    una("delete from programas where materia_id = %s", (m["id"],))
    una("update temas set ubicado = false where materia_id = %s", (m["id"],))
    return {"ok": True, "mensaje": "Programa eliminado. Los temas siguen ahí."}


class Puntos(BaseModel):
    puntos: list[UUID] = Field(max_length=200)


@router.put("/temas/{tema_id}/puntos")
def ubicar(tema_id: UUID, p: Puntos):
    return una("select ubicar_tema(%s, %s::uuid[]) as r", (tema_id, p.puntos))["r"]


class Visto(BaseModel):
    visto: bool


@router.put("/programa/puntos/{punto_id}")
def marcar(punto_id: UUID, v: Visto):
    """Se vio en clase y no quedo grabado."""
    p = una("update programa_puntos set visto = %s where id = %s returning nombre", (v.visto, punto_id))
    if not p:
        raise HTTPException(404, "Ese punto ya no está en el programa.")
    return {"ok": True, "mensaje": f'"{p["nombre"]}": {"visto" if v.visto else "sin ver"}.'}
