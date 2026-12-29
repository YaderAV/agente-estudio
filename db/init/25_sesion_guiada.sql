-- =============================================================
-- 25. SESION GUIADA
-- =============================================================
-- Un boton para estudiar sin decidir por donde empezar. Sus pasos:
--
--   recordar  las tarjetas que tocan hoy
--   flojo     lo que mas conviene corregir: lo que creias saber, una corona
--             agrietada o lo ultimo que fallaste
--   resuelve  un ejercicio real de un parcial viejo, en papel y sin mirar
--   mezcla    preguntas nuevas de varias materias, alternadas
--   explica   en las largas, un tema al que ya solo le falta explicarlo
--   cierre    una frase tuya, sin mirar
--
-- Lo que no tiene de que hacerse no sale. La mezcla y la explicacion las
-- escribe el agente (servicios/agente/guiada.py) mientras haces lo primero.
--
-- Es una fila mas de sesiones_estudio, con los pasos en la columna guia: su
-- tiempo cuenta en las mismas cuentas que el de cualquier otra.
-- =============================================================


-- =============================================================
-- 1. QUE HACER
-- =============================================================

-- Lo que mas conviene corregir, todo de una materia. Lo que fallaste hoy
-- no: preguntarlo el mismo dia dice que lo leiste, no que lo sabes.
create or replace function punto_flojo(p_n int default 2) returns jsonb
language sql stable
set search_path = public
as $$
  with m as materialized (
    select m.id, m.codigo, m.nombre, coalesce(m.color, '#8a8a8a') as color
    from materias m join semestres s on s.id = m.semestre_id where s.activo
  ), u as materialized (
    -- La ultima respuesta a cada pregunta, contando las veces que volvio.
    select distinct on (coalesce(p.repite_id, p.id)) coalesce(p.repite_id, p.id) as id, q.materia_id, p.tema_id, p.concepto,
           p.respondida_en as en, not p.acierto or coalesce(p.confianza, 1) = 1 as mal
    from preguntas p join quices q on q.id = p.quiz_id join m on m.id = q.materia_id
    where p.respondida_en is not null and q.tipo <> 'explicacion' and not (q.tipo = 'ubicacion' and p.confianza is null)
    order by coalesce(p.repite_id, p.id), p.respondida_en desc
  ), c as (
    select 1 as va, 'creias' as por, u.id, u.materia_id, u.concepto, u.en, extract(epoch from v.fallo) as orden
    from v_creias v join u on u.id = v.pregunta_id where v.vuelve <= current_date
    union all
    select 2, 'grieta', x.id, m.id, x.concepto, x.en, extract(epoch from x.en)
    from m cross join lateral estado_temas(m.id) e
    cross join lateral (select * from u where u.tema_id = e.tema_id order by u.mal desc, u.en limit 1) x
    where e.agrietada
    union all
    select 3, 'fallo', u.id, u.materia_id, u.concepto, u.en, -extract(epoch from u.en) from u where u.mal
  ), t as (
    select distinct on (id) * from c where (en at time zone tz_local())::date < current_date order by id, va
  ), e as (
    select * from t where materia_id = (select materia_id from t order by va, orden limit 1) order by va, orden limit greatest(p_n, 1)
  )
  select jsonb_build_object('codigo', m.codigo, 'materia', m.nombre, 'color', m.color, 'n', count(*),
           'por', (array_agg(e.por order by e.va, e.orden))[1], 'concepto', (array_agg(e.concepto order by e.va, e.orden))[1],
           'preguntas', jsonb_agg(e.id order by e.va, e.orden))
  from e join m on m.id = e.materia_id group by m.id, m.codigo, m.nombre, m.color;
$$;
comment on function punto_flojo is 'Las preguntas que mas conviene repetir hoy, de una sola materia, y por que.';


