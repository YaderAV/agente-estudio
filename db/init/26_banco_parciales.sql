-- =============================================================
-- 26. BANCO DE PARCIALES
-- =============================================================
-- Los ejercicios de los parciales y repasos que hay en la carpeta, uno por
-- fila, con su tema. Sirven para dos cosas: saber que temas salen mas y
-- practicar con lo que de verdad han puesto.
--
-- La carga automatica lee cada archivo una vez (servicios/cli/agente_cli.py)
-- y lo guarda con guardar_evaluacion(). Un ejercicio que sale en dos
-- parciales es una fila con dos fuentes; un archivo repetido cuenta una vez.
-- =============================================================


-- =============================================================
-- 1. TABLAS
-- =============================================================

create table if not exists evaluaciones_leidas (
  material_id uuid primary key references materiales(id) on delete cascade,
  clase       text not null,
  archivo_en  timestamptz not null,
  leido_por   text not null,
  leido_en    timestamptz not null default now(),
  constraint evaluacion_clase_valida check (clase in ('examen', 'repaso', 'solucion', 'no'))
);
comment on table  evaluaciones_leidas is 'Que es cada archivo de evaluacion que ya se leyo buscando ejercicios.';
comment on column evaluaciones_leidas.material_id is 'El archivo.';
comment on column evaluaciones_leidas.clase is 'examen, repaso (taller o practica), solucion (solo respuestas) o no (no trae ejercicios).';
comment on column evaluaciones_leidas.archivo_en is 'Version del archivo que se leyo: si cambia, se vuelve a leer.';
comment on column evaluaciones_leidas.leido_por is 'Modelo que lo leyo.';
comment on column evaluaciones_leidas.leido_en is 'Cuando se leyo.';

create table if not exists ejercicios (
  id          uuid primary key default uuid_generate_v4(),
  materia_id  uuid not null references materias(id) on delete cascade,
  tipo        text not null default 'abierta',
  concepto    text not null,
  contexto    text,
  enunciado   text not null,
  opciones    text[],
  correcta    smallint,
  solucion    text,
  solucion_de text,
  en_archivo  boolean not null default false,
  duda        text,
  temas_en    timestamptz,
  creado_en   timestamptz not null default now(),
  constraint ejercicio_tipo_valido check (tipo in ('opcion', 'abierta')),
  constraint ejercicio_opciones_validas check (
    (tipo = 'opcion' and cardinality(opciones) between 2 and 8 and (correcta is null or correcta between 1 and cardinality(opciones)))
    or (tipo = 'abierta' and opciones is null and correcta is null)),
  constraint ejercicio_solucion_valida check (
    (solucion_de is null) = (solucion is null and correcta is null)
    and (solucion_de is null or solucion_de in ('archivo', 'modelo')))
);
create index if not exists ejercicios_materia_idx on ejercicios (materia_id);
comment on table  ejercicios is 'Ejercicios reales de parciales y repasos, sin repetir.';
comment on column ejercicios.id is 'Identificador.';
comment on column ejercicios.materia_id is 'Materia.';
comment on column ejercicios.tipo is 'opcion o abierta.';
comment on column ejercicios.concepto is 'Que mide, en pocas palabras.';
comment on column ejercicios.contexto is 'Datos que comparte con otros del mismo parcial: el esquema, la tabla, la matriz.';
comment on column ejercicios.enunciado is 'Lo que se pide, como lo escribio el profesor.';
comment on column ejercicios.opciones is 'Opciones, en el orden del archivo.';
comment on column ejercicios.correcta is 'Posicion de la correcta en opciones, desde 1. Vacia si no se sabe.';
comment on column ejercicios.solucion is 'Solucion o explicacion.';
comment on column ejercicios.solucion_de is 'archivo: la traia el parcial o su solucionario. modelo: la escribio un modelo.';
comment on column ejercicios.en_archivo is 'No se puede resolver leyendo: necesita la figura del archivo u otra herramienta.';
comment on column ejercicios.duda is 'Por que no se practica: respuestas que se contradicen o que no se pudieron comprobar.';
comment on column ejercicios.temas_en is 'Cuando se le buscaron temas por ultima vez. Sin temas, se vuelve a intentar cuando la materia tenga nuevos.';
comment on column ejercicios.creado_en is 'Cuando entro al banco.';

