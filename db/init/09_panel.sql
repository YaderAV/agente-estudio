-- =============================================================
-- PANEL WEB: acceso, calendario y tablero
-- =============================================================
-- El panel se publica en internet, asi que quien entra y quien lo
-- intenta queda en la base:
--
--   panel_sesiones   una fila por dispositivo con sesion abierta. Se
--                    guarda el SHA-256 del token, nunca el token: una
--                    copia de la base no sirve para entrar.
--   panel_accesos    cada intento de login, bueno o malo.
--
-- El limite de intentos tambien vive aqui (panel_puede_intentar): es
-- una regla del sistema, no del servicio web, y sobrevive a reinicios.
--
-- calendario() y tablero() son las dos consultas grandes del panel:
-- cada una resuelve una pantalla entera en un solo viaje a la base.
-- =============================================================


-- =============================================================
-- 1. SESIONES Y ACCESOS
-- =============================================================

create table if not exists panel_sesiones (
  id           uuid primary key default uuid_generate_v4(),
  token_hash   text not null unique,
  creada_en    timestamptz not null default now(),
  ultimo_uso   timestamptz not null default now(),
  expira_en    timestamptz not null,
  ip           text,
  dispositivo  text,                       -- User-Agent recortado
  revocada_en  timestamptz,

  constraint panel_sesion_hash_valido check (token_hash ~ '^[0-9a-f]{64}$'),
  constraint panel_sesion_expira_despues check (expira_en > creada_en)
);

create index if not exists panel_sesiones_vivas_idx on panel_sesiones (expira_en)
  where revocada_en is null;


create table if not exists panel_accesos (
  id           bigserial primary key,
  fecha        timestamptz not null default now(),
  ip           text not null,
  exito        boolean not null,
  dispositivo  text
);

create index if not exists panel_accesos_fecha_idx on panel_accesos (fecha desc);
create index if not exists panel_accesos_fallos_idx on panel_accesos (ip, fecha desc)
  where not exito;


-- Puede esta IP intentar entrar ahora? Dos frenos:
--   * por IP: 5 fallos en 15 minutos la bloquean hasta que el mas
--     viejo de esos 5 cumpla 15 minutos;
--   * global: 40 fallos en 15 minutos (muchas IP probando a la vez)
--     cierran el login para todos durante ese tiempo.
-- Con eso, adivinar una clave de 12 caracteres al azar es imposible en
-- la practica: como mucho 480 intentos por hora.
create or replace function panel_puede_intentar(p_ip text) returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_limite_ip     constant int := 5;
  v_limite_global constant int := 40;
  v_ventana       constant interval := interval '15 minutes';
  v_libre         timestamptz;
begin
  select min(fecha) + v_ventana into v_libre
  from (select fecha from panel_accesos
        where ip = p_ip and not exito and fecha > now() - v_ventana
        order by fecha desc limit v_limite_ip) f
  having count(*) >= v_limite_ip;

  if v_libre is null then
    select min(fecha) + v_ventana into v_libre
    from (select fecha from panel_accesos
          where not exito and fecha > now() - v_ventana
          order by fecha desc limit v_limite_global) f
    having count(*) >= v_limite_global;
  end if;

  if v_libre is not null and v_libre > now() then
    return jsonb_build_object('ok', false,
      'espera_seg', ceil(extract(epoch from v_libre - now()))::int);
  end if;
  return jsonb_build_object('ok', true, 'espera_seg', 0);
end $$;


create or replace function panel_registrar_intento(
  p_ip text, p_exito boolean, p_dispositivo text default null
) returns void
language sql
set search_path = public
as $$
  insert into panel_accesos (ip, exito, dispositivo)
  values (coalesce(nullif(btrim(p_ip), ''), '?'), p_exito, left(p_dispositivo, 200));
$$;


