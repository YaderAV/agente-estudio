"""
Reparte los temas de una materia en los niveles del mapa (24_niveles.sql).

La regla, para una materia recien creada o una que va a mitad de semestre:

  - Una unidad del programa es un nivel, desde el primer dia y aunque no
    se haya visto nada. Un tema va a la unidad de sus puntos, y uno que
    no esta en el programa, al nivel con el que mas tiene que ver.
  - Sin programa hay un solo nivel, que crece con las clases. Si el
    programa llega despues, los temas pasan a sus unidades.
  - Un nivel que pasa de 14 temas se parte en grupos de unos 10, juntando
    los que se necesitan entre si (tema_requiere) y los que se parecen.
  - Un nivel superado no se toca, y un tema movido a mano tampoco.
  - Si se corrige el nombre de una unidad, sus niveles siguen siendo suyos.

Cambiar de nivel no le quita nada a un tema: sus pruebas son suyas.
Probado con las cinco materias de 2026-30, clase por clase: con programa
hubo unos 50 cambios de nivel en 200 temas; sin el, unos 20 en 50.
"""

from collections import Counter

TOPE, IDEAL, MINIMO = 14, 10, 4
PARECIDO = 0.3        # lo mas que pesa parecerse; necesitarse pesa 1

SUPERADO = """exists (select 1 from quices q where q.nivel_id = n.id and q.tipo = 'reto'
                      and q.terminado_en is not null and nota_quiz(q.id) >= 80)"""

# La unidad de un tema es donde tiene mas puntos.
UNIDAD = """(
    select u.id from tema_puntos tp join programa_puntos x on x.id = tp.punto_id
    join programa_puntos u on u.materia_id = x.materia_id and u.unidad = x.unidad and u.orden = 0
    where tp.tema_id = t.id group by u.id, u.unidad order by count(*) desc, u.unidad limit 1)"""

# Un tema fuera de su unidad: tiene puntos y ninguno es de la de su nivel. O
# no esta en el programa, y se quedo en un nivel de antes de que llegara.
FUERA = f"""
    select t.id from temas t join niveles n on n.id = t.nivel_id left join programa_puntos u on u.id = n.unidad_id
    where t.materia_id = %(m)s and not t.nivel_fijo and not {SUPERADO} and case
      when exists (select 1 from tema_puntos tp where tp.tema_id = t.id)
      then not exists (select 1 from tema_puntos tp join programa_puntos p on p.id = tp.punto_id
                       where tp.tema_id = t.id and p.unidad = u.unidad)
      else t.ubicado and u.id is null and exists (select 1 from programa_puntos p where p.materia_id = t.materia_id) end"""
GRANDES = f"""
    select n.id, n.unidad_id from niveles n where n.materia_id = %(m)s and not {SUPERADO}
      and (select count(*) from temas t where t.nivel_id = n.id) > {TOPE}"""
VACIOS = """
    select n.id from niveles n where n.materia_id = %(m)s and n.unidad_id is null
      and not exists (select 1 from temas t where t.nivel_id = n.id)"""
SIN_NIVEL = """
    select u.id from programa_puntos u where u.materia_id = %(m)s and u.orden = 0
      and not exists (select 1 from niveles n where n.unidad_id = u.id)"""

# Un nivel sin unidad pasa a ser el de la que tiene la mayoria de sus temas,
# si a esa le falta. Con varios candidatos entran todos solo cuando la unidad
# igual quedaria partida; si no, uno, y los demas temas se le unen.
ADOPTAR = f"""
    with c as (
        select n.id, x.unidad, count(*) as suyos, sum(count(*)) over (partition by n.id) as todos, {SUPERADO} as superado
        from niveles n join temas t on t.nivel_id = n.id cross join lateral (select {UNIDAD} as unidad) x
        where n.materia_id = %(m)s and n.unidad_id is null group by n.id, x.unidad
    ), d as (
        select *, row_number() over (partition by unidad order by superado desc, suyos desc, id) as va,
               sum(suyos) over (partition by unidad) as total
        from c where unidad in ({SIN_NIVEL}) and 2 * suyos > todos
    )
    update niveles n set unidad_id = d.unidad, nombre = case when n.a_mano or d.total > {TOPE} then n.nombre end
    from d where n.id = d.id and (d.va = 1 or d.superado or d.total > {TOPE})"""


