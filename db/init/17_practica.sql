-- =============================================================
-- PRACTICA: quices, simulacros y seguimiento por concepto
-- =============================================================
-- El agente escribe las preguntas (servicios/agente/practica.py) con
-- lo que dicen las clases y los materiales. Aqui se guardan, se
-- barajan, se califican y se decide que pasa con cada error.
--
-- Reglas del tutor que hace cumplir la base:
--   * la respuesta y la explicacion no salen hasta que contestas
--   * antes de ver si acertaste dices que tan seguro estabas
--   * lo que fallas, o aciertas adivinando, queda como tarjeta
-- =============================================================

create table if not exists quices (
  id              uuid primary key default uuid_generate_v4(),
  materia_id      uuid not null references materias(id) on delete cascade,
  sesion_clase_id uuid references sesiones_clase(id) on delete set null,
  tarea_id        uuid references tareas(id) on delete set null,
  tema_id         uuid references temas(id) on delete set null,
  tipo            text not null default 'quiz',
  titulo          text not null,
  modelo          text,
  minutos         int,                          -- duracion del simulacro
  creado_en       timestamptz not null default now(),
  terminado_en    timestamptz,

  constraint quiz_minutos_validos check (minutos is null or minutos between 5 and 300)
);
create index if not exists quices_materia_idx on quices (materia_id, creado_en desc);

-- Los del mapa (24_niveles.sql): ubicacion = que sabes ya; reto = el cierre
-- de un nivel; explicacion = "Explicamelo"; otra_vez = preguntas que ya viste.
-- guiada = las preguntas de una materia en una sesion guiada (25_sesion_guiada.sql).
-- banco = ejercicios reales de parciales viejos (26_banco_parciales.sql).
alter table quices drop constraint if exists quiz_tipo_valido;
alter table quices add constraint quiz_tipo_valido
  check (tipo in ('quiz', 'flojos', 'simulacro', 'ubicacion', 'reto', 'explicacion', 'otra_vez', 'guiada', 'banco'));

-- En estos no se sabe como va hasta entregar, como en un examen: ver una
-- respuesta a mitad de camino ayudaria con las que faltan.
create or replace function quiz_a_ciegas(p_tipo text) returns boolean
language sql immutable
as $$ select p_tipo in ('simulacro', 'ubicacion', 'reto') $$;
comment on function quiz_a_ciegas is 'Si en ese tipo de quiz no se revela nada hasta entregarlo.';

create table if not exists preguntas (
  id            uuid primary key default uuid_generate_v4(),
  quiz_id       uuid not null references quices(id) on delete cascade,
  orden         int  not null,
  tipo          text not null default 'opcion',
  tema_id       uuid references temas(id) on delete set null,
  concepto      text not null,                  -- la idea que mide, para seguirla
  enunciado     text not null,
  opciones      text[],                         -- solo tipo 'opcion', ya barajadas
  correcta      smallint,                       -- posicion en opciones, desde 1
  solucion      text not null,                  -- por que esa es la respuesta
  fuente        text,                           -- "Clase del 2026-11-04, minuto 50"
  fuente_clase  uuid references sesiones_clase(id) on delete set null,
  fuente_seg    int,
  fuente_material uuid references materiales(id) on delete set null,
  fuente_pagina int,

  respuesta     smallint,
  confianza     smallint,                       -- 1 adivine, 2 dudo, 3 seguro
  acierto       boolean,                        -- null = sin terminar
  intentos      jsonb not null default '[]',    -- abiertas: [{texto, comentario, ok, en}]
  respondida_en timestamptz,
  tarjeta_id    uuid references tarjetas(id) on delete set null,

  constraint pregunta_orden_unico unique (quiz_id, orden),
  constraint pregunta_tipo_valido check (tipo in ('opcion', 'abierta')),
  constraint pregunta_opciones_validas check (
    (tipo = 'opcion' and cardinality(opciones) between 2 and 8 and correcta between 1 and cardinality(opciones))
    or (tipo = 'abierta' and opciones is null and correcta is null)),
  constraint pregunta_confianza_valida check (confianza is null or confianza between 1 and 3),
  constraint pregunta_respondida_completa check ((acierto is null) = (respondida_en is null))
);
create index if not exists preguntas_tema_idx on preguntas (tema_id) where respondida_en is not null;