create or replace function panel_abrir_sesion(
  p_token_hash  text,
  p_ip          text default null,
  p_dispositivo text default null,
  p_dias        int default 30
) returns uuid
language sql
set search_path = public
as $$
  insert into panel_sesiones (token_hash, ip, dispositivo, expira_en)
  values (p_token_hash, p_ip, left(p_dispositivo, 200),
          now() + make_interval(days => least(greatest(p_dias, 1), 90)))
  returning id;
$$;


-- Valida el token de una peticion. De paso anota el ultimo uso, pero
-- como mucho una vez por minuto: no vale una escritura por peticion.
create or replace function panel_validar_sesion(p_token_hash text) returns boolean
language plpgsql
set search_path = public
as $$
declare v_s panel_sesiones;
begin
  select * into v_s from panel_sesiones
  where token_hash = p_token_hash and revocada_en is null and expira_en > now();
  if not found then
    return false;
  end if;
  if v_s.ultimo_uso < now() - interval '1 minute' then
    update panel_sesiones set ultimo_uso = now() where id = v_s.id;
  end if;
  return true;
end $$;


create or replace function panel_cerrar_sesion(p_token_hash text) returns boolean
language sql
set search_path = public
as $$
  with x as (
    update panel_sesiones set revocada_en = now()
    where token_hash = p_token_hash and revocada_en is null
    returning 1)
  select exists (select 1 from x);
$$;


-- Cerrar la sesion de otro dispositivo (o todas menos la actual).
create or replace function panel_revocar(
  p_id uuid default null, p_excepto_hash text default null
) returns int
language sql
set search_path = public
as $$
  with x as (
    update panel_sesiones set revocada_en = now()
    where revocada_en is null
      and (p_id is null or id = p_id)
      and (p_excepto_hash is null or token_hash <> p_excepto_hash)
    returning 1)
  select count(*)::int from x;
$$;


create or replace function panel_limpiar() returns int
language sql
set search_path = public
as $$
  with s as (
    delete from panel_sesiones
    where expira_en < now() - interval '7 days'
       or revocada_en < now() - interval '7 days'
    returning 1),
  a as (
    delete from panel_accesos where fecha < now() - interval '90 days' returning 1)
  select ((select count(*) from s) + (select count(*) from a))::int;
$$;


-- Lo que el panel muestra en "Seguridad". Sin el hash del token.
create or replace view v_panel_sesiones as
select id, creada_en, ultimo_uso, expira_en, ip, dispositivo
from panel_sesiones
where revocada_en is null and expira_en > now()
order by ultimo_uso desc;

create or replace view v_panel_accesos as
select id, fecha, ip, exito, dispositivo
from panel_accesos
order by id desc;


-- =============================================================
-- 2. CALENDARIO
-- =============================================================
-- Todo lo que ocupa tiempo entre dos fechas, listo para dibujar: con
-- el color de la materia, el estado y un "ref_id" para saltar a lo
-- relacionado (la clase ya ingerida, la tarea de una sesion).
-- A diferencia de agenda() (la que usa el agente) incluye lo ya
-- hecho: un calendario tambien es historial.

