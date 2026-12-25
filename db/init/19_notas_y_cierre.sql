-- =============================================================
-- 19. NOTAS Y CIERRE DEL DIA
-- =============================================================
-- Notas: cada evaluacion es una tarea con su peso; aqui recibe la nota.
-- notas_de() dice como vas en la materia y cuanto necesitas en lo que
-- falta. La escala es de 0 a 5.
--
-- Cierre: un minuto en la noche para decir que se hizo y que no. Lo que
-- no se hizo vuelve al planificador, como propuesta.
-- =============================================================

alter table tareas add column if not exists nota numeric(4,2);
alter table tareas drop constraint if exists tarea_nota_valida;
alter table tareas add constraint tarea_nota_valida check (nota between 0 and 5);
comment on column tareas.nota is 'Nota obtenida, de 0 a 5. Vacia: aun no ha salido.';

alter table tareas add column if not exists nota_esperada numeric(4,2);
alter table tareas drop constraint if exists tarea_nota_esperada_valida;
alter table tareas add constraint tarea_nota_esperada_valida check (nota_esperada between 0 and 5);
comment on column tareas.nota_esperada is 'La que el estudiante cree que saco, escrita antes de ver la real.';

alter table materias add column if not exists meta_nota numeric(4,2);
alter table materias drop constraint if exists materia_meta_valida;
alter table materias add constraint materia_meta_valida check (meta_nota between 0 and 5);
comment on column materias.meta_nota is 'Nota final a la que apunta el estudiante. Vacia: la preferencia nota_meta.';

create table if not exists cierres (
  fecha     date primary key,
  texto     text,                       -- que aprendio y que le costo, en sus palabras
  creado_en timestamptz not null default now()
);
comment on table cierres is 'Un cierre por dia: lo que el estudiante dice que aprendio y que le costo.';


create or replace function texto_nota(p numeric) returns text
language sql immutable
as $$ select replace(to_char(p, 'FM0.00'), '.', ',') $$;
comment on function texto_nota is 'Una nota como se escribe en Colombia: 3,45.';


