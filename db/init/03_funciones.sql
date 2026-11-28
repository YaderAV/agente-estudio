-- =============================================================
-- FUNCIONES: la capa de herramientas del agente
-- =============================================================
-- El agente nunca escribe SQL: solo llama estas funciones.
-- Convencion: las funciones de escritura devuelven jsonb {ok, ...}.
-- Cuando fallan, "error" trae una frase que el LLM pueda leer y
-- corregir por su cuenta. Nunca un codigo de error opaco.
--
-- Las funciones cuya firma cambio entre versiones llevan un DROP
-- antes: CREATE OR REPLACE no puede cambiar el tipo de retorno y,
-- al agregar parametros, dejaria dos sobrecargas ambiguas.
-- =============================================================


-- Fechas que llegan como texto (del LLM, del YAML, de la API).
--   "2026-09-15"             -> ese dia a las 23:59 hora local (un
--                               deadline sin hora es el FIN del dia,
--                               no la medianoche UTC del dia anterior)
--   "2026-09-15T14:00"       -> hora local
--   "2026-09-15T14:00-05:00" -> tal cual
-- Si no se entiende, el error sale en prosa para que el modelo corrija.
create or replace function a_timestamp_local(p_texto text)
returns timestamptz
language plpgsql stable
set search_path = public
as $$
begin
  if p_texto is null or btrim(p_texto) = '' then
    return null;
  end if;
  if p_texto ~ '^\d{4}-\d{2}-\d{2}$' then
    return (p_texto || ' 23:59:00')::timestamp at time zone tz_local();
  end if;
  if p_texto ~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}'
     and p_texto !~ '([+-]\d{2}:?\d{2}|Z)$' then
    return (replace(p_texto, 'T', ' '))::timestamp at time zone tz_local();
  end if;
  return p_texto::timestamptz;
exception when others then
  raise exception 'No entendi la fecha "%". Usa YYYY-MM-DD o YYYY-MM-DDTHH:MM (hora de Bogota).',
    p_texto using errcode = '22007';
end $$;


-- Numeros que aparecen en un titulo, con los ordinales normalizados:
-- "Segundo Parcial" -> {2}, "Taller 3" -> {3}, "Parcial II" -> {2}.
-- La similitud de trigramas entre "Parcial 1" y "Parcial 2" es 0.67:
-- sin comparar esto, el segundo parcial se descartaba como duplicado
-- del primero.
create or replace function numeros_en(p_texto text)
returns text[]
language sql stable parallel safe
set search_path = public
as $$
  with t as (
    select regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
           regexp_replace(regexp_replace(regexp_replace(
             unaccent(lower(coalesce(p_texto, ''))),
             '\mprimer[oa]?\M', '1', 'g'),
             '\msegund[oa]\M',  '2', 'g'),
             '\mtercer[oa]?\M', '3', 'g'),
             '\mcuart[oa]\M',   '4', 'g'),
             '\mquint[oa]\M',   '5', 'g'),
             '\miii\M',         '3', 'g'),
             '\mii\M',          '2', 'g'),
             '\miv\M',          '4', 'g') as s
  )
  select coalesce(array_agg(m[1] order by m[1]), '{}')
  from t, regexp_matches(t.s, '(\d+)', 'g') as m;
$$;


-- =============================================================
-- 0. PREFERENCIAS
-- =============================================================

create or replace function pref(p_clave text, p_defecto text)
returns text
language sql stable
set search_path = public
as $$
  select coalesce((select valor from preferencias where clave = p_clave), p_defecto);
$$;


create or replace function preferencias_efectivas()
returns jsonb
language sql stable
set search_path = public
as $$
  select jsonb_build_object(
    'estudio_desde', pref('estudio_desde', '07:00'),
    'estudio_hasta', pref('estudio_hasta', '22:00'),
    'max_min_dia',   pref('max_min_dia',   '300')::int,
    'descanso_min',  pref('descanso_min',  '15')::int,
    'bloque_min',    pref('bloque_min',    '45')::int,
    'bloque_max',    pref('bloque_max',    '120')::int,
    'tarjetas_nuevas_dia', pref('tarjetas_nuevas_dia', '15')::int);
$$;


-- Valida antes de guardar: una preferencia mal escrita romperia el
-- planificador en el siguiente uso, lejos de donde se cometio el error.
create or replace function fijar_preferencia(p_clave text, p_valor text)
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_clave text := lower(btrim(coalesce(p_clave, '')));
  v_valor text := btrim(coalesce(p_valor, ''));
  v_n     int;
begin
  if v_clave in ('estudio_desde', 'estudio_hasta') then
    if v_valor !~ '^([01]?\d|2[0-3]):[0-5]\d$' then
      return jsonb_build_object('ok', false, 'error',
        format('%s debe ser una hora HH:MM en formato 24h. Recibi "%s".', v_clave, v_valor));
    end if;
    v_valor := lpad(v_valor, 5, '0');
    if (v_clave = 'estudio_desde' and v_valor::time >= pref('estudio_hasta', '22:00')::time)
       or (v_clave = 'estudio_hasta' and v_valor::time <= pref('estudio_desde', '07:00')::time) then
      return jsonb_build_object('ok', false, 'error',
        format('El dia de estudio quedaria vacio: va de %s a %s.',
          case when v_clave = 'estudio_desde' then v_valor else pref('estudio_desde', '07:00') end,
          case when v_clave = 'estudio_hasta' then v_valor else pref('estudio_hasta', '22:00') end));
    end if;

  elsif v_clave = 'tarjetas_nuevas_dia' then
    -- Cuantas tarjetas de repaso NUEVAS entran por dia (ver 08_estudio.sql).
    v_n := entero_seguro(v_valor);
    if v_n is null or v_n not between 0 and 200 then
      return jsonb_build_object('ok', false, 'error',
        format('tarjetas_nuevas_dia debe ser un numero entre 0 y 200. Recibi "%s".', v_valor));
    end if;
    v_valor := v_n::text;

  elsif v_clave in ('max_min_dia', 'descanso_min', 'bloque_min', 'bloque_max') then
    v_n := entero_seguro(v_valor);
    if v_n is null
       or (v_clave = 'max_min_dia'  and v_n not between 30 and 900)
       or (v_clave = 'descanso_min' and v_n not between 0  and 120)
       or (v_clave = 'bloque_min'   and v_n not between 15 and 240)
       or (v_clave = 'bloque_max'   and v_n not between 30 and 480) then
      return jsonb_build_object('ok', false, 'error',
        format('%s debe ser un numero de minutos razonable (max_min_dia 30-900, '
            || 'descanso_min 0-120, bloque_min 15-240, bloque_max 30-480). Recibi "%s".',
               v_clave, v_valor));
    end if;
    v_valor := v_n::text;

  else
    return jsonb_build_object('ok', false, 'error',
      format('No existe la preferencia "%s". Las que hay: estudio_desde, estudio_hasta, '
          || 'max_min_dia, descanso_min, bloque_min, bloque_max, tarjetas_nuevas_dia.', p_clave));
  end if;

  insert into preferencias (clave, valor) values (v_clave, v_valor)
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();

  return jsonb_build_object('ok', true,
    'mensaje', format('Listo: %s = %s.', v_clave, v_valor),
    'preferencias', preferencias_efectivas());
end $$;


-- =============================================================
-- 1. CONSULTAS DE AGENDA
-- =============================================================

-- Proxima ocurrencia de clase. Si p_materia_id es null, devuelve la
-- proxima clase de cualquier materia.
create or replace function proxima_clase(
  p_materia_id uuid default null,
  p_desde      timestamptz default now()
)
returns table (
  materia     text,
  codigo      text,
  inicio      timestamptz,
  fin         timestamptz,
  salon       text,
  modalidad   text,
  materia_id  uuid
)
language sql stable
set search_path = public
as $$
  with proximos as (
    select
      m.nombre,
      m.codigo,
      (d::date + b.hora_inicio) at time zone tz_local() as ini,
      (d::date + b.hora_fin)    at time zone tz_local() as fin,
      b.salon,
      b.modalidad,
      m.id
    from generate_series(
           (p_desde at time zone tz_local())::date,
           (p_desde at time zone tz_local())::date + 8,
           interval '1 day') d
    join bloques_horario b
      on b.dia_semana = extract(isodow from d)::int
    join materias  m on m.id = b.materia_id
    join semestres s on s.id = m.semestre_id
    where s.activo
      and d::date between s.fecha_inicio and s.fecha_fin
      and (p_materia_id is null or m.id = p_materia_id)
  )
  select nombre, codigo, ini, fin, salon, modalidad, id
  from proximos
  where ini > p_desde
  order by ini
  limit 1;
