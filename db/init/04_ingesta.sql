-- =============================================================
-- FUNCIONES DE INGESTA (las usa el servicio "cli")
-- =============================================================


-- =============================================================
-- 1. SESIONES DE CLASE
-- =============================================================
-- Si no se pasa la hora, la infiere del horario: busca los bloques
-- de esa materia en ese dia de la semana. Si hay exactamente uno, lo
-- usa y enlaza el bloque_id.

create or replace function registrar_sesion_clase(
  p_codigo text,
  p_fecha  date,
  p_hora   time default null,
  p_corte  text default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_materia_id uuid;
  v_bloque     record;
  v_n          int;
  v_hora       time := p_hora;
  v_bloque_id  uuid;
  v_id         uuid;
begin
  v_materia_id := resolver_materia(p_codigo);
  if v_materia_id is null then
    return jsonb_build_object('ok', false, 'error',
      format('No existe "%s" en el semestre activo. Disponibles: %s',
             p_codigo, materias_disponibles()));
  end if;

  select count(*) into v_n
  from bloques_horario b
  where b.materia_id = v_materia_id
    and b.dia_semana = extract(isodow from p_fecha)::int;

  if v_hora is null and v_n = 1 then
    select b.id, b.hora_inicio into v_bloque
    from bloques_horario b
    where b.materia_id = v_materia_id
      and b.dia_semana = extract(isodow from p_fecha)::int;
    v_hora      := v_bloque.hora_inicio;
    v_bloque_id := v_bloque.id;
  elsif v_hora is not null then
    select b.id into v_bloque_id
    from bloques_horario b
    where b.materia_id = v_materia_id
      and b.dia_semana = extract(isodow from p_fecha)::int
      and b.hora_inicio = v_hora;
  end if;

  insert into sesiones_clase (materia_id, bloque_id, fecha, hora_inicio, corte)
  values (v_materia_id, v_bloque_id, p_fecha, v_hora, p_corte)
  on conflict (materia_id, fecha, hora_inicio)
    do update set bloque_id = coalesce(excluded.bloque_id, sesiones_clase.bloque_id),
                  corte     = coalesce(excluded.corte, sesiones_clase.corte)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id, 'materia_id', v_materia_id,
                            'hora_inferida', v_hora, 'sin_bloque_ese_dia', v_n = 0);
end $$;


-- Crea o reinicia la transcripcion de una sesion. Borra los chunks
-- anteriores para que reingerir no duplique.
create or replace function registrar_transcripcion(
  p_sesion_id    uuid,
  p_ruta_origen  text,
  p_texto        text,
  p_duracion_seg int default null
) returns uuid
language plpgsql
set search_path = public
as $$
declare v_id uuid;
begin
  insert into transcripciones (sesion_clase_id, ruta_origen, texto, duracion_seg,
                               palabras, estado, error)
  values (p_sesion_id, p_ruta_origen, p_texto, p_duracion_seg,
          array_length(regexp_split_to_array(btrim(p_texto), '\s+'), 1),
          'procesando', null)
  on conflict (sesion_clase_id) do update
    set ruta_origen  = excluded.ruta_origen,
        texto        = excluded.texto,
        duracion_seg = excluded.duracion_seg,
        palabras     = excluded.palabras,
        estado       = 'procesando',
        error        = null
  returning id into v_id;

  delete from transcripcion_chunks where transcripcion_id = v_id;
  return v_id;
end $$;


create or replace function guardar_resumen_sesion(
  p_sesion_id uuid,
  p_resumen   text,
  p_tema      text default null
) returns jsonb
language sql
set search_path = public
as $$
  update sesiones_clase
  set resumen = p_resumen, tema_principal = coalesce(p_tema, tema_principal)
  where id = p_sesion_id
  returning jsonb_build_object('ok', true);
$$;


-- =============================================================
-- 2. TEMAS
-- =============================================================
-- Los temas entran directo, sin pasar por la bandeja. No crean
-- eventos ni bloquean tiempo. Un tema mal extraido cuesta poco; un
-- parcial fantasma en el calendario cuesta mucho.

drop function if exists registrar_tema(text, text, text, numeric, date);

