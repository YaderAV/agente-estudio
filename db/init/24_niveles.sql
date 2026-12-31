-- =============================================================
-- 24. MAPA POR NIVELES
-- =============================================================
-- Cada materia es un mundo: sus temas (subniveles) repartidos en niveles.
-- Un tema se gana con pruebas, no marcandolo:
--
--   recuerda   aciertas una pregunta sin adivinar, o la tarjeta otro dia
--   explica    pasas "Explicamelo"
--   aplica     un problema o una pregunta con trampa, a la primera
--   corona     las tres, y volver a acertar una semana despues
--
-- La corona dura mas cuanto mas repartidos esten tus aciertos; si vence o
-- fallas se agrieta, y con un acierto se repara. Un nivel se supera con
-- todos sus temas coronados y un reto final de 80 % o mas.
--
-- Nada de eso se guarda: sale de las respuestas (17_practica.sql) y los
-- repasos cada vez que se abre el mapa. Lo unico propio es en que nivel va
-- cada tema, que decide servicios/comun/niveles.py: una unidad del programa
-- es un nivel, y uno que pasa de 14 temas se parte por afinidad.
-- =============================================================

create table if not exists niveles (
  id         uuid primary key default uuid_generate_v4(),
  materia_id uuid not null references materias(id) on delete cascade,
  unidad_id  uuid references programa_puntos(id) on delete set null,
  nombre     text check (btrim(nombre) <> ''),     -- null: todavia sin nombre propio
  a_mano     boolean not null default false,       -- el nombre lo puso el estudiante
  creado_en  timestamptz not null default now()
);
create index if not exists niveles_materia_idx on niveles (materia_id);
comment on table niveles is 'Los niveles de cada materia en el mapa: una unidad del programa, o una parte si es grande.';

alter table temas add column if not exists nivel_id uuid references niveles(id) on delete set null;
alter table temas add column if not exists nivel_fijo boolean not null default false;
create index if not exists temas_nivel_idx on temas (nivel_id);
comment on column temas.nivel_fijo is 'Lo movio el estudiante: no se cambia de nivel solo.';

alter table quices add column if not exists nivel_id uuid references niveles(id) on delete set null;
create index if not exists preguntas_tema_idx on preguntas (tema_id) where tema_id is not null;

-- Pares que se parecen mucho pero son dos temas: no se vuelven a proponer.
create table if not exists temas_distintos (
  tema_a uuid not null references temas(id) on delete cascade,
  tema_b uuid not null references temas(id) on delete cascade,
  primary key (tema_a, tema_b),
  constraint temas_distintos_orden check (tema_a < tema_b)
);
comment on table temas_distintos is 'Pares de temas parecidos que el estudiante dijo que son distintos.';


-- =============================================================
-- 1. LAS PRUEBAS
-- =============================================================

-- Una fila por respuesta cerrada o repaso. Acertar adivinando no es prueba
-- de nada: ni bien ni mal. Lo de un quiz a ciegas cuenta al entregarlo, o
-- el mapa diria como va. Una pregunta repetida tal cual demuestra que la
-- recuerdas; aplicar pide una que no hayas visto. Las tarjetas las
-- calificas tu: suman, pero fallar una no agrieta nada.
create or replace view v_pruebas as
select p.tema_id, p.respondida_en as en, (p.respondida_en at time zone tz_local())::date as dia,
       coalesce(p.acierto and (q.tipo = 'explicacion' or p.confianza > 1), false) as bien,
       not coalesce(p.acierto, false)                                              as mal,
       q.tipo = 'explicacion'                                                      as explica,
       q.tipo <> 'explicacion' and (p.tipo = 'abierta' or p.trampa_opcion is not null)
         and p.enunciado is distinct from (select r.enunciado from preguntas r where r.id = p.repite_id) as aplica,
       false                                                                       as tarjeta
from preguntas p
join quices q on q.id = p.quiz_id
where p.tema_id is not null and p.respondida_en is not null
  and (not quiz_a_ciegas(q.tipo) or q.terminado_en is not null)
union all
select t.tema_id, r.revisado_en, (r.revisado_en at time zone tz_local())::date, true, false, false, false, true
from repasos r
join tarjetas t on t.id = r.tarjeta_id
where t.tema_id is not null and r.calificacion >= 3
  and (r.revisado_en at time zone tz_local())::date > (t.creado_en at time zone tz_local())::date;
comment on view v_pruebas is 'Cada respuesta o repaso que dice algo de un tema: si salio bien, y si fue explicando o aplicando.';


-- Como va cada tema de una materia. "por": no tiene pruebas propias, pero
-- acertaste otro que lo necesita, asi que probablemente lo sabes.
create or replace function estado_temas(p_materia_id uuid)
returns table (tema_id uuid, recuerda timestamptz, explica timestamptz, aplica timestamptz, desde date,
               corona timestamptz, vence date, agrietada boolean, fallo boolean, por uuid)
