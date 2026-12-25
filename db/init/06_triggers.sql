-- =============================================================
-- TRIGGERS
-- =============================================================
-- La logica de negocio vive en la base, no en la aplicacion: da
-- igual si el cambio viene del bot, de la API, de Adminer o de psql,
-- las reglas se cumplen igual.
--
--   BEFORE: puede modificar NEW antes de que se guarde.
--   AFTER : ve el cambio ya hecho; sirve para efectos en otras tablas.
--   OLD   : la fila como estaba (UPDATE, DELETE).
--   NEW   : la fila como va a quedar (INSERT, UPDATE).
--
-- "create or replace trigger" (PG14+) los hace idempotentes.
-- =============================================================


-- -------------------------------------------------------------
-- 1. actualizado_en automatico (BEFORE UPDATE)
-- -------------------------------------------------------------
create or replace function fn_set_actualizado_en() returns trigger
language plpgsql as $$
begin
  new.actualizado_en := now();
  return new;
end $$;

create or replace trigger trg_materias_actualizado
  before update on materias
  for each row execute function fn_set_actualizado_en();

create or replace trigger trg_tareas_actualizado
  before update on tareas
  for each row execute function fn_set_actualizado_en();

create or replace trigger trg_ideas_actualizado
  before update on ideas
  for each row execute function fn_set_actualizado_en();


-- Una idea convertida en tarea vuelve a "nueva" si esa tarea se borra.
-- Sin esto, borrar una materia con una tarea asi fallaba.
create or replace function fn_idea_sin_tarea() returns trigger
language plpgsql as $$
begin
  if new.estado = 'convertida' and new.tarea_id is null then
    new.estado := 'nueva';
  end if;
  return new;
end $$;
comment on function fn_idea_sin_tarea is 'Trigger BEFORE: la idea vuelve a nueva cuando se borra la tarea en que se convirtio.';

create or replace trigger trg_ideas_sin_tarea
  before update of tarea_id on ideas
  for each row execute function fn_idea_sin_tarea();


-- -------------------------------------------------------------
-- 2. Normalizar materias (BEFORE INSERT OR UPDATE)
-- -------------------------------------------------------------
-- "ist7111 " y "IST7111" son la misma materia. Se normaliza antes
-- de guardar para que las restricciones UNIQUE lo detecten.
create or replace function fn_normalizar_materia() returns trigger
language plpgsql as $$
begin
  new.codigo := upper(btrim(new.codigo));
  new.nrc    := btrim(new.nrc);
  new.nombre := btrim(new.nombre);
  if new.color is not null then
    new.color := upper(new.color);
  end if;
  return new;
end $$;

create or replace trigger trg_materias_normalizar
  before insert or update on materias
  for each row execute function fn_normalizar_materia();


-- -------------------------------------------------------------
-- 3. Coherencia de la tarea (BEFORE INSERT OR UPDATE)
-- -------------------------------------------------------------
-- La restriccion tarea_completada_coherente exige que estado='hecha'
-- y completada_en vayan juntos. En vez de obligar a cada cliente a
-- mandar las dos columnas, el trigger pone la fecha solo.
-- Ademas, una parte que se crea sin materia hereda la de su proyecto:
-- asi aparece en el curso aunque quien la cree (el agente, DBeaver)
-- solo diga de que proyecto es.
create or replace function fn_tareas_estado() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' and new.parent_id is not null and new.materia_id is null then
    select materia_id into new.materia_id from tareas where id = new.parent_id;
  end if;

  if new.estado = 'hecha' and new.completada_en is null then
    new.completada_en := now();
  elsif new.estado <> 'hecha' then
    new.completada_en := null;
  end if;
  return new;
end $$;

create or replace trigger trg_tareas_estado
  before insert or update of estado on tareas
  for each row execute function fn_tareas_estado();


