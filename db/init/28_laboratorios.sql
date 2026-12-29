-- =============================================================
-- 28. LABORATORIOS
-- =============================================================
-- Repositorios y simuladores publicos para practicar los puntos del
-- programa de cada materia. Los busca y los explica el agente
-- (servicios/agente/laboratorios.py) cuando el estudiante lo pide; aqui
-- quedan como propuestas y el estudiante decide cual guarda.
-- Uno descartado se conserva: asi no se vuelve a proponer.
-- =============================================================

create table if not exists laboratorios (
  id          uuid primary key default uuid_generate_v4(),
  materia_id  uuid not null references materias(id) on delete cascade,
  titulo      text not null check (btrim(titulo) <> ''),
  url         text not null,
  tipo        text not null default 'laboratorio',
  practica    text not null check (btrim(practica) <> ''),
  motivo      text,
  necesita    text,
  avisos      text[] not null default '{}',
  licencia    text,
  estrellas   int,
  cambiado_en date,
  pagina      text,
  estado      text not null default 'propuesto',
  creado_en   timestamptz not null default now(),
  movido_en   timestamptz,
  constraint laboratorio_url_valida check (url ~* '^https?://[^\s]+$'),
  constraint laboratorio_tipo_valido check (tipo in ('laboratorio', 'ejercicios', 'simulador', 'guia')),
  constraint laboratorio_estado_valido check (estado in ('propuesto', 'guardado', 'hecho', 'descartado'))
);
create unique index if not exists laboratorios_url_unica on laboratorios (materia_id, lower(url));
comment on table  laboratorios is 'Laboratorios, ejercicios y simuladores publicos para practicar una materia.';
comment on column laboratorios.id is 'Identificador.';
comment on column laboratorios.materia_id is 'Materia.';
comment on column laboratorios.titulo is 'Nombre corto.';
comment on column laboratorios.url is 'Donde esta. Una por materia.';
comment on column laboratorios.tipo is 'laboratorio (enunciado por partes), ejercicios, simulador o guia (paso a paso).';
comment on column laboratorios.practica is 'Que se practica con el, segun los archivos que trae.';
comment on column laboratorios.motivo is 'Por que sirve para esta materia.';
comment on column laboratorios.necesita is 'Programas o equipos que hacen falta.';
comment on column laboratorios.avisos is 'Lo que conviene saber antes: trae soluciones, no tiene licencia...';
comment on column laboratorios.licencia is 'Licencia que declara el repositorio.';
comment on column laboratorios.estrellas is 'Estrellas en GitHub al encontrarlo.';
comment on column laboratorios.cambiado_en is 'Ultimo cambio del repositorio.';
comment on column laboratorios.pagina is 'Pagina que declara el repositorio, si tiene: en un simulador suele ser donde se usa.';
comment on column laboratorios.estado is 'propuesto, guardado, hecho o descartado (este no se vuelve a proponer).';
comment on column laboratorios.creado_en is 'Cuando se propuso.';
comment on column laboratorios.movido_en is 'Cuando el estudiante decidio.';

create table if not exists laboratorio_puntos (
  laboratorio_id uuid not null references laboratorios(id) on delete cascade,
  punto_id       uuid not null references programa_puntos(id) on delete cascade,
  primary key (laboratorio_id, punto_id)
);
create index if not exists laboratorio_puntos_punto_idx on laboratorio_puntos (punto_id);
comment on table  laboratorio_puntos is 'Que puntos del programa se practican con cada laboratorio.';
comment on column laboratorio_puntos.laboratorio_id is 'Laboratorio.';
comment on column laboratorio_puntos.punto_id is 'Punto del programa.';

create table if not exists laboratorio_busquedas (
  id          uuid primary key default uuid_generate_v4(),
  materia_id  uuid not null references materias(id) on delete cascade,
  consultas   text[] not null default '{}',
  leidos      int not null default 0,
  sospechosos int not null default 0,
  nuevos      int not null default 0,
  buscado_en  timestamptz not null default clock_timestamp()
);
create index if not exists laboratorio_busquedas_materia_idx on laboratorio_busquedas (materia_id, buscado_en desc);
comment on table  laboratorio_busquedas is 'Cada busqueda de laboratorios: que se le pregunto a GitHub y que salio.';
comment on column laboratorio_busquedas.id is 'Identificador.';
comment on column laboratorio_busquedas.materia_id is 'Materia.';
comment on column laboratorio_busquedas.consultas is 'Las palabras exactas que salieron hacia GitHub.';
comment on column laboratorio_busquedas.leidos is 'Repositorios de los que se leyo la descripcion.';
comment on column laboratorio_busquedas.sospechosos is 'Descartados porque empujan a bajar un paquete escondido.';
comment on column laboratorio_busquedas.nuevos is 'Cuantos quedaron propuestos.';
comment on column laboratorio_busquedas.buscado_en is 'Cuando.';