$$;


-- Huecos libres en un rango de fechas. Resta de la ventana diaria:
-- clases + eventos que bloquean + sesiones de estudio comprometidas.
-- La ventana sale de las preferencias (estudio_desde / estudio_hasta)
-- salvo que se pase explicita.
create or replace function huecos_libres(
  p_desde       date,
  p_hasta       date,
  p_min_minutos int  default 45,
  p_dia_inicio  time default null,
  p_dia_fin     time default null
)
returns table (
  fecha    date,
  inicio   timestamptz,
  fin      timestamptz,
  minutos  int
)
language sql stable
set search_path = public
as $$
  with cfg as (
    select coalesce(p_dia_inicio, pref('estudio_desde', '07:00')::time) as t_ini,
           coalesce(p_dia_fin,    pref('estudio_hasta', '22:00')::time) as t_fin
  ),
  dias as (
    select d::date as fecha
    from generate_series(p_desde, p_hasta, interval '1 day') d
  ),
  ventana as (
    select
      d.fecha,
      (d.fecha + c.t_ini) at time zone tz_local() as v_ini,
      (d.fecha + c.t_fin) at time zone tz_local() as v_fin
    from dias d cross join cfg c
  ),
  ocupado as (
    select
      d.fecha,
      (d.fecha + b.hora_inicio) at time zone tz_local() as ini,
      (d.fecha + b.hora_fin)    at time zone tz_local() as fin
    from dias d
    join bloques_horario b
      on b.dia_semana = extract(isodow from d.fecha)::int
    join materias  m on m.id = b.materia_id
    join semestres s on s.id = m.semestre_id
    where s.activo
      and d.fecha between s.fecha_inicio and s.fecha_fin

    union all

    select v.fecha, e.inicio, e.fin
    from ventana v
    join eventos e
      on e.bloquea_agenda
     and tstzrange(e.inicio, e.fin) && tstzrange(v.v_ini, v.v_fin)

    union all

    select v.fecha, se.inicio_programado, se.fin_programado
    from ventana v
    join sesiones_estudio se
      on se.estado in ('agendada','en_progreso')
     and tstzrange(se.inicio_programado, se.fin_programado) && tstzrange(v.v_ini, v.v_fin)
  ),
  -- Lo ocupado se agrega UNA vez por dia y se cruza con la ventana.
  -- Como subconsulta correlacionada se recalculaba entera (clases +
  -- eventos + sesiones) por cada dia del rango.
  ocupado_dia as (
    select o.fecha, range_agg(tstzrange(o.ini, o.fin)) as rangos
    from ocupado o
    where o.fin > o.ini
    group by o.fecha
  ),
  libre as (
    select
      v.fecha,
      unnest(
        tstzmultirange(tstzrange(v.v_ini, v.v_fin))
        - coalesce(od.rangos, '{}'::tstzmultirange)
      ) as hueco
    from ventana v
    left join ocupado_dia od on od.fecha = v.fecha
  )
  select
    fecha,
    lower(hueco),
    upper(hueco),
    (extract(epoch from (upper(hueco) - lower(hueco))) / 60)::int
  from libre
  where extract(epoch from (upper(hueco) - lower(hueco))) / 60 >= p_min_minutos
  order by 1, 2;
$$;


-- Lo que el agente consulta para "que tengo hoy". Devuelve el id de
-- cada evento, entrega y sesion: sin el no se podia mover un evento
-- ni marcar una sesion como hecha (solo se podian crear cosas).
drop function if exists agenda(date, date);

create function agenda(
  p_desde date default current_date,
  p_hasta date default null
) returns table (
  inicio    timestamptz,
  fin       timestamptz,
  tipo      text,
  titulo    text,
  detalle   text,
  id        uuid
)
language sql stable
set search_path = public
as $$
  with rango as (
    select p_desde as d1, coalesce(p_hasta, p_desde) as d2
  ),
  dias as (
    select g::date as fecha
    from rango, generate_series(d1, d2, interval '1 day') g
  )
  select
    (d.fecha + b.hora_inicio) at time zone tz_local(),
    (d.fecha + b.hora_fin)    at time zone tz_local(),
    'clase'::text,
    m.nombre,
    coalesce(b.salon, 'virtual') || ' / ' || b.modalidad,
    null::uuid
  from dias d
  join bloques_horario b on b.dia_semana = extract(isodow from d.fecha)::int
  join materias  m on m.id = b.materia_id
  join semestres s on s.id = m.semestre_id
  where s.activo and d.fecha between s.fecha_inicio and s.fecha_fin

  union all

  select e.inicio, e.fin, 'evento'::text, e.titulo,
         coalesce(e.ubicacion, e.tipo), e.id
  from eventos e
  cross join rango
  where (e.inicio at time zone tz_local())::date between rango.d1 and rango.d2

  union all

  select t.fecha_limite, t.fecha_limite, ('entrega ' || t.tipo)::text, t.titulo,
         coalesce(m.nombre, 'Personal'), t.id
  from tareas t
  left join materias m on m.id = t.materia_id
  cross join rango
  where t.estado in ('pendiente','en_progreso')
    and (t.fecha_limite at time zone tz_local())::date between rango.d1 and rango.d2

  union all

  select se.inicio_programado, se.fin_programado,
         ('estudio ' || se.estado)::text,
         coalesce(t.titulo, te.nombre, 'Sesion de estudio'),
         coalesce(se.motivo, ''), se.id
  from sesiones_estudio se
  left join tareas t  on t.id  = se.tarea_id
  left join temas  te on te.id = se.tema_id
  cross join rango
  where se.estado in ('propuesta','agendada','en_progreso')
    and (se.inicio_programado at time zone tz_local())::date
        between rango.d1 and rango.d2

  order by 1;
$$;


-- Busqueda hibrida en transcripciones de TODOS los semestres:
-- vectorial + texto completo, combinadas con Reciprocal Rank Fusion.
-- El texto completo rescata nombres propios, formulas y siglas que
-- el embedding suele diluir.
--
-- Cada pata busca SOLO ids y usa su indice (HNSW para los vectores,
-- GIN para el texto); el texto de los fragmentos se lee al final,
-- para las 8 filas que se devuelven. La version anterior metia los
-- 2.572 fragmentos completos (texto + vector + tsvector) en una CTE
-- materializada en cada llamada y ordenaba sobre eso: ningun indice
-- podia usarse y el costo crecia con cada clase ingerida.
--
-- Texto: los terminos se unen con OR (con AND, una pregunta en
-- lenguaje natural casi nunca casa con un solo fragmento), se quitan
-- los lexemas que aparecen en mas del 20 % del corpus y se ordena por
-- la suma de IDF de los terminos presentes (mv_lexemas); ts_rank_cd
-- solo desempata. Ordenar solo por ts_rank_cd premiaba al fragmento
-- que repite muchas veces UNA palabra de la consulta.
--
-- Vectores: sin filtros, el indice HNSW devuelve los 40 vecinos
-- directamente. Con filtro de materia o fechas, hnsw.iterative_scan
-- deja que el indice siga entregando candidatos hasta juntar 40 que
-- pasen el filtro (pgvector 0.8+).
create or replace function buscar_transcripciones(
  p_query      text,
  p_embedding  vector(384) default null,
  p_materia_id uuid default null,
  p_desde      date default null,
  p_hasta      date default null,
  p_limite     int  default 8
)
returns table (
  chunk_id     uuid,
  texto        text,
  materia      text,
  codigo       text,
  fecha        date,
  inicio_seg   int,
  score        real
)
language plpgsql stable
set search_path = public
set hnsw.ef_search = 100
set hnsw.iterative_scan = relaxed_order
as $$
#variable_conflict use_column
declare
  v_q      tsquery;
  v_term   tsquery[];     -- cada termino de la consulta, por separado
  v_idf    real[];        -- y su peso
