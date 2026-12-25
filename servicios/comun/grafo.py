"""
Grafo de prerrequisitos en Neo4j (servicio "grafo").

Reparto de datos entre los dos motores:

  PostgreSQL  es el dueno de los temas (nombre, materia, clases, repaso).
  Neo4j       tiene un nodo (:Tema {id, nombre, materia}) por tema, con el
              MISMO id, y es el dueno de esto:

    (:Tema)-[:REQUIERE {por_que, fuente, modelo, creado_en}]->(:Tema)
        "para entender el primero necesitas el segundo", dentro de una
        materia o entre materias. fuente: semilla | nube | local | manual
    (:Tema {revisado: true})
        ya se le buscaron prerrequisitos, aunque no tenga ninguno (un
        tema base no requiere nada).

Lo que se le pregunta al grafo, y que en SQL seria un recorrido
recursivo o un algoritmo que la base no trae:

    ruta()     todos los prerrequisitos de un tema, a cualquier
               profundidad, en el orden en que conviene estudiarlos
    clave()    PageRank (Graph Data Science): los temas que sostienen a
               mas temas, directa o indirectamente
    bloques()  Louvain: grupos de temas muy conectados entre si, aunque
               sean de materias distintas

Los nodos siguen a los temas por la tabla grafo_cola (12_grafo.sql),
que llena un trigger. Al reves, copiar_relaciones() deja en Postgres
(tema_requiere) que tema necesita cual, para que el planificador ordene
el estudio aunque Neo4j este apagado. Se usa la Query API HTTP de Neo4j:
no hace falta el driver.
"""

import os
import re
import unicodedata
import uuid

import httpx

URL = os.environ.get("NEO4J_URL", "http://grafo:7474").rstrip("/")
USUARIO = os.environ.get("NEO4J_USER", "neo4j")
CLAVE = os.environ.get("NEO4J_PASSWORD", "")
PROFUNDIDAD = 12            # tope de saltos en los recorridos
FUENTES = ("semilla", "nube", "local", "manual")


class GrafoNoDisponible(RuntimeError):
    """Neo4j no responde o rechaza la clave. El resto del sistema sigue."""


def cypher(consulta: str, **params) -> list[dict]:
    try:
        r = httpx.post(f"{URL}/db/neo4j/query/v2", auth=(USUARIO, CLAVE),
                       json={"statement": consulta, "parameters": params}, timeout=60)
    except httpx.HTTPError as e:
        raise GrafoNoDisponible("El grafo (Neo4j) no responde. Levantalo con: "
                                "docker compose up -d grafo") from e
    if r.status_code == 401:
        raise GrafoNoDisponible("Neo4j rechazo la clave: NEO4J_PASSWORD en .env debe ser la "
                                "misma con la que se creo el volumen agente_grafo.")
    if r.status_code >= 400:
        raise RuntimeError(f"Neo4j rechazo la consulta ({r.status_code}): {r.text[:400]}")
    d = r.json().get("data", {})
    return [dict(zip(d.get("fields", []), fila)) for fila in d.get("values", [])]


