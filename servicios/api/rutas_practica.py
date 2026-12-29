"""
Quices, simulacros y correccion (db/init/17_practica.sql).

Las preguntas las escribe el agente (servicios/agente/practica.py). Esta
API le junta el material, las guarda y las califica. Las rutas
/interno/... traen la solucion de lo que aun no respondes: el servicio
web no las reenvia (API_PROHIBIDO), son solo para el agente.
"""

import random
from typing import Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException, Query
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from bd import filas, fn_escalar, resolver_materia, una

router = APIRouter()

MAX_TEMAS = 12


@router.get("/practica", tags=["practica"])
def resumen(materia: Optional[str] = None):
    """Ultimos quices, conceptos flojos y calibracion."""
    return fn_escalar("resumen_practica", {"materia_id": "uuid"}, materia_id=resolver_materia(materia))


@router.get("/practica/quices/{quiz_id}", tags=["practica"])
def quiz(quiz_id: UUID):
    q = una("select ver_quiz(%s) as r", (quiz_id,))["r"]
    if not q:
        raise HTTPException(404, "No existe ese quiz.")
    return q


@router.delete("/practica/quices/{quiz_id}", tags=["practica"])
def borrar_quiz(quiz_id: UUID):
    if not filas("delete from quices where id = %s returning id", (quiz_id,)):
        raise HTTPException(404, "No existe ese quiz.")
    return {"ok": True, "mensaje": "Quiz eliminado. Las tarjetas que dejo siguen en tu repaso."}


class Respuesta(BaseModel):
    opcion: int
    confianza: Optional[int] = None


@router.post("/practica/preguntas/{pregunta_id}/responder", tags=["practica"])
def responder(pregunta_id: UUID, r: Respuesta):
    return una("select responder_pregunta(%s, %s, %s) as r",
               (pregunta_id, r.opcion, r.confianza))["r"]


@router.post("/practica/preguntas/{pregunta_id}/solucion", tags=["practica"])
def revelar(pregunta_id: UUID):
    return una("select revelar_pregunta(%s) as r", (pregunta_id,))["r"]


@router.post("/practica/quices/{quiz_id}/terminar", tags=["practica"])
def terminar(quiz_id: UUID):
    return una("select terminar_quiz(%s) as r", (quiz_id,))["r"]


class EnPapel(BaseModel):
    confianza: Optional[int] = Field(None, ge=1, le=3)
    salio: Optional[bool] = None             # sin el: "ya lo hice, muestrame la solucion"


@router.post("/practica/preguntas/{pregunta_id}/papel", tags=["practica"])
def papel(pregunta_id: UUID, p: EnPapel):
    """Un problema resuelto en papel: lo compara el estudiante, sin modelo."""
    return una("select en_papel(%s, %s, %s) as r", (pregunta_id, p.confianza, p.salio))["r"]


@router.get("/practica/ruta", tags=["practica"])
def ruta():
    """Por donde va cada materia: entiende, resuelve, mezcla, simula y corrige."""
    return una("select ruta_de_estudio() as r")["r"]


@router.get("/practica/ejemplo", tags=["practica"])
def ejemplo(materia: str, tema: Optional[UUID] = None, sin: list[UUID] = Query([], max_length=50)):
    """Un ejercicio de parcial ya resuelto, para estudiarlo por pasos."""
    m = resolver_materia(materia)
    if not m:
        raise HTTPException(404, "No existe esa materia.")
    return una("select ejemplo_de_banco(%s, %s, %s::uuid[]) as r", (m, tema, sin))["r"]


@router.get("/practica/banco", tags=["practica"])
def banco(materia: str):
    """Que temas salen mas en los parciales viejos de una materia y que ejercicios hay para practicar."""
    return fn_escalar("banco_de", {"materia_id": "uuid"}, materia_id=resolver_materia(materia))


class PedidoBanco(BaseModel):
    materia: str = Field(..., max_length=80)
    corte: Optional[str] = Field(None, max_length=200)
    tema: Optional[UUID] = None
    material: Optional[UUID] = None        # un parcial completo, en su orden
    cuantos: int = Field(8, ge=1, le=20)
    problemas: bool = False                # solo los de desarrollo
    sin: Optional[UUID] = None             # el que acaba de ver resuelto