-- De que preguntar algo nuevo: el siguiente paso del mapa en varias
-- materias. Van primero las que tienen un parcial cerca, y despues las que
-- hace mas que no practicas. Con el parcial a una semana, su parte es doble.
create or replace function temas_para_mezclar(p_materias int, p_cada int) returns jsonb
language plpgsql stable
set search_path = public
as $$
declare v jsonb := '[]'; m record; v_mapa jsonb; v_temas jsonb; v_n int; v_quedan int := p_materias * p_cada; v_hay int;
begin
  select count(*) into v_hay from materias x join semestres s on s.id = x.semestre_id
  where s.activo and exists (select 1 from temas t join sesion_temas st on st.tema_id = t.id where t.materia_id = x.id);

  for m in
    select x.id, x.codigo, x.nombre, coalesce(x.color, '#8a8a8a') as color, ex.dias
    from materias x
    join semestres s on s.id = x.semestre_id
    cross join lateral (
      select min((t.fecha_limite at time zone tz_local())::date) - current_date as dias from tareas t
      where t.materia_id = x.id and t.tipo in ('parcial', 'quiz') and t.estado in ('pendiente', 'en_progreso')
        and (t.fecha_limite at time zone tz_local())::date between current_date and current_date + 21) ex
    cross join lateral (
      select max(p.respondida_en) as en from preguntas p join quices q on q.id = p.quiz_id where q.materia_id = x.id) u
    where s.activo and exists (select 1 from temas t join sesion_temas st on st.tema_id = t.id where t.materia_id = x.id)
    order by ex.dias nulls last, u.en nulls first, x.codigo
  loop
    exit when v_quedan <= 0;
    v_n := least(v_quedan, case when v_hay = 1 then v_quedan when m.dias <= 7 then 2 * p_cada else p_cada end);
    v_mapa := mapa_de(m.id);
    if v_mapa #>> '{siguiente,tipo}' = 'ubicar' and m.dias is null then
      select jsonb_agg(jsonb_build_object('id', x.tema_id, 'tema', x.tema, 'falta', 'recuerda')) into v_temas
      from temas_para_ubicar(m.id, null, v_n) x;
    else
      select jsonb_agg(jsonb_build_object('id', x.id, 'tema', x.tema, 'falta', x.falta) order by x.turno) into v_temas
      from (select t ->> 'id' as id, t ->> 'tema' as tema, case when (t ->> 'recuerda')::boolean then 'aplica' else 'recuerda' end as falta,
                   -- Con un parcial cerca, primero lo que mas ha salido en los viejos.
                   row_number() over (order by (t ->> 'examen')::boolean desc, case when m.dias is not null then -te.peso_parcial end,
                                               t ->> 'por' is not null, n.i, k.i) as turno
            from jsonb_array_elements(v_mapa -> 'niveles') with ordinality as n(nivel, i)
            cross join jsonb_array_elements(n.nivel -> 'temas') with ordinality as k(t, i)
            join temas te on te.id = (t ->> 'id')::uuid
            where not ((t ->> 'recuerda')::boolean and (t ->> 'aplica')::boolean) and t ->> 'fecha' is not null
            order by turno limit v_n) x;
    end if;
    continue when v_temas is null;
    v := v || jsonb_build_object('codigo', m.codigo, 'materia', m.nombre, 'color', m.color, 'temas', v_temas);
    v_quedan := v_quedan - jsonb_array_length(v_temas);
  end loop;
  return v;
end $$;
comment on function temas_para_mezclar is 'Los temas que siguen en el mapa de varias materias, para una practica que las alterna.';


-- El plan completo para ese tiempo, sin guardar nada: es lo que se ve antes
-- de empezar. Cuenta unos 25 s por tarjeta, minuto y medio por pregunta y
-- ocho por problema. Con un problema de verdad (materia_para_resolver, en el
-- 27), la mezcla es mas corta.
create or replace function plan_guiada(p_minutos int default 25) returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_min    int := greatest(10, least(90, coalesce(p_minutos, 25)));
  v_pasos  jsonb := '[]';
  v_tarj   int := least((resumen_repaso() ->> 'pendientes')::int, round(v_min * 0.7)::int);
  v_flojo  jsonb := punto_flojo(greatest(1, least(3, v_min / 12)));
  v_resuelve jsonb := case when v_min >= 25 then materia_para_resolver() end;
  v_mezcla jsonb;
  v_expl   jsonb;
