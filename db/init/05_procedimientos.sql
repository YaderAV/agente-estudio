-- =============================================================
-- PROCEDIMIENTOS ALMACENADOS
-- =============================================================
-- Diferencia con las funciones: un PROCEDURE se invoca con CALL, no
-- devuelve un valor en un SELECT y puede controlar la transaccion
-- (COMMIT / ROLLBACK adentro). Se usan para las operaciones de
-- administracion: configurar un semestre nuevo, activarlo, cerrarlo
-- y el mantenimiento periodico.
--
-- Errores con RAISE EXCEPTION en prosa: quien llama (la API o la CLI)
-- se los muestra tal cual al usuario.
-- =============================================================


-- Crea o actualiza un semestre. Devuelve su id por el parametro INOUT.
--   call sp_configurar_semestre('6to semestre (2026-30)', '2026-07-27',
--                               '2026-12-12', 6, '2026-30', '6to semestre', null);
create or replace procedure sp_configurar_semestre(
  p_nombre       text,
  p_fecha_inicio date,
  p_fecha_fin    date,
  p_numero       int  default null,
  p_periodo      text default null,
  p_carpeta      text default null,
  inout p_id     uuid default null
)
language plpgsql
set search_path = public
as $$
begin
  if p_fecha_fin <= p_fecha_inicio then
    raise exception 'El semestre "%" termina (%) antes de empezar (%).',
      p_nombre, p_fecha_fin, p_fecha_inicio;
  end if;

  insert into semestres (nombre, numero, periodo, carpeta, fecha_inicio, fecha_fin)
  values (p_nombre, p_numero, p_periodo, p_carpeta, p_fecha_inicio, p_fecha_fin)
  on conflict (nombre) do update
    set numero       = excluded.numero,
        periodo      = excluded.periodo,
        carpeta      = excluded.carpeta,
        fecha_inicio = excluded.fecha_inicio,
        fecha_fin    = excluded.fecha_fin
  returning id into p_id;
end $$;


-- Deja un solo semestre activo. Las dos actualizaciones van en este
-- orden por el indice unico parcial semestre_unico_activo.
create or replace procedure sp_activar_semestre(p_nombre text)
language plpgsql
set search_path = public
as $$
begin
  if not exists (select 1 from semestres where nombre = p_nombre) then
    raise exception 'No existe el semestre "%". Los que hay: %', p_nombre,
      (select string_agg(nombre, ', ' order by fecha_inicio) from semestres);
  end if;

  update semestres set activo = false where activo and nombre <> p_nombre;
  update semestres set activo = true  where nombre = p_nombre and not activo;

  raise notice 'Semestre activo: %', p_nombre;
end $$;


-- Crea o actualiza una materia dentro de un semestre.
create or replace procedure sp_registrar_materia(
  p_semestre  text,
  p_codigo    text,
  p_nrc       text,
  p_nombre    text,
  p_profesor  text default null,
  p_color     text default null,
  p_carpeta   text default null,
  p_creditos  int  default null,
  inout p_id  uuid default null
)
language plpgsql
set search_path = public
as $$
declare v_semestre_id uuid;
begin
  select id into v_semestre_id from semestres where nombre = p_semestre;
  if v_semestre_id is null then
    raise exception 'No existe el semestre "%". Crealo primero con sp_configurar_semestre.',
      p_semestre;
  end if;

  insert into materias (semestre_id, codigo, nrc, nombre, profesor, color, carpeta, creditos)
  values (v_semestre_id, p_codigo, p_nrc, p_nombre, p_profesor, p_color, p_carpeta,
          p_creditos::smallint)
  on conflict on constraint materia_codigo_unico_por_semestre do update
    set nrc       = excluded.nrc,
        nombre    = excluded.nombre,
        profesor  = excluded.profesor,
        color     = excluded.color,
        carpeta   = excluded.carpeta,
        creditos  = excluded.creditos
  returning id into p_id;
exception
  when check_violation then
    raise exception 'Color invalido para %: "%". Usa formato #RRGGBB.', p_codigo, p_color;
  when unique_violation then
    raise exception 'El NRC % ya lo usa otra materia en "%".', p_nrc, p_semestre;
end $$;


-- Reemplaza el horario completo de una materia. p_bloques es un
-- arreglo JSON: [{"dia":"martes","inicio":"12:00","fin":"14:00",
--                 "salon":"23C","modalidad":"presencial"}, ...]
-- Todo o nada: si un bloque choca, no queda ninguno a medias.
create or replace procedure sp_reemplazar_horario(
  p_semestre text,
  p_codigo   text,
  p_bloques  jsonb
)
language plpgsql
set search_path = public
as $$
declare
  v_materia_id  uuid;
  v_semestre_id uuid;
  v_b           jsonb;
  v_dia         int;
  v_dias        text[] := array['lunes','martes','miercoles','jueves',
                                 'viernes','sabado','domingo'];