language sql stable
set search_path = public
as $$
  with recursive p as materialized (
    select v.* from v_pruebas v join temas t on t.id = v.tema_id where t.materia_id = p_materia_id
  ), a as (
    select p.tema_id, min(en) filter (where bien) as recuerda, min(en) filter (where bien and p.explica) as explica,
           min(en) filter (where bien and p.aplica) as aplica,
           min(dia) filter (where bien) as desde, max(dia) filter (where bien) as hasta,
           coalesce(max(en) filter (where mal) > coalesce(max(en) filter (where bien), '-infinity'), false) as fallo,
           coalesce(bool_or(bien and not tarjeta), false) as preguntado
    from p group by p.tema_id
  ), c as (
    select a.*, case when a.explica is not null and a.aplica is not null and v.en is not null
                     then greatest(a.explica, a.aplica, v.en) end as corona,
           a.hasta + least(365, greatest(28, 4 * (a.hasta - a.desde))) as vence
    from a
    left join lateral (select min(p.en) as en from p where p.tema_id = a.tema_id and p.bien and p.dia >= a.desde + 7) v on true
  ), baja (id, de, salto) as (
    select r.requiere_id, c.tema_id, 1 from c join tema_requiere r on r.tema_id = c.tema_id where c.preguntado and not c.fallo
    union
    select r.requiere_id, b.de, b.salto + 1 from baja b join tema_requiere r on r.tema_id = b.id where b.salto < 12
  )
  select t.id, c.recuerda, c.explica, c.aplica, c.desde, c.corona, case when c.corona is not null then c.vence end,
         c.corona is not null and (c.fallo or c.vence < current_date), coalesce(c.fallo, false),
         case when c.tema_id is null then (select b.de from baja b where b.id = t.id order by b.salto, b.de limit 1) end
  from temas t left join c on c.tema_id = t.id
  where t.materia_id = p_materia_id;
$$;
comment on function estado_temas is 'Pruebas, corona y estado de cada tema de una materia, calculados de tus respuestas.';


-- =============================================================
-- 2. CREIAS SABERLO, Y PREGUNTAS QUE VUELVEN
-- =============================================================

-- Fallaste diciendo "seguro": el error que mas conviene corregir, porque
-- no lo vas a buscar solo. Vuelve a los 3 dias; si aciertas, otra vez a la
-- semana (en su version gemela, si la hay), y con dos seguidas sale.
create or replace view v_creias as
with c as (
  select coalesce(p.repite_id, p.id) as raiz, p.respondida_en as en, p.acierto and p.confianza > 1 as bien,
         not p.acierto as mal, p.confianza
  from preguntas p join quices q on q.id = p.quiz_id
  where p.respondida_en is not null and q.tipo <> 'explicacion'
    and (not quiz_a_ciegas(q.tipo) or q.terminado_en is not null)
), f as (
  select raiz, max(en) filter (where mal) as fallo from c group by raiz having bool_or(mal and confianza = 3)
)
select p.id as pregunta_id, q.materia_id, p.tema_id, p.concepto, p.enunciado, f.fallo, count(c.en)::int as van,
       (coalesce(max(c.en), f.fallo) at time zone tz_local())::date + case when count(c.en) = 0 then 3 else 7 end as vuelve
from f
join preguntas p on p.id = f.raiz
join quices q on q.id = p.quiz_id
left join c on c.raiz = f.raiz and c.bien and c.en > f.fallo
group by p.id, q.materia_id, f.fallo
having count(c.en) < 2;
comment on view v_creias is 'Preguntas que fallaste estando seguro, cuantas veces las has acertado desde entonces y que dia vuelven.';


-- Una pregunta ya vista, lista para volver a guardarse. Si la ultima vez
-- la acertaste sale su gemela, y al reves: asi no basta con recordar cual
-- era la opcion.
create or replace function pregunta_otra_vez(p_raiz uuid) returns jsonb
language plpgsql stable
set search_path = public
as $$
declare r preguntas; u preguntas; v_gemela boolean; v_otras jsonb;
begin
  select * into r from preguntas where id = p_raiz;
  if not found then return null; end if;
  select * into u from preguntas where coalesce(repite_id, id) = p_raiz and respondida_en is not null
  order by respondida_en desc limit 1;
  v_gemela := r.gemela is not null and r.trampa_opcion is not null
              and (coalesce(u.acierto, false) = (coalesce(u.enunciado, r.enunciado) = r.enunciado));
  select coalesce(jsonb_agg(o), '[]') into v_otras
  from unnest(r.opciones) with ordinality as x(o, i)
  where i <> r.correcta and i is distinct from r.trampa_opcion::bigint;

  return jsonb_build_object('tipo', r.tipo, 'tema_id', r.tema_id, 'concepto', r.concepto, 'repite_id', r.id,
      'fuente', r.fuente, 'fuente_clase', r.fuente_clase, 'fuente_seg', r.fuente_seg,
      'fuente_material', r.fuente_material, 'fuente_pagina', r.fuente_pagina,
      'ejercicio_id', r.ejercicio_id, 'solucion_de', r.solucion_de)
    || case when v_gemela then jsonb_build_object(
      'enunciado', r.gemela,
      'opciones', jsonb_build_array(r.opciones[r.trampa_opcion], r.opciones[r.correcta]) || v_otras,
      'trampa', format(E'Eso responde a otra pregunta que ya viste:\n\n%s\n\nLee otra vez que piden aqui.', r.enunciado),
      'solucion', format(E'Se parece a otra que ya viste:\n\n%s\n\nEsa se responde con "%s"; esta, con "%s".',
                         r.enunciado, r.opciones[r.correcta], r.opciones[r.trampa_opcion]))
    else jsonb_build_object(
      'enunciado', r.enunciado, 'solucion', r.solucion, 'trampa', r.trampa, 'gemela', r.gemela,
      'opciones', case when r.tipo = 'opcion' then jsonb_build_array(r.opciones[r.correcta])
                    || case when r.trampa_opcion is not null then jsonb_build_array(r.opciones[r.trampa_opcion]) else '[]' end
                    || v_otras end) end;
