-- =============================================================
-- 20. REVISION SEMANAL
-- =============================================================
-- Diez minutos el domingo: que paso en la semana, que funciono y UN
-- cambio para la siguiente. Ese cambio se guarda y vuelve a salir en la
-- revision que sigue, para saber si sirvio.
--
-- Las semanas van de lunes a domingo. El tiempo que tardas en cada tipo
-- de tarea sale de estimar_tiempo() (15_planificador.sql).
--
-- Para saber si todo esto sirve: semanas_de_estudio() pone lado a lado
-- las ultimas ocho semanas y notas_esperadas(), lo que creias que ibas a
-- sacar y lo que sacaste.
-- =============================================================

create table if not exists revisiones (
  semana    date primary key check (extract(isodow from semana) = 1),
  ajuste    text,                       -- que va a cambiar la semana siguiente
  creado_en timestamptz not null default now()
);
comment on table revisiones is 'Una revision por semana (su lunes) y el cambio que el estudiante decidio probar.';


-- Lunes y martes todavia se revisa la semana que termino.
create or replace function semana_de_revision() returns date
language sql stable
set search_path = public
as $$ select date_trunc('week', dia_de_cierre() - 2)::date $$;
comment on function semana_de_revision is 'El lunes de la semana que toca revisar: hasta el martes, la anterior.';


-- Las clases que ya pasaron y cuando se cargo cada una. En festivo o dia
-- libre no hubo clase, salvo que haya una cargada.
create or replace function clases_dadas(p_desde date, p_hasta date)
returns table (codigo text, materia text, fecha date, fin timestamptz, cargada_en timestamptz)
language sql stable
set search_path = public
as $$
  with c as (
    select c.codigo, (c.inicio at time zone tz_local())::date as fecha, max(c.fin) as fin
    from calendario(p_desde, p_hasta) c where c.tipo = 'clase' and c.fin < now() group by 1, 2
  ), x as (
    select c.codigo, m.nombre, c.fecha, c.fin,
           (select min(k.creado_en) from sesiones_clase k where k.materia_id = m.id and k.fecha = c.fecha) as cargada_en
    from c join materias m on m.codigo = c.codigo join semestres s on s.id = m.semestre_id and s.activo
  )
  select * from x where x.cargada_en is not null or not es_dia_libre(x.fecha);
$$;
comment on function clases_dadas is 'Las clases del horario que ya pasaron, sin festivos ni dias libres, y cuando se cargo cada una.';


-- Una clase va a tiempo si se cargo en las 24 horas siguientes. La que
-- todavia esta dentro de ese plazo no cuenta.
create or replace function semanas_de_estudio(p_hasta date default null) returns jsonb
language sql stable
set search_path = public
as $$
  with d as (select date_trunc('week', coalesce(p_hasta, dia_de_cierre()))::date as ultima),
  w as (
    select g::date as semana from d, generate_series(d.ultima - 49, d.ultima, interval '7 days') g
    where g::date >= (select min(dia) from v_actividad_estudio)      -- mas atras no hay registro de estudio
  ),
  a as (
    select date_trunc('week', dia)::date as semana, sum(minutos_estudio) as minutos,
           count(*) filter (where tarjetas + preguntas > 0) as repaso
    from v_actividad_estudio group by 1
  ),
  s as (
    select date_trunc('week', inicio_programado at time zone tz_local())::date as semana,
           count(*) as total, count(*) filter (where estado = 'completada') as hechas
    from sesiones_estudio
    where fin_programado <= now() and estado in ('completada', 'omitida', 'agendada') group by 1
  ),
  c as (
    select date_trunc('week', x.fecha)::date as semana, count(*) as total,
           count(*) filter (where x.cargada_en <= x.fin + interval '24 hours') as a_tiempo
    from d, clases_dadas(d.ultima - 49, d.ultima + 6) x
    where x.cargada_en is not null or x.fin + interval '24 hours' < now() group by 1
  )
  select coalesce(jsonb_agg(jsonb_build_object('semana', semana, 'minutos', coalesce(a.minutos, 0),
           'dias_repaso', coalesce(a.repaso, 0), 'sesiones', coalesce(s.total, 0), 'hechas', coalesce(s.hechas, 0),
           'clases', coalesce(c.total, 0), 'a_tiempo', coalesce(c.a_tiempo, 0)) order by semana desc), '[]')
  from w left join a using (semana) left join s using (semana) left join c using (semana)
  where a.minutos > 0 or a.repaso > 0 or s.total > 0 or c.total > 0;
