-- =============================================================
-- 21. PROGRAMA DE LA MATERIA
-- =============================================================
-- Que se va a ver en el curso segun el documento del profesor: unidades,
-- puntos y como se evalua. Lo lee la cli del archivo que haya en la
-- carpeta, o lo escribe el estudiante. Los temas siguen saliendo de las
-- clases; aqui se dice que puntos cubre cada uno, y asi se ve cuanto va
-- del curso, que falta y que unidad esta floja.
--
--   posibles_programas()  que archivo de cada materia parece el programa
--   guardar_programa()    lo reemplaza sin soltar los temas ya ubicados
--   ubicar_temas()        enlaza los que se llaman igual; el resto, un modelo
--   ubicar_tema()         los puntos que cubre un tema (el modelo o a mano)
--   programa_de()         lo que muestra el panel y lee el agente
-- =============================================================

create table if not exists programas (
  materia_id     uuid primary key references materias(id) on delete cascade,
  material_id    uuid references materiales(id) on delete set null,
  archivo_en     timestamptz,                      -- fecha del archivo leido: si cambia, se relee
  a_mano         boolean not null default false,   -- lo escribio o corrigio el estudiante: no se relee
  evaluaciones   jsonb not null default '[]',      -- [{nombre, tipo, peso, semana, temas}]
  actualizado_en timestamptz not null default now()
);
comment on table programas is 'El programa de cada materia: de donde salio y como se evalua.';

create table if not exists programa_puntos (
  id         uuid primary key default uuid_generate_v4(),
  materia_id uuid not null references programas(materia_id) on delete cascade,
  unidad     smallint not null check (unidad > 0),
  orden      smallint not null check (orden >= 0), -- 0 = el titulo de la unidad
  nombre     text not null check (btrim(nombre) <> ''),
  horas      numeric(4,1),
  visto      boolean not null default false,       -- lo marco el estudiante: se vio y no quedo grabado
  -- Al guardar se renumeran: solo importa como quedan al final.
  constraint programa_punto_unico unique (materia_id, unidad, orden) deferrable initially deferred
);
comment on table programa_puntos is 'Unidades (orden 0) y puntos del programa, en el orden del documento.';

-- "Diseno y Normalizacion" cubre las cuatro formas normales: un tema
-- puede ir en varios puntos.
create table if not exists tema_puntos (
  tema_id  uuid not null references temas(id) on delete cascade,
  punto_id uuid not null references programa_puntos(id) on delete cascade,
  primary key (tema_id, punto_id)
);
create index if not exists tema_puntos_punto_idx on tema_puntos (punto_id);
comment on table tema_puntos is 'Que puntos del programa cubre cada tema de clase.';

alter table temas add column if not exists ubicado boolean not null default false;
comment on column temas.ubicado is 'Ya se le buscaron puntos, aunque no tenga: el modelo no lo vuelve a mirar.';

alter table material_lecturas add column if not exists no_programa_en timestamptz;
comment on column material_lecturas.no_programa_en is 'Fecha del archivo que un modelo ya miro y no era el programa: si cambia, se mira otra vez.';


-- Por materia sin programa, el documento que mas lo parece: habla de
-- objetivos, metodologia, evaluacion, bibliografia, creditos... Con cuatro
-- programas reales, sacaron 13 o 14 de 17 y ningun otro archivo paso de 12;
-- si uno que no lo es llega a 10, el modelo que lo lee lo descarta.
-- Tambien sale el que ya se leyo si el archivo cambio.
create or replace function posibles_programas()
returns table (materia_id uuid, codigo text, materia text, material_id uuid, titulo text, archivo_en timestamptz)
language sql stable
set search_path = public
as $$
  with c as (
    select m.id as materia, m.codigo, m.nombre, mt.id as material, mt.titulo, l.modificado_en,
           unaccent(lower(string_agg(k.texto, ' '))) as texto
    from materias m
    join semestres s on s.id = m.semestre_id and s.activo
    left join programas p on p.materia_id = m.id
    join materiales mt on mt.materia_id = m.id
    join material_lecturas l on l.material_id = mt.id and l.palabras between 200 and 8000
                            and l.no_programa_en is distinct from coalesce(l.modificado_en, 'epoch')
    join material_chunks k on k.material_id = mt.id
    where p.materia_id is null
       or (not p.a_mano and p.material_id = mt.id and p.archivo_en is distinct from l.modificado_en)
    group by m.id, mt.id, l.modificado_en
  ), p as (
    select c.*, (select count(*) from unnest(array['bibliografia', 'metodologia', 'evaluacion', 'creditos',
      'objetivo', 'unidad', 'horas', 'contenido', 'competencia', 'resultados de aprendizaje', 'requisito',
      'intensidad', 'justificacion', 'descripcion del curso|descripcion de la asignatura|presentacion',
      'semana', 'parcial', '%|porcentaje']) as k where c.texto ~ k) as puntaje
    from c
  )
  select distinct on (materia) materia, codigo, nombre, material, titulo, modificado_en
  from p where puntaje >= 10
  order by materia, puntaje desc, length(texto);
