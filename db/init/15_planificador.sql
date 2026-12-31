-- =============================================================
-- 15. PLANIFICADOR
-- =============================================================
-- Reparte el estudio entre hoy y la vispera de cada entrega, en vez de
-- llenar los primeros huecos libres: varias sesiones separadas se
-- recuerdan mejor que una larga. Cada sesion de un examen dice ademas
-- que temas tocan.
--
--   festivos_colombia()   los festivos de un anio (se calculan)
--   dias_libres           dias que el estudiante marca sin estudio
--   esfuerzo_por_defecto  cuanto pide una tarea sin estimar
--   estimar_tiempo        lo mismo, corregido con lo que tardas de verdad
--   temas_del_examen()    que entra en un parcial y en que orden
--   repasar_antes()       los prerrequisitos flojos que no entran en el
--   planificar()          el reparto
-- =============================================================


-- Dias sin estudio que marca el estudiante (vacaciones, un viaje).
-- Los festivos no van aqui: se calculan.
create table if not exists dias_libres (
  fecha   date primary key,
  motivo  text
);
comment on table dias_libres is 'Dias que el planificador deja sin estudio. Los festivos se calculan aparte.';


-- Domingo de Pascua (algoritmo de Meeus/Jones/Butcher).
create or replace function pascua(p_anio int) returns date
language plpgsql immutable
as $$
declare
  a int := p_anio % 19;  b int := p_anio / 100;  c int := p_anio % 100;
  d int := b / 4;        e int := b % 4;         f int := (b + 8) / 25;
  g int := (b - f + 1) / 3;
  h int := (19 * a + b - d - g + 15) % 30;
  i int := c / 4;        k int := c % 4;
  l int := (32 + 2 * e + 2 * i - h - k) % 7;
  m int := (a + 11 * h + 22 * l) / 451;
  n int := h + l - 7 * m + 114;
begin
  return make_date(p_anio, n / 31, n % 31 + 1);
end $$;


-- Los 18 festivos de Colombia. La ley Emiliani (51 de 1983) corre
-- varios al lunes siguiente.
create or replace function festivos_colombia(p_anio int)
returns table (fecha date, nombre text)
language sql immutable
set search_path = public
as $$
  with fijos(mes, dia, nombre, corre) as (values
    ( 1,  1, 'Ano Nuevo',              false),
    ( 1,  6, 'Reyes Magos',            true),
    ( 3, 19, 'San Jose',               true),
    ( 5,  1, 'Dia del Trabajo',        false),
    ( 6, 29, 'San Pedro y San Pablo',  true),
    ( 7, 20, 'Independencia',          false),
    ( 8,  7, 'Batalla de Boyaca',      false),
    ( 8, 15, 'Asuncion',               true),
    (10, 12, 'Dia de la Raza',         true),
    (11,  1, 'Todos los Santos',       true),
    (11, 11, 'Independencia de Cartagena', true),
    (12,  8, 'Inmaculada Concepcion',  false),
    (12, 25, 'Navidad',                false)),
  base as (
    select make_date(p_anio, mes, dia) as f, nombre, corre from fijos
  )
  select case when corre then f + ((8 - extract(isodow from f)::int) % 7) else f end, nombre
  from base
  union all
  -- Los de Semana Santa y los que dependen de Pascua (ya caen en lunes).
  select pascua(p_anio) + d, n
  from (values (-3, 'Jueves Santo'), (-2, 'Viernes Santo'), (43, 'Ascension'),
               (64, 'Corpus Christi'), (71, 'Sagrado Corazon')) as p(d, n);
$$;


create or replace function es_dia_libre(p_fecha date) returns boolean
language sql stable
set search_path = public
as $$
  select exists (select 1 from dias_libres where fecha = p_fecha)
      or exists (select 1 from festivos_colombia(extract(year from p_fecha)::int) f
                 where f.fecha = p_fecha);
$$;


-- Una tarea sin estimar no son 60 minutos: un parcial pide varias
-- sesiones. Lo que pesa mas en la nota recibe mas tiempo.
create or replace function esfuerzo_por_defecto(p_tipo text, p_peso numeric default null)
returns int
language sql immutable
as $$
  select (case p_tipo
            when 'parcial'    then 360
            when 'proyecto'   then 300
            when 'exposicion' then 180
            when 'taller'     then 120
            when 'entrega'    then 120
            when 'quiz'       then 90
            else 60 end
          * case when p_tipo in ('parcial', 'quiz') and p_peso is not null
                 then least(greatest(p_peso / 20.0, 0.75), 1.5) else 1 end)::int;
$$;


create or replace function es_final(p_titulo text) returns boolean
language sql immutable
as $$ select p_titulo ~* '\mfinal|\mEF\M' $$;
comment on function es_final is 'Si el titulo es de un examen final ("Final", "EF"): ese cubre todo el semestre.';