create table if not exists ejercicio_fuentes (
  id           uuid primary key default uuid_generate_v4(),
  ejercicio_id uuid not null references ejercicios(id) on delete cascade,
  material_id  uuid not null references materiales(id) on delete cascade,
  pagina       int,
  numero       text,
  valor        numeric
);
create index if not exists ejercicio_fuentes_ejercicio_idx on ejercicio_fuentes (ejercicio_id);
create index if not exists ejercicio_fuentes_material_idx on ejercicio_fuentes (material_id);
comment on table  ejercicio_fuentes is 'En que archivos sale cada ejercicio.';
comment on column ejercicio_fuentes.id is 'Identificador.';
comment on column ejercicio_fuentes.ejercicio_id is 'El ejercicio.';
comment on column ejercicio_fuentes.material_id is 'El archivo donde sale.';
comment on column ejercicio_fuentes.pagina is 'Pagina.';
comment on column ejercicio_fuentes.numero is 'Numero del ejercicio en ese archivo: 3, 2b.';
comment on column ejercicio_fuentes.valor is 'Puntos que valia, si lo dice.';

create table if not exists ejercicio_temas (
  ejercicio_id uuid not null references ejercicios(id) on delete cascade,
  tema_id      uuid not null references temas(id) on delete cascade,
  orden        smallint not null default 1,
  primary key (ejercicio_id, tema_id)
);
create index if not exists ejercicio_temas_tema_idx on ejercicio_temas (tema_id);
comment on table  ejercicio_temas is 'Temas que hacen falta para resolver un ejercicio.';
comment on column ejercicio_temas.ejercicio_id is 'El ejercicio.';
comment on column ejercicio_temas.tema_id is 'El tema.';
comment on column ejercicio_temas.orden is '1 es el principal.';

-- Una pregunta de practica que salio del banco.
alter table preguntas add column if not exists ejercicio_id uuid references ejercicios(id) on delete set null;
create index if not exists preguntas_ejercicio_idx on preguntas (ejercicio_id) where ejercicio_id is not null;
comment on column preguntas.ejercicio_id is 'El ejercicio real del que salio, si es del banco de parciales.';


-- =============================================================
-- 2. GUARDAR LO QUE SE LEYO
-- =============================================================

create or replace function llano(p text) returns text
language sql stable
set search_path = public
as $$ select btrim(regexp_replace(lower(unaccent(coalesce(p, ''))), '[^a-z0-9]+', ' ', 'g')) $$;
comment on function llano is 'Un texto en minusculas, sin tildes ni signos, para comparar.';


-- Si dos enunciados son el mismo ejercicio escrito casi igual. Se parecen
-- mucho, traen los mismos numeros en el mismo orden y ninguna palabra del
-- mas corto falta en el otro ni sale otro numero de veces: "la mascara de
-- Argentina" y "la de Colombia", con la misma lista de paises, son dos.
create or replace function mismo_enunciado(a text, b text) returns boolean
language sql stable
set search_path = public
as $$
  with x as (select case when length(llano(a)) <= length(llano(b)) then llano(a) else llano(b) end as c,
                    case when length(llano(a)) <= length(llano(b)) then llano(b) else llano(a) end as l)
  select x.c = x.l or (
    similarity(x.c, x.l) > 0.6
    and array(select m[1] from regexp_matches(x.c, '\d+', 'g') m) = array(select m[1] from regexp_matches(x.l, '\d+', 'g') m)
    and (select count(*) from regexp_matches(x.c, '\mno\M', 'g')) = (select count(*) from regexp_matches(x.l, '\mno\M', 'g'))
    and not exists (select 1 from regexp_split_to_table(x.c, ' ') w where length(w) >= 4 and w !~ '\d' and word_similarity(w, x.l) < 0.5)
    and not exists (select 1 from (select w, count(*) n from regexp_split_to_table(x.c, ' ') w where length(w) >= 4 group by w) i
                    join (select w, count(*) n from regexp_split_to_table(x.l, ' ') w group by w) j using (w) where i.n <> j.n))
  from x;