$$;
comment on function semanas_de_estudio is 'Hasta ocho semanas: minutos, dias con repaso, sesiones cumplidas y clases cargadas en menos de 24 horas.';


create or replace function notas_esperadas() returns jsonb
language sql stable
set search_path = public
as $$
  with e as (
    select t.titulo, m.codigo, t.nota_esperada as esperada, t.nota
    from tareas t left join materias m on m.id = t.materia_id
    where t.nota is not null and t.nota_esperada is not null and t.estado <> 'cancelada'
    order by coalesce(t.fecha_limite, t.completada_en) desc nulls last limit 8
  ), p as (
    select count(*) as n, round(avg(esperada - nota), 1) as d from e
  )
  select jsonb_build_object('evaluaciones', (select coalesce(jsonb_agg(to_jsonb(e)), '[]') from e), 'mensaje', case
    when n < 3 then null
    when d >= 0.3 then format('Sueles esperar %s más de lo que sacas. Haz un simulacro antes del próximo parcial: te muestra qué falta cuando todavía hay tiempo.', texto_nota(d))
    when d <= -0.3 then format('Sueles sacar %s más de lo que esperas: sabes más de lo que crees.', texto_nota(-d))
    else 'Sabes calcular cómo te va: esperas casi lo mismo que sacas.' end)
  from p;
$$;
comment on function notas_esperadas is 'Las ultimas ocho evaluaciones con nota esperada y real, y que dice la diferencia (con tres o mas).';


create or replace function revision_semanal(p_semana date default null) returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  d  date := date_trunc('week', coalesce(p_semana, semana_de_revision()))::date;
  h  date := d + 6;
  t0 timestamptz := d::timestamp at time zone tz_local();
  t1 timestamptz := (d + 7)::timestamp at time zone tz_local();
  v_dias jsonb; v_min int; v_antes int; v_tarj int; v_dias_est int; v_dias_rep int;
  v_ses jsonb; v_prac jsonb; v_sin jsonb; v_clases int; v_hechas jsonb; v_venc jsonb;
  v_flojos jsonb; v_tiempos jsonb; v_aprende jsonb; v_sug jsonb := '[]';
  v_pend int := (resumen_repaso() ->> 'pendientes')::int;