end $$;
comment on function pregunta_otra_vez is 'Una pregunta ya vista, en el formato de guardar_quiz: la misma si la fallaste, su gemela si la acertaste.';


-- Arma un repaso con preguntas ya vistas: sin modelo y al instante. Lo que
-- quedo sin responder de otro repaso de la materia se retira: era copia.
create or replace function repetir_preguntas(p_ids uuid[], p_titulo text default 'Otra vez') returns jsonb
language plpgsql
set search_path = public
as $$
declare v_materia uuid; v_ids uuid[]; v_quiz uuid;
begin
  select array_agg(distinct coalesce(repite_id, id)) into v_ids from preguntas where id = any (p_ids);
  select q.materia_id into v_materia from preguntas p join quices q on q.id = p.quiz_id where p.id = any (v_ids) limit 1;
  if v_materia is null then
    return jsonb_build_object('ok', false, 'error', 'No hay preguntas para repasar.');
  end if;

  -- Si ya hay uno abierto con eso mismo, se sigue donde iba.
  select q.id into v_quiz from quices q
  where q.tipo = 'otra_vez' and q.terminado_en is null and q.materia_id = v_materia
    and v_ids <@ array(select p.repite_id from preguntas p where p.quiz_id = q.id and p.respondida_en is null)
    and v_ids @> array(select p.repite_id from preguntas p where p.quiz_id = q.id and p.respondida_en is null)
  order by q.creado_en desc limit 1;
  if v_quiz is not null then
    return jsonb_build_object('ok', true, 'id', v_quiz, 'preguntas', cardinality(v_ids));
  end if;

  delete from preguntas p using quices q
  where q.id = p.quiz_id and q.tipo = 'otra_vez' and q.terminado_en is null and q.materia_id = v_materia
    and p.respondida_en is null;
  update quices q set terminado_en = now()
  where q.tipo = 'otra_vez' and q.terminado_en is null and q.materia_id = v_materia
    and exists (select 1 from preguntas p where p.quiz_id = q.id);
  delete from quices q
  where q.tipo = 'otra_vez' and q.terminado_en is null and q.materia_id = v_materia;

  return guardar_quiz(jsonb_build_object('materia_id', v_materia, 'tipo', 'otra_vez', 'titulo', p_titulo,
    'preguntas', (select jsonb_agg(pregunta_otra_vez(p.id) order by p.materia_orden, random())
                  from (select pr.id, 0 as materia_orden from preguntas pr join quices q on q.id = pr.quiz_id
                        where pr.id = any (v_ids) and q.materia_id = v_materia) p)));
end $$;
comment on function repetir_preguntas is 'Crea un quiz con preguntas que ya respondiste, para comprobar que siguen ahi.';


-- Una pregunta por tema, de las que ya respondiste: para ganar o reparar
-- coronas. Primero las que no son de hoy y las que hace mas que no ves.
create or replace function repasar_temas(p_temas uuid[], p_titulo text default 'Coronas') returns jsonb
language plpgsql
set search_path = public
as $$
declare v_ids uuid[]; v_sin uuid[];
begin
  select array_agg(id) into v_ids from (
    select distinct on (p.tema_id) p.id
    from preguntas p
    join quices q on q.id = p.quiz_id
    cross join lateral (select max(x.respondida_en) as en from preguntas x where coalesce(x.repite_id, x.id) = p.id) u
    where p.tema_id = any (p_temas) and p.repite_id is null and q.tipo <> 'explicacion' and u.en is not null
    order by p.tema_id, (u.en at time zone tz_local())::date = current_date, u.en
  ) x;
  select coalesce(array_agg(t), '{}') into v_sin from unnest(p_temas) as t
  where not exists (select 1 from preguntas p where p.id = any (v_ids) and p.tema_id = t);
  if v_ids is null then
    return jsonb_build_object('ok', true, 'id', null, 'sin_preguntas', to_jsonb(v_sin));
  end if;
  return repetir_preguntas(v_ids, p_titulo) || jsonb_build_object('sin_preguntas', to_jsonb(v_sin));
end $$;
comment on function repasar_temas is 'Un quiz con una pregunta ya vista de cada tema; dice de cuales no hay ninguna.';


-- =============================================================
-- 3. PRUEBA DE UBICACION
-- =============================================================