create or replace function calendario(p_desde date, p_hasta date)
returns table (
  tipo     text,          -- clase | evento | entrega | estudio
  id       uuid,
  titulo   text,
  inicio   timestamptz,
  fin      timestamptz,
  codigo   text,
  color    text,
  estado   text,
  detalle  text,
  ref_id   uuid
)
language sql stable
set search_path = public
as $$
  with dias as (
    select g::date as fecha from generate_series(p_desde, p_hasta, interval '1 day') g
  ),
  lim as (
    select p_desde::timestamp at time zone tz_local()       as t1,
           (p_hasta + 1)::timestamp at time zone tz_local() as t2
  )
  -- Clases del horario. Si esa clase ya se ingirio, ref_id apunta a ella.
  select 'clase', b.id, m.nombre,
         (d.fecha + b.hora_inicio) at time zone tz_local(),
         (d.fecha + b.hora_fin)    at time zone tz_local(),
         m.codigo, m.color,
         case when sc.id is not null then 'registrada' else 'horario' end,
         coalesce(b.salon, b.modalidad),
         sc.id
  from dias d
  join bloques_horario b on b.dia_semana = extract(isodow from d.fecha)::int
  join materias  m on m.id = b.materia_id
  join semestres s on s.id = m.semestre_id
  left join lateral (
    select x.id from sesiones_clase x
    where x.materia_id = m.id and x.fecha = d.fecha
    order by x.hora_inicio nulls first limit 1
  ) sc on true
  where s.activo and d.fecha between s.fecha_inicio and s.fecha_fin

  union all
  select 'evento', e.id, e.titulo, e.inicio, e.fin, m.codigo, m.color, e.tipo,
         e.ubicacion, null::uuid
  from eventos e
  left join materias m on m.id = e.materia_id
  cross join lim
  where e.inicio < lim.t2 and e.fin > lim.t1

  union all
  select 'entrega', t.id, t.titulo, t.fecha_limite, t.fecha_limite, m.codigo, m.color,
         t.estado, t.tipo, t.parent_id
  from tareas t
  left join materias m on m.id = t.materia_id
  cross join lim
  where t.estado <> 'cancelada'
    and t.fecha_limite >= lim.t1 and t.fecha_limite < lim.t2

  union all
  select 'estudio', se.id, coalesce(t.titulo, te.nombre, 'Sesión guiada'),
         coalesce(se.inicio_real, se.inicio_programado),
         coalesce(se.fin_real, se.fin_programado),
         m.codigo, m.color, se.estado, se.motivo, se.tarea_id
  from sesiones_estudio se
  left join tareas t   on t.id  = se.tarea_id
  left join temas  te  on te.id = se.tema_id
  left join materias m on m.id  = coalesce(se.materia_id, t.materia_id, te.materia_id)
  cross join lim
  where se.estado <> 'omitida'
    and se.inicio_programado < lim.t2 and se.fin_programado > lim.t1

  order by 4, 5;
$$;


-- =============================================================
-- 3. TABLERO
-- =============================================================
-- La pantalla "Hoy" en una sola llamada. SQL puro: no gasta ni una
-- peticion al modelo de lenguaje.