begin
  select m.id, m.semestre_id into v_materia_id, v_semestre_id
  from materias m join semestres s on s.id = m.semestre_id
  where s.nombre = p_semestre and m.codigo = upper(btrim(p_codigo));

  if v_materia_id is null then
    raise exception 'La materia % no esta registrada en "%".', p_codigo, p_semestre;
  end if;

  delete from bloques_horario where materia_id = v_materia_id;

  for v_b in select value from jsonb_array_elements(coalesce(p_bloques, '[]'::jsonb)) loop
    v_dia := case
      when (v_b->>'dia') ~ '^[1-7]$' then (v_b->>'dia')::int
      else array_position(v_dias, unaccent(lower(btrim(v_b->>'dia'))))
    end;
    if v_dia is null then
      raise exception 'Dia invalido "%" en el horario de %. Usa lunes..domingo o 1..7.',
        v_b->>'dia', p_codigo;
    end if;

    begin
      insert into bloques_horario (materia_id, semestre_id, dia_semana,
                                   hora_inicio, hora_fin, salon, modalidad)
      values (v_materia_id, v_semestre_id, v_dia,
              (v_b->>'inicio')::time, (v_b->>'fin')::time,
              v_b->>'salon', coalesce(v_b->>'modalidad', 'presencial'));
    exception
      when exclusion_violation then
        raise exception 'El bloque de % el % de % a % se cruza con otra clase del semestre.',
          p_codigo, v_dias[v_dia], v_b->>'inicio', v_b->>'fin';
      when check_violation then
        raise exception 'Bloque invalido de % el %: revisa que fin > inicio y la modalidad.',
          p_codigo, v_dias[v_dia];
    end;
  end loop;
end $$;


-- Archiva un semestre: cancela lo que quedo abierto, descarta las
-- sesiones de estudio pendientes y lo desactiva. Nada se borra: el
-- semestre sigue consultable en v_semestres y en la busqueda.
create or replace procedure sp_cerrar_semestre(p_nombre text)
language plpgsql
set search_path = public
as $$
declare
  v_id       uuid;
  v_tareas   int;
  v_sesiones int;
begin
  select id into v_id from semestres where nombre = p_nombre;
  if v_id is null then
    raise exception 'No existe el semestre "%".', p_nombre;
  end if;

  update tareas t set estado = 'cancelada'
  from materias m
  where t.materia_id = m.id and m.semestre_id = v_id
    and t.estado in ('pendiente','en_progreso');
  get diagnostics v_tareas = row_count;

  update sesiones_estudio se set estado = 'omitida'
  from materias m
  where se.materia_id = m.id and m.semestre_id = v_id
    and se.estado in ('propuesta','agendada');
  get diagnostics v_sesiones = row_count;

  update semestres set activo = false where id = v_id;

  raise notice 'Semestre "%" cerrado: % tareas canceladas, % sesiones descartadas.',
    p_nombre, v_tareas, v_sesiones;
end $$;


-- Mantenimiento periodico. Hace COMMIT entre pasos: si el ultimo
-- falla, los anteriores ya quedaron guardados. Por eso es PROCEDURE y
-- no FUNCTION (una funcion no puede hacer COMMIT).
-- Debe llamarse con CALL fuera de una transaccion explicita.
-- Sin clausula SET: un procedimiento con SET no puede hacer COMMIT.
create or replace procedure sp_mantenimiento()
language plpgsql
as $$
declare v_res jsonb; v_n int;
begin
  -- 1. Propuestas cuya fecha ya paso
  v_res := purgar_propuestas_vencidas();
  raise notice 'Propuestas vencidas descartadas: %', v_res->>'purgadas';
  commit;

  -- 2. Sesiones de estudio que nunca se marcaron
  update sesiones_estudio set estado = 'omitida'
  where estado in ('propuesta','agendada')
    and fin_programado < now() - interval '1 day';
  get diagnostics v_n = row_count;
  raise notice 'Sesiones vencidas marcadas como omitidas: %', v_n;
  commit;

  -- 3. Historial de chat viejo
  delete from conversaciones where creado_en < now() - interval '90 days';
  get diagnostics v_n = row_count;
  raise notice 'Mensajes de chat antiguos borrados: %', v_n;
  commit;

  -- 4. Bitacora de llamadas al LLM
  delete from uso_llm where fecha < now() - interval '90 days';
  get diagnostics v_n = row_count;
  raise notice 'Registros de uso del LLM antiguos borrados: %', v_n;
  commit;

  -- 4b. Sesiones del panel vencidas y accesos viejos (09_panel.sql)
  v_n := panel_limpiar();
  raise notice 'Sesiones y accesos antiguos del panel borrados: %', v_n;
  commit;

  -- 5. Vistas materializadas
  perform refrescar_carga_semanal();
  perform refrescar_lexemas();
  raise notice 'mv_carga_semanal y mv_lexemas refrescadas.';
  commit;

  -- 6. Estadisticas para el planificador de consultas
  perform analizar_tablas();
  raise notice 'Estadisticas actualizadas (ANALYZE).';
  commit;
end $$;