$$;
comment on function mismo_enunciado is 'Si dos enunciados son el mismo ejercicio, aunque uno venga con erratas.';


-- p = { clase, archivo_en, leido_por, ejercicios: [ { tipo, concepto, contexto,
-- enunciado, opciones, correcta, solucion, solucion_de, en_archivo, duda, pagina,
-- numero, valor, temas: [tema_id] } ] }. Volver a leer un archivo reemplaza lo que
-- habia salido de el, sin perder las soluciones ni lo ya practicado.
create or replace function guardar_evaluacion(p_material_id uuid, p jsonb) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_materia uuid; e jsonb; x ejercicios; v_ops text[]; v_ok smallint; v_corto boolean; v_nuevos int := 0; v_ya int := 0;
begin
  select materia_id into v_materia from materiales where id = p_material_id for update;
  if v_materia is null then
    return jsonb_build_object('ok', false, 'error', 'Ese archivo no es de ninguna materia.');
  end if;
  insert into evaluaciones_leidas (material_id, clase, archivo_en, leido_por, leido_en)
  values (p_material_id, p ->> 'clase', (p ->> 'archivo_en')::timestamptz, p ->> 'leido_por', now())
  on conflict (material_id) do update
    set clase = excluded.clase, archivo_en = excluded.archivo_en, leido_por = excluded.leido_por, leido_en = now();
  delete from ejercicio_fuentes where material_id = p_material_id;

  for e in select * from jsonb_array_elements(case when p ->> 'clase' = 'no' then '[]' else coalesce(p -> 'ejercicios', '[]') end) loop
    v_ops := case when e ->> 'tipo' = 'opcion' then array(select jsonb_array_elements_text(e -> 'opciones')) end;
    v_ok := (e ->> 'correcta')::smallint;
    -- Con un enunciado corto ("cuantas palabras tiene?") lo que distingue es el contexto.
    v_corto := array_length(regexp_split_to_array(llano(e ->> 'enunciado'), ' '), 1) < 15;
    select b.* into x from ejercicios b
    where b.materia_id = v_materia and b.tipo = e ->> 'tipo'
      and mismo_enunciado(b.enunciado, e ->> 'enunciado')
      and (not v_corto or mismo_enunciado(coalesce(b.contexto, ''), coalesce(e ->> 'contexto', '')))
      and (b.correcta is null or v_ok is null or llano(b.opciones[b.correcta]) = llano(v_ops[v_ok])
           or (similarity(llano(b.opciones[b.correcta]), llano(v_ops[v_ok])) > 0.5
               and regexp_replace(b.opciones[b.correcta], '\D', '', 'g') = regexp_replace(v_ops[v_ok], '\D', '', 'g')))
      and (b.tipo = 'abierta' or similarity(llano(array_to_string(b.opciones, ' ')), llano(array_to_string(v_ops, ' '))) > 0.5)
    order by similarity(llano(b.enunciado), llano(e ->> 'enunciado')) desc, b.creado_en limit 1;

    if x.id is null then
      insert into ejercicios (materia_id, tipo, concepto, contexto, enunciado, opciones, correcta, solucion, solucion_de, en_archivo, duda, temas_en)
      values (v_materia, e ->> 'tipo', left(btrim(e ->> 'concepto'), 160), nullif(btrim(e ->> 'contexto'), ''), btrim(e ->> 'enunciado'),
              v_ops, v_ok, nullif(btrim(e ->> 'solucion'), ''),
              case when v_ok is not null or btrim(e ->> 'solucion') <> '' then coalesce(e ->> 'solucion_de', 'modelo') end,
              coalesce((e ->> 'en_archivo')::boolean, false), nullif(e ->> 'duda', ''), now())
      returning * into x;
      v_nuevos := v_nuevos + 1;
    else
      v_ya := v_ya + 1;
      -- Lo que trae el archivo del profesor le gana a lo que escribio un modelo.
      if (v_ok is not null or btrim(e ->> 'solucion') <> '')
         and (x.solucion_de is null or (x.solucion_de = 'modelo' and e ->> 'solucion_de' = 'archivo')) then
        update ejercicios set solucion_de = coalesce(e ->> 'solucion_de', 'modelo'), solucion = coalesce(nullif(btrim(e ->> 'solucion'), ''), solucion),
          duda = null, correcta = case when tipo = 'opcion' then coalesce(
            (select o.i from unnest(x.opciones) with ordinality as o(t, i) where v_ok is not null
             order by similarity(llano(o.t), llano(v_ops[v_ok])) desc, o.i limit 1), correcta) end
        where id = x.id;
      end if;
    end if;

    insert into ejercicio_fuentes (ejercicio_id, material_id, pagina, numero, valor)
    values (x.id, p_material_id, (e ->> 'pagina')::int, nullif(e ->> 'numero', ''), (e ->> 'valor')::numeric);
    if not exists (select 1 from ejercicio_temas where ejercicio_id = x.id) then
      insert into ejercicio_temas (ejercicio_id, tema_id, orden)
      select x.id, t.id, k.i from jsonb_array_elements_text(coalesce(e -> 'temas', '[]')) with ordinality as k(id, i)
      join temas t on t.id::text = k.id and t.materia_id = v_materia
      order by k.i limit 3 on conflict do nothing;
    end if;
  end loop;

  delete from ejercicios b where b.materia_id = v_materia and not exists (select 1 from ejercicio_fuentes f where f.ejercicio_id = b.id);
  perform pesar_temas(v_materia);
  return jsonb_build_object('ok', true, 'nuevos', v_nuevos, 'ya_estaban', v_ya, 'mensaje',
    case when p ->> 'clase' = 'no' then 'no trae ejercicios'
         else format('%s ejercicios nuevos, %s que ya estaban', v_nuevos, v_ya) end);
