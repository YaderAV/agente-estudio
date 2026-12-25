"""
El mapa por niveles (24_niveles.sql): mundos, niveles, la ficha de cada
tema, "Creias saberlo" y los temas repetidos.

Los temas nuevos se acomodan en su nivel al abrir el mapa
(servicios/comun/niveles.py): no hay ninguna carga que correr.
"""

from uuid import UUID

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

import grafo as G
import niveles
from bd import filas, pool, una

router = APIRouter(tags=["mapa"])


def _mundo(codigo: str) -> dict:
    """Tambien las de semestres pasados: sus coronas siguen contando."""
    m = una("""select m.id, m.codigo from materias m join semestres s on s.id = m.semestre_id
               where m.codigo = upper(btrim(%s)) order by s.activo desc, s.fecha_inicio desc limit 1""", (codigo,))
    if not m:
        raise HTTPException(404, f'No hay ninguna materia "{codigo}".')
    return m


def _al_dia(*materias) -> None:
    with pool.connection() as c:
        for m in materias:
            niveles.al_dia(c, m)


@router.get("/mapa")
def mundos():
    """Una fila por materia: niveles, pruebas, coronas y lo que hay para hoy."""
    _al_dia(*(m["id"] for m in filas("""
        select m.id from materias m join semestres s on s.id = m.semestre_id
        where s.activo or exists (select 1 from temas t where t.materia_id = m.id and t.nivel_id is null)""")))
    return una("select mundos() as r")["r"]


@router.get("/mapa/{codigo}")
def mapa(codigo: str):
    m = _mundo(codigo)
    _al_dia(m["id"])
    return una("select mapa_de(%s) as r", (m["id"],))["r"]


@router.get("/mapa/temas/{tema_id}")
def tema(tema_id: UUID):
    t = una("select tema_en_mapa(%s) as r", (tema_id,))
    if not t or not t["r"]:
        raise HTTPException(404, "Ese tema ya no está.")
    return t["r"]


# =============================================================
# Preguntas que vuelven
# =============================================================

@router.get("/mapa/{codigo}/creias")
def creias(codigo: str):
    """Lo que fallaste estando seguro. De lo que todavia no toca no sale la pregunta: seria repasarla."""
    return filas("""select c.pregunta_id, c.concepto, t.nombre as tema, c.tema_id, c.fallo, c.van, c.vuelve,
                           c.vuelve <= current_date as hoy
                    from v_creias c left join temas t on t.id = c.tema_id
                    where c.materia_id = %s order by c.vuelve, c.fallo""", (_mundo(codigo)["id"],))


@router.post("/mapa/{codigo}/creias")
def repasar_creias(codigo: str):
    """Un quiz con las que tocan hoy."""
    return una("""select repetir_preguntas(array(select pregunta_id from v_creias where materia_id = %s
                      and vuelve <= current_date order by vuelve limit 10), 'Creías saberlo') as r""",
               (_mundo(codigo)["id"],))["r"]


class Temas(BaseModel):
    temas: list[UUID] = Field(min_length=1, max_length=20)
    titulo: str = Field("Coronas", max_length=80)


@router.post("/mapa/repaso")
def repasar(p: Temas):
    """Una pregunta ya vista de cada tema: para ganar o reparar su corona."""
    return una("select repasar_temas(%s::uuid[], %s) as r", (p.temas, p.titulo))["r"]


# =============================================================
# Ajustes
# =============================================================

class Nombre(BaseModel):
    nombre: str = Field("", max_length=60)


@router.put("/niveles/{nivel_id}")
def nombrar(nivel_id: UUID, n: Nombre):
    return una("select nombrar_nivel(%s, %s) as r", (nivel_id, n.nombre))["r"]


class Destino(BaseModel):
    nivel: UUID


@router.put("/temas/{tema_id}/nivel")
def mover(tema_id: UUID, d: Destino):
    return una("select mover_de_nivel(%s, %s) as r", (tema_id, d.nivel))["r"]


@router.get("/mapa/{codigo}/parecidos")
def parecidos(codigo: str):
    """Pares que pueden ser el mismo tema con dos nombres."""
    return filas("select * from temas_parecidos(%s)", (_mundo(codigo)["id"],))


class Par(BaseModel):
    a: UUID
    b: UUID


@router.post("/mapa/parecidos/distintos")
def distintos(p: Par):
    una("insert into temas_distintos values (least(%(a)s, %(b)s), greatest(%(a)s, %(b)s)) on conflict do nothing", p.model_dump())
    return {"ok": True, "mensaje": "Quedan como dos temas."}


@router.post("/mapa/parecidos/unir")
def unir(p: Par):
    """
    El tema b se une al a. Primero pasan sus relaciones en el grafo, que
    es su dueno; las que cerrarian un ciclo se quedan fuera. Si Neo4j no
    esta, no se une nada: al borrar el tema se perderian.
    """
    a, b = str(p.a), str(p.b)
    if a == b or not una("select 1 as si from temas x join temas y on y.materia_id = x.materia_id where x.id = %s and y.id = %s", (a, b)):
        return {"ok": False, "error": "Elige dos temas distintos de la misma materia."}
    try:
        with pool.connection() as c:
            G.sincronizar(c)
        G.unir(a, b)
        r = una("select fusionar_temas(%s, %s) as r", (a, b))["r"]
        with pool.connection() as c:
            G.sincronizar(c)
            G.copiar_relaciones(c)
    except G.GrafoNoDisponible as e:
        raise HTTPException(503, str(e))
    return r


# =============================================================
# Solo para el agente
# =============================================================

@router.get("/interno/niveles/sin-nombre")
def sin_nombre(materia: str):
    """Niveles que son parte de una unidad, o de una materia sin programa: el modelo los nombra por sus temas."""
    m = _mundo(materia)
    return {"materia": una("select nombre from materias where id = %s", (m["id"],))["nombre"],
            "usados": [n["nombre"] for n in filas("select nombre from niveles_de(%s) where not sin_nombre", (m["id"],))], "niveles": filas("""
        select n.nivel_id as id, n.numero, n.unidad_nombre as unidad, n.sin_nombre, n.nombre,
               array(select t.nombre from temas t where t.nivel_id = n.nivel_id order by t.nombre) as temas
        from niveles_de(%(m)s) n
        where n.temas > 0 and exists (select 1 from niveles_de(%(m)s) s where s.sin_nombre
                                        and s.unidad is not distinct from n.unidad) order by n.numero""", {"m": m["id"]})}


class NombrePropuesto(BaseModel):
    id: UUID
    nombre: str = Field(max_length=60)


class Nombres(BaseModel):
    nombres: list[NombrePropuesto]


@router.post("/interno/niveles/nombres")
def poner_nombres(p: Nombres):
    return {"ok": True, "puestos": sum(
        una("select nombrar_nivel(%s, %s, false) as r", (n.id, n.nombre))["r"]["ok"] for n in p.nombres)}
