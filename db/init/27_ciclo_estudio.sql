-- =============================================================
-- 27. EL CICLO DE ESTUDIO
-- =============================================================
-- En ingenieria se aprende resolviendo. El orden sale de lo que esta medido
-- (las fuentes, en docs/interfaz.md):
--
--   entiende   un ejercicio resuelto, explicandose cada paso antes de verlo
--   resuelve   uno parecido, sin mirar, en papel si hace falta
--   mezcla     de varios temas a la vez, para aprender a reconocer cual es
--   simula     en las condiciones del parcial, cuando ya esta cerca
--   corrige    lo que fallaste, otro dia
--
-- Los ejercicios son los del banco (26_banco_parciales.sql). Nada de esto
-- llama a un modelo.
-- =============================================================


-- Un ejercicio ya resuelto para estudiarlo por pasos: del tema que pidas o,
-- si no, del que mas sale y aun no tienes ganado. Deja por fuera los que
-- acabas de ver (p_sin) y cuenta cuantos parecidos quedan para hacer solo.
create or replace function ejemplo_de_banco(p_materia_id uuid, p_tema uuid default null, p_sin uuid[] default '{}') returns jsonb
language sql stable
set search_path = public
as $$
  with e as materialized (
    select v.*, coalesce(p_tema, v.tema_id) as de_tema from v_ejercicios v
    where v.materia_id = p_materia_id and v.practicable and v.tipo = 'abierta' and v.tema_id is not null
      and (p_tema is null or exists (select 1 from ejercicio_temas x where x.ejercicio_id = v.id and x.tema_id = p_tema))
  ), x as (
    select e.*, t.nombre as tema, n.parecidos
    from e join temas t on t.id = e.de_tema
    left join estado_temas(p_materia_id) g on g.tema_id = e.de_tema
    cross join lateral (select count(*) as parecidos from e o where o.de_tema = e.de_tema and o.id <> e.id and o.id <> all (p_sin)) n
    -- Con un solo renglon no hay pasos que seguir.
    where e.id <> all (p_sin) and btrim(e.solucion, E' \n') ~ E'\n'
    order by n.parecidos = 0, g.aplica is not null, g.recuerda is not null, e.ultima_vez is not null, t.peso_parcial desc, t.nombre, e.creado_en, e.id
    limit 1
  )
  select coalesce((
    select jsonb_build_object('ok', true, 'id', x.id, 'codigo', m.codigo, 'materia', m.nombre, 'color', coalesce(m.color, '#8a8a8a'),
             'tema_id', x.de_tema, 'tema', x.tema, 'concepto', x.concepto, 'enunciado', concat_ws(E'\n\n', x.contexto, x.enunciado),
             'solucion', x.solucion, 'solucion_de', x.solucion_de, 'parecidos', x.parecidos,
             'fuente', concat_ws(', ', f.titulo, 'página ' || f.pagina, 'punto ' || f.numero), 'fuente_material', f.material_id, 'fuente_pagina', f.pagina)
    from x join materias m on m.id = x.materia_id
    cross join lateral (
      select mt.titulo, f.material_id, f.pagina, f.numero from ejercicio_fuentes f join materiales mt on mt.id = f.material_id
      where f.ejercicio_id = x.id order by mt.titulo, f.pagina limit 1) f),
    jsonb_build_object('ok', false, 'error', case when p_sin = '{}' then 'Todavía no hay ejercicios resueltos de eso.' else 'No quedan más ejemplos de eso.' end));
$$;
comment on function ejemplo_de_banco is 'Un ejercicio resuelto para estudiarlo paso a paso antes de hacer uno parecido.';


-- Los problemas se hacen en papel. Primero dices que lo hiciste y que tan
-- seguro estas, y ahi se ve la solucion; despues dices si te salio. Cuenta el
-- primer intento, como en las que corrige el modelo.
create or replace function en_papel(p_id uuid, p_confianza int, p_salio boolean default null) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_p preguntas; v_ultimo jsonb;
begin
  select p.* into v_p from preguntas p join quices q on q.id = p.quiz_id
  where p.id = p_id and p.tipo = 'abierta' and p.rubrica is null and p.solucion is not null and not quiz_a_ciegas(q.tipo) for update of p;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Esa pregunta no se puede comparar en papel.');
  elsif v_p.respondida_en is not null then
    return jsonb_build_object('ok', false, 'error', 'Esa pregunta ya esta cerrada.');
  end if;
  v_ultimo := v_p.intentos -> -1;
  if p_salio is null then
    if not coalesce((v_ultimo ->> 'en_papel')::boolean, false) then
      if p_confianza is null or p_confianza not between 1 and 3 then
        return jsonb_build_object('ok', false, 'error', 'Di que tan seguro estas: 1 adivine, 2 dudo, 3 seguro.');
      end if;
      update preguntas set intentos = intentos || jsonb_build_object('texto', 'Lo hice en papel.', 'en_papel', true, 'en', now()),
                           confianza = coalesce(confianza, p_confianza) where id = p_id;
    end if;
    return jsonb_build_object('ok', true, 'solucion', v_p.solucion, 'solucion_de', v_p.solucion_de);
  elsif not coalesce((v_ultimo ->> 'en_papel')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'Primero hazlo; despues ves la solucion.');
  end if;
  update preguntas set intentos = jsonb_set(intentos, array[(jsonb_array_length(intentos) - 1)::text, 'ok'], to_jsonb(p_salio))
  where id = p_id returning * into v_p;
  perform cerrar_pregunta(p_id, (v_p.intentos -> 0 ->> 'ok')::boolean, v_p.confianza);
  return jsonb_build_object('ok', true, 'quiz', ver_quiz(v_p.quiz_id));
