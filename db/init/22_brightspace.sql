-- =============================================================
-- 22. ENTREGAS DE BRIGHTSPACE
-- =============================================================
-- La cli lee el calendario de Brightspace (un enlace privado que vive en
-- .env) y aqui se decide que hacer con cada actividad. Las nuevas esperan
-- en la bandeja, igual que lo que se oye en clase. Si alla mueven una
-- fecha, se mueve aqui; pero si esa fecha la pusiste tu, se propone el
-- cambio y decides. Nada se borra: que una actividad deje de salir no
-- quiere decir que ya no haya que entregarla.
--
--   guardar_brightspace()  lo que trajo la lectura de hoy
--   fallo_brightspace()    no se pudo leer: queda el motivo para el panel
--   estado_brightspace()   lo que muestra el panel
-- =============================================================

create table if not exists brightspace_entregas (
  uid          text primary key,                  -- no cambia aunque cambien el titulo o la fecha
  materia_id   uuid not null references materias(id) on delete cascade,
  titulo       text not null,
  tipo         text not null,
  fecha        timestamptz not null,              -- la ultima que dio Brightspace
  url          text,
  propuesta_id uuid references propuestas(id) on delete set null,
  tarea_id     uuid references tareas(id) on delete set null,
  creado_en    timestamptz not null default now()
);
create index if not exists brightspace_tarea_idx on brightspace_entregas (tarea_id);
create index if not exists brightspace_propuesta_idx on brightspace_entregas (propuesta_id);
comment on table brightspace_entregas is 'Cada actividad que ha salido en el calendario de Brightspace, con la propuesta o la tarea que le toca aqui.';

create table if not exists brightspace_lectura (
  unica    boolean primary key default true check (unica),
  leido_en timestamptz not null default now(),    -- ultimo intento
  bien_en  timestamptz,                           -- ultima vez que se pudo leer
  error    text,                                  -- nunca lleva el enlace
  entregas int not null default 0,
  resto    jsonb not null default '[]'            -- [{titulo, motivo, fecha, curso}] que no se reconocio
);
comment on table brightspace_lectura is 'Como va la lectura del calendario de Brightspace (una sola fila).';


-- Lo ya anotado que parece la misma actividad: igual de titulo, o del mismo
-- tipo y numero ("Taller 2" y "Taller 2 de normalizacion"). Ante la duda no
-- se juntan: ver algo dos veces en la bandeja es mejor que perder una entrega.
create or replace function entrega_parecida(p_materia uuid, p_titulo text, p_tipo text, p_fecha timestamptz)
returns table (tarea_id uuid, propuesta_id uuid, dias int)
language sql stable
set search_path = public
as $$
  with anotadas as (
    select t.id as tarea, null::uuid as propuesta, t.titulo, t.tipo, (t.fecha_limite at time zone tz_local())::date as dia
    from tareas t
    where t.materia_id = p_materia and t.estado in ('pendiente','en_progreso','hecha')
      and not exists (select 1 from brightspace_entregas b where b.tarea_id = t.id)
    union all
    select null, p.id, p.payload->>'titulo', p.payload->>'tipo', fecha_segura(p.payload->>'fecha_limite')
    from propuestas p
    join materias m on m.id = p_materia and m.codigo = upper(p.payload->>'materia')
    where p.estado = 'pendiente' and p.tipo = 'tarea' and not p.payload ? 'cambia'
      and not exists (select 1 from brightspace_entregas b where b.propuesta_id = p.id)
  )
  select a.tarea, a.propuesta, d.dias
  from anotadas a
  cross join lateral (select abs(a.dia - (p_fecha at time zone tz_local())::date)) as d(dias)
  where coalesce(d.dias, 0) <= 10
    and (misma_entrega(a.titulo, p_titulo)
         or (a.tipo = p_tipo and numeros_en(a.titulo) <> '{}' and numeros_en(a.titulo) = numeros_en(p_titulo)))
  order by d.dias nulls last, a.tarea nulls last
  limit 1
$$;
comment on function entrega_parecida is 'La tarea o propuesta de una materia que parece la misma actividad de Brightspace y aun no esta enlazada a otra.';