begin
  if v_tarj > 0 then
    v_pasos := v_pasos || jsonb_build_object('tipo', 'recordar', 'n', v_tarj);
  end if;
  if v_flojo is not null then
    v_pasos := v_pasos || (jsonb_build_object('tipo', 'flojo') || v_flojo);
  end if;
  if v_resuelve is not null then
    v_pasos := v_pasos || (jsonb_build_object('tipo', 'resuelve') || v_resuelve);
  end if;
  -- Si no hay nada que recordar, ese rato es para la mezcla.
  v_mezcla := temas_para_mezclar(case when v_min < 20 or v_min < 40 and v_resuelve is not null then 2 else 3 end,
                                 case when v_min < 40 or v_resuelve is not null then 2 else 3 end + (v_tarj = 0 and v_flojo is null)::int);
  if jsonb_array_length(v_mezcla) > 0 then
    v_pasos := v_pasos || jsonb_build_object('tipo', 'mezcla', 'materias', v_mezcla, 'problema', v_min >= 25 and v_resuelve is null,
                 'n', (select sum(jsonb_array_length(x -> 'temas')) from jsonb_array_elements(v_mezcla) x) + (v_min >= 25 and v_resuelve is null)::int);
  end if;
  if v_min >= 40 then
    select jsonb_build_object('tipo', 'explica', 'tema_id', t.id, 'tema', t.nombre, 'codigo', m.codigo, 'materia', m.nombre,
                              'color', coalesce(m.color, '#8a8a8a')) into v_expl
    from materias m join semestres s on s.id = m.semestre_id
    cross join lateral estado_temas(m.id) e join temas t on t.id = e.tema_id
    where s.activo and e.recuerda is not null and e.explica is null and not e.fallo
    order by e.aplica is null, e.recuerda limit 1;
    if v_expl is not null then v_pasos := v_pasos || v_expl; end if;
  end if;
  return jsonb_build_object('minutos', v_min, 'pasos', v_pasos || '{"tipo": "cierre"}'::jsonb);
end $$;
comment on function plan_guiada is 'Los pasos de una sesion guiada de esos minutos.';


-- =============================================================
-- 2. LLEVARLA
-- =============================================================

-- Preguntas de una materia que ya respondio, otra vez. Van en un quiz propio
-- de la sesion: los de repetir_preguntas se reemplazan unos a otros.
create or replace function repetir_en_guiada(p_ids uuid[], p_titulo text) returns uuid
language sql
set search_path = public
as $$
  select (guardar_quiz(jsonb_build_object('tipo', 'guiada', 'titulo', p_titulo,
    'materia_id', (select q.materia_id from preguntas p join quices q on q.id = p.quiz_id where p.id = p_ids[1]),
    'preguntas', (select jsonb_agg(pregunta_otra_vez(x.id) order by x.i) from unnest(p_ids) with ordinality as x(id, i)))) ->> 'id')::uuid;
$$;
comment on function repetir_en_guiada is 'Un quiz de sesion guiada con preguntas ya vistas de una materia.';


-- Lo que se hizo en ella: cada tarjeta, respuesta y paso terminado.
create or replace function actividad_guiada(p_id uuid) returns table (en timestamptz)
language sql stable
set search_path = public
as $$
  select r.revisado_en from repasos r join sesiones_estudio s on s.id = p_id
  where r.revisado_en between s.inicio_real and coalesce(s.fin_real, now())
  union all
  select p.respondida_en from preguntas p join sesiones_estudio s on s.id = p_id
  where p.respondida_en between s.inicio_real and coalesce(s.fin_real, now())
  union all
  select (x ->> 'hecho_en')::timestamptz from sesiones_estudio s, jsonb_array_elements(s.guia -> 'pasos') x
  where s.id = p_id and x ? 'hecho_en';