-- Que temas preguntar para saber por donde vas. Acertar uno avanzado dice
-- algo de todo lo que necesita, asi que se eligen los que mas temas sin
-- mirar tienen debajo. No entra lo que ya tiene pruebas ni lo que depende
-- de algo que fallaste. Se puede repetir por rondas.
create or replace function temas_para_ubicar(p_materia_id uuid, p_nivel_id uuid default null, p_n int default 8)
returns table (tema_id uuid, tema text)
language plpgsql stable
set search_path = public
as $$
declare v_libres uuid[]; v_candidatos uuid[]; v_de uuid[]; v_antes uuid[]; v_x uuid;
begin
  with recursive e as (select * from estado_temas(p_materia_id)),
  sube (id) as (
    select e.tema_id from e where e.fallo
    union
    select r.tema_id from sube s join tema_requiere r on r.requiere_id = s.id
  )
  select array_agg(e.tema_id order by e.tema_id) into v_libres
  from e
  where e.recuerda is null and e.por is null and e.tema_id not in (select id from sube)
    and exists (select 1 from sesion_temas st where st.tema_id = e.tema_id);

  with recursive a (id, previo, salto) as (
    select r.tema_id, r.requiere_id, 1 from tema_requiere r where r.tema_id = any (v_libres)
    union
    select a.id, r.requiere_id, a.salto + 1 from a join tema_requiere r on r.tema_id = a.previo where a.salto < 12
  )
  select array_agg(id), array_agg(previo) into v_de, v_antes from (select distinct id, previo from a) x;

  select array_agg(t.id order by t.id) into v_candidatos from temas t
  where t.id = any (v_libres) and (p_nivel_id is null or t.nivel_id = p_nivel_id);

  for i in 1 .. least(p_n, 20) loop
    select c.id into v_x
    from unnest(v_candidatos) as c(id)
    left join unnest(v_de, v_antes) as a(id, previo) on a.id = c.id and a.previo = any (v_libres)
    group by c.id order by count(a.previo) desc, random() limit 1;
    exit when v_x is null;
    tema_id := v_x;
    select t.nombre into tema from temas t where t.id = v_x;
    return next;
    -- Si acierta ese, lo de abajo queda como probable: no se gasta otra pregunta.
    select array_agg(x) into v_libres from unnest(v_libres) as x
    where x <> v_x and not exists (select 1 from unnest(v_de, v_antes) as a(id, previo) where a.id = v_x and a.previo = x);
    select array_agg(x) into v_candidatos from unnest(v_candidatos) as x where x = any (v_libres);
    v_x := null;
  end loop;
end $$;
comment on function temas_para_ubicar is 'Los temas que mas dicen de lo que ya sabes, para la prueba de ubicacion.';


-- =============================================================
-- 4. TEMAS REPETIDOS
-- =============================================================

-- Temas que parecen el mismo con dos nombres. No basta con que se parezcan:
-- "2FN" y "3FN" difieren en el numero, y dos que salieron de una misma
-- clase el modelo los vio juntos y los separo. En los datos de 2026-30
-- quedan 35 pares de 251 temas; leidos uno por uno, unos 14 son el mismo
-- tema y el resto es una parte del otro u otra cosa. Por eso no se unen solos.
create or replace function temas_parecidos(p_materia_id uuid)
returns table (a uuid, tema_a text, sobre_a text, clases_a int, b uuid, tema_b text, sobre_b text, clases_b int, necesita text)
language sql stable
set search_path = public
as $$
  select x.id, x.nombre, x.descripcion, x.clases, y.id, y.nombre, y.descripcion, y.clases,
         case when exists (select 1 from tema_requiere r where r.tema_id = x.id and r.requiere_id = y.id) then 'a'
              when exists (select 1 from tema_requiere r where r.tema_id = y.id and r.requiere_id = x.id) then 'b' end
  from (select t.*, (select count(*)::int from sesion_temas s where s.tema_id = t.id) as clases from temas t) x
  join (select t.*, (select count(*)::int from sesion_temas s where s.tema_id = t.id) as clases from temas t) y
    on y.materia_id = x.materia_id and x.id < y.id
  where x.materia_id = p_materia_id and x.embedding <=> y.embedding < 0.07
    and numeros_en(x.nombre) = numeros_en(y.nombre)
    and not exists (select 1 from sesion_temas s join sesion_temas z on z.sesion_clase_id = s.sesion_clase_id
                    where s.tema_id = x.id and z.tema_id = y.id)
    and not exists (select 1 from temas_distintos d where d.tema_a = x.id and d.tema_b = y.id)
  order by x.embedding <=> y.embedding;
$$;
comment on function temas_parecidos is 'Pares de temas de una materia que pueden ser el mismo; la decision es del estudiante.';


