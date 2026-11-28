"""
Grafo de conocimiento en Neo4j, proyectado desde PostgreSQL.

PostgreSQL sigue siendo la fuente de verdad: ahi estan las reglas, las
transacciones y la auditoria. El grafo es un modelo de LECTURA para las
preguntas que en SQL son joins encadenados o recursivos y en Cypher son
un camino:

    que entra en el parcial      (Tarea)-[:EVALUA]->(Tema)<-[:CUBRE]-(Clase)
    con que se conecta un tema   (Tema)<-[:CUBRE]-(Clase)-[:CUBRE]->(Tema)
    puentes entre materias       (Tema)-[:PUENTE]-(Tema)

Se reconstruye entero cada vez (son cientos de nodos, tarda segundos).
Asi no hay doble escritura ni forma de que quede desincronizado: si el
contenedor de Neo4j se pierde, "cli grafo" lo vuelve a generar.

Modelo:

    (Semestre)-[:OFRECE]->(Materia)-[:TIENE_TEMA]->(Tema)
    (Clase)-[:DE]->(Materia)        (Clase)-[:CUBRE]->(Tema)
    (Clase)-[:SIGUIENTE]->(Clase)                     linea de tiempo por materia
    (Tarea)-[:DE]->(Materia)        (Tarea)-[:SUBTAREA_DE]->(Tarea)
    (Tarea)-[:EVALUA]->(Tema)       temas vistos en las 5 semanas previas a la fecha
    (Material)-[:DE]->(Materia)
    (Tema)-[:PUENTE {explicacion}]->(Tema)   mismo concepto en materias DISTINTAS
                                             (candidatos por embeddings, validados por el LLM)

Usa la API HTTP de Neo4j (Query API v2): no hace falta instalar el driver.
"""

import os
import sys

import httpx

NEO4J_URL = os.environ.get("NEO4J_URL", "http://neo4j:7474").rstrip("/")
NEO4J_USER = os.environ.get("NEO4J_USER", "neo4j")
NEO4J_PASSWORD = os.environ.get("NEO4J_PASSWORD", "")

DIAS_EVALUA = 35      # ventana hacia atras para (Tarea)-[:EVALUA]->(Tema)


def cypher(consulta: str, **params) -> list[dict]:
    try:
        r = httpx.post(f"{NEO4J_URL}/db/neo4j/query/v2", auth=(NEO4J_USER, NEO4J_PASSWORD),
                       json={"statement": consulta, "parameters": params}, timeout=120)
    except httpx.HTTPError as e:
        sys.exit(f"Neo4j no responde en {NEO4J_URL} ({type(e).__name__}).\n"
                 f"Levantalo con: docker compose --profile grafo up -d")
    if r.status_code == 401:
        sys.exit("Neo4j rechazo la clave. NEO4J_PASSWORD en .env debe ser la misma con la que "
                 "se creo el volumen agente_neo4jdata.")
    if r.status_code >= 400:
        sys.exit(f"Neo4j rechazo la consulta ({r.status_code}): {r.text[:400]}")
    d = r.json().get("data", {})
    return [dict(zip(d.get("fields", []), fila)) for fila in d.get("values", [])]


def _filas(conn, sql, params=None) -> list[dict]:
    """Filas con uuid y fechas ya como texto, listas para viajar en JSON."""
    out = []
    for f in conn.execute(sql, params).fetchall():
        out.append({k: (v if v is None or isinstance(v, (int, float, bool, str)) else str(v))
                    for k, v in f.items()})
    return out


def _cargar(nombre: str, consulta: str, filas: list[dict]) -> None:
    for i in range(0, len(filas), 500):
        cypher(consulta, filas=filas[i:i + 500])
    print(f"  {nombre:28} {len(filas)}")