@router.post("/practica/banco", tags=["practica"])
def practicar_banco(p: PedidoBanco):
    """Una practica con ejercicios reales. No llama a ningun modelo: sale al instante."""
    materia = resolver_materia(p.materia)
    if not materia:
        raise HTTPException(404, "No existe esa materia.")
    return una("select quiz_de_banco(%s, %s, %s, %s, %s, %s, %s) as r",
               (materia, p.corte, p.tema, p.material, p.cuantos, p.problemas, p.sin))["r"]


# =============================================================
# Solo para el agente
# =============================================================

def _alcance(clase, tarea, tema, materia, flojos, punto=None, nivel=None, ubicar=False, varios=None) -> dict:
    """De que va el quiz: materia, titulo y temas."""
    if varios:                                   # los que diga quien llama, todos de una materia
        temas = filas("""select id, nombre from temas where id = any(%(t)s::uuid[])
                         and materia_id = (select materia_id from temas where id = (%(t)s::uuid[])[1])
                         order by array_position(%(t)s::uuid[], id)""", {"t": varios})
        a = una("""select m.id as materia_id, m.nombre as materia, m.codigo, m.nombre as titulo
                   from temas t join materias m on m.id = t.materia_id where t.id = %s""", (varios[0],))
    elif ubicar or nivel:                        # del mapa: un nivel, o los temas que mas dicen de lo que ya sabes
        a = una("""select m.id as materia_id, n.nivel_id, m.nombre as materia, m.codigo,
                          coalesce(n.nombre, m.nombre) as titulo
                   from materias m left join niveles_de(m.id) n on n.nivel_id = %(n)s
                   where m.id = coalesce((select materia_id from niveles where id = %(n)s),
                     -- El mapa tambien muestra materias de otros semestres, que resolver_materia no mira.
                     (select x.id from materias x join semestres s on s.id = x.semestre_id
                      where x.codigo = upper(btrim(%(m)s)) order by s.activo desc, s.fecha_inicio desc limit 1),
                     resolver_materia(%(m)s))""",
                {"n": nivel, "m": materia})
        temas = [] if not a else filas(
            "select tema_id as id, tema as nombre from temas_para_ubicar(%s, %s)", (a["materia_id"], nivel)) if ubicar else filas(
            """select t.id, t.nombre from temas t join estado_temas(t.materia_id) e on e.tema_id = t.id
               where t.nivel_id = %s order by (e.recuerda is not null)::int + (e.aplica is not null)::int, random()""", (nivel,))
        if a and not temas:
            raise HTTPException(404, "Ya tienes respuestas de todos los temas: no hay nada que ubicar." if ubicar
                                else "Ese nivel todavía no tiene temas.")
    elif clase:
        a = una("""select sc.materia_id, sc.id as sesion_clase_id, m.nombre as materia, m.codigo,
                          coalesce(sc.tema_principal, 'Clase') || ' (' || to_char(sc.fecha, 'DD/MM') || ')' as titulo
                   from sesiones_clase sc join materias m on m.id = sc.materia_id
                   where sc.id = %s""", (clase,))
        temas = filas("""select te.id, te.nombre from sesion_temas st join temas te on te.id = st.tema_id
                         where st.sesion_clase_id = %s""", (clase,))
    elif tarea:
        a = una("""select t.materia_id, t.id as tarea_id, m.nombre as materia, m.codigo, t.titulo
                   from tareas t join materias m on m.id = t.materia_id where t.id = %s""", (tarea,))
        temas = filas("select tema_id as id, tema as nombre from temas_del_examen(%s)", (tarea,))
    elif tema:
        a = una("""select te.materia_id, te.id as tema_id, m.nombre as materia, m.codigo, te.nombre as titulo
                   from temas te join materias m on m.id = te.materia_id where te.id = %s""", (tema,))
        temas = [{"id": tema, "nombre": a["titulo"]}] if a else []
    elif punto:                                  # del programa: un punto, o el titulo de una unidad
        a = una("""select p.materia_id, m.nombre as materia, m.codigo, p.nombre as titulo
                   from programa_puntos p join materias m on m.id = p.materia_id where p.id = %s""", (punto,))
        temas = filas("""select te.id, te.nombre from programa_puntos p
                         join programa_puntos x on x.materia_id = p.materia_id and x.unidad = p.unidad
                                               and (p.orden = 0 or x.id = p.id)
                         join tema_puntos tp on tp.punto_id = x.id join temas te on te.id = tp.tema_id
                         where p.id = %s group by te.id, te.nombre order by min(x.orden), te.nombre""", (punto,))
        if a and not temas:
            raise HTTPException(404, f'De "{a["titulo"]}" todavía no hay clases: no hay de dónde preguntar.')
    else:
        a = una("""select id as materia_id, nombre as materia, codigo, nombre as titulo
                   from materias where id = %s""", (resolver_materia(materia),))
        if a and flojos:
            a["titulo"] = "Lo que te falla"
            temas = filas("""select te.id, te.nombre from v_conceptos c join temas te on te.id = c.tema_id
                             where c.flojo and c.materia_id = %s
                             group by te.id, te.nombre order by max(c.ultima_vez) desc""", (a["materia_id"],))
        elif a:
            # Sin tema: los menos dominados, y entre iguales, al azar.
            temas = filas("""select tema_id as id, tema as nombre from v_dominio_temas
                             where materia_id = %s and clases > 0
                             order by coalesce(dominio, 0), random()""", (a["materia_id"],))
    if not a:
        raise HTTPException(404, "No encontre de que hacer el quiz: revisa la clase, el tema o la materia.")
    if (tarea or punto) and len(temas) > MAX_TEMAS:
        # Un examen o una unidad cubren todo su alcance: temas repartidos, no solo los primeros.
        paso = len(temas) / MAX_TEMAS
        inicio = random.random() * paso
        temas = [temas[int(inicio + k * paso)] for k in range(MAX_TEMAS)]
    return {**a, "temas": temas[:MAX_TEMAS]}