-- -------------------------------------------------------------
-- 4. Proyectos y sus partes (AFTER INSERT OR UPDATE OF estado)
-- -------------------------------------------------------------
-- Al cerrar una tarea (hecha o cancelada):
-- a) Las sesiones de estudio futuras de esa tarea ya no hacen falta.
-- b) Cancelar un proyecto cancela las partes que le quedaban, y
--    marcarlo como hecho marca hechas las que faltaban: quien dice
--    "ya lo entregue" no deja partes colgando en pendientes.
-- c) Si a un proyecto ABIERTO ya no le quedan partes pendientes y al
--    menos una se hizo, el proyecto se marca como hecho.
-- Al abrir una parte (una nueva, o una hecha que se reabre):
-- d) Si su proyecto estaba hecho, se reabre: no puede estar terminado
--    con una parte por hacer.
-- Cada cambio al padre dispara este mismo trigger sobre el, asi que
-- (c) y (d) suben por el arbol de proyectos hasta donde haga falta.
--
-- Las dos condiciones de (c) importan. Sin ellas, sp_cerrar_semestre
-- (que cancela todo de un golpe) dejaba los proyectos sin terminar
-- como "hechos" y con fecha de completado: las subtareas canceladas
-- "cerraban" al padre que acababa de cancelarse.
create or replace function fn_tareas_completada() returns trigger
language plpgsql as $$
begin
  if tg_op = 'UPDATE' and old.estado is not distinct from new.estado then
    return null;
  end if;

  -- Cerrar solo cuenta como cambio: una tarea que se inserta ya hecha
  -- (importada, de la demo) no arrastra a su proyecto.
  if tg_op = 'UPDATE' and new.estado in ('hecha','cancelada') then
    update sesiones_estudio
    set estado = 'omitida'
    where tarea_id = new.id
      and estado in ('propuesta','agendada')
      and inicio_programado > now();

    update tareas set estado = new.estado
    where parent_id = new.id and estado in ('pendiente','en_progreso');

    if new.parent_id is not null
       and not exists (select 1 from tareas
                       where parent_id = new.parent_id
                         and estado in ('pendiente','en_progreso'))
       and exists (select 1 from tareas
                   where parent_id = new.parent_id and estado = 'hecha') then
      update tareas set estado = 'hecha'
      where id = new.parent_id and estado in ('pendiente','en_progreso');
    end if;

  elsif new.estado in ('pendiente','en_progreso') and new.parent_id is not null then
    -- La parte quedo abierta: nueva, o reabierta desde hecha/cancelada.
    update tareas set estado = 'pendiente'
    where id = new.parent_id and estado = 'hecha';
  end if;

  return null;   -- en AFTER el valor de retorno se ignora
end $$;

-- Sin WHEN: en un trigger de INSERT no existe OLD, asi que la
-- condicion "cambio el estado" se revisa dentro de la funcion.
create or replace trigger trg_tareas_completada
  after insert or update of estado on tareas
  for each row
  execute function fn_tareas_completada();


-- -------------------------------------------------------------
-- 5. Sesion de estudio completada (AFTER UPDATE)
-- -------------------------------------------------------------
-- Estudiar un tema resetea su reloj de repaso, y el tiempo
-- estudiado se suma al esfuerzo real de la tarea. Con eso el
-- planificador sabe cuanto falta de verdad.
create or replace function fn_sesion_completada() returns trigger
language plpgsql as $$
declare v_min int;
begin
  v_min := round(extract(epoch from
             coalesce(new.fin_real, new.fin_programado)
           - coalesce(new.inicio_real, new.inicio_programado)) / 60);

  if new.tema_id is not null then
    update temas
    set ultimo_contacto = greatest(coalesce(ultimo_contacto, '-infinity'::timestamptz),
                                   coalesce(new.fin_real, now()))
    where id = new.tema_id;
  end if;

  if new.tarea_id is not null then
    update tareas
    set esfuerzo_real_min = coalesce(esfuerzo_real_min, 0) + v_min,
        estado = case when estado = 'pendiente' then 'en_progreso' else estado end
    where id = new.tarea_id;
  end if;

  return null;