def agrupar(ids: list, necesita: set, parecido: dict) -> list[list]:
    """
    Parte los temas en grupos de unos IDEAL y no mas de TOPE. Junta de a
    pares los que mas ganan (modularidad) y al final pule tema por tema.
    necesita: pares (a, b); parecido: {(a, b): coseno}, en los dos sentidos.
    """
    n = len(ids)
    if n <= TOPE:
        return [list(ids)]
    cos = [[parecido.get((a, b), 0.0) if a != b else 0.0 for b in ids] for a in ids]
    pares = [cos[i][j] for i in range(n) for j in range(i + 1, n)]
    media, alto = sum(pares) / len(pares), max(pares)
    w = [[PARECIDO * max(0.0, (c - media) / ((alto - media) or 1)) for c in fila] for fila in cos]
    for i, a in enumerate(ids):
        w[i][i] = 0.0
        for j, b in enumerate(ids):
            w[i][j] += ((a, b) in necesita) + ((b, a) in necesita)
    grado = [sum(f) for f in w]
    m2 = sum(grado) or 1

    grupos, entre, peso = [[i] for i in range(n)], [f[:] for f in w], grado[:]
    partes = max(2, round(n / IDEAL))
    while len(grupos) > partes:
        opciones = [(entre[i][j] / m2 - peso[i] * peso[j] / m2 ** 2, -i, -j)
                    for i in range(len(grupos)) for j in range(i + 1, len(grupos))
                    if len(grupos[i]) + len(grupos[j]) <= TOPE]
        if not opciones:
            break
        _, i, j = max(opciones)
        i, j = -i, -j
        grupos[i] += grupos[j]
        peso[i] += peso[j]
        for x in range(len(grupos)):
            entre[i][x] += entre[j][x]
            entre[x][i] = entre[i][x]
        for lista in (grupos, peso, entre, *entre):
            lista.pop(j)
    # Uno muy chico se pega al que mas lo quiere, si cabe.
    while len(grupos) > 2 and min(map(len, grupos)) < MINIMO:
        x = grupos.pop(min(range(len(grupos)), key=lambda k: len(grupos[k])))
        max(grupos, key=lambda g: (len(g) + len(x) <= TOPE, sum(w[a][b] for a in x for b in g) / len(g))).extend(x)

    de = {i: k for k, g in enumerate(grupos) for i in g}

    def gana(i, k):
        otros = [j for j in range(n) if de[j] == k and j != i]
        return sum(w[i][j] for j in otros) / m2 - grado[i] * sum(grado[j] for j in otros) / m2 ** 2

    for _ in range(20):
        cambio = False
        for i in range(n):
            tam = Counter(de.values())
            if tam[de[i]] <= MINIMO:
                continue
            k = max((k for k in range(len(grupos)) if k == de[i] or tam[k] < TOPE), key=lambda k: gana(i, k))
            if k != de[i] and gana(i, k) > gana(i, de[i]) + 1e-12:
                de[i], cambio = k, True
        if not cambio:
            break
    return [g for g in ([ids[i] for i in range(n) if de[i] == k] for k in range(len(grupos))) if g]


def _afin(tema, candidatos: dict, necesita: set, parecido: dict):
    """El nivel con mas relaciones con el tema; si empatan, el que mas se le parece."""
    def valor(nivel):
        temas = candidatos[nivel]
        cerca = sorted((parecido.get((tema, x), 0.0) for x in temas), reverse=True)[:3]
        return (sum(((tema, x) in necesita) + ((x, tema) in necesita) for x in temas),
                sum(cerca) / len(cerca) if cerca else 0.0)
    return max(candidatos, key=valor)


