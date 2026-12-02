"""
Genera db/init/13_catalogo.sql: sube al catalogo de PostgreSQL (COMMENT ON)
la explicacion que ya esta escrita como comentario encima de cada funcion,
procedimiento, vista y trigger en db/init/*.sql, y crea la vista v_catalogo
para consultarla. Asi la base se documenta sola:

    select * from v_catalogo where nombre like '%tarea%';

DBeaver muestra ese texto en la columna "Description" de cada objeto.
Uso: python scripts/generar_comentarios.py  (y luego aplicar el .sql)
"""

import re
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
INIT = RAIZ / "db" / "init"

CREA = re.compile(
    r"^create\s+(?:or\s+replace\s+)?(function|procedure|view|materialized\s+view|trigger)"
    r"\s+(?:if\s+not\s+exists\s+)?([a-z_][a-z0-9_]*)", re.I)
TRIGGER_EN = re.compile(r"\bon\s+([a-z_][a-z0-9_]*)", re.I)

# Lo que no tiene un comentario util encima (o se crea en un bucle) se
# explica aqui. Gana sobre lo extraido de los archivos.
MANUAL = {
    ("function", "fn_auditoria"): "Trigger generico de auditoria (AFTER, SECURITY DEFINER): guarda OLD y NEW como jsonb y, en los UPDATE, solo las columnas que cambiaron. Lo usan 10 tablas.",
    ("function", "fn_set_actualizado_en"): "Trigger BEFORE UPDATE: pone actualizado_en = now() en la fila que cambia.",
    ("function", "fn_normalizar_materia"): "Trigger BEFORE: deja el codigo en mayusculas y sin espacios, y el color en mayusculas, para que UNIQUE detecte duplicados.",
    ("function", "fn_tareas_estado"): "Trigger BEFORE: si la tarea pasa a 'hecha' pone completada_en; si sale de 'hecha' la borra (mantiene el CHECK de coherencia). Una parte creada sin materia hereda la de su proyecto.",
    ("function", "fn_tareas_completada"): "Trigger AFTER: al completar o cancelar una tarea descarta sus sesiones futuras y lleva a sus partes abiertas al mismo estado; cierra el proyecto padre si ya no le quedan partes abiertas. Si una parte se crea o se reabre, reabre el proyecto que estaba hecho.",
    ("function", "fn_sesion_completada"): "Trigger AFTER: una sesion de estudio completada actualiza el ultimo contacto del tema y suma los minutos al esfuerzo real de la tarea.",
    ("function", "fn_propuestas_resuelta"): "Trigger BEFORE: pone resuelta_en cuando una propuesta deja de estar pendiente.",
    ("function", "fn_proteger_semestre_cerrado"): "Trigger BEFORE INSERT: impide crear tareas en un semestre inactivo cuya fecha de fin ya paso.",
    ("function", "fn_grafo_cola"): "Trigger AFTER: cada alta, cambio de nombre o baja de un tema deja una fila en grafo_cola para sincronizar el grafo de Neo4j.",
    ('function', 'entero_seguro'): 'Convierte texto a entero; si no es un numero devuelve NULL en vez de fallar (tolera lo que extrae un modelo).',
    ('function', 'numero_seguro'): 'Convierte texto a numero; si no es un numero devuelve NULL en vez de fallar.',
    ('materialized view', 'mv_carga_semanal'): 'Vista materializada: minutos de trabajo y peso en la nota que vencen cada semana, por materia. Se refresca en sp_mantenimiento.',
    ('materialized view', 'mv_lexemas'): 'Vista materializada: cada termino de las clases con su IDF y si es comun; buscar_transcripciones la usa para ignorar palabras que no distinguen.',
    ('function', 'pref'): 'Valor de una preferencia, o el valor por defecto que se le pase.',
    ('function', 'preferencias_efectivas'): 'Todas las preferencias del planificador con su valor efectivo (guardado o de fabrica).',
    ('function', 'agenda'): 'Agenda entre dos fechas: clases del horario, eventos, entregas y sesiones de estudio, en orden de inicio.',
    ('function', 'resolver_materia'): "De un texto ('BD', 'redes', 'IST7111') al id de la materia del semestre activo: por codigo, nombre, sigla o parecido (trigramas).",
    ('function', 'materias_disponibles'): 'Lista en texto de las materias del semestre activo, para los mensajes de error.',
    ('function', 'crear_tarea'): 'Crea una tarea: valida titulo y fecha, resuelve la materia por texto, no duplica (misma materia, titulo y padre) y devuelve {ok, id, mensaje} o {ok: false, error} en una frase.',
    ('function', 'crear_evento'): 'Crea un evento con inicio y fin, resuelve la materia por texto y avisa si choca con una clase.',
    ('function', 'eliminar_evento'): 'Borra un evento y responde con una frase.',
    ('function', 'crear_idea'): 'Anota una idea con etiquetas en el semestre activo.',
    ('function', 'agendar_sesion'): 'Agenda una sesion de estudio para una tarea o un tema; la rechaza si choca con clases, eventos u otras sesiones y dice con que choca.',
    ('function', 'planificar'): 'Propone sesiones de estudio en los huecos libres para las tareas con fecha, por urgencia, respetando tope diario, bloque minimo y maximo y descansos (multirangos). Solo propone: no agenda.',
    ('function', 'confirmar_plan'): "Pasa a 'agendada' las sesiones propuestas de un rango de fechas.",
    ('function', 'aceptar_propuesta'): 'Acepta una propuesta detectada en clase: crea la tarea o el evento y la marca como aceptada.',
    ('function', 'rechazar_propuesta'): 'Marca una propuesta como rechazada.',
    ('function', 'aceptar_propuestas'): 'Acepta varias propuestas a la vez (arreglo de ids).',
    ('function', 'rechazar_propuestas'): 'Rechaza varias propuestas a la vez (arreglo de ids).',
    ('function', 'refrescar_lexemas'): 'Refresca la vista materializada mv_lexemas.',
    ('function', 'registrar_sesion_clase'): 'Crea, o devuelve si ya existe, la clase de una materia en una fecha.',
    ('function', 'guardar_resumen_sesion'): 'Guarda el resumen y el tema principal de una clase.',
    ('function', 'registrar_tema'): 'Crea un tema en una materia, o lo une a uno de nombre casi igual, y lo enlaza a la clase donde se vio (sesion_temas).',
    ('function', 'candidatos_puente'): 'Pares de temas de materias distintas parecidos por vector y por terminos poco comunes: candidatos a puente para que los valide el modelo.',
    ('function', 'registrar_puente'): 'Guarda el veredicto del modelo (valido o no) y la explicacion de un par de temas.',
    ('function', 'registrar_propuesta'): 'Guarda lo que el modelo detecto en una clase como propuesta pendiente, con la cita y el fragmento de origen; descarta duplicados.',
    ('function', 'registrar_material'): 'Registra un archivo de la carpeta del semestre como material, con su tipo y corte.',
    ('function', 'guardar_recorrido'): 'Crea o actualiza un recorrido (lugares en orden) para los palacios mentales.',
    ('function', 'eliminar_recorrido'): 'Borra un recorrido.',
    ('function', 'eliminar_palacio'): 'Borra un palacio mental con sus estaciones.',
    ('function', 'repasar_tarjeta'): 'Registra un repaso (1 a 4) y calcula con FSRS-4.5 la nueva estabilidad, la dificultad y la proxima fecha de repaso.',
    ('function', 'crear_tarjeta'): 'Crea una tarjeta de repaso para un tema.',
    ('view', 'v_palacios'): 'Palacios mentales con su materia, clase, recorrido y avance de sus tarjetas.',
    ('function', 'panel_registrar_intento'): 'Anota un intento de entrar al panel (IP y si tuvo exito).',
    ('function', 'panel_abrir_sesion'): 'Guarda una sesion del panel: hash SHA-256 del token, vencimiento, IP y dispositivo.',
    ('function', 'panel_cerrar_sesion'): 'Revoca la sesion de un token.',
    ('function', 'panel_limpiar'): 'Borra sesiones vencidas y accesos viejos del panel.',
    ('view', 'v_panel_accesos'): 'Intentos de entrar al panel, los recientes primero.',
    ('function', 'calendario'): 'Todo lo de un rango de fechas para el calendario del panel (clases, eventos, entregas y sesiones) en un solo viaje a la base.',
    ('function', 'tablero'): 'Los datos de la pantalla Hoy del panel en un solo jsonb: agenda del dia, entregas, racha y pendientes.',
    ('function', 'guardar_semestre'): 'Crea o actualiza un semestre desde el panel; usa sp_configurar_semestre y sp_activar_semestre.',
    ('function', 'guardar_materia'): 'Crea o actualiza una materia desde el panel; usa sp_registrar_materia.',
    ('function', 'guardar_bloque'): 'Crea o cambia un bloque del horario; antes busca con que choca para decirlo en una frase (la restriccion de exclusion lo garantiza).',
    ('function', 'eliminar_bloque'): 'Quita un bloque del horario.',
    ('function', 'eliminar_clase'): 'Borra una clase con su transcripcion.',
    ('function', 'registrar_material_manual'): 'Registra un archivo subido o un enlace desde el panel.',
    ('function', 'mapa_de_tema'): 'Para un tema: clases donde se vio, temas que se ven en esas mismas clases y puentes a otras materias (recorrido de 2 o 3 saltos en SQL).',
}
TRIGGERS_AUDITORIA = ["semestres", "materias", "bloques_horario", "tareas", "eventos",
                      "sesiones_estudio", "propuestas", "ideas"]


