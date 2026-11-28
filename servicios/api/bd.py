"""
Acceso a PostgreSQL compartido por los modulos de la API.

Vive aparte para que main.py (agenda, tareas, ingesta...) y panel.py
(lo que usa el panel web) usen el MISMO pool de conexiones y los
mismos helpers, sin importarse entre si.
"""

from typing import Any, Optional
from uuid import UUID

from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool

# conninfo vacio: psycopg toma PGHOST, PGUSER, PGPASSWORD... del entorno.
# autocommit: cada funcion SQL ya es atomica, y los PROCEDURE con
# COMMIT adentro exigen que no haya una transaccion abierta.
pool = ConnectionPool(
    conninfo="",
    kwargs={"autocommit": True, "row_factory": dict_row},
    min_size=1,
    max_size=10,
    open=False,
)


def filas(sql: str, params: Any = None) -> list[dict]:
    with pool.connection() as c:
        cur = c.execute(sql, params)
        return cur.fetchall() if cur.description else []


def una(sql: str, params: Any = None) -> Optional[dict]:
    r = filas(sql, params)
    return r[0] if r else None


def _armar(fn: str, firma: dict[str, str], args: dict) -> tuple[str, dict]:
    """
    Arma una llamada con notacion nombrada: fn(p_x => %(x)s::tipo, ...).
    Los argumentos en None se omiten para que apliquen los DEFAULT de
    la funcion (pasar NULL explicito los anularia).
    Los nombres de funcion y tipos son constantes del codigo; los
    valores siempre van como parametros, nunca concatenados.

    El tipo "fecha" pasa el texto por a_timestamp_local(): acepta
    "2026-11-20" (fin de ese dia), "2026-11-20T15:00" (hora de Bogota)
    o con offset, y si no lo entiende responde en prosa.
    """
    partes, params = [], {}
    for nombre, tipo in firma.items():
        v = args.get(nombre)
        if v is None:
            continue
        if tipo == "fecha":
            partes.append(f"p_{nombre} => a_timestamp_local(%({nombre})s::text)")
        else:
            partes.append(f"p_{nombre} => %({nombre})s::{tipo}")
        params[nombre] = Jsonb(v) if tipo == "jsonb" else v
    return f"{fn}({', '.join(partes)})", params


# Para quien necesita la llamada armada dentro de su propia transaccion
# (carga.py: la clase y su transcripcion entran juntas).
armar_llamada = _armar


def fn_escalar(fn: str, firma: dict[str, str], **args) -> Any:
    llamada, params = _armar(fn, firma, args)
    return una(f"select {llamada} as r", params)["r"]


def fn_tabla(fn: str, firma: dict[str, str], **args) -> list[dict]:
    llamada, params = _armar(fn, firma, args)
    return filas(f"select * from {llamada}", params)


def procedimiento(sql: str, params: Any = None) -> dict:
    """Ejecuta un CALL y devuelve los RAISE NOTICE como 'mensajes'."""
    mensajes: list[str] = []
    with pool.connection() as c:
        manejador = lambda d: mensajes.append(d.message_primary)
        c.add_notice_handler(manejador)
        try:
            cur = c.execute(sql, params)
            salida = cur.fetchone() if cur.description else None
        finally:
            c.remove_notice_handler(manejador)
    return {"ok": True, "mensajes": mensajes, "salida": salida}


def resolver_materia(texto: Optional[str]) -> Optional[UUID]:
    if not texto:
        return None
    return una("select resolver_materia(%s) as id", (texto,))["id"]