-- Las que escribe el modelo llevan cuatro opciones; las de un parcial, las que tenga.
alter table preguntas drop constraint if exists pregunta_opciones_validas;
alter table preguntas add constraint pregunta_opciones_validas check (
  (tipo = 'opcion' and cardinality(opciones) between 2 and 8 and correcta between 1 and cardinality(opciones))
  or (tipo = 'abierta' and opciones is null and correcta is null));

-- La opcion que es cierta pero no responde lo que se pide, y que la descarta.
alter table preguntas add column if not exists trampa text;
alter table preguntas add column if not exists trampa_opcion smallint;
alter table preguntas drop constraint if exists pregunta_trampa_valida;
alter table preguntas add constraint pregunta_trampa_valida check (
  (trampa is null and trampa_opcion is null)
  or (tipo = 'opcion' and trampa_opcion between 1 and cardinality(opciones) and trampa_opcion <> correcta and trampa is not null));
comment on column preguntas.trampa is 'Por que suena bien la opcion trampa y que palabra o paso la descarta.';

-- Una pregunta puede volver dias despues, tal cual o en su version gemela.
alter table preguntas add column if not exists gemela text;
alter table preguntas add column if not exists repite_id uuid references preguntas(id) on delete set null;
create index if not exists preguntas_repite_idx on preguntas (repite_id) where repite_id is not null;
comment on column preguntas.gemela is 'La pregunta casi igual que si se responde con la opcion trampa.';
comment on column preguntas.repite_id is 'La pregunta original que esta vuelve a probar.';

-- De una explicacion: las ideas que no pueden faltar, cada una con su fuente.
alter table preguntas add column if not exists rubrica jsonb;
comment on column preguntas.rubrica is 'Ideas que debe traer una explicacion: [{idea, pregunta, fuente, fuente_clase, fuente_seg, fuente_material, fuente_pagina, tarjeta}]. tarjeta: la que dejo esa idea si fue un hueco.';

-- De un parcial real: si la solucion venia en el archivo o la escribio un modelo.
alter table preguntas add column if not exists solucion_de text;
alter table preguntas drop constraint if exists pregunta_solucion_de_valida;
alter table preguntas add constraint pregunta_solucion_de_valida check (solucion_de in ('archivo', 'modelo'));
comment on column preguntas.solucion_de is 'En un ejercicio del banco: archivo si la solucion venia en el, modelo si la escribio un modelo.';

alter table tarjetas drop constraint if exists tarjeta_origen_valido;
alter table tarjetas add constraint tarjeta_origen_valido
  check (origen in ('manual', 'palacio', 'agente', 'error'));