-- El teorico y el practico de un parcial son un solo examen en dos partes:
-- los parciales de una materia con una semana o menos entre ellos. Incluye
-- la propia tarea; en lo que no es un parcial, es ella sola.
create or replace function mismo_examen(p_tarea_id uuid) returns uuid[]
language sql stable
set search_path = public
as $$
  select array(
    select a.id from tareas t join tareas a
      on a.id = t.id
      or (t.tipo = 'parcial' and a.tipo = 'parcial' and a.materia_id = t.materia_id and a.estado <> 'cancelada'
          and es_final(a.titulo) = es_final(t.titulo)
          and abs((a.fecha_limite at time zone tz_local())::date - (t.fecha_limite at time zone tz_local())::date) <= 7)
    where t.id = p_tarea_id);
$$;
comment on function mismo_examen is 'Las partes de un mismo parcial (teorico y practico): parciales de la materia con una semana o menos entre ellos.';


-- Cuanto tardas TU en ese tipo de tarea. Compara los minutos reales de
-- tus ultimas tareas terminadas con el valor por defecto y lo corrige.
-- Hacen falta tres; con pocas corrige a medias, para que un caso raro no
-- mande. Primero mira la misma materia; si no alcanza, todas.
create or replace function estimar_tiempo(p_tipo text, p_peso numeric default null, p_materia_id uuid default null)
returns jsonb
language sql stable
set search_path = public
as $$
  with h as (
    select t.esfuerzo_real_min::numeric * cardinality(mismo_examen(t.id)) / esfuerzo_por_defecto(t.tipo, t.peso_nota) as r,
           t.materia_id = p_materia_id as misma,
           row_number() over (partition by t.materia_id = p_materia_id order by t.completada_en desc) as n_misma,
           row_number() over (order by t.completada_en desc) as n
    from tareas t
    where t.tipo = p_tipo and t.estado = 'hecha' and t.esfuerzo_real_min >= 5
  ), g as (
    select 1 as orden, count(*) as n, percentile_cont(0.5) within group (order by r) as med from h where misma and n_misma <= 12
    union all
    select 2, count(*), percentile_cont(0.5) within group (order by r) from h where n <= 12
  ), e as (
    select n, orden, least(greatest(1 + (med - 1) * n / (n + 2.0), 0.5), 2.5) as factor
    from g where n >= 3 order by orden limit 1
  )
  select jsonb_build_object(
    'minutos', (round(esfuerzo_por_defecto(p_tipo, p_peso) * coalesce((select factor from e), 1) / 5) * 5)::int,
    'base', esfuerzo_por_defecto(p_tipo, p_peso),
    'tareas', coalesce((select n from e), 0),
    'de_la_materia', coalesce((select orden = 1 from e), false));
$$;
comment on function estimar_tiempo is 'Minutos que pide una tarea segun lo que tardaste en las parecidas; sin historial, el valor por defecto.';


-- Lo que falta por agendar de una tarea: lo que pide, menos lo ya hecho y lo
-- que ya tiene sesion por delante. Las partes de un examen se reparten el
-- tiempo de uno, salvo que se le haya puesto uno propio.
create or replace function esfuerzo_pendiente(p_tarea_id uuid) returns int
language sql stable
set search_path = public
as $$
  select greatest(0, coalesce(t.esfuerzo_est_min,
             (estimar_tiempo(t.tipo, t.peso_nota, t.materia_id) ->> 'minutos')::int / cardinality(mismo_examen(t.id)))
           - coalesce(t.esfuerzo_real_min, 0)
           - coalesce((select sum(extract(epoch from se.fin_programado - se.inicio_programado) / 60)::int
                       from sesiones_estudio se
                       where se.tarea_id = t.id and se.estado in ('agendada','en_progreso','propuesta')
                         and se.fin_programado > now()), 0))
  from tareas t where t.id = p_tarea_id;
$$;
comment on function esfuerzo_pendiente is 'Minutos de una tarea que faltan por agendar: lo que pide menos lo hecho y lo que ya tiene sesion.';


-- Que temas le tocaron a cada sesion. Sin esto, cada plan nuevo empezaba
-- otra vez por el primer tema del parcial.
create table if not exists sesion_estudio_temas (
  sesion_id uuid not null references sesiones_estudio(id) on delete cascade,
  tema_id   uuid not null references temas(id) on delete cascade,
  primary key (sesion_id, tema_id)
);
create index if not exists sesion_estudio_temas_tema_idx on sesion_estudio_temas (tema_id);
comment on table  sesion_estudio_temas is 'Los temas que el plan le puso a cada sesion de estudio: el plan siguiente continua desde ahi.';
comment on column sesion_estudio_temas.sesion_id is 'La sesion de estudio.';
comment on column sesion_estudio_temas.tema_id is 'Un tema de los que tocaban en ella.';


-- Los temas de un examen que ya tuvieron sesion, cuantas y cuando la ultima.
-- Cuenta lo hecho, si duro al menos la mitad, y lo que esta por delante; lo
-- omitido y lo que quedo sin marcar vuelve a la fila.
create or replace function temas_tocados(p_tareas uuid[])
returns table (tema_id uuid, veces int, ultima timestamptz)
language sql stable
set search_path = public
as $$
  select x.tema_id, count(*)::int, max(se.inicio_programado)
  from sesiones_estudio se join sesion_estudio_temas x on x.sesion_id = se.id
  where se.tarea_id = any (p_tareas)
    and case when se.estado = 'completada'
             then coalesce(se.fin_real, se.fin_programado) - coalesce(se.inicio_real, se.inicio_programado)
                  >= (se.fin_programado - se.inicio_programado) / 2
             else se.estado = 'en_progreso' or (se.estado in ('agendada', 'propuesta') and se.fin_programado > now()) end
  group by x.tema_id;