end $$;
comment on function en_papel is 'Una pregunta abierta hecha en papel: muestra la solucion y despues guarda si te salio.';


-- Por donde va cada materia del semestre y cual es su siguiente paso.
create or replace function ruta_de_estudio() returns jsonb
language sql stable
set search_path = public
as $$
  with m as materialized (
    select m.id, m.codigo, m.nombre, coalesce(m.color, '#8a8a8a') as color
    from materias m join semestres s on s.id = m.semestre_id where s.activo
  ), u as materialized (
    -- La ultima respuesta a cada pregunta, contando las veces que volvio.
    select distinct on (coalesce(p.repite_id, p.id)) q.materia_id, (p.respondida_en at time zone tz_local())::date as dia,
           not p.acierto or coalesce(p.confianza, 1) = 1 as mal
    from preguntas p join quices q on q.id = p.quiz_id join m on m.id = q.materia_id
    where p.respondida_en is not null and q.tipo <> 'explicacion' and not (q.tipo = 'ubicacion' and p.confianza is null)
    order by coalesce(p.repite_id, p.id), p.respondida_en desc
  ), d as (
    select m.*, t.vistos, t.recuerda, t.aplica, coalesce(b.ejemplos, 0) as ejemplos, coalesce(b.problemas, 0) as problemas, coalesce(b.hechos, 0) as hechos,
           coalesce(b.practicables, 0) as practicables, coalesce(e.errores, 0) as errores, x.dias, x.examen, s.simulacro
    from m
    cross join lateral (
      select count(*) as vistos, count(g.recuerda) as recuerda, count(g.aplica) as aplica from estado_temas(m.id) g
      where exists (select 1 from sesion_temas st where st.tema_id = g.tema_id)) t
    left join lateral (
      select count(*) filter (where practicable) as practicables, count(*) filter (where practicable and v.tipo = 'abierta') as problemas,
             count(*) filter (where practicable and v.tipo = 'abierta' and btrim(v.solucion, E' \n') ~ E'\n') as ejemplos,
             count(*) filter (where ultima_vez is not null) as hechos
      from v_ejercicios v where v.materia_id = m.id) b on true
    left join lateral (select count(*) as errores from u where u.materia_id = m.id and u.mal and u.dia < current_date) e on true
    left join lateral (
      select (k.fecha_limite at time zone tz_local())::date - current_date as dias, k.titulo as examen from tareas k
      where k.materia_id = m.id and k.tipo in ('parcial', 'quiz') and k.estado in ('pendiente', 'en_progreso')
        and (k.fecha_limite at time zone tz_local())::date between current_date and current_date + 21 order by k.fecha_limite limit 1) x on true
    left join lateral (select max(q.terminado_en) as simulacro from quices q where q.materia_id = m.id and q.tipo = 'simulacro') s on true
  )
  select coalesce(jsonb_agg(to_jsonb(d) - 'id' || jsonb_build_object('toca', case
      when dias <= 7 and recuerda > 0 and coalesce(simulacro < now() - interval '3 days', true) then 'simula'
      when errores >= 3 or errores > 0 and dias is not null then 'corrige'
      -- Los ejemplos rinden mientras el tema es nuevo; despues estorban.
      when 3 * recuerda < vistos and ejemplos > 0 then 'entiende'
      when 2 * aplica < vistos then 'resuelve'
      else 'mezcla' end) order by dias nulls last, nombre), '[]')
  from d where vistos > 0 or practicables > 0;
$$;
comment on function ruta_de_estudio is 'Cada materia con lo que lleva en el ciclo (entiende, resuelve, mezcla, simula, corrige) y que paso le toca.';


-- De que materia resolver un problema: la del parcial mas cercano y, si no
-- hay, la que hace mas que no se practica con problemas.
create or replace function materia_para_resolver() returns jsonb
language sql stable
set search_path = public
as $$
  select jsonb_build_object('codigo', m.codigo, 'materia', m.nombre, 'color', coalesce(m.color, '#8a8a8a'), 'n', 1)
  from materias m join semestres s on s.id = m.semestre_id
  cross join lateral (
    select min((t.fecha_limite at time zone tz_local())::date) - current_date as dias from tareas t
    where t.materia_id = m.id and t.tipo in ('parcial', 'quiz') and t.estado in ('pendiente', 'en_progreso')
      and (t.fecha_limite at time zone tz_local())::date between current_date and current_date + 21) ex
  cross join lateral (
    select count(*) filter (where v.ultima_vez is null or not v.sabe and v.ultima_vez < now() - interval '2 days') as quedan, max(v.ultima_vez) as en
    from v_ejercicios v where v.materia_id = m.id and v.practicable and v.tipo = 'abierta') b
  where s.activo and b.quedan > 0
  order by ex.dias nulls last, b.en nulls first, m.codigo limit 1;
$$;
comment on function materia_para_resolver is 'La materia de la que toca resolver un ejercicio de parcial en la sesion guiada.';