-- Guarda un quiz completo o nada. p = { materia_id, sesion_clase_id,
-- tarea_id, tema_id, nivel_id, tipo, titulo, modelo, minutos, preguntas: [ {
-- tipo, concepto, tema (o tema_id), enunciado, opciones (la correcta va PRIMERO y, si
-- hay trampa, la opcion trampa de SEGUNDA), trampa, gemela, solucion, rubrica, repite_id,
-- fuente, fuente_clase, fuente_seg, fuente_material, fuente_pagina, ejercicio_id, solucion_de } ] }
-- El orden de las opciones se baraja aqui: un modelo casi siempre pone
-- la correcta en el mismo lugar. "Ninguna de las anteriores" va al final y
-- Verdadero antes que Falso: barajadas no se entienden.
create or replace function guardar_quiz(p jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_id uuid; v_tema uuid; v_ops text[]; v_ok smallint; v_tr smallint; e jsonb; n int := 0;
  v_materia uuid := nullif(p ->> 'materia_id', '')::uuid;
begin
  insert into quices (materia_id, sesion_clase_id, tarea_id, tema_id, nivel_id, tipo, titulo, modelo, minutos)
  values (v_materia, nullif(p ->> 'sesion_clase_id', '')::uuid, nullif(p ->> 'tarea_id', '')::uuid,
          nullif(p ->> 'tema_id', '')::uuid, nullif(p ->> 'nivel_id', '')::uuid, coalesce(nullif(p ->> 'tipo', ''), 'quiz'),
          left(coalesce(nullif(btrim(p ->> 'titulo'), ''), 'Quiz'), 200),
          nullif(p ->> 'modelo', ''), (p ->> 'minutos')::int)
  returning id into v_id;

  for e in select * from jsonb_array_elements(p -> 'preguntas') loop
    n := n + 1;
    v_tema := null; v_ops := null; v_ok := null; v_tr := null;
    select t.id into v_tema from temas t
    where t.materia_id = v_materia
      and (t.id::text = e ->> 'tema_id'
           or similarity(unaccent(lower(t.nombre)), unaccent(lower(coalesce(e ->> 'tema', '')))) > 0.45)
    order by t.id::text = coalesce(e ->> 'tema_id', '') desc,
             similarity(unaccent(lower(t.nombre)), unaccent(lower(coalesce(e ->> 'tema', '')))) desc
    limit 1;

    if coalesce(e ->> 'tipo', 'opcion') = 'opcion' then
      with b as (
        select o.t, o.i, row_number() over (order by
                 o.t ~* '\m(ningun[oa]|tod[oa]s|amb[oa]s)\M.*\manterior' or o.t ~* '^\s*ningun[oa]\W*$',
                 case when o.t ~* '^\s*verdadero\W*$' then 0 when o.t ~* '^\s*falso\W*$' then 1 end, random()) as pos
        from jsonb_array_elements_text(e -> 'opciones') with ordinality as o(t, i))
      select array_agg(b.t order by b.pos), max(b.pos) filter (where b.i = 1),
             max(b.pos) filter (where b.i = 2 and btrim(e ->> 'trampa') <> '')
        into v_ops, v_ok, v_tr from b;
    end if;

    insert into preguntas (quiz_id, orden, tipo, tema_id, concepto, enunciado, opciones, correcta,
                           solucion, fuente, fuente_clase, fuente_seg, fuente_material, fuente_pagina,
                           trampa, trampa_opcion, gemela, repite_id, rubrica, ejercicio_id, solucion_de)
    values (v_id, n, coalesce(e ->> 'tipo', 'opcion'), coalesce(v_tema, nullif(p ->> 'tema_id', '')::uuid),
            left(btrim(e ->> 'concepto'), 160), btrim(e ->> 'enunciado'), v_ops, v_ok,
            btrim(e ->> 'solucion'), nullif(e ->> 'fuente', ''),
            nullif(e ->> 'fuente_clase', '')::uuid, (e ->> 'fuente_seg')::int,
            nullif(e ->> 'fuente_material', '')::uuid, (e ->> 'fuente_pagina')::int,
            case when v_tr is not null then btrim(e ->> 'trampa') end, v_tr,
            case when v_tr is not null then nullif(btrim(e ->> 'gemela'), '') end, nullif(e ->> 'repite_id', '')::uuid,
            nullif(e -> 'rubrica', 'null'), nullif(e ->> 'ejercicio_id', '')::uuid, nullif(e ->> 'solucion_de', ''));
  end loop;
  if n = 0 then
    raise exception 'El quiz no trae preguntas.' using errcode = 'P0001';
  end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'preguntas', n,
                            'mensaje', format('Quiz listo: %s preguntas.', n));
exception
  when raise_exception or check_violation or not_null_violation or foreign_key_violation then
    return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;