$$;
comment on function actividad_guiada is 'Los momentos en que hubo algo de actividad en una sesion guiada.';


-- El rato que de verdad estudiaste: si la dejaste a medias y volviste en la
-- noche, cada pausa cuenta diez minutos como mucho.
create or replace function minutos_guiada(p_id uuid) returns int
language sql stable
set search_path = public
as $$
  select greatest(1, round(extract(epoch from sum(least(x.en - x.antes, interval '10 minutes'))) / 60))::int
  from (select a.en, lag(a.en, 1, s.inicio_real) over (order by a.en) as antes
        from sesiones_estudio s,
             lateral (select en from actividad_guiada(s.id) union all select coalesce(s.fin_real, now())) a
        where s.id = p_id) x;
$$;
comment on function minutos_guiada is 'Minutos de estudio de una sesion guiada, sin las pausas largas.';


-- La sesion como la pinta el panel, con la frase de la anterior. Sin id, la
-- que esta en curso.
create or replace function ver_guiada(p_id uuid default null) returns jsonb
language sql stable
set search_path = public
as $$
  select jsonb_build_object('id', s.id, 'minutos', s.guia -> 'minutos', 'inicio', s.inicio_real, 'van', minutos_guiada(s.id),
    'terminada', s.estado = 'completada', 'frase', s.frase,
    'ultima', (select jsonb_build_object('frase', u.frase, 'en', u.fin_real) from sesiones_estudio u
               where u.frase is not null and u.estado = 'completada' and u.id <> s.id order by u.fin_real desc limit 1),
    'pasos', (
      select jsonb_agg(x.paso - 'preguntas' || jsonb_build_object('hecho', x.paso ? 'hecho_en') || case x.paso ->> 'tipo'
        when 'recordar' then jsonb_build_object('van', (
          select count(distinct r.tarjeta_id) from repasos r where r.revisado_en >= s.inicio_real and r.calificacion > 1))
        when 'cierre' then '{}'
        else jsonb_build_object('listo', x.paso ? 'quices', 'quices', (
          select coalesce(jsonb_agg(q.id order by k.i), '[]') from jsonb_array_elements_text(coalesce(x.paso -> 'quices', '[]')) with ordinality as k(id, i)
          join quices q on q.id = k.id::uuid)) end order by x.i)
      from jsonb_array_elements(s.guia -> 'pasos') with ordinality as x(paso, i)))
  from sesiones_estudio s
  where s.guia is not null and case when p_id is null then s.estado = 'en_progreso' else s.id = p_id end
  order by s.inicio_real desc limit 1;
$$;
comment on function ver_guiada is 'Una sesion guiada con el avance de cada paso; sin id, la que esta en curso.';


-- La que esta en curso. Una que lleva seis horas sin tocarse ya termino: se
-- cierra donde quedo, y la proxima vez el plan es nuevo.
create or replace function guiada_en_curso() returns jsonb
language plpgsql
set search_path = public
as $$
declare v_id uuid; v_ini timestamptz; v_ult timestamptz;
begin
  select s.id, s.inicio_real, greatest(s.inicio_real, (select max(a.en) from actividad_guiada(s.id) a)) into v_id, v_ini, v_ult
  from sesiones_estudio s where s.guia is not null and s.estado = 'en_progreso' order by s.inicio_real desc limit 1;
  if v_ult < now() - interval '6 hours' then
    update sesiones_estudio set fin_real = v_ult where id = v_id;
    perform terminar_guiada(v_id);
    return null;
  end if;
  return case when v_id is not null then ver_guiada(v_id) end;
end $$;
comment on function guiada_en_curso is 'La sesion guiada en curso; cierra antes la que quedo abandonada.';