$$;
comment on function posibles_programas is 'De cada materia sin programa, el archivo que mas parece serlo por su contenido.';


-- p = { material_id, archivo_en, a_mano, evaluaciones, unidades: [ {nombre, horas, puntos: [texto]} ] }
-- Un punto que conserva su nombre conserva su id y los temas que tenia.
create or replace function guardar_programa(p_materia_id uuid, p jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_u record; v_p record; v_id uuid; v_ids uuid[] := '{}'; v_unidades int := 0;
begin
  if not exists (select 1 from jsonb_array_elements(coalesce(p -> 'unidades', '[]')) u where btrim(u ->> 'nombre') <> '') then
    return jsonb_build_object('ok', false, 'error', 'El programa necesita al menos una unidad.');
  end if;

  insert into programas (materia_id, material_id, archivo_en, a_mano, evaluaciones)
  values (p_materia_id, nullif(p ->> 'material_id', '')::uuid, (p ->> 'archivo_en')::timestamptz,
          coalesce((p ->> 'a_mano')::boolean, false), coalesce(p -> 'evaluaciones', '[]'))
  on conflict (materia_id) do update
    set material_id  = coalesce(excluded.material_id, programas.material_id),
        archivo_en   = coalesce(excluded.archivo_en, programas.archivo_en),
        a_mano       = excluded.a_mano,
        evaluaciones = coalesce(p -> 'evaluaciones', programas.evaluaciones),
        actualizado_en = now();

  for v_u in
    select row_number() over (order by n) as unidad, v from jsonb_array_elements(p -> 'unidades') with ordinality as x(v, n)
    where btrim(v ->> 'nombre') <> '' order by n
  loop
    v_unidades := v_unidades + 1;
    for v_p in
      select 0 as orden, btrim(v_u.v ->> 'nombre') as nombre
      union all
      select row_number() over (order by n), btrim(t)
      from jsonb_array_elements_text(coalesce(v_u.v -> 'puntos', '[]')) with ordinality as x(t, n) where btrim(t) <> ''
      order by 1
    loop
      select pp.id into v_id from programa_puntos pp
      where pp.materia_id = p_materia_id and pp.id <> all (v_ids)
        and unaccent(lower(pp.nombre)) = unaccent(lower(v_p.nombre))
      order by ((pp.orden = 0) = (v_p.orden = 0)) desc, abs(pp.unidad - v_u.unidad), pp.orden limit 1;
      if found then
        update programa_puntos set unidad = v_u.unidad, orden = v_p.orden, nombre = v_p.nombre where id = v_id;
      else
        insert into programa_puntos (materia_id, unidad, orden, nombre)
        values (p_materia_id, v_u.unidad, v_p.orden, left(v_p.nombre, 200)) returning id into v_id;
      end if;
      update programa_puntos set horas = case when v_p.orden = 0 then (v_u.v ->> 'horas')::numeric end where id = v_id;
      v_ids := v_ids || v_id;
    end loop;
  end loop;

  delete from programa_puntos where materia_id = p_materia_id and id <> all (v_ids);
  -- Lo que no encajaba en el programa anterior puede encajar en este.
  update temas t set ubicado = false
  where t.materia_id = p_materia_id and t.ubicado and not exists (select 1 from tema_puntos tp where tp.tema_id = t.id);
  perform ubicar_temas(p_materia_id);

  return jsonb_build_object('ok', true, 'unidades', v_unidades, 'puntos', cardinality(v_ids) - v_unidades,
    'mensaje', format('Programa guardado: %s unidades y %s puntos.', v_unidades, cardinality(v_ids) - v_unidades));
exception
  when invalid_text_representation or numeric_value_out_of_range then
    return jsonb_build_object('ok', false, 'error', 'El programa trae un dato que no es valido: ' || sqlerrm);
end $$;
comment on function guardar_programa is 'Crea o reemplaza el programa de una materia; los puntos que no cambian de nombre conservan sus temas.';


-- Los temas que se llaman igual que un punto no necesitan modelo.
create or replace function ubicar_temas(p_materia_id uuid default null) returns int
language sql
set search_path = public
as $$
  with c as (
    select distinct on (te.id) te.id, p.id as punto
    from temas te
    join programa_puntos p on p.materia_id = te.materia_id
     and similarity(unaccent(lower(p.nombre)), unaccent(lower(te.nombre))) > 0.75
     and numeros_en(p.nombre) = numeros_en(te.nombre)
    where not te.ubicado and p.orden > 0
      and (p_materia_id is null or te.materia_id = p_materia_id)
    order by te.id, similarity(unaccent(lower(p.nombre)), unaccent(lower(te.nombre))) desc, p.unidad, p.orden
  ), u as (
    update temas te set ubicado = true from c where te.id = c.id returning te.id
  ), i as (
    insert into tema_puntos (tema_id, punto_id) select id, punto from c on conflict do nothing
  )
  select count(*)::int from u;
$$;
comment on function ubicar_temas is 'Enlaza los temas cuyo nombre coincide con el de un punto del programa.';


create or replace function ubicar_tema(p_tema_id uuid, p_puntos uuid[]) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_materia uuid; v_puntos uuid[];
begin
  select materia_id into v_materia from temas where id = p_tema_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese tema.');
  end if;
  select coalesce(array_agg(distinct x), '{}') into v_puntos from unnest(p_puntos) as x where x is not null;
  if exists (select 1 from unnest(v_puntos) as x
             where not exists (select 1 from programa_puntos p where p.id = x and p.materia_id = v_materia)) then
    return jsonb_build_object('ok', false, 'error', 'Uno de esos puntos no es del programa de esta materia.');
  end if;
  delete from tema_puntos where tema_id = p_tema_id and punto_id <> all (v_puntos);
  insert into tema_puntos (tema_id, punto_id) select p_tema_id, x from unnest(v_puntos) as x on conflict do nothing;
  update temas set ubicado = true where id = p_tema_id;
  return jsonb_build_object('ok', true, 'mensaje', case cardinality(v_puntos)
    when 0 then 'Queda fuera del programa.' when 1 then 'Cubre un punto del programa.'
    else format('Cubre %s puntos del programa.', cardinality(v_puntos)) end);
end $$;
comment on function ubicar_tema is 'Deja un tema cubriendo exactamente esos puntos del programa; sin puntos, queda fuera.';


-- El programa con lo que va de cada cosa. Un punto cuenta como visto si
-- una clase tiene un tema que lo cubre, o si lo marco el estudiante. El
-- dominio de una unidad es el promedio de sus temas, y uno sin tarjetas
-- cuenta como cero: lo que no se ha practicado no se da por sabido.
create or replace function programa_de(p_materia_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  with t as (
    select te.ubicado, v.*,
           (select coalesce(jsonb_agg(tp.punto_id), '[]') from tema_puntos tp where tp.tema_id = v.tema_id) as puntos
    from v_dominio_temas v join temas te on te.id = v.tema_id where v.materia_id = p_materia_id
  ), pt as (
    select p.id, p.unidad, p.orden, p.nombre, p.horas, p.visto as marcado,
           p.visto or coalesce(bool_or(t.clases > 0), false) as visto,
           coalesce(jsonb_agg(t.tema order by t.primera_clase, t.tema) filter (where t.tema_id is not null), '[]') as temas
    from programa_puntos p
    left join tema_puntos tp on tp.punto_id = p.id
    left join t on t.tema_id = tp.tema_id
    where p.materia_id = p_materia_id
    group by p.id
  ), ut as (
    -- Un tema que cubre varios puntos de la unidad cuenta una sola vez.
    select unidad, round(avg(coalesce(dominio, 0))) as dominio, max(ultima_clase) as ultima,
           jsonb_agg(jsonb_build_object('id', tema_id, 'tema', tema, 'descripcion', descripcion, 'clases', clases,
             'ultima_clase', ultima_clase, 'tarjetas', tarjetas, 'vistas', vistas, 'dominio', dominio, 'puntos', puntos)
             order by primera_clase, tema) as temas
    from (select distinct on (p.unidad, t.tema_id) p.unidad, t.*
          from programa_puntos p join tema_puntos tp on tp.punto_id = p.id join t on t.tema_id = tp.tema_id
          where p.materia_id = p_materia_id) x
    group by unidad
  ), un as (
    -- Una unidad sin puntos se cuenta a si misma.
    select pt.unidad, bool_or(orden > 0) as con_puntos,
           count(*) filter (where orden > 0) as puntos, count(*) filter (where orden > 0 and visto) as vistos,
           bool_or(visto) as tocada
    from pt group by pt.unidad
  )
  select jsonb_build_object(
    'materia', m.nombre, 'codigo', m.codigo,
    'archivo', case when mt.id is not null then jsonb_build_object('id', mt.id, 'titulo', mt.titulo, 'extension', mt.extension) end,
    'a_mano', p.a_mano,
    'puntos', (select coalesce(sum(greatest(puntos, 1)), 0) from un),
    'vistos', (select coalesce(sum(case when con_puntos then vistos when tocada then 1 else 0 end), 0) from un),
    'unidades', (
      select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'unidad', un.unidad, 'nombre', c.nombre, 'horas', c.horas,
               'total', greatest(un.puntos, 1), 'vistos', case when un.con_puntos then un.vistos when un.tocada then 1 else 0 end,
               'marcada', c.marcado, 'dominio', ut.dominio, 'ultima_clase', ut.ultima, 'temas', coalesce(ut.temas, '[]'),
               'puntos', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre, 'visto', x.visto,
                            'marcado', x.marcado, 'temas', x.temas) order by x.orden), '[]')
                          from pt x where x.unidad = un.unidad and x.orden > 0))
             order by un.unidad), '[]')
      from un join pt c on c.unidad = un.unidad and c.orden = 0 left join ut on ut.unidad = un.unidad),
    'fuera', (
      select coalesce(jsonb_agg(jsonb_build_object('id', tema_id, 'tema', tema, 'descripcion', descripcion, 'clases', clases,
               'ultima_clase', ultima_clase, 'tarjetas', tarjetas, 'vistas', vistas, 'dominio', dominio, 'puntos', puntos)
               order by primera_clase nulls last, tema), '[]')
      from t where puntos = '[]'),
    'por_ubicar', (select count(*) from t where not t.ubicado),
    -- La semana del programa, en fechas; y si ya esta entre tus evaluaciones.
    'evaluaciones', (
      select coalesce(jsonb_agg(e.v || jsonb_build_object(
               'desde', inicio.lunes + 7 * ((e.v ->> 'semana')::int - 1),
               'registrada', exists (
                 select 1 from tareas ta
                 cross join lateral (select numeros_en(e.v ->> 'nombre') as suyo, numeros_en(ta.titulo) as tuyo) n
                 where ta.materia_id = m.id and ta.estado <> 'cancelada' and ta.tipo = e.v ->> 'tipo'
                   and case
                     when n.suyo = '{}' and n.tuyo = '{}' then
                       ta.peso_nota = (e.v ->> 'peso')::numeric
                       or similarity(unaccent(lower(ta.titulo)), unaccent(lower(e.v ->> 'nombre'))) > 0.5
                     when n.suyo <> '{}' and n.tuyo <> '{}' then n.suyo <@ n.tuyo and n.suyo @> n.tuyo
                     -- "Parcial de redes": sin numero, dice cual es la fecha.
                     else (ta.fecha_limite at time zone tz_local())::date
                          between inicio.lunes + 7 * ((e.v ->> 'semana')::int - 1) - 3 and inicio.lunes + 7 * (e.v ->> 'semana')::int + 3
                   end))
             order by e.n), '[]')
      from jsonb_array_elements(p.evaluaciones) with ordinality as e(v, n)))
  from programas p
  join materias m on m.id = p.materia_id
  join semestres s on s.id = m.semestre_id
  cross join lateral (select date_trunc('week', s.fecha_inicio)::date as lunes) inicio
  left join materiales mt on mt.id = p.material_id
  where p.materia_id = p_materia_id;
$$;
comment on function programa_de is 'El programa de una materia con lo visto, el dominio por unidad, lo que falta y como se evalua. Null si no tiene.';