-- El quiz como lo ve el estudiante. De lo que falta por responder NO
-- salen la correcta, la solucion ni la fuente. En los que van a ciegas
-- (un simulacro, por ejemplo) no se revela nada hasta terminarlos.
create or replace function ver_quiz(p_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', q.id, 'titulo', q.titulo, 'tipo', q.tipo, 'codigo', m.codigo, 'materia', m.nombre,
    'color', m.color, 'modelo', q.modelo, 'minutos', q.minutos, 'creado_en', q.creado_en,
    'terminado_en', q.terminado_en, 'sesion_clase_id', q.sesion_clase_id, 'tema_id', q.tema_id,
    'a_ciegas', quiz_a_ciegas(q.tipo),
    'aciertos', case when not quiz_a_ciegas(q.tipo) or q.terminado_en is not null
                     then (select count(*) from preguntas where quiz_id = q.id and acierto) end,
    'preguntas', (
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'orden', x.orden, 'tipo', x.tipo, 'tema', te.nombre,
               'enunciado', x.enunciado, 'opciones', x.opciones, 'respuesta', x.respuesta,
               'confianza', x.confianza, 'respondida', x.respondida_en is not null,
               'intentos', case when x.ver then x.intentos
                                else (select coalesce(jsonb_agg(i - 'comentario' - 'ok'), '[]')
                                      from jsonb_array_elements(x.intentos) i) end)
             || case when x.ver and x.respondida_en is not null then jsonb_build_object(
               'concepto', x.concepto, 'correcta', x.correcta, 'acierto', x.acierto,
               'solucion', x.solucion, 'fuente', x.fuente, 'fuente_clase', x.fuente_clase,
               'fuente_seg', x.fuente_seg, 'fuente_material', x.fuente_material,
               'fuente_pagina', x.fuente_pagina, 'trampa', x.trampa, 'trampa_opcion', x.trampa_opcion,
               'tarjeta', x.tarjeta_id is not null, 'rubrica', x.rubrica, 'solucion_de', x.solucion_de,
               -- Si ya la habia fallado, que respondio esa vez.
               'antes', (select jsonb_build_object('en', a.respondida_en, 'dijiste', a.opciones[a.respuesta])
                         from preguntas a
                         where x.repite_id is not null and coalesce(a.repite_id, a.id) = x.repite_id and not a.acierto
                           and a.respuesta is not null and a.respondida_en < x.respondida_en
                         order by a.respondida_en desc limit 1))
             else '{}' end order by x.orden)
      from (select pr.*, (not quiz_a_ciegas(q.tipo) or q.terminado_en is not null) as ver
            from preguntas pr where pr.quiz_id = q.id) x
      left join temas te on te.id = x.tema_id))
  from quices q join materias m on m.id = q.materia_id
  where q.id = p_id;
$$;


