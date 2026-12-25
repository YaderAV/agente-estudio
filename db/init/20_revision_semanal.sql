-- =============================================================
-- 20. REVISION SEMANAL
-- =============================================================
-- Diez minutos el domingo: que paso en la semana, que funciono y UN
-- cambio para la siguiente. Ese cambio se guarda y vuelve a salir en la
-- revision que sigue, para saber si sirvio.
--
-- Las semanas van de lunes a domingo. El tiempo que tardas en cada tipo
-- de tarea sale de estimar_tiempo() (15_planificador.sql).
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
           'tarjetas', coalesce(a.tarjetas, 0)) order by g),
         coalesce(sum(a.minutos_estudio), 0), coalesce(sum(a.tarjetas), 0),
         count(*) filter (where a.minutos_estudio > 0 or a.tarjetas > 0), count(*) filter (where a.tarjetas > 0)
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

  with c as (
    select c.codigo, (c.inicio at time zone tz_local())::date as dia
    from calendario(d, h) c where c.tipo = 'clase' and c.fin < now() group by 1, 2
  ), x as (
    select c.*, m.nombre, exists (select 1 from sesiones_clase s where s.materia_id = m.id and s.fecha = c.dia) as cargada
    from c join materias m on m.codigo = c.codigo join semestres s on s.id = m.semestre_id and s.activo
  )
  select count(*), coalesce(jsonb_agg(jsonb_build_object('codigo', codigo, 'materia', nombre, 'fecha', dia)
                                      order by dia) filter (where not cargada), '[]')
    into v_clases, v_sin from x;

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
       case v_dias_rep when 0 then 'No repasaste tarjetas ningún día.' when 1 then 'Repasaste tarjetas un solo día.'
         else 'Repasaste tarjetas dos días.' end), '#/estudio/repaso')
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
    'sugerencias', v_sug,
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