begin
  -- Terminos de la consulta que existen en el corpus y no son comunes.
  select array_agg(quote_literal(x.lexema)::tsquery), array_agg(x.idf),
         string_agg(quote_literal(x.lexema), ' | ')::tsquery
    into v_term, v_idf, v_q
  from unnest(tsvector_to_array(to_tsvector('spanish', coalesce(p_query, '')))) as l(lexema)
  join mv_lexemas x on x.lexema = l.lexema
  where not x.comun;

  if v_q is null then      -- todo era comun (o el vocabulario esta sin refrescar)
    v_q := nullif(replace(plainto_tsquery('spanish', coalesce(p_query, ''))::text,
                          ' & ', ' | '), '')::tsquery;
    v_term := '{}';
    v_idf  := '{}';
  end if;

  if p_materia_id is null and p_desde is null and p_hasta is null then
    return query
    with vec as (
      select s.id, row_number() over () as rk
      from (select c.id
            from transcripcion_chunks c
            where p_embedding is not null
            order by c.embedding <=> p_embedding
            limit 40) s
    ),
    fts as (
      select s.id, row_number() over () as rk
      from (select c.id
            from transcripcion_chunks c
            where v_q is not null and c.tsv @@ v_q
            order by (select coalesce(sum(w.idf), 0)
                      from unnest(v_term, v_idf) as w(termino, idf)
                      where c.tsv @@ w.termino) desc,
                     ts_rank_cd(c.tsv, v_q) desc
            limit 40) s
    ),
    fusion as (
      select coalesce(v.id, f.id) as id,
             (coalesce(1.0 / (60 + v.rk), 0) + coalesce(1.0 / (60 + f.rk), 0))::real as puntaje
      from vec v
      full join fts f on f.id = v.id
      order by 2 desc
      limit p_limite
    )
    select c.id, c.texto, m.nombre, m.codigo, sc.fecha, c.inicio_seg, fu.puntaje
    from fusion fu
    join transcripcion_chunks c on c.id  = fu.id
    join transcripciones t      on t.id  = c.transcripcion_id
    join sesiones_clase  sc     on sc.id = t.sesion_clase_id
    join materias        m      on m.id  = sc.materia_id
    order by fu.puntaje desc;

  else
    return query
    with vec as (
      select s.id, row_number() over () as rk
      from (select c.id
            from transcripcion_chunks c
            join transcripciones t  on t.id  = c.transcripcion_id
            join sesiones_clase  sc on sc.id = t.sesion_clase_id
            where p_embedding is not null
              and (p_materia_id is null or sc.materia_id = p_materia_id)
              and (p_desde      is null or sc.fecha >= p_desde)
              and (p_hasta      is null or sc.fecha <= p_hasta)
            order by c.embedding <=> p_embedding
            limit 40) s
    ),
    fts as (
      select s.id, row_number() over () as rk
      from (select c.id
            from transcripcion_chunks c
            join transcripciones t  on t.id  = c.transcripcion_id
            join sesiones_clase  sc on sc.id = t.sesion_clase_id
            where v_q is not null and c.tsv @@ v_q
              and (p_materia_id is null or sc.materia_id = p_materia_id)
              and (p_desde      is null or sc.fecha >= p_desde)
              and (p_hasta      is null or sc.fecha <= p_hasta)
            order by (select coalesce(sum(w.idf), 0)
                      from unnest(v_term, v_idf) as w(termino, idf)
                      where c.tsv @@ w.termino) desc,
                     ts_rank_cd(c.tsv, v_q) desc
            limit 40) s
    ),
    fusion as (
      select coalesce(v.id, f.id) as id,
             (coalesce(1.0 / (60 + v.rk), 0) + coalesce(1.0 / (60 + f.rk), 0))::real as puntaje
      from vec v
      full join fts f on f.id = v.id
      order by 2 desc
      limit p_limite
    )
    select c.id, c.texto, m.nombre, m.codigo, sc.fecha, c.inicio_seg, fu.puntaje
    from fusion fu
    join transcripcion_chunks c on c.id  = fu.id
    join transcripciones t      on t.id  = c.transcripcion_id
    join sesiones_clase  sc     on sc.id = t.sesion_clase_id
    join materias        m      on m.id  = sc.materia_id
    order by fu.puntaje desc;
  end if;
end $$;


-- =============================================================
-- 2. MEMORIA DE CONVERSACION
-- =============================================================

-- Devuelve los ultimos N turnos en orden cronologico.
create or replace function historial(p_chat_id text, p_limite int default 12)
returns jsonb
language sql stable
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object('role', rol, 'content', contenido)
                            order by id), '[]'::jsonb)
  from (
    select id, rol, contenido
    from conversaciones
    where chat_id = p_chat_id
    order by id desc
    limit p_limite
  ) t;
$$;


-- Solo se persiste el turno humano y la respuesta final. Los bloques
-- de tool_call inflan el contexto sin aportar al historial.
create or replace function guardar_turno(p_chat_id text, p_usuario text, p_asistente text)
returns jsonb
language sql
set search_path = public
as $$
  insert into conversaciones (chat_id, rol, contenido)
  values (p_chat_id, 'user', to_jsonb(p_usuario)),
         (p_chat_id, 'assistant', to_jsonb(p_asistente));
  select jsonb_build_object('ok', true);
$$;


-- Bitacora de llamadas al LLM (la escriben el agente y la cli).
create or replace function registrar_uso_llm(
  p_servicio       text,
  p_proposito      text,
  p_proveedor      text,
  p_modelo         text,
  p_estado         int,
  p_tokens_entrada int  default null,
  p_tokens_salida  int  default null,
  p_duracion_ms    int  default null,
  p_error          text default null
) returns void
language sql
set search_path = public
as $$
  insert into uso_llm (servicio, proposito, proveedor, modelo, estado,
                       tokens_entrada, tokens_salida, duracion_ms, error)
  values (p_servicio, p_proposito, p_proveedor, p_modelo, p_estado::smallint,
          p_tokens_entrada, p_tokens_salida, p_duracion_ms, left(p_error, 500));
$$;


-- =============================================================
-- 3. RESOLUCION DE REFERENCIAS
-- =============================================================
-- El agente manda lo que dijo el usuario, no identificadores: "bases
-- de datos", "IST7111", "BD"; "el taller de redes"; "a1b2c3d4". Cada
-- resolver convierte eso en un id o explica en prosa por que no pudo.
-- Asi el modelo no tiene que listar primero para copiar un UUID de
-- 36 caracteres (los modelos chicos los copian mal), y cada accion
-- cuesta una llamada al LLM menos.

create or replace function resolver_materia(p_texto text)
returns uuid
language sql stable
set search_path = public
as $$
  select m.id
  from materias m
  join semestres s on s.id = m.semestre_id
  cross join lateral (
    -- Sigla del nombre sin conectores: "Bases de Datos" -> "bd".
    select string_agg(left(w, 1), '' order by n) as sigla
    from regexp_split_to_table(unaccent(lower(m.nombre)), '\s+') with ordinality as x(w, n)
    where w not in ('de','del','la','las','el','los','y','e','en','a','al','i','ii','iii')
  ) sg
  where s.activo and p_texto is not null and btrim(p_texto) <> ''
    and (upper(m.codigo) = upper(btrim(p_texto))
         -- los modelos a veces mandan "IST7191 Redes de Computacion"
         or upper(m.codigo) = upper(split_part(btrim(p_texto), ' ', 1))
         or m.nrc = btrim(p_texto)
         or upper(m.carpeta) = upper(btrim(p_texto))
         or sg.sigla = unaccent(lower(btrim(p_texto)))
         or similarity(unaccent(lower(m.nombre)), unaccent(lower(p_texto))) > 0.35
         or unaccent(lower(m.nombre)) like '%' || unaccent(lower(btrim(p_texto))) || '%')
  order by
    case
      when upper(m.codigo) = upper(btrim(p_texto))  then 0
      when upper(m.codigo) = upper(split_part(btrim(p_texto), ' ', 1)) then 0
      when m.nrc = btrim(p_texto)                   then 1
      when upper(m.nombre) = upper(btrim(p_texto))  then 2
      when upper(m.carpeta) = upper(btrim(p_texto)) then 3
      when sg.sigla = unaccent(lower(btrim(p_texto))) then 4
      else 5
    end,
    similarity(unaccent(lower(m.nombre)), unaccent(lower(p_texto))) desc
  limit 1;
$$;


create or replace function materias_disponibles()
returns text
language sql stable
set search_path = public
as $$
  select string_agg(m.codigo || ' = ' || m.nombre, ' | ' order by m.codigo)
  from materias m join semestres s on s.id = m.semestre_id
  where s.activo;
$$;


