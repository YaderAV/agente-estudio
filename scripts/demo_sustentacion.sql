-- =============================================================
-- DEMO DE LA BASE PARA LA SUSTENTACION (abrir en DBeaver o Adminer)
-- =============================================================
-- En DBeaver: Ctrl+Enter ejecuta la sentencia donde esta el cursor;
-- Alt+X ejecuta todo el script. Los mensajes (RAISE NOTICE) salen en la
-- pestana "Output" (Ctrl+Shift+O la muestra).
--
-- SEGURO: todo lo que escribe va dentro de BEGIN ... ROLLBACK, asi que
-- no deja nada en la base. Conectate como agente_app (lo que usa la
-- aplicacion) o agente_admin. La seccion 8 es para agente_lector.
-- =============================================================


-- -------------------------------------------------------------
-- 0. QUE HACE CADA OBJETO (la base se documenta sola: v_catalogo)
-- -------------------------------------------------------------
-- Cualquier funcion, procedimiento, vista o trigger: que hace y con que
-- parametros se llama. Cambia el texto entre % por lo que busques.
select tipo, nombre, parametros, que_hace from v_catalogo where nombre like '%tarea%';
select tipo, nombre, parametros, que_hace from v_catalogo where tipo = 'procedimiento';
select tipo, nombre, parametros, que_hace from v_catalogo where tipo = 'trigger';
-- Uno en concreto:
select * from v_catalogo where nombre = 'planificar';


-- -------------------------------------------------------------
-- 1. QUE HAY EN LA BASE (consultando el catalogo de PostgreSQL)
-- -------------------------------------------------------------

-- Cuantos objetos de cada tipo
select
  (select count(*) from pg_class where relkind = 'r' and relnamespace = 'public'::regnamespace) as tablas,
  (select count(*) from pg_views where schemaname = 'public' and viewname not like 'pg_stat%') as vistas,
  (select count(*) from pg_matviews where schemaname = 'public') as materializadas,
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')) as funciones,
  (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and prokind = 'p') as procedimientos,
  (select count(*) from pg_trigger where not tgisinternal) as triggers;

-- Los 6 procedimientos y sus parametros
select proname as procedimiento, pg_get_function_arguments(oid) as parametros
from pg_proc where pronamespace = 'public'::regnamespace and prokind = 'p' order by 1;

-- Las funciones propias (sin las de extensiones como pgvector)
select p.proname as funcion, pg_get_function_arguments(p.oid) as parametros,
       pg_get_function_result(p.oid) as devuelve
from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
  and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
order by 1;

-- Los triggers, por tabla: cuando corren (BEFORE/AFTER) y ante que operacion
select event_object_table as tabla, trigger_name as trigger_, action_timing as momento,
       string_agg(event_manipulation, ', ') as operaciones
from information_schema.triggers
where trigger_schema = 'public'
group by 1, 2, 3 order by 1, 2;

-- Las vistas
select table_name as vista from information_schema.views
where table_schema = 'public' and table_name not like 'pg_stat%' order by 1;


-- -------------------------------------------------------------
-- 2. VER EL CODIGO DE UNA FUNCION, UN PROCEDIMIENTO O UNA VISTA
-- -------------------------------------------------------------
select pg_get_functiondef('crear_tarea'::regproc);            -- funcion
select pg_get_functiondef('sp_reemplazar_horario'::regproc);  -- procedimiento
select pg_get_functiondef('fn_auditoria'::regproc);           -- funcion de un trigger
select pg_get_viewdef('v_pendientes'::regclass, true);        -- vista


-- -------------------------------------------------------------
-- 3. VISTAS: se consultan como si fueran tablas
-- -------------------------------------------------------------
select * from v_horario;                                      -- une bloques, materias y semestres
select titulo, materia, dias_restantes, score from v_pendientes;
select * from v_semestres;
select fecha, usuario, tabla, operacion, registro, cambios from v_auditoria limit 10;


-- -------------------------------------------------------------
-- 4. FUNCIONES DE LECTURA (se llaman con SELECT)
-- -------------------------------------------------------------
select * from agenda(current_date, current_date + 6);        -- la semana
select * from huecos_libres(current_date, current_date + 2); -- horas libres para estudiar
select * from proxima_clase();
select jsonb_pretty(resumen_diario());
select resolver_materia('BD');                                -- de texto a id (trigramas)

-- Busqueda en las clases (palabras; el agente agrega tambien el vector)
select fecha, codigo, left(texto, 120) as fragmento
from buscar_transcripciones('triggers before after', null,
                            (select id from materias where codigo = 'IST7111'))
limit 5;

