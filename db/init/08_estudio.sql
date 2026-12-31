-- =============================================================
-- ESTUDIO: palacios mentales, tarjetas de repaso y sesiones en vivo
-- =============================================================
-- Un PALACIO MENTAL (metodo de loci) asocia cada idea de una clase a
-- un lugar de un recorrido que ya conoces de memoria (tu casa, el
-- camino a la universidad). Aqui:
--
--   recorridos           los lugares, en orden. Los defines una vez.
--   palacios             uno por clase: que recorrido usa y el hilo
--                        que une las estaciones.
--   palacio_estaciones   lugar + concepto + imagen mental + lo que
--                        hay que saber.
--   tarjetas / repasos   la pregunta de cada estacion, programada con
--                        repeticion espaciada (FSRS).
--
-- El agente genera el contenido (servicios/agente/estudio.py) pero no
-- lo escribe a mano: llama a guardar_palacio(), que valida y guarda
-- todo en una sola transaccion.
--
-- Va despues de 07_roles.sh: los permisos de lo que se crea aqui salen
-- de los ALTER DEFAULT PRIVILEGES de ese script.
-- =============================================================


-- =============================================================
-- 1. TABLAS
-- =============================================================

create table if not exists recorridos (
  id              uuid primary key default uuid_generate_v4(),
  nombre          text not null unique,
  descripcion     text,
  lugares         text[] not null,           -- en el orden en que se recorren
  predeterminado  boolean not null default false,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),

  constraint recorrido_nombre_no_vacio check (btrim(nombre) <> ''),
  constraint recorrido_lugares_suficientes check (cardinality(lugares) between 4 and 80)
);

-- Solo un recorrido predeterminado.
create unique index if not exists recorrido_unico_predeterminado
  on recorridos (predeterminado) where predeterminado;

-- Cada materia puede tener su propio recorrido: asi las imagenes de
-- Redes no se pisan con las de Bases de Datos.
alter table materias
  add column if not exists recorrido_id uuid references recorridos(id) on delete set null;


create table if not exists palacios (
  id               uuid primary key default uuid_generate_v4(),
  materia_id       uuid not null references materias(id) on delete cascade,
  sesion_clase_id  uuid references sesiones_clase(id) on delete cascade,
  recorrido_id     uuid references recorridos(id) on delete set null,
  titulo           text not null,
  hilo             text,                     -- la historia que une las estaciones
  origen           text not null default 'agente',
  modelo           text,                     -- que LLM lo genero
  creado_en        timestamptz not null default now(),
  actualizado_en   timestamptz not null default now(),

  constraint palacio_origen_valido check (origen in ('agente', 'manual'))
);

-- Un palacio por clase: volver a generarlo lo reemplaza.
create unique index if not exists palacio_unico_por_clase
  on palacios (sesion_clase_id) where sesion_clase_id is not null;
create index if not exists palacios_materia_idx on palacios (materia_id);


create table if not exists palacio_estaciones (
  id           uuid primary key default uuid_generate_v4(),
  palacio_id   uuid not null references palacios(id) on delete cascade,
  orden        smallint not null,
  lugar        text not null,                -- donde ocurre la imagen
  concepto     text not null,                -- que hay que recordar
  imagen       text not null,                -- la escena que lo codifica
  explicacion  text,                         -- el contenido real, sin adornos
  tema_id      uuid references temas(id) on delete set null,

  -- DEFERRABLE: la unicidad se comprueba al final de la sentencia, no
  -- fila por fila. Sin eso, renumerar (5->4, 6->5) chocaria a mitad
  -- de camino segun el orden en que Postgres toque las filas.
  constraint estacion_orden_unico unique (palacio_id, orden) deferrable initially immediate,
  constraint estacion_orden_positivo check (orden > 0)
);

create index if not exists estaciones_tema_idx on palacio_estaciones (tema_id);


-- Las tablas tarjetas y repasos existian desde el primer esquema pero
-- nadie las usaba. Ahora cada estacion de un palacio trae su tarjeta.
alter table tarjetas
  add column if not exists estacion_id uuid references palacio_estaciones(id) on delete cascade,
  add column if not exists sesion_clase_id uuid references sesiones_clase(id) on delete set null,
  add column if not exists origen text not null default 'manual';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'tarjeta_origen_valido') then
    -- 17_practica.sql la amplia con 'error'.
    alter table tarjetas add constraint tarjeta_origen_valido
      check (origen in ('manual', 'palacio', 'agente'));
  end if;
end $$;

create index if not exists tarjetas_estacion_idx on tarjetas (estacion_id);
create index if not exists tarjetas_materia_idx  on tarjetas (materia_id);


-- Recorrido de ejemplo para que todo funcione desde el primer dia.
-- Sirve mejor uno tuyo: edita este o crea otro desde el panel.
insert into recorridos (nombre, descripcion, lugares, predeterminado)
select 'Casa',
       'Recorrido de ejemplo por una casa. Cambia los lugares por los de la tuya, '
       'en el orden en que los caminas.',
       array['La puerta de entrada', 'El perchero del recibidor', 'El sofa de la sala',
             'El televisor', 'La mesa del comedor', 'La nevera', 'La estufa',
             'El lavaplatos', 'El pasillo', 'El espejo del bano', 'La ducha',
             'La puerta de tu cuarto', 'Tu cama', 'El closet', 'Tu escritorio',
             'La ventana de tu cuarto', 'El balcon', 'Las escaleras', 'El garaje',
             'La acera frente a la casa'],
       true