-- Empieza, o devuelve la que quedo a medias. Si a esta hora habia estudio
-- agendado para un parcial o un tema, es esa sesion: asi cuenta en el plan.
create or replace function empezar_guiada(p_minutos int default 25) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_id uuid; v_plan jsonb; i int; v_ya jsonb := guiada_en_curso();
begin
  if v_ya is not null then
    return jsonb_build_object('ok', true, 'sesion', v_ya);
  elsif exists (select 1 from sesiones_estudio where estado = 'en_progreso') then
    return jsonb_build_object('ok', false, 'error', 'Ya hay una sesión en curso. Termínala antes de empezar otra.');
  end if;

  v_plan := plan_guiada(p_minutos);
  if jsonb_array_length(v_plan -> 'pasos') = 1 then
    return jsonb_build_object('ok', false, 'error', 'Todavía no hay qué practicar: carga una clase o crea unas tarjetas.');
  end if;
  -- El punto flojo y el problema ya estan escritos. Lo demas lo prepara el agente.
  for i in 0 .. jsonb_array_length(v_plan -> 'pasos') - 1 loop
    if v_plan #>> array['pasos', i::text, 'tipo'] = 'flojo' then
      v_plan := jsonb_set(v_plan, array['pasos', i::text, 'quices'], jsonb_build_array(repetir_en_guiada(
        array(select jsonb_array_elements_text(v_plan #> array['pasos', i::text, 'preguntas'])::uuid), 'Tu punto flojo')));
    elsif v_plan #>> array['pasos', i::text, 'tipo'] = 'resuelve' then
      v_ya := quiz_de_banco(resolver_materia(v_plan #>> array['pasos', i::text, 'codigo']), p_n => 1, p_problemas => true);
      v_plan := jsonb_set(v_plan, array['pasos', i::text, 'quices'], case when (v_ya ->> 'ok')::boolean then jsonb_build_array(v_ya -> 'id') else '[]' end);
    end if;
  end loop;

  select se.id into v_id
  from sesiones_estudio se left join tareas t on t.id = se.tarea_id
  where se.estado = 'agendada' and now() >= se.inicio_programado - interval '15 minutes' and now() < se.fin_programado
    and (se.tarea_id is null or t.tipo in ('parcial', 'quiz'))
  order by se.inicio_programado limit 1;
  if v_id is not null then
    update sesiones_estudio set estado = 'en_progreso', inicio_real = now(), guia = v_plan where id = v_id;
  else
    insert into sesiones_estudio (inicio_programado, fin_programado, inicio_real, estado, motivo, guia)
    values (now(), now() + make_interval(mins => (v_plan ->> 'minutos')::int), now(), 'en_progreso', 'Sesión guiada', v_plan)
    returning id into v_id;
  end if;
  return jsonb_build_object('ok', true, 'sesion', ver_guiada(v_id));
end $$;
comment on function empezar_guiada is 'Empieza una sesion guiada de esos minutos, o devuelve la que esta en curso.';


-- Un paso terminado o saltado, contando desde cero.
create or replace function paso_guiada(p_id uuid, p_paso int) returns jsonb
language plpgsql
set search_path = public
as $$
begin
  update sesiones_estudio set guia = jsonb_set(guia, array['pasos', p_paso::text, 'hecho_en'], to_jsonb(now()))
  where id = p_id and estado = 'en_progreso' and guia #> array['pasos', p_paso::text] is not null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Esa sesión ya terminó o no tiene ese paso.');
  end if;
  return jsonb_build_object('ok', true, 'sesion', ver_guiada(p_id));
end $$;
comment on function paso_guiada is 'Da por terminado un paso de la sesion guiada en curso.';


-- Lo que lleva un paso: quices por guardar, o el id de los que ya estan. Si
-- la sesion termino mientras se escribian, no se guarda nada.
create or replace function preparar_guiada(p_id uuid, p_tipo text, p_quices jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare i int; v_ids jsonb := '[]'; x jsonb;
begin
  select x.i - 1 into i from sesiones_estudio s, jsonb_array_elements(s.guia -> 'pasos') with ordinality as x(paso, i)
  where s.id = p_id and s.estado = 'en_progreso' and x.paso ->> 'tipo' = p_tipo for update of s;
  if i is null then
    return jsonb_build_object('ok', false, 'error', 'Esa sesión ya terminó o no tiene ese paso.');
  end if;
  for x in select * from jsonb_array_elements(p_quices) loop
    if jsonb_typeof(x) = 'object' then
      x := guardar_quiz(x || '{"tipo": "guiada"}');
      if not (x ->> 'ok')::boolean then return x; end if;
      x := x -> 'id';
    end if;
    v_ids := v_ids || x;
  end loop;
  update sesiones_estudio set guia = jsonb_set(guia, array['pasos', i::text, 'quices'], v_ids) where id = p_id;
  return jsonb_build_object('ok', true, 'sesion', ver_guiada(p_id));
end $$;
comment on function preparar_guiada is 'Guarda en un paso de la sesion guiada en curso las preguntas que le tocan.';


-- Sin modelo no hay preguntas nuevas: la mezcla sale de las que ya viste
-- otro dia, las que hace mas tiempo primero.
create or replace function reserva_guiada(p_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_quices jsonb := '[]'; v_r jsonb; m record; v_ya uuid[];
begin
  if jsonb_path_exists(ver_guiada(p_id), '$.pasos[*] ? (@.tipo == "mezcla" && @.listo == true)') then
    return jsonb_build_object('ok', true, 'sesion', ver_guiada(p_id));     -- el agente si alcanzo
  end if;
  -- Las del punto flojo ya estan en la sesion.
  select array_agg(p.repite_id) into v_ya from sesiones_estudio s, jsonb_array_elements(s.guia -> 'pasos') x,
    jsonb_array_elements_text(coalesce(x -> 'quices', '[]')) k join preguntas p on p.quiz_id = k::uuid where s.id = p_id and p.repite_id is not null;
  for m in
    select array_agg(x.id) as ids
    from (select u.*, row_number() over (partition by u.materia_id order by u.en) as n
          from (select distinct on (coalesce(p.repite_id, p.id)) coalesce(p.repite_id, p.id) as id, q.materia_id, p.respondida_en as en
                from preguntas p join quices q on q.id = p.quiz_id
                join materias mt on mt.id = q.materia_id join semestres s on s.id = mt.semestre_id
                where s.activo and p.respondida_en is not null and q.tipo <> 'explicacion' and p.tipo = 'opcion'
                order by coalesce(p.repite_id, p.id), p.respondida_en desc) u
          where (u.en at time zone tz_local())::date < current_date and u.id <> all (coalesce(v_ya, '{}'))) x
    where x.n <= 2 group by x.materia_id order by min(x.en) limit 3
  loop
    v_quices := v_quices || to_jsonb(repetir_en_guiada(m.ids, 'Mezcla'));
  end loop;
  v_r := preparar_guiada(p_id, 'mezcla', v_quices);
  if not (v_r ->> 'ok')::boolean then return v_r; end if;
  update sesiones_estudio s set guia = jsonb_set(guia, '{pasos}', (
    select jsonb_agg(case x ->> 'tipo' when 'mezcla' then x || '{"reserva": true}' else x end order by i)
    from jsonb_array_elements(s.guia -> 'pasos') with ordinality as p(x, i))) where id = p_id;
  return jsonb_build_object('ok', true, 'sesion', ver_guiada(p_id));
end $$;
comment on function reserva_guiada is 'La mezcla de una sesion guiada con preguntas ya vistas, para cuando no hay modelo.';


-- Termina con el tiempo de verdad y tu frase. Lo que quedo sin responder
-- se retira: eran preguntas para esta sesion. Si no hiciste nada (la abriste
-- por error), no cuenta como estudio. Devuelve como fue.
create or replace function terminar_guiada(p_id uuid, p_frase text default null) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_s sesiones_estudio; v_quices uuid[]; v_ini timestamptz; v_frase text := nullif(left(btrim(p_frase), 500), ''); v_vacia boolean;
begin
  select * into v_s from sesiones_estudio where id = p_id for update;
  if v_s.guia is null then
    return jsonb_build_object('ok', false, 'error', 'No existe esa sesión guiada.');
  end if;
  select coalesce(array_agg(q::uuid), '{}') into v_quices
  from jsonb_array_elements(v_s.guia -> 'pasos') x, jsonb_array_elements_text(coalesce(x -> 'quices', '[]')) q
  where x ->> 'tipo' in ('flojo', 'resuelve', 'mezcla');
  delete from preguntas where quiz_id = any (v_quices) and respondida_en is null;
  delete from quices q where q.id = any (v_quices) and not exists (select 1 from preguntas p where p.quiz_id = q.id);
  update quices set terminado_en = now() where id = any (v_quices) and terminado_en is null;

  if v_s.estado = 'en_progreso' then
    v_vacia := v_frase is null and not exists (select 1 from repasos where revisado_en >= v_s.inicio_real)
               and not exists (select 1 from preguntas where respondida_en >= v_s.inicio_real);
    if v_vacia and coalesce(v_s.tarea_id, v_s.tema_id) is null then
      delete from sesiones_estudio where id = p_id;
    elsif v_vacia then                              -- era una agendada: lo sigue siendo
      update sesiones_estudio set estado = 'agendada', inicio_real = null, fin_real = null, guia = null where id = p_id;
    end if;
    if v_vacia then
      return jsonb_build_object('ok', true, 'vacia', true, 'mensaje', 'No alcanzaste a hacer nada, así que no se guardó.');
    end if;
    update sesiones_estudio
    set estado = 'completada', fin_real = inicio_real + make_interval(mins => minutos_guiada(p_id)), frase = v_frase
    where id = p_id returning * into v_s;
  end if;

  v_ini := v_s.inicio_real;
  return jsonb_build_object('ok', true, 'minutos', extract(epoch from v_s.fin_real - v_s.inicio_real)::int / 60, 'frase', v_s.frase,
    'mensaje', format('Sesión terminada: %s min.', extract(epoch from v_s.fin_real - v_s.inicio_real)::int / 60),
    'tarjetas', (select count(distinct tarjeta_id) from repasos where revisado_en between v_ini and now() and v_s.guia @> '{"pasos": [{"tipo": "recordar"}]}'),
    'preguntas', (select count(*) from preguntas where quiz_id = any (v_quices)),
    'aciertos', (select count(*) from preguntas where quiz_id = any (v_quices) and acierto),
    'quices', (select coalesce(jsonb_agg(id order by creado_en), '[]') from quices where id = any (v_quices)),
    -- Lo que esta sesion cambio en el mapa.
    'ganado', (
      select coalesce(jsonb_agg(jsonb_build_object('tema', z.nombre, 'codigo', z.codigo, 'color', z.color, 'pruebas', z.pruebas) order by z.nombre), '[]')
      from (select t.nombre, m.codigo, coalesce(m.color, '#8a8a8a') as color,
                   array_remove(array[case when e.recuerda >= v_ini then 'recuerda' end, case when e.explica >= v_ini then 'explica' end,
                                      case when e.aplica >= v_ini then 'aplica' end, case when e.corona >= v_ini then 'corona' end], null) as pruebas
            from (select distinct q.materia_id from preguntas p join quices q on q.id = p.quiz_id where p.respondida_en >= v_ini) x
            join materias m on m.id = x.materia_id
            cross join lateral estado_temas(m.id) e join temas t on t.id = e.tema_id) z
      where cardinality(z.pruebas) > 0),
    'quedan', (resumen_repaso() ->> 'pendientes')::int);
end $$;
comment on function terminar_guiada is 'Cierra una sesion guiada con sus minutos reales y tu frase, y resume que cambio.';
