-- =============================================================
-- VISTAS
-- =============================================================
-- Van antes que las funciones porque las funciones LANGUAGE sql se
-- validan al crearse y algunas leen de estas vistas.
-- =============================================================


-- Horario legible del semestre activo.
create or replace view v_horario as
select
  m.nombre        as materia,
  m.codigo,
  m.nrc,
  m.profesor,
  b.dia_semana,
  case b.dia_semana
    when 1 then 'Lunes'   when 2 then 'Martes'  when 3 then 'Miercoles'
    when 4 then 'Jueves'  when 5 then 'Viernes' when 6 then 'Sabado'
    else 'Domingo' end    as dia,
  b.hora_inicio,
  b.hora_fin,
  b.salon,
  b.modalidad,
  m.id            as materia_id,
  b.id            as bloque_id
from bloques_horario b
join materias  m on m.id = b.materia_id
join semestres s on s.id = m.semestre_id
where s.activo
order by b.dia_semana, b.hora_inicio;


-- Pendientes abiertos con un score de urgencia.
-- El score sube cuando se acerca el deadline y cuando la tarea
-- pesa mas en la nota.
create or replace view v_pendientes as
select
  t.id,
  t.titulo,
  t.tipo,
  t.estado,
  t.prioridad,
  m.nombre as materia,
  m.codigo,
  t.fecha_limite,
  t.esfuerzo_est_min,
  t.peso_nota,
  t.parent_id,
  case
    when t.fecha_limite is null then null
    else round(extract(epoch from (t.fecha_limite - now())) / 86400.0, 2)
  end as dias_restantes,
  round((
    t.prioridad
    * (1 + coalesce(t.peso_nota, 0) / 20.0)
    / greatest(
        coalesce(extract(epoch from (t.fecha_limite - now())) / 86400.0, 30),
        0.25)
  )::numeric, 3) as score
from tareas t
left join materias m on m.id = t.materia_id
where t.estado in ('pendiente','en_progreso')
order by score desc nulls last;


-- Temas que llevan mas tiempo sin tocarse, ponderados por peso.
create or replace view v_temas_a_repasar as
select
  te.id,
  te.nombre as tema,
  m.nombre  as materia,
  m.codigo,
  te.ultimo_contacto,
  round(coalesce(
    extract(epoch from (now() - te.ultimo_contacto)) / 86400.0,
    999)::numeric, 1) as dias_sin_contacto,
  round((
    coalesce(extract(epoch from (now() - te.ultimo_contacto)) / 86400.0, 30)
    * (1 + coalesce(te.peso_evaluacion, 0) / 25.0)
  )::numeric, 2) as score
from temas te
join materias  m on m.id = te.materia_id
join semestres s on s.id = m.semestre_id
where s.activo
order by score desc;


-- Bandeja de revision de propuestas.
create or replace view v_propuestas as
select
  p.id,
  p.tipo,
  coalesce(p.payload->>'titulo', p.payload->>'nombre') as titulo,
  p.payload->>'materia'       as materia,
  p.payload->>'tipo'          as subtipo,
  -- fecha_segura: un cast directo a date tumbaba la vista entera si el
  -- extractor dejaba "proxima semana" en el payload.
  fecha_segura(coalesce(p.payload->>'fecha_limite', p.payload->>'inicio')) as fecha,
  p.confianza,
  p.cita_texto,
  sc.fecha                    as clase_origen,
  c.inicio_seg,
  p.payload,
  p.creado_en,
  coalesce(fecha_segura(coalesce(p.payload->>'fecha_limite', p.payload->>'inicio'))
           < current_date, false) as vencida
from propuestas p
left join transcripcion_chunks c on c.id = p.chunk_id
left join transcripciones t      on t.id = c.transcripcion_id
left join sesiones_clase sc      on sc.id = t.sesion_clase_id
where p.estado = 'pendiente'
order by p.confianza desc nulls last, fecha nulls last;


-- Progreso de la ingesta por materia.
create or replace view v_ingesta as
select
  m.codigo,
  m.nombre                                                 as materia,
  count(distinct sc.id)                                    as sesiones,
  count(distinct t.id) filter (where t.estado = 'lista')   as transcritas,
  count(distinct t.id) filter (where t.estado <> 'lista')  as pendientes,
  (select coalesce(sum(t2.palabras), 0)
     from transcripciones t2
     join sesiones_clase sc2 on sc2.id = t2.sesion_clase_id
    where sc2.materia_id = m.id)                           as palabras,
  count(c.id)                                              as chunks
from materias m
join semestres s on s.id = m.semestre_id and s.activo
left join sesiones_clase sc       on sc.materia_id = m.id
left join transcripciones t       on t.sesion_clase_id = sc.id
left join transcripcion_chunks c  on c.transcripcion_id = t.id
group by m.id, m.codigo, m.nombre
order by m.codigo;