def limpiar(lineas: list[str]) -> str:
    texto = []
    for l in lineas:
        l = l.strip().lstrip("-").strip()
        if not l or set(l) <= set("=-") or re.fullmatch(r"\d+[a-z]?\.\s+[A-Z].*", l):
            continue                      # separadores y titulos de seccion
        if re.match(r"^(call|select|docker)\b", l, re.I):
            continue                      # ejemplos de uso en el comentario
        texto.append(l)
    s = " ".join(texto)
    s = re.sub(r"\s+", " ", s).strip()
    return s[:600]


def extraer() -> list[tuple[str, str, str | None, str]]:
    """(tipo, nombre, tabla si es trigger, comentario)."""
    objetos = []
    for archivo in sorted(INIT.glob("*.sql")):
        if archivo.name == "13_catalogo.sql":
            continue                      # es la salida de este script
        lineas = archivo.read_text(encoding="utf-8").splitlines()
        for i, linea in enumerate(lineas):
            m = CREA.match(linea.strip())
            if not m:
                continue
            tipo = re.sub(r"\s+", " ", m.group(1).lower())
            nombre = m.group(2).lower()
            tabla = None
            if tipo == "trigger":
                for j in range(i, min(i + 3, len(lineas))):
                    t = TRIGGER_EN.search(lineas[j])
                    if t:
                        tabla = t.group(1).lower()
                        break
            bloque, j = [], i - 1
            while j >= 0 and lineas[j].strip().startswith("--"):
                bloque.insert(0, lineas[j])
                j -= 1
            objetos.append((tipo, nombre, tabla, limpiar(bloque)))
    return objetos