end $$;
comment on function guardar_evaluacion is 'Guarda los ejercicios de un parcial, repaso o solucionario, uniendo los que ya estaban.';


-- =============================================================
-- 3. QUE SALE MAS
-- =============================================================

-- Un archivo que trae casi lo mismo que otro mas completo no es otro
-- parcial: es una copia (el mismo PDF escaneado dos veces).
create or replace view v_evaluaciones as
with f as (
  select distinct f.material_id, f.ejercicio_id from ejercicio_fuentes f
), n as (
  select material_id, count(*) as n from f group by material_id
)
select l.material_id, m.materia_id, m.titulo, m.corte, l.clase, coalesce(n.n, 0)::int as ejercicios,
       (select o.material_id
        from evaluaciones_leidas o
        join materiales mo on mo.id = o.material_id and mo.materia_id = m.materia_id
        join n no on no.material_id = o.material_id
        cross join lateral (select count(*) as c from f a join f b on b.ejercicio_id = a.ejercicio_id
                            where a.material_id = l.material_id and b.material_id = o.material_id) j
        where o.clase = l.clase and o.material_id <> l.material_id and j.c >= 3 and j.c >= 0.9 * n.n
          and (no.n, o.material_id) > (n.n, l.material_id)
        order by no.n desc, o.material_id desc limit 1) as copia_de
from evaluaciones_leidas l
join materiales m on m.id = l.material_id
left join n on n.material_id = l.material_id
where l.clase <> 'no';
comment on view v_evaluaciones is 'Cada parcial, repaso o solucionario leido, cuantos ejercicios trae y si es copia de otro.';