create or replace function registrar_tema(
  p_codigo      text,
  p_nombre      text,
  p_descripcion text default null,
  p_peso        numeric default null,
  p_fecha_clase date default null,
  p_sesion_id   uuid default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_materia_id uuid; v_id uuid; v_existente uuid;
begin
  if p_nombre is null or btrim(p_nombre) = '' then
    return jsonb_build_object('ok', false, 'error', 'El tema necesita un nombre.');
  end if;

  v_materia_id := resolver_materia(p_codigo);
  if v_materia_id is null then
    return jsonb_build_object('ok', false, 'error', format('Materia "%s" desconocida', p_codigo));
  end if;

  -- Fusiona variantes del mismo tema. "Formas normales" y "Formas
  -- normales de Boyce-Codd" no deben quedar como dos filas. Pero
  -- "Primera forma normal" y "Segunda forma normal" si: por eso se
  -- comparan tambien los numeros del nombre.
  select id into v_existente
  from temas
  where materia_id = v_materia_id
    and similarity(unaccent(lower(nombre)), unaccent(lower(p_nombre))) > 0.6
    and numeros_en(nombre) = numeros_en(p_nombre)
  order by similarity(unaccent(lower(nombre)), unaccent(lower(p_nombre))) desc
  limit 1;

  if v_existente is not null then
    update temas
    set ultimo_contacto = greatest(coalesce(ultimo_contacto, '-infinity'::timestamptz),
                                   coalesce(p_fecha_clase::timestamptz, now())),
        descripcion     = coalesce(descripcion, p_descripcion),
        peso_evaluacion = coalesce(peso_evaluacion, p_peso)
    where id = v_existente
    returning id into v_id;
  else
    insert into temas (materia_id, nombre, descripcion, peso_evaluacion, ultimo_contacto)
    values (v_materia_id, btrim(p_nombre), p_descripcion, p_peso,
            coalesce(p_fecha_clase::timestamptz, now()))
    returning id into v_id;
  end if;

  -- En que clase se vio (tabla N:M sesion_temas).
  if p_sesion_id is not null then
    insert into sesion_temas (sesion_clase_id, tema_id)
    values (p_sesion_id, v_id)
    on conflict do nothing;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id, 'fusionado', v_existente is not null);
exception
  when numeric_value_out_of_range or check_violation then
    return jsonb_build_object('ok', false, 'error',
      format('peso_evaluacion debe estar entre 0 y 100. Recibi %s.', p_peso));
end $$;


-- Candidatos a puente entre temas de materias distintas. Solo
-- proponen; decide el LLM.
--
-- Un par es candidato si comparte al menos un termino tecnico POCO
-- COMUN (lexema del diccionario 'spanish' que aparece en pocos temas:
-- "paridad", "polinomi", "hamming") y ademas sus embeddings no estan
-- lejos. Los embeddings solos traian pares que solo se parecian en el
-- tono; los terminos solos, pares que comparten una palabra por
-- casualidad. El peso de cada termino es su IDF: cuanto mas raro, mas
-- cuenta.
drop function if exists candidatos_puente(int, real, int);

create or replace function candidatos_puente(
  p_minimo  real default 0.80,
  p_limite  int  default 80,
  p_max_df  int  default 12
) returns table (
  tema_a uuid, nombre_a text, descripcion_a text, materia_a text,
  tema_b uuid, nombre_b text, descripcion_b text, materia_b text,
  similitud real, terminos text
)
language sql stable
set search_path = public
as $$
  with lex as (
    select te.id, m.codigo,
           unnest(tsvector_to_array(to_tsvector('spanish',
             te.nombre || ' ' || coalesce(te.descripcion, '')))) as l
    from temas te
    join materias m on m.id = te.materia_id
    where te.embedding is not null
  ),
  df as (
    select l, count(distinct id) as n from lex group by l
  ),
  total as (
    select count(*)::float8 as n from temas where embedding is not null
  ),
  pares as (
    select a.id as a, b.id as b,
           sum(ln(total.n / df.n)) as peso,
           string_agg(a.l, ', ' order by df.n) as terminos
    from lex a
    join lex b on b.l = a.l and b.codigo <> a.codigo and a.id < b.id
    join df on df.l = a.l
    cross join total
    where df.n <= p_max_df and length(a.l) >= 4
    group by 1, 2
  )
  select ta.id, ta.nombre, ta.descripcion, ma.nombre,
         tb.id, tb.nombre, tb.descripcion, mb.nombre,
         (1 - (ta.embedding <=> tb.embedding))::real, p.terminos
  from pares p
  join temas ta on ta.id = p.a join materias ma on ma.id = ta.materia_id
  join temas tb on tb.id = p.b join materias mb on mb.id = tb.materia_id
  where 1 - (ta.embedding <=> tb.embedding) >= p_minimo
    and not exists (select 1 from tema_puentes x where x.tema_a = p.a and x.tema_b = p.b)
  order by p.peso * (1 - (ta.embedding <=> tb.embedding)) desc
  limit p_limite;
