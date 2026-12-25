"""
Prueba del reparto en niveles: dos materias inventadas, clase por clase.
Una tiene programa desde el primer dia; a la otra le llega tarde. Corre
sobre la base y termina en ROLLBACK:

    docker compose run --rm --entrypoint python api prueba_niveles.py
"""

import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

import niveles


class Curso:
    def __init__(self, conn, codigo):
        self.conn, self.clases = conn, 0
        self.id = self.una("""insert into materias (semestre_id, nrc, codigo, nombre)
            select id, %(c)s, %(c)s, 'Prueba de niveles' from semestres where nombre = 'zz niveles' returning id""", c=codigo)

    def una(self, sql, **p):
        r = self.conn.execute(sql, {"m": getattr(self, "id", None), **p}).fetchone()
        return next(iter(r.values())) if r else None

    def al_dia(self):
        hubo = niveles.al_dia(self.conn, self.id)
        assert not niveles.al_dia(self.conn, self.id), "la segunda vez no queda nada por acomodar"
        return hubo

    def programa(self, unidades: dict):
        r = self.una("select guardar_programa(%(m)s, %(p)s)",
                     p=Jsonb({"unidades": [{"nombre": u, "puntos": ps} for u, ps in unidades.items()]}))
        assert r["ok"], r
        return self.al_dia()

    def ubicar(self, tema, punto):
        """Lo que hace la carga: decir que punto cubre el tema, o que ninguno."""
        r = self.una("""select ubicar_tema((select id from temas where materia_id = %(m)s and nombre = %(t)s),
            array(select id from programa_puntos where materia_id = %(m)s and nombre = %(p)s and orden > 0))""", t=tema, p=punto)
        assert r["ok"], r

    def clase(self, *temas, punto=None):
        """Una clase con temas como "A2": se parece a los otros A y necesita A1."""
        self.clases += 1
        sesion = self.una("insert into sesiones_clase (materia_id, fecha) values (%(m)s, current_date - 200 + %(d)s) returning id",
                          d=7 * self.clases)
        for t in temas:
            v = [0.0] * 384
            v[ord(t[0])], v[200 + int(t[1:])] = 0.9, 0.436
            tema = self.una("insert into temas (materia_id, nombre, embedding) values (%(m)s, %(t)s, %(v)s::vector) returning id", t=t, v=str(v))
            self.una("insert into sesion_temas values (%(s)s, %(t)s) returning tema_id", s=sesion, t=tema)
            self.una("""insert into tema_requiere select %(t)s, id from temas
                        where materia_id = %(m)s and nombre = %(a)s returning tema_id""", t=tema, a=f"{t[0]}{int(t[1:]) - 1}")
            if punto:
                self.ubicar(t, punto)
        return self.al_dia()

    def mapa(self):
        """{nombre del nivel: sus temas}, en orden."""
        return {n["nombre"]: sorted((t["tema"] for t in n["temas"]), key=lambda t: (t[0], int(t[1:])))
                for n in self.una("select mapa_de(%(m)s)")["niveles"]}

    def nivel(self, nombre):
        return next(n for n in self.una("select mapa_de(%(m)s)")["niveles"] if n["nombre"] == nombre)

    def responder(self, tema, nivel=None):
        """Una pregunta bien respondida; con nivel, es su reto final."""
        q = self.una("""select guardar_quiz(jsonb_build_object('materia_id', %(m)s::uuid, 'nivel_id', %(n)s::uuid, 'tipo', %(k)s::text,
            'preguntas', jsonb_build_array(jsonb_build_object('tema', %(t)s::text, 'concepto', 'c', 'enunciado', 'e', 'solucion', 's',
            'opciones', array['a', 'b', 'c', 'd']))))""", n=nivel, k="reto" if nivel else "quiz", t=tema)
        self.una("select cerrar_pregunta(id, true, 3)::text from preguntas where quiz_id = %(q)s", q=q["id"])


def serie(letra, desde, hasta):
    return [f"{letra}{i}" for i in range(desde, hasta + 1)]


def primera_clase(conn):
    c = Curso(conn, "TST8000")
    c.programa({f"Unidad {i}": [f"Punto {i}"] for i in range(1, 9)})
    c.clase("A1", "B1")
    assert c.mapa()["Unidad 1"] == ["A1", "B1"], f"sin ubicar todavia, donde empieza el curso: {c.mapa()}"
    c.ubicar("B1", "Punto 5")
    assert c.al_dia() and c.mapa()["Unidad 5"] == ["B1"], "al ubicarlo pasa a su unidad"