-- Cuanto pesa cada tema en los parciales de cada corte: la parte del examen
-- que le toca (por puntos si los dice), promediada entre los que hay. Un
-- taller de repaso cuenta la mitad. p_sin: archivos que no se miran.
create or replace function temas_de_parciales(p_materia_id uuid, p_sin uuid[] default '{}')
returns table (corte text, tema_id uuid, peso numeric, examenes int, de int, repasos int, de_repasos int, ejercicios int)
language sql stable
set search_path = public
as $$
  with d as (
    select v.material_id, v.corte, v.clase, case v.clase when 'examen' then 1.0 else 0.5 end as cuenta
    from v_evaluaciones v
    where v.materia_id = p_materia_id and v.clase in ('examen', 'repaso') and v.copia_de is null and v.material_id <> all (p_sin)
  ), i as (
    select d.*, f.ejercicio_id, f.valor, bool_and(f.valor is not null) over (partition by d.material_id) as con_valor,
           -- "2a" y "2b" son un solo punto del parcial.
           count(*) over (partition by d.material_id, case when f.numero ~ '^\s*\d+\s*[.)-]?\s*[a-zA-Z]' then substring(f.numero from '\d+') else f.id::text end) as partes
    from d join ejercicio_fuentes f on f.material_id = d.material_id
  ), t as (
    select i.material_id, i.corte, i.clase, i.cuenta, i.ejercicio_id, et.tema_id,
           case when i.con_valor then i.valor else 1.0 / i.partes end
             * (case et.orden when 1 then 1.0 else 0.5 end) / sum(case et.orden when 1 then 1.0 else 0.5 end) over (partition by i.material_id, i.ejercicio_id) as parte
    from i join ejercicio_temas et on et.ejercicio_id = i.ejercicio_id
  ), s as (
    select t.*, sum(parte) over (partition by material_id) as total from t
  ), c as (
    select corte, sum(cuenta) as cuenta, count(*) filter (where clase = 'examen') as ex, count(*) filter (where clase = 'repaso') as re
    from (select distinct material_id, corte, clase, cuenta from s) u group by corte
  )
  select s.corte, s.tema_id, (sum(s.cuenta * s.parte / nullif(s.total, 0)) / c.cuenta)::numeric(6,4),
         count(distinct s.material_id) filter (where s.clase = 'examen')::int, c.ex::int,
         count(distinct s.material_id) filter (where s.clase = 'repaso')::int, c.re::int, count(distinct s.ejercicio_id)::int
  from s join c on c.corte is not distinct from s.corte
  group by s.corte, s.tema_id, c.cuenta, c.ex, c.re;
$$;
comment on function temas_de_parciales is 'Que parte de los parciales de cada corte se lleva cada tema, y en cuantos ha salido.';


-- Lo deja en temas.peso_parcial, para el plan y la sesion guiada. El mayor de
-- los cortes: dentro de un parcial solo se comparan los temas que entran en el.
create or replace function pesar_temas(p_materia_id uuid) returns void
language sql
set search_path = public
as $$
  update temas t set peso_parcial = coalesce(x.peso, 0)
  from temas o left join (select tema_id, max(peso) as peso from temas_de_parciales(p_materia_id) group by tema_id) x on x.tema_id = o.id
  where o.id = t.id and t.materia_id = p_materia_id and t.peso_parcial is distinct from coalesce(x.peso, 0);
$$;
comment on function pesar_temas is 'Actualiza cuanto ha pesado cada tema en los parciales viejos de la materia.';


-- =============================================================
-- 4. LO QUE FALTA POR LEER
-- =============================================================

-- Archivos de evaluacion que no se han leido, o que cambiaron; los mas cortos
-- primero. Los apuntes de una clase ("Clase09_... PARCIAL") no son un parcial.
create or replace function evaluaciones_por_leer()
returns table (material_id uuid, materia_id uuid, codigo text, materia text, titulo text, archivo_en timestamptz)
language sql stable
set search_path = public
as $$
  select mt.id, m.id, m.codigo, m.nombre, mt.titulo, coalesce(l.modificado_en, 'epoch')
  from materiales mt
  join materias m on m.id = mt.materia_id
  join semestres s on s.id = m.semestre_id and s.activo
  join material_lecturas l on l.material_id = mt.id and l.palabras between 40 and 9000
  left join evaluaciones_leidas e on e.material_id = mt.id
  where mt.tipo = 'evaluacion' and mt.titulo !~* '^clase[ _-]*\d' and e.archivo_en is distinct from coalesce(l.modificado_en, 'epoch')
  order by l.palabras, mt.titulo;
