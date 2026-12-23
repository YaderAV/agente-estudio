-- =============================================================
-- CALENDARIO DE GOOGLE: lo que se publica en un calendario aparte
-- =============================================================
-- La tarea automatica del PC guarda esto como un archivo en Drive y un
-- script de Google (scripts/google) lo pasa al calendario. Solo va lo
-- confirmado: ni sesiones propuestas ni entregas ya hechas. El id es
-- estable, asi que mover algo actualiza su evento y no crea otro.
-- =============================================================
create or replace function calendario_google(p_dias int default 60) returns jsonb
language sql stable
set search_path = public
as $$
  with e as (
    select c.*, (c.inicio at time zone tz_local())::date as dia
    from calendario((now() at time zone tz_local())::date,
                    (now() at time zone tz_local())::date + p_dias) c
  )
  select jsonb_build_object('version', 1, 'dias', p_dias, 'eventos', coalesce(jsonb_agg(x.j order by x.ini, x.j ->> 'id'), '[]'))
  from (
    select e.inicio as ini, jsonb_build_object(
      -- Google admite de a-v y 0-9. Una clase se repite: su id lleva la fecha.
      'id', left(e.tipo, 2) || replace(e.id::text, '-', '')
            || case when e.tipo = 'clase' then to_char(e.dia, 'YYYYMMDD') else '' end,
      'titulo', case e.tipo when 'estudio' then 'Estudiar: ' || e.titulo
                            when 'entrega' then initcap(coalesce(nullif(e.detalle, 'pendiente'), 'entrega')) || ': ' || e.titulo
                            else e.titulo end,
      -- Una entrega es un instante: se ve como la media hora anterior.
      'inicio', case when e.tipo = 'entrega' then e.inicio - interval '30 minutes' else e.inicio end,
      'fin', e.fin,
      'lugar', case when e.tipo in ('clase', 'evento') then e.detalle end,
      'descripcion', concat_ws(E'\n', e.codigo, case when e.tipo = 'estudio' then e.detalle end),
      'color', case e.tipo when 'clase' then '9' when 'estudio' then '10' when 'entrega' then '11' else '5' end,
      'avisos', case when e.tipo = 'entrega' and e.detalle in ('parcial', 'quiz') then '[4320, 1440, 120]'
                     when e.tipo = 'entrega' then '[1440, 180]'
                     when e.tipo = 'estudio' then '[10]' else '[15]' end::jsonb) as j
    from e
    where (e.tipo = 'clase' and not es_dia_libre(e.dia))
       or e.tipo = 'evento'
       or (e.tipo = 'entrega' and e.estado <> 'hecha')
       or (e.tipo = 'estudio' and e.estado in ('agendada', 'en_progreso'))
  ) x;
$$;
comment on function calendario_google is 'Clases, sesiones confirmadas, entregas y eventos de los proximos dias, para el calendario aparte de Google.';