def al_dia(conn, materia_id) -> bool:
    """Acomoda lo que haya cambiado: temas, programa, niveles muy grandes. Casi siempre no hay nada."""
    p = {"m": materia_id}
    pendiente = conn.execute(f"""
        select exists (select 1 from temas where materia_id = %(m)s and nivel_id is null) or exists ({SIN_NIVEL})
            or exists ({FUERA}) or exists ({GRANDES}) or exists ({VACIOS}) as hay""", p).fetchone()["hay"]
    if not pendiente:
        return False
    with conn.transaction():
        # Dos pantallas abiertas a la vez no reparten lo mismo dos veces.
        conn.execute("select pg_advisory_xact_lock(hashtextextended('niveles:' || %(m)s::text, 0))", p)
        conn.execute(ADOPTAR, p)
        conn.execute(f"insert into niveles (materia_id, unidad_id) select %(m)s, x.id from ({SIN_NIVEL}) x", p)

        temas = conn.execute(f"""
            select t.id, t.nivel_id, t.nivel_id is null or t.id in ({FUERA}) as suelto, {UNIDAD} as unidad
            from temas t where t.materia_id = %(m)s
            order by (select min(sc.fecha) from sesion_temas st join sesiones_clase sc on sc.id = st.sesion_clase_id
                      where st.tema_id = t.id) nulls last, t.creado_en, t.id""", p).fetchall()
        necesita = {(r["a"], r["b"]) for r in conn.execute("""
            select r.tema_id as a, r.requiere_id as b from tema_requiere r
            join temas x on x.id = r.tema_id and x.materia_id = %(m)s join temas y on y.id = r.requiere_id and y.materia_id = %(m)s""", p)}
        parecido = {(r["a"], r["b"]): r["c"] for r in conn.execute("""
            select x.id as a, y.id as b, 1 - (x.embedding <=> y.embedding) as c from temas x
            join temas y on y.materia_id = x.materia_id and y.id <> x.id
            where x.materia_id = %(m)s and x.embedding is not null and y.embedding is not null""", p)}

        # En el orden del programa: a falta de otra pista, un tema va a la primera unidad.
        niveles = {n["id"]: n for n in conn.execute(f"""
            select n.id, n.unidad_id, {SUPERADO} as superado from niveles n left join programa_puntos u on u.id = n.unidad_id
            where n.materia_id = %(m)s order by u.unidad nulls last, n.creado_en, n.id""", p)}
        dentro = {k: [t["id"] for t in temas if t["nivel_id"] == k and not t["suelto"]] for k in niveles}

        def poner(tema, nivel):
            dentro[nivel].append(tema)
            conn.execute("update temas set nivel_id = %s where id = %s", (nivel, tema))

        def nuevo(unidad=None):
            k = conn.execute("insert into niveles (materia_id, unidad_id) values (%s, %s) returning id",
                             (materia_id, unidad)).fetchone()["id"]
            niveles[k], dentro[k] = {"id": k, "unidad_id": unidad, "superado": False}, []
            return k

        # Primero los que tienen unidad: los demas se acomodan junto a ellos.
        for t in sorted((t for t in temas if t["suelto"]), key=lambda t: t["unidad"] is None):
            suyos = [k for k, n in niveles.items() if t["unidad"] and n["unidad_id"] == t["unidad"]]
            otros = [k for k, n in niveles.items() if n["unidad_id"]] or list(niveles)
            suyos = suyos or [k for k in otros if dentro[k]] or otros or [nuevo()]
            poner(t["id"], _afin(t["id"], {k: dentro[k] for k in suyos}, necesita, parecido))

        for g in conn.execute(GRANDES, p).fetchall():
            partes = sorted(agrupar(dentro[g["id"]], necesita, parecido), key=len, reverse=True)
            conn.execute("update niveles set nombre = null where id = %s and not a_mano", (g["id"],))
            for parte in partes[1:]:                      # la mas grande se queda con el nivel
                k = nuevo(g["unidad_id"])
                for tema in parte:
                    poner(tema, k)
        conn.execute(f"delete from niveles where id in ({VACIOS})", p)
    return True