$$;
comment on function evaluaciones_por_leer is 'Parciales y repasos de la carpeta que aun no estan en el banco.';


-- Los que ningun archivo resuelve. Se espera a leer toda la carpeta de la
-- materia: el solucionario puede venir despues que el parcial.
create or replace function ejercicios_sin_solucion()
returns table (id uuid, materia_id uuid, codigo text, materia text, concepto text, contexto text, enunciado text, opciones text[])
language sql stable
set search_path = public
as $$
  select e.id, m.id, m.codigo, m.nombre, e.concepto, e.contexto, e.enunciado, e.opciones
  from ejercicios e
  join materias m on m.id = e.materia_id
  join semestres s on s.id = m.semestre_id and s.activo
  where e.solucion_de is null and e.duda is null and not e.en_archivo
    and not exists (select 1 from evaluaciones_por_leer() l where l.materia_id = m.id)
  order by m.codigo, e.contexto nulls last, e.creado_en, e.id;
$$;
comment on function ejercicios_sin_solucion is 'Ejercicios del banco que el modelo debe resolver.';


create or replace function solucionar_ejercicio(p_id uuid, p_correcta int, p_solucion text, p_duda text default null) returns void
language sql
set search_path = public
as $$
  update ejercicios set correcta = p_correcta, solucion = p_solucion, duda = p_duda,
    solucion_de = case when p_solucion is not null then 'modelo' end
  where id = p_id and solucion_de is null;
$$;
comment on function solucionar_ejercicio is 'Guarda la solucion que escribio un modelo, o la duda si no la tuvo clara.';


-- Ejercicios sin tema de materias que ya tienen temas nuevos: un parcial
-- viejo puede llegar antes que la primera clase.
create or replace function ejercicios_sin_tema()
returns table (id uuid, materia_id uuid, codigo text, materia text, concepto text, enunciado text)
language sql stable
set search_path = public
as $$
  select e.id, m.id, m.codigo, m.nombre, e.concepto, e.enunciado
  from ejercicios e
  join materias m on m.id = e.materia_id
  join semestres s on s.id = m.semestre_id and s.activo
  where not exists (select 1 from ejercicio_temas x where x.ejercicio_id = e.id)
    and exists (select 1 from temas t where t.materia_id = m.id and t.creado_en > coalesce(e.temas_en, 'epoch'))
  order by m.codigo, e.creado_en, e.id;
$$;
comment on function ejercicios_sin_tema is 'Ejercicios del banco a los que toca buscarles tema otra vez.';


create or replace function enlazar_ejercicio(p_id uuid, p_temas uuid[]) returns void
language plpgsql
set search_path = public
as $$
declare v_materia uuid;
begin
  update ejercicios set temas_en = now() where id = p_id returning materia_id into v_materia;
  insert into ejercicio_temas (ejercicio_id, tema_id, orden)
  select p_id, t.id, k.i from unnest(p_temas) with ordinality as k(id, i) join temas t on t.id = k.id and t.materia_id = v_materia
  where k.i <= 3 on conflict do nothing;
  if cardinality(p_temas) > 0 then perform pesar_temas(v_materia); end if;
end $$;
comment on function enlazar_ejercicio is 'Los temas de un ejercicio, el principal primero.';


-- =============================================================
-- 5. PRACTICAR
-- =============================================================

-- Se puede practicar lo que se resuelve leyendo y tiene con que corregirse.
create or replace view v_ejercicios as
select e.*, e.solucion_de is not null and not e.en_archivo and e.duda is null as practicable,
       u.en as ultima_vez, u.acierto and coalesce(u.confianza, 1) > 1 as sabe,
       (select tema_id from ejercicio_temas t where t.ejercicio_id = e.id order by orden limit 1) as tema_id
from ejercicios e
left join lateral (select p.respondida_en as en, p.acierto, p.confianza from preguntas p
                   where p.ejercicio_id = e.id and p.respondida_en is not null order by p.respondida_en desc limit 1) u on true