-- Tarea por id, prefijo de id (los 8 primeros caracteres que muestra
-- el agente) o por titulo aproximado. Si hay varias candidatas igual
-- de buenas NO adivina: devuelve la lista para que el usuario elija.
create or replace function resolver_tarea(
  p_ref              text,
  p_incluir_cerradas boolean default false
) returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_ref   text := btrim(coalesce(p_ref, ''));
  v_norm  text;
  v_n     int;
  v_id    uuid;
  r       record;
  v_top   record;
  v_seg   real := 0;
  v_lista text := '';
begin
  if v_ref = '' then
    return jsonb_build_object('ok', false, 'error', 'Indica la tarea por su titulo o su id.');
  end if;

  if v_ref ~* '^[0-9a-f]{8}[0-9a-f-]{0,28}$' then
    select count(*), min(t.id::text) into v_n, v_ref
    from tareas t where t.id::text like lower(v_ref) || '%';
    if v_n = 1 then
      return (select jsonb_build_object('ok', true, 'id', t.id, 'titulo', t.titulo)
              from tareas t where t.id = v_ref::uuid);
    end if;
    return jsonb_build_object('ok', false, 'error',
      format('No hay una tarea con el id "%s". Usa listar_pendientes para ver los ids.', p_ref));
  end if;

  v_norm := unaccent(lower(v_ref));
  v_n := 0;
  for r in
    select t.id, t.titulo, m.codigo, t.fecha_limite, t.estado,
           (unaccent(lower(t.titulo)) = v_norm) as exacta,
           (unaccent(lower(t.titulo)) like '%' || v_norm || '%') as contiene,
           greatest(
             similarity(v_norm, unaccent(lower(t.titulo))),
             word_similarity(v_norm, unaccent(lower(t.titulo || ' ' || coalesce(m.nombre, ''))))
           )::real as sim
    from tareas t
    left join materias m on m.id = t.materia_id
    where (p_incluir_cerradas or t.estado in ('pendiente','en_progreso'))
      and (unaccent(lower(t.titulo)) like '%' || v_norm || '%'
           or similarity(v_norm, unaccent(lower(t.titulo))) > 0.4
           or word_similarity(v_norm, unaccent(lower(t.titulo || ' ' || coalesce(m.nombre, '')))) > 0.6)
    order by 6 desc, 7 desc, 8 desc, t.fecha_limite nulls last
    limit 6
  loop
    v_n := v_n + 1;
    if v_n = 1 then
      v_top := r;
    elsif v_n = 2 then
      v_seg := r.sim;
      -- Una sola coincidencia exacta, o una que contiene la frase
      -- cuando la segunda ya no la contiene, no es ambigua.
      if v_top.exacta and not r.exacta then v_seg := -1; end if;
      if v_top.contiene and not r.contiene then v_seg := -1; end if;
    end if;
    v_lista := v_lista || format(E'\n- [%s] %s%s%s', left(r.id::text, 8), r.titulo,
      coalesce(' (' || r.codigo || ')', ''),
      coalesce(', vence ' || to_char(r.fecha_limite at time zone tz_local(), 'DD/MM'), ''));
  end loop;

  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error',
      format('No encontre una tarea %sparecida a "%s". Usa listar_pendientes para ver las que hay.',
             case when p_incluir_cerradas then '' else 'abierta ' end, p_ref));
  end if;

  if v_n = 1 or v_seg < 0 or v_top.sim - v_seg > 0.25 then
    return jsonb_build_object('ok', true, 'id', v_top.id, 'titulo', v_top.titulo);
  end if;

  return jsonb_build_object('ok', false, 'error',
    format('"%s" coincide con varias tareas. Preguntale al usuario cual es y usa su id:%s',
           p_ref, v_lista));
end $$;


-- Evento por id / prefijo o por titulo, entre los que no han pasado
-- hace mas de un dia.
create or replace function resolver_evento(p_ref text)
returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_ref   text := btrim(coalesce(p_ref, ''));
  v_norm  text;
  v_n     int := 0;
  r       record;
  v_top   record;
  v_lista text := '';
begin
  if v_ref = '' then
    return jsonb_build_object('ok', false, 'error', 'Indica el evento por su titulo o su id.');
  end if;

  if v_ref ~* '^[0-9a-f]{8}[0-9a-f-]{0,28}$' then
    select count(*), min(e.id::text) into v_n, v_ref
    from eventos e where e.id::text like lower(v_ref) || '%';
    if v_n = 1 then
      return (select jsonb_build_object('ok', true, 'id', e.id, 'titulo', e.titulo)
              from eventos e where e.id = v_ref::uuid);
    end if;
    return jsonb_build_object('ok', false, 'error',
      format('No hay un evento con el id "%s". Usa agenda para ver los ids.', p_ref));
  end if;

  v_norm := unaccent(lower(v_ref));
  for r in
    select e.id, e.titulo, e.inicio
    from eventos e
    where e.fin > now() - interval '1 day'
      and (unaccent(lower(e.titulo)) like '%' || v_norm || '%'
           or similarity(v_norm, unaccent(lower(e.titulo))) > 0.4)
    order by (unaccent(lower(e.titulo)) = v_norm) desc,
             similarity(v_norm, unaccent(lower(e.titulo))) desc, e.inicio
    limit 6
  loop
    v_n := v_n + 1;
    if v_n = 1 then v_top := r; end if;
    v_lista := v_lista || format(E'\n- [%s] %s, %s', left(r.id::text, 8), r.titulo,
      to_char(r.inicio at time zone tz_local(), 'DD/MM HH24:MI'));
  end loop;

  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error',
      format('No encontre un evento proximo parecido a "%s". Usa agenda para verlos.', p_ref));
  end if;
  if v_n = 1 then
    return jsonb_build_object('ok', true, 'id', v_top.id, 'titulo', v_top.titulo);
  end if;
  return jsonb_build_object('ok', false, 'error',
    format('"%s" coincide con varios eventos. Preguntale al usuario cual es y usa su id:%s',
           p_ref, v_lista));
end $$;


-- Tema del semestre activo por id / prefijo o por nombre aproximado.
create or replace function resolver_tema(p_ref text)
returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_ref  text := btrim(coalesce(p_ref, ''));
  v_norm text;
  v_n    int;
  v_top  record;
begin
  if v_ref = '' then
    return jsonb_build_object('ok', false, 'error', 'Indica el tema por su nombre o su id.');
  end if;

  if v_ref ~* '^[0-9a-f]{8}[0-9a-f-]{0,28}$' then
    select count(*), min(te.id::text) into v_n, v_ref
    from temas te where te.id::text like lower(v_ref) || '%';
    if v_n = 1 then
      return (select jsonb_build_object('ok', true, 'id', te.id, 'titulo', te.nombre)
              from temas te where te.id = v_ref::uuid);
    end if;
    return jsonb_build_object('ok', false, 'error',
      format('No hay un tema con el id "%s". Usa temas_a_repasar para ver los ids.', p_ref));
  end if;

  v_norm := unaccent(lower(v_ref));
  select te.id, te.nombre into v_top
  from temas te
  join materias  m on m.id = te.materia_id
  join semestres s on s.id = m.semestre_id
  where s.activo
    and (unaccent(lower(te.nombre)) like '%' || v_norm || '%'
         or similarity(v_norm, unaccent(lower(te.nombre))) > 0.35)
  order by similarity(v_norm, unaccent(lower(te.nombre))) desc
  limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'error',
      format('No encontre un tema parecido a "%s". Usa temas_a_repasar para ver los que hay.', p_ref));
  end if;
  return jsonb_build_object('ok', true, 'id', v_top.id, 'titulo', v_top.nombre);
end $$;


-- Sesion de estudio por id / prefijo (los muestra agenda).
create or replace function resolver_sesion(p_ref text)
returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_ref text := btrim(coalesce(p_ref, ''));
  v_n   int;
begin
  if v_ref !~* '^[0-9a-f]{8}[0-9a-f-]{0,28}$' then
    return jsonb_build_object('ok', false, 'error',
      'Indica la sesion por su id (los muestra agenda, entre corchetes).');
  end if;
  select count(*), min(se.id::text) into v_n, v_ref
  from sesiones_estudio se where se.id::text like lower(v_ref) || '%';
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error',
      format('No hay una sesion de estudio con el id "%s". Usa agenda para ver los ids.', p_ref));
  end if;
  return jsonb_build_object('ok', true, 'id', v_ref::uuid);
end $$;


-- =============================================================
-- 4. TAREAS
-- =============================================================