def construir(conn) -> None:
    print(f"Construyendo el grafo en {NEO4J_URL}")
    cypher("return 1 as ok")

    for etiqueta in ("Semestre", "Materia", "Tema", "Clase", "Tarea", "Material"):
        cypher(f"create constraint {etiqueta.lower()}_id if not exists "
               f"for (n:{etiqueta}) require n.id is unique")
    cypher("match (n) detach delete n")

    _cargar("semestres", """
        unwind $filas as f
        create (:Semestre {id: f.id, nombre: f.nombre, activo: f.activo})""",
            _filas(conn, "select id, nombre, activo from semestres"))

    _cargar("materias", """
        unwind $filas as f
        match (s:Semestre {id: f.semestre_id})
        create (s)-[:OFRECE]->(:Materia {id: f.id, codigo: f.codigo, nombre: f.nombre,
                                         profesor: f.profesor})""",
            _filas(conn, "select id, semestre_id, codigo, nombre, profesor from materias"))

    _cargar("temas", """
        unwind $filas as f
        match (m:Materia {id: f.materia_id})
        create (m)-[:TIENE_TEMA]->(:Tema {id: f.id, nombre: f.nombre,
                                          descripcion: f.descripcion})""",
            _filas(conn, "select id, materia_id, nombre, descripcion from temas"))

    _cargar("clases", """
        unwind $filas as f
        match (m:Materia {id: f.materia_id})
        create (:Clase {id: f.id, fecha: date(f.fecha), corte: f.corte,
                        tema_principal: f.tema_principal, resumen: f.resumen,
                        nombre: m.codigo + ' ' + f.fecha})-[:DE]->(m)""",
            _filas(conn, "select id, materia_id, fecha, corte, tema_principal, resumen "
                         "from sesiones_clase"))

    _cargar("clase CUBRE tema", """
        unwind $filas as f
        match (c:Clase {id: f.sesion_clase_id}), (t:Tema {id: f.tema_id})
        create (c)-[:CUBRE]->(t)""",
            _filas(conn, "select sesion_clase_id, tema_id from sesion_temas"))

    _cargar("clase SIGUIENTE clase", """
        unwind $filas as f
        match (a:Clase {id: f.anterior}), (b:Clase {id: f.siguiente})
        create (a)-[:SIGUIENTE]->(b)""",
            _filas(conn, """
                select anterior, id as siguiente from (
                  select id, lag(id) over (partition by materia_id
                                           order by fecha, hora_inicio nulls first) as anterior
                  from sesiones_clase) x
                where anterior is not null"""))

    _cargar("tareas", """
        unwind $filas as f
        create (t:Tarea {id: f.id, titulo: f.titulo, tipo: f.tipo, estado: f.estado,
                         nombre: f.titulo})
        set t.fecha_limite = case when f.fecha_limite is null then null
                                  else date(f.fecha_limite) end
        with t, f
        optional match (m:Materia {id: f.materia_id})
        foreach (_ in case when m is null then [] else [1] end | create (t)-[:DE]->(m))""",
            _filas(conn, f"""
                select id, materia_id, titulo, tipo, estado,
                       (fecha_limite at time zone tz_local())::date as fecha_limite
                from tareas where estado <> 'cancelada'"""))

    _cargar("tarea SUBTAREA_DE tarea", """
        unwind $filas as f
        match (h:Tarea {id: f.id}), (p:Tarea {id: f.parent_id})
        create (h)-[:SUBTAREA_DE]->(p)""",
            _filas(conn, "select id, parent_id from tareas "
                         "where parent_id is not null and estado <> 'cancelada'"))

    # Lo que entra en una evaluacion: los temas de su materia vistos en
    # clase durante las semanas anteriores a la fecha. Es una derivacion,
    # no un dato capturado, por eso vive en el grafo y no en una tabla.
    _cargar("tarea EVALUA tema", """
        unwind $filas as f
        match (ta:Tarea {id: f.tarea_id}), (t:Tema {id: f.tema_id})
        merge (ta)-[:EVALUA]->(t)""",
            _filas(conn, """
                select distinct t.id as tarea_id, st.tema_id
                from tareas t
                join sesiones_clase sc on sc.materia_id = t.materia_id
                 and sc.fecha <= (t.fecha_limite at time zone tz_local())::date
                 and sc.fecha >  (t.fecha_limite at time zone tz_local())::date - %s
                join sesion_temas st on st.sesion_clase_id = sc.id
                where t.estado <> 'cancelada' and t.fecha_limite is not null
                  and t.tipo in ('parcial','quiz','taller','exposicion','entrega','proyecto')
                union
                select id, tema_id from tareas
                where tema_id is not null and estado <> 'cancelada'""", (DIAS_EVALUA,)))

    _cargar("materiales", """
        unwind $filas as f
        match (m:Materia {id: f.materia_id})
        create (:Material {id: f.id, titulo: f.titulo, nombre: f.titulo, tipo: f.tipo,
                           corte: f.corte, ruta: f.ruta_archivo})-[:DE]->(m)""",
            _filas(conn, "select id, materia_id, titulo, tipo, corte, ruta_archivo "
                         "from materiales where materia_id is not null"))

    # Puentes entre materias: candidatos por embeddings (pgvector),
    # validados por el LLM y guardados en PostgreSQL (tema_puentes).
    _cargar("tema PUENTE tema", """
        unwind $filas as f
        match (a:Tema {id: f.tema_a}), (b:Tema {id: f.tema_b})
        merge (a)-[p:PUENTE]->(b) set p.explicacion = f.explicacion, p.score = f.similitud""",
            _filas(conn, "select tema_a, tema_b, explicacion, similitud::float8 as similitud "
                         "from tema_puentes where valido"))

    nodos = cypher("match (n) return count(n) as n")[0]["n"]
    aristas = cypher("match ()-[r]->() return count(r) as n")[0]["n"]
    print(f"\nGrafo listo: {nodos} nodos, {aristas} relaciones.")
    print("Miralo en http://localhost:7474 (usuario neo4j). Para empezar:")
    print("  MATCH (m:Materia)-[:TIENE_TEMA]->(t:Tema)<-[:CUBRE]-(c:Clase) RETURN m, t, c LIMIT 150")
    print("  MATCH p = (:Materia)-[:TIENE_TEMA]->(:Tema)-[:PUENTE]-(:Tema)<-[:TIENE_TEMA]-(:Materia) RETURN p")