-- Si quitan el archivo de la carpeta, sus ejercicios dejan de salir.
where exists (select 1 from ejercicio_fuentes f where f.ejercicio_id = e.id);
comment on view v_ejercicios is 'El banco, con lo que se puede practicar y como te fue la ultima vez.';


-- Arma una practica con ejercicios reales, sin llamar a ningun modelo. De un
-- parcial (p_material) salen todos y en su orden; si no, se eligen: primero los
-- que no has hecho o fallaste hace dias, y entre esos, con mas probabilidad los
-- de temas que mas salen y peor dominas. p_problemas: solo los de desarrollo.
-- p_sin: el que acabas de ver resuelto.
create or replace function quiz_de_banco(p_materia_id uuid, p_corte text default null, p_tema uuid default null,
                                         p_material uuid default null, p_n int default 8,
                                         p_problemas boolean default false, p_sin uuid default null) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_preguntas jsonb; v_titulo text; v_ids uuid[];
begin
  select array_agg(x.id) into v_ids from (
    select v.id
    from v_ejercicios v
    left join v_dominio_temas d on d.tema_id = v.tema_id
    left join temas t on t.id = v.tema_id
    where v.materia_id = p_materia_id and v.practicable and (not p_problemas or v.tipo = 'abierta') and v.id is distinct from p_sin
      and (p_tema is null or exists (select 1 from ejercicio_temas x where x.ejercicio_id = v.id and x.tema_id = p_tema))
      and (p_material is null and p_corte is null
           or exists (select 1 from ejercicio_fuentes f join materiales m on m.id = f.material_id
                      where f.ejercicio_id = v.id and (p_material is null or f.material_id = p_material) and (p_corte is null or m.corte = p_corte)))
    order by v.ultima_vez is not null and (v.sabe or v.ultima_vez > now() - interval '2 days'),
             -ln(1 - random()) / ((0.02 + coalesce(t.peso_parcial, 0)) * (1.2 - coalesce(d.dominio, 0)::numeric / 100))
    limit case when p_material is null then least(greatest(p_n, 1), 20) else 60 end) x;
  if v_ids is null then
    return jsonb_build_object('ok', false, 'error', 'Ahí no hay ejercicios que se puedan practicar aquí.');
  end if;

  -- Los que comparten datos van seguidos, como en el parcial.
  select jsonb_agg(jsonb_build_object(
      'tipo', e.tipo, 'tema_id', coalesce(p_tema, e.tema_id), 'concepto', e.concepto, 'ejercicio_id', e.id, 'solucion_de', e.solucion_de,
      'enunciado', concat_ws(E'\n\n', e.contexto, e.enunciado),
      'solucion', coalesce(e.solucion, 'La respuesta es: ' || e.opciones[e.correcta]),
      'opciones', case when e.tipo = 'opcion' then (select jsonb_agg(o.t order by o.i <> e.correcta, o.i) from unnest(e.opciones) with ordinality as o(t, i)) end,
      'fuente', concat_ws(', ', f.titulo, 'página ' || f.pagina, 'punto ' || f.numero) || case when f.veces > 1 then format(' (ha salido en %s)', f.veces) else '' end,
      'fuente_material', f.material_id, 'fuente_pagina', f.pagina) order by f.titulo, f.pagina, length(f.numero), f.numero, e.creado_en) into v_preguntas
  from v_ejercicios e
  cross join lateral (
    select m.titulo, f.material_id, f.pagina, f.numero,
           (select count(distinct g.material_id) from ejercicio_fuentes g join v_evaluaciones x on x.material_id = g.material_id
            where g.ejercicio_id = e.id and x.copia_de is null and x.clase <> 'solucion') as veces
    from ejercicio_fuentes f join materiales m on m.id = f.material_id join evaluaciones_leidas l on l.material_id = m.id
    where f.ejercicio_id = e.id
    order by f.material_id is not distinct from p_material desc, l.clase = 'solucion', l.clase, m.titulo, f.pagina limit 1) f
  where e.id = any (v_ids);

  v_titulo := case when p_material is not null then (select titulo from materiales where id = p_material)
                   when p_tema is not null then 'De parciales: ' || (select nombre from temas where id = p_tema)
                   when p_corte is not null then 'De parciales: ' || split_part(p_corte, ' - ', 1)
                   else 'De parciales' end;
  return guardar_quiz(jsonb_build_object('materia_id', p_materia_id, 'tema_id', p_tema, 'tipo', 'banco', 'titulo', v_titulo, 'preguntas', v_preguntas));