create or replace function tablero() returns jsonb
language sql stable
set search_path = public
as $$
  with hoy as (select (now() at time zone tz_local())::date as d),
  sem as (select * from semestres where activo),
  act as (select * from v_actividad_estudio),
  racha as (
    -- dias seguidos con actividad, contando hacia atras desde hoy (o
    -- desde ayer, si hoy todavia no has estudiado)
    select count(*) as n
    from act a, hoy
    where a.minutos_estudio + a.tarjetas + a.preguntas > 0
      and a.dia > coalesce((select max(b.dia) from act b
                            where b.minutos_estudio + b.tarjetas + b.preguntas = 0
                              and b.dia < hoy.d), hoy.d - 84)
  )
  select jsonb_build_object(
    'fecha', hoy.d,
    'ahora', now(),
    'semestre', (
      select jsonb_build_object(
        'nombre', s.nombre, 'inicio', s.fecha_inicio, 'fin', s.fecha_fin,
        'semana', greatest(1, (hoy.d - s.fecha_inicio) / 7 + 1),
        'semanas', ceil((s.fecha_fin - s.fecha_inicio + 1) / 7.0)::int,
        'dias_restantes', greatest(s.fecha_fin - hoy.d, 0))
      from sem s),
    'agenda', (
      select coalesce(jsonb_agg(to_jsonb(c) order by c.inicio, c.fin), '[]'::jsonb)
      from calendario(hoy.d, hoy.d) c),
    'proxima_clase', (select to_jsonb(p) from proxima_clase() p),
    'sesion_en_curso', (
      select jsonb_build_object('id', se.id, 'inicio', se.inicio_real,
               'fin_previsto', se.fin_programado,
               'titulo', coalesce(t.titulo, te.nombre, 'Sesión guiada'), 'codigo', m.codigo,
               'color', m.color, 'guiada', se.guia is not null)
      from sesiones_estudio se
      left join tareas t   on t.id = se.tarea_id
      left join temas te   on te.id = se.tema_id
      left join materias m on m.id = coalesce(se.materia_id, t.materia_id, te.materia_id)
      where se.estado = 'en_progreso'
      order by se.inicio_real desc nulls last limit 1),
    'entregas', (
      select coalesce(jsonb_agg(x order by x.fecha_limite nulls last), '[]'::jsonb)
      from (select v.id, v.titulo, v.tipo, v.estado, v.codigo, m.color, v.fecha_limite,
                   v.dias_restantes, v.peso_nota, v.prioridad, v.esfuerzo_est_min,
                   t.esfuerzo_real_min, v.parent_id,
                   (select p.titulo from tareas p where p.id = v.parent_id) as proyecto,
                   (select count(*) from tareas h where h.parent_id = v.id
                      and h.estado in ('pendiente', 'en_progreso')) as subtareas_abiertas
            from v_pendientes v
            join tareas t on t.id = v.id
            left join materias m on m.id = t.materia_id
            order by v.fecha_limite nulls last
            limit 12) x),
    'repaso', resumen_repaso(),
    'propuestas', (select count(*) from propuestas where estado = 'pendiente'),
    'sesiones_sin_marcar', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', se.id, 'inicio', se.inicio_programado, 'fin', se.fin_programado,
               'titulo', coalesce(t.titulo, te.nombre, 'Sesión guiada'))
             order by se.inicio_programado desc), '[]'::jsonb)
      from sesiones_estudio se
      left join tareas t on t.id = se.tarea_id
      left join temas te on te.id = se.tema_id
      where se.estado = 'agendada' and se.fin_programado < now()
        and se.fin_programado > now() - interval '7 days'),
    'estudio', jsonb_build_object(
      'racha_dias', (select n from racha),
      'min_hoy', (select minutos_estudio from act, hoy where dia = hoy.d),
      'min_semana', (select coalesce(sum(minutos_estudio), 0) from act, hoy
                     where dia >= date_trunc('week', hoy.d::timestamp)::date),
      'tarjetas_semana', (select coalesce(sum(tarjetas), 0) from act, hoy
                          where dia >= date_trunc('week', hoy.d::timestamp)::date),
      'preguntas_semana', (select coalesce(sum(preguntas), 0) from act, hoy
                           where dia >= date_trunc('week', hoy.d::timestamp)::date),
      'meta_min_dia', pref('max_min_dia', '300')::int,
      'actividad', (select jsonb_agg(jsonb_build_object(
                             'dia', dia, 'min', minutos_estudio, 'tarjetas', tarjetas, 'preguntas', preguntas)
                           order by dia) from act)),
    'cursos', (select coalesce(jsonb_agg(to_jsonb(c) order by c.codigo), '[]'::jsonb)
               from v_cursos c))
  from hoy;
$$;


-- =============================================================
-- 4. PENDIENTES DE UN CURSO
-- =============================================================
-- Las tareas de un curso como arbol: cada proyecto seguido de sus
-- partes (y las partes de sus partes), en orden de entrega. WITH
-- RECURSIVE baja por parent_id desde las tareas raiz; la columna ruta
-- (la fecha de cada ancestro) ordena en profundidad, y visitados corta
-- un ciclo si alguien encadenara A -> B -> A desde fuera de la API.
-- grupo dice en que seccion va cada tarea: vencida, semana (vence en
-- 7 dias), despues, sin_fecha o hecha. Las canceladas no salen.
create or replace function tareas_del_curso(p_materia text)
returns table (id uuid, parent_id uuid, nivel int, titulo text, descripcion text, tipo text,
               estado text, prioridad smallint, fecha_limite timestamptz, dias_restantes numeric,
               peso_nota numeric, esfuerzo_est_min int, esfuerzo_real_min int,
               completada_en timestamptz, origen text, partes int, partes_hechas int, grupo text)
