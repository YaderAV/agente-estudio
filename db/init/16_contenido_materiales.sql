-- =============================================================
-- CONTENIDO DE LOS MATERIALES: lo que dicen, no solo como se llaman
-- =============================================================
-- La cli lee diapositivas, talleres, parciales y lecturas (con OCR lo
-- que es imagen), los trocea por pagina y guarda aqui los fragmentos
-- con su vector. Con eso se busca "que decia la diapositiva sobre X"
-- y se arman quices con el estilo de los parciales viejos.
-- =============================================================

-- Una fila por archivo leido. Si el archivo cambia (tamano o fecha) o
-- mejora el lector (version), se vuelve a leer.
create table if not exists material_lecturas (
  material_id   uuid primary key references materiales(id) on delete cascade,
  estado        text not null,
  error         text,
  version       int  not null,
  tamano_bytes  bigint not null,
  modificado_en timestamptz not null,          -- fecha del archivo en disco
  paginas       int not null default 0,
  paginas_ocr   int not null default 0,
  palabras      int not null default 0,
  leido_en      timestamptz not null default now(),

  constraint lectura_estado_valido check (estado in ('lista', 'sin_texto', 'error'))
);

create table if not exists material_chunks (
  id          uuid primary key default uuid_generate_v4(),
  material_id uuid not null references material_lecturas(material_id) on delete cascade,
  orden       int  not null,
  pagina      int,                             -- pagina, diapositiva u hoja; null si no hay
  pagina_fin  int,
  texto       text not null,
  embedding   vector(384) not null,
  tsv         tsvector generated always as (to_tsvector('spanish'::regconfig, texto)) stored,

  constraint material_chunk_orden_unico unique (material_id, orden)
);

create index if not exists material_chunks_embedding_idx
  on material_chunks using hnsw (embedding vector_cosine_ops) with (m = 16, ef_construction = 64);
create index if not exists material_chunks_tsv_idx on material_chunks using gin (tsv);


-- Reemplaza lo leido de un material. p_chunks:
--   [{"pagina": 3, "pagina_fin": 4, "texto": "...", "embedding": "[0.1,...]"}]
create or replace function guardar_lectura(
  p_material_id uuid,
  p_version     int,
  p_tamano      bigint,
  p_modificado  timestamptz,
  p_paginas     int   default 0,
  p_paginas_ocr int   default 0,
  p_chunks      jsonb default '[]',
  p_error       text  default null
) returns int
language plpgsql
set search_path = public
as $$
declare
  v_n int := jsonb_array_length(coalesce(p_chunks, '[]'));
begin
  delete from material_lecturas where material_id = p_material_id;
  insert into material_lecturas (material_id, estado, error, version, tamano_bytes,
                                 modificado_en, paginas, paginas_ocr, palabras)
  values (p_material_id,
          case when p_error is not null then 'error' when v_n = 0 then 'sin_texto' else 'lista' end,
          left(p_error, 500), p_version, p_tamano, p_modificado, p_paginas, p_paginas_ocr,
          (select coalesce(sum(array_length(regexp_split_to_array(btrim(c ->> 'texto'), '\s+'), 1)), 0)
             from jsonb_array_elements(coalesce(p_chunks, '[]')) c));

  insert into material_chunks (material_id, orden, pagina, pagina_fin, texto, embedding)
  select p_material_id, c.n, (c.v ->> 'pagina')::int, (c.v ->> 'pagina_fin')::int,
         c.v ->> 'texto', (c.v ->> 'embedding')::vector
  from jsonb_array_elements(coalesce(p_chunks, '[]')) with ordinality as c(v, n);
  return v_n;
end $$;


-- Busqueda hibrida (vectores + texto, Reciprocal Rank Fusion) en el
-- contenido de los materiales. El mismo archivo suele estar en dos
-- carpetas: un fragmento repetido sale una sola vez.
create or replace function buscar_en_materiales(
  p_query      text,
  p_embedding  vector(384) default null,
  p_materia_id uuid default null,
  p_tipo       text default null,
  p_limite     int  default 8
)
returns table (
  chunk_id    uuid,
  material_id uuid,
  titulo      text,
  tipo        text,
  corte       text,
  extension   text,
  codigo      text,
  materia     text,
  pagina      int,
  pagina_fin  int,
  texto       text,
  score       real
)
language plpgsql stable
set search_path = public
set hnsw.ef_search = 100
set hnsw.iterative_scan = relaxed_order
as $$
#variable_conflict use_column
declare
  v_q    tsquery;
  v_term tsquery[];
  v_idf  real[];
begin
  -- Fuera las palabras comunes en clase. Una que nunca se dijo en clase
  -- es rara de verdad: pesa como la mas rara.
  select array_agg(quote_literal(l.lexema)::tsquery),
         array_agg(coalesce(x.idf, (select max(idf) from mv_lexemas), 1)::real),
         string_agg(quote_literal(l.lexema), ' | ')::tsquery
    into v_term, v_idf, v_q
  from unnest(tsvector_to_array(to_tsvector('spanish', coalesce(p_query, '')))) as l(lexema)
  left join mv_lexemas x on x.lexema = l.lexema
  where not coalesce(x.comun, false);

  return query
  with vec as (
    select s.id, row_number() over () as rk
    from (select c.id
          from material_chunks c
          join materiales mt on mt.id = c.material_id
          where p_embedding is not null
            and (p_materia_id is null or mt.materia_id = p_materia_id)
            and (p_tipo is null or mt.tipo = p_tipo)
          order by c.embedding <=> p_embedding
          limit 60) s
  ),
  fts as (
    select s.id, row_number() over () as rk
    from (select c.id
          from material_chunks c
          join materiales mt on mt.id = c.material_id
          where v_q is not null and c.tsv @@ v_q
            and (p_materia_id is null or mt.materia_id = p_materia_id)
            and (p_tipo is null or mt.tipo = p_tipo)
          order by (select coalesce(sum(w.idf), 0)
                    from unnest(v_term, v_idf) as w(termino, idf)
                    where c.tsv @@ w.termino) desc,
                   ts_rank_cd(c.tsv, v_q) desc
          limit 60) s
  ),
  fusion as (
    select coalesce(v.id, f.id) as id,
           (coalesce(1.0 / (60 + v.rk), 0) + coalesce(1.0 / (60 + f.rk), 0))::real as puntaje
    from vec v full join fts f on f.id = v.id
  ),
  unicos as (
    select distinct on (md5(c.texto)) c.id, fu.puntaje
    from fusion fu join material_chunks c on c.id = fu.id
    order by md5(c.texto), fu.puntaje desc, c.id
  )
  select c.id, mt.id, mt.titulo, mt.tipo, mt.corte, mt.extension, m.codigo,
         coalesce(m.nombre, 'Sin materia'), c.pagina, c.pagina_fin, c.texto, u.puntaje
  from unicos u
  join material_chunks c on c.id = u.id
  join materiales mt on mt.id = c.material_id
  left join materias m on m.id = mt.materia_id
  order by u.puntaje desc, c.id
  limit p_limite;
end $$;

comment on table material_lecturas is 'Una fila por material cuyo contenido ya se leyo: cuantas paginas, cuantas por OCR y si fallo.';
comment on table material_chunks is 'Fragmentos del contenido de los materiales, con su pagina, su vector y su tsvector.';
comment on function guardar_lectura is 'Reemplaza el contenido leido de un material y sus fragmentos.';
comment on function buscar_en_materiales is 'Busqueda hibrida en el contenido de diapositivas, talleres, parciales y lecturas, con la pagina. Un fragmento repetido en varios archivos sale una vez.';