-- Une dos temas: el que sobra le deja todo al que queda. Las relaciones
-- del grafo las pasa antes la API, porque son de Neo4j (12_grafo.sql).
create or replace function fusionar_temas(p_queda uuid, p_sobra uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare q temas; s temas;
begin
  select * into q from temas where id = p_queda for update;
  select * into s from temas where id = p_sobra for update;
  if q.id is null or s.id is null or q.id = s.id or q.materia_id <> s.materia_id then
    return jsonb_build_object('ok', false, 'error', 'Elige dos temas distintos de la misma materia.');
  end if;
  insert into sesion_temas (sesion_clase_id, tema_id) select sesion_clase_id, q.id from sesion_temas where tema_id = s.id on conflict do nothing;
  insert into sesion_estudio_temas (sesion_id, tema_id) select sesion_id, q.id from sesion_estudio_temas where tema_id = s.id on conflict do nothing;
  insert into tema_puntos (tema_id, punto_id) select q.id, punto_id from tema_puntos where tema_id = s.id on conflict do nothing;
  insert into ejercicio_temas (ejercicio_id, tema_id, orden) select ejercicio_id, q.id, orden from ejercicio_temas where tema_id = s.id
    on conflict (ejercicio_id, tema_id) do update set orden = least(ejercicio_temas.orden, excluded.orden);
  insert into tema_requiere (tema_id, requiere_id)
    select q.id, requiere_id from tema_requiere where tema_id = s.id and requiere_id <> q.id
    union select tema_id, q.id from tema_requiere where requiere_id = s.id and tema_id <> q.id on conflict do nothing;
  insert into tema_puentes (tema_a, tema_b, similitud, valido, explicacion)
    select least(q.id, o), greatest(q.id, o), similitud, valido, explicacion
    from (select p.*, case when p.tema_a = s.id then p.tema_b else p.tema_a end as o from tema_puentes p where s.id in (p.tema_a, p.tema_b)) x
    where o <> q.id on conflict do nothing;
  update materiales         set tema_id = q.id where tema_id = s.id;
  update palacio_estaciones set tema_id = q.id where tema_id = s.id;
  update preguntas          set tema_id = q.id where tema_id = s.id;
  update quices             set tema_id = q.id where tema_id = s.id;
  update sesiones_estudio   set tema_id = q.id where tema_id = s.id;
  update tareas             set tema_id = q.id where tema_id = s.id;
  update tarjetas           set tema_id = q.id where tema_id = s.id;
  update temas set descripcion = coalesce(q.descripcion, s.descripcion), ultimo_contacto = greatest(q.ultimo_contacto, s.ultimo_contacto),
                   ubicado = q.ubicado or s.ubicado, creado_en = least(q.creado_en, s.creado_en)
  where id = q.id;
  delete from temas where id = s.id;
  perform pesar_temas(q.materia_id);
  return jsonb_build_object('ok', true, 'mensaje', format('"%s" quedo unido a "%s".', s.nombre, q.nombre));
end $$;
comment on function fusionar_temas is 'Une dos temas repetidos: clases, preguntas, tarjetas y tareas pasan al que queda.';


-- =============================================================
-- 5. EL MAPA
-- =============================================================

-- "ESTUDIO DE MERCADO" -> "Estudio de mercado"; "SQL" se queda igual.
create or replace function sin_gritar(p text) returns text
language sql immutable
as $$ select case when p = upper(p) and p <> lower(p) and length(p) > 5 then upper(left(p, 1)) || lower(substr(p, 2)) else p end $$;
comment on function sin_gritar is 'Quita las mayusculas sostenidas de un titulo.';


create or replace function nota_quiz(p_quiz_id uuid) returns int
language sql stable
set search_path = public
as $$ select (100.0 * count(*) filter (where acierto) / nullif(count(*), 0))::int from preguntas where quiz_id = p_quiz_id $$;
comment on function nota_quiz is 'Porcentaje de aciertos de un quiz.';


-- Los niveles de una materia en orden: por unidad del programa y, dentro
-- de ella o sin programa, por cuando se vio en clase (la mediana).
create or replace function niveles_de(p_materia_id uuid)
returns table (nivel_id uuid, numero int, nombre text, unidad smallint, unidad_nombre text, parte int, partes int,
               temas int, sin_nombre boolean, a_mano boolean, reto_en timestamptz, reto_mejor int, reto_abierto uuid)
language sql stable
set search_path = public
as $$
  with f as (
    select t.nivel_id, count(*)::int as temas, percentile_disc(0.5) within group (order by x.fecha) as fecha,
           min(x.fecha) as desde      -- si dos empatan, primero el que empezo antes
    from temas t
    left join lateral (select min(sc.fecha) as fecha from sesion_temas st
                       join sesiones_clase sc on sc.id = st.sesion_clase_id where st.tema_id = t.id) x on true
    where t.materia_id = p_materia_id group by t.nivel_id
  ), n as (
    select n.*, u.unidad, sin_gritar(u.nombre) as unidad_nombre, coalesce(f.temas, 0) as temas, f.fecha, f.desde,
           (row_number() over (partition by n.unidad_id order by f.fecha nulls last, f.desde nulls last, n.creado_en, n.id))::int as parte,
           (count(*) over (partition by n.unidad_id))::int as partes
    from niveles n
    left join programa_puntos u on u.id = n.unidad_id
    left join f on f.nivel_id = n.id
    where n.materia_id = p_materia_id
  ), r as (
    select q.nivel_id, min(q.terminado_en) filter (where nota_quiz(q.id) >= 80) as en, max(nota_quiz(q.id)) as mejor
    from quices q where q.tipo = 'reto' and q.terminado_en is not null and q.materia_id = p_materia_id
    group by q.nivel_id
  )
  select n.id, (row_number() over w)::int,
         coalesce(n.nombre, case when n.unidad_id is null then format('Nivel %s', row_number() over w)
                                 when n.partes > 1 then format('%s, parte %s', n.unidad_nombre, n.parte)
                                 else n.unidad_nombre end),
         n.unidad, n.unidad_nombre, n.parte, n.partes, n.temas,
         n.nombre is null and n.temas > 0 and (n.unidad_id is null or n.partes > 1), n.a_mano,
         r.en, r.mejor,
         (select q.id from quices q where q.nivel_id = n.id and q.tipo = 'reto' and q.terminado_en is null
          order by q.creado_en desc limit 1)
  from n left join r on r.nivel_id = n.id
  window w as (order by n.unidad nulls last, n.fecha nulls last, n.desde nulls last, n.creado_en, n.id);
$$;
comment on function niveles_de is 'Los niveles de una materia en el orden del curso, con su nombre y su reto.';


-- Todo lo que pinta el mapa de una materia, con el siguiente paso.
create or replace function mapa_de(p_materia_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  with recursive n as materialized (
    select * from niveles_de(p_materia_id)
  ), ex as materialized (
    -- El proximo parcial o quiz de la materia, si es en menos de tres semanas.
    select t.id, t.titulo, (t.fecha_limite at time zone tz_local())::date as fecha
    from tareas t
    where t.materia_id = p_materia_id and t.tipo in ('parcial', 'quiz') and t.estado in ('pendiente', 'en_progreso')
      and (t.fecha_limite at time zone tz_local())::date between current_date and current_date + 21
    order by t.fecha_limite limit 1
  ), en_examen as materialized (
    select x.tema_id from ex cross join lateral temas_del_examen(ex.id) x
  ), e as materialized (
    select s.*, t.nombre, t.nivel_id, t.creado_en, n.numero, pr.nombre as por_nombre,
           (s.recuerda is not null)::int + (s.explica is not null)::int + (s.aplica is not null)::int as pruebas,
           (select min(sc.fecha) from sesion_temas st join sesiones_clase sc on sc.id = st.sesion_clase_id
            where st.tema_id = t.id) as fecha,
           exists (select 1 from en_examen x where x.tema_id = t.id) as examen
    from estado_temas(p_materia_id) s
    join temas t on t.id = s.tema_id
    left join n on n.nivel_id = t.nivel_id
    left join temas pr on pr.id = s.por
  ), antes (id, previo, salto) as (
    select r.tema_id, r.requiere_id, 1 from tema_requiere r join e on e.tema_id = r.tema_id
    union
    select a.id, r.requiere_id, a.salto + 1 from antes a join tema_requiere r on r.tema_id = a.previo where a.salto < 12
  ), o as materialized (
    -- Dentro del nivel, cada tema despues de lo que necesita: espera a la
    -- clase del ultimo de sus prerrequisitos.
    select e.*, coalesce(x.falta, false) as falta,
           row_number() over (order by e.numero nulls last, greatest(e.fecha, x.fecha) nulls last, coalesce(x.hondo, 0),
                                       e.fecha nulls last, e.nombre) as turno
    from e
    left join lateral (
      select max(p.fecha) as fecha, max(a.salto) as hondo,
             bool_or(a.salto = 1 and p.recuerda is null and p.por is null) as falta
      from antes a join e p on p.tema_id = a.previo where a.id = e.tema_id) x on true
  ), nv as (
    select n.*, count(o.tema_id)::int as total, coalesce(sum(o.pruebas), 0)::int as pruebas,
           (count(o.tema_id) filter (where o.corona is not null))::int as coronas,
           (count(o.tema_id) filter (where o.agrietada))::int as grietas
    from n left join o on o.nivel_id = n.nivel_id
    group by n.nivel_id, n.numero, n.nombre, n.unidad, n.unidad_nombre, n.parte, n.partes, n.temas, n.sin_nombre, n.a_mano,
             n.reto_en, n.reto_mejor, n.reto_abierto
  ), cr as (
    select count(*) filter (where vuelve <= current_date)::int as hoy, count(*) filter (where vuelve > current_date)::int as espera,
           min(vuelve) filter (where vuelve > current_date) as proxima
    from v_creias where materia_id = p_materia_id
  ), meta as (
    -- El primer tema por ganar: lo del examen, y despues el camino. Lo que
    -- probablemente ya sabes queda para el final de su nivel.
    select * from o where pruebas < 3
    order by examen desc, numero nulls last, por is not null, turno limit 1
  ), paso as (
    -- Si a ese le falta una base, primero la base mas cercana al comienzo.
    select coalesce(b.tema_id, m.tema_id) as tema_id, case when b.tema_id is not null then m.nombre end as para
    from meta m
    left join lateral (
      select p.tema_id from antes a join o p on p.tema_id = a.previo
      where m.falta and a.id = m.tema_id and p.recuerda is null and p.por is null and not p.falta
      order by p.turno limit 1) b on true
  ), s as (
    select 1 as orden, jsonb_build_object('tipo', 'creias', 'n', hoy) as que from cr where hoy > 0
    union all
    select 2, jsonb_build_object('tipo', 'grieta', 'n', count(*), 'temas', jsonb_agg(tema_id order by turno), 'tema', min(nombre))
    from o where agrietada having count(*) > 0
    union all
    select 3, jsonb_build_object('tipo', 'corona', 'n', count(*), 'temas', jsonb_agg(tema_id order by turno), 'tema', min(nombre))
    from o where pruebas = 3 and corona is null and desde + 7 <= current_date having count(*) > 0
    union all
    select 4, jsonb_build_object('tipo', 'reto', 'nivel_id', nivel_id, 'nombre', nombre, 'quiz_id', reto_abierto)
    from nv where total > 0 and coronas = total and grietas = 0 and reto_en is null
    union all
    -- Mientras casi todo este sin mirar. Una ronda ya son ocho respuestas: despues manda el camino.
    select 5, jsonb_build_object('tipo', 'ubicar', 'n', count(*)) from o where recuerda is null and por is null and not fallo
    having count(*) >= 6
       and (select count(*) from o where recuerda is not null or fallo) < least(5, (select count(*) from o) / 10.0)
    union all
    select 6, jsonb_build_object('tipo', 'tema', 'tema_id', o.tema_id, 'tema', o.nombre, 'nivel_id', o.nivel_id, 'para', p.para,
             'examen', o.examen, 'falta', case when o.recuerda is null then 'recuerda' when o.aplica is null then 'aplica' else 'explica' end)
    from paso p join o on o.tema_id = p.tema_id
    union all
    select 7, jsonb_build_object('tipo', 'espera', 'dia', min(desde + 7), 'n', count(*)) from o
    where pruebas = 3 and corona is null having count(*) > 0
  )
  select jsonb_build_object(
    'codigo', m.codigo, 'materia', m.nombre, 'color', coalesce(m.color, '#8a8a8a'), 'activo', sm.activo, 'semestre', sm.nombre,
    'terminado', sm.fecha_fin < current_date, 'parecidos', (select count(*) from temas_parecidos(m.id)),
    'programa', exists (select 1 from programas p where p.materia_id = m.id),
    'temas', (select count(*) from o), 'pruebas', (select coalesce(sum(pruebas), 0) from o),
    'coronas', (select count(*) from o where corona is not null), 'grietas', (select count(*) from o where agrietada),
    'sin_mirar', (select count(*) from o where recuerda is null and por is null and not fallo),
    'creias', (select to_jsonb(cr) from cr),
    'examen', (select jsonb_build_object('id', id, 'titulo', titulo, 'fecha', fecha, 'dias', fecha - current_date) from ex),
    'ubicacion', (select q.id from quices q where q.materia_id = m.id and q.tipo = 'ubicacion' and q.terminado_en is null
                  order by q.creado_en desc limit 1),
    'siguiente', (select que from s order by orden limit 1),
    'niveles', (
      select coalesce(jsonb_agg(jsonb_build_object('id', nv.nivel_id, 'numero', nv.numero, 'nombre', nv.nombre,
               'unidad', nv.unidad, 'unidad_nombre', nv.unidad_nombre, 'parte', nv.parte, 'partes', nv.partes,
               'sin_nombre', nv.sin_nombre, 'pruebas', nv.pruebas, 'coronas', nv.coronas, 'grietas', nv.grietas,
               'reto', jsonb_build_object('en', nv.reto_en, 'mejor', nv.reto_mejor, 'quiz_id', nv.reto_abierto,
                 'abre', nv.total > 0 and nv.coronas = nv.total and nv.grietas = 0),
               'temas', (
                 select coalesce(jsonb_agg(jsonb_build_object('id', o.tema_id, 'tema', o.nombre, 'recuerda', o.recuerda is not null,
                          'explica', o.explica is not null, 'aplica', o.aplica is not null,
                          'corona', case when o.agrietada then 'grieta' when o.corona is not null then 'si' end, 'vence', o.vence,
                          'vuelve', case when o.pruebas = 3 and o.corona is null then o.desde + 7 end,
                          'fallo', o.fallo, 'por', o.por_nombre, 'falta', o.falta, 'examen', o.examen,
                          'necesita', (select coalesce(jsonb_agg(r.requiere_id), '[]') from tema_requiere r
                                       join temas p on p.id = r.requiere_id and p.materia_id = p_materia_id where r.tema_id = o.tema_id),
                          'fecha', o.fecha, 'creado_en', o.creado_en) order by o.turno), '[]')
                 from o where o.nivel_id = nv.nivel_id),
               -- Lo que trae el programa y aun no tiene tema: se vera, o se vio sin grabar.
               'por_ver', (
                 select coalesce(jsonb_agg(jsonb_build_object('id', pp.id, 'nombre', pp.nombre, 'visto', pp.visto) order by pp.orden), '[]')
                 from programa_puntos u join programa_puntos pp on pp.materia_id = u.materia_id and pp.unidad = u.unidad and pp.orden > 0
                 where nv.parte = nv.partes and u.materia_id = m.id and u.orden = 0 and u.unidad = nv.unidad
                   and not exists (select 1 from tema_puntos tp where tp.punto_id = pp.id)))
             order by nv.numero), '[]') from nv))
  from materias m join semestres sm on sm.id = m.semestre_id
  where m.id = p_materia_id;
$$;
comment on function mapa_de is 'El mapa de una materia: niveles, estado de cada tema, lo que falta por ver y que conviene hacer ahora.';


-- La ficha de un tema: que pruebas tiene, en que se apoya, que abre y de
-- donde sale.
create or replace function tema_en_mapa(p_tema_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  with e as materialized (
    select s.* from temas t cross join lateral estado_temas(t.materia_id) s where t.id = p_tema_id
  )
  select jsonb_build_object('id', t.id, 'tema', t.nombre, 'descripcion', t.descripcion, 'codigo', m.codigo,
    'nivel_id', t.nivel_id, 'fijo', t.nivel_fijo,
    'recuerda', e.recuerda, 'explica', e.explica, 'aplica', e.aplica, 'desde', e.desde,
    'corona', e.corona, 'vence', e.vence, 'agrietada', e.agrietada, 'fallo', e.fallo,
    'por', (select nombre from temas where id = e.por),
    'vuelve', case when e.explica is not null and e.aplica is not null and e.corona is null then e.desde + 7 end,
    'necesita', (
      select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'tema', r.nombre, 'codigo', nullif(mr.codigo, m.codigo),
               'sabido', x.recuerda is not null, 'probable', x.por is not null) order by r.nombre), '[]')
      from tema_requiere q join temas r on r.id = q.requiere_id join materias mr on mr.id = r.materia_id
      left join e x on x.tema_id = r.id where q.tema_id = t.id),
    'abre', (
      select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'tema', r.nombre, 'codigo', nullif(mr.codigo, m.codigo)) order by r.nombre), '[]')
      from tema_requiere q join temas r on r.id = q.tema_id join materias mr on mr.id = r.materia_id where q.requiere_id = t.id),
    'clases', (
      select coalesce(jsonb_agg(jsonb_build_object('id', sc.id, 'fecha', sc.fecha, 'titulo', sc.tema_principal) order by sc.fecha), '[]')
      from sesion_temas st join sesiones_clase sc on sc.id = st.sesion_clase_id where st.tema_id = t.id),
    'respuestas', (
      select coalesce(jsonb_agg(to_jsonb(z) order by z.en desc), '[]') from (
        select p.respondida_en as en, q.tipo, q.id as quiz_id, p.concepto, p.acierto, p.confianza
        from preguntas p join quices q on q.id = p.quiz_id
        where p.tema_id = t.id and p.respondida_en is not null and (not quiz_a_ciegas(q.tipo) or q.terminado_en is not null)
        order by p.respondida_en desc limit 6) z),
    -- Lo que dejo empezado de este tema.
    'explicacion', (select q.id from quices q where q.tema_id = t.id and q.tipo = 'explicacion' and q.terminado_en is null
                    order by q.creado_en desc limit 1),
    'quiz', (select q.id from quices q where q.tema_id = t.id and q.tipo = 'quiz' and q.terminado_en is null
             order by q.creado_en desc limit 1))
  from temas t join materias m on m.id = t.materia_id join e on e.tema_id = t.id
  where t.id = p_tema_id;