where not exists (select 1 from recorridos);


-- =============================================================
-- 2. RECORRIDOS
-- =============================================================

create or replace function guardar_recorrido(
  p_nombre         text,
  p_lugares        text[],
  p_descripcion    text default null,
  p_id             uuid default null,
  p_predeterminado boolean default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_lugares text[];
  v_id      uuid;
begin
  -- Fuera vacios y repetidos, conservando el orden.
  select array_agg(l order by pos) into v_lugares
  from (select distinct on (lower(btrim(l))) btrim(l) as l, pos
        from unnest(coalesce(p_lugares, '{}')) with ordinality as u(l, pos)
        where btrim(l) <> ''
        order by lower(btrim(l)), pos) x;

  if coalesce(btrim(p_nombre), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'El recorrido necesita un nombre.');
  end if;
  if coalesce(cardinality(v_lugares), 0) < 4 then
    return jsonb_build_object('ok', false, 'error',
      'Un recorrido necesita al menos 4 lugares distintos (lo ideal son 15 o mas).');
  end if;
  if cardinality(v_lugares) > 80 then
    return jsonb_build_object('ok', false, 'error', 'Maximo 80 lugares por recorrido.');
  end if;

  if p_predeterminado then
    update recorridos set predeterminado = false where predeterminado and id is distinct from p_id;
  end if;

  if p_id is null then
    insert into recorridos (nombre, descripcion, lugares, predeterminado)
    values (btrim(p_nombre), nullif(btrim(p_descripcion), ''), v_lugares,
            coalesce(p_predeterminado, not exists (select 1 from recorridos where predeterminado)))
    returning id into v_id;
  else
    update recorridos
    set nombre = btrim(p_nombre),
        descripcion = nullif(btrim(p_descripcion), ''),
        lugares = v_lugares,
        predeterminado = coalesce(p_predeterminado, predeterminado),
        actualizado_en = now()
    where id = p_id
    returning id into v_id;
    if v_id is null then
      return jsonb_build_object('ok', false, 'error', 'No existe ese recorrido.');
    end if;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', format('Recorrido "%s" guardado con %s lugares.', btrim(p_nombre),
                      cardinality(v_lugares)));
exception
  when unique_violation then
    return jsonb_build_object('ok', false, 'error',
      format('Ya hay un recorrido llamado "%s".', btrim(p_nombre)));
end $$;


