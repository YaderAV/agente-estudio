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
    select t.esfuerzo_real_min::numeric / esfuerzo_por_defecto(t.tipo, t.peso_nota) as r,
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


-- Los temas que entran en un parcial o quiz: los vistos desde el parcial
-- anterior de esa materia hasta ese dia. Un final cuenta desde el inicio
-- del semestre, igual que un examen sin clases despues del anterior.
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
      where a.materia_id = ex.materia_id and a.tipo = 'parcial' and a.id <> ex.id
        and a.estado <> 'cancelada' and ex.titulo !~* '\mfinal'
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
           coalesce(t.esfuerzo_est_min, (estimar_tiempo(t.tipo, t.peso_nota, t.materia_id) ->> 'minutos')::int)
             - coalesce(t.esfuerzo_real_min, 0)
             - coalesce((select sum(extract(epoch from se.fin_programado
                                                      - se.inicio_programado) / 60)::int
                         from sesiones_estudio se
                         where se.tarea_id = t.id
                           and se.estado in ('agendada','en_progreso','propuesta')
                           and se.fin_programado > now()), 0) as esfuerzo,
           v.score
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
    continue when v_restante <= 0;
    v_examen := v_tarea.tipo in ('parcial', 'quiz');

    -- Hasta la vispera, salvo que la entrega sea hoy mismo (o el rango
    -- empiece ese dia): ahi se usa lo que quede antes de la hora.
    v_primer := greatest(p_desde, (v_ahora at time zone tz_local())::date);
    v_ultimo := (v_tarea.fecha_limite at time zone tz_local())::date - 1;
    v_limite := (v_ultimo + 1)::timestamp at time zone tz_local();
    if v_ultimo < v_primer then
      v_ultimo := v_primer;
      v_limite := v_tarea.fecha_limite;
    end if;

    -- Para estudiar, sesiones cortas; para trabajar en algo, mas largas.
    v_objetivo := greatest(v_min, least(v_max, case when v_examen then 60 else 90 end));
    v_n := greatest(1, ceil(v_restante::numeric / v_objetivo)::int);

    v_temas := '{}'; v_nombres := '{}'; v_dichos := '{}';
    if v_examen then
      -- A cada tema le toca una parte igual del tiempo, y otro tanto segun lo
      -- que ha pesado en parciales viejos. Sin parciales, todos valen 1.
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
                  join temas t on t.id = e.tema_id) w) x;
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
      v_foco := null; v_tema := v_tarea.tema_id;
      if v_examen and cardinality(v_nombres) > 0 then
        if v_i >= v_n and v_n > 1 then
          v_foco := 'Repaso general y preguntas de todo lo que entra' || coalesce('. Lo que más ha salido en parciales: ' || v_salen, '');
        else
          select coalesce(min(c.k) filter (where c.hasta > (v_i - 1)::numeric * cardinality(v_nombres) / greatest(v_n - 1, 1) + 0.0001), cardinality(v_nombres)),
                 coalesce(max(c.k) filter (where c.hasta <= v_i::numeric * cardinality(v_nombres) / greatest(v_n - 1, 1) + 0.0001), 0)
            into v_a, v_b
          from unnest(v_cortes) with ordinality as c(hasta, k);
          v_b := greatest(v_a, v_b);
          v_a := least(v_a, cardinality(v_nombres));
          v_b := least(v_b, cardinality(v_nombres));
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
                                              'DD/MM HH24:MI'))));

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