end $$;

create or replace trigger trg_sesion_completada
  after update of estado on sesiones_estudio
  for each row
  when (new.estado = 'completada' and old.estado <> 'completada')
  execute function fn_sesion_completada();


-- -------------------------------------------------------------
-- 6. Propuestas resueltas (BEFORE UPDATE)
-- -------------------------------------------------------------
create or replace function fn_propuestas_resuelta() returns trigger
language plpgsql as $$
begin
  if new.estado <> 'pendiente' and old.estado = 'pendiente' then
    new.resuelta_en := now();
  elsif new.estado = 'pendiente' then
    new.resuelta_en := null;
  end if;
  return new;
end $$;

create or replace trigger trg_propuestas_resuelta
  before update of estado on propuestas
  for each row execute function fn_propuestas_resuelta();


-- -------------------------------------------------------------
-- 7. No editar semestres cerrados (BEFORE INSERT OR UPDATE)
-- -------------------------------------------------------------
-- Un semestre inactivo cuya fecha de fin ya paso es historia. No se
-- le pueden agregar tareas nuevas: protege el historial de errores
-- del agente (crear el taller en la materia del semestre pasado).
create or replace function fn_proteger_semestre_cerrado() returns trigger
language plpgsql as $$
declare v_nombre text;
begin
  if new.materia_id is null then
    return new;
  end if;

  select s.nombre into v_nombre
  from materias m join semestres s on s.id = m.semestre_id
  where m.id = new.materia_id
    and not s.activo
    and s.fecha_fin < current_date;

  if v_nombre is not null and tg_op = 'INSERT' and new.origen <> 'importado' then
    raise exception 'El semestre "%" ya esta cerrado; no se le pueden agregar tareas.',
      v_nombre
      using hint = 'Activa el semestre o usa origen=importado para cargar historial.';
  end if;
  return new;
end $$;

create or replace trigger trg_tareas_semestre_cerrado
  before insert on tareas
  for each row execute function fn_proteger_semestre_cerrado();


-- -------------------------------------------------------------
-- 8. AUDITORIA generica (AFTER INSERT OR UPDATE OR DELETE)
-- -------------------------------------------------------------
-- Una sola funcion sirve para todas las tablas: guarda OLD y NEW
-- como jsonb y, en los UPDATE, solo las columnas que cambiaron.
-- SECURITY DEFINER: escribe en auditoria con permisos del duenio,
-- asi el rol de la app no necesita (ni tiene) permiso de escritura
-- sobre la bitacora.
create or replace function fn_auditoria() returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_antes   jsonb;
  v_despues jsonb;
  v_cambios jsonb;
begin
  if tg_op in ('UPDATE','DELETE') then v_antes   := to_jsonb(old); end if;
  if tg_op in ('INSERT','UPDATE') then v_despues := to_jsonb(new); end if;

  if tg_op = 'UPDATE' then
    select jsonb_object_agg(d.key, jsonb_build_object('antes', v_antes->d.key,
                                                     'despues', d.value))
      into v_cambios
    from jsonb_each(v_despues) d
    where d.key not in ('actualizado_en')
      and d.value is distinct from v_antes->d.key;

    -- Un UPDATE que no cambio nada no vale una fila de auditoria.
    if v_cambios is null then
      return null;
    end if;
  end if;

  insert into auditoria (tabla, operacion, registro_id, antes, despues, cambios, usuario)
  values (tg_table_name, tg_op,
          coalesce((v_despues->>'id')::uuid, (v_antes->>'id')::uuid),
          v_antes, v_despues, v_cambios, session_user);

  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array[
    'semestres','materias','bloques_horario','tareas','eventos',
    'sesiones_estudio','propuestas','ideas'
  ] loop
    execute format(
      'create or replace trigger trg_%1$s_auditoria
         after insert or update or delete on %1$I
         for each row execute function fn_auditoria()', t);
  end loop;
end $$;