$$;
comment on function temas_tocados is 'Los temas de un examen que ya tuvieron sesion, o la tienen por delante.';


-- Pone al dia las sesiones que ya pasaron, antes de volver a planear:
--   * la que coincide con lo que respondio o repaso ese dia en esa materia se
--     marca sola, con los minutos de verdad. Desde un cuarto de hora: con
--     menos, es mejor preguntar
--   * una propuesta que nadie confirmo se quita, y la que lleva mas de una
--     semana sin marcar y no es de una tarea abierta queda como omitida
--   * de las demas, si la tarea sigue abierta, hay que preguntar: sin eso el
--     plan pide otra vez el mismo tiempo
-- El dia va hasta las 4 a. m., como en el cierre.
create or replace function sesiones_al_dia() returns jsonb
language plpgsql
set search_path = public
as $$
declare v_s record; v_ini timestamptz; v_min int; v_solas jsonb := '[]';
begin
  delete from sesiones_estudio where estado = 'propuesta' and fin_programado < now();

  for v_s in
    select se.id, coalesce(t.titulo, te.nombre) as titulo, coalesce(se.materia_id, t.materia_id, te.materia_id) as materia_id,
           ((se.inicio_programado at time zone tz_local()) - interval '4 hours')::date as dia
    from sesiones_estudio se
    left join tareas t on t.id = se.tarea_id
    left join temas te on te.id = se.tema_id
    where se.estado = 'agendada' and se.fin_programado < now() and (t.id is null or t.tipo in ('parcial', 'quiz'))
    order by se.inicio_programado
  loop
    -- Una por materia y dia: lo mismo no se cuenta dos veces.
    continue when exists (
      select 1 from sesiones_estudio o left join tareas ot on ot.id = o.tarea_id left join temas ote on ote.id = o.tema_id
      where o.estado = 'completada' and coalesce(o.materia_id, ot.materia_id, ote.materia_id) = v_s.materia_id
        and ((coalesce(o.inicio_real, o.inicio_programado) at time zone tz_local()) - interval '4 hours')::date = v_s.dia);

    -- Una pausa cuenta diez minutos como mucho, igual que en la sesion guiada.
    select min(x.en), round(extract(epoch from sum(least(x.en - x.antes, interval '10 minutes'))) / 60)::int
      into v_ini, v_min
    from (select a.en, lag(a.en, 1, a.en - interval '1 minute') over (order by a.en) as antes
          from (select r.revisado_en as en from repasos r join tarjetas c on c.id = r.tarjeta_id where c.materia_id = v_s.materia_id
                union all
                select p.respondida_en from preguntas p join quices q on q.id = p.quiz_id left join temas pt on pt.id = p.tema_id
                where coalesce(q.materia_id, pt.materia_id) = v_s.materia_id) a
          where a.en >= (v_s.dia + time '04:00') at time zone tz_local()
            and a.en <  (v_s.dia + 1 + time '04:00') at time zone tz_local()) x;
    continue when coalesce(v_min, 0) < 15;

    update sesiones_estudio set estado = 'completada', inicio_real = v_ini, fin_real = v_ini + make_interval(mins => v_min) where id = v_s.id;
    v_solas := v_solas || jsonb_build_object('id', v_s.id, 'titulo', v_s.titulo, 'fecha', v_s.dia, 'minutos', v_min);
  end loop;

  update sesiones_estudio se set estado = 'omitida'
  where se.estado = 'agendada' and se.fin_programado < now() - interval '7 days'
    and not exists (select 1 from tareas t where t.id = se.tarea_id and t.estado in ('pendiente', 'en_progreso'));

  return jsonb_build_object('ok', true, 'marcadas', v_solas, 'preguntar', (
    select coalesce(jsonb_agg(jsonb_build_object('id', se.id, 'titulo', t.titulo, 'codigo', m.codigo, 'color', m.color,
             'inicio', se.inicio_programado, 'estado', se.estado,
             'minutos', (extract(epoch from se.fin_programado - se.inicio_programado) / 60)::int) order by se.inicio_programado), '[]')
    from sesiones_estudio se
    join tareas t on t.id = se.tarea_id and t.estado in ('pendiente', 'en_progreso')
    left join materias m on m.id = coalesce(se.materia_id, t.materia_id)
    where se.estado = 'agendada' and se.fin_programado < now()));
end $$;
comment on function sesiones_al_dia is 'Antes de planear: marca las sesiones pasadas que coinciden con lo practicado, cierra las que ya no importan y dice por cuales hay que preguntar.';