create or replace function crear_tarea(
  p_titulo          text,
  p_materia         text        default null,
  p_tipo            text        default 'pendiente',
  p_fecha_limite    timestamptz default null,
  p_esfuerzo_est_min int        default null,
  p_prioridad       int         default 3,
  p_peso_nota       numeric     default null,
  p_descripcion     text        default null,
  p_origen          text        default 'manual',
  p_parent_id       uuid        default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_materia_id uuid;
  v_nombre     text;
  v_id         uuid;
begin
  if p_titulo is null or btrim(p_titulo) = '' then
    return jsonb_build_object('ok', false, 'error', 'El titulo no puede ir vacio.');
  end if;

  if p_materia is not null and btrim(p_materia) <> '' then
    v_materia_id := resolver_materia(p_materia);
    if v_materia_id is null then
      return jsonb_build_object('ok', false, 'error',
        format('No encontre la materia "%s". Las del semestre activo son: %s',
               p_materia, materias_disponibles()));
    end if;
    select nombre into v_nombre from materias where id = v_materia_id;
  end if;

  if p_parent_id is not null and not exists (select 1 from tareas where id = p_parent_id) then
    return jsonb_build_object('ok', false, 'error', 'La tarea padre no existe.');
  end if;

  if p_fecha_limite is not null and p_fecha_limite < now() - interval '1 day'
     and p_origen <> 'importado' then
    return jsonb_build_object('ok', false, 'error',
      format('La fecha limite %s ya paso. Confirma la fecha correcta.',
             to_char(p_fecha_limite at time zone tz_local(), 'DD/MM/YYYY HH24:MI')));
  end if;

  -- Idempotencia blanda: misma materia, mismo titulo, mismo padre.
  select id into v_id from tareas
  where estado in ('pendiente','en_progreso','hecha')
    and lower(btrim(titulo)) = lower(btrim(p_titulo))
    and materia_id is not distinct from v_materia_id
    and parent_id  is not distinct from p_parent_id
  limit 1;

  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'duplicado', true,
      'mensaje', 'Esa tarea ya existia, no cree una nueva.');
  end if;

  insert into tareas (materia_id, parent_id, titulo, descripcion, tipo, fecha_limite,
                      esfuerzo_est_min, prioridad, peso_nota, origen)
  values (v_materia_id, p_parent_id, btrim(p_titulo), p_descripcion, p_tipo, p_fecha_limite,
          p_esfuerzo_est_min, p_prioridad::smallint, p_peso_nota, p_origen)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', format('Cree "%s"%s%s.', btrim(p_titulo),
      coalesce(' para ' || v_nombre, ''),
      coalesce(', entrega ' || to_char(p_fecha_limite at time zone tz_local(),
                                       'DD/MM HH24:MI'), '')));
exception
  when check_violation or numeric_value_out_of_range then
    return jsonb_build_object('ok', false, 'error',
      format('Valor invalido. tipo debe ser uno de: parcial, quiz, taller, proyecto, '
          || 'lectura, entrega, exposicion, pendiente, personal. prioridad va de 1 a 5, '
          || 'el esfuerzo debe ser mayor que 0 y peso_nota va de 0 a 100. '
          || 'Recibi tipo="%s", prioridad=%s, esfuerzo=%s, peso_nota=%s.',
             p_tipo, p_prioridad, p_esfuerzo_est_min, p_peso_nota));
end $$;