-- Los puntos que se practican. Una unidad sin puntos cuenta como uno.
create or replace function puntos_para_practicar(p_materia_id uuid)
returns table (id uuid, nombre text, de text, unidad int, orden int, cubierto boolean)
language sql stable
set search_path = public
as $$
  select p.id, p.nombre, u.nombre, p.unidad, p.orden,
         exists (select 1 from laboratorio_puntos lp join laboratorios l on l.id = lp.laboratorio_id
                 where lp.punto_id = p.id and l.estado <> 'descartado')
  from programa_puntos p
  join programa_puntos u on u.materia_id = p.materia_id and u.unidad = p.unidad and u.orden = 0
  where p.materia_id = p_materia_id
    and (p.orden > 0 or not exists (select 1 from programa_puntos h
                                    where h.materia_id = p.materia_id and h.unidad = p.unidad and h.orden > 0));
$$;
comment on function puntos_para_practicar is 'Puntos del programa de una materia y si ya tienen algun laboratorio.';


-- Lo que el agente necesita para buscar. p_herramientas: expresiones que
-- se cuentan en los materiales ("logisim", "nios"): las del curso son las
-- que salen en dos archivos o mas. Los titulos de los archivos no van:
-- pueden traer nombres de personas.
create or replace function pedido_laboratorios(p_materia_id uuid, p_herramientas text[] default '{}') returns jsonb
language sql stable
set search_path = public
as $$
  with puntos as (
    select * from puntos_para_practicar(p_materia_id) p order by p.unidad, p.orden limit 80
  ), textos as (
    select mt.id, c.texto from material_chunks c join materiales mt on mt.id = c.material_id
    where mt.materia_id = p_materia_id and mt.tipo <> 'evaluacion'
  ), usadas as (
    select h, count(distinct t.id) as n
    from unnest(p_herramientas) h join textos t on t.texto ~* ('\m' || h || '\M')
    group by h having count(distinct t.id) >= 2
    order by n desc limit 14
  )
  select jsonb_build_object(
    'materia_id', m.id, 'codigo', m.codigo, 'materia', m.nombre,
    'puntos', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'de', nullif(de, nombre), 'cubierto', cubierto) order by unidad, orden) from puntos), '[]'),
    'temas', coalesce((select jsonb_agg(x.nombre) from (select te.nombre from temas te where te.materia_id = m.id order by te.creado_en limit 60) x), '[]'),
    'herramientas', coalesce((select jsonb_agg(h order by n desc) from usadas), '[]'),
    'archivos', coalesce((select jsonb_object_agg(extension, n) from (
      select mt.extension, count(*) as n from materiales mt
      where mt.materia_id = m.id and mt.tipo = 'codigo' and mt.extension is not null group by 1) x), '{}'),
    'conocidos', coalesce((select jsonb_agg(l.url) from laboratorios l where l.materia_id = m.id), '[]'),
    -- Estas palabras no pueden salir del equipo en una busqueda.
    'privadas', (select coalesce(jsonb_agg(distinct w), '[]') from regexp_split_to_table(
      unaccent(lower(concat_ws(' ', m.profesor, m.codigo, m.nrc, 'uninorte'))), '[^a-z0-9]+') w where length(w) > 2))
  from materias m where m.id = p_materia_id;
$$;
comment on function pedido_laboratorios is 'Programa, herramientas y lo ya propuesto de una materia, para buscarle laboratorios.';