-- Los temas que entran en un parcial o quiz: los vistos desde el parcial
-- anterior de esa materia hasta ese dia. Un final cuenta desde el inicio
-- del semestre, igual que un examen sin clases despues del anterior. El
-- teorico y el practico de un mismo parcial no se cortan entre ellos.
-- Primero lo flojo o nunca repasado, en el orden en que se vio en clase,
-- salvo que un tema necesite otro (tema_requiere): ese va antes. Lo que ya
-- dominas queda al final.
-- Lo calcula pesar_temas() (26_banco_parciales.sql); aqui, porque el plan lo usa.
alter table temas add column if not exists peso_parcial numeric not null default 0;
comment on column temas.peso_parcial is 'Que parte de los parciales viejos de su corte se lleva el tema, de 0 a 1. 0: no ha salido, o no hay parciales.';


create or replace function temas_del_examen(p_tarea_id uuid)
returns table (tema_id uuid, tema text, dominio numeric, primera_clase date)
language sql stable
set search_path = public
as $$
  with recursive ex as (
    select t.id, t.titulo, t.materia_id, (t.fecha_limite at time zone tz_local())::date as dia, s.fecha_inicio
    from tareas t
    join materias m  on m.id = t.materia_id
    join semestres s on s.id = m.semestre_id
    where t.id = p_tarea_id
  ),
  desde as (
    select ex.*, coalesce((
      select max((a.fecha_limite at time zone tz_local())::date)
      from tareas a
      where a.materia_id = ex.materia_id and a.tipo = 'parcial'
        and a.estado <> 'cancelada' and not es_final(ex.titulo) and a.id <> all (mismo_examen(ex.id))
        and exists (select 1 from sesiones_clase sc where sc.materia_id = ex.materia_id and sc.fecha <= ex.dia
                      and sc.fecha > (a.fecha_limite at time zone tz_local())::date)), ex.fecha_inicio - 1) as inicio
    from ex
  ),
  entra as (
    select te.id, te.nombre, v.dominio::numeric as dominio, min(sc.fecha) as fecha
    from desde d
    join sesiones_clase sc on sc.materia_id = d.materia_id and sc.fecha > d.inicio and sc.fecha <= d.dia
    join sesion_temas st   on st.sesion_clase_id = sc.id
    join temas te          on te.id = st.tema_id
    left join v_dominio_temas v on v.tema_id = te.id
    group by te.id, te.nombre, v.dominio
  ),
  -- Cada tema flojo con los flojos que lo sostienen, a cualquier profundidad.
  sosten as (
    select id, id as de, 0 as nivel from entra where coalesce(dominio, 0) < 70
    union
    select s.id, r.requiere_id, s.nivel + 1
    from sosten s
    join tema_requiere r on r.tema_id = s.de
    join entra e         on e.id = r.requiere_id and coalesce(e.dominio, 0) < 70
    where s.nivel < 12
  ),
  -- Un tema espera a la clase del ultimo de los que necesita.
  turno as (
    select s.id, max(e.fecha) as fecha, max(s.nivel) as nivel
    from sosten s join entra e on e.id = s.de group by s.id
  )
  select e.id, e.nombre, e.dominio, e.fecha
  from entra e left join turno t on t.id = e.id
  order by t.id is null, t.fecha, t.nivel, e.fecha, coalesce(e.dominio, 0), e.nombre;
$$;
comment on function temas_del_examen is 'Que entra en un parcial o quiz y en que orden estudiarlo: lo flojo primero y cada tema despues de sus prerrequisitos.';


-- Lo que conviene repasar antes de unos temas: sus prerrequisitos directos
-- que ya se vieron en clase y estan flojos, empezando por los que sostienen
-- a mas de esos temas. Lo de semestres pasados cuenta como flojo.
create or replace function repasar_antes(
  p_temas uuid[], p_excluir uuid[] default '{}', p_hasta date default current_date, p_max int default 2
) returns table (tema_id uuid, tema text)
language sql stable
set search_path = public
as $$
  select p.id, p.nombre || case when p.materia_id = (select materia_id from temas where id = p_temas[1])
                                then '' else format(' (%s)', m.codigo) end
  from tema_requiere r
  join temas p    on p.id = r.requiere_id
  join materias m on m.id = p.materia_id
  left join v_dominio_temas d on d.tema_id = p.id
  where r.tema_id = any (p_temas) and p.id <> all (p_temas || p_excluir)
    and coalesce(d.dominio, 0) < 70
    and exists (select 1 from sesion_temas st join sesiones_clase sc on sc.id = st.sesion_clase_id
                where st.tema_id = p.id and sc.fecha <= p_hasta)
  group by p.id, p.nombre, p.materia_id, m.codigo, d.dominio
  order by count(*) desc, d.dominio nulls last, p.nombre
  limit p_max;
$$;
comment on function repasar_antes is 'Prerrequisitos flojos de unos temas, ya vistos en clase; con el codigo de la materia si es otra.';


