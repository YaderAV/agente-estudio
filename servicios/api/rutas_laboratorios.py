"""
Laboratorios de cada materia (db/init/28_laboratorios.sql).

La busqueda la hace el agente (servicios/agente/laboratorios.py). Aqui se
le dice que buscar, se guarda lo que encontro y se muestra. Las rutas
/interno/... no las reenvia el servicio web (API_PROHIBIDO).
"""

from typing import Literal
from uuid import UUID

from fastapi import APIRouter, HTTPException
from psycopg.types.json import Jsonb
from pydantic import BaseModel

from bd import una
from panel import _materia

router = APIRouter(tags=["laboratorios"])

# Lo que delata con que se trabaja en un curso. Expresiones regulares, por palabra completa.
HERRAMIENTAS = [
    "logisim", "quartus", "modelsim", "questa", "ghdl", "vivado", "vhdl", "verilog", "systemverilog", "fpga", "nios", "arm", "mips",
    "risc-?v", "x86", "cpulator", "arduino", "raspberry", "esp32", "assembly", "ensamblador",
    "postgresql", "mysql", "mariadb", "oracle", "sql server", "sqlite", "mongodb", "neo4j", "redis", "cassandra", "pl/?sql", "plpgsql", "sql",
    "wireshark", "packet tracer", "gns3", "mininet", "cisco", "ns-?3", "tcpdump", "nmap",
    "python", "java", "javascript", "typescript", "node", "react", "django", "flask", "spring", "docker", "kubernetes", "linux", "git",
    "matlab", "octave", "simulink", "numpy", "pandas", "scikit-learn", "pytorch", "tensorflow", "jupyter", "excel",
    "flex", "bison", "antlr", "prolog", "haskell", "lisp", "openmp", "mpi", "cuda", "unity", "blender", "aws", "azure",
]


@router.get("/cursos/{codigo}/laboratorios")
def ver(codigo: str):
    return una("select laboratorios_de(%s) as r", (_materia(codigo)["id"],))["r"]


class Decision(BaseModel):
    estado: Literal["propuesto", "guardado", "hecho", "descartado"]


@router.put("/laboratorios/{laboratorio_id}")
def decidir(laboratorio_id: UUID, d: Decision):
    r = una("select mover_laboratorio(%s, %s) as r", (laboratorio_id, d.estado))["r"]
    if not r["ok"]:
        raise HTTPException(404, r["error"])
    return r


@router.get("/interno/laboratorios")
def pedido(materia: str):
    return una("select pedido_laboratorios(%s, %s) as r", (_materia(materia)["id"], HERRAMIENTAS))["r"]


class Encontrado(BaseModel):
    materia_id: UUID
    consultas: list[str] = []
    leidos: int = 0
    sospechosos: int = 0
    laboratorios: list[dict] = []


@router.post("/interno/laboratorios")
def guardar(e: Encontrado):
    return una("select guardar_laboratorios(%s, %s) as r", (e.materia_id, Jsonb(e.model_dump(mode="json", exclude={"materia_id"}))))["r"]