-- Marcar como hecha. El resto (completada_en, sesiones futuras,
-- cerrar el proyecto padre) lo hacen los triggers de 06_triggers.sql.
create or replace function completar_tarea(
  p_tarea_id uuid,
  p_esfuerzo_real_min int default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_titulo text; v_est int; v_estado text;
begin
  select titulo, esfuerzo_est_min, estado into v_titulo, v_est, v_estado
  from tareas where id = p_tarea_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa tarea.');
  end if;
  if v_estado = 'hecha' then
    return jsonb_build_object('ok', true, 'mensaje', format('"%s" ya estaba hecha.', v_titulo));
  end if;

  update tareas
  set estado = 'hecha',
      esfuerzo_real_min = coalesce(p_esfuerzo_real_min, esfuerzo_real_min)
  where id = p_tarea_id;

  return jsonb_build_object('ok', true,
    'mensaje', format('Listo: "%s".%s', v_titulo,
      case when p_esfuerzo_real_min is not null and v_est is not null
        then format(' Estimaste %s min y tardaste %s.', v_est, p_esfuerzo_real_min)
        else '' end));
end $$;


-- Cambiar una tarea que ya existe: mover la entrega, subir la
-- prioridad, cancelarla, reabrirla. Solo toca lo que se pasa; lo que
-- llega en NULL se deja como estaba.
create or replace function actualizar_tarea(
  p_tarea_id         uuid,
  p_titulo           text        default null,
  p_fecha_limite     timestamptz default null,
  p_prioridad        int         default null,
  p_esfuerzo_est_min int         default null,
  p_peso_nota        numeric     default null,
  p_estado           text        default null,
  p_descripcion      text        default null,
  p_tipo             text        default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_antes tareas;
  v_ahora tareas;
  v_cambios text[] := '{}';
begin
  select * into v_antes from tareas where id = p_tarea_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa tarea.');
  end if;

  update tareas
  set titulo           = coalesce(nullif(btrim(p_titulo), ''), titulo),
      fecha_limite     = coalesce(p_fecha_limite, fecha_limite),
      prioridad        = coalesce(p_prioridad::smallint, prioridad),
      esfuerzo_est_min = coalesce(p_esfuerzo_est_min, esfuerzo_est_min),
      peso_nota        = coalesce(p_peso_nota, peso_nota),
      estado           = coalesce(p_estado, estado),
      descripcion      = coalesce(p_descripcion, descripcion),
      tipo             = coalesce(p_tipo, tipo)
  where id = p_tarea_id
  returning * into v_ahora;

  if v_ahora.titulo is distinct from v_antes.titulo then
    v_cambios := v_cambios || format('titulo "%s"', v_ahora.titulo);
  end if;
  if v_ahora.fecha_limite is distinct from v_antes.fecha_limite then
    v_cambios := v_cambios || format('entrega %s',
      to_char(v_ahora.fecha_limite at time zone tz_local(), 'DD/MM HH24:MI'));
  end if;
  if v_ahora.prioridad is distinct from v_antes.prioridad then
    v_cambios := v_cambios || format('prioridad %s', v_ahora.prioridad);
  end if;
  if v_ahora.esfuerzo_est_min is distinct from v_antes.esfuerzo_est_min then
    v_cambios := v_cambios || format('esfuerzo %s min', v_ahora.esfuerzo_est_min);
  end if;
  if v_ahora.peso_nota is distinct from v_antes.peso_nota then
    v_cambios := v_cambios || format('peso %s%%', v_ahora.peso_nota);
  end if;
  if v_ahora.estado is distinct from v_antes.estado then
    v_cambios := v_cambios || format('estado %s', v_ahora.estado);
  end if;
  if v_ahora.tipo is distinct from v_antes.tipo then
    v_cambios := v_cambios || format('tipo %s', v_ahora.tipo);
  end if;
  if v_ahora.descripcion is distinct from v_antes.descripcion then
    v_cambios := v_cambios || 'descripcion'::text;
  end if;

  if array_length(v_cambios, 1) is null then
    return jsonb_build_object('ok', true, 'id', p_tarea_id,
      'mensaje', format('"%s" quedo igual: no pasaste ningun cambio.', v_ahora.titulo));
  end if;
  return jsonb_build_object('ok', true, 'id', p_tarea_id,
    'mensaje', format('"%s" actualizada: %s.', v_ahora.titulo, array_to_string(v_cambios, ', ')));
exception
  when check_violation or numeric_value_out_of_range then
    return jsonb_build_object('ok', false, 'error',
      'Valor invalido. estado: pendiente, en_progreso, hecha o cancelada. tipo: parcial, quiz, '
   || 'taller, proyecto, lectura, entrega, exposicion, pendiente o personal. prioridad de 1 a 5, '
   || 'esfuerzo mayor que 0, peso_nota de 0 a 100.');
end $$;


-- =============================================================
-- 5. EVENTOS E IDEAS
-- =============================================================

create or replace function crear_evento(
  p_titulo      text,
  p_inicio      timestamptz,
  p_fin         timestamptz,
  p_tipo        text    default 'personal',
  p_ubicacion   text    default null,
  p_descripcion text    default null,
  p_materia     text    default null,
  p_bloquea     boolean default true
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_id uuid; v_choque text;
begin
  if p_titulo is null or btrim(p_titulo) = '' then
    return jsonb_build_object('ok', false, 'error', 'El evento necesita un titulo.');
  end if;
  if p_inicio is null or p_fin is null then
    return jsonb_build_object('ok', false, 'error',
      'El evento necesita hora de inicio y de fin (YYYY-MM-DDTHH:MM).');
  end if;
  if p_fin <= p_inicio then
    return jsonb_build_object('ok', false, 'error', 'La hora de fin debe ser posterior al inicio.');
  end if;

  insert into eventos (titulo, inicio, fin, tipo, ubicacion, descripcion,
                       materia_id, bloquea_agenda)
  values (btrim(p_titulo), p_inicio, p_fin, p_tipo, p_ubicacion, p_descripcion,
          resolver_materia(p_materia), p_bloquea)
  returning id into v_id;

  -- No se bloquea si choca con clase (puede ser a proposito), pero se avisa.
  select format('Ojo: se cruza con la clase de %s.', a.titulo) into v_choque
  from agenda((p_inicio at time zone tz_local())::date) a
  where a.tipo = 'clase' and tstzrange(a.inicio, a.fin) && tstzrange(p_inicio, p_fin)
  limit 1;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', format('Evento "%s" el %s de %s a %s.%s', btrim(p_titulo),
      to_char(p_inicio at time zone tz_local(), 'DD/MM'),
      to_char(p_inicio at time zone tz_local(), 'HH24:MI'),
      to_char(p_fin    at time zone tz_local(), 'HH24:MI'),
      coalesce(' ' || v_choque, '')));
exception
  when check_violation then
    return jsonb_build_object('ok', false, 'error',
      'tipo debe ser: personal, academico, trabajo, salud, viaje u otro.');
end $$;


-- Mover o corregir un evento. Si solo se pasa el inicio, el evento
-- conserva su duracion.
create or replace function actualizar_evento(
  p_evento_id   uuid,
  p_titulo      text        default null,
  p_inicio      timestamptz default null,
  p_fin         timestamptz default null,
  p_ubicacion   text        default null,
  p_descripcion text        default null,
  p_tipo        text        default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_e   eventos;
  v_ini timestamptz;
  v_fin timestamptz;
begin
  select * into v_e from eventos where id = p_evento_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese evento.');
  end if;

  v_ini := coalesce(p_inicio, v_e.inicio);
  v_fin := coalesce(p_fin, case when p_inicio is not null
                                then p_inicio + (v_e.fin - v_e.inicio) else v_e.fin end);
  if v_fin <= v_ini then
    return jsonb_build_object('ok', false, 'error', 'La hora de fin debe ser posterior al inicio.');
  end if;

  update eventos
  set titulo      = coalesce(nullif(btrim(p_titulo), ''), titulo),
      inicio      = v_ini,
      fin         = v_fin,
      ubicacion   = coalesce(p_ubicacion, ubicacion),
      descripcion = coalesce(p_descripcion, descripcion),
      tipo        = coalesce(p_tipo, tipo)
  where id = p_evento_id
  returning * into v_e;

  return jsonb_build_object('ok', true, 'id', p_evento_id,
    'mensaje', format('Evento "%s": %s de %s a %s.', v_e.titulo,
      to_char(v_e.inicio at time zone tz_local(), 'DD/MM'),
      to_char(v_e.inicio at time zone tz_local(), 'HH24:MI'),
      to_char(v_e.fin    at time zone tz_local(), 'HH24:MI')));
exception
  when check_violation then
    return jsonb_build_object('ok', false, 'error',
      'tipo debe ser: personal, academico, trabajo, salud, viaje u otro.');
end $$;


create or replace function eliminar_evento(p_evento_id uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare v_titulo text;
begin
  delete from eventos where id = p_evento_id returning titulo into v_titulo;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese evento.');
  end if;
  -- El borrado queda en la auditoria con la fila completa (OLD).
  return jsonb_build_object('ok', true, 'mensaje', format('Elimine el evento "%s".', v_titulo));
end $$;


create or replace function crear_idea(
  p_titulo      text,
  p_descripcion text   default null,
  p_materia     text   default null,
  p_etiquetas   text[] default '{}'
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_id uuid;
begin
  if p_titulo is null or btrim(p_titulo) = '' then
    return jsonb_build_object('ok', false, 'error', 'La idea necesita un titulo.');
  end if;

  -- Misma idea anotada dos veces (el YAML se vuelve a cargar, el
  -- modelo reintenta): no se duplica.
  select id into v_id from ideas
  where lower(btrim(titulo)) = lower(btrim(p_titulo)) and estado <> 'descartada'
  limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'duplicado', true,
                              'mensaje', 'Esa idea ya estaba anotada.');
  end if;

  insert into ideas (semestre_id, materia_id, titulo, descripcion, etiquetas)
  values ((select id from semestres where activo), resolver_materia(p_materia),
          btrim(p_titulo), p_descripcion, coalesce(p_etiquetas, '{}'))
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id,
                            'mensaje', format('Anotada la idea "%s".', btrim(p_titulo)));
end $$;


-- Una idea que madura se vuelve tarea (o proyecto) y queda enlazada.
create or replace function convertir_idea(
  p_idea_id      uuid,
  p_tipo         text        default 'proyecto',
  p_fecha_limite timestamptz default null,
  p_prioridad    int         default 3
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_idea ideas; v_res jsonb;
begin
  select * into v_idea from ideas where id = p_idea_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa idea.');
  end if;
  if v_idea.estado = 'convertida' then
    return jsonb_build_object('ok', false, 'error', 'Esa idea ya se convirtio en tarea.');
  end if;

  v_res := crear_tarea(v_idea.titulo,
                       (select codigo from materias where id = v_idea.materia_id),
                       p_tipo, p_fecha_limite, null, p_prioridad, null,
                       v_idea.descripcion, 'agente');
  if not (v_res->>'ok')::boolean then return v_res; end if;

  update ideas set estado = 'convertida', tarea_id = (v_res->>'id')::uuid
  where id = p_idea_id;

  return v_res || jsonb_build_object('idea_id', p_idea_id);
end $$;


-- =============================================================
-- 6. SESIONES DE ESTUDIO Y PLANIFICADOR
-- =============================================================

create or replace function agendar_sesion(
  p_inicio   timestamptz,
  p_fin      timestamptz,
  p_tarea_id uuid default null,
  p_tema_id  uuid default null,
  p_motivo   text default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_conflicto text;
  v_materia_id uuid;
  v_id uuid;
begin
  if p_inicio is null or p_fin is null then
    return jsonb_build_object('ok', false, 'error',
      'La sesion necesita hora de inicio y de fin (YYYY-MM-DDTHH:MM).');
  end if;
  if p_fin <= p_inicio then
    return jsonb_build_object('ok', false, 'error', 'La hora de fin debe ser posterior al inicio.');
  end if;
  if p_tarea_id is null and p_tema_id is null then
    return jsonb_build_object('ok', false, 'error',
      'Una sesion necesita una tarea o un tema. No puede quedar suelta.');
  end if;

  -- Choque con clases (solo mientras el semestre esta en curso)
  select format('clase de %s el %s de %s a %s en %s',
                m.nombre,
                to_char(p_inicio at time zone tz_local(), 'DD/MM'),
                to_char(b.hora_inicio, 'HH24:MI'),
                to_char(b.hora_fin, 'HH24:MI'),
                coalesce(b.salon, 'virtual'))
    into v_conflicto
  from bloques_horario b
  join materias  m on m.id = b.materia_id
  join semestres s on s.id = m.semestre_id
  where s.activo
    and (p_inicio at time zone tz_local())::date between s.fecha_inicio and s.fecha_fin
    and b.dia_semana = extract(isodow from (p_inicio at time zone tz_local()))::int
    and tstzrange(
          ((p_inicio at time zone tz_local())::date + b.hora_inicio) at time zone tz_local(),
          ((p_inicio at time zone tz_local())::date + b.hora_fin)    at time zone tz_local())
        && tstzrange(p_inicio, p_fin)
  limit 1;

  if v_conflicto is not null then
    return jsonb_build_object('ok', false, 'error',
      format('Choca con %s. Usa huecos_libres para ver cuando si puedes.', v_conflicto));
  end if;

  -- Choque con eventos
  select format('el evento "%s" (%s a %s)', e.titulo,
                to_char(e.inicio at time zone tz_local(), 'DD/MM HH24:MI'),
                to_char(e.fin    at time zone tz_local(), 'HH24:MI'))
    into v_conflicto
  from eventos e
  where e.bloquea_agenda and tstzrange(e.inicio, e.fin) && tstzrange(p_inicio, p_fin)
  limit 1;

  if v_conflicto is not null then
    return jsonb_build_object('ok', false, 'error', format('Choca con %s.', v_conflicto));
  end if;

  -- Choque con otra sesion comprometida
  if exists (select 1 from sesiones_estudio se
             where se.estado in ('agendada','en_progreso')
               and tstzrange(se.inicio_programado, se.fin_programado)
                   && tstzrange(p_inicio, p_fin)) then
    return jsonb_build_object('ok', false, 'error',
      'Ya tienes otra sesion de estudio en ese bloque.');
  end if;

  select coalesce(t.materia_id, te.materia_id) into v_materia_id
  from (select 1) x
  left join tareas t on t.id = p_tarea_id
  left join temas te on te.id = p_tema_id;

  insert into sesiones_estudio (materia_id, tarea_id, tema_id,
    inicio_programado, fin_programado, estado, motivo)
  values (v_materia_id, p_tarea_id, p_tema_id, p_inicio, p_fin, 'agendada', p_motivo)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', format('Agendada el %s de %s a %s.',
      to_char(p_inicio at time zone tz_local(), 'DD/MM'),
      to_char(p_inicio at time zone tz_local(), 'HH24:MI'),
      to_char(p_fin    at time zone tz_local(), 'HH24:MI')));
exception
  when foreign_key_violation then
    return jsonb_build_object('ok', false, 'error', 'La tarea o el tema indicado no existe.');
end $$;


-- Planificador greedy: ordena por score de urgencia y agenda hacia
-- adelante en los primeros huecos que caben antes del deadline.
-- Deja todo como 'propuesta'. Nada toca el calendario sin que lo
-- confirmes. Es deterministico a proposito: los LLM son malos
-- empaquetando tareas con restricciones.
--
-- El tiempo libre se maneja como un tstzmultirange en memoria: asignar
-- un bloque es restarle un rango. (La version anterior usaba una tabla
-- temporal, y el rol de la aplicacion no tiene permiso TEMP: fallaba
-- siempre que se llamaba desde la API.)
--
--   * no agenda en el pasado: recorta los huecos de hoy desde ahora
--   * tope de minutos de estudio por dia y pausa entre bloques
--   * descuenta lo que ya esta agendado para cada tarea, asi que
--     replanificar despues de confirmar no duplica sesiones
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
  v_tarea    record;
  v_hueco    tstzrange;
  v_ini      timestamptz;
  v_fin      timestamptz;
  v_dia      text;
  v_usado    int;
  v_restante int;
  v_dur      int;
  v_creadas  int := 0;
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
    select t.id, t.titulo, t.materia_id, t.tema_id, t.fecha_limite,
           coalesce(t.esfuerzo_est_min, 60)
             - coalesce(t.esfuerzo_real_min, 0)
             - coalesce((select sum(extract(epoch from se.fin_programado
                                                      - se.inicio_programado) / 60)::int
                         from sesiones_estudio se
                         where se.tarea_id = t.id
                           and se.estado in ('agendada','en_progreso')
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

    while v_restante > 0 loop
      select r into v_hueco
      from unnest(v_libre * tstzmultirange(tstzrange(null, v_tarea.fecha_limite))) as r
      where upper(r) - lower(r) >= make_interval(mins => v_min)
        and coalesce((v_por_dia ->> ((lower(r) at time zone tz_local())::date::text))::int, 0)
            + v_min <= v_max_dia
      order by lower(r)
      limit 1;

      exit when not found;

      v_ini   := lower(v_hueco);
      v_dia   := (v_ini at time zone tz_local())::date::text;
      v_usado := coalesce((v_por_dia ->> v_dia)::int, 0);
      v_dur   := least(greatest(v_restante, v_min),
                       v_max,
                       (extract(epoch from upper(v_hueco) - v_ini) / 60)::int,
                       v_max_dia - v_usado);
      v_fin   := v_ini + make_interval(mins => v_dur);

      insert into sesiones_estudio (materia_id, tarea_id, tema_id,
        inicio_programado, fin_programado, estado, motivo)
      values (v_tarea.materia_id, v_tarea.id, v_tarea.tema_id, v_ini, v_fin, 'propuesta',
        format('Entrega %s', to_char(v_tarea.fecha_limite at time zone tz_local(),
                                     'DD/MM HH24:MI')));

      v_libre    := v_libre - tstzmultirange(
                      tstzrange(v_ini, v_fin + make_interval(mins => v_descanso)));
      v_por_dia  := jsonb_set(v_por_dia, array[v_dia], to_jsonb(v_usado + v_dur));
      v_creadas  := v_creadas + 1;
      v_restante := v_restante - v_dur;
    end loop;

    if v_restante > 0 then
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
               'tarea', t.titulo, 'materia', m.codigo) order by se.inicio_programado),
             '[]'::jsonb)
      from sesiones_estudio se
      join tareas t on t.id = se.tarea_id
      left join materias m on m.id = t.materia_id
      where se.estado = 'propuesta'
        and (se.inicio_programado at time zone tz_local())::date between p_desde and v_hasta),
    'sin_espacio_suficiente', to_jsonb(v_incompletas),
    'vencidas', to_jsonb(coalesce(v_vencidas, '{}')),
    'nota', case
      when array_length(v_incompletas, 1) > 0
        then 'Hay tareas que no caben en la agenda. Toca recortar alcance, '
          || 'ampliar la ventana diaria o mover una entrega.'
      when v_creadas = 0 and exists (
             select 1 from tareas t
             where t.estado in ('pendiente','en_progreso') and t.fecha_limite > now())
        then 'No hizo falta proponer nada: lo pendiente ya tiene su tiempo agendado.'
      when v_creadas = 0 then 'No hay tareas con fecha de entrega futura para planificar.'
      else 'Todo cupo. Son propuestas: no quedan agendadas hasta confirmar.' end);