begin
  select jsonb_agg(jsonb_build_object('dia', g::date, 'min', coalesce(a.minutos_estudio, 0),
           'tarjetas', coalesce(a.tarjetas, 0), 'preguntas', coalesce(a.preguntas, 0)) order by g),
         coalesce(sum(a.minutos_estudio), 0), coalesce(sum(a.tarjetas), 0),
         count(*) filter (where a.minutos_estudio + a.tarjetas + a.preguntas > 0),
         count(*) filter (where a.tarjetas + a.preguntas > 0)
    into v_dias, v_min, v_tarj, v_dias_est, v_dias_rep
  from generate_series(d, h, interval '1 day') g left join v_actividad_estudio a on a.dia = g::date;
  select coalesce(sum(minutos_estudio), 0) into v_antes from v_actividad_estudio where dia between d - 7 and d - 1;

  -- Lo planeado que ya paso. Una propuesta sin confirmar no era un plan.
  select jsonb_build_object('total', count(*), 'hechas', count(*) filter (where estado = 'completada'),
           'omitidas', count(*) filter (where estado = 'omitida'),
           'sin_marcar', count(*) filter (where estado = 'agendada'))
    into v_ses
  from sesiones_estudio
  where inicio_programado >= t0 and inicio_programado < t1 and fin_programado <= now()
    and estado in ('completada', 'omitida', 'agendada');

  select jsonb_build_object('total', count(*), 'aciertos', count(*) filter (where acierto),
           'trampas', count(*) filter (where trampa_opcion is not null),
           'caidas', count(*) filter (where respuesta = trampa_opcion),
           'seguras', count(*) filter (where confianza = 3),
           'seguras_mal', count(*) filter (where confianza = 3 and not acierto))
    into v_prac
  from preguntas where respondida_en >= t0 and respondida_en < t1;

  select count(*), coalesce(jsonb_agg(jsonb_build_object('codigo', x.codigo, 'materia', x.materia, 'fecha', x.fecha)
                                      order by x.fecha) filter (where x.cargada_en is null), '[]')
    into v_clases, v_sin from clases_dadas(d, h) x;

  select coalesce(jsonb_agg(jsonb_build_object('titulo', t.titulo, 'codigo', m.codigo,
           'estimado', coalesce(t.esfuerzo_est_min, esfuerzo_por_defecto(t.tipo, t.peso_nota)),
           'real', t.esfuerzo_real_min) order by t.completada_en), '[]')
    into v_hechas
  from tareas t left join materias m on m.id = t.materia_id
  where t.estado = 'hecha' and t.completada_en >= t0 and t.completada_en < t1;

  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'titulo', v.titulo, 'codigo', v.codigo,
           'fecha_limite', v.fecha_limite) order by v.fecha_limite), '[]')
    into v_venc from v_pendientes v where v.fecha_limite < now();

  select coalesce(jsonb_agg(to_jsonb(f)), '[]') into v_flojos
  from (select codigo, concepto, veces, aciertos from v_conceptos where flojo order by ultima_vez desc limit 5) f;

  -- Lo que ya se sabe de cuanto tarda cada tipo de tarea.
  select coalesce(jsonb_agg(jsonb_build_object('tipo', z.tipo, 'minutos', z.e -> 'minutos',
           'base', z.e -> 'base', 'tareas', z.e -> 'tareas') order by z.tipo), '[]')
    into v_tiempos
  from (select x.tipo, estimar_tiempo(x.tipo) as e
        from (select distinct tipo from tareas where esfuerzo_real_min > 0) x) z
  where (z.e ->> 'tareas')::int > 0;

  select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha, 'texto', texto) order by fecha), '[]')
    into v_aprende from cierres where fecha between d and h and texto is not null;

  -- Como mucho tres sugerencias, de la que mas pesa a la que menos.
  select coalesce(jsonb_agg(jsonb_build_object('texto', s.texto, 'enlace', s.enlace) order by s.orden), '[]') into v_sug
  from (select * from (values
    (1, jsonb_array_length(v_venc) > 0,
     format('Tienes %s sin cerrar. Decide hoy: hacerlo, moverlo o cancelarlo.',
       case jsonb_array_length(v_venc) when 1 then 'algo vencido' else jsonb_array_length(v_venc) || ' cosas vencidas' end),
     '#/cierre'),
    (2, (v_ses ->> 'total')::int >= 3 and (v_ses ->> 'hechas')::int * 2 < (v_ses ->> 'total')::int,
     format('Hiciste %s de %s sesiones. Planea menos horas, pero que sí quepan: un plan que se cumple rinde más.',
       v_ses ->> 'hechas', v_ses ->> 'total'), '#/sistema'),
    (3, (v_prac ->> 'caidas')::int >= 2 and (v_prac ->> 'caidas')::int * 3 >= (v_prac ->> 'trampas')::int,
     format('Caíste en %s de %s preguntas con trampa. Tapa las opciones y di qué te piden antes de leerlas.',
       v_prac ->> 'caidas', v_prac ->> 'trampas'), '#/estudio'),
    (4, (v_prac ->> 'seguras_mal')::int >= 2 and (v_prac ->> 'seguras_mal')::int * 4 >= (v_prac ->> 'seguras')::int,
     format('Fallaste %s de las %s preguntas que dabas por seguras. Eso es lo primero que conviene repasar.',
       v_prac ->> 'seguras_mal', v_prac ->> 'seguras'), '#/estudio'),
    (5, jsonb_array_length(v_flojos) > 0,
     format('Haz un quiz de lo que te falla: %s.', (select string_agg(x ->> 'concepto', ', ')
       from (select x from jsonb_array_elements(v_flojos) x limit 2) y)), '#/estudio'),
    (6, jsonb_array_length(v_sin) > 0,
     format('Faltan %s por cargar: lo que no está cargado no sale en búsquedas ni quices.',
       case jsonb_array_length(v_sin) when 1 then 'una clase' else jsonb_array_length(v_sin) || ' clases' end), '#/semestre'),
    (7, v_dias_rep < 3 and v_pend > 0,
     format('%s Cinco minutos casi todos los días rinden más que una hora de una vez.',
       case v_dias_rep when 0 then 'No repasaste ningún día.' when 1 then 'Repasaste un solo día.'
         else 'Repasaste dos días.' end), '#/estudio/repaso')
    ) v(orden, aplica, texto, enlace) where aplica order by orden limit 3) s;

  return jsonb_build_object(
    'desde', d, 'hasta', h,
    'en_curso', now() < t1,
    'hecha_en', (select creado_en from revisiones where semana = d),
    'ajuste', (select ajuste from revisiones where semana = d),
    'ajuste_anterior', (select ajuste from revisiones where semana = d - 7),
    'dias', v_dias, 'minutos', v_min, 'minutos_antes', v_antes, 'tarjetas', v_tarj, 'dias_estudio', v_dias_est,
    'sesiones', v_ses, 'practica', v_prac,
    'clases', v_clases, 'sin_cargar', v_sin,
    'hechas', v_hechas, 'vencidas', v_venc, 'flojos', v_flojos, 'tiempos', v_tiempos, 'aprendido', v_aprende,
    'sugerencias', v_sug, 'semanas', semanas_de_estudio(d), 'esperadas', notas_esperadas(),
    'proxima', jsonb_build_object('desde', greatest(d + 7, (now() at time zone tz_local())::date),
      'hasta', greatest(d + 13, (now() at time zone tz_local())::date + 6),
      'entregas', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'titulo', v.titulo, 'codigo', v.codigo,
                     'fecha_limite', v.fecha_limite, 'peso_nota', v.peso_nota) order by v.fecha_limite), '[]')
                   from v_pendientes v
                   where v.fecha_limite >= now()
                     and v.fecha_limite < (greatest(d, dia_de_cierre()) + 15)::timestamp at time zone tz_local())));
end $$;
comment on function revision_semanal is 'La semana (de lunes a domingo) en datos: estudio, sesiones, practica, clases sin cargar, tiempos y hasta tres sugerencias.';


create or replace function guardar_revision(p_semana date, p_ajuste text default null) returns jsonb
language plpgsql
set search_path = public
as $$
begin
  if extract(isodow from p_semana) <> 1 or p_semana > dia_de_cierre() then
    return jsonb_build_object('ok', false, 'error', 'Esa semana no se puede revisar.');
  end if;
  insert into revisiones (semana, ajuste) values (p_semana, nullif(btrim(p_ajuste), ''))
  on conflict (semana) do update set ajuste = excluded.ajuste, creado_en = now();
  return jsonb_build_object('ok', true, 'mensaje', 'Semana revisada.');
end $$;
comment on function guardar_revision is 'Marca la semana como revisada y guarda el cambio para la siguiente.';
