"""
Genera docs/anexo_diccionario.tex: el diccionario de datos completo,
leido del catalogo de PostgreSQL (no escrito a mano: siempre coincide
con la base). Una tabla por bloque, con cada columna, su tipo, si
admite nulos, si es llave primaria o foranea y su valor por defecto.

Uso (desde la carpeta del proyecto, con la base encendida):
    python scripts/generar_diccionario.py
    cd docs && pdflatex anexo_diccionario.tex
"""

import csv
import io
import subprocess
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent

SQL = """
with pk as (
  select c.conrelid, unnest(c.conkey) as attnum
  from pg_constraint c where c.contype = 'p' and c.connamespace = 'public'::regnamespace
), fk as (
  select c.conrelid, k.attnum, c.confrelid::regclass::text as destino
  from pg_constraint c cross join lateral unnest(c.conkey) as k(attnum)
  where c.contype = 'f' and c.connamespace = 'public'::regnamespace
)
select cl.relname as tabla, a.attname as columna,
       format_type(a.atttypid, a.atttypmod) as tipo,
       case when a.attnotnull then 'no' else 'si' end as nulo,
       exists (select 1 from pk where pk.conrelid = cl.oid and pk.attnum = a.attnum) as pk,
       (select string_agg(distinct destino, ', ') from fk
         where fk.conrelid = cl.oid and fk.attnum = a.attnum) as fk,
       case when a.attgenerated = 's' then 'columna generada'
            else pg_get_expr(d.adbin, d.adrelid) end as defecto
from pg_class cl
join pg_attribute a on a.attrelid = cl.oid and a.attnum > 0 and not a.attisdropped
left join pg_attrdef d on d.adrelid = cl.oid and d.adnum = a.attnum
where cl.relkind = 'r' and cl.relnamespace = 'public'::regnamespace
order by cl.relname, a.attnum
"""

# Orden y descripcion de cada tabla (los mismos grupos del modelo ER).
GRUPOS = [
    ("Semestre y horario", [
        ("semestres", "Un semestre: nombre, fechas y si es el activo (solo uno a la vez)."),
        ("materias", "Una materia del semestre: código, NRC, nombre, profesor y color."),
        ("bloques_horario", "Una clase fija de la semana; la restricción de exclusión impide cruces."),
    ]),
    ("Clases y temas", [
        ("sesiones_clase", "Una clase dictada: fecha, tema principal y resumen."),
        ("transcripciones", "El texto completo de una clase (relación 1:1 con la clase)."),
        ("transcripcion_chunks", "Fragmentos de la transcripción con su vector (pgvector) y su tsvector."),
        ("temas", "Un tema de una materia, con su vector y la última vez que se tocó."),
        ("sesion_temas", "Relación N:M: qué temas se vieron en cada clase."),
        ("tema_puentes", "Pares de temas de materias distintas que tratan el mismo concepto."),
        ("materiales", "Archivos y enlaces: diapositivas, talleres, parciales."),
        ("propuestas", "Lo que el modelo detectó en clase, esperando aprobación."),
    ]),
    ("Agenda", [
        ("tareas", "Entregas, parciales y proyectos; parent_id arma el árbol de subtareas."),
        ("eventos", "Citas y eventos con inicio y fin."),
        ("sesiones_estudio", "Bloques de estudio propuestos, agendados o completados."),
        ("ideas", "Ideas que pueden convertirse en tareas."),
        ("preferencias", "Ajustes clave/valor del planificador."),
    ]),
    ("Estudio", [
        ("recorridos", "Lugares conocidos en orden, para los palacios mentales."),
        ("palacios", "Un palacio mental por clase."),
        ("palacio_estaciones", "Lugar + concepto + imagen mental de cada estación."),
        ("tarjetas", "Tarjetas de repaso espaciado (FSRS)."),
        ("repasos", "Cada repaso de una tarjeta y su calificación."),
    ]),
    ("Bitácoras y sistema (sin llaves foráneas, a propósito)", [
        ("auditoria", "OLD y NEW en jsonb de cada cambio; la llena un trigger."),
        ("uso_llm", "Cada llamada a un modelo de lenguaje."),
        ("conversaciones", "Historial del chat con el agente."),
        ("panel_sesiones", "Sesiones abiertas del panel (hash del token)."),
        ("panel_accesos", "Cada intento de entrar al panel."),
        ("grafo_cola", "Cambios de temas pendientes de aplicar al grafo de Neo4j."),
    ]),
]