end $$;


create or replace function confirmar_plan(
  p_desde date default current_date,
  p_hasta date default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_n int;
begin
  update sesiones_estudio
  set estado = 'agendada'
  where estado = 'propuesta'
    and (inicio_programado at time zone tz_local())::date
        between p_desde and coalesce(p_hasta, p_desde + 13);
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'confirmadas', v_n,
    'mensaje', case when v_n = 0
      then 'No habia sesiones propuestas en ese rango. Corre planificar primero.'
      else format('%s sesiones agendadas.', v_n) end);
end $$;


-- Registrar que una sesion de estudio se hizo. El trigger
-- trg_sesion_completada actualiza el tema y el esfuerzo real.
create or replace function completar_sesion(
  p_sesion_id   uuid,
  p_inicio_real timestamptz default null,
  p_fin_real    timestamptz default null
) returns jsonb
language plpgsql
set search_path = public
as $$
begin
  update sesiones_estudio
  set estado      = 'completada',
      inicio_real = coalesce(p_inicio_real, inicio_programado),
      fin_real    = coalesce(p_fin_real, fin_programado)
  where id = p_sesion_id and estado <> 'completada';

  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa sesion o ya estaba completada.');
  end if;
  return jsonb_build_object('ok', true);
end $$;


-- Lo que usa el agente: "ya estudie" / "no pude". Con p_minutos se
-- registra el tiempo real en vez del programado.
create or replace function marcar_sesion(
  p_sesion_id uuid,
  p_estado    text,
  p_minutos   int default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_s sesiones_estudio; v_que text;
begin
  select * into v_s from sesiones_estudio where id = p_sesion_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa sesion de estudio.');
  end if;
  if p_estado not in ('completada', 'omitida') then
    return jsonb_build_object('ok', false, 'error', 'estado debe ser completada u omitida.');
  end if;
  if v_s.estado in ('completada', 'omitida') then
    return jsonb_build_object('ok', false, 'error',
      format('Esa sesion ya estaba %s.', v_s.estado));
  end if;
  if p_minutos is not null and p_minutos not between 1 and 720 then
    return jsonb_build_object('ok', false, 'error', 'Los minutos reales deben estar entre 1 y 720.');
  end if;

  select coalesce(t.titulo, te.nombre, 'estudio') into v_que
  from (select 1) x
  left join tareas t on t.id = v_s.tarea_id
  left join temas te on te.id = v_s.tema_id;

  if p_estado = 'omitida' then
    update sesiones_estudio set estado = 'omitida' where id = p_sesion_id;
    return jsonb_build_object('ok', true,
      'mensaje', format('Sesion de "%s" marcada como omitida.', v_que));
  end if;

  update sesiones_estudio
  set estado      = 'completada',
      inicio_real = inicio_programado,
      fin_real    = case when p_minutos is null then fin_programado
                         else inicio_programado + make_interval(mins => p_minutos) end
  where id = p_sesion_id;

  return jsonb_build_object('ok', true,
    'mensaje', format('Sesion de "%s" completada (%s min).', v_que,
      coalesce(p_minutos, (extract(epoch from v_s.fin_programado
                                              - v_s.inicio_programado) / 60)::int)));
end $$;


-- Parte del dia: lo que el agente manda cada manana y lo que responde
-- el comando /hoy. Es SQL puro a proposito: tiene que funcionar aunque
-- no haya cuota de LLM.
create or replace function resumen_diario(p_fecha date default current_date)
returns jsonb
language sql stable
set search_path = public
as $$
  select jsonb_build_object(
    'fecha', p_fecha,
    'agenda', (
      select coalesce(jsonb_agg(to_jsonb(a) order by a.inicio), '[]'::jsonb)
      from agenda(p_fecha) a),
    'vencen_pronto', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', v.id, 'titulo', v.titulo, 'tipo', v.tipo, 'codigo', v.codigo,
               'fecha_limite', v.fecha_limite, 'dias_restantes', v.dias_restantes)
             order by v.fecha_limite), '[]'::jsonb)
      from v_pendientes v
      where v.fecha_limite > (p_fecha + 1)::timestamp at time zone tz_local()
        and v.fecha_limite <= (p_fecha + 4)::timestamp at time zone tz_local()
        and not exists (select 1 from tareas h
                        where h.parent_id = v.id and h.estado in ('pendiente','en_progreso'))),
    'vencidas', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', v.id, 'titulo', v.titulo, 'tipo', v.tipo, 'codigo', v.codigo,
               'fecha_limite', v.fecha_limite)
             order by v.fecha_limite), '[]'::jsonb)
      from v_pendientes v
      where v.fecha_limite < p_fecha::timestamp at time zone tz_local()
        and not exists (select 1 from tareas h
                        where h.parent_id = v.id and h.estado in ('pendiente','en_progreso'))),
    'propuestas_pendientes', (select count(*) from propuestas where estado = 'pendiente'),
    'sesiones_sin_marcar', (
      select count(*) from sesiones_estudio
      where estado = 'agendada' and fin_programado < now()));