$$;


create or replace function registrar_puente(
  p_tema_a      uuid,
  p_tema_b      uuid,
  p_valido      boolean,
  p_explicacion text default null,
  p_similitud   real default null
) returns void
language sql
set search_path = public
as $$
  insert into tema_puentes (tema_a, tema_b, similitud, valido, explicacion)
  values (least(p_tema_a, p_tema_b), greatest(p_tema_a, p_tema_b), p_similitud,
          p_valido, left(btrim(p_explicacion), 300))
  on conflict (tema_a, tema_b) do update
    set valido      = excluded.valido,
        explicacion = excluded.explicacion,
        similitud   = coalesce(excluded.similitud, tema_puentes.similitud);
$$;


-- Al rehacer la extraccion de una materia, los temas de la pasada
-- anterior que ya ninguna clase cubre quedan sueltos. Se borran solo si
-- nada mas los usa (tareas, sesiones de estudio, tarjetas, materiales,
-- preguntas respondidas).
create or replace function podar_temas_huerfanos(p_codigo text)
returns int
language plpgsql                      -- preguntas se crea despues, en 17
set search_path = public
as $$
declare v_n int;
begin
  delete from temas te
  using materias m, semestres s
  where m.id = te.materia_id and s.id = m.semestre_id and s.activo
    and m.codigo = upper(btrim(p_codigo))
    and not exists (select 1 from sesion_temas     x where x.tema_id = te.id)
    and not exists (select 1 from tareas           x where x.tema_id = te.id)
    and not exists (select 1 from sesiones_estudio x where x.tema_id = te.id)
    and not exists (select 1 from tarjetas         x where x.tema_id = te.id)
    and not exists (select 1 from materiales       x where x.tema_id = te.id)
    and not exists (select 1 from preguntas        x where x.tema_id = te.id and x.respondida_en is not null);
  get diagnostics v_n = row_count;
  return v_n;
end $$;


-- =============================================================
-- 3. PROPUESTAS CON DEDUPLICACION
-- =============================================================
-- Un profesor anuncia el mismo parcial en cuatro clases seguidas.
-- Sin esto, la bandeja llega con cuatro copias.

-- "Control (17 mar)" es "Control": las actividades de Brightspace que se
-- llaman igual llegan con su fecha al lado.
create or replace function misma_entrega(p_a text, p_b text)
returns boolean
language sql stable parallel safe
set search_path = public
as $$
  select similarity(unaccent(lower(x.a)), unaccent(lower(x.b))) > 0.55 and numeros_en(x.a) = numeros_en(x.b)
  from (select regexp_replace(p_a, ' \(\d{1,2} [a-z]{3}\)$', '') as a,
               regexp_replace(p_b, ' \(\d{1,2} [a-z]{3}\)$', '') as b) x
$$;
comment on function misma_entrega is 'Dos titulos que nombran lo mismo: se parecen y llevan los mismos numeros ("Parcial 1" no es "Parcial 2").';