-- Tablero por materia del semestre activo.
create or replace view v_resumen_materias as
select
  m.codigo,
  m.nombre as materia,
  m.profesor,
  (select count(*) from sesiones_clase sc where sc.materia_id = m.id)        as clases_registradas,
  (select count(*) from temas te where te.materia_id = m.id)                 as temas,
  (select count(*) from tareas t
     where t.materia_id = m.id and t.estado in ('pendiente','en_progreso'))  as tareas_abiertas,
  (select count(*) from tareas t
     where t.materia_id = m.id and t.estado = 'hecha')                       as tareas_hechas,
  (select min(t.fecha_limite) from tareas t
     where t.materia_id = m.id and t.estado in ('pendiente','en_progreso')
       and t.fecha_limite > now())                                           as proxima_entrega,
  (select round(coalesce(sum(extract(epoch from
            coalesce(se.fin_real, se.fin_programado)
          - coalesce(se.inicio_real, se.inicio_programado))) / 3600.0, 0)::numeric, 1)
     from sesiones_estudio se
     where se.materia_id = m.id and se.estado = 'completada')               as horas_estudiadas,
  (select count(*) from materiales mt where mt.materia_id = m.id)            as materiales,
  m.id as materia_id
from materias m
join semestres s on s.id = m.semestre_id and s.activo
order by m.codigo;


-- Todos los semestres con sus cifras. Es la vista "historica".
create or replace view v_semestres as
select
  s.id,
  s.numero,
  s.nombre,
  s.periodo,
  s.carpeta,
  s.fecha_inicio,
  s.fecha_fin,
  s.activo,
  count(distinct m.id)  as materias,
  count(distinct sc.id) as clases_registradas,
  count(distinct t.id)  as tareas,
  count(distinct t.id) filter (where t.estado = 'hecha') as tareas_hechas
from semestres s
left join materias m        on m.semestre_id = s.id
left join sesiones_clase sc on sc.materia_id = m.id
left join tareas t          on t.materia_id  = m.id
group by s.id
order by s.fecha_inicio desc;


-- Materiales con su materia, para buscar "las diapositivas de X".
create or replace view v_materiales as
select
  mt.id,
  mt.titulo,
  mt.tipo,
  mt.corte,
  coalesce(m.nombre, 'Sin materia') as materia,
  m.codigo,
  s.nombre as semestre,
  mt.ruta_archivo,
  mt.extension,
  mt.tamano_bytes,
  mt.url_externa            -- al final: CREATE OR REPLACE VIEW solo admite columnas nuevas al final
from materiales mt
left join materias  m on m.id = mt.materia_id
left join semestres s on s.id = coalesce(mt.semestre_id, m.semestre_id);


-- Bitacora legible.
create or replace view v_auditoria as
select
  a.id,
  a.fecha,
  a.usuario,
  a.tabla,
  a.operacion,
  coalesce(a.despues->>'titulo', a.antes->>'titulo',
           a.despues->>'nombre', a.antes->>'nombre') as registro,
  a.cambios,
  a.registro_id
from auditoria a
order by a.id desc;


-- Mapa de temas: en cuantas clases se vio cada uno y cuando. Sale de
-- la tabla N:M sesion_temas.
create or replace view v_temas as
select
  te.id,
  te.nombre                 as tema,
  m.codigo,
  m.nombre                  as materia,
  s.nombre                  as semestre,
  te.descripcion,
  te.peso_evaluacion,
  count(st.sesion_clase_id) as clases,
  min(sc.fecha)             as primera_clase,
  max(sc.fecha)             as ultima_clase,
  te.ultimo_contacto
from temas te
join materias  m on m.id = te.materia_id
join semestres s on s.id = m.semestre_id
left join sesion_temas   st on st.tema_id = te.id
left join sesiones_clase sc on sc.id = st.sesion_clase_id
group by te.id, m.id, s.id;


-- Puentes entre materias, legibles.
create or replace view v_puentes as
select
  ma.codigo as materia_a, a.nombre as tema_a,
  mb.codigo as materia_b, b.nombre as tema_b,
  p.similitud, p.explicacion, p.tema_a as tema_a_id, p.tema_b as tema_b_id
from tema_puentes p
join temas a on a.id = p.tema_a
join temas b on b.id = p.tema_b
join materias ma on ma.id = a.materia_id
join materias mb on mb.id = b.materia_id
where p.valido
order by p.similitud desc nulls last;