$$;
comment on function tema_en_mapa is 'La ficha de un tema en el mapa: pruebas, prerrequisitos, lo que abre, clases y ultimas respuestas.';


-- La portada: un mundo por materia. Los de semestres pasados siguen ahi:
-- sus coronas tambien se agrietan.
create or replace function mundos() returns jsonb
language sql stable
set search_path = public
as $$
  select coalesce(jsonb_agg(to_jsonb(z) order by z.activo desc, z.inicio desc, z.materia), '[]') from (
    select m.codigo, m.nombre as materia, coalesce(m.color, '#8a8a8a') as color, s.activo, s.nombre as semestre, s.fecha_inicio as inicio,
           x.temas, x.pruebas, x.coronas, x.grietas, x.por_ganar, x.tramos,
           (select count(*) from v_creias c where c.materia_id = m.id and c.vuelve <= current_date)::int as creias
    from materias m
    join semestres s on s.id = m.semestre_id
    cross join lateral (
      with e as materialized (
        select t.nivel_id, (e.recuerda is not null)::int + (e.explica is not null)::int + (e.aplica is not null)::int as pruebas,
               e.corona is not null as corona, e.agrietada,
               e.explica is not null and e.aplica is not null and e.corona is null and e.desde + 7 <= current_date as por_ganar
        from estado_temas(m.id) e join temas t on t.id = e.tema_id)
      select count(*)::int as temas, coalesce(sum(pruebas), 0)::int as pruebas, (count(*) filter (where corona))::int as coronas,
             (count(*) filter (where agrietada))::int as grietas, (count(*) filter (where por_ganar))::int as por_ganar,
             -- Un tramo por nivel, tambien los que aun no tienen temas.
             (select coalesce(jsonb_agg(jsonb_build_object('nombre', d.nombre, 'temas', d.temas, 'superado', d.reto_en is not null,
                       'pruebas', (select coalesce(sum(k.pruebas), 0) from e k where k.nivel_id = d.nivel_id),
                       'coronas', (select count(*) from e k where k.nivel_id = d.nivel_id and k.corona)) order by d.numero), '[]')
              from niveles_de(m.id) d) as tramos
      from e) x
    where s.activo or x.temas > 0) z;