-- p = { consultas, leidos, sospechosos, laboratorios: [ {titulo, url, tipo, practica, motivo, necesita, avisos, licencia, estrellas, cambiado_en, pagina, puntos: [uuid]} ] }
-- Uno que ya estaba conserva su texto y su estado; solo se le ponen al dia las estrellas y la fecha.
create or replace function guardar_laboratorios(p_materia_id uuid, p jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_l jsonb; v_id uuid; v_nuevo boolean; v_nuevos int := 0; v_puntos uuid[];
begin
  for v_l in select x from jsonb_array_elements(coalesce(p -> 'laboratorios', '[]')) x loop
    continue when coalesce(v_l ->> 'url', '') !~* '^https?://[^\s]+$'
               or btrim(coalesce(v_l ->> 'titulo', '')) = '' or btrim(coalesce(v_l ->> 'practica', '')) = '';
    insert into laboratorios as l (materia_id, titulo, url, tipo, practica, motivo, necesita, avisos, licencia, estrellas, cambiado_en, pagina)
    values (p_materia_id, left(btrim(v_l ->> 'titulo'), 120), rtrim(v_l ->> 'url', '/'),
            case when v_l ->> 'tipo' in ('laboratorio', 'ejercicios', 'simulador', 'guia') then v_l ->> 'tipo' else 'laboratorio' end,
            left(btrim(v_l ->> 'practica'), 600), nullif(left(btrim(v_l ->> 'motivo'), 400), ''), nullif(left(btrim(v_l ->> 'necesita'), 300), ''),
            array(select left(a, 200) from jsonb_array_elements_text(coalesce(v_l -> 'avisos', '[]')) a),
            nullif(v_l ->> 'licencia', ''), (v_l ->> 'estrellas')::int, (v_l ->> 'cambiado_en')::date,
            case when v_l ->> 'pagina' ~* '^https?://[^\s]+$' then v_l ->> 'pagina' end)
    on conflict (materia_id, lower(url)) do update
      set estrellas = coalesce(excluded.estrellas, l.estrellas), cambiado_en = coalesce(excluded.cambiado_en, l.cambiado_en)
    returning l.id, (xmax = 0) into v_id, v_nuevo;
    continue when not v_nuevo;
    v_nuevos := v_nuevos + 1;
    select array_agg(x::uuid) into v_puntos from jsonb_array_elements_text(coalesce(v_l -> 'puntos', '[]')) x;
    insert into laboratorio_puntos (laboratorio_id, punto_id)
    select v_id, pp.id from programa_puntos pp where pp.materia_id = p_materia_id and pp.id = any (v_puntos)
    on conflict do nothing;
  end loop;

  insert into laboratorio_busquedas (materia_id, consultas, leidos, sospechosos, nuevos)
  values (p_materia_id, array(select jsonb_array_elements_text(coalesce(p -> 'consultas', '[]'))),
          coalesce((p ->> 'leidos')::int, 0), coalesce((p ->> 'sospechosos')::int, 0), v_nuevos);
  return jsonb_build_object('ok', true, 'nuevos', v_nuevos, 'mensaje', case v_nuevos
    when 0 then 'No encontré nada nuevo que valga la pena.' when 1 then 'Encontré un laboratorio.'
    else format('Encontré %s laboratorios.', v_nuevos) end);
end $$;
comment on function guardar_laboratorios is 'Guarda lo que encontro una busqueda, como propuestas, y deja constancia de que se pregunto.';


create or replace function laboratorios_de(p_materia_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  select jsonb_build_object(
    'programa', exists (select 1 from programa_puntos where materia_id = p_materia_id),
    'temas', exists (select 1 from temas where materia_id = p_materia_id),
    'busqueda', (select jsonb_build_object('consultas', b.consultas, 'leidos', b.leidos, 'sospechosos', b.sospechosos,
                                           'nuevos', b.nuevos, 'fecha', b.buscado_en)
                 from laboratorio_busquedas b where b.materia_id = p_materia_id order by b.buscado_en desc limit 1),
    'sin', coalesce((select jsonb_agg(p.nombre order by p.unidad, p.orden) from puntos_para_practicar(p_materia_id) p where not p.cubierto), '[]'),
    'laboratorios', coalesce((
      select jsonb_agg(to_jsonb(l) - 'materia_id' || jsonb_build_object('puntos', coalesce(x.puntos, '[]')) order by x.primero nulls last, l.creado_en, l.titulo)
      from laboratorios l
      left join lateral (
        select jsonb_agg(pp.nombre order by pp.unidad, pp.orden) as puntos, min(pp.unidad * 100 + pp.orden) as primero
        from laboratorio_puntos lp join programa_puntos pp on pp.id = lp.punto_id where lp.laboratorio_id = l.id) x on true
      where l.materia_id = p_materia_id), '[]'));
$$;
comment on function laboratorios_de is 'Los laboratorios de una materia en el orden del programa, y la ultima busqueda.';


create or replace function mover_laboratorio(p_id uuid, p_estado text) returns jsonb
language plpgsql
set search_path = public
as $$
begin
  if p_estado is null or p_estado not in ('propuesto', 'guardado', 'hecho', 'descartado') then
    return jsonb_build_object('ok', false, 'error', 'Un laboratorio se guarda, se marca como hecho o se descarta.');
  end if;
  update laboratorios set estado = p_estado, movido_en = now() where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese laboratorio.');
  end if;
  return jsonb_build_object('ok', true, 'mensaje', case p_estado
    when 'guardado' then 'Guardado.' when 'hecho' then 'Marcado como hecho.'
    when 'descartado' then 'Descartado: no lo vuelvo a proponer.' else 'De nuevo en propuestas.' end);
end $$;
comment on function mover_laboratorio is 'La decision del estudiante sobre un laboratorio.';