@router.get("/interno/practica/material", tags=["practica"])
def material(clase: Optional[UUID] = None, tarea: Optional[UUID] = None, tema: Optional[UUID] = None,
             materia: Optional[str] = None, punto: Optional[UUID] = None, nivel: Optional[UUID] = None,
             temas: list[UUID] = Query([], max_length=MAX_TEMAS),
             flojos: bool = False, ubicar: bool = False, max_temas: int = Query(MAX_TEMAS, ge=1, le=MAX_TEMAS),
             max_palabras: int = Query(6000, ge=500, le=30000)):
    """
    De donde salen las preguntas: los fragmentos de clase y de materiales
    mas cercanos a cada tema, por turnos para que ninguno se quede sin
    material, y aparte los parciales viejos como muestra de formato.
    """
    a = _alcance(clase, tarea, tema, materia, flojos, punto, nivel, ubicar, temas)
    a["temas"] = a["temas"][:max_temas]
    ids = [t["id"] for t in a["temas"]]
    # Con uno o dos temas caben mas fragmentos: los mas cercanos suelen ser la introduccion.
    pocos = len(ids) <= 2
    p = {"ids": ids, "m": a["materia_id"], "clase": clase, "de_clase": 16 if pocos else 8, "de_material": 14 if pocos else 5}
    candidatos = filas("""
        select * from (
          select te.id as tema, 'clase' as de, k.id, k.texto, k.fecha::text as nombre, k.clase as clase,
                 k.inicio_seg, null::uuid as material, null::int as pagina, null as extension,
                 row_number() over (partition by te.id order by k.d) as rk
          from temas te cross join lateral (
            select c.id, c.texto, sc.fecha, sc.id as clase, c.inicio_seg, c.embedding <=> te.embedding as d
            from transcripcion_chunks c
            join transcripciones t on t.id = c.transcripcion_id
            join sesiones_clase sc on sc.id = t.sesion_clase_id
            where sc.materia_id = %(m)s and (%(clase)s::uuid is null or sc.id = %(clase)s)
            order by d limit %(de_clase)s) k
          where te.id = any(%(ids)s) and te.embedding is not null
          union all
          select te.id, 'material', k.id, k.texto, k.titulo, null, null, k.material_id, k.pagina, k.extension,
                 row_number() over (partition by te.id order by k.d)
          from temas te cross join lateral (
            select c.id, c.texto, mt.titulo, c.material_id, c.pagina, mt.extension,
                   c.embedding <=> te.embedding as d
            from material_chunks c join materiales mt on mt.id = c.material_id
            where mt.materia_id = %(m)s and mt.tipo in ('diapositivas', 'taller', 'documento', 'libro', 'articulo')
            order by d limit %(de_material)s) k
          where te.id = any(%(ids)s) and te.embedding is not null) x
        order by rk, de, tema""", p) if ids else []
    if not candidatos and clase:             # clase sin temas extraidos: repartidos por toda la clase
        candidatos = filas("""
            select 'clase' as de, c.id, c.texto, sc.fecha::text as nombre, sc.id as clase, c.inicio_seg,
                   null as material, null as pagina, null as extension
            from transcripcion_chunks c join transcripciones t on t.id = c.transcripcion_id
            join sesiones_clase sc on sc.id = t.sesion_clase_id
            where sc.id = %s order by c.orden %% 5, c.orden""", (clase,))

    vistos, textos, elegidos, palabras = set(), set(), [], 0
    for c in candidatos:
        n = len(c["texto"].split())
        if c["id"] in vistos or c["texto"] in textos or palabras + n > max_palabras:
            continue
        vistos.add(c["id"])
        textos.add(c["texto"])
        palabras += n
        if c["de"] == "clase":
            minuto = f", minuto {c['inicio_seg'] // 60}" if c["inicio_seg"] is not None else ""
            fuente = f"Clase del {c['nombre']}{minuto}"
        else:
            unidad = {"pptx": "diapositiva", "ppt": "diapositiva", "xlsx": "hoja", "drawio": "hoja", "ipynb": "celda",
                      "circ": "circuito", **dict.fromkeys(("sql", "py", "s", "asm", "vhd", "vhdl", "c", "java", "m"), "linea")}.get(c["extension"], "pagina")
            fuente = c["nombre"] + (f", {unidad} {c['pagina']}" if c["pagina"] is not None else "")
        elegidos.append({"texto": c["texto"], "fuente": fuente, "fuente_clase": c["clase"],
                         "fuente_seg": c["inicio_seg"], "fuente_material": c["material"],
                         "fuente_pagina": c["pagina"]})

    parciales, tope = [], max_palabras // 4
    for c in filas("""
            select distinct on (md5(c.texto)) c.texto, mt.titulo,
                   (select min(c.embedding <=> te.embedding) from temas te where te.id = any(%(ids)s)) as d
            from material_chunks c join materiales mt on mt.id = c.material_id
            where mt.materia_id = %(m)s and mt.tipo = 'evaluacion'""", p):
        parciales.append(c)
    parciales.sort(key=lambda c: c["d"] if c["d"] is not None else 9)
    muestra = []
    for c in parciales[:8]:
        n = len(c["texto"].split())
        if tope - n < 0:
            break
        tope -= n
        muestra.append({"titulo": c["titulo"], "texto": c["texto"]})

    return {**a, "fragmentos": elegidos, "parciales": muestra, "palabras": palabras,
            "flojos": filas("""select concepto, tema, ultima_pregunta from v_conceptos
                               where flojo and materia_id = %(m)s
                                 and (%(libre)s or tema_id = any(%(ids)s))
                               order by ultima_vez desc limit 10""", {**p, "libre": flojos or not ids}),
            "ya_preguntado": [x["enunciado"][:200] for x in filas("""
                select p.enunciado from preguntas p join quices q on q.id = p.quiz_id
                where q.materia_id = %(m)s and (p.tema_id = any(%(ids)s) or q.sesion_clase_id = %(clase)s)
                order by q.creado_en desc limit 25""", p)]}