$$;


-- =============================================================
-- 7. PROPUESTAS
-- =============================================================

create or replace function aceptar_propuesta(p_id uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare p record; v_res jsonb; v_nuevo uuid;
begin
  select * into p from propuestas where id = p_id and estado = 'pendiente';
  if not found then
    return jsonb_build_object('ok', false, 'error',
      'Esa propuesta no existe o ya fue resuelta.');
  end if;

  if p.tipo = 'tarea' then
    v_res := crear_tarea(
      p.payload->>'titulo',
      p.payload->>'materia',
      coalesce(p.payload->>'tipo', 'pendiente'),
      a_timestamp_local(p.payload->>'fecha_limite'),
      entero_seguro(p.payload->>'esfuerzo_est_min'),
      coalesce(entero_seguro(p.payload->>'prioridad'), 3),
      numero_seguro(p.payload->>'peso_nota'),
      p.payload->>'descripcion',
      'transcripcion');
    if not (v_res->>'ok')::boolean then return v_res; end if;
    v_nuevo := (v_res->>'id')::uuid;

  elsif p.tipo = 'evento' then
    v_res := crear_evento(
      p.payload->>'titulo',
      a_timestamp_local(p.payload->>'inicio'),
      a_timestamp_local(p.payload->>'fin'),
      coalesce(p.payload->>'tipo', 'academico'),
      p.payload->>'ubicacion',
      p.payload->>'descripcion',
      p.payload->>'materia');
    if not (v_res->>'ok')::boolean then return v_res; end if;
    v_nuevo := (v_res->>'id')::uuid;

  elsif p.tipo = 'tema' then
    insert into temas (materia_id, nombre, descripcion, peso_evaluacion, ultimo_contacto)
    values (resolver_materia(p.payload->>'materia'),
            p.payload->>'nombre',
            p.payload->>'descripcion',
            numero_seguro(p.payload->>'peso_evaluacion'),
            now())
    on conflict (materia_id, nombre) do update set ultimo_contacto = now()
    returning id into v_nuevo;

  else
    return jsonb_build_object('ok', false, 'error',
      format('Todavia no se materializar propuestas de tipo "%s".', p.tipo));
  end if;

  -- resuelta_en lo pone el trigger trg_propuestas_resuelta.
  update propuestas
  set estado = 'aceptada', entidad_creada_id = v_nuevo
  where id = p_id;

  return jsonb_build_object('ok', true, 'id', v_nuevo, 'tipo', p.tipo,
                            'titulo', coalesce(p.payload->>'titulo', p.payload->>'nombre'));
exception
  -- a_timestamp_local explica en prosa que fecha no entendio
  when invalid_datetime_format or not_null_violation then
    return jsonb_build_object('ok', false, 'error',
      format('La propuesta "%s" trae datos invalidos: %s',
             coalesce(p.payload->>'titulo', p.payload->>'nombre'), sqlerrm));
end $$;


create or replace function rechazar_propuesta(p_id uuid)
returns jsonb
language sql
set search_path = public
as $$
  update propuestas set estado = 'rechazada'
  where id = p_id and estado = 'pendiente'
  returning jsonb_build_object('ok', true, 'id', id);
$$;


create or replace function aceptar_propuestas(p_ids uuid[])
returns jsonb
language sql
set search_path = public
as $$
  select coalesce(jsonb_agg(aceptar_propuesta(id)), '[]'::jsonb)
  from unnest(p_ids) as id;
$$;


create or replace function rechazar_propuestas(p_ids uuid[])
returns jsonb
language sql
set search_path = public
as $$
  with r as (
    update propuestas set estado = 'rechazada'
    where id = any(p_ids) and estado = 'pendiente'
    returning id
  )
  select jsonb_build_object('ok', true, 'rechazadas', count(*)) from r;
$$;


-- Propuesta por id o prefijo de id (para el agente).
create or replace function resolver_propuestas(p_refs text[])
returns uuid[]
language sql stable
set search_path = public
as $$
  select coalesce(array_agg(distinct p.id), '{}')
  from unnest(coalesce(p_refs, '{}')) as r(ref)
  join propuestas p
    on r.ref ~* '^[0-9a-f]{8}[0-9a-f-]{0,28}$'
   and p.id::text like lower(btrim(r.ref)) || '%';
$$;


-- Refrescar la vista materializada exige ser su duenio. SECURITY
-- DEFINER deja que el rol de la app lo pida sin darle mas permisos.
create or replace function refrescar_carga_semanal()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  refresh materialized view mv_carga_semanal;
end $$;


-- Vocabulario con IDF: se rehace cuando cambia el corpus.
drop function if exists refrescar_lexemas_comunes();

create or replace function refrescar_lexemas()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  refresh materialized view mv_lexemas;
end $$;


-- ANALYZE exige ser duenio de la tabla. Tras una ingesta grande las
-- estadisticas quedan viejas y el planificador elige mal; con esto el
-- rol de la app puede pedirlo sin mas permisos.
create or replace function analizar_tablas()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  analyze transcripcion_chunks;
  analyze transcripciones;
  analyze sesiones_clase;
  analyze temas;
  analyze sesion_temas;
  analyze tareas;
  analyze sesiones_estudio;
  analyze materiales;
end $$;


-- Peticiones exitosas a cada proveedor desde el ultimo reinicio de
-- cuota (Gemini la reinicia a medianoche del Pacifico). El agente y
-- la cli comparten la misma clave, asi que el contador tiene que
-- vivir en la base: es lo unico que los dos ven.
create or replace function uso_llm_del_dia()
returns table (proveedor text, modelo text, usadas bigint)
language sql stable
set search_path = public
as $$
  select u.proveedor, u.modelo, count(*)
  from uso_llm u
  where u.estado = 200
    and u.fecha >= date_trunc('day', now() at time zone 'America/Los_Angeles')
                   at time zone 'America/Los_Angeles'
  group by 1, 2;
$$;