select jsonb_pretty(mapa_de_tema('CRC'));                     -- clases, temas cercanos y puentes
select jsonb_pretty(que_repasar_para('Parcial Teoria de Codigos'));
select round(retencion(10, 5)::numeric, 3) as recuerdo_a_5_dias;  -- FSRS: probabilidad de recordar

-- Los pendientes de un curso como arbol (WITH RECURSIVE): cada proyecto
-- seguido de sus partes, con su avance y su grupo. Es la pestana
-- Pendientes del panel.
select repeat('    ', nivel) || titulo as tarea, estado, partes, partes_hechas, grupo
from tareas_del_curso('IST7111');


-- -------------------------------------------------------------
-- 5. FUNCIONES QUE ESCRIBEN (dentro de una transaccion que se deshace)
-- -------------------------------------------------------------
begin;
-- Crea la tarea: resuelve "redes" a la materia y devuelve un mensaje
select crear_tarea('Taller demo jurado', 'redes', 'taller', now() + interval '3 days', 90);
select titulo, materia, dias_restantes, score from v_pendientes where titulo = 'Taller demo jurado';
-- La misma otra vez: no duplica
select crear_tarea('Taller demo jurado', 'redes', 'taller');
-- Una fecha que ya paso: responde con un error en prosa, no con una excepcion
select crear_tarea('Taller viejo', 'redes', 'taller', now() - interval '10 days');
rollback;


-- -------------------------------------------------------------
-- 6. PROCEDIMIENTOS (se llaman con CALL)
-- -------------------------------------------------------------
-- Inofensivo: el 6to semestre ya es el activo. Mira el mensaje en Output.
call sp_activar_semestre('6to semestre (2026-30)');

-- Todo o nada: este horario choca con Bases de Datos (martes 12:00-14:00).
-- Va a dar ERROR a proposito y no cambia nada. Si DBeaver pregunta que
-- hacer, elige continuar o detener; despues ejecuta el ROLLBACK.
begin;
call sp_reemplazar_horario('6to semestre (2026-30)', 'IST7191',
     '[{"dia": "martes", "inicio": "13:00", "fin": "15:00"}]');
rollback;

-- sp_mantenimiento hace COMMIT entre pasos y SI cambia datos (es su
-- trabajo): quitale el comentario solo si lo quieres mostrar de verdad.
-- call sp_mantenimiento();


-- -------------------------------------------------------------
-- 7. TRIGGERS EN ACCION (dentro de una transaccion que se deshace)
-- -------------------------------------------------------------
begin;
-- a) BEFORE: al marcar "hecha", el trigger pone completada_en solo
insert into tareas (titulo, tipo) values ('Prueba jurado', 'entrega');
update tareas set estado = 'hecha' where titulo = 'Prueba jurado';
select titulo, estado, completada_en from tareas where titulo = 'Prueba jurado';
-- b) AFTER: la auditoria guardo el INSERT y el UPDATE, con usuario y cambios
select operacion, usuario, cambios from v_auditoria where registro = 'Prueba jurado';
-- c) Proyecto y partes (AFTER, trg_tareas_completada): reabrir una parte
--    reabre el proyecto, y completar la ultima lo cierra otra vez solo.
update tareas set estado = 'pendiente'
 where titulo = 'Presentacion y ensayo de la demo de persistencia';
select titulo, estado, completada_en from tareas where titulo like 'Proyecto final BD%';   -- pendiente
update tareas set estado = 'hecha'
 where titulo = 'Presentacion y ensayo de la demo de persistencia';
select titulo, estado, completada_en from tareas where titulo like 'Proyecto final BD%';   -- hecha otra vez
-- d) Una parte creada sin materia hereda la de su proyecto (BEFORE), y como
--    nace abierta, el proyecto vuelve a pendientes (AFTER).
insert into tareas (titulo, parent_id)
select 'Parte sin materia', id from tareas where titulo like 'Proyecto final BD%';
select t.titulo, m.codigo as materia_heredada
  from tareas t join materias m on m.id = t.materia_id where t.titulo = 'Parte sin materia';
select titulo, estado from tareas where titulo like 'Proyecto final BD%';                  -- pendiente
rollback;

-- e) Una regla que no se puede romper: restriccion de exclusion (sin cruces).
-- ERROR a proposito: Redes el martes 13:00-15:00 choca con Bases de Datos.
begin;
insert into bloques_horario (materia_id, semestre_id, dia_semana, hora_inicio, hora_fin)
select id, semestre_id, 2, '13:00', '15:00' from materias where codigo = 'IST7191';
rollback;


-- -------------------------------------------------------------
-- 8. PERMISOS (ejecutar con una conexion como agente_lector)
-- -------------------------------------------------------------
-- ERROR a proposito: el lector solo puede leer.
-- insert into tareas (titulo) values ('no deberia entrar');