def tex(s: str) -> str:
    for a, b in [("\\", r"\textbackslash{}"), ("&", r"\&"), ("%", r"\%"), ("$", r"\$"),
                 ("#", r"\#"), ("_", r"\_"), ("{", r"\{"), ("}", r"\}"),
                 ("~", r"\textasciitilde{}"), ("^", r"\textasciicircum{}")]:
        s = s.replace(a, b)
    return s


def defecto(expr: str) -> str:
    """El valor por defecto, legible: sin conversiones de tipo ni secuencias crudas."""
    if not expr:
        return ""
    if expr.startswith("nextval("):
        return "autoincremental"
    for cast in ("::text", "::jsonb", "::text[]", "::timestamp with time zone"):
        expr = expr.replace(cast, "")
    return expr if len(expr) <= 30 else expr[:29] + "…"


def main() -> None:
    salida = subprocess.run(
        ["docker", "compose", "exec", "-T", "db", "psql", "-U", "agente_lector", "-d", "agente",
         "--csv", "-c", SQL], cwd=RAIZ, capture_output=True, text=True, encoding="utf-8", check=True)
    filas = list(csv.DictReader(io.StringIO(salida.stdout)))
    por_tabla: dict[str, list[dict]] = {}
    for f in filas:
        por_tabla.setdefault(f["tabla"], []).append(f)

    descritas = {t for _, ts in GRUPOS for t, _ in ts}
    faltan = sorted(set(por_tabla) - descritas)
    if faltan:
        raise SystemExit(f"Tablas sin descripcion en GRUPOS: {', '.join(faltan)}")

    cuerpo = []
    for grupo, tablas in GRUPOS:
        cuerpo.append(rf"\section*{{{tex(grupo)}}}")
        for tabla, desc in tablas:
            cuerpo.append(rf"\subsection*{{\texttt{{{tex(tabla)}}}}}")
            cuerpo.append(tex(desc) + r"\par\smallskip")
            cuerpo.append(r"\begin{longtable}{@{}>{\ttfamily\raggedright\arraybackslash}p{3.5cm}>{\ttfamily\raggedright\arraybackslash}p{3.7cm}p{0.8cm}>{\raggedright\arraybackslash}p{4.0cm}>{\ttfamily\raggedright\arraybackslash}p{3.7cm}@{}}")
            cuerpo.append(r"\toprule Columna & \textrm{Tipo} & Nulo & Llave & \textrm{Por defecto} \\ \midrule \endhead")
            for c in por_tabla[tabla]:
                llave = []
                if c["pk"] == "t":
                    llave.append("PK")
                if c["fk"]:
                    llave.append(r"FK $\rightarrow$ \texttt{" + tex(c["fk"]) + "}")
                cuerpo.append(" & ".join([tex(c["columna"]), tex(c["tipo"]), c["nulo"].replace("si", "sí"),
                                          ", ".join(llave), tex(defecto(c["defecto"]))]) + r" \\")
            cuerpo.append(r"\bottomrule\end{longtable}")

    doc = r"""% Generado por scripts/generar_diccionario.py a partir del catalogo de PostgreSQL.
% No editar a mano: vuelve a correr el script.
\documentclass[10pt,a4paper]{article}
\usepackage[margin=1.8cm]{geometry}
\usepackage[spanish,es-noshorthands]{babel}
\usepackage[T1]{fontenc}
\usepackage{lmodern,booktabs,longtable,array}
\usepackage[hidelinks]{hyperref}
\setlength{\parindent}{0pt}
\begin{document}
{\Large\bfseries Anexo: diccionario de datos completo}\par\medskip
Agente secretario académico · Bases de Datos (IST7111). Generado del catálogo de PostgreSQL
(\texttt{pg\_attribute}, \texttt{pg\_constraint}) con \texttt{scripts/generar\_diccionario.py}:
""" + f"{len(por_tabla)} tablas y {len(filas)} columnas." + r"""
\footnotesize
""" + "\n".join(cuerpo) + "\n\\end{document}\n"
    destino = RAIZ / "docs" / "anexo_diccionario.tex"
    destino.parent.mkdir(exist_ok=True)
    destino.write_text(doc, encoding="utf-8")
    print(f"{destino.relative_to(RAIZ)}: {len(por_tabla)} tablas, {len(filas)} columnas")


if __name__ == "__main__":
    main()