def con_programa(conn):
    c = Curso(conn, "TST8001")
    assert c.programa({"Conteo": ["Permutaciones", "Combinaciones"], "Grafos": ["Caminos"], "Cierre": []})
    assert c.mapa() == {"Conteo": [], "Grafos": [], "Cierre": []}, "el primer dia ya estan los niveles"
    assert [p["nombre"] for p in c.nivel("Conteo")["por_ver"]] == ["Permutaciones", "Combinaciones"], "con lo que falta por ver"

    c.clase("A1", "A2", punto="Permutaciones")
    c.clase("G1", "G2", punto="Caminos")
    c.clase("G3")
    assert c.mapa() == {"Conteo": ["A1", "A2"], "Grafos": ["G1", "G2", "G3"], "Cierre": []}, "sin punto, va con lo que necesita"
    c.responder("G1", c.nivel("Grafos")["id"])
    assert c.nivel("Grafos")["reto"]["en"], "Grafos queda superado"

    c.clase(*serie("A", 3, 8), punto="Permutaciones")
    c.clase(*serie("B", 1, 6), punto="Combinaciones")
    assert len(c.mapa()["Conteo"]) == 14, "14 temas caben en un nivel"
    c.clase("B7", punto="Combinaciones")
    antes = {"Conteo, parte 1": serie("A", 1, 8), "Conteo, parte 2": serie("B", 1, 7), "Grafos": serie("G", 1, 3), "Cierre": []}
    assert c.mapa() == antes, f"15 se parten por lo que se necesita: {c.mapa()}"

    # Se corrige el programa: cambian dos nombres y llega una unidad.
    ids = [c.nivel(n)["id"] for n in list(antes)[:3]]
    c.programa({"Principios de conteo": ["Permutaciones", "Combinaciones"], "Teoría de grafos": ["Caminos"], "Cierre": [], "Árboles": []})
    assert list(c.mapa()) == ["Principios de conteo, parte 1", "Principios de conteo, parte 2", "Teoría de grafos", "Cierre", "Árboles"], c.mapa()
    assert list(c.mapa().values())[:4] == list(antes.values()), "nadie se mueve"
    assert [c.nivel(n)["id"] for n in list(c.mapa())[:3]] == ids and c.nivel("Teoría de grafos")["reto"]["en"], "y lo superado sigue"

    c.clase("G4", punto="Caminos")
    assert c.mapa()["Teoría de grafos"] == serie("G", 1, 4) and c.nivel("Teoría de grafos")["reto"]["en"], "un tema mas no quita el reto"
    r = c.una("select mover_de_nivel((select id from temas where materia_id = %(m)s and nombre = 'A1'), %(n)s)", n=c.nivel("Cierre")["id"])
    assert r["ok"] and not c.al_dia() and c.mapa()["Cierre"] == ["A1"], "lo que mueves a mano se queda"


def programa_tarde(conn):
    c = Curso(conn, "TST8002")
    assert not c.al_dia() and c.mapa() == {}, "sin programa ni clases no hay niveles"
    c.clase(*serie("A", 1, 5), *serie("C", 1, 1))
    c.clase(*serie("B", 1, 5))
    assert len(c.mapa()["Nivel 1"]) == 11, "un solo nivel que crece"
    c.responder("A1")

    c.programa({"Uno": ["Primero"], "Dos": ["Segundo"]})
    assert c.mapa() == {"Uno": [], "Dos": [], "Nivel 3": [*serie("A", 1, 5), *serie("B", 1, 5), "C1"]}, "hasta ubicarlos, nada se mueve"
    for t in serie("A", 1, 5):
        c.ubicar(t, "Primero")
    for t in serie("B", 1, 5):
        c.ubicar(t, "Segundo")
    c.ubicar("C1", None)
    c.al_dia()
    m = c.mapa()
    assert list(m) == ["Uno", "Dos"] and "C1" in m["Uno"] + m["Dos"], f"cada tema a su unidad, y no sobra ningun nivel: {m}"
    assert set(serie("A", 1, 5)) <= set(m["Uno"]) and set(serie("B", 1, 5)) <= set(m["Dos"]), m
    assert next(t for t in c.nivel("Uno")["temas"] if t["tema"] == "A1")["recuerda"], "con lo que ya habia ganado"


if __name__ == "__main__":
    with psycopg.connect("", row_factory=dict_row) as conexion:
        conexion.execute("""insert into semestres (nombre, fecha_inicio, fecha_fin, activo)
                            values ('zz niveles', current_date - 210, current_date + 30, false)""")
        primera_clase(conexion)
        con_programa(conexion)
        programa_tarde(conexion)
        conexion.rollback()
    print("prueba_niveles: ok")