end $$;
comment on function quiz_de_banco is 'Crea una practica con ejercicios reales de parciales viejos.';


-- La pestana Parciales de una materia.
create or replace function banco_de(p_materia_id uuid) returns jsonb
language sql stable
set search_path = public
as $$
  with e as materialized (select * from v_ejercicios where materia_id = p_materia_id),
  v as materialized (select * from v_evaluaciones where materia_id = p_materia_id),
  t as (
    select p.*, te.nombre, round(d.dominio::numeric) as dominio, d.clases
    from temas_de_parciales(p_materia_id) p join temas te on te.id = p.tema_id left join v_dominio_temas d on d.tema_id = te.id
  )
  select jsonb_build_object(
    'ejercicios', (select count(*) from e), 'practicables', (select count(*) from e where practicable),
    'hechos', (select count(*) from e where ultima_vez is not null), 'sabe', (select count(*) from e where sabe),
    'sin_tema', (select count(*) from e where tema_id is null),
    'por_leer', (select count(*) from evaluaciones_por_leer() x where x.materia_id = p_materia_id),
    'fallidos', (select coalesce(jsonb_agg(m.titulo order by m.titulo), '[]') from evaluaciones_leidas l join materiales m on m.id = l.material_id
                 where m.materia_id = p_materia_id and l.leido_por = 'no se pudo leer'),
    'cortes', (select coalesce(jsonb_agg(jsonb_build_object(
        'corte', c.corte, 'examenes', c.ex, 'repasos', c.re,
        'practicables', (select count(distinct e.id) from e join ejercicio_fuentes f on f.ejercicio_id = e.id join materiales m on m.id = f.material_id
                         where e.practicable and m.corte is not distinct from c.corte),
        'temas', (select coalesce(jsonb_agg(jsonb_build_object('id', t.tema_id, 'tema', t.nombre, 'peso', t.peso, 'examenes', t.examenes, 'repasos', t.repasos,
                    'ejercicios', t.ejercicios, 'dominio', t.dominio, 'clases', t.clases,
                    'practicables', (select count(*) from e where e.practicable and exists (select 1 from ejercicio_temas x where x.ejercicio_id = e.id and x.tema_id = t.tema_id)))
                    order by t.peso desc, t.nombre), '[]') from t where t.corte is not distinct from c.corte)) order by c.corte nulls last), '[]')
      from (select corte, count(*) filter (where clase = 'examen') as ex, count(*) filter (where clase = 'repaso') as re
            from v where clase in ('examen', 'repaso') and copia_de is null group by corte) c),
    'archivos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', v.material_id, 'titulo', v.titulo, 'corte', v.corte, 'clase', v.clase,
        'ejercicios', (select jsonb_agg(jsonb_build_object('concepto', e.concepto, 'tema', te.nombre, 'numero', f.numero, 'pagina', f.pagina,
                         'practicable', e.practicable, 'en_archivo', e.en_archivo, 'duda', e.duda, 'sabe', e.sabe) order by f.pagina, length(f.numero), f.numero, e.creado_en)
                       from ejercicio_fuentes f join e on e.id = f.ejercicio_id left join temas te on te.id = e.tema_id where f.material_id = v.material_id))
        order by v.corte nulls last, v.clase, v.titulo), '[]')
      from v where v.copia_de is null and v.clase <> 'solucion' and v.ejercicios > 0));
$$;
comment on function banco_de is 'Que sale mas en los parciales de una materia, como va cada tema y que hay para practicar.';