-- Cierra una pregunta: acierto, tarjeta si hace falta y contacto con el tema.
-- Los huecos de una explicacion: la idea por la que te tuvieron que preguntar
-- y la que nunca dijiste. Cada una queda como una tarjeta propia, con su
-- pregunta: repasar "explica todo el tema" no dice que fue lo que falto.
create or replace function tarjetas_de_huecos(p_id uuid) returns uuid
language plpgsql
set search_path = public
as $$
declare v_p preguntas; v_materia uuid; v_x record; v_t uuid; v_primera uuid;
begin
  select * into v_p from preguntas where id = p_id;
  if jsonb_array_length(v_p.intentos) = 0 then
    return null;                              -- no lo intento: aun no se sabe que falta
  end if;
  select materia_id into v_materia from quices where id = v_p.quiz_id;
  for v_x in
    select r.n, r.i ->> 'idea' as idea, r.i ->> 'fuente' as fuente, (r.i ->> 'fuente_clase')::uuid as clase,
           coalesce(r.i ->> 'pregunta', format('¿Qué no puede faltar al explicar %s? (idea %s)',
                    (select nombre from temas where id = v_p.tema_id), r.n)) as frente
    from jsonb_array_elements(v_p.rubrica) with ordinality r(i, n)
    where not coalesce(v_p.intentos -> -1 -> 'ideas' @> to_jsonb(r.n), (v_p.intentos -> -1 ->> 'ok')::boolean)
       or exists (select 1 from jsonb_array_elements(v_p.intentos) t where t #>> '{hueco,n}' = r.n::text)
    order by r.n
  loop
    select id into v_t from tarjetas where materia_id = v_materia and frente = v_x.frente limit 1;
    if v_t is null then
      insert into tarjetas (tema_id, materia_id, frente, reverso, sesion_clase_id, origen)
      values (v_p.tema_id, v_materia, v_x.frente, concat_ws(E'\n\n', v_x.idea, 'Se explicó en: ' || v_x.fuente),
              (select id from sesiones_clase where id = v_x.clase), 'error')
      returning id into v_t;
    end if;
    update preguntas set rubrica = jsonb_set(rubrica, array[(v_x.n - 1)::text, 'tarjeta'], to_jsonb(v_t)) where id = p_id;
    v_primera := coalesce(v_primera, v_t);
  end loop;
  return v_primera;
end $$;


create or replace function cerrar_pregunta(p_id uuid, p_acierto boolean, p_confianza int)
returns void
language plpgsql
set search_path = public
as $$
declare v_p preguntas; v_q quices; v_tarjeta uuid;
begin
  update preguntas set acierto = p_acierto, confianza = p_confianza, respondida_en = now()
  where id = p_id returning * into v_p;
  select * into v_q from quices where id = v_p.quiz_id;

  -- Acertar adivinando no es saber: tambien queda para repasar. Lo que se
  -- deja en blanco al ubicarse no: eso aun no se ha estudiado. Un punto de
  -- desarrollo de un parcial tampoco: no cabe en una tarjeta y vuelve en el banco.
  if v_p.rubrica is not null then
    v_tarjeta := tarjetas_de_huecos(p_id);
    update preguntas set tarjeta_id = v_tarjeta where id = p_id;
  elsif (not p_acierto or p_confianza = 1) and not (v_q.tipo = 'ubicacion' and p_confianza is null)
        and not (v_p.ejercicio_id is not null and v_p.tipo = 'abierta') then
    select t.id into v_tarjeta from tarjetas t
    where t.materia_id = v_q.materia_id and t.frente = v_p.enunciado limit 1;
    if v_tarjeta is null then
      insert into tarjetas (tema_id, materia_id, frente, reverso, sesion_clase_id, origen)
      values (v_p.tema_id, v_q.materia_id, v_p.enunciado,
              concat_ws(E'\n', v_p.opciones[v_p.correcta], v_p.solucion,
                case when v_p.respuesta = v_p.trampa_opcion then 'Trampa: ' || v_p.trampa end), v_q.sesion_clase_id, 'error')
      returning id into v_tarjeta;
    end if;
    update preguntas set tarjeta_id = v_tarjeta where id = p_id;
  end if;

  update temas set ultimo_contacto = now() where id = v_p.tema_id;
  if not exists (select 1 from preguntas where quiz_id = v_q.id and respondida_en is null) then
    update quices set terminado_en = coalesce(terminado_en, now()) where id = v_q.id;
  end if;
end $$;


create or replace function responder_pregunta(p_id uuid, p_opcion int, p_confianza int)
returns jsonb
language plpgsql
set search_path = public
as $$
declare v_p preguntas;
begin
  select * into v_p from preguntas where id = p_id for update;
  if not found or v_p.tipo <> 'opcion' then
    return jsonb_build_object('ok', false, 'error', 'No existe esa pregunta de opciones.');
  elsif v_p.respondida_en is not null then
    return jsonb_build_object('ok', false, 'error', 'Esa pregunta ya la respondiste.');
  elsif p_opcion is null or p_opcion not between 1 and cardinality(v_p.opciones) then
    return jsonb_build_object('ok', false, 'error', 'Elige una de las opciones.');
  elsif p_confianza is null or p_confianza not between 1 and 3 then
    return jsonb_build_object('ok', false, 'error', 'Di que tan seguro estas: 1 adivine, 2 dudo, 3 seguro.');
  end if;
  update preguntas set respuesta = p_opcion where id = p_id;
  perform cerrar_pregunta(p_id, p_opcion = v_p.correcta, p_confianza);
  return jsonb_build_object('ok', true, 'quiz', ver_quiz(v_p.quiz_id));
end $$;


-- Un intento de una pregunta abierta, ya revisado por el agente. Cuenta
-- el PRIMER intento: acertar despues de la correccion es aprender, no
-- haber sabido. Explicar es distinto: se logra puliendo, y vale el intento
-- que queda completo. La pregunta se cierra al acertar o al pedir la solucion.
drop function if exists registrar_intento(uuid, text, boolean, text, int);
create or replace function registrar_intento(p_id uuid, p_texto text, p_ok boolean,
                                             p_comentario text, p_confianza int, p_detalle jsonb default null)
returns jsonb
language plpgsql
set search_path = public
as $$
declare v_p preguntas; v_tipo text;
begin
  select * into v_p from preguntas where id = p_id for update;
  if not found or v_p.tipo <> 'abierta' then
    return jsonb_build_object('ok', false, 'error', 'No existe esa pregunta abierta.');
  elsif v_p.respondida_en is not null then
    return jsonb_build_object('ok', false, 'error', 'Esa pregunta ya esta cerrada.');
  elsif coalesce(btrim(p_texto), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'Escribe tu intento.');
  elsif p_confianza is null or p_confianza not between 1 and 3 then
    return jsonb_build_object('ok', false, 'error', 'Di que tan seguro estas: 1 adivine, 2 dudo, 3 seguro.');
  end if;
  update preguntas
  set intentos = intentos || (jsonb_build_object('texto', left(p_texto, 6000), 'ok', p_ok,
                                                 'comentario', p_comentario, 'en', now()) || coalesce(p_detalle, '{}')),
      confianza = coalesce(confianza, p_confianza)
  where id = p_id returning * into v_p;
  select tipo into v_tipo from quices where id = v_p.quiz_id;
  if p_ok or quiz_a_ciegas(v_tipo) then
    perform cerrar_pregunta(p_id, case when v_tipo = 'explicacion' then p_ok
                                       else (v_p.intentos -> 0 ->> 'ok')::boolean end, v_p.confianza);
  end if;
  return jsonb_build_object('ok', true, 'quiz', ver_quiz(v_p.quiz_id));
end $$;


-- Ver la solucion de una abierta. Primero hay que intentarla.
create or replace function revelar_pregunta(p_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_p preguntas;
begin
  select * into v_p from preguntas where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa pregunta.');
  elsif v_p.respondida_en is null then
    if v_p.tipo <> 'abierta' or jsonb_array_length(v_p.intentos) = 0 then
      return jsonb_build_object('ok', false, 'error', 'Primero haz tu intento; despues ves la solucion.');
    end if;
    perform cerrar_pregunta(p_id, false, v_p.confianza);
  end if;
  return jsonb_build_object('ok', true, 'quiz', ver_quiz(v_p.quiz_id));
end $$;


-- Entregar un simulacro sin terminar: lo que quedo en blanco cuenta mal.
create or replace function terminar_quiz(p_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_x uuid;
begin
  if not exists (select 1 from quices where id = p_id) then
    return jsonb_build_object('ok', false, 'error', 'No existe ese quiz.');
  end if;
  for v_x in select id from preguntas where quiz_id = p_id and respondida_en is null loop
    perform cerrar_pregunta(v_x, false, null);
  end loop;
  return jsonb_build_object('ok', true, 'quiz', ver_quiz(p_id));
end $$;


-- Cada concepto preguntado y como va. "flojo": la ultima vez fallo o
-- acerto adivinando.
create or replace view v_conceptos as
select distinct on (q.materia_id, unaccent(lower(p.concepto)))
  q.materia_id, m.codigo, p.concepto, p.tema_id, te.nombre as tema,
  count(*) over w                                    as veces,
  count(*) filter (where p.acierto) over w           as aciertos,
  p.respondida_en                                    as ultima_vez,
  (not p.acierto or coalesce(p.confianza, 1) = 1)    as flojo,
  p.enunciado                                        as ultima_pregunta
from preguntas p
join quices q    on q.id = p.quiz_id
join materias m  on m.id = q.materia_id
join semestres s on s.id = m.semestre_id and s.activo
left join temas te on te.id = p.tema_id
where p.respondida_en is not null and not (q.tipo = 'ubicacion' and p.confianza is null)
window w as (partition by q.materia_id, unaccent(lower(p.concepto)))
order by q.materia_id, unaccent(lower(p.concepto)), p.respondida_en desc, p.orden desc;


-- Portada de practica: ultimos quices, conceptos flojos y calibracion
-- (de lo que dijiste saber seguro, cuanto acertaste de verdad).
create or replace function resumen_practica(p_materia_id uuid default null) returns jsonb
language sql stable
set search_path = public
as $$
  with pr as (
    select p.*, q.materia_id from preguntas p
    join quices q on q.id = p.quiz_id
    join materias m on m.id = q.materia_id
    join semestres s on s.id = m.semestre_id and s.activo
    where p.respondida_en is not null and (p_materia_id is null or q.materia_id = p_materia_id)
      and not (q.tipo = 'ubicacion' and p.confianza is null)
  )
  select jsonb_build_object(
    'respondidas', (select count(*) from pr),
    'aciertos', (select count(*) from pr where acierto),
    'calibracion', (select coalesce(jsonb_agg(c order by c.confianza), '[]') from (
        select confianza, count(*) as total, count(*) filter (where acierto) as aciertos
        from pr where confianza is not null group by confianza) c),
    'trampas', (select jsonb_build_object('total', count(*), 'caidas', count(*) filter (where respuesta = trampa_opcion))
                from pr where trampa_opcion is not null),
    'flojos', (select coalesce(jsonb_agg(f), '[]') from (
        select codigo, concepto, tema, tema_id, veces, aciertos, ultima_vez from v_conceptos
        where flojo and (p_materia_id is null or materia_id = p_materia_id)
        order by ultima_vez desc limit 30) f),
    'quices', (select coalesce(jsonb_agg(z), '[]') from (
        select q.id, q.titulo, q.tipo, m.codigo, q.creado_en, q.terminado_en,
               (select count(*) from preguntas where quiz_id = q.id) as preguntas,
               (select count(*) from preguntas where quiz_id = q.id and respondida_en is not null) as respondidas,
               case when not quiz_a_ciegas(q.tipo) or q.terminado_en is not null then
                 (select count(*) from preguntas where quiz_id = q.id and acierto) end as aciertos
        from quices q join materias m on m.id = q.materia_id
        join semestres s on s.id = m.semestre_id and s.activo
        where q.tipo <> 'guiada' and (p_materia_id is null or q.materia_id = p_materia_id)
        order by q.creado_en desc limit 12) z));
$$;

comment on table quices is 'Quices y simulacros que genera el agente con el contenido de clases y materiales.';
comment on table preguntas is 'Preguntas de un quiz: lo que miden, la respuesta, la fuente y como te fue.';
comment on function guardar_quiz is 'Guarda un quiz con sus preguntas y baraja las opciones. Todo o nada.';
comment on function ver_quiz is 'Un quiz sin revelar la respuesta de lo que falta por contestar (ni nada de uno a ciegas sin terminar).';
comment on function cerrar_pregunta is 'Cierra una pregunta y, si fallo o acerto adivinando, crea su tarjeta de repaso.';
comment on function tarjetas_de_huecos is 'Las ideas que faltaron en una explicacion pasan a ser tarjetas. Devuelve la primera, o null si no falto ninguna.';
comment on function responder_pregunta is 'Responde una pregunta de opciones. Exige decir antes que tan seguro estas.';
comment on function registrar_intento is 'Guarda un intento revisado de una pregunta abierta. Cuenta el primero, salvo al explicar un tema.';
comment on function revelar_pregunta is 'Muestra la solucion de una pregunta abierta, solo despues de un intento.';
comment on function terminar_quiz is 'Entrega un quiz: lo que quedo en blanco cuenta como fallo.';
comment on view v_conceptos is 'Cada concepto preguntado: veces, aciertos y si sigue flojo.';
comment on function resumen_practica is 'Ultimos quices, conceptos flojos y calibracion entre seguridad y acierto.';