create or replace function eliminar_recorrido(p_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_r recorridos;
begin
  select * into v_r from recorridos where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese recorrido.');
  end if;
  if (select count(*) from recorridos) = 1 then
    return jsonb_build_object('ok', false, 'error',
      'Es el unico recorrido: crea otro antes de borrarlo.');
  end if;
  delete from recorridos where id = p_id;
  if v_r.predeterminado then
    update recorridos set predeterminado = true
    where id = (select id from recorridos order by creado_en limit 1);
  end if;
  return jsonb_build_object('ok', true, 'mensaje', format('Recorrido "%s" eliminado.', v_r.nombre));
end $$;


-- Que recorrido le toca a una materia y desde que lugar arranca una
-- clase. Cada clase empieza donde termino la anterior (7 lugares mas
-- adelante), dando la vuelta al llegar al final: dos clases seguidas
-- de la misma materia no ponen imagenes en los mismos lugares.
create or replace function recorrido_para_clase(p_sesion_clase_id uuid)
returns jsonb
language sql stable
set search_path = public
as $$
  with c as (
    select sc.id, sc.materia_id,
           (select count(*) from sesiones_clase a
             where a.materia_id = sc.materia_id
               and (a.fecha, a.id) < (sc.fecha, sc.id)) as posicion
    from sesiones_clase sc where sc.id = p_sesion_clase_id
  ),
  r as (
    select r.* from c
    join materias m on m.id = c.materia_id
    join recorridos r on r.id = coalesce(
      m.recorrido_id, (select id from recorridos where predeterminado limit 1),
      (select id from recorridos order by creado_en limit 1))
  )
  select jsonb_build_object(
    'id', r.id, 'nombre', r.nombre,
    'desde', (c.posicion * 7) % cardinality(r.lugares),
    -- los lugares ya rotados: el primero es donde empieza esta clase
    'lugares', (select jsonb_agg(l order by (pos - 1 - (c.posicion * 7) % cardinality(r.lugares)
                                             + cardinality(r.lugares)) % cardinality(r.lugares))
                from unnest(r.lugares) with ordinality as u(l, pos)))
  from c, r;
$$;


-- =============================================================
-- 3. PALACIOS
-- =============================================================

-- Guarda un palacio completo: cabecera, estaciones y una tarjeta por
-- estacion. Todo o nada: si una estacion viene mal, no queda medio
-- palacio. Regenerar el de una clase reemplaza el anterior, pero las
-- tarjetas que ya repasaste se conservan con su historial.
--
-- p = { "sesion_clase_id": uuid | "materia": texto,
--       "titulo", "hilo", "modelo", "origen", "recorrido_id",
--       "estaciones": [ { "lugar", "concepto", "imagen", "explicacion",
--                         "tema", "pregunta", "respuesta" } ] }
create or replace function guardar_palacio(p jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_sesion   uuid;
  v_materia  uuid;
  v_rec      uuid;
  v_id       uuid;
  v_est      uuid;
  v_tema     uuid;
  v_titulo   text;
  e          jsonb;
  n          int := 0;
  v_tarjetas int := 0;
  v_viejas   uuid[] := '{}';
  v_vieja    uuid;
begin
  if jsonb_typeof(p -> 'estaciones') is distinct from 'array' then
    return jsonb_build_object('ok', false, 'error', 'Faltan las estaciones del palacio.');
  end if;

  begin
    v_sesion := nullif(p ->> 'sesion_clase_id', '')::uuid;
    v_rec    := nullif(p ->> 'recorrido_id', '')::uuid;
  exception when invalid_text_representation then
    return jsonb_build_object('ok', false, 'error', 'El id de la clase o del recorrido no es valido.');
  end;

  if v_sesion is not null then
    select sc.materia_id,
           coalesce(nullif(btrim(p ->> 'titulo'), ''), sc.tema_principal,
                    'Clase del ' || to_char(sc.fecha, 'DD/MM'))
      into v_materia, v_titulo
    from sesiones_clase sc where sc.id = v_sesion;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'No existe esa clase.');
    end if;
  else
    v_materia := resolver_materia(p ->> 'materia');
    v_titulo  := nullif(btrim(p ->> 'titulo'), '');
    if v_materia is null then
      return jsonb_build_object('ok', false, 'error',
        format('No reconozco la materia "%s". %s', p ->> 'materia', materias_disponibles()));
    end if;
    if v_titulo is null then
      return jsonb_build_object('ok', false, 'error', 'El palacio necesita un titulo.');
    end if;
  end if;

  v_rec := coalesce(v_rec,
                    (select recorrido_id from materias where id = v_materia),
                    (select id from recorridos where predeterminado limit 1));

  if v_sesion is not null then
    -- Lo ya repasado se suelta de su estacion para que no se vaya con ella.
    with sueltas as (
      update tarjetas t set estacion_id = null
      from palacio_estaciones pe join palacios pa on pa.id = pe.palacio_id
      where pa.sesion_clase_id = v_sesion and t.estacion_id = pe.id and t.reps > 0
      returning t.id)
    select coalesce(array_agg(id), '{}') into v_viejas from sueltas;
    delete from palacios where sesion_clase_id = v_sesion;
  end if;

  insert into palacios (materia_id, sesion_clase_id, recorrido_id, titulo, hilo, origen, modelo)
  values (v_materia, v_sesion, v_rec, left(v_titulo, 200),
          nullif(btrim(p ->> 'hilo'), ''),
          coalesce(nullif(p ->> 'origen', ''), 'agente'),
          nullif(p ->> 'modelo', ''))
  returning id into v_id;

  for e in select * from jsonb_array_elements(p -> 'estaciones') loop
    continue when coalesce(btrim(e ->> 'concepto'), '') = ''
               or coalesce(btrim(e ->> 'imagen'), '') = ''
               or coalesce(btrim(e ->> 'lugar'), '') = '';
    n := n + 1;

    -- La estacion se enlaza al tema de la materia que mas se parezca
    -- al que nombro el modelo. Si no se parece a ninguno, queda suelta.
    select t.id into v_tema
    from temas t
    where t.materia_id = v_materia
      and similarity(unaccent(lower(t.nombre)), unaccent(lower(coalesce(e ->> 'tema', '')))) > 0.45
    order by similarity(unaccent(lower(t.nombre)), unaccent(lower(coalesce(e ->> 'tema', '')))) desc
    limit 1;

    insert into palacio_estaciones (palacio_id, orden, lugar, concepto, imagen, explicacion, tema_id)
    values (v_id, n, left(btrim(e ->> 'lugar'), 120), left(btrim(e ->> 'concepto'), 200),
            left(btrim(e ->> 'imagen'), 900), nullif(left(btrim(e ->> 'explicacion'), 900), ''),
            v_tema)
    returning id into v_est;

    if coalesce(btrim(e ->> 'pregunta'), '') <> '' and coalesce(btrim(e ->> 'respuesta'), '') <> '' then
      -- Si pregunta casi lo mismo que una ya repasada, sigue esa y no una nueva.
      v_vieja := null;
      select t.id into v_vieja from tarjetas t
      where t.id = any(v_viejas) and t.estacion_id is null
        and similarity(unaccent(lower(t.frente)), unaccent(lower(e ->> 'pregunta'))) > 0.6
      order by similarity(unaccent(lower(t.frente)), unaccent(lower(e ->> 'pregunta'))) desc
      limit 1;
      if v_vieja is not null then
        update tarjetas set estacion_id = v_est, tema_id = coalesce(v_tema, tema_id) where id = v_vieja;
      else
        insert into tarjetas (tema_id, materia_id, frente, reverso, estacion_id, sesion_clase_id, origen)
        values (v_tema, v_materia, left(btrim(e ->> 'pregunta'), 400),
                left(btrim(e ->> 'respuesta'), 700), v_est, v_sesion, 'palacio');
      end if;
      v_tarjetas := v_tarjetas + 1;
    end if;
  end loop;

  if n < 3 then
    -- La excepcion deshace lo insertado arriba (y el delete del anterior).
    raise exception 'Un palacio necesita al menos 3 estaciones completas (lugar, concepto e imagen); llegaron %.', n
      using errcode = 'P0001';
  end if;

  return jsonb_build_object('ok', true, 'id', v_id, 'estaciones', n, 'tarjetas', v_tarjetas,
    'mensaje', format('Palacio "%s" guardado: %s estaciones y %s tarjetas de repaso.',
                      v_titulo, n, v_tarjetas));
exception
  when raise_exception or check_violation then
    return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;


-- Editar una estacion a mano. Una imagen que tu mismo ajustas se
-- recuerda mejor que la que te dieron hecha.
create or replace function actualizar_estacion(
  p_estacion_id uuid,
  p_lugar       text default null,
  p_concepto    text default null,
  p_imagen      text default null,
  p_explicacion text default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_palacio uuid;
begin
  update palacio_estaciones
  set lugar       = coalesce(nullif(btrim(p_lugar), ''), lugar),
      concepto    = coalesce(nullif(btrim(p_concepto), ''), concepto),
      imagen      = coalesce(nullif(btrim(p_imagen), ''), imagen),
      explicacion = coalesce(nullif(btrim(p_explicacion), ''), explicacion)
  where id = p_estacion_id
  returning palacio_id into v_palacio;

  if v_palacio is null then
    return jsonb_build_object('ok', false, 'error', 'No existe esa estacion.');
  end if;
  update palacios set actualizado_en = now() where id = v_palacio;
  return jsonb_build_object('ok', true, 'mensaje', 'Estacion actualizada.');
end $$;


create or replace function eliminar_palacio(p_palacio_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_titulo text;
begin
  delete from palacios where id = p_palacio_id returning titulo into v_titulo;
  if v_titulo is null then
    return jsonb_build_object('ok', false, 'error', 'No existe ese palacio.');
  end if;
  return jsonb_build_object('ok', true,
    'mensaje', format('Palacio "%s" eliminado, con sus tarjetas.', v_titulo));
end $$;


-- =============================================================
-- 4. REPETICION ESPACIADA (FSRS)
-- =============================================================
-- FSRS modela cada tarjeta con dos numeros:
--   estabilidad  S: dias que tarda la probabilidad de recordarla en
--                   bajar al 90 %.
--   dificultad   D: de 1 (facil) a 10 (dificil).
-- Tras cada repaso se recalculan segun la calificacion (1 otra vez,
-- 2 dificil, 3 bien, 4 facil) y de cuanto se habia olvidado ya. La
-- tarjeta vuelve cuando la probabilidad de recordarla cae al 90 %:
-- justo antes de olvidarla, que es cuando repasar rinde mas.

-- Parametros por omision de FSRS-4.5. Con suficientes repasos propios
-- se podrian ajustar; estos son el punto de partida estandar.
create or replace function fsrs_pesos() returns float8[]
language sql immutable parallel safe as $$
  select array[0.4872, 1.4003, 3.7145, 13.8206,     -- S inicial por calificacion
               5.1618, 1.2298, 0.8975, 0.031,       -- dificultad
               1.6474, 0.1367, 1.0461,              -- S tras acertar
               2.1072, 0.0793, 0.3246, 1.587,       -- S tras olvidar
               0.2272, 2.8755]::float8[];           -- castigo "dificil", premio "facil"
$$;

-- Probabilidad de recordar una tarjeta de estabilidad S a los t dias.
create or replace function retencion(p_estabilidad real, p_dias float8)
returns float8
language sql immutable parallel safe as $$
  select case when p_estabilidad is null or p_estabilidad <= 0 or p_dias is null then null
              else power(1 + (19.0 / 81.0) * greatest(p_dias, 0) / p_estabilidad, -0.5) end;
$$;


create or replace function repasar_tarjeta(
  p_tarjeta_id   uuid,
  p_calificacion int,
  p_duracion_ms  int default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  w       float8[] := fsrs_pesos();
  t       tarjetas;
  g       int := p_calificacion;
  v_dias  float8;
  r       float8;
  s_nueva float8;
  d_nueva float8;
  v_dias_intervalo float8;
  v_due   timestamptz;
  v_state smallint;
begin
  if g is null or g not between 1 and 4 then
    return jsonb_build_object('ok', false, 'error',
      'La calificacion va de 1 a 4: 1 otra vez, 2 dificil, 3 bien, 4 facil.');
  end if;

  select * into t from tarjetas where id = p_tarjeta_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa tarjeta.');
  end if;

  if t.stability is null or t.reps = 0 then
    -- Primer repaso: valores iniciales segun que tan bien salio.
    s_nueva := w[g];
    d_nueva := least(10, greatest(1, w[5] - (g - 3) * w[6]));
  else
    v_dias := greatest(extract(epoch from (now() - coalesce(t.ultimo_repaso, t.creado_en)))
                       / 86400.0, 0);
    r := retencion(t.stability, v_dias);
    d_nueva := least(10, greatest(1,
                 w[8] * w[5] + (1 - w[8]) * (t.difficulty - w[7] * (g - 3))));
    if g = 1 then
      -- La olvido: la estabilidad cae, y nunca queda por encima de la anterior.
      s_nueva := least(t.stability,
                       w[12] * power(t.difficulty, -w[13])
                             * (power(t.stability + 1, w[14]) - 1)
                             * exp(w[15] * (1 - r)));
    else
      -- La recordo: crece mas cuanto mas facil es la tarjeta y cuanto
      -- mas cerca estaba de olvidarse.
      s_nueva := t.stability * (1 + exp(w[9]) * (11 - t.difficulty)
                                  * power(t.stability, -w[10])
                                  * (exp(w[11] * (1 - r)) - 1)
                                  * case g when 2 then w[16] when 4 then w[17] else 1 end);
    end if;
  end if;
  s_nueva := greatest(s_nueva, 0.05);

  if g = 1 then
    v_dias_intervalo := 10.0 / 1440;                    -- vuelve en 10 minutos
    v_state := case when t.state in (2, 3) then 3 else 1 end;
  else
    v_dias_intervalo := greatest(1, round(s_nueva));    -- dias hasta caer al 90 %
    v_state := 2;
  end if;
  v_due := now() + make_interval(secs => v_dias_intervalo * 86400);

  insert into repasos (tarjeta_id, calificacion, duracion_ms,
                       stability_previo, difficulty_previo, intervalo_dias)
  values (t.id, g, p_duracion_ms, t.stability, t.difficulty, v_dias_intervalo);

  update tarjetas
  set stability = s_nueva, difficulty = d_nueva, due = v_due, state = v_state,
      reps = reps + 1,
      lapses = lapses + (g = 1 and t.state in (2, 3))::int,
      ultimo_repaso = now()
  where id = t.id;

  return jsonb_build_object('ok', true, 'proximo', v_due,
    'intervalo_dias', round(v_dias_intervalo::numeric, 2),
    'estabilidad', round(s_nueva::numeric, 2), 'dificultad', round(d_nueva::numeric, 2),
    'mensaje', case when g = 1 then 'Vuelve en 10 minutos.'
                    else format('Vuelve en %s día%s.', v_dias_intervalo::int,
                                case when v_dias_intervalo::int = 1 then '' else 's' end) end);
end $$;


create or replace function crear_tarjeta(
  p_frente  text,
  p_reverso text,
  p_materia text default null,
  p_tema    text default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_materia uuid := resolver_materia(p_materia);
  v_tema    uuid;
  v_id      uuid;
begin
  if coalesce(btrim(p_frente), '') = '' or coalesce(btrim(p_reverso), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'La tarjeta necesita pregunta y respuesta.');
  end if;
  if p_materia is not null and btrim(p_materia) <> '' and v_materia is null then
    return jsonb_build_object('ok', false, 'error',
      format('No reconozco la materia "%s". %s', p_materia, materias_disponibles()));
  end if;
  if coalesce(btrim(p_tema), '') <> '' then
    select t.id, t.materia_id into v_tema, v_materia
    from temas t
    where (v_materia is null or t.materia_id = v_materia)
      and similarity(unaccent(lower(t.nombre)), unaccent(lower(p_tema))) > 0.4
    order by similarity(unaccent(lower(t.nombre)), unaccent(lower(p_tema))) desc
    limit 1;
  end if;

  insert into tarjetas (tema_id, materia_id, frente, reverso, origen)
  values (v_tema, v_materia, btrim(p_frente), btrim(p_reverso), 'manual')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'mensaje', 'Tarjeta creada.');
end $$;


-- =============================================================
-- 5. SESIONES DE ESTUDIO EN VIVO (el cronometro del panel)
-- =============================================================

-- Una sesion guiada (25_sesion_guiada.sql) recorre varias materias: en vez
-- de una tarea o un tema lleva sus pasos, y se cierra con una frase.
alter table sesiones_estudio add column if not exists guia jsonb;
alter table sesiones_estudio add column if not exists frase text;
alter table sesiones_estudio drop constraint if exists sesion_tiene_objetivo;
alter table sesiones_estudio add constraint sesion_tiene_objetivo
  check (tarea_id is not null or tema_id is not null or guia is not null);
comment on column sesiones_estudio.guia is 'Los pasos de una sesion guiada, con lo que toca en cada uno y cuando se hizo.';
comment on column sesiones_estudio.frase is 'Con que se quedo el estudiante al cerrar la sesion, en sus palabras.';

-- Empezar ahora una sesion ya agendada.
create or replace function iniciar_sesion(p_sesion_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_s sesiones_estudio;
begin
  select * into v_s from sesiones_estudio where id = p_sesion_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa sesion de estudio.');
  end if;
  if v_s.estado in ('completada', 'omitida') then
    return jsonb_build_object('ok', false, 'error', format('Esa sesion ya estaba %s.', v_s.estado));
  end if;
  -- Solo una sesion corriendo a la vez.
  if exists (select 1 from sesiones_estudio where estado = 'en_progreso' and id <> p_sesion_id) then
    return jsonb_build_object('ok', false, 'error',
      'Ya hay otra sesion en curso. Terminala antes de empezar esta.');
  end if;
  update sesiones_estudio
  set estado = 'en_progreso', inicio_real = coalesce(inicio_real, now())
  where id = p_sesion_id;
  return jsonb_build_object('ok', true, 'id', p_sesion_id, 'mensaje', 'Sesion iniciada.');
end $$;


-- Sentarse a estudiar algo sin haberlo planeado.
create or replace function iniciar_estudio(
  p_tarea_id uuid default null,
  p_tema_id  uuid default null,
  p_minutos  int default 50
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_id uuid; v_materia uuid;
begin
  if p_tarea_id is null and p_tema_id is null then
    return jsonb_build_object('ok', false, 'error', 'Indica que vas a estudiar: una tarea o un tema.');
  end if;
  if coalesce(p_minutos, 0) not between 5 and 480 then
    return jsonb_build_object('ok', false, 'error', 'La duracion debe estar entre 5 y 480 minutos.');
  end if;
  if exists (select 1 from sesiones_estudio where estado = 'en_progreso') then
    return jsonb_build_object('ok', false, 'error',
      'Ya hay una sesion en curso. Terminala antes de empezar otra.');
  end if;

  select coalesce((select materia_id from tareas where id = p_tarea_id),
                  (select materia_id from temas where id = p_tema_id)) into v_materia;

  insert into sesiones_estudio (materia_id, tarea_id, tema_id, inicio_programado,
                                fin_programado, inicio_real, estado, motivo)
  values (v_materia, p_tarea_id, p_tema_id, now(),
          now() + make_interval(mins => p_minutos), now(), 'en_progreso',
          'Iniciada desde el panel')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'mensaje', 'Sesion iniciada.');
exception
  when foreign_key_violation then
    return jsonb_build_object('ok', false, 'error', 'Esa tarea o ese tema no existe.');
end $$;


-- Terminar la sesion en curso con el tiempo REAL. El trigger
-- trg_sesion_completada suma ese tiempo a la tarea y marca el tema.
create or replace function terminar_sesion(p_sesion_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_s sesiones_estudio; v_min int;
begin
  select * into v_s from sesiones_estudio where id = p_sesion_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa sesion de estudio.');
  end if;
  if v_s.estado <> 'en_progreso' then
    return jsonb_build_object('ok', false, 'error', 'Esa sesion no esta en curso.');
  end if;
  if v_s.guia is not null then return terminar_guiada(p_sesion_id); end if;
  v_min := greatest(1, round(extract(epoch from now() - coalesce(v_s.inicio_real, now())) / 60));
  update sesiones_estudio
  set estado = 'completada',
      inicio_real = coalesce(inicio_real, now() - make_interval(mins => v_min)),
      fin_real = greatest(now(), coalesce(inicio_real, now()) + interval '1 minute')
  where id = p_sesion_id;
  return jsonb_build_object('ok', true, 'minutos', v_min,
    'mensaje', format('Sesion terminada: %s min.', v_min));
end $$;


-- =============================================================
-- 6. VISTAS
-- =============================================================

create or replace view v_palacios as
select
  p.id,
  p.titulo,
  p.hilo,
  p.origen,
  p.modelo,
  p.creado_en,
  p.actualizado_en,
  m.codigo,
  m.nombre                as materia,
  m.color,
  p.materia_id,
  p.sesion_clase_id,
  sc.fecha                as fecha_clase,
  sc.corte,
  p.recorrido_id,
  r.nombre                as recorrido,
  (select count(*) from palacio_estaciones e where e.palacio_id = p.id) as estaciones,
  (select count(*) from tarjetas t
     join palacio_estaciones e on e.id = t.estacion_id
    where e.palacio_id = p.id)                                          as tarjetas,
  (select count(*) from tarjetas t
     join palacio_estaciones e on e.id = t.estacion_id
    where e.palacio_id = p.id and t.reps > 0)                           as tarjetas_vistas
from palacios p
join materias m             on m.id = p.materia_id
left join sesiones_clase sc on sc.id = p.sesion_clase_id
left join recorridos r      on r.id = p.recorrido_id;


-- Tarjetas con todo lo que hace falta para mostrarlas: de donde
-- salieron y la probabilidad de recordarlas AHORA.
create or replace view v_tarjetas as
select
  t.id,
  t.frente,
  t.reverso,
  t.state,
  case t.state when 0 then 'nueva' when 1 then 'aprendiendo'
               when 2 then 'repaso' else 'reaprendiendo' end as estado,
  t.due,
  (t.due <= now() and not t.suspendida)                      as pendiente,
  t.reps,
  t.lapses,
  t.stability,
  t.difficulty,
  t.ultimo_repaso,
  round(retencion(t.stability,
          extract(epoch from now() - t.ultimo_repaso) / 86400.0)::numeric, 3) as retencion,
  t.suspendida,
  t.origen,
  t.creado_en,
  m.codigo,
  m.nombre     as materia,
  m.color,
  t.materia_id,
  te.nombre    as tema,
  t.tema_id,
  e.lugar,
  e.concepto,
  e.imagen,
  e.explicacion,
  e.palacio_id,
  t.estacion_id,
  t.sesion_clase_id
from tarjetas t
left join materias m           on m.id = t.materia_id
left join temas te             on te.id = t.tema_id
left join palacio_estaciones e on e.id = t.estacion_id;


-- La cola de hoy: primero lo que toca repasar, despues tarjetas nuevas
-- hasta el cupo diario (preferencia tarjetas_nuevas_dia). Sin cupo,
-- generar los palacios de un semestre dejaria 400 tarjetas "para hoy".
-- Estudiar un palacio concreto se salta el cupo: lo pediste tu.
create or replace function tarjetas_para_repasar(
  p_materia_id uuid default null,
  p_palacio_id uuid default null,
  p_limite     int  default 30
) returns setof v_tarjetas
language sql stable
set search_path = public
as $$
  with cupo as (
    select case when p_palacio_id is not null then 1000
                else greatest(pref('tarjetas_nuevas_dia', '15')::int - (
                       select count(distinct r.tarjeta_id) from repasos r
                       where r.stability_previo is null
                         and (r.revisado_en at time zone tz_local())::date
                             = (now() at time zone tz_local())::date), 0) end as n
  ),
  repaso as (
    select v.*, 0 as grupo from v_tarjetas v
    where v.pendiente and v.state > 0
      and (p_materia_id is null or v.materia_id = p_materia_id)
      and (p_palacio_id is null or v.palacio_id = p_palacio_id)
    order by v.due
    limit p_limite
  ),
  nuevas as (
    select v.*, 1 as grupo from v_tarjetas v
    where v.pendiente and v.state = 0
      and (p_materia_id is null or v.materia_id = p_materia_id)
      and (p_palacio_id is null or v.palacio_id = p_palacio_id)
    order by v.creado_en, v.id
    limit (select n from cupo)
  ),
  cola as (
    select * from repaso union all select * from nuevas
  )
  select id, frente, reverso, state, estado, due, pendiente, reps, lapses, stability,
         difficulty, ultimo_repaso, retencion, suspendida, origen, creado_en, codigo,
         materia, color, materia_id, tema, tema_id, lugar, concepto, imagen, explicacion,
         palacio_id, estacion_id, sesion_clase_id
  from cola
  order by grupo, due, creado_en
  limit p_limite;
$$;


-- Cuanto hay por repasar hoy, con el cupo de nuevas ya aplicado.
create or replace function resumen_repaso(p_materia_id uuid default null)
returns jsonb
language sql stable
set search_path = public
as $$
  with hoy as (
    select count(*) as repasos,
           count(distinct tarjeta_id) filter (where stability_previo is null) as nuevas
    from repasos
    where (revisado_en at time zone tz_local())::date = (now() at time zone tz_local())::date
  ),
  t as (
    select count(*) as total,
           count(*) filter (where pendiente and state > 0) as por_repasar,
           count(*) filter (where pendiente and state = 0) as nuevas,
           count(*) filter (where reps > 0)                as vistas,
           avg(retencion) filter (where reps > 0)          as retencion
    from v_tarjetas
    where p_materia_id is null or materia_id = p_materia_id
  )
  select jsonb_build_object(
    'total', t.total,
    'vistas', t.vistas,
    'por_repasar', t.por_repasar,
    'nuevas_disponibles', t.nuevas,
    'nuevas_hoy', hoy.nuevas,
    'cupo_nuevas', pref('tarjetas_nuevas_dia', '15')::int,
    'pendientes', t.por_repasar
                  + least(t.nuevas, greatest(pref('tarjetas_nuevas_dia', '15')::int - hoy.nuevas, 0)),
    'repasos_hoy', hoy.repasos,
    'retencion', round(t.retencion::numeric, 3))
  from t, hoy;
$$;


-- Dominio de cada tema del semestre activo: que tanto de sus tarjetas
-- ya viste y que tan frescas estan. Es lo que pinta el panel.
create or replace view v_dominio_temas as
select
  te.id                       as tema_id,
  te.nombre                   as tema,
  te.descripcion,
  te.materia_id,
  m.codigo,
  te.ultimo_contacto,
  (select count(*) from sesion_temas st where st.tema_id = te.id)  as clases,
  (select min(sc.fecha) from sesion_temas st
     join sesiones_clase sc on sc.id = st.sesion_clase_id
    where st.tema_id = te.id)                                       as primera_clase,
  (select max(sc.fecha) from sesion_temas st
     join sesiones_clase sc on sc.id = st.sesion_clase_id
    where st.tema_id = te.id)                                       as ultima_clase,
  c.tarjetas,
  c.vistas,
  c.pendientes,
  round(c.retencion::numeric, 3)                                    as retencion,
  case when c.tarjetas = 0 then null
       else round(100.0 * c.vistas / c.tarjetas * coalesce(c.retencion, 0)) end as dominio
from temas te
join materias  m on m.id = te.materia_id
join semestres s on s.id = m.semestre_id and s.activo
cross join lateral (
  select count(*)                                              as tarjetas,
         count(*) filter (where t.reps > 0)                    as vistas,
         count(*) filter (where t.due <= now() and not t.suspendida and t.reps > 0) as pendientes,
         avg(retencion(t.stability, extract(epoch from now() - t.ultimo_repaso) / 86400.0))
           filter (where t.reps > 0)                           as retencion
  from tarjetas t where t.tema_id = te.id
) c;


-- Un curso por materia: todo lo que el panel muestra en su tarjeta.
create or replace view v_cursos as
select
  m.id                    as materia_id,
  m.codigo,
  m.nombre                as materia,
  m.profesor,
  m.creditos,
  coalesce(m.color, '#8a8a8a') as color,
  m.recorrido_id,
  (select count(*) from sesiones_clase sc where sc.materia_id = m.id)               as clases,
  (select count(*) from palacios p
    where p.materia_id = m.id and p.sesion_clase_id is not null)                   as clases_con_palacio,
  (select max(sc.fecha) from sesiones_clase sc where sc.materia_id = m.id)          as ultima_clase,
  (select count(*) from temas te where te.materia_id = m.id)                        as temas,
  (select count(*) from materiales mt where mt.materia_id = m.id)                   as materiales,
  (select count(*) from tareas t
    where t.materia_id = m.id and t.estado in ('pendiente', 'en_progreso'))         as tareas_abiertas,
  (select count(*) from tareas t
    where t.materia_id = m.id and t.estado = 'hecha')                               as tareas_hechas,
  px.titulo               as proxima_entrega,
  px.fecha_limite         as proxima_entrega_fecha,
  (select round(coalesce(sum(extract(epoch from
            coalesce(se.fin_real, se.fin_programado)
          - coalesce(se.inicio_real, se.inicio_programado))) / 3600.0, 0)::numeric, 1)
     from sesiones_estudio se
    where se.materia_id = m.id and se.estado = 'completada')                        as horas_estudiadas,
  tj.total                as tarjetas,
  tj.vistas               as tarjetas_vistas,
  tj.pendientes           as tarjetas_por_repasar,
  case when tj.total = 0 then null
       else round(100.0 * tj.vistas / tj.total * coalesce(tj.retencion, 0)) end      as dominio
from materias m
join semestres s on s.id = m.semestre_id and s.activo
left join lateral (
  select t.titulo, t.fecha_limite from tareas t
  where t.materia_id = m.id and t.estado in ('pendiente', 'en_progreso')
    and t.fecha_limite > now()
  order by t.fecha_limite limit 1
) px on true
cross join lateral (
  select count(*) as total,
         count(*) filter (where t.reps > 0) as vistas,
         count(*) filter (where t.due <= now() and not t.suspendida and t.reps > 0) as pendientes,
         avg(retencion(t.stability, extract(epoch from now() - t.ultimo_repaso) / 86400.0))
           filter (where t.reps > 0) as retencion
  from tarjetas t where t.materia_id = m.id
) tj
order by m.codigo;


-- En plpgsql porque la tabla preguntas se crea despues (17_practica.sql).
create or replace function preguntas_por_dia() returns table (dia date, cuantas int)
language plpgsql stable
set search_path = public
as $$
begin
  return query select (p.respondida_en at time zone tz_local())::date, count(*)::int
  from preguntas p where p.respondida_en is not null group by 1;
end $$;
comment on function preguntas_por_dia is 'Preguntas de quiz respondidas cada dia.';


-- Actividad de estudio de las ultimas 12 semanas, dia por dia (los
-- dias sin nada tambien salen, con ceros): minutos de sesiones
-- completadas, tarjetas repasadas y preguntas de quiz respondidas.
create or replace view v_actividad_estudio as
with dias as (
  select g::date as dia
  from generate_series((now() at time zone tz_local())::date - 83,
                       (now() at time zone tz_local())::date, interval '1 day') g
),
ses as (
  -- Dos sesiones a la misma hora (una guiada y la del plan que se marco con
  -- ella) son un solo rato: se cuenta la union.
  select x.dia, round(sum(extract(epoch from upper(x.rato) - lower(x.rato)) / 60))::int as minutos
  from (select (y.fin at time zone tz_local())::date as dia, unnest(range_agg(tstzrange(y.ini, y.fin))) as rato
        from (select coalesce(inicio_real, inicio_programado) as ini, coalesce(fin_real, fin_programado) as fin
              from sesiones_estudio where estado = 'completada') y
        where y.fin > y.ini group by 1) x
  group by 1
),
rep as (
  select (revisado_en at time zone tz_local())::date as dia, count(*)::int as tarjetas
  from repasos group by 1
)
select d.dia,
       coalesce(s.minutos, 0)  as minutos_estudio,
       coalesce(r.tarjetas, 0) as tarjetas,
       coalesce(p.cuantas, 0)  as preguntas
from dias d
left join ses s on s.dia = d.dia
left join rep r on r.dia = d.dia
left join preguntas_por_dia() p on p.dia = d.dia
order by d.dia;


-- =============================================================
-- 7. TRIGGERS
-- =============================================================

-- Repasar una tarjeta cuenta como contacto con su tema: alimenta
-- v_temas_a_repasar igual que una sesion de estudio completada.
create or replace function fn_repaso_contacto() returns trigger
language plpgsql as $$
begin
  update temas te
  set ultimo_contacto = greatest(coalesce(te.ultimo_contacto, '-infinity'::timestamptz),
                                 new.revisado_en)
  from tarjetas t
  where t.id = new.tarjeta_id and te.id = t.tema_id;
  return null;
end $$;

create or replace trigger trg_repaso_contacto
  after insert on repasos
  for each row execute function fn_repaso_contacto();


-- Las estaciones de un palacio deben quedar numeradas 1..n sin
-- huecos: al borrar una, las siguientes se corren.
create or replace function fn_estacion_renumerar() returns trigger
language plpgsql as $$
begin
  -- Si se esta borrando el palacio entero no hay nada que renumerar.
  if exists (select 1 from palacios where id = old.palacio_id) then
    update palacio_estaciones set orden = orden - 1
    where palacio_id = old.palacio_id and orden > old.orden;
  end if;
  return null;
end $$;

create or replace trigger trg_estacion_renumerar
  after delete on palacio_estaciones
  for each row execute function fn_estacion_renumerar();


create or replace trigger trg_recorridos_actualizado
  before update on recorridos
  for each row execute function fn_set_actualizado_en();

-- Bitacora: quien creo, cambio o borro un palacio o un recorrido.
create or replace trigger trg_palacios_auditoria
  after insert or update or delete on palacios
  for each row execute function fn_auditoria();

create or replace trigger trg_recorridos_auditoria
  after insert or update or delete on recorridos
  for each row execute function fn_auditoria();