-- Consumo de modelos de lenguaje por dia y proveedor: cuantas
-- peticiones salieron bien, cuantas rebotaron por cuota (429) y
-- cuanto tardan. Es lo que responde "cuanta cuota me queda".
create or replace view v_uso_llm as
select
  (u.fecha at time zone tz_local())::date            as dia,
  u.proveedor,
  u.modelo,
  count(*)                                           as peticiones,
  count(*) filter (where u.estado = 200)             as exitosas,
  count(*) filter (where u.estado = 429)             as sin_cuota,
  count(*) filter (where u.estado not in (200, 429)) as errores,
  coalesce(sum(u.tokens_entrada), 0)                 as tokens_entrada,
  coalesce(sum(u.tokens_salida), 0)                  as tokens_salida,
  round(avg(u.duracion_ms) filter (where u.estado = 200)) as ms_promedio
from uso_llm u
group by 1, 2, 3
order by 1 desc, 4 desc;


-- =============================================================
-- VISTA MATERIALIZADA: carga semanal
-- =============================================================
-- Minutos de trabajo que vencen cada semana, por materia. Es cara de
-- calcular sobre todo el historial, por eso se materializa y se
-- refresca en sp_mantenimiento().

create materialized view if not exists mv_carga_semanal as
select
  date_trunc('week', t.fecha_limite at time zone 'America/Bogota')::date as semana,
  coalesce(m.codigo, 'PERSONAL')        as codigo,
  coalesce(m.nombre, 'Personal')        as materia,
  count(*)                              as entregas,
  coalesce(sum(t.esfuerzo_est_min), 0)  as minutos_estimados,
  coalesce(sum(t.peso_nota), 0)         as peso_total
from tareas t
left join materias m on m.id = t.materia_id
where t.fecha_limite is not null
  and t.estado <> 'cancelada'
group by 1, 2, 3
with data;

create index if not exists mv_carga_semanal_semana_idx
  on mv_carga_semanal (semana);


-- =============================================================
-- RENDIMIENTO
-- =============================================================

-- Vocabulario del corpus: en cuantos fragmentos aparece cada lexema
-- y su IDF (cuanto distingue: ln(N / fragmentos)). Sale de ts_stat()
-- sobre la columna tsvector. La busqueda de texto lo usa para dos cosas:
--   * quitar de la consulta los lexemas que estan en mas del 20 % de
--     los fragmentos ("hac", "pued", "entonc"): no distinguen nada y
--     hacen que el indice GIN devuelva media tabla;
--   * ordenar por la suma de IDF de los terminos que casan, de modo
--     que un fragmento con "docker" y "volumen" quede por encima de
--     uno que repite cinco veces "profe".
-- Se refresca en sp_mantenimiento y despues de ingerir.
drop materialized view if exists mv_lexemas_comunes;

create materialized view if not exists mv_lexemas as
select
  word                                   as lexema,
  ndoc                                   as fragmentos,
  ln(greatest((select count(*) from transcripcion_chunks), 1)::float8 / ndoc)::real as idf,
  ndoc > 0.20 * (select count(*) from transcripcion_chunks) as comun
from ts_stat('select tsv from public.transcripcion_chunks')
with data;

create unique index if not exists mv_lexemas_idx on mv_lexemas (lexema);


-- Las consultas que mas tiempo acumulan (pg_stat_statements).
create or replace view v_consultas_lentas as
select
  left(regexp_replace(s.query, '\s+', ' ', 'g'), 220) as consulta,
  s.calls                                  as llamadas,
  round(s.mean_exec_time::numeric, 2)      as ms_promedio,
  round(s.max_exec_time::numeric, 2)       as ms_maximo,
  round(s.total_exec_time::numeric, 1)     as ms_total,
  s.rows                                   as filas,
  r.rolname                                as rol
from pg_stat_statements s
join pg_roles    r on r.oid = s.userid
join pg_database d on d.oid = s.dbid
where d.datname = current_database()
  and s.query !~* '^\s*(set|show|begin|commit|rollback|explain|deallocate|discard)'
  and s.query !~* 'pg_stat_statements|pg_catalog'
order by s.total_exec_time desc;


-- Cuanto ocupa cada tabla y cuanto de eso son indices.
create or replace view v_tamanos as
select
  c.relname                          as tabla,
  greatest(c.reltuples, 0)::bigint   as filas_aprox,
  pg_relation_size(c.oid)            as bytes_tabla,
  pg_indexes_size(c.oid)             as bytes_indices,
  pg_total_relation_size(c.oid)      as bytes_total
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind in ('r', 'm')
order by pg_total_relation_size(c.oid) desc;


-- Uso real de cada indice: uno con cero usos solo cuesta escrituras.
create or replace view v_indices as
select
  s.relname                       as tabla,
  s.indexrelname                  as indice,
  am.amname                       as tipo,
  s.idx_scan                      as usos,
  pg_relation_size(s.indexrelid)  as bytes
from pg_stat_user_indexes s
join pg_class ci on ci.oid = s.indexrelid
join pg_am    am on am.oid = ci.relam
order by s.idx_scan desc, pg_relation_size(s.indexrelid) desc;