-- Reparto de sesiones. Por cada tarea, de la mas urgente a la menos:
--   * la parte en sesiones y fija un dia ideal para cada una, a
--     distancias iguales hasta la vispera
--   * pone cada sesion en el hueco libre mas cercano a su dia ideal,
--     evitando repetir la tarea el mismo dia y los festivos (esos solo
--     se usan si no queda otro hueco antes de la entrega)
--   * respeta el tope diario, la pausa entre bloques y lo ya agendado
--   * un parcial no empieza antes de que pase el anterior de la materia, ni
--     cuando faltan mas de dos semanas y no se ha visto ningun tema suyo
--   * sigue por los temas que no han tenido sesion; el repaso general queda
--     para la vispera
-- Lo que caeria despues de p_hasta no se propone todavia: sale al
-- planificar el rango siguiente.
drop function if exists planificar(date, date, int, int);

create or replace function planificar(
  p_desde      date default current_date,
  p_hasta      date default null,
  p_min_bloque int  default null,
  p_max_bloque int  default null,
  p_max_dia    int  default null,
  p_descanso   int  default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_hasta    date := coalesce(p_hasta, p_desde + 13);
  v_min      int  := coalesce(p_min_bloque, pref('bloque_min',   '45')::int);
  v_max      int  := coalesce(p_max_bloque, pref('bloque_max',   '120')::int);
  v_max_dia  int  := coalesce(p_max_dia,    pref('max_min_dia',  '300')::int);
  v_descanso int  := coalesce(p_descanso,   pref('descanso_min', '15')::int);
  -- primer cuarto de hora que queda al menos 30 minutos adelante
  v_ahora    timestamptz := date_bin('15 minutes', now() + interval '44 minutes',
                                     timestamptz '2000-01-01 00:00:00+00');
  v_libre    tstzmultirange;
  v_por_dia  jsonb;
  v_festivos date[];
  v_tarea    record;
  v_examen   boolean;
  v_temas    uuid[];
  v_nombres  text[];
  v_cortes   numeric[];      -- hasta donde llega cada tema en el tiempo de estudio
  v_salen    text;           -- lo que mas ha salido en parciales viejos
  v_dias_t   date[];         -- dias en que esta tarea ya tiene sesion
  v_primer   date;
  v_ultimo   date;
  v_limite   timestamptz;
  v_ideal    date;
  v_objetivo int;
  v_n        int;
  v_i        int;
  v_grupo    uuid[];         -- las partes del mismo examen
  v_previo   date;           -- el parcial anterior de la materia
  v_repaso   boolean;        -- falta el repaso general de la vispera
  v_total    numeric;        -- peso de lo que falta por ver, con lo que traigan las clases que quedan
  v_parte    numeric;        -- cuanto de eso le toca a cada sesion
  v_vistos   int;
  v_toca     uuid[];
  v_al_dia   jsonb;
  v_a        int;
  v_b        int;
  v_ini      timestamptz;
  v_hueco    int;
  v_dia      date;
  v_usado    int;
  v_restante int;
  v_dur      int;
  v_foco     text;
  v_antes    text;
  v_dichos   uuid[];         -- prerrequisitos que ya salieron en otra sesion del examen
  v_tema     uuid;
  v_sesion   uuid;
  v_creadas  int := 0;
  v_despues  int := 0;
  v_incompletas text[] := '{}';
  v_vencidas    text[];
begin
  if v_hasta < p_desde then
    return jsonb_build_object('ok', false, 'error',
      format('El rango esta al reves: va de %s a %s.', p_desde, v_hasta));
  end if;
  if v_hasta - p_desde > 60 then
    return jsonb_build_object('ok', false, 'error',
      'Planifico como maximo 60 dias de una vez. Acorta el rango.');
  end if;
  if v_max < v_min then v_max := v_min; end if;

  v_al_dia := sesiones_al_dia();

  -- Replanificar reemplaza propuestas anteriores, no las acumula.
  delete from sesiones_estudio
  where estado = 'propuesta'
    and (inicio_programado at time zone tz_local())::date between p_desde and v_hasta;

  select coalesce(range_agg(tstzrange(h.inicio, h.fin)), '{}'::tstzmultirange)
           * tstzmultirange(tstzrange(v_ahora, null))
    into v_libre
  from huecos_libres(p_desde, v_hasta, 1) h;

  select coalesce(array_agg(d::date), '{}') into v_festivos
  from generate_series(p_desde, v_hasta, interval '1 day') d
  where es_dia_libre(d::date);

  -- Lo ya comprometido cuenta para el tope diario.
  select coalesce(jsonb_object_agg(x.dia, x.minutos), '{}'::jsonb) into v_por_dia
  from (
    select (se.inicio_programado at time zone tz_local())::date::text as dia,
           sum(extract(epoch from se.fin_programado - se.inicio_programado) / 60)::int as minutos
    from sesiones_estudio se
    where se.estado in ('agendada','en_progreso','completada')
      and (se.inicio_programado at time zone tz_local())::date between p_desde and v_hasta
    group by 1
  ) x;

  for v_tarea in
    select t.id, t.titulo, t.tipo, t.materia_id, t.tema_id, t.fecha_limite,
           esfuerzo_pendiente(t.id) as esfuerzo, v.score
    from tareas t
    join v_pendientes v on v.id = t.id
    where t.fecha_limite is not null
      and t.fecha_limite > now()
      -- los proyectos con subtareas abiertas se cubren via sus hijos
      and not exists (select 1 from tareas h
                      where h.parent_id = t.id and h.estado in ('pendiente','en_progreso'))
    order by v.score desc nulls last, t.fecha_limite
  loop
    v_restante := v_tarea.esfuerzo;
    v_examen := v_tarea.tipo in ('parcial', 'quiz');
    continue when v_restante <= 0 and v_tarea.tipo <> 'parcial';

    -- Hasta la vispera, salvo que la entrega sea hoy mismo (o el rango
    -- empiece ese dia): ahi se usa lo que quede antes de la hora.
    v_primer := greatest(p_desde, (v_ahora at time zone tz_local())::date);
    v_ultimo := (v_tarea.fecha_limite at time zone tz_local())::date - 1;
    v_limite := (v_ultimo + 1)::timestamp at time zone tz_local();
    if v_ultimo < v_primer then
      v_ultimo := v_primer;
      v_limite := v_tarea.fecha_limite;
    end if;

    v_grupo := mismo_examen(v_tarea.id);
    v_repaso := false;
    if v_examen then
      v_repaso := not exists (select 1 from sesiones_estudio se
                              where se.tarea_id = v_tarea.id and se.motivo like 'Estudia: Repaso general%'
                                and (se.estado = 'completada' or (se.estado in ('agendada', 'en_progreso') and se.fin_programado > now())));
      -- Aunque el tiempo ya este cubierto, un parcial que se viene estudiando
      -- no se queda sin nada en la vispera.
      if v_restante <= 0 and v_repaso and exists (select 1 from sesiones_estudio where tarea_id = v_tarea.id and estado = 'completada')
         and not exists (select 1 from sesiones_estudio se where se.tarea_id = v_tarea.id and se.estado in ('agendada', 'en_progreso')
                           and (se.inicio_programado at time zone tz_local())::date >= v_ultimo - 1) then
        v_restante := v_min;
      end if;
      continue when v_restante <= 0;

      select max((a.fecha_limite at time zone tz_local())::date) into v_previo
      from tareas a
      where a.materia_id = v_tarea.materia_id and a.tipo = 'parcial' and a.estado <> 'cancelada' and a.id <> all (v_grupo)
        and (a.fecha_limite at time zone tz_local())::date <= v_ultimo;
      if v_tarea.tipo = 'parcial' and v_previo >= v_primer then v_primer := least(v_previo + 1, v_ultimo); end if;
      if v_primer > v_hasta
         or (v_ultimo - (now() at time zone tz_local())::date >= 14 and v_tarea.tema_id is null and not es_final(v_tarea.titulo)
             and not exists (select 1 from sesiones_clase sc
                             where sc.materia_id = v_tarea.materia_id
                               and sc.fecha > coalesce(v_previo, (select s.fecha_inicio - 1 from materias m join semestres s on s.id = m.semestre_id where m.id = v_tarea.materia_id)))) then
        v_despues := v_despues + 1;
        continue;
      end if;
    end if;

    -- Para estudiar, sesiones cortas; para trabajar en algo, mas largas.
    v_objetivo := greatest(v_min, least(v_max, case when v_examen then 60 else 90 end));
    v_n := greatest(1, ceil(v_restante::numeric / v_objetivo)::int);

    v_temas := '{}'; v_nombres := '{}'; v_dichos := '{}';
    if v_examen then
      -- Una sola sesion en total no es un repaso: ahi va todo lo que entra.
      v_repaso := v_repaso and (v_n > 1 or exists (select 1 from sesiones_estudio where tarea_id = v_tarea.id and estado in ('agendada', 'en_progreso', 'completada')));
      -- Los temas que faltan por ver, en orden. A cada uno le toca una parte
      -- igual del tiempo, y otro tanto segun lo que ha pesado en parciales
      -- viejos. Sin parciales, todos valen 1.
      select coalesce(array_agg(x.tema_id order by x.n), '{}'), coalesce(array_agg(x.tema order by x.n), '{}'),
             coalesce(array_agg(x.hasta order by x.n), '{}'),
             (select string_agg(y.tema, ', ' order by y.peso desc)
              from (select e.tema, t.peso_parcial as peso from temas_del_examen(v_tarea.id) e join temas t on t.id = e.tema_id
                    where t.peso_parcial > 0 order by 2 desc, 1 limit 3) y)
        into v_temas, v_nombres, v_cortes, v_salen
      from (select w.tema_id, w.tema, w.n,
                   round(sum(case when w.total > 0 then 0.5 + 0.5 * w.cuantos * w.peso_parcial / w.total else 1 end) over (order by w.n), 6) as hasta
            from (select e.tema_id, e.tema, e.n, t.peso_parcial, sum(t.peso_parcial) over () as total, count(*) over () as cuantos
                  from temas_del_examen(v_tarea.id) with ordinality as e(tema_id, tema, dominio, primera_clase, n)
                  join temas t on t.id = e.tema_id
                  where e.tema_id not in (select k.tema_id from temas_tocados(v_grupo) k)) w) x;

      -- Las clases que quedan antes del examen traeran mas temas, al ritmo de
      -- las que ya se dieron: lo de ahora se adelanta para dejarles sitio, sin
      -- pasar de cinco temas por sesion mientras el tiempo alcance.
      select count(distinct e.tema_id) into v_vistos from temas_del_examen(v_tarea.id) e;
      select coalesce(max(c.hasta), 0) into v_total from unnest(v_cortes) as c(hasta);
      v_total := v_total + v_vistos * (
          select count(distinct d::date)
          from generate_series((now() at time zone tz_local())::date + 1, v_ultimo, interval '1 day') d
          join bloques_horario b on b.materia_id = v_tarea.materia_id and b.dia_semana = extract(isodow from d)
          where not es_dia_libre(d::date))::numeric
        / greatest(1, (select count(distinct sc.fecha) from temas_del_examen(v_tarea.id) e
                       join sesion_temas st on st.tema_id = e.tema_id join sesiones_clase sc on sc.id = st.sesion_clase_id
                       where es_final(v_tarea.titulo) or sc.fecha > coalesce(v_previo, '-infinity')));
      v_i := greatest(1, v_n - v_repaso::int + (
          select coalesce(sum(greatest(0, ceil(esfuerzo_pendiente(g.id)::numeric / v_objetivo) - 1)), 0)
          from unnest(v_grupo) as g(id) join tareas o on o.id = g.id
          where g.id <> v_tarea.id and o.estado in ('pendiente', 'en_progreso') and o.fecha_limite > now()));
      v_parte := greatest(coalesce((select max(c.hasta) from unnest(v_cortes) as c(hasta)), 0) / v_i, least(v_total / v_i, 5));
    end if;

    -- Los dias en que ya se trabaja en esta tarea (de un plan confirmado).
    select coalesce(array_agg((se.inicio_programado at time zone tz_local())::date), '{}')
      into v_dias_t
    from sesiones_estudio se
    where se.tarea_id = v_tarea.id and se.estado in ('agendada','en_progreso','completada');

    v_i := 0;
    while v_restante > 0 loop
      v_i := v_i + 1;
      -- La ultima cae en la vispera y las demas a distancias iguales hacia atras.
      v_ideal := case when v_i >= v_n then v_ultimo
                 else v_ultimo - round((v_n - v_i)::numeric * (v_ultimo - v_primer + 1) / v_n)::int end;
      v_ideal := greatest(v_ideal, v_primer);
      if v_ideal > v_hasta then
        v_despues := v_despues + 1;
        exit;
      end if;

      -- Cada hueco se corta por dia; se elige el mejor dia y, en el, la primera hora.
      select lower(r), (extract(epoch from upper(r) - lower(r)) / 60)::int,
             (lower(r) at time zone tz_local())::date
        into v_ini, v_hueco, v_dia
      from unnest(v_libre * tstzmultirange(tstzrange(null, v_limite))) as r
      where upper(r) - lower(r) >= make_interval(mins => v_min)
        and coalesce((v_por_dia ->> ((lower(r) at time zone tz_local())::date::text))::int, 0)
            + v_min <= v_max_dia
      order by (lower(r) at time zone tz_local())::date = any (v_festivos),
               (lower(r) at time zone tz_local())::date = any (v_dias_t),
               abs((lower(r) at time zone tz_local())::date - v_ideal),
               -- entre dos dias igual de cerca, el menos cargado
               coalesce((v_por_dia ->> ((lower(r) at time zone tz_local())::date::text))::int, 0),
               lower(r)
      limit 1;

      if not found then
        -- Dentro del rango no hay hueco, pero la entrega es posterior: queda para despues.
        if v_ultimo > v_hasta then v_despues := v_despues + 1; v_restante := 0; end if;
        exit;
      end if;

      v_usado := coalesce((v_por_dia ->> v_dia::text)::int, 0);
      v_dur   := least(greatest(v_min, ceil(v_restante::numeric / greatest(v_n - v_i + 1, 1))::int),
                       v_max, v_hueco, v_max_dia - v_usado);

      -- Que estudiar: los temas repartidos entre las sesiones; la ultima repasa todo.
      v_foco := null; v_tema := v_tarea.tema_id; v_toca := '{}';
      if v_examen and v_vistos > 0 then
        select min(c.k) filter (where c.hasta > (v_i - 1) * v_parte + 0.0001),
               max(c.k) filter (where c.hasta <= v_i * v_parte + 0.0001)
          into v_a, v_b
        from unnest(v_cortes) with ordinality as c(hasta, k);
        if v_repaso and v_i >= v_n then
          v_foco := 'Repaso general y preguntas de todo lo que entra' || coalesce('. Lo que más ha salido en parciales: ' || v_salen, '');
        elsif v_a is null then
          -- Ya no hay temas nuevos: otra vuelta por los menos vistos y mas flojos.
          select array_agg(y.tema_id order by y.n), string_agg(y.tema, ', ' order by y.n) || ' (de nuevo)' into v_toca, v_foco
          from (select e.tema_id, e.tema, row_number() over (order by coalesce(k.veces, 0), coalesce(e.dominio, 0), k.ultima, e.n) as n
                from temas_del_examen(v_tarea.id) with ordinality as e(tema_id, tema, dominio, primera_clase, n)
                left join temas_tocados(v_grupo) k on k.tema_id = e.tema_id) y where y.n <= 3;
          v_tema := coalesce(v_tema, v_toca[1]);
        else
          v_b := greatest(v_a, v_b);
          v_toca := v_temas[v_a:v_b];
          select string_agg(x.tema, ', '), v_dichos || coalesce(array_agg(x.tema_id), '{}')
            into v_antes, v_dichos
          from repasar_antes(v_temas[v_a:v_b], v_temas || v_dichos,
                             (v_tarea.fecha_limite at time zone tz_local())::date) x;
          v_foco := array_to_string(v_nombres[v_a:least(v_b, v_a + 4)], ', ')
                    || case when v_b > v_a + 4 then format(' y %s más', v_b - v_a - 4) else '' end
                    || coalesce('. Antes repasa: ' || v_antes, '');
          v_tema := coalesce(v_tema, v_temas[v_a]);
        end if;
      end if;

      insert into sesiones_estudio (materia_id, tarea_id, tema_id,
        inicio_programado, fin_programado, estado, motivo)
      values (v_tarea.materia_id, v_tarea.id, v_tema, v_ini,
        v_ini + make_interval(mins => v_dur), 'propuesta',
        coalesce('Estudia: ' || v_foco,
                 format('Entrega %s', to_char(v_tarea.fecha_limite at time zone tz_local(),
                                              'DD/MM HH24:MI'))))
      returning id into v_sesion;
      insert into sesion_estudio_temas select v_sesion, unnest(v_toca) on conflict do nothing;

      v_libre    := v_libre - tstzmultirange(
                      tstzrange(v_ini, v_ini + make_interval(mins => v_dur + v_descanso)));
      v_por_dia  := jsonb_set(v_por_dia, array[v_dia::text], to_jsonb(v_usado + v_dur));
      v_dias_t   := v_dias_t || v_dia;
      v_creadas  := v_creadas + 1;
      v_restante := v_restante - v_dur;
    end loop;

    if v_restante > 0 and v_ultimo <= v_hasta then
      v_incompletas := v_incompletas ||
        format('%s (faltan %s min antes del %s)', v_tarea.titulo, v_restante,
               to_char(v_tarea.fecha_limite at time zone tz_local(), 'DD/MM'));
    end if;
  end loop;

  -- Lo vencido no se puede planificar, pero callarlo seria peor.
  select array_agg(format('%s (vencio el %s)', t.titulo,
                          to_char(t.fecha_limite at time zone tz_local(), 'DD/MM'))
                   order by t.fecha_limite)
    into v_vencidas
  from tareas t
  where t.estado in ('pendiente','en_progreso')
    and t.fecha_limite is not null and t.fecha_limite <= now()
    and not exists (select 1 from tareas h
                    where h.parent_id = t.id and h.estado in ('pendiente','en_progreso'));

  return jsonb_build_object(
    'ok', true,
    'sesiones_propuestas', v_creadas,
    'rango', format('%s a %s', p_desde, v_hasta),
    'plan', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', se.id, 'inicio', se.inicio_programado, 'fin', se.fin_programado,
               'tarea', t.titulo, 'materia', m.codigo, 'motivo', se.motivo)
               order by se.inicio_programado),
             '[]'::jsonb)
      from sesiones_estudio se
      join tareas t on t.id = se.tarea_id
      left join materias m on m.id = t.materia_id
      where se.estado = 'propuesta'
        and (se.inicio_programado at time zone tz_local())::date between p_desde and v_hasta),
    'sin_espacio_suficiente', to_jsonb(v_incompletas),
    'siguen_despues', v_despues,
    'vencidas', to_jsonb(coalesce(v_vencidas, '{}')),
    'marcadas_solas', v_al_dia -> 'marcadas',
    'sin_marcar', v_al_dia -> 'preguntar',
    'nota', case
      when array_length(v_incompletas, 1) > 0
        then 'Hay tareas que no caben en la agenda. Toca recortar alcance, '
          || 'ampliar la ventana diaria o mover una entrega.'
      when v_creadas = 0 and exists (
             select 1 from tareas t
             where t.estado in ('pendiente','en_progreso') and t.fecha_limite > now())
        then 'No hizo falta proponer nada en estas fechas: lo pendiente ya tiene su tiempo '
          || 'agendado o empieza mas adelante.'
      when v_creadas = 0 then 'No hay tareas con fecha de entrega futura para planificar.'
      else 'Todo cupo. Son propuestas: no quedan agendadas hasta confirmar.' end);
end $$;
comment on function planificar is 'Propone sesiones de estudio en los huecos libres para las tareas con fecha, por urgencia, respetando tope diario, bloque minimo y maximo y descansos (multirangos). Solo propone: no agenda.';