-- p_entregas: [{uid, materia, titulo, tipo, fecha, url}]
create or replace function guardar_brightspace(p_entregas jsonb, p_resto jsonb default '[]')
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  e         record;
  b         brightspace_entregas;
  p         propuestas;
  t         tareas;
  v_payload jsonb;
  v_tarea   uuid;
  v_prop    uuid;
  v_nueva   boolean;
  v_total   int := 0;
  v_nuevas  int := 0;
  v_avisos  text[] := '{}';
begin
  perform pg_advisory_xact_lock(hashtext('guardar_brightspace'));   -- una lectura a la vez

  -- Lo que se acepto desde la ultima lectura ya es una tarea.
  update brightspace_entregas x
  set tarea_id = pr.entidad_creada_id
  from propuestas pr
  where pr.id = x.propuesta_id and pr.estado = 'aceptada' and x.tarea_id is null
    and exists (select 1 from tareas where id = pr.entidad_creada_id);

  for e in
    select x.uid, btrim(x.titulo) as titulo, x.tipo, x.fecha, x.url, m.id as materia_id, m.codigo
    from jsonb_to_recordset(p_entregas) as x(uid text, materia text, titulo text, tipo text, fecha timestamptz, url text)
    join semestres s on s.activo
    join materias m on m.semestre_id = s.id and m.codigo = x.materia
    -- Primero la que cae el mismo dia que algo ya anotado: que otra parecida no se lo quede.
    order by coalesce((select dias from entrega_parecida(m.id, x.titulo, x.tipo, x.fecha)), 99), x.fecha
  loop
    v_total := v_total + 1;
    v_payload := jsonb_strip_nulls(jsonb_build_object('titulo', e.titulo, 'materia', e.codigo, 'tipo', e.tipo,
      'fecha_limite', to_char(e.fecha at time zone tz_local(), 'YYYY-MM-DD"T"HH24:MI'),
      'origen', 'brightspace', 'descripcion', '[Abrir en Brightspace](' || e.url || ')'));

    select * into b from brightspace_entregas where uid = e.uid;
    v_nueva := not found;
    if v_nueva then
      continue when e.fecha < now();              -- lo que ya paso no se propone
      select tarea_id, propuesta_id into v_tarea, v_prop from entrega_parecida(e.materia_id, e.titulo, e.tipo, e.fecha);
      if v_prop is not null then
        -- Ya se habia oido en clase: queda con su cita y con la fecha oficial.
        update propuestas set payload = payload || (v_payload - 'titulo' - 'tipo'), confianza = 1 where id = v_prop;
      elsif v_tarea is null then
        insert into propuestas (tipo, payload, confianza) values ('tarea', v_payload, 1) returning id into v_prop;
        v_nuevas := v_nuevas + 1;
      end if;
      insert into brightspace_entregas (uid, materia_id, titulo, tipo, fecha, url, propuesta_id, tarea_id)
      values (e.uid, e.materia_id, e.titulo, e.tipo, e.fecha, e.url, v_prop, v_tarea)
      returning * into b;
    end if;

    select * into p from propuestas where id = b.propuesta_id;
    select * into t from tareas where id = b.tarea_id and estado in ('pendiente','en_progreso');

    if t.id is null then
      if p.estado = 'pendiente' and (e.titulo, e.fecha) is distinct from (b.titulo, b.fecha) then
        update propuestas
        set payload = payload || jsonb_build_object('fecha_limite', v_payload->'fecha_limite')
                   || case when payload->>'titulo' = b.titulo then jsonb_build_object('titulo', e.titulo) else '{}' end
        where id = p.id;
      elsif p.estado = 'rechazada' and b.fecha < p.resuelta_en and e.fecha > greatest(b.fecha, now()) then
        -- Se descarto cuando ya habia pasado y ahora hay mas plazo.
        insert into propuestas (tipo, payload, confianza) values ('tarea', v_payload, 1) returning id into v_prop;
        update brightspace_entregas set propuesta_id = v_prop where uid = e.uid;
        v_nuevas := v_nuevas + 1;
      end if;
    else
      if t.titulo = b.titulo and e.titulo <> b.titulo then
        update tareas set titulo = e.titulo where id = t.id;
      end if;

      if t.fecha_limite = b.fecha and e.fecha <> b.fecha then
        update tareas
        set fecha_limite = e.fecha,
            descripcion = concat_ws(E'\n', nullif(descripcion, ''), format('Brightspace movió la fecha: era el %s.',
              to_char(b.fecha at time zone tz_local(), 'DD/MM HH24:MI')))
        where id = t.id;
        v_avisos := v_avisos || format('%s: ahora vence el %s', e.titulo, to_char(e.fecha at time zone tz_local(), 'DD/MM HH24:MI'));
      elsif (t.fecha_limite at time zone tz_local())::date = (e.fecha at time zone tz_local())::date then
        -- El mismo dia: 23:59 es "sin hora", y Brightspace si la sabe.
        if to_char(t.fecha_limite at time zone tz_local(), 'HH24:MI') = '23:59' then
          update tareas set fecha_limite = e.fecha where id = t.id and fecha_limite <> e.fecha;
        end if;
      elsif v_nueva or e.fecha <> b.fecha then
        -- La fecha de la tarea no salio de Brightspace: se pregunta.
        v_payload := jsonb_build_object('titulo', 'Cambiar la fecha: ' || t.titulo, 'materia', e.codigo, 'tipo', t.tipo,
          'fecha_limite', v_payload->'fecha_limite', 'origen', 'brightspace', 'cambia', t.id);
        if p.estado = 'pendiente' and p.payload ? 'cambia' then
          v_prop := p.id;
          update propuestas set payload = v_payload where id = v_prop;
        else
          insert into propuestas (tipo, payload, confianza) values ('tarea', v_payload, 1) returning id into v_prop;
          update brightspace_entregas set propuesta_id = v_prop where uid = e.uid;
        end if;
        update propuestas set cita_texto = format('Brightspace dice %s y en tu agenda %s.',
          to_char(e.fecha at time zone tz_local(), 'DD/MM HH24:MI'),
          coalesce('está para el ' || to_char(t.fecha_limite at time zone tz_local(), 'DD/MM HH24:MI'), 'no tiene fecha'))
        where id = v_prop;
        v_avisos := v_avisos || format('%s: tiene otra fecha, por revisar en la bandeja', e.titulo);
      end if;

      -- Si ya coinciden, el cambio que estaba propuesto sobra.
      update propuestas x set estado = 'rechazada'
      from tareas y
      where x.id = p.id and x.estado = 'pendiente' and x.payload ? 'cambia' and y.id = t.id
        and (y.fecha_limite at time zone tz_local())::date = (e.fecha at time zone tz_local())::date;
    end if;

    update brightspace_entregas
    set titulo = e.titulo, tipo = e.tipo, fecha = e.fecha, url = coalesce(e.url, url)
    where uid = e.uid and (titulo, tipo, fecha, url) is distinct from (e.titulo, e.tipo, e.fecha, coalesce(e.url, url));
  end loop;

  insert into brightspace_lectura (leido_en, bien_en, error, entregas, resto)
  values (now(), now(), null, v_total, coalesce(p_resto, '[]'))
  on conflict (unica) do update set leido_en = now(), bien_en = now(), error = null,
    entregas = excluded.entregas, resto = excluded.resto;

  return jsonb_build_object('ok', true, 'entregas', v_total, 'nuevas', v_nuevas, 'avisos', to_jsonb(v_avisos));
end $$;
comment on function guardar_brightspace is 'Recibe lo leido del calendario de Brightspace: propone las actividades nuevas y sigue los cambios de fecha de las conocidas.';


create or replace function fallo_brightspace(p_error text)
returns void
language sql
set search_path = public
as $$
  insert into brightspace_lectura (error) values (p_error)
  on conflict (unica) do update set leido_en = now(), error = excluded.error;
$$;
comment on function fallo_brightspace is 'Anota que no se pudo leer el calendario de Brightspace y por que.';


create or replace function estado_brightspace()
returns jsonb
language sql stable
set search_path = public
as $$
  select coalesce(
    (select to_jsonb(l) - 'unica' || '{"conectado": true}' from brightspace_lectura l),
    '{"conectado": false}')
$$;
comment on function estado_brightspace is 'Cuando se leyo el calendario de Brightspace, si fallo y que actividades no se reconocieron.';