def sql_texto(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"


def main() -> None:
    vistos, salida, sin = set(), [], []
    for tipo, nombre, tabla, texto in extraer():
        clave = (tipo, nombre, tabla)
        if clave in vistos:
            continue
        vistos.add(clave)
        texto = MANUAL.get((tipo, nombre), texto)
        if not texto:
            sin.append(f"{tipo} {nombre}")
            continue
        if tipo == "trigger":
            if tabla:
                salida.append(f"comment on trigger {nombre} on {tabla} is {sql_texto(texto)};")
        elif tipo == "materialized view":
            salida.append(f"comment on materialized view {nombre} is {sql_texto(texto)};")
        elif tipo == "view":
            salida.append(f"comment on view {nombre} is {sql_texto(texto)};")
        else:
            salida.append(f"comment on {tipo} {nombre} is {sql_texto(texto)};")
    for t in TRIGGERS_AUDITORIA:
        salida.append(f"comment on trigger trg_{t}_auditoria on {t} is "
                      f"{sql_texto('Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).')};")

    vista = """
-- Catalogo legible: cada funcion, procedimiento, vista y trigger con sus
-- parametros y lo que hace (el COMMENT de arriba). Asi se consulta en vivo:
--   select * from v_catalogo where nombre like '%tarea%';
create or replace view v_catalogo as
select case p.prokind when 'p' then 'procedimiento' else 'funcion' end as tipo,
       p.proname as nombre,
       pg_get_function_arguments(p.oid) as parametros,
       case when p.prokind = 'p' then null else pg_get_function_result(p.oid) end as devuelve,
       obj_description(p.oid, 'pg_proc') as que_hace
from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.prokind in ('f', 'p')
  and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
union all
select case c.relkind when 'm' then 'vista materializada' else 'vista' end, c.relname,
       null, null, obj_description(c.oid, 'pg_class')
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')
  and c.relname not like 'pg_stat%'
union all
select 'trigger', t.tgname, 'en ' || t.tgrelid::regclass::text,
       'ejecuta ' || t.tgfoid::regproc::text,
       coalesce(obj_description(t.oid, 'pg_trigger'), obj_description(t.tgfoid, 'pg_proc'))
from pg_trigger t
where not t.tgisinternal;

comment on view v_catalogo is 'Catalogo de la base: cada funcion, procedimiento, vista y trigger con sus parametros y lo que hace.';
"""
    cabecera = """-- =============================================================
-- CATALOGO: la base se documenta sola
-- =============================================================
-- Generado por scripts/generar_comentarios.py a partir de los
-- comentarios escritos encima de cada objeto en db/init/*.sql.
-- COMMENT ON es idempotente: se puede volver a aplicar.
-- =============================================================
"""
    destino = INIT / "13_catalogo.sql"
    destino.write_text(cabecera + "\n".join(salida) + "\n" + vista, encoding="utf-8")
    print(f"{destino.relative_to(RAIZ)}: {len(salida)} comentarios")
    if sin:
        print(f"Sin comentario ({len(sin)}): " + ", ".join(sin))


if __name__ == "__main__":
    main()