@router.post("/interno/practica/quices", tags=["practica"])
def guardar(q: dict):
    return una("select guardar_quiz(%s) as r", (Jsonb(q),))["r"]


@router.get("/interno/practica/preguntas/{pregunta_id}", tags=["practica"])
def pregunta_completa(pregunta_id: UUID):
    p = una("""select p.id, p.tipo, p.enunciado, p.solucion, p.concepto, p.intentos, p.rubrica, te.nombre as tema,
                      p.respondida_en is not null as cerrada, m.nombre as materia
               from preguntas p join quices q on q.id = p.quiz_id
               join materias m on m.id = q.materia_id left join temas te on te.id = p.tema_id where p.id = %s""", (pregunta_id,))
    if not p:
        raise HTTPException(404, "No existe esa pregunta.")
    return p


class Intento(BaseModel):
    texto: str = Field(..., min_length=1, max_length=6000)
    ok: bool
    comentario: str
    confianza: Optional[int] = None
    detalle: Optional[dict] = None         # de una explicacion: cuantas ideas trae y donde se vio la que falta


@router.post("/interno/practica/preguntas/{pregunta_id}/intento", tags=["practica"])
def intento(pregunta_id: UUID, i: Intento):
    return una("select registrar_intento(%s, %s, %s, %s, %s, %s) as r",
               (pregunta_id, i.texto, i.ok, i.comentario, i.confianza, Jsonb(i.detalle) if i.detalle else None))["r"]