-- Cuenta la tarea que tiene peso o nota y cuyo proyecto no tiene peso
-- propio (si lo tiene, sus partes ya van dentro). Lo que falta por
-- calificar es 100 menos lo calificado, este registrado o no.
create or replace function notas_de(p_materia_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  with ev as (
    select t.id, t.titulo, t.tipo, t.estado, t.fecha_limite, t.peso_nota as peso, t.nota, t.nota_esperada as esperada
    from tareas t
    left join tareas p on p.id = t.parent_id and p.estado <> 'cancelada'
    where t.materia_id = p_materia_id and t.estado <> 'cancelada'
      and (t.peso_nota > 0 or t.nota is not null or t.nota_esperada is not null) and coalesce(p.peso_nota, 0) = 0
  ),
  s as (
    select m.id, m.codigo, m.nombre, m.color, m.meta_nota,
           pref('nota_minima', '3.0')::numeric as minima,
           greatest(coalesce(m.meta_nota, pref('nota_meta', '4.0')::numeric),
                    pref('nota_minima', '3.0')::numeric) as meta,
           coalesce((select sum(peso) from ev), 0) as registrado,
           coalesce((select sum(peso) from ev where nota is not null), 0) as evaluado,
           coalesce((select sum(peso * nota) from ev where nota is not null), 0) / 100 as puntos,
           (select count(*) from ev where nota is not null and coalesce(peso, 0) = 0) as sin_peso
    from materias m where m.id = p_materia_id
  ),
  c as (
    select s.*, 100 - evaluado as resto,
           case when evaluado > 0 then round(puntos * 100 / evaluado, 2) end as actual,
           -- Hacia arriba: redondear hacia abajo prometeria pasar con menos.
           case when evaluado < 100 then ceil((minima - puntos) * 10000 / (100 - evaluado)) / 100 end as para_minima,
           case when evaluado < 100 then ceil((meta - puntos) * 10000 / (100 - evaluado)) / 100 end as para_meta
    from s
  ),
  e as (
    select c.*, case
      when registrado > 100                 then 'pesos'
      when evaluado = 0                     then 'sin_notas'
      when resto = 0 and round(puntos, 2) >= minima then 'aprobada'
      when resto = 0 or para_minima > 5     then 'perdida'
      when para_minima <= 0                 then 'asegurada'
      when actual < minima                  then 'riesgo'
      when para_meta > 5                    then 'meta_lejos'
      when actual < meta                    then 'bajo_meta'
      else 'bien' end as estado
    from c
  )
  select jsonb_build_object(
    'materia_id', id, 'codigo', codigo, 'materia', nombre, 'color', color,
    'minima', minima, 'meta', meta, 'meta_propia', meta_nota is not null,
    'registrado', registrado, 'evaluado', evaluado, 'resto', resto,
    'acumulado', round(puntos, 2), 'actual', actual,
    'para_minima', case when estado <> 'pesos' then greatest(para_minima, 0) end,
    'para_meta',   case when estado <> 'pesos' then greatest(para_meta, 0) end,
    'notas_sin_peso', sin_peso, 'estado', estado,
    'mensaje', case estado
      when 'pesos' then format('Los porcentajes suman %s%%: corrige alguno para poder calcular.', registrado::float8)
      when 'sin_notas' then 'Todavía no hay notas.'
      when 'aprobada' then format('Terminaste con %s: aprobada.', texto_nota(puntos))
      when 'perdida' then case when resto = 0
        then format('Terminaste con %s, por debajo de %s.', texto_nota(puntos), texto_nota(minima))
        else format('Ni con 5 en el %s%% que falta llegas a %s. Habla con tu profe sobre las opciones.',
                    resto::float8, texto_nota(minima)) end
      when 'asegurada' then format('Ya pasaste, vas en %s. ', texto_nota(actual)) || case
        when para_meta <= 0 then 'Tu meta también está lista.'
        when para_meta > 5  then format('Tu meta de %s ya no alcanza.', texto_nota(meta))
        else format('Para tu meta de %s necesitas %s en el %s%% que falta.',
                    texto_nota(meta), texto_nota(para_meta), resto::float8) end
      else format('Vas en %s. En el %s%% que falta necesitas %s para pasar', texto_nota(actual),
                  resto::float8, texto_nota(para_minima)) || case
        when para_meta > 5 then format('; tu meta de %s ya no alcanza.', texto_nota(meta))
        else format(' y %s para tu meta de %s.', texto_nota(greatest(para_meta, 0)), texto_nota(meta)) end
      end,
    'evaluaciones', (select coalesce(jsonb_agg(to_jsonb(ev) order by ev.fecha_limite nulls last, ev.titulo), '[]') from ev))
  from e;
$$;
comment on function notas_de is 'Como va una materia: nota actual, cuanto falta por calificar y cuanto se necesita en eso para pasar y para la meta.';


create or replace function resumen_notas() returns jsonb
language sql stable
set search_path = public
as $$
  select coalesce(jsonb_agg(n.j - 'evaluaciones' order by
           array_position(array['perdida','riesgo','pesos','meta_lejos','bajo_meta','bien','asegurada','aprobada','sin_notas'],
                          n.j ->> 'estado'), n.j ->> 'codigo'), '[]')
  from (select notas_de(m.id) as j from materias m join semestres s on s.id = m.semestre_id where s.activo) n;
$$;
comment on function resumen_notas is 'notas_de() de cada materia del semestre activo, la mas delicada primero.';


create or replace function calificar_tarea(p_tarea_id uuid, p_nota numeric default null, p_peso numeric default null)
returns jsonb
language plpgsql
set search_path = public
as $$
declare v tareas; v_n jsonb; v_antes numeric;
begin
  select * into v from tareas where id = p_tarea_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa tarea.');
  end if;
  v_antes := v.nota;
  if v.materia_id is null then
    return jsonb_build_object('ok', false, 'error', format('"%s" no es de ninguna materia: no lleva nota.', v.titulo));
  end if;
  if p_nota not between 0 and 5 then
    return jsonb_build_object('ok', false, 'error', 'La nota va de 0 a 5.');
  end if;
  if p_peso not between 0 and 100 then
    return jsonb_build_object('ok', false, 'error', 'El peso va de 0 a 100.');
  end if;

  -- Con nota, ya se presento. Sin nota (se borro), el estado no cambia.
  update tareas
  set nota = p_nota, peso_nota = coalesce(p_peso, peso_nota),
      estado = case when p_nota is not null then 'hecha' else estado end
  where id = p_tarea_id
  returning * into v;

  v_n := notas_de(v.materia_id);
  return jsonb_build_object('ok', true, 'notas', v_n, 'mensaje',
    case when p_nota is null and v_antes is null then format('"%s": porcentaje guardado.', v.titulo)
         when p_nota is null then format('"%s" quedó sin nota.', v.titulo)
         else format('"%s": %s%s. ', v.titulo, texto_nota(p_nota),
                     case when v.nota_esperada is not null then format(' (esperabas %s)', texto_nota(v.nota_esperada)) else '' end) ||
              case when coalesce(v.peso_nota, 0) = 0
                   then 'Falta su porcentaje para contarla.' else v_n ->> 'mensaje' end end);
end $$;
comment on function calificar_tarea is 'Pone (o borra, con null) la nota de una evaluacion y devuelve como queda la materia.';


-- Decir cuanto esperas antes de ver la nota, y comparar despues, ensena a
-- calcular que tan preparado llegas a un parcial.
create or replace function esperar_nota(p_tarea_id uuid, p_nota numeric) returns jsonb
language plpgsql
set search_path = public
as $$
declare v tareas;
begin
  select * into v from tareas where id = p_tarea_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa tarea.');
  end if;
  if p_nota not between 0 and 5 then
    return jsonb_build_object('ok', false, 'error', 'La nota va de 0 a 5.');
  end if;
  if v.nota is not null then
    return jsonb_build_object('ok', false, 'error', format('"%s" ya tiene nota: %s.', v.titulo, texto_nota(v.nota)));
  end if;
  update tareas set nota_esperada = p_nota where id = p_tarea_id;
  return jsonb_build_object('ok', true, 'mensaje', case when p_nota is null
    then format('"%s" quedó sin nota esperada.', v.titulo)
    else format('Anotado: en "%s" esperas %s. Cuando salga la nota las comparamos.', v.titulo, texto_nota(p_nota)) end);
end $$;
comment on function esperar_nota is 'Anota (o borra, con null) la nota que el estudiante espera en una evaluacion que aun no la tiene.';


create or replace function fijar_meta(p_materia_id uuid, p_meta numeric) returns jsonb
language plpgsql
set search_path = public
as $$
begin
  if p_meta not between 0 and 5 then
    return jsonb_build_object('ok', false, 'error', 'La meta va de 0 a 5.');
  end if;
  update materias set meta_nota = p_meta where id = p_materia_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa materia.');
  end if;
  return jsonb_build_object('ok', true, 'mensaje', 'Meta guardada.', 'notas', notas_de(p_materia_id));
end $$;
comment on function fijar_meta is 'Nota final a la que se apunta en una materia. Con null vuelve a la meta general.';


-- Hasta las 4 de la manana sigue siendo el dia anterior.
create or replace function dia_de_cierre() returns date
language sql stable
set search_path = public
as $$ select ((now() at time zone tz_local()) - interval '4 hours')::date $$;
comment on function dia_de_cierre is 'El dia que se cierra ahora: hasta las 4 am, el anterior.';


create or replace function cierre_dia() returns jsonb
language sql stable
set search_path = public
as $$
  with d as (select dia_de_cierre() as dia),
  abiertas as (
    select v.* from v_pendientes v
    where not exists (select 1 from tareas h where h.parent_id = v.id and h.estado in ('pendiente','en_progreso'))
  )
  select jsonb_build_object(
    'fecha', d.dia, 'manana', d.dia + 1,
    'cerrado_en', (select creado_en from cierres where fecha = d.dia),
    -- Si aun no escribe nada, lo que dijo al cerrar sus sesiones guiadas.
    'texto', coalesce((select texto from cierres where fecha = d.dia),
                      (select string_agg(se.frase, E'\n' order by se.fin_real) from sesiones_estudio se
                       where se.frase is not null and ((se.fin_real at time zone tz_local()) - interval '4 hours')::date = d.dia)),
    'sesiones', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', se.id, 'titulo', coalesce(t.titulo, te.nombre, 'Sesión guiada'), 'codigo', m.codigo, 'color', m.color,
               'inicio', coalesce(se.inicio_real, se.inicio_programado), 'estado', se.estado, 'motivo', se.motivo,
               'minutos', greatest(1, least(720, round(extract(epoch from case when se.estado = 'en_progreso'
                    then least(now() - coalesce(se.inicio_real, se.inicio_programado), se.fin_programado - se.inicio_programado)
                    else se.fin_programado - se.inicio_programado end) / 60)))::int)
             order by se.inicio_programado), '[]')
      from sesiones_estudio se
      left join tareas t on t.id = se.tarea_id
      left join temas te on te.id = se.tema_id
      left join materias m on m.id = coalesce(se.materia_id, t.materia_id, te.materia_id)
      where (se.estado = 'agendada' and se.fin_programado < now() and se.fin_programado > now() - interval '7 days')
         or se.estado = 'en_progreso'),
    'hecho', jsonb_build_object(
      'minutos', coalesce((select minutos_estudio from v_actividad_estudio where dia = d.dia), 0),
      'tarjetas', coalesce((select tarjetas from v_actividad_estudio where dia = d.dia), 0),
      'preguntas', (select count(*) from preguntas where (respondida_en at time zone tz_local())::date = d.dia),
      'tareas', (select coalesce(jsonb_agg(titulo order by completada_en), '[]') from tareas
                 where estado = 'hecha' and (completada_en at time zone tz_local())::date = d.dia)),
    'vencidas', (
      select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'titulo', a.titulo, 'codigo', a.codigo,
               'tipo', a.tipo, 'peso_nota', a.peso_nota, 'fecha_limite', a.fecha_limite) order by a.fecha_limite), '[]')
      from abiertas a where a.fecha_limite < now()),
    'sin_nota', (
      select coalesce(jsonb_agg(to_jsonb(x)), '[]') from (
        select t.id, t.titulo, t.tipo, m.codigo, t.peso_nota, t.nota, t.nota_esperada, t.fecha_limite
        from tareas t
        join materias m on m.id = t.materia_id
        join semestres s on s.id = m.semestre_id
        where s.activo and t.nota is null and t.peso_nota > 0 and t.estado = 'hecha'
        order by t.fecha_limite nulls last limit 5) x),
    'agenda_manana', (select coalesce(jsonb_agg(to_jsonb(c) order by c.inicio, c.fin), '[]')
                      from calendario(d.dia + 1, d.dia + 1) c),
    'entregas', (
      select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'titulo', a.titulo, 'codigo', a.codigo,
               'fecha_limite', a.fecha_limite) order by a.fecha_limite), '[]')
      from abiertas a
      where a.fecha_limite >= greatest(now(), (d.dia + 2)::timestamp at time zone tz_local())
        and a.fecha_limite < (d.dia + 8)::timestamp at time zone tz_local()),
    'por_repasar', (resumen_repaso() ->> 'pendientes')::int)
  from d;
