-- =============================================================
-- MAPA DE TEMAS Y QUE REPASAR
-- =============================================================
-- Las "preguntas de camino" del agente: con que se conecta un tema y
-- que entra en una evaluacion. Son recorridos de dos o tres saltos;
-- con las llaves foraneas y sus indices (sesion_temas, tema_puentes),
-- PostgreSQL los resuelve con JOIN en milisegundos.
--
--   mapa_de_tema      tema -> clases donde se vio, temas que se ven en
--                     esas mismas clases, puentes a otras materias
--   que_repasar_para  evaluacion -> temas de su materia vistos en las
--                     5 semanas anteriores -> clases; mas materiales
--
-- Devuelven jsonb {ok, ...} o {ok: false, error}, como el resto de
-- funciones que usa la API. Idempotente (create or replace).
-- =============================================================


create or replace function mapa_de_tema(p_ref text)
returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_res jsonb := resolver_tema(p_ref);
begin
  if not (v_res ->> 'ok')::boolean then
    return v_res;                 -- el error del resolver ya viene en prosa
  end if;

  return (
    select jsonb_build_object(
      'ok',      true,
      'tema',    t.nombre,
      'materia', m.codigo,

      -- Clases donde se vio (relacion N:M sesion_temas).
      'clases', coalesce((
        select jsonb_agg(sc.fecha::text order by sc.fecha)
        from sesion_temas st
        join sesiones_clase sc on sc.id = st.sesion_clase_id
        where st.tema_id = t.id), '[]'::jsonb),

      -- Temas que comparten clase con este: autounion de sesion_temas.
      'vistos_junto', coalesce((
        select jsonb_agg(x.nombre order by x.veces desc, x.nombre)
        from (select o.nombre, count(*) as veces
              from sesion_temas st
              join sesion_temas st2 on st2.sesion_clase_id = st.sesion_clase_id
                                   and st2.tema_id <> st.tema_id
              join temas o on o.id = st2.tema_id
              where st.tema_id = t.id
              group by o.nombre
              order by veces desc, o.nombre
              limit 8) x), '[]'::jsonb),

      -- Puentes validados con temas de OTRAS materias. El par se guarda
      -- sin orden (tema_a < tema_b), asi que el tema puede estar en
      -- cualquiera de los dos lados.
      'puentes', coalesce((
        select jsonb_agg(jsonb_build_object('tema', o.nombre, 'materia', mo.codigo,
                                            'por_que', p.explicacion)
                         order by p.similitud desc nulls last)
        from (select tp.tema_a, tp.tema_b, tp.similitud, tp.explicacion
              from tema_puentes tp
              where tp.valido and t.id in (tp.tema_a, tp.tema_b)
              order by tp.similitud desc nulls last
              limit 6) p
        join temas    o  on o.id  = case when p.tema_a = t.id then p.tema_b else p.tema_a end
        join materias mo on mo.id = o.materia_id), '[]'::jsonb))
    from temas t
    join materias m on m.id = t.materia_id
    where t.id = (v_res ->> 'id')::uuid);
end $$;


-- Lo que entra en una evaluacion: los temas de su materia vistos en
-- clase durante las p_dias anteriores a la fecha de entrega (o a hoy,
-- si no tiene fecha), mas el tema que tenga asignado la tarea. Es una
-- derivacion, no un dato capturado: por eso es una consulta y no una
-- tabla.
create or replace function que_repasar_para(p_ref text, p_dias int default 35)
returns jsonb
language plpgsql stable
set search_path = public
as $$
declare
  v_res   jsonb := resolver_tarea(p_ref, true);   -- tambien las ya cerradas
  v_tarea record;
  v_hasta date;
begin
  if not (v_res ->> 'ok')::boolean then
    return v_res;
  end if;

  select ta.id, ta.titulo, ta.tema_id, ta.materia_id, ta.fecha_limite, m.codigo
    into v_tarea
  from tareas ta
  left join materias m on m.id = ta.materia_id
  where ta.id = (v_res ->> 'id')::uuid;

  if v_tarea.materia_id is null then
    return jsonb_build_object('ok', false, 'error',
      format('"%s" no tiene materia: no se de que clases sacar los temas.', v_tarea.titulo));
  end if;

  v_hasta := coalesce((v_tarea.fecha_limite at time zone tz_local())::date, current_date);

  return jsonb_build_object(
    'ok',      true,
    'tarea',   v_tarea.titulo,
    'materia', v_tarea.codigo,
    'fecha',   (v_tarea.fecha_limite at time zone tz_local())::date::text,

    'temas', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'tema', x.nombre, 'clases', x.clases)
                       order by x.n desc, x.nombre)
      from (select te.id, te.nombre,
                   coalesce(jsonb_agg(distinct sc.fecha::text order by sc.fecha::text)
                              filter (where sc.id is not null), '[]'::jsonb) as clases,
                   count(distinct sc.id) as n
            from temas te
            left join sesion_temas st   on st.tema_id = te.id
            left join sesiones_clase sc on sc.id = st.sesion_clase_id
                                       and sc.fecha <= v_hasta
                                       and sc.fecha >  v_hasta - p_dias
            where te.materia_id = v_tarea.materia_id
            group by te.id, te.nombre
            having count(sc.id) > 0 or te.id = v_tarea.tema_id
            order by n desc, te.nombre
            limit 15) x), '[]'::jsonb),

    'materiales', coalesce((
      select jsonb_agg(y.titulo order by y.titulo)
      from (select mt.titulo
            from materiales mt
            where mt.materia_id = v_tarea.materia_id
              and mt.tipo in ('evaluacion','taller','diapositivas')
            order by mt.titulo
            limit 10) y), '[]'::jsonb));
end $$;