$$;
comment on function mundos is 'Un resumen del mapa por materia: avance de cada nivel, pruebas, coronas y lo que hay para hoy.';


-- =============================================================
-- 6. AJUSTES DEL ESTUDIANTE
-- =============================================================

-- p_a_mano = false: lo propone el modelo, y no pisa uno puesto a mano.
create or replace function nombrar_nivel(p_id uuid, p_nombre text, p_a_mano boolean default true) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_nombre text := nullif(left(btrim(regexp_replace(coalesce(p_nombre, ''), '\s+', ' ', 'g')), 60), '');
begin
  if v_nombre is null and not p_a_mano then
    return jsonb_build_object('ok', false, 'error', 'El nivel necesita un nombre.');
  end if;
  update niveles set nombre = v_nombre, a_mano = p_a_mano and v_nombre is not null
  where id = p_id and (p_a_mano or not a_mano);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese nivel, o ya le pusiste nombre.');
  end if;
  return jsonb_build_object('ok', true, 'mensaje', case when v_nombre is null then 'El nivel vuelve a su nombre de siempre.'
                                                        else format('Ahora se llama "%s".', v_nombre) end);
end $$;
comment on function nombrar_nivel is 'Cambia el nombre de un nivel; vacio vuelve al del programa. Lo puesto a mano no lo cambia el modelo.';


create or replace function mover_de_nivel(p_tema_id uuid, p_nivel_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_nombre text;
begin
  update temas t set nivel_id = p_nivel_id, nivel_fijo = true
  from niveles n where t.id = p_tema_id and n.id = p_nivel_id and n.materia_id = t.materia_id returning t.nombre into v_nombre;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Ese nivel no es de la materia del tema.');
  end if;
  return jsonb_build_object('ok', true, 'mensaje', format('"%s" cambio de nivel. Sus pruebas van con el.', v_nombre));
end $$;
comment on function mover_de_nivel is 'Pasa un tema a otro nivel de su materia y lo deja fijo ahi.';