$$;
comment on function cierre_dia is 'La pantalla de cierre: lo hecho hoy, las sesiones sin marcar, lo vencido, las notas que faltan y lo de manana.';


-- p = { texto, sesiones: [ {id, estado: completada|omitida, minutos} ] }
-- Todo o nada. Si algo quedo sin hacer, o a medias, replantea las dos
-- semanas que siguen; el plan nuevo espera confirmacion, como siempre.
create or replace function cerrar_dia(p jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_dia    date := dia_de_cierre();
  v_s      record;
  v_r      jsonb;
  v_plan   jsonb;
  v_hechas int := 0;
  v_no     int := 0;
  v_falta  boolean := false;
begin
  for v_s in
    select x.estado as marca, x.minutos, se.id, se.estado, se.tarea_id,
           extract(epoch from se.fin_programado - se.inicio_programado) / 60 as previstos
    from jsonb_to_recordset(coalesce(p -> 'sesiones', '[]')) as x(id uuid, estado text, minutos int)
    left join sesiones_estudio se on se.id = x.id
  loop
    continue when v_s.estado in ('completada', 'omitida');     -- ya estaba marcada
    v_r := marcar_sesion(v_s.id, v_s.marca, case when v_s.marca = 'completada' then v_s.minutos end);
    if not (v_r ->> 'ok')::boolean then
      raise exception using errcode = 'P0C01', message = v_r ->> 'error';
    end if;
    if v_s.marca = 'completada' then v_hechas := v_hechas + 1; else v_no := v_no + 1; end if;
    if v_s.tarea_id is not null and (v_s.marca = 'omitida' or v_s.minutos < v_s.previstos) then
      v_falta := true;
    end if;
  end loop;

  insert into cierres (fecha, texto) values (v_dia, nullif(btrim(p ->> 'texto'), ''))
  on conflict (fecha) do update set texto = coalesce(excluded.texto, cierres.texto), creado_en = now();

  if v_falta then v_plan := planificar(v_dia + 1, v_dia + 14); end if;

  return jsonb_build_object('ok', true, 'hechas', v_hechas, 'omitidas', v_no,
    'desde', v_dia + 1, 'hasta', v_dia + 14,
    'plan', coalesce(v_plan -> 'plan', '[]'),
    'sin_espacio', coalesce(v_plan -> 'sin_espacio_suficiente', '[]'),
    'mensaje', 'Día cerrado.');
exception when sqlstate 'P0C01' then
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;
comment on function cerrar_dia is 'Guarda el cierre: marca las sesiones, anota lo aprendido y vuelve a proponer lo que quedo sin hacer.';