def normalizar(s: str) -> str:
    s = unicodedata.normalize("NFKD", (s or "").lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    return re.sub(r"\s+", " ", s).strip()


# =============================================================
# Sincronizacion de nodos desde PostgreSQL
# =============================================================

SQL_TEMAS = """
    select te.id::text as id, te.nombre, m.codigo as materia, s.nombre as semestre,
           s.activo
    from temas te
    join materias  m on m.id = te.materia_id
    join semestres s on s.id = m.semestre_id
"""


def preparar() -> None:
    cypher("CREATE CONSTRAINT tema_id IF NOT EXISTS FOR (t:Tema) REQUIRE t.id IS UNIQUE")


def _subir(temas: list[dict]) -> None:
    if temas:
        cypher("""
            UNWIND $temas AS t
            MERGE (n:Tema {id: t.id})
            SET n.nombre = t.nombre, n.materia = t.materia, n.semestre = t.semestre""",
               temas=[{k: t[k] for k in ("id", "nombre", "materia", "semestre")} for t in temas])


def sincronizar(conn, completo: bool = False) -> dict:
    """
    Aplica la cola de cambios de temas al grafo, dentro de una transaccion:
    si Neo4j falla, las filas de la cola no se borran y se reintentan.
    completo=True sube todos los temas y borra los nodos sin tema.
    """
    with conn.transaction():
        if completo:
            cola = conn.execute("select id from grafo_cola for update").fetchall()
            temas = conn.execute(SQL_TEMAS).fetchall()
            preparar()
            _subir(temas)
            borrados = cypher("""
                MATCH (n:Tema) WHERE NOT n.id IN $ids
                WITH n, n.id AS id DETACH DELETE n RETURN count(id) AS n""",
                              ids=[t["id"] for t in temas])[0]["n"]
        else:
            cola = conn.execute("""
                select id, tema_id::text as tema_id from grafo_cola
                order by id limit 500 for update skip locked""").fetchall()
            if not cola:
                return {"temas": 0, "borrados": 0}
            ids = sorted({c["tema_id"] for c in cola})
            temas = conn.execute(SQL_TEMAS + " where te.id = any(%s::uuid[])", (ids,)).fetchall()
            _subir(temas)
            muertos = sorted(set(ids) - {t["id"] for t in temas})
            borrados = 0
            if muertos:
                borrados = cypher("""
                    MATCH (n:Tema) WHERE n.id IN $ids
                    WITH n, n.id AS id DETACH DELETE n RETURN count(id) AS n""",
                                  ids=muertos)[0]["n"]
        if cola:
            conn.execute("delete from grafo_cola where id = any(%s)", ([c["id"] for c in cola],))
    return {"temas": len(temas), "borrados": borrados}


# =============================================================
# Relaciones REQUIERE
# =============================================================

def _ciclo(aristas: list[tuple[str, str]]) -> list[str] | None:
    """Un ciclo en el grafo dirigido (lista de ids), o None si es aciclico."""
    sig: dict[str, list[str]] = {}
    for a, b in aristas:
        sig.setdefault(a, []).append(b)
    estado: dict[str, int] = {}          # 1 = en la pila, 2 = terminado
    pila: list[str] = []

    def visitar(n: str) -> list[str] | None:
        estado[n] = 1
        pila.append(n)
        for m in sig.get(n, []):
            if estado.get(m) == 1:
                return pila[pila.index(m):] + [m]
            if m not in estado:
                c = visitar(m)
                if c:
                    return c
        pila.pop()
        estado[n] = 2
        return None

    for n in list(sig):
        if n not in estado:
            c = visitar(n)
            if c:
                return c
    return None


def crearia_ciclo(a: str, b: str) -> bool:
    """Agregar a -REQUIERE-> b cierra un ciclo si a ya se alcanza desde b."""
    f = cypher(f"""
        MATCH (a:Tema {{id: $a}}), (b:Tema {{id: $b}})
        RETURN EXISTS {{ (b)-[:REQUIERE*0..{PROFUNDIDAD}]->(a) }} AS ciclo""", a=a, b=b)
    return bool(f and f[0]["ciclo"])


def guardar_relaciones(rels: list[dict]) -> int:
    """rels: [{a, b, por_que, fuente, modelo}]. Idempotente (MERGE)."""
    if not rels:
        return 0
    return cypher("""
        UNWIND $rels AS r
        MATCH (a:Tema {id: r.a}), (b:Tema {id: r.b})
        MERGE (a)-[q:REQUIERE]->(b)
          ON CREATE SET q.creado_en = datetime(), q.fuente = r.fuente, q.modelo = r.modelo
        SET q.por_que = coalesce(r.por_que, q.por_que)
        RETURN count(q) AS n""", rels=rels)[0]["n"]


def marcar_revisados(ids: list[str], quien: str) -> None:
    if ids:
        cypher("""
            UNWIND $ids AS id MATCH (t:Tema {id: id})
            SET t.revisado = true, t.revisado_por = coalesce(t.revisado_por, $quien)""",
               ids=ids, quien=quien)


def borrar_relacion(a: str, b: str) -> int:
    return cypher("""
        MATCH (:Tema {id: $a})-[q:REQUIERE]->(:Tema {id: $b})
        WITH q, 1 AS uno DELETE q RETURN count(uno) AS n""", a=a, b=b)[0]["n"]


def unir(queda: str, sobra: str) -> int:
    """
    Pasa a un tema las relaciones de otro que va a desaparecer. Si A ya
    llegaba a B por otro camino, unirlos cerraria un ciclo: esa relacion
    no pasa. El nodo que sobra lo borra despues la cola de cambios.
    """
    todas = cypher("""
        MATCH (a:Tema)-[q:REQUIERE]->(b:Tema)
        RETURN a.id AS a, b.id AS b, q.por_que AS por_que, q.fuente AS fuente, q.modelo AS modelo""")
    quedan = [(r["a"], r["b"]) for r in todas if sobra not in (r["a"], r["b"])]
    pasan = []
    for r in todas:
        if sobra in (r["a"], r["b"]):
            r = {**r, "a": queda if r["a"] == sobra else r["a"], "b": queda if r["b"] == sobra else r["b"]}
            par = (r["a"], r["b"])
            if par[0] != par[1] and par not in quedan and not _ciclo(quedan + [par]):
                quedan.append(par)
                pasan.append(r)
    return guardar_relaciones(pasan)


def copiar_relaciones(conn) -> int:
    """Deja tema_requiere igual a lo que hay en el grafo. Va despues de cada cambio."""
    rels = cypher("MATCH (a:Tema)-[:REQUIERE]->(b:Tema) RETURN a.id AS a, b.id AS b")
    p = {"a": [r["a"] for r in rels], "b": [r["b"] for r in rels]}
    with conn.transaction():
        conn.execute("""
            delete from tema_requiere t
            where not exists (select 1 from unnest(%(a)s::uuid[], %(b)s::uuid[]) r(a, b)
                              where r.a = t.tema_id and r.b = t.requiere_id)""", p)
        conn.execute("""
            insert into tema_requiere (tema_id, requiere_id)
            select r.a, r.b from unnest(%(a)s::uuid[], %(b)s::uuid[]) r(a, b)
            join temas x on x.id = r.a
            join temas y on y.id = r.b
            on conflict do nothing""", p)
    return len(rels)


def cargar(conn, data: dict, fuente: str = "semilla") -> dict:
    """
    Carga un archivo como grafo/prerrequisitos.json (o un respaldo hecho con
    exportar()). Los temas se buscan por materia y nombre, sin tildes ni
    mayusculas, para que sirva en cualquier base (los ids cambian). Rechaza
    el archivo entero si, junto con lo que ya hay, formaria un ciclo.
    """
    indice: dict[tuple[str, str], str] = {}
    for t in conn.execute(SQL_TEMAS + " order by s.activo").fetchall():   # el activo gana
        indice[(t["materia"], normalizar(t["nombre"]))] = t["id"]
    nombres = {v: f"{m}: {n}" for (m, n), v in indice.items()}

    rels, revisados, faltan = [], [], []
    for materia, temas in data.items():
        if materia.startswith("_"):
            continue
        for tema, reqs in temas.items():
            a = indice.get((materia, normalizar(tema)))
            if not a:
                faltan.append(f"{materia}: {tema}")
                continue
            revisados.append(a)
            for req in reqs:
                ref = req[0]
                m2, t2 = ref.split(":", 1) if re.match(r"^[A-Z]{3}\d{4}:", ref) else (materia, ref)
                b = indice.get((m2, normalizar(t2)))
                if not b:
                    faltan.append(f"{m2}: {t2} (prerrequisito de {tema})")
                    continue
                rels.append({"a": a, "b": b, "por_que": req[1] if len(req) > 1 else None,
                             "fuente": req[2] if len(req) > 2 and req[2] else fuente,
                             "modelo": req[3] if len(req) > 3 else None})

    existentes = cypher("MATCH (a:Tema)-[:REQUIERE]->(b:Tema) RETURN a.id AS a, b.id AS b")
    ciclo = _ciclo([(r["a"], r["b"]) for r in rels] + [(e["a"], e["b"]) for e in existentes])
    if ciclo:
        raise ValueError("Las relaciones forman un ciclo: " +
                         " -> ".join(nombres.get(i, i) for i in ciclo))
    n = guardar_relaciones(rels)
    marcar_revisados(revisados, fuente)
    copiar_relaciones(conn)
    return {"relaciones": n, "revisados": len(revisados), "faltan": faltan}


def exportar() -> dict:
    """Todo lo propio del grafo, en el mismo formato que cargar()."""
    filas = cypher("""
        MATCH (t:Tema) WHERE t.revisado OR (t)-[:REQUIERE]->()
        OPTIONAL MATCH (t)-[q:REQUIERE]->(b:Tema)
        WITH t, collect(CASE WHEN b IS NULL THEN null ELSE
               [CASE WHEN b.materia = t.materia THEN b.nombre ELSE b.materia + ':' + b.nombre END,
                q.por_que, q.fuente, q.modelo] END) AS reqs
        RETURN t.materia AS materia, t.nombre AS tema, reqs
        ORDER BY materia, tema""")
    out: dict = {"_formato": "Respaldo del grafo de prerrequisitos (cli grafo exportar). "
                             "Se carga con: cli grafo cargar --archivo ESTE_ARCHIVO"}
    for f in filas:
        out.setdefault(f["materia"], {})[f["tema"]] = f["reqs"]
    return out


# =============================================================
# Consultas
# =============================================================

def ruta(tema_id: str) -> dict | None:
    """Prerrequisitos de un tema a cualquier profundidad, y lo que desbloquea."""
    f = cypher(f"""
        MATCH (t:Tema {{id: $id}})
        OPTIONAL MATCH p = (t)-[:REQUIERE*1..{PROFUNDIDAD}]->(pre:Tema)
        WITH t, pre, max(length(p)) AS nivel
        WITH t, collect(CASE WHEN pre IS NULL THEN null ELSE
               {{id: pre.id, tema: pre.nombre, materia: pre.materia, nivel: nivel}} END) AS ruta
        OPTIONAL MATCH (t)-[q:REQUIERE]->(d:Tema)
        WITH t, ruta, collect(CASE WHEN d IS NULL THEN null ELSE
               {{id: d.id, por_que: q.por_que, fuente: q.fuente}} END) AS directos
        OPTIONAL MATCH (s:Tema)-[:REQUIERE]->(t)
        RETURN t.nombre AS tema, t.materia AS materia, coalesce(t.revisado, false) AS revisado,
               ruta, directos,
               collect(CASE WHEN s IS NULL THEN null ELSE
                 {{tema: s.nombre, materia: s.materia}} END) AS desbloquea""", id=tema_id)
    if not f:
        return None
    f = f[0]
    directos = {d["id"]: d for d in f.pop("directos")}
    for p in f["ruta"]:
        d = directos.get(p["id"])
        p["directo"] = d is not None
        p["por_que"] = d["por_que"] if d else None
        p["fuente"] = d["fuente"] if d else None
    # Primero lo mas profundo: es lo que hay que entender antes que todo.
    f["ruta"].sort(key=lambda p: (-p["nivel"], p["materia"], p["tema"]))
    return f


def orden_para(ids: list[str]) -> list[dict]:
    """Los temas dados y todos sus prerrequisitos, en orden de estudio."""
    if not ids:
        return []
    filas = cypher(f"""
        MATCH (t:Tema) WHERE t.id IN $ids
        MATCH p = (t)-[:REQUIERE*0..{PROFUNDIDAD}]->(pre:Tema)
        WITH pre, max(length(p)) AS nivel
        RETURN pre.id AS id, pre.nombre AS tema, pre.materia AS materia, nivel""", ids=ids)
    entra = set(ids)
    for f in filas:
        f["en_la_evaluacion"] = f["id"] in entra
    filas.sort(key=lambda f: (-f["nivel"], not f["en_la_evaluacion"], f["materia"], f["tema"]))
    return filas


def _proyectar(dirigido: bool = True, materia: str | None = None) -> str | None:
    """Proyecta el grafo REQUIERE en memoria (GDS), entero o solo el de una
    materia. None si no hay relaciones."""
    nombre = f"g_{uuid.uuid4().hex[:12]}"
    config = "" if dirigido else ", {}, {undirectedRelationshipTypes: ['*']}"
    f = cypher(f"""
        MATCH (a:Tema)-[:REQUIERE]->(b:Tema)
        WHERE $m IS NULL OR (a.materia = $m AND b.materia = $m)
        WITH gds.graph.project($g, a, b{config}) AS g
        RETURN g.nodeCount AS n""", g=nombre, m=materia)
    return nombre if f and f[0]["n"] else None


def _soltar(nombre: str) -> None:
    cypher("CALL gds.graph.drop($g, false) YIELD graphName RETURN graphName", g=nombre)


def puntajes() -> dict[str, float]:
    """PageRank de cada tema. Las relaciones van de un tema a lo que requiere,
    asi que el puntaje se acumula en los temas de los que depende mucho."""
    g = _proyectar(dirigido=True)
    if not g:
        return {}
    try:
        filas = cypher("""
            CALL gds.pageRank.stream($g) YIELD nodeId, score
            RETURN gds.util.asNode(nodeId).id AS id, score""", g=g)
    finally:
        _soltar(g)
    return {f["id"]: f["score"] for f in filas}


def comunidades(materia: str | None = None) -> dict[str, int]:
    """Louvain sobre el grafo sin direccion: id de tema -> numero de bloque.
    Con materia, los bloques son dentro del curso (sobre el grafo entero,
    cada materia sale como un solo bloque y no dice nada)."""
    g = _proyectar(dirigido=False, materia=materia)
    if not g:
        return {}
    try:
        filas = cypher("""
            CALL gds.louvain.stream($g) YIELD nodeId, communityId
            RETURN gds.util.asNode(nodeId).id AS id, communityId AS bloque""", g=g)
    finally:
        _soltar(g)
    return {f["id"]: f["bloque"] for f in filas}


def clave(materia: str | None = None, limite: int = 10) -> list[dict]:
    pr = puntajes()
    if not pr:
        return []
    filas = cypher(f"""
        MATCH (t:Tema) WHERE t.id IN $ids AND ($materia IS NULL OR t.materia = $materia)
        OPTIONAL MATCH (t)<-[:REQUIERE*1..{PROFUNDIDAD}]-(d:Tema)
        RETURN t.id AS id, t.nombre AS tema, t.materia AS materia,
               count(DISTINCT d) AS sostiene""", ids=list(pr), materia=materia)
    for f in filas:
        f["puntaje"] = round(pr[f["id"]], 3)
    filas.sort(key=lambda f: (-f["puntaje"], -f["sostiene"]))
    return filas[:limite]


def bloques(materia: str | None = None) -> list[dict]:
    com = comunidades(materia)
    if not com:
        return []
    nodos = cypher("""
        MATCH (t:Tema) WHERE t.id IN $ids
        RETURN t.id AS id, t.nombre AS tema, t.materia AS materia""", ids=list(com))
    grupos: dict[int, list[dict]] = {}
    for n in nodos:
        grupos.setdefault(com[n["id"]], []).append(n)
    salida = []
    for temas in grupos.values():
        if len(temas) < 2 or (materia and not any(t["materia"] == materia for t in temas)):
            continue
        salida.append({"temas": sorted(t["tema"] for t in temas),
                       "materias": sorted({t["materia"] for t in temas}),
                       "tamano": len(temas)})
    salida.sort(key=lambda b: -b["tamano"])
    return salida


def mapa(materia: str) -> dict:
    """Lo que dibuja el panel: los temas de una materia, los de otras que se
    conectan con ellos, las relaciones, su PageRank y su bloque."""
    aristas = cypher("""
        MATCH (a:Tema)-[q:REQUIERE]->(b:Tema)
        WHERE a.materia = $m OR b.materia = $m
        RETURN a.id AS a, b.id AS b, q.por_que AS por_que, q.fuente AS fuente""", m=materia)
    ids = sorted({x for e in aristas for x in (e["a"], e["b"])})
    nodos = cypher("""
        MATCH (t:Tema) WHERE t.materia = $m OR t.id IN $ids
        RETURN t.id AS id, t.nombre AS tema, t.materia AS materia,
               coalesce(t.revisado, false) AS revisado""", m=materia, ids=ids)
    pr, com = puntajes(), comunidades(materia)
    for n in nodos:
        n["puntaje"] = round(pr.get(n["id"], 0), 3)
        n["bloque"] = com.get(n["id"])
    return {"materia": materia, "nodos": nodos, "aristas": aristas}


def resumen() -> dict:
    f = cypher("""
        MATCH (t:Tema)
        WITH count(t) AS temas, sum(CASE WHEN t.revisado THEN 1 ELSE 0 END) AS revisados
        OPTIONAL MATCH (a:Tema)-[q:REQUIERE]->(b:Tema)
        RETURN temas, revisados, count(q) AS relaciones,
               sum(CASE WHEN a.materia <> b.materia THEN 1 ELSE 0 END) AS entre_materias""")[0]
    f["por_fuente"] = {x["fuente"]: x["n"] for x in cypher("""
        MATCH ()-[q:REQUIERE]->() RETURN q.fuente AS fuente, count(*) AS n ORDER BY n DESC""")}
    f["pendientes"] = cypher("""
        MATCH (t:Tema) WHERE NOT coalesce(t.revisado, false)
        RETURN t.materia AS materia, t.nombre AS tema ORDER BY materia, tema""")
    return f
