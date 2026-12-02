-- =============================================================
-- INSERCIONES DESDE DBEAVER (estas SI se guardan)
-- =============================================================
-- Para la prueba de persistencia y para mostrar triggers al insertar.
-- Ejecuta cada bloque con Ctrl+Enter, en orden. DBeaver viene en
-- auto-commit: cada sentencia queda guardada al ejecutarla.
-- Conexion: agente_app (la misma que usa la aplicacion).
-- Al final, la seccion 5 borra todo lo de la demo.
-- =============================================================


-- 1. Una materia escrita "mal": el trigger BEFORE trg_materias_normalizar
--    deja el codigo en mayusculas y sin espacios, y el color en mayusculas.
insert into materias (semestre_id, nrc, codigo, nombre, color)
select id, '9999', '  ist9999 ', 'Materia de la demo', '#1a7f5a'
from semestres where activo
returning codigo, nombre, color;
--    -> aparece en el panel (menu lateral, Cursos) al recargar con F5.


-- 2. Una tarea que ya nace "hecha": el trigger BEFORE trg_tareas_estado
--    le pone completada_en solo (y el CHECK exige que lo tenga).
insert into tareas (titulo, tipo, estado, materia_id)
select 'Insercion de la demo', 'entrega', 'hecha', id
from materias where codigo = 'IST9999'
returning titulo, estado, completada_en;


-- 3. Un evento para el calendario del panel (manana a las 10:00).
insert into eventos (titulo, inicio, fin, tipo)
values ('Evento de la demo', current_date + interval '1 day 10 hours',
        current_date + interval '1 day 11 hours', 'academico')
returning titulo, inicio, fin;


-- 4. Lo que dejaron los triggers de auditoria (AFTER INSERT): quien,
--    cuando y la fila completa en jsonb.
select fecha, usuario, tabla, operacion, registro
from v_auditoria
where registro in ('Materia de la demo', 'Insercion de la demo', 'Evento de la demo');

-- Para la prueba de persistencia: deja estas filas, baja y sube los
-- contenedores (docker compose down / up -d --wait), reconecta DBeaver
-- (clic derecho en la conexion > Invalidate/Reconnect) y vuelve a correr:
select 'materia' as que, codigo as dato, creado_en from materias where codigo = 'IST9999'
union all
select 'tarea', titulo, creado_en from tareas where titulo = 'Insercion de la demo'
union all
select 'evento', titulo, creado_en from eventos where titulo = 'Evento de la demo';


-- 5. LIMPIEZA (al terminar la demo). Borrar la materia borra en cascada
--    su tarea (ON DELETE CASCADE); la auditoria guarda los DELETE.
delete from eventos where titulo = 'Evento de la demo';
delete from materias where codigo = 'IST9999';