create or replace function registrar_propuesta(
  p_tipo      text,
  p_payload   jsonb,
  p_confianza numeric default null,
  p_chunk_id  uuid    default null,
  p_cita      text    default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_titulo   text := coalesce(p_payload->>'titulo', p_payload->>'nombre');
  v_materia  text := p_payload->>'materia';
  v_fecha    date;
  v_previa   record;
  v_id       uuid;
begin
  if v_titulo is null or btrim(v_titulo) = '' then
    return jsonb_build_object('ok', false, 'error', 'La propuesta necesita titulo.');
  end if;

  -- el extractor a veces manda "proxima semana": fecha_segura da NULL
  v_fecha := fecha_segura(coalesce(p_payload->>'fecha_limite', p_payload->>'inicio'));

  -- Duplicada = mismo tipo y materia, titulo parecido, los MISMOS
  -- numeros ("Parcial 1" no es "Parcial 2") y fechas cercanas (el quiz
  -- de agosto no es el quiz de octubre).
  select p.id, p.estado, p.confianza into v_previa
  from propuestas p
  where p.tipo = p_tipo
    and p.payload->>'materia' is not distinct from v_materia
    and misma_entrega(coalesce(p.payload->>'titulo', p.payload->>'nombre'), v_titulo)
    and (v_fecha is null
         or fecha_segura(coalesce(p.payload->>'fecha_limite', p.payload->>'inicio')) is null
         or abs(fecha_segura(coalesce(p.payload->>'fecha_limite', p.payload->>'inicio'))
                - v_fecha) <= 10)
  order by p.creado_en desc
  limit 1;

  if v_previa.id is not null then
    -- Que el profesor lo repita es evidencia: sube la confianza.
    if v_previa.estado = 'pendiente'
       and coalesce(p_confianza,0) > coalesce(v_previa.confianza,0) then
      update propuestas
      set confianza = p_confianza, cita_texto = coalesce(p_cita, cita_texto)
      where id = v_previa.id;
    end if;
    return jsonb_build_object('ok', true, 'id', v_previa.id, 'duplicada', true,
                              'estado_previo', v_previa.estado);
  end if;

  if p_tipo = 'tarea' and exists (
    select 1 from tareas t
    left join materias m on m.id = t.materia_id
    where t.estado in ('pendiente','en_progreso','hecha')
      and misma_entrega(t.titulo, v_titulo)
      and (v_fecha is null or t.fecha_limite is null
           or abs((t.fecha_limite at time zone tz_local())::date - v_fecha) <= 10)
      and (v_materia is null or upper(m.codigo) = upper(v_materia))
  ) then
    return jsonb_build_object('ok', true, 'duplicada', true,
                              'estado_previo', 'ya_existe_como_tarea');
  end if;

  insert into propuestas (tipo, payload, confianza, chunk_id, cita_texto)
  values (p_tipo, p_payload, p_confianza, p_chunk_id, p_cita)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id, 'duplicada', false);
end $$;


-- Descarta propuestas cuya fecha ya paso. Util tras el backfill.
create or replace function purgar_propuestas_vencidas()
returns jsonb
language sql
set search_path = public
as $$
  with r as (
    update propuestas
    set estado = 'rechazada'
    where estado = 'pendiente'
      and fecha_segura(coalesce(payload->>'fecha_limite', payload->>'inicio')) < current_date
    returning id
  )
  select jsonb_build_object('ok', true, 'purgadas', count(*)) from r;
$$;


-- =============================================================
-- 4. MATERIALES
-- =============================================================

create or replace function registrar_material(
  p_semestre_id  uuid,
  p_materia_id   uuid,
  p_titulo       text,
  p_tipo         text,
  p_corte        text,
  p_ruta         text,
  p_extension    text,
  p_tamano       bigint
) returns uuid
language sql
set search_path = public
as $$
  insert into materiales (semestre_id, materia_id, titulo, tipo, corte,
                          ruta_archivo, extension, tamano_bytes)
  values (p_semestre_id, p_materia_id, p_titulo, p_tipo, p_corte,
          p_ruta, p_extension, p_tamano)
  on conflict (ruta_archivo) do update
    set materia_id   = excluded.materia_id,
        semestre_id  = excluded.semestre_id,
        titulo       = excluded.titulo,
        tipo         = excluded.tipo,
        corte        = excluded.corte,
        tamano_bytes = excluded.tamano_bytes
  returning id;
$$;