language sql stable
set search_path = public
as $$
  with recursive m as (
    select resolver_materia(p_materia) as id
  ),
  arbol as (
    -- Raices: las tareas del curso sin proyecto padre en el curso.
    select t.id, 0 as nivel, array[t.id] as visitados,
           array[coalesce(to_char(t.fecha_limite at time zone 'UTC', 'YYYYMMDDHH24MI'), '999999999999')
                 || to_char(t.creado_en at time zone 'UTC', 'YYYYMMDDHH24MISSUS') || t.titulo] as ruta
    from tareas t, m
    where t.materia_id = m.id and t.estado <> 'cancelada'
      and not exists (select 1 from tareas p
                      where p.id = t.parent_id and p.materia_id = t.materia_id
                        and p.estado <> 'cancelada')
    union all
    -- Partes: las hijas de lo que ya esta en el arbol.
    select t.id, a.nivel + 1, a.visitados || t.id,
           a.ruta || (coalesce(to_char(t.fecha_limite at time zone 'UTC', 'YYYYMMDDHH24MI'), '999999999999')
                      || to_char(t.creado_en at time zone 'UTC', 'YYYYMMDDHH24MISSUS') || t.titulo)
    from tareas t
    join arbol a on t.parent_id = a.id
    where t.estado <> 'cancelada' and not t.id = any(a.visitados)
  )
  select t.id, t.parent_id, a.nivel, t.titulo, t.descripcion, t.tipo, t.estado, t.prioridad,
         t.fecha_limite,
         round(extract(epoch from (t.fecha_limite - now())) / 86400.0, 2),
         t.peso_nota, t.esfuerzo_est_min, t.esfuerzo_real_min, t.completada_en, t.origen,
         h.partes, h.partes_hechas,
         case
           when t.estado = 'hecha'                           then 'hecha'
           when t.fecha_limite is null                       then 'sin_fecha'
           when t.fecha_limite < now()                       then 'vencida'
           when t.fecha_limite < now() + interval '7 days'   then 'semana'
           else 'despues'
         end
  from arbol a
  join tareas t on t.id = a.id
  cross join lateral (
    select count(*)::int as partes,
           count(*) filter (where x.estado = 'hecha')::int as partes_hechas
    from tareas x where x.parent_id = t.id and x.estado <> 'cancelada'
  ) h
  order by a.ruta;
$$;


-- =============================================================
-- Uso de los modelos por clase de trabajo
-- =============================================================
-- Cada llamada a un modelo queda en uso_llm con su proposito (decidir,
-- redactar, sintetizar, palacio, extraccion...). Esta funcion responde
-- "que modelo hizo que, y cuanto tardo": con ella se ve en el panel si
-- repartir el trabajo entre la nube y el modelo local esta sirviendo.
create or replace function uso_llm_por_proposito(p_dias int default 7)
returns table (proposito text, proveedor text, modelo text, peticiones bigint, exitosas bigint,
               ms_mediana int, ms_p90 int, tokens_entrada bigint, tokens_salida bigint)
language sql stable
set search_path = public
as $$
  select u.proposito, u.proveedor, u.modelo,
         count(*), count(*) filter (where u.estado = 200),
         (percentile_cont(0.5) within group (order by u.duracion_ms)
            filter (where u.estado = 200))::int,
         (percentile_cont(0.9) within group (order by u.duracion_ms)
            filter (where u.estado = 200))::int,
         coalesce(sum(u.tokens_entrada), 0), coalesce(sum(u.tokens_salida), 0)
  from uso_llm u
  where u.fecha >= now() - make_interval(days => greatest(p_dias, 1))
  group by u.proposito, u.proveedor, u.modelo
  order by u.proposito, count(*) desc;
$$;
