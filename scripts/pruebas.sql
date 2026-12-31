-- =============================================================
-- Pruebas de los objetos de la base (procedimientos, funciones,
-- triggers, vistas y permisos).
--
--   docker compose exec -T db psql -U agente_app -d agente < scripts/pruebas.sql
--
-- Todo corre dentro de BEGIN ... ROLLBACK: no deja nada en la base.
-- Cada bloque DO falla con un mensaje claro si algo no se cumple.
-- =============================================================

\set ON_ERROR_STOP on
\pset footer off
begin;

\echo
\echo '== 1. PROCEDIMIENTOS: configurar un semestre de prueba'
call sp_configurar_semestre('Semestre de prueba', '2030-01-20', '2030-06-01',
                            9, '2030-10', 'prueba', null);
call sp_registrar_materia('Semestre de prueba', ' tst1001 ', '9999',
                          'Materia de Prueba', 'Profe X', '#abcdef', null, 3, null);
call sp_reemplazar_horario('Semestre de prueba', 'TST1001',
     '[{"dia":"lunes","inicio":"08:00","fin":"10:00","salon":"A1"},
       {"dia":"miércoles","inicio":"08:00","fin":"09:00"}]');

select codigo, nrc, color from materias where nrc = '9999';

do $$ begin
  assert (select codigo from materias where nrc = '9999') = 'TST1001',
    'el trigger de normalizacion deberia dejar el codigo en mayusculas y sin espacios';
  assert (select color from materias where nrc = '9999') = '#ABCDEF',
    'el trigger deberia normalizar el color';
  assert (select count(*) from bloques_horario b join materias m on m.id = b.materia_id
          where m.nrc = '9999') = 2, 'deberia haber 2 bloques';
end $$;

\echo
\echo '== 2. RESTRICCION DE EXCLUSION: dos clases a la misma hora'
do $$
declare v_id uuid;   -- dentro de PL/pgSQL, un parametro INOUT necesita variable
begin
  begin
    call sp_registrar_materia('Semestre de prueba', 'TST1002', '9998', 'Otra', null, null, null, null, v_id);
    call sp_reemplazar_horario('Semestre de prueba', 'TST1002',
         '[{"dia":"lunes","inicio":"09:00","fin":"11:00"}]');
    raise exception 'debio fallar por solape';
  exception when others then
    assert sqlerrm like '%se cruza con otra clase%', 'mensaje inesperado: ' || sqlerrm;
    raise notice 'OK, rechazado con: %', sqlerrm;
  end;
end $$;

\echo
\echo '== 3. ACTIVAR SEMESTRE (solo uno activo a la vez)'
call sp_activar_semestre('Semestre de prueba');
select nombre, activo from semestres order by fecha_inicio;
do $$ begin
  assert (select count(*) from semestres where activo) = 1, 'debe haber un solo semestre activo';
end $$;

\echo
\echo '== 4. FUNCIONES: crear tareas, proyecto con subtareas'
select crear_tarea('Proyecto de prueba', 'TST1001', 'proyecto', '2030-05-01 23:59-05') as r \gset p_
select (:'p_r'::jsonb ->> 'id') as proyecto_id \gset
select crear_tarea('Sub A', 'TST1001', 'entrega', '2030-04-01 23:59-05', 60, 4,
                   null, null, 'manual', :'proyecto_id') ->> 'id' as sub_a \gset
select crear_tarea('Sub B', 'TST1001', 'entrega', '2030-04-15 23:59-05', 90, 3,
                   null, null, 'manual', :'proyecto_id') ->> 'id' as sub_b \gset

select crear_tarea('', 'TST1001') ->> 'error' as error_titulo_vacio;
select crear_tarea('X', 'Astrologia') ->> 'error' as error_materia;

\echo
\echo '== 5. TRIGGERS: completar subtareas cierra el proyecto solo'
select completar_tarea(:'sub_a', 50) ->> 'mensaje' as completar_a;
select titulo, estado, completada_en is not null as tiene_fecha from tareas
 where id in (:'proyecto_id', :'sub_a', :'sub_b') order by titulo;
do $$ begin
  assert (select estado from tareas where titulo = 'Proyecto de prueba') = 'pendiente',
    'el proyecto no debe cerrarse con una subtarea abierta';
end $$;

select completar_tarea(:'sub_b') ->> 'mensaje' as completar_b;
do $$ begin
  assert (select estado from tareas where titulo = 'Proyecto de prueba') = 'hecha',
    'el trigger deberia marcar el proyecto como hecho';
  assert (select completada_en from tareas where titulo = 'Proyecto de prueba') is not null,
    'el trigger BEFORE deberia poner completada_en';
end $$;
select titulo, estado from tareas where id = :'proyecto_id';

\echo
\echo '== 6. TRIGGER: reabrir una tarea limpia completada_en (CHECK coherente)'
update tareas set estado = 'en_progreso' where id = :'sub_b';
select titulo, estado, completada_en from tareas where id = :'sub_b';
do $$ begin
  assert (select completada_en from tareas where titulo = 'Sub B') is null,
    'al salir de hecha, completada_en deberia quedar vacia';
  assert (select estado from tareas where titulo = 'Proyecto de prueba') = 'pendiente',
    'reabrir una parte deberia reabrir su proyecto: no puede estar hecho con una parte abierta';
end $$;

\echo
\echo '== 7. AUDITORIA (trigger AFTER con OLD y NEW)'
select operacion, registro, cambios from v_auditoria
 where registro_id in (:'sub_b', :'proyecto_id')
 order by id limit 6;
do $$ begin
  assert exists (select 1 from auditoria where tabla = 'tareas' and operacion = 'UPDATE'
                 and cambios ? 'estado'), 'la auditoria deberia registrar el cambio de estado';
end $$;

\echo
\echo '== 8. VISTAS'
select codigo, materia, tareas_abiertas, tareas_hechas from v_resumen_materias;
select dia, hora_inicio, hora_fin, codigo, salon from v_horario;
select nombre, activo, materias, tareas from v_semestres where nombre = 'Semestre de prueba';

\echo
\echo '== 9. AGENDA Y HUECOS LIBRES (lunes 2030-01-21)'
select to_char(inicio, 'HH24:MI') as inicio, to_char(fin, 'HH24:MI') as fin, tipo, titulo
  from agenda('2030-01-21');
select to_char(inicio, 'HH24:MI') as inicio, to_char(fin, 'HH24:MI') as fin, minutos
  from huecos_libres('2030-01-21', '2030-01-21', 60);

\echo
\echo '== 10. agendar_sesion: choque con clase devuelve el error en prosa'
select agendar_sesion('2030-01-21 08:30-05', '2030-01-21 09:30-05', :'sub_b') ->> 'error' as error;

\echo
\echo '== 11. IDEAS: anotar y convertir en tarea'
select crear_idea('Bot para el semillero', 'algo con HPC', 'TST1001', array['hpc']) ->> 'id' as idea \gset
select convertir_idea(:'idea', 'proyecto', '2030-05-20 23:59-05') ->> 'mensaje' as convertida;
select titulo, estado, tarea_id is not null as enlazada from ideas where id = :'idea';

\echo
\echo '== 12. PERMISOS: agente_app no puede borrar la auditoria ni crear tablas'
do $$ begin
  begin
    delete from auditoria;
    raise exception 'debio fallar';
  exception when insufficient_privilege then
    raise notice 'OK, DELETE en auditoria denegado';
  end;
  begin
    create table hackeo (x int);
    raise exception 'debio fallar';
  exception when insufficient_privilege then
    raise notice 'OK, CREATE TABLE denegado';
  end;
end $$;

\echo
\echo '== 13. DEDUPLICACION: "Parcial 1" y "Parcial 2" son propuestas distintas'
select numeros_en('Segundo Examen Parcial') as segundo, numeros_en('Taller III') as taller_3;
select registrar_propuesta('tarea',
  '{"titulo":"Parcial 1","materia":"TST1001","fecha_limite":"2030-03-01"}', 0.9) ->> 'duplicada' as p1;
select registrar_propuesta('tarea',
  '{"titulo":"Parcial 2","materia":"TST1001","fecha_limite":"2030-04-20"}', 0.9) ->> 'duplicada' as p2;
select registrar_propuesta('tarea',
  '{"titulo":"Parcial 2 ","materia":"TST1001","fecha_limite":"2030-04-21"}', 0.95) ->> 'duplicada' as p2_repetido;
do $$ begin
  assert (select count(*) from propuestas where payload->>'materia' = 'TST1001') = 2,
    'deberian quedar dos propuestas: Parcial 1 y Parcial 2';
end $$;

\echo
\echo '== 14. ROBUSTEZ: una fecha basura del extractor no tumba la vista de propuestas'
select registrar_propuesta('tarea',
  '{"titulo":"Exposicion grupal","materia":"TST1001","fecha_limite":"la proxima semana","esfuerzo_est_min":"2 horas"}',
  0.4) ->> 'ok' as registrada;
select titulo, fecha, vencida from v_propuestas where materia = 'TST1001' order by titulo;
select (aceptar_propuesta(id) ->> 'error') as error_en_prosa
  from propuestas where payload->>'titulo' = 'Exposicion grupal';

\echo
\echo '== 15. FECHAS: a_timestamp_local y su error legible'
select a_timestamp_local('2030-03-01') as solo_fecha,
       a_timestamp_local('2030-03-01T15:00') as hora_local,
       a_timestamp_local('2030-03-01T15:00:00-05:00') as con_offset;
do $$ begin
  begin
    perform a_timestamp_local('pasado manana');
    raise exception 'debio fallar';
  exception when invalid_datetime_format then
    raise notice 'OK, rechazado con: %', sqlerrm;
  end;
end $$;

\echo
\echo '== 16. RESOLVER: el agente nombra las cosas, la base encuentra el id'
select crear_tarea('Taller de subredes', 'TST1001', 'taller',
                   (current_date + 6)::timestamptz + interval '23 hours', 200) ->> 'id' as taller \gset
select crear_tarea('Taller de enrutamiento', 'TST1001', 'taller',
                   (current_date + 9)::timestamptz + interval '23 hours', 90) ->> 'id' as taller2 \gset
select resolver_tarea('subredes') ->> 'titulo' as por_fragmento;
select resolver_tarea(left(:'taller', 8)) ->> 'titulo' as por_prefijo_de_id;
select left(resolver_tarea('taller') ->> 'error', 60) as ambigua;
select (select codigo from materias where id = resolver_materia('MP')) as por_sigla,
       (select codigo from materias where id = resolver_materia('TST1001 Materia de Prueba')) as codigo_y_nombre;
do $$ begin
  assert (resolver_tarea('subredes') ->> 'ok')::boolean, 'deberia resolver por fragmento del titulo';
  assert not (resolver_tarea('taller') ->> 'ok')::boolean, 'dos talleres: no debe adivinar';
  assert resolver_materia('MP') is not null, 'deberia resolver la sigla MP de Materia de Prueba';
end $$;

\echo
\echo '== 17. PLANIFICADOR con el rol de la app (antes fallaba: usaba una tabla temporal)'
select fijar_preferencia('max_min_dia', '120') ->> 'mensaje' as preferencia;
select fijar_preferencia('estudio_hasta', '25:00') ->> 'error' as preferencia_invalida;
select planificar(current_date, current_date + 6) as plan \gset
select (:'plan'::jsonb ->> 'sesiones_propuestas')::int as propuestas, :'plan'::jsonb ->> 'nota' as nota;
-- Solo la ventana planificada: planificar() reemplaza las propuestas de
-- su rango y no toca las viejas que tenga la base real fuera de el.
select (inicio_programado at time zone tz_local())::date as dia, count(*) as bloques,
       sum(extract(epoch from fin_programado - inicio_programado) / 60)::int as minutos
  from sesiones_estudio where estado = 'propuesta'
   and (inicio_programado at time zone tz_local())::date between current_date and current_date + 6
 group by 1 order by 1;
do $$ begin
  assert (select count(*) from sesiones_estudio where estado = 'propuesta'
            and tarea_id in (select id from tareas where titulo like 'Taller de%')) >= 2,
    'el planificador deberia proponer sesiones para los talleres';
  assert not exists (
    select 1 from sesiones_estudio where estado = 'propuesta'
      and (inicio_programado at time zone tz_local())::date between current_date and current_date + 6
    group by (inicio_programado at time zone tz_local())::date
    having sum(extract(epoch from fin_programado - inicio_programado) / 60) > 120),
    'ningun dia debe pasar del tope max_min_dia';
  assert not exists (select 1 from sesiones_estudio
                     where estado = 'propuesta' and inicio_programado < now()
                       and (inicio_programado at time zone tz_local())::date
                           between current_date and current_date + 6),
    'no debe proponer sesiones en el pasado';
end $$;
select confirmar_plan(current_date, current_date + 6) ->> 'mensaje' as confirmado;
select planificar(current_date, current_date + 6) ->> 'sesiones_propuestas' as al_replanificar;
do $$ begin
  assert not exists (select 1 from sesiones_estudio se join tareas t on t.id = se.tarea_id
                     where se.estado = 'propuesta' and t.titulo = 'Taller de enrutamiento'),
    'replanificar tras confirmar no debe duplicar lo ya agendado';
end $$;

\echo
\echo '== 18. TRIGGER: marcar una sesion suma el esfuerzo real a la tarea'
select id as sesion from sesiones_estudio
 where estado = 'agendada' and tarea_id = :'taller' order by inicio_programado limit 1 \gset
select marcar_sesion(:'sesion', 'completada', 50) ->> 'mensaje' as marcada;
select titulo, estado, esfuerzo_real_min from tareas where id = :'taller';
do $$ begin
  assert (select esfuerzo_real_min from tareas where titulo = 'Taller de subredes') = 50,
    'el trigger deberia sumar los 50 minutos reales';
  assert (select estado from tareas where titulo = 'Taller de subredes') = 'en_progreso',
    'la tarea deberia pasar a en_progreso';
end $$;

\echo
\echo '== 19. EDITAR Y CANCELAR: cancelar un proyecto cancela sus subtareas'
select actualizar_tarea(:'taller2', p_prioridad => 5,
                        p_fecha_limite => a_timestamp_local((current_date + 12)::text)) ->> 'mensaje' as editada;
select crear_tarea('Proyecto a cancelar', 'TST1001', 'proyecto') ->> 'id' as pc \gset
select crear_tarea('Avance 1', 'TST1001', 'entrega', null, 60, 3, null, null, 'manual', :'pc') ->> 'id' as av1 \gset
select crear_tarea('Avance 2', 'TST1001', 'entrega', null, 60, 3, null, null, 'manual', :'pc') ->> 'id' as av2 \gset
select actualizar_tarea(:'pc', p_estado => 'cancelada') ->> 'mensaje' as cancelado;
select titulo, estado from tareas where id in (:'pc', :'av1', :'av2') order by titulo;
do $$ begin
  assert (select count(*) from tareas where titulo in ('Avance 1','Avance 2')
            and estado = 'cancelada') = 2, 'las subtareas deberian cancelarse con el proyecto';
  assert (select estado from tareas where titulo = 'Proyecto a cancelar') = 'cancelada',
    'las subtareas canceladas NO deben marcar el proyecto como hecho';
end $$;

\echo
\echo '== 19b. PARTES: heredan la materia; abrir o cerrar una parte mueve al proyecto'
select crear_tarea('Informe por partes', 'TST1001', 'proyecto',
                   a_timestamp_local((current_date + 20)::text)) ->> 'id' as inf \gset
select crear_tarea('Parte A', p_parent_id => :'inf') ->> 'id' as pa \gset
select crear_tarea('Parte B', p_parent_id => :'inf') ->> 'id' as pb \gset
do $$ begin
  assert (select count(*) from tareas t join materias m on m.id = t.materia_id
          where t.titulo in ('Parte A', 'Parte B') and m.codigo = 'TST1001') = 2,
    'una parte creada sin materia deberia heredar la de su proyecto';
end $$;
select completar_tarea(:'pa') ->> 'mensaje' as parte_a;
select completar_tarea(:'pb') ->> 'mensaje' as parte_b;
do $$ begin
  assert (select estado from tareas where titulo = 'Informe por partes') = 'hecha',
    'con todas sus partes hechas el proyecto se cierra solo';
end $$;
select crear_tarea('Parte C', p_parent_id => :'inf') ->> 'id' as pc2 \gset
do $$ begin
  assert (select estado from tareas where titulo = 'Informe por partes') = 'pendiente',
    'una parte nueva deberia reabrir el proyecto que estaba hecho';
end $$;
select completar_tarea(:'pc2') ->> 'mensaje' as parte_c;
select actualizar_tarea(:'pa', p_estado => 'pendiente') ->> 'mensaje' as parte_a_reabierta;
do $$ begin
  assert (select estado from tareas where titulo = 'Informe por partes') = 'pendiente',
    'reabrir una parte deberia reabrir el proyecto';
end $$;
select completar_tarea(:'inf') ->> 'mensaje' as proyecto;
do $$ begin
  assert (select count(*) from tareas where titulo in ('Parte A', 'Parte B', 'Parte C')
            and estado = 'hecha') = 3,
    'marcar el proyecto como hecho deberia marcar las partes que le faltaban';
end $$;

-- El arbol del curso: cada proyecto seguido de sus partes (WITH RECURSIVE).
select repeat('    ', nivel) || titulo as tarea, estado, partes, partes_hechas, grupo
from tareas_del_curso('TST1001');
do $$
declare r record; i int := 0; v_proyecto int; v_parte int;
begin
  for r in select * from tareas_del_curso('TST1001') loop
    i := i + 1;
    if r.titulo = 'Informe por partes' then
      v_proyecto := i;
      assert r.nivel = 0 and r.partes = 3 and r.partes_hechas = 3,
        'el proyecto deberia salir en el nivel 0 con 3 de 3 partes hechas';
    elsif r.titulo = 'Parte A' then
      v_parte := i;
      assert r.nivel = 1 and r.grupo = 'hecha', 'la parte deberia salir un nivel abajo, como hecha';
    end if;
  end loop;
  assert v_proyecto < v_parte, 'cada proyecto deberia salir antes que sus partes';
  assert not exists (select 1 from tareas_del_curso('TST1001') where estado = 'cancelada'),
    'las tareas canceladas no deberian salir';
end $$;

\echo
\echo '== 20. EVENTOS: crear, mover (conserva la duracion) y eliminar con rastro en auditoria'
select crear_evento('Cita de prueba', a_timestamp_local((current_date + 3)::text || 'T15:00'),
                    a_timestamp_local((current_date + 3)::text || 'T16:30'), 'salud') ->> 'id' as ev \gset
select actualizar_evento(:'ev', p_inicio => a_timestamp_local((current_date + 3)::text || 'T17:00')) ->> 'mensaje' as movido;
do $$ begin
  assert (select fin - inicio from eventos where titulo = 'Cita de prueba') = interval '90 minutes',
    'mover un evento solo con el inicio debe conservar su duracion';
end $$;
select resolver_evento('cita de prueba') ->> 'ok' as se_resuelve_por_titulo;
select eliminar_evento(:'ev') ->> 'mensaje' as eliminado;
select operacion, antes ->> 'titulo' as fila_borrada from auditoria
 where tabla = 'eventos' and registro_id = :'ev' order by id;
do $$ begin
  assert exists (select 1 from auditoria where tabla = 'eventos' and operacion = 'DELETE'
                 and antes ->> 'titulo' = 'Cita de prueba'),
    'el DELETE debe quedar en la auditoria con la fila completa (OLD)';
end $$;

\echo
\echo '== 21. N:M sesion_temas: en que clases se vio cada tema'
select registrar_sesion_clase('TST1001', '2030-02-04') ->> 'id' as clase1 \gset
select registrar_sesion_clase('TST1001', '2030-02-11') ->> 'id' as clase2 \gset
select registrar_tema('TST1001', 'Primera forma normal', null, null, '2030-02-04', :'clase1') ->> 'fusionado' as t1;
select registrar_tema('TST1001', 'Segunda forma normal', null, null, '2030-02-11', :'clase2') ->> 'fusionado' as t2_no_se_fusiona;
select registrar_tema('TST1001', 'Primera Forma Normal ', null, null, '2030-02-11', :'clase2') ->> 'fusionado' as t1_repetido;
select tema, clases, primera_clase, ultima_clase from v_temas where codigo = 'TST1001' order by tema;
do $$ begin
  assert (select count(*) from v_temas where codigo = 'TST1001') = 2,
    'Primera y Segunda forma normal son dos temas, no uno';
  assert (select clases from v_temas where codigo = 'TST1001' and tema = 'Primera forma normal') = 2,
    'la primera forma normal se vio en dos clases';
end $$;

\echo
\echo '== 21b. MAPA DE TEMAS Y QUE REPASAR (11_mapa_temas.sql)'
select crear_tarea('Parcial de normalizacion', 'TST1001', 'parcial', '2030-02-15') ->> 'id' as parcial_norm \gset
select mapa_de_tema('Primera forma normal') - 'puentes' as mapa;
select que_repasar_para(:'parcial_norm') -> 'temas' as entra_en_el_parcial;
do $$
declare
  v_mapa jsonb := mapa_de_tema('Primera forma normal');
  v_rep  jsonb := que_repasar_para((select id::text from tareas
                                    where titulo = 'Parcial de normalizacion'));
begin
  assert (v_mapa ->> 'ok')::boolean, 'mapa_de_tema deberia encontrar el tema';
  assert jsonb_array_length(v_mapa -> 'clases') = 2, 'el tema se vio en dos clases';
  assert v_mapa -> 'vistos_junto' ? 'Segunda forma normal',
    'Primera y Segunda forma normal comparten la clase del 11 de febrero';
  assert jsonb_array_length(v_rep -> 'temas') = 2,
    'las dos formas normales se vieron en las 5 semanas antes del parcial';
  assert v_rep -> 'temas' -> 0 ->> 'tema' = 'Primera forma normal',
    'primero el tema que se vio en mas clases';
  assert not (mapa_de_tema('tema que no existe xyz') ->> 'ok')::boolean,
    'un tema inexistente devuelve ok=false, no un error';
end $$;

\echo
\echo '== 21c. COLA DEL GRAFO (12_grafo.sql): cada cambio en temas avisa a Neo4j'
do $$
declare v_id uuid;
begin
  insert into temas (materia_id, nombre)
  select id, 'Tema temporal del grafo' from materias where nrc = '9999'
  returning id into v_id;
  assert exists (select 1 from grafo_cola where tema_id = v_id and operacion = 'INSERT'),
    'crear un tema deja una fila INSERT en la cola';
  delete from grafo_cola where tema_id = v_id;
  update temas set nombre = 'Tema temporal del grafo (renombrado)' where id = v_id;
  update temas set descripcion = 'no cambia nada en el grafo' where id = v_id;
  assert (select count(*) from grafo_cola where tema_id = v_id and operacion = 'UPDATE') = 1,
    'renombrar un tema deja UNA fila en la cola; cambiar la descripcion no deja ninguna';
  delete from temas where id = v_id;
  assert exists (select 1 from grafo_cola where tema_id = v_id and operacion = 'DELETE'),
    'borrar un tema deja una fila DELETE: el grafo borrara su nodo y sus relaciones';
end $$;
select operacion, count(*) from grafo_cola
 where tema_id not in (select id from temas) group by 1;

\echo
\echo '== 22. RESUMEN DIARIO Y USO DEL LLM'
select jsonb_object_keys(resumen_diario()) as secciones;
select registrar_uso_llm('cli', 'extraccion', 'nube', 'modelo-de-prueba', 200, 1500, 300, 900);
select registrar_uso_llm('cli', 'extraccion', 'nube', 'modelo-de-prueba', 429, null, null, 120, 'cuota');
select proveedor, modelo, peticiones, exitosas, sin_cuota, tokens_entrada from v_uso_llm
 where modelo = 'modelo-de-prueba';

\echo
\echo '== 23. CERRAR SEMESTRE: lo abierto se cancela, y cancelar no es "hacer"'
select crear_tarea('Proyecto sin terminar', 'TST1001', 'proyecto') ->> 'id' as pst \gset
select crear_tarea('Parte A', 'TST1001', 'entrega', null, 60, 3, null, null, 'manual', :'pst') ->> 'id' as pa \gset
call sp_cerrar_semestre('Semestre de prueba');
select titulo, estado, completada_en is not null as con_fecha_de_completado
  from tareas where id in (:'pst', :'pa', :'sub_b') order by titulo;
do $$ begin
  assert (select estado from tareas where titulo = 'Proyecto sin terminar') = 'cancelada',
    'cerrar el semestre no debe dejar como HECHO un proyecto que nunca se termino';
  assert (select completada_en from tareas where titulo = 'Proyecto sin terminar') is null,
    'un proyecto cancelado no lleva fecha de completado';
  assert (select estado from tareas where titulo = 'Informe por partes') = 'hecha',
    'lo que ya estaba hecho sigue hecho';
end $$;

\echo
\echo '== 24. PALACIO MENTAL: todo o nada, tarjetas y renumeracion (08_estudio.sql)'
select guardar_recorrido('Recorrido de prueba', array['Puerta', 'Cama', 'Escritorio', 'Ventana']) ->> 'id' as rec \gset
select guardar_palacio(jsonb_build_object('sesion_clase_id', :'clase1', 'recorrido_id', :'rec',
  'estaciones', jsonb_build_array(
    jsonb_build_object('lugar', 'Puerta', 'concepto', 'Una sola cosa', 'imagen', 'imagen 1')))) ->> 'ok' as con_una_estacion;
select guardar_palacio(jsonb_build_object('sesion_clase_id', :'clase1', 'recorrido_id', :'rec', 'hilo', 'hilo',
  'estaciones', jsonb_build_array(
    jsonb_build_object('lugar', 'Puerta', 'concepto', '1FN', 'imagen', 'i1', 'tema', 'Primera forma normal',
                       'pregunta', '¿Que exige la 1FN?', 'respuesta', 'Valores atomicos'),
    jsonb_build_object('lugar', 'Cama', 'concepto', '2FN', 'imagen', 'i2', 'tema', 'Segunda forma normal',
                       'pregunta', '¿Y la 2FN?', 'respuesta', 'Sin dependencias parciales'),
    jsonb_build_object('lugar', 'Escritorio', 'concepto', '3FN', 'imagen', 'i3')))) as pal \gset
select :'pal'::jsonb ->> 'id' as pal_id \gset
do $$ begin
  assert (select count(*) from palacios p join sesiones_clase s on s.id = p.sesion_clase_id
           join materias m on m.id = s.materia_id where m.codigo = 'TST1001') = 1,
    'el palacio con 1 estacion no debe dejar nada (todo o nada); el de 3 si';
  assert (select count(*) from tarjetas t join palacio_estaciones e on e.id = t.estacion_id
           join palacios p on p.id = e.palacio_id join materias m on m.id = p.materia_id
           where m.codigo = 'TST1001') = 2,
    'cada estacion con pregunta y respuesta crea una tarjeta de repaso';
  assert (select count(*) from palacio_estaciones e join palacios p on p.id = e.palacio_id
           join materias m on m.id = p.materia_id
           where m.codigo = 'TST1001' and e.tema_id is not null) = 2,
    'las estaciones se enlazan al tema parecido de la materia';
end $$;
delete from palacio_estaciones where palacio_id = :'pal_id' and orden = 1;
select orden, concepto from palacio_estaciones where palacio_id = :'pal_id' order by orden;
do $$ begin
  assert (select array_agg(orden::int order by orden) from palacio_estaciones e join palacios p on p.id = e.palacio_id
           join materias m on m.id = p.materia_id where m.codigo = 'TST1001') = array[1, 2],
    'el trigger debe renumerar las estaciones sin dejar huecos';
end $$;

\echo
\echo '== 25. REPASO ESPACIADO FSRS: una buena respuesta aleja el proximo repaso'
select t.id as tarjeta from tarjetas t join materias m on m.id = t.materia_id
 where m.codigo = 'TST1001' limit 1 \gset
select repasar_tarjeta(:'tarjeta', 3) ->> 'ok' as repaso_bien;
select repasar_tarjeta(:'tarjeta', 9) ->> 'ok' as calificacion_invalida;
do $$
declare v tarjetas;
begin
  select t.* into v from tarjetas t join materias m on m.id = t.materia_id
   where m.codigo = 'TST1001' and t.reps > 0;
  assert found, 'el repaso debe contar en la tarjeta';
  assert v.due > now(), 'tras responder bien, el siguiente repaso queda en el futuro';
  assert v.stability > 0, 'FSRS debe asignar una estabilidad';
  assert retencion(10, 0) > 0.99 and retencion(10, 10) between 0.85 and 0.95,
    'la retencion es ~90 % cuando han pasado tantos dias como la estabilidad';
end $$;

\echo
\echo '== 26. PANEL: sesiones con hash, revocacion y limite de intentos (09_panel.sql)'
select panel_abrir_sesion(repeat('a', 64), '10.0.0.1', 'prueba') is not null as sesion_abierta;
do $$
declare i int;
begin
  assert panel_validar_sesion(repeat('a', 64)), 'una sesion recien abierta es valida';
  assert not panel_validar_sesion(repeat('b', 64)), 'un token desconocido no entra';
  perform panel_revocar(p_excepto_hash => repeat('z', 64));
  assert not panel_validar_sesion(repeat('a', 64)), 'una sesion revocada no entra';
  assert (panel_puede_intentar('10.9.9.9') ->> 'ok')::boolean, 'una IP nueva puede intentar';
  for i in 1..5 loop perform panel_registrar_intento('10.9.9.9', false); end loop;
  assert not (panel_puede_intentar('10.9.9.9') ->> 'ok')::boolean,
    'tras 5 fallos la IP espera 15 minutos';
  assert (panel_puede_intentar('10.8.8.8') ->> 'ok')::boolean, 'otra IP no queda bloqueada';
end $$;
select jsonb_object_keys(tablero()) as secciones_del_tablero;
select tipo, count(*) from calendario(current_date, current_date + 6) group by tipo order by tipo;

\echo
\echo '== 27. COLA DE TRANSCRIPCION: encolar, tomar, latido, cancelar y retomar (14_transcripcion.sql)'
do $$
declare
  v_clase uuid;
  v_mat   uuid;
  v_otra  uuid;
  v_t1    uuid;
  v_t2    uuid;
begin
  insert into sesiones_clase (materia_id, fecha)
  select id, '2030-02-04' from materias where codigo = 'TST1001' returning id into v_clase;
  insert into materiales (materia_id, titulo, tipo, ruta_archivo, extension)
  select id, 'TST1001_2030-02-04_grabacion', 'audio', '@subidos/prueba/clase.m4a', 'm4a'
  from materias where codigo = 'TST1001' returning id into v_mat;
  insert into materiales (materia_id, titulo, tipo, ruta_archivo)
  select id, 'Guia', 'documento', '@subidos/prueba/guia.pdf'
  from materias where codigo = 'TST1001' returning id into v_otra;

  -- Sin material dicho, encuentra la grabacion por el nombre CODIGO_FECHA.
  v_t1 := (encolar_transcripcion(v_clase) ->> 'id')::uuid;
  assert (select material_id from trabajos_transcripcion where id = v_t1) = v_mat,
    'deberia tomar la grabacion que se llama como la clase';
  assert (encolar_transcripcion(v_clase) ->> 'ya_estaba')::boolean,
    'pedirlo dos veces no debe duplicar el trabajo';
  assert not (encolar_transcripcion(v_clase, v_otra) ->> 'ok')::boolean,
    'un documento no se transcribe';

  -- El transcriptor lo toma; mientras late, nadie mas lo toma.
  assert (tomar_transcripcion('whisper-prueba') ->> 'id')::uuid = v_t1, 'deberia tomar el mas viejo';
  assert tomar_transcripcion() is null, 'un trabajo con latido reciente no se vuelve a tomar';
  assert avance_transcripcion(v_t1, 0.5, 'Transcribiendo', 600), 'el latido de un trabajo vivo sigue';

  -- Cancelado: el latido y el cierre responden false para que lo suelte.
  assert (cancelar_transcripcion(v_t1) ->> 'ok')::boolean, 'deberia cancelar';
  assert not avance_transcripcion(v_t1, 0.6), 'un trabajo cancelado no sigue';
  assert not completar_transcripcion(v_t1), 'un trabajo cancelado no se cierra como lista';

  -- Un transcriptor que dejo de latir pierde el trabajo; tras 3 caidas, error.
  v_t2 := (encolar_transcripcion(v_clase, v_mat) ->> 'id')::uuid;
  perform tomar_transcripcion();
  update trabajos_transcripcion set latido_en = now() - interval '10 minutes' where id = v_t2;
  assert (tomar_transcripcion() ->> 'intento')::int = 2, 'un trabajo abandonado se retoma';
  update trabajos_transcripcion set latido_en = now() - interval '10 minutes', intentos = 3 where id = v_t2;
  assert tomar_transcripcion() is null, 'tras 3 caidas no se reintenta';
  assert (select estado from trabajos_transcripcion where id = v_t2) = 'error',
    'tras 3 caidas queda en error, con el motivo';
end $$;

\echo
\echo '== 28. PLANIFICADOR: festivos, reparto hasta la vispera y temas por sesion'
do $$
declare
  v_ex uuid; v_ses uuid; v_r jsonb; v_hoy date := (now() at time zone tz_local())::date;
  v_dias int; v_max int; v_ultima date;
begin
  assert (select array_agg(to_char(fecha, 'MMDD') order by fecha) from festivos_colombia(2026))
       = array['0101','0112','0323','0402','0403','0501','0518','0608','0615','0629','0720',
               '0807','0817','1012','1102','1116','1208','1225'], 'festivos de 2026 mal calculados';

  -- La base real puede tener otras tareas y sesiones: aqui se apartan (todo termina en rollback).
  update tareas set estado = 'cancelada' where estado in ('pendiente', 'en_progreso');
  delete from sesiones_estudio where fin_programado > now();
  delete from preferencias where clave in ('max_min_dia', 'estudio_hasta', 'estudio_desde');
  update semestres set activo = false where activo;
  update semestres set activo = true, fecha_inicio = v_hoy - 60, fecha_fin = v_hoy + 60
   where nombre = 'Semestre de prueba';

  for i in 1..4 loop
    v_ses := (registrar_sesion_clase('TST1001', v_hoy - 20 + i, '08:00') ->> 'id')::uuid;
    perform registrar_tema('TST1001', (array['Arboles','Grafos','Colas','Punteros'])[i],
                           null, null, v_hoy - 20 + i, v_ses);
  end loop;
  v_ex := (crear_tarea('Parcial de reparto', 'TST1001', 'parcial',
                       a_timestamp_local((v_hoy + 10)::text), 360) ->> 'id')::uuid;
  v_r := planificar(v_hoy, v_hoy + 13);

  select count(distinct (inicio_programado at time zone tz_local())::date),
         max((inicio_programado at time zone tz_local())::date)
    into v_dias, v_ultima
  from sesiones_estudio where tarea_id = v_ex;
  select max(n) into v_max from (select count(*) n from sesiones_estudio where tarea_id = v_ex
    group by (inicio_programado at time zone tz_local())::date) x;
  assert v_dias >= 5 and v_max = 1,
    format('6 h a diez dias deben ir en dias distintos; salieron %s dias, %s en uno', v_dias, v_max);
  assert v_ultima >= v_hoy + 7 and v_ultima < v_hoy + 10,
    'la ultima sesion debe quedar cerca de la vispera, no el dia del examen';
  assert not exists (select 1 from sesiones_estudio where tarea_id = v_ex
                       and es_dia_libre((inicio_programado at time zone tz_local())::date)),
    'no debe usar festivos si hay otros dias';
  assert (select sum(extract(epoch from fin_programado - inicio_programado) / 60)
          from sesiones_estudio where tarea_id = v_ex) between 360 and 405, 'debe cubrir las 6 horas';
  assert (select count(*) from unnest(array['Arboles','Grafos','Colas','Punteros']) n
          where exists (select 1 from sesiones_estudio where tarea_id = v_ex and motivo like '%' || n || '%')) = 4,
    'cada tema del examen debe caer en alguna sesion';

  -- Un dia marcado como libre se respeta.
  insert into dias_libres (fecha) values (v_hoy + 4), (v_hoy + 5);
  perform planificar(v_hoy, v_hoy + 13);
  assert not exists (select 1 from sesiones_estudio where tarea_id = v_ex
                       and (inicio_programado at time zone tz_local())::date in (v_hoy + 4, v_hoy + 5)),
    'los dias libres no llevan estudio';

  -- Con el examen fuera del rango solo sale la parte que toca ahora.
  v_r := planificar(v_hoy, v_hoy + 3);
  assert jsonb_array_length(v_r -> 'sin_espacio_suficiente') = 0,
    'lo que sigue despues del rango no es falta de espacio';
end $$;

\echo '29. contenido de materiales: guardar, buscar por palabra y vector, repetidos'
do $$
declare
  v_a uuid; v_b uuid; v_n int; v_r record;
  v_vec text := '[1' || repeat(',0', 383) || ']';
  v_chunks jsonb;
begin
  insert into materiales (titulo, tipo, ruta_archivo, extension) values
    ('Zeta', 'diapositivas', 'prueba/a.pdf', 'pdf') returning id into v_a;
  insert into materiales (titulo, tipo, ruta_archivo, extension) values
    ('Zeta copia', 'taller', 'prueba/b.pdf', 'pdf') returning id into v_b;
  v_chunks := jsonb_build_array(
    jsonb_build_object('pagina', 7, 'pagina_fin', 8, 'texto', 'El zigurat xilofonico converge', 'embedding', v_vec));
  perform guardar_lectura(v_a, 1, 10, now(), 8, 2, v_chunks);
  perform guardar_lectura(v_b, 1, 10, now(), 8, 0, v_chunks);

  select count(*) into v_n from buscar_en_materiales('zigurat xilofonico') where texto like 'El zigurat%';
  assert v_n = 1, format('un fragmento repetido debe salir una vez, salio %s', v_n);
  select * into v_r from buscar_en_materiales('zigurat', p_tipo => 'taller') limit 1;
  assert v_r.material_id = v_b and v_r.pagina = 7, 'el filtro por tipo o la pagina fallan';
  assert exists (select 1 from buscar_en_materiales('', v_vec::vector) where texto like 'El zigurat%'),
    'debe encontrar solo con el vector';

  perform guardar_lectura(v_a, 1, 11, now());
  assert (select estado from material_lecturas where material_id = v_a) = 'sin_texto'
     and not exists (select 1 from material_chunks where material_id = v_a), 'releer debe reemplazar';
  perform guardar_lectura(v_a, 1, 11, now(), p_error => 'roto');
  assert (select estado from material_lecturas where material_id = v_a) = 'error', 'debe quedar el error';
  delete from materiales where id = v_b;
  assert not exists (select 1 from material_chunks where material_id = v_b), 'borrar el material borra lo leido';
end $$;

\echo '30. practica: baraja, no revela antes de tiempo, errores a tarjetas y conceptos flojos'
do $$
declare
  v_mat uuid; v_q uuid; v_j jsonb; v_x jsonb; v_id uuid; v_n int; v_ok int;
begin
  select id into v_mat from materias where codigo = 'TST1001';
  v_j := guardar_quiz(jsonb_build_object('materia_id', v_mat, 'titulo', 'Quiz de prueba', 'preguntas', (
    select jsonb_agg(jsonb_build_object('concepto', 'Concepto ' || (i % 20), 'enunciado', 'Pregunta zz ' || i,
      'opciones', jsonb_build_array('buena', 'mala 1', 'mala 2', 'mala 3'), 'solucion', 'porque si'))
    from generate_series(1, 40) i)));
  assert (v_j ->> 'ok')::boolean, v_j ->> 'error';
  v_q := (v_j ->> 'id')::uuid;
  assert not exists (select 1 from preguntas where quiz_id = v_q and opciones[correcta] <> 'buena'),
    'al barajar se perdio la correcta';
  assert (select count(distinct correcta) from preguntas where quiz_id = v_q) > 1, 'no esta barajando';
  assert not (ver_quiz(v_q) -> 'preguntas' -> 0 ?| array['correcta', 'solucion', 'concepto', 'fuente']),
    'revela la respuesta antes de contestar';

  select id, correcta into v_id, v_ok from preguntas where quiz_id = v_q and orden = 1;
  assert not (responder_pregunta(v_id, v_ok, null) ->> 'ok')::boolean, 'debe exigir la confianza';
  v_x := responder_pregunta(v_id, v_ok, 3) -> 'quiz' -> 'preguntas' -> 0;
  assert (v_x ->> 'acierto')::boolean and not (v_x ->> 'tarjeta')::boolean and v_x ? 'solucion',
    'acertar seguro no crea tarjeta';
  assert not (responder_pregunta(v_id, 1, 3) ->> 'ok')::boolean, 'no se responde dos veces';
  select id, correcta into v_id, v_ok from preguntas where quiz_id = v_q and orden = 2;
  perform responder_pregunta(v_id, v_ok, 1);
  select id, correcta into v_id, v_ok from preguntas where quiz_id = v_q and orden = 3;
  perform responder_pregunta(v_id, v_ok % 4 + 1, 3);
  select count(*) into v_n from tarjetas where origen = 'error' and materia_id = v_mat;
  assert v_n = 2, format('fallar y adivinar dejan tarjeta: esperaba 2, hay %s', v_n);
  select count(*) into v_n from preguntas where quiz_id = v_q and acierto is null;
  assert v_n = 37, 'las demas siguen abiertas';

  -- Trampa: sigue a su opcion al barajar, no se delata antes y cuenta si caes.
  v_q := (guardar_quiz(jsonb_build_object('materia_id', v_mat, 'preguntas', (
    select jsonb_agg(jsonb_build_object('concepto', 'Trampa ' || i, 'enunciado', 'Trampa zz ' || i,
      'opciones', jsonb_build_array('buena', 'cierta pero no', 'c', 'd'), 'solucion', 's',
      'trampa', case when i < 20 then 'pide otra cosa' end)) from generate_series(1, 20) i))) ->> 'id')::uuid;
  assert not exists (select 1 from preguntas where quiz_id = v_q and opciones[trampa_opcion] <> 'cierta pero no')
     and (select count(trampa_opcion) from preguntas where quiz_id = v_q) = 19, 'la trampa se perdio al barajar';
  assert not (ver_quiz(v_q) -> 'preguntas' -> 0 ?| array['trampa', 'trampa_opcion']), 'delata la trampa';
  select id, trampa_opcion into v_id, v_ok from preguntas where quiz_id = v_q and orden = 1;
  v_x := responder_pregunta(v_id, v_ok, 3) -> 'quiz' -> 'preguntas' -> 0;
  assert v_x ->> 'trampa' = 'pide otra cosa', 'al fallar la explica';
  assert (select reverso like '%Trampa: pide otra cosa' from tarjetas t join preguntas p on p.tarjeta_id = t.id where p.id = v_id),
    'la tarjeta recuerda la trampa';
  assert resumen_practica(v_mat) -> 'trampas' = '{"total": 1, "caidas": 1}', resumen_practica(v_mat) ->> 'trampas';

  -- Abierta: la solucion solo despues de un intento, y cuenta el primero.
  v_q := (guardar_quiz(jsonb_build_object('materia_id', v_mat, 'preguntas', jsonb_build_array(
    jsonb_build_object('tipo', 'abierta', 'concepto', 'Sindrome', 'enunciado', 'Calcula zz', 'solucion', '42')))) ->> 'id')::uuid;
  select id into v_id from preguntas where quiz_id = v_q;
  assert not (revelar_pregunta(v_id) ->> 'ok')::boolean, 'no se ve la solucion sin intentar';
  v_j := registrar_intento(v_id, '41', false, 'Revisa la suma', 2);
  assert not (v_j -> 'quiz' -> 'preguntas' -> 0 ? 'solucion'), 'tras fallar aun no sale la solucion';
  v_j := registrar_intento(v_id, '42', true, 'Bien', 3);
  assert (v_j -> 'quiz' ->> 'terminado_en') is not null
     and not (v_j -> 'quiz' -> 'preguntas' -> 0 ->> 'acierto')::boolean, 'cuenta el primer intento';

  -- Simulacro: nada se revela hasta entregarlo.
  v_q := (guardar_quiz(jsonb_build_object('materia_id', v_mat, 'tipo', 'simulacro', 'minutos', 60, 'preguntas', (
    select jsonb_agg(jsonb_build_object('concepto', 'Sim ' || i, 'enunciado', 'Sim zz ' || i,
      'opciones', jsonb_build_array('buena', 'b', 'c', 'd'), 'solucion', 's')) from generate_series(1, 2) i))) ->> 'id')::uuid;
  select id into v_id from preguntas where quiz_id = v_q and orden = 1;
  v_j := responder_pregunta(v_id, 1, 2) -> 'quiz';
  assert not (v_j -> 'preguntas' -> 0 ? 'acierto') and v_j ->> 'aciertos' is null, 'el simulacro no revela a mitad';
  assert terminar_quiz(v_q) -> 'quiz' -> 'preguntas' -> 1 ? 'solucion', 'al entregar si revela';
end $$;

\echo '31. rehacer un palacio conserva lo repasado'
do $$
declare
  v_ses uuid; v_t uuid; v_est jsonb; v_r jsonb;
begin
  v_ses := (registrar_sesion_clase('TST1001', current_date - 300, '08:00') ->> 'id')::uuid;
  select jsonb_agg(jsonb_build_object('lugar', 'L' || i, 'concepto', 'C' || i, 'imagen', 'una imagen ' || i,
    'pregunta', (array['Que es una llave foranea?', 'Como funciona un disparador?', 'Para que sirve un indice?'])[i],
    'respuesta', 'R' || i)) into v_est from generate_series(1, 3) i;
  v_r := guardar_palacio(jsonb_build_object('sesion_clase_id', v_ses, 'titulo', 'P', 'estaciones', v_est));
  assert (v_r ->> 'ok')::boolean, v_r ->> 'error';
  select id into v_t from tarjetas where sesion_clase_id = v_ses and frente like 'Que es%';
  perform repasar_tarjeta(v_t, 3);
  v_r := guardar_palacio(jsonb_build_object('sesion_clase_id', v_ses, 'titulo', 'P', 'estaciones', v_est));
  assert (select reps from tarjetas where id = v_t) = 1
     and (select estacion_id from tarjetas where id = v_t) is not null, 'la repasada sigue y se reengancha';
  assert (select count(*) from tarjetas where sesion_clase_id = v_ses) = 3, 'sin duplicados ni sobrantes';
end $$;

\echo '32. calendario de Google: solo lo confirmado, ids validos y estables'
do $$
declare v_m uuid; v_t uuid; v_h uuid; v_j jsonb; v_h2 date := (now() at time zone tz_local())::date;
begin
  v_t := (crear_tarea('Examen zz', 'TST1001', 'parcial', a_timestamp_local((v_h2 + 5)::text), 60) ->> 'id')::uuid;
  v_h := (crear_tarea('Hecha zz', 'TST1001', 'taller', a_timestamp_local((v_h2 + 6)::text), 60) ->> 'id')::uuid;
  perform completar_tarea(v_h);
  delete from sesiones_estudio where tarea_id = v_t;
  insert into sesiones_estudio (tarea_id, inicio_programado, fin_programado, estado) values
    (v_t, now() + interval '2 days', now() + interval '2 days 1 hour', 'agendada'),
    (v_t, now() + interval '3 days', now() + interval '3 days 1 hour', 'propuesta');
  v_j := calendario_google(30);
  assert (select count(*) from jsonb_array_elements(v_j -> 'eventos') e where e ->> 'titulo' = 'Parcial: Examen zz') = 1, 'falta el parcial';
  assert (select count(*) from jsonb_array_elements(v_j -> 'eventos') e where e ->> 'titulo' = 'Estudiar: Examen zz') = 1, 'solo la agendada';
  assert not exists (select 1 from jsonb_array_elements(v_j -> 'eventos') e where e ->> 'titulo' like '%Hecha zz%'), 'lo hecho no va';
  assert not exists (select 1 from jsonb_array_elements(v_j -> 'eventos') e where e ->> 'id' !~ '^[a-v0-9]{5,}$'), 'id que Google no acepta';
  assert (select count(*) = count(distinct e ->> 'id') from jsonb_array_elements(v_j -> 'eventos') e), 'ids repetidos';
  assert v_j = calendario_google(30), 'dos lecturas iguales deben dar lo mismo';
end $$;

\echo '33. notas: nota actual, lo que falta y casos limite'
do $$
declare v_m uuid; a uuid; b uuid; c uuid; h uuid; j jsonb;
begin
  call sp_registrar_materia('Semestre de prueba', 'TST3003', '9977', 'Notas zz', null, null, null, null, v_m);
  assert notas_de(v_m) ->> 'estado' = 'sin_notas', 'sin notas no hay calculo';
  a := (crear_tarea('Parcial uno zz', 'TST3003', 'parcial', null, 60) ->> 'id')::uuid;
  b := (crear_tarea('Parcial dos zz', 'TST3003', 'parcial', null, 60) ->> 'id')::uuid;
  c := (crear_tarea('Proyecto zz', 'TST3003', 'proyecto', null, 60) ->> 'id')::uuid;
  h := (crear_tarea('Parte zz', 'TST3003', 'entrega', null, 60, 3, null, null, 'manual', c) ->> 'id')::uuid;

  j := calificar_tarea(a, 2.5) -> 'notas';
  assert (j ->> 'notas_sin_peso')::int = 1 and j ->> 'estado' = 'sin_notas', 'una nota sin peso no cuenta';
  j := calificar_tarea(a, 2.5, 30) -> 'notas';
  -- (3 - 0,75) / 0,7 = 3,2143 y (4 - 0,75) / 0,7 = 4,6429, hacia arriba
  assert (j ->> 'actual')::numeric = 2.5 and (j ->> 'para_minima')::numeric = 3.22
     and (j ->> 'para_meta')::numeric = 4.65 and j ->> 'estado' = 'riesgo', j::text;
  assert (select estado from tareas where id = a) = 'hecha', 'con nota ya se presento';

  perform calificar_tarea(c, 4, 40);
  perform calificar_tarea(h, 1, 20);      -- la parte va dentro del proyecto
  j := notas_de(v_m);
  assert (j ->> 'evaluado')::numeric = 70 and (j ->> 'acumulado')::numeric = 2.35, 'cuenta doble el proyecto: ' || j::text;
  assert j ->> 'estado' = 'meta_lejos' and (j ->> 'para_minima')::numeric = 2.17, j::text;
  assert fijar_meta(v_m, 3.5) -> 'notas' ->> 'estado' = 'bajo_meta', 'con otra meta si alcanza';
  perform fijar_meta(v_m, null);

  assert calificar_tarea(b, 3, 30) -> 'notas' ->> 'estado' = 'aprobada', 'con el 100% y 3,25, aprobada';
  assert calificar_tarea(b, 0, 30) -> 'notas' ->> 'estado' = 'perdida', '2,35 no pasa';
  assert calificar_tarea(b, 3, 40) -> 'notas' ->> 'estado' = 'pesos', '110% es un error de porcentajes';
  j := calificar_tarea(b, null, 30) -> 'notas';
  assert (j ->> 'evaluado')::numeric = 70, 'borrar la nota la devuelve a lo que falta';
  perform calificar_tarea(c, 0, 40); perform calificar_tarea(a, 0, 30);
  assert notas_de(v_m) ->> 'estado' = 'perdida', 'con 0 en el 70% ni con 5 alcanza';
  perform calificar_tarea(c, 5, 40); perform calificar_tarea(a, 5, 30);
  assert notas_de(v_m) ->> 'estado' = 'asegurada', 'con 3,5 acumulado ya paso';
  assert not (calificar_tarea(a, 5.5) ->> 'ok')::boolean and not (calificar_tarea(a, 4, 101) ->> 'ok')::boolean, 'fuera de rango';
  assert (fijar_preferencia('nota_minima', '3,5') ->> 'ok')::boolean, 'acepta la coma';
  assert not (fijar_preferencia('nota_meta', '7') ->> 'ok')::boolean, 'no hay un 7';
  assert exists (select 1 from jsonb_array_elements(resumen_notas()) x where x ->> 'codigo' = 'TST3003'), 'sale en el resumen';

  -- la esperada se escribe antes de ver la nota, no cuenta y despues se compara
  update tareas set nota_esperada = null;
  assert (esperar_nota(b, 4.5) ->> 'ok')::boolean and (notas_de(v_m) ->> 'evaluado')::numeric = 70, 'esperar no es calificar';
  assert notas_de(v_m) -> 'evaluaciones' @> jsonb_build_array(jsonb_build_object('id', b, 'esperada', 4.5)), 'se ve en la materia';
  assert calificar_tarea(b, 3.5, 30) ->> 'mensaje' like '%3,50 (esperabas 4,50)%', 'compara al calificar';
  assert not (esperar_nota(b, 2) ->> 'ok')::boolean and not (esperar_nota(c, 5.5) ->> 'ok')::boolean, 'ni tarde ni fuera de rango';
  assert notas_esperadas() ->> 'mensaje' is null and jsonb_array_length(notas_esperadas() -> 'evaluaciones') = 1, 'con una no se concluye nada';
  update tareas set nota = 3.5, nota_esperada = 4.5 where id in (a, c);
  assert notas_esperadas() ->> 'mensaje' like 'Sueles esperar 1,00 más%', notas_esperadas()::text;
end $$;

\echo '34. cierre del dia: marca, repone lo que falto y no deja nada a medias'
do $$
declare v_t uuid; s1 uuid; s2 uuid; s3 uuid; j jsonb; v_real int;
begin
  delete from sesiones_estudio;
  delete from cierres;
  v_t := (crear_tarea('Taller cierre zz', 'TST1001', 'taller',
            a_timestamp_local(((now() at time zone tz_local())::date + 9)::text), 180) ->> 'id')::uuid;
  insert into sesiones_estudio (tarea_id, inicio_programado, fin_programado, estado) values
    (v_t, now() - interval '5 hours', now() - interval '4 hours', 'agendada') returning id into s1;
  insert into sesiones_estudio (tarea_id, inicio_programado, fin_programado, estado) values
    (v_t, now() - interval '3 hours', now() - interval '2 hours', 'agendada') returning id into s2;
  insert into sesiones_estudio (tarea_id, inicio_programado, fin_programado, estado) values
    (v_t, now() + interval '1 hour', now() + interval '2 hours', 'agendada') returning id into s3;
  j := cierre_dia();
  assert jsonb_array_length(j -> 'sesiones') = 2 and j ->> 'cerrado_en' is null, 'solo las que ya pasaron';
  assert (j -> 'sesiones' -> 0 ->> 'minutos')::int = 60, 'propone lo previsto';

  j := cerrar_dia(jsonb_build_object('sesiones', jsonb_build_array(
         jsonb_build_object('id', s1, 'estado', 'completada', 'minutos', 40),
         jsonb_build_object('id', uuid_generate_v4(), 'estado', 'omitida'))));
  assert not (j ->> 'ok')::boolean, 'una sesion que no existe';
  assert (select estado from sesiones_estudio where id = s1) = 'agendada'
     and not exists (select 1 from cierres), 'si algo falla no queda nada a medias';

  j := cerrar_dia(jsonb_build_object('texto', ' Aprendí joins ', 'sesiones', jsonb_build_array(
         jsonb_build_object('id', s1, 'estado', 'completada', 'minutos', 40),
         jsonb_build_object('id', s2, 'estado', 'omitida'))));
  assert (j ->> 'ok')::boolean and (j ->> 'hechas')::int = 1 and (j ->> 'omitidas')::int = 1, j::text;
  select esfuerzo_real_min into v_real from tareas where id = v_t;
  assert v_real = 40, 'suma los minutos de verdad';
  -- 180 - 40 hechos - 60 aun agendados = 80 por proponer
  -- (si una clase lo parte, el segundo bloque sube al minimo de 45: por eso hasta 124)
  assert (select sum(extract(epoch from fin_programado - inicio_programado) / 60) from sesiones_estudio
          where tarea_id = v_t and estado = 'propuesta') between 80 and 124, 'repone lo que falto';
  assert (select estado from sesiones_estudio where id = s3) = 'agendada', 'lo ya agendado no se toca';
  assert (select texto from cierres) = 'Aprendí joins', 'guarda lo aprendido';

  j := cerrar_dia(jsonb_build_object('sesiones', jsonb_build_array(jsonb_build_object('id', s1, 'estado', 'omitida'))));
  assert (j ->> 'ok')::boolean and (j ->> 'omitidas')::int = 0, 'repetir no cambia lo marcado';
  assert (select esfuerzo_real_min from tareas where id = v_t) = 40 and (select texto from cierres) = 'Aprendí joins', 'ni suma dos veces';
end $$;

\echo '35. tiempos: aprende de los minutos reales, sin que un caso raro mande'
do $$
declare v_m uuid := resolver_materia('TST1001'); v_t uuid; j jsonb; i int;
begin
  delete from preferencias;
  delete from tareas where tipo = 'taller';
  assert estimar_tiempo('taller', null, v_m) @> '{"minutos": 120, "tareas": 0}', 'sin historial, el valor por defecto';
  for i in 1..2 loop
    insert into tareas (titulo, tipo, materia_id, estado, esfuerzo_real_min, origen) values ('zz' || i, 'taller', v_m, 'hecha', 240, 'importado');
  end loop;
  assert (estimar_tiempo('taller', null, v_m) ->> 'minutos')::int = 120, 'con dos aun no opina';
  insert into tareas (titulo, tipo, materia_id, estado, esfuerzo_real_min, origen) values ('zz3', 'taller', v_m, 'hecha', 240, 'importado');
  -- mediana 2; con 3 tareas corrige 3/5: 120 * 1,6
  assert estimar_tiempo('taller', null, v_m) @> '{"minutos": 190, "tareas": 3, "de_la_materia": true}', estimar_tiempo('taller', null, v_m)::text;
  assert estimar_tiempo('taller') @> '{"minutos": 190, "de_la_materia": false}', 'vale para las demas materias';
  insert into tareas (titulo, tipo, materia_id, estado, esfuerzo_real_min, origen) values ('zz4', 'taller', v_m, 'hecha', 6000, 'importado');
  assert (estimar_tiempo('taller', null, v_m) ->> 'minutos')::int = 200, 'un caso raro no manda';
  assert (estimar_tiempo('quiz') ->> 'tareas')::int = 0, 'cada tipo aparte';

  delete from sesiones_estudio;
  v_t := (crear_tarea('Taller aprende zz', 'TST1001', 'taller',
            a_timestamp_local(((now() at time zone tz_local())::date + 12)::text)) ->> 'id')::uuid;
  perform planificar((now() at time zone tz_local())::date, (now() at time zone tz_local())::date + 13);
  select sum(extract(epoch from fin_programado - inicio_programado) / 60) into i from sesiones_estudio where tarea_id = v_t;
  assert i between 200 and 215, 'el plan usa lo aprendido: ' || i;
  update tareas set esfuerzo_est_min = 60 where id = v_t;
  perform planificar((now() at time zone tz_local())::date, (now() at time zone tz_local())::date + 13);
  select sum(extract(epoch from fin_programado - inicio_programado) / 60) into i from sesiones_estudio where tarea_id = v_t;
  assert i = 60, 'lo que diga el estudiante manda: ' || i;
end $$;

\echo '36. revision semanal: cuenta la semana y recuerda el cambio'
do $$
declare d date := semana_de_revision() - 7; v_t uuid; v_c timestamptz; j jsonb; i int; v_m uuid; v_s semestres;
begin
  assert extract(isodow from semana_de_revision()) = 1 and dia_de_cierre() - semana_de_revision() between 2 and 8, 'la semana que toca';
  delete from sesiones_estudio; delete from cierres; delete from revisiones; delete from repasos;
  -- Las respuestas de verdad de esa semana tampoco cuentan aqui.
  update preguntas set respondida_en = respondida_en - interval '1 year' where respondida_en is not null;
  v_t := (crear_tarea('Taller semana zz', 'TST1001', 'taller', null, 100) ->> 'id')::uuid;
  for i in 0..3 loop
    v_c := (d + i + time '15:00') at time zone tz_local();
    insert into sesiones_estudio (tarea_id, inicio_programado, fin_programado, estado)
    values (v_t, v_c, v_c + interval '1 hour', case i when 0 then 'completada' when 1 then 'omitida' when 2 then 'agendada' else 'propuesta' end);
  end loop;
  -- el domingo a las 23 es de esta semana; el lunes siguiente, no
  insert into sesiones_estudio (tarea_id, inicio_programado, fin_programado, estado) values
    (v_t, (d + 6 + time '22:00') at time zone tz_local(), (d + 6 + time '22:30') at time zone tz_local(), 'omitida'),
    (v_t, (d - 1 + time '22:00') at time zone tz_local(), (d - 1 + time '22:20') at time zone tz_local(), 'completada');
  insert into cierres (fecha, texto) values (d + 6, 'dentro'), (d + 7, 'fuera');
  update tareas set estado = 'hecha', esfuerzo_real_min = 150 where id = v_t;
  update tareas set completada_en = (d + 1)::timestamp at time zone tz_local() where id = v_t;
  update preguntas set respondida_en = (d + 4 + time '12:00') at time zone tz_local()
  where id = (select p.id from preguntas p join quices q on q.id = p.quiz_id where q.titulo = 'Quiz de prueba' and p.respondida_en is not null limit 1);

  j := revision_semanal(d + 3);
  assert (j ->> 'dias_estudio')::int = 2 and (j -> 'dias' -> 4 ->> 'preguntas')::int = 1, 'un quiz tambien es estudiar: ' || (j ->> 'dias');
  assert j ->> 'desde' = d::text and j ->> 'hasta' = (d + 6)::text and not (j ->> 'en_curso')::boolean, 'cualquier dia lleva a su semana';
  assert j -> 'sesiones' = '{"total": 4, "hechas": 1, "omitidas": 2, "sin_marcar": 1}', j ->> 'sesiones';
  assert (j ->> 'minutos')::int = 60 and (j ->> 'minutos_antes')::int = 20 and jsonb_array_length(j -> 'dias') = 7, 'minutos';
  assert jsonb_array_length(j -> 'aprendido') = 1 and j -> 'aprendido' -> 0 ->> 'texto' = 'dentro', 'solo los cierres de la semana';
  assert j -> 'hechas' @> '[{"titulo": "Taller semana zz", "estimado": 100, "real": 150}]', j ->> 'hechas';
  assert j ->> 'sugerencias' like '%Hiciste 1 de 4 sesiones%' and jsonb_array_length(j -> 'sugerencias') <= 3, j ->> 'sugerencias';

  assert (guardar_revision(d, ' menos horas ') ->> 'ok')::boolean, 'se puede revisar';
  assert revision_semanal(d) ->> 'ajuste' = 'menos horas', 'guarda el cambio';
  assert revision_semanal(d + 7) ->> 'ajuste_anterior' = 'menos horas', 'y lo recuerda en la siguiente';
  assert not (guardar_revision(d + 1) ->> 'ok')::boolean and not (guardar_revision(d + 70) ->> 'ok')::boolean, 'solo semanas que ya empezaron';

  -- clases del lunes (8 a 10) y el miercoles: a tiempo es en las 24 horas siguientes
  select * into v_s from semestres where nombre = 'Semestre de prueba';
  select id into v_m from materias where codigo = 'TST1001' and semestre_id = v_s.id;
  update semestres set fecha_inicio = d - 1, fecha_fin = d + 6 where id = v_s.id;
  insert into sesiones_clase (materia_id, fecha, creado_en) values (v_m, d, (d + 1 + time '09:00') at time zone tz_local());
  j := revision_semanal(d);
  i := case when es_dia_libre(d + 2) then 0 else 1 end;
  assert (j ->> 'clases')::int = 1 + i and jsonb_array_length(j -> 'sin_cargar') = i, 'falta la del miercoles: ' || (j ->> 'sin_cargar');
  assert j -> 'semanas' -> 0 @> jsonb_build_object('semana', d, 'minutos', 60, 'dias_repaso', 1, 'sesiones', 4, 'hechas', 1, 'clases', 1 + i, 'a_tiempo', 1), j ->> 'semanas';
  assert j -> 'semanas' -> 1 @> jsonb_build_object('semana', d - 7, 'minutos', 20, 'clases', 0), 'y la anterior, debajo';
  update sesiones_clase set creado_en = (d + 1 + time '11:00') at time zone tz_local() where materia_id = v_m and fecha = d;
  insert into dias_libres (fecha) values (d + 2) on conflict do nothing;
  j := revision_semanal(d);
  assert j -> 'semanas' -> 0 @> '{"clases": 1, "a_tiempo": 0}' and j -> 'sin_cargar' = '[]', 'cargada tarde, y en dia libre no hubo clase';
  delete from dias_libres where fecha = d + 2;
  delete from sesiones_clase where materia_id = v_m and fecha = d;
  update semestres set fecha_inicio = v_s.fecha_inicio, fecha_fin = v_s.fecha_fin where id = v_s.id;
end $$;

\echo '37. orden de estudio: cada tema despues de lo que necesita'
do $$
declare
  v_hoy date := (now() at time zone tz_local())::date;
  v_m uuid := resolver_materia('TST1001'); v_o uuid; v_ses uuid; v_ex uuid;
  a uuid; b uuid; c uuid; d uuid; f uuid; g uuid; x uuid; y uuid; j jsonb; v_txt text; v_orden text[];
begin
  delete from tareas; delete from sesiones_estudio; delete from dias_libres;
  delete from temas where materia_id = v_m;
  delete from palacios where materia_id = v_m;
  delete from sesiones_clase where materia_id = v_m;
  call sp_registrar_materia('Semestre de prueba', 'TST2002', '9998', 'Otra de prueba', null, null, null, 3, v_o);

  -- Clase del dia -20: Zanahoria sostiene a Ajo. Clase del -10: Berro, que
  -- necesita Ajo, y Mango, que ya domina. Apio (-20) necesita Berro (-10).
  insert into temas (materia_id, nombre) values (v_m, 'Zanahoria') returning id into a;
  insert into temas (materia_id, nombre) values (v_m, 'Ajo')       returning id into b;
  insert into temas (materia_id, nombre) values (v_m, 'Berro')     returning id into c;
  insert into temas (materia_id, nombre) values (v_m, 'Mango')     returning id into d;
  insert into temas (materia_id, nombre) values (v_m, 'Apio')      returning id into f;
  insert into temas (materia_id, nombre) values (v_m, 'Viejo flojo') returning id into g;
  insert into temas (materia_id, nombre) values (v_m, 'Viejo firme') returning id into x;
  insert into temas (materia_id, nombre) values (v_o, 'De otra')   returning id into y;
  insert into sesiones_clase (materia_id, fecha) values (v_m, v_hoy - 40) returning id into v_ses;
  insert into sesion_temas values (v_ses, g), (v_ses, x);
  insert into sesiones_clase (materia_id, fecha) values (v_m, v_hoy - 20) returning id into v_ses;
  insert into sesion_temas values (v_ses, a), (v_ses, b), (v_ses, f);
  insert into sesiones_clase (materia_id, fecha) values (v_m, v_hoy - 10) returning id into v_ses;
  insert into sesion_temas values (v_ses, c), (v_ses, d);
  insert into sesiones_clase (materia_id, fecha) values (v_o, v_hoy - 5) returning id into v_ses;
  insert into sesion_temas values (v_ses, y);
  insert into tarjetas (tema_id, materia_id, frente, reverso, reps, stability, ultimo_repaso)
    select t, v_m, 'f', 'r', 3, 100, now() from unnest(array[d, x]) t;
  -- El parcial anterior deja por fuera los dos temas viejos.
  insert into tareas (titulo, tipo, materia_id, estado, fecha_limite) values ('Parcial 1 zz', 'parcial', v_m, 'hecha', now() - interval '30 days');
  v_ex := (crear_tarea('Parcial 2 zz', 'TST1001', 'parcial', a_timestamp_local((v_hoy + 9)::text), 300) ->> 'id')::uuid;

  select array_agg(tema order by n) into v_orden from temas_del_examen(v_ex) with ordinality as t(tema_id, tema, dominio, primera, n);
  assert v_orden = array['Ajo', 'Apio', 'Zanahoria', 'Berro', 'Mango'], 'sin relaciones, por clase y lo dominado al final: ' || v_orden::text;

  insert into tema_requiere values (b, a), (c, b), (f, c), (a, g), (b, x), (c, y), (b, g);
  select array_agg(tema order by n) into v_orden from temas_del_examen(v_ex) with ordinality as t(tema_id, tema, dominio, primera, n);
  assert v_orden = array['Zanahoria', 'Ajo', 'Berro', 'Apio', 'Mango'], 'cada tema despues de lo que necesita: ' || v_orden::text;

  assert (select array_agg(tema) from repasar_antes(array[a, b, c])) = array['Viejo flojo', 'De otra (TST2002)'],
    'primero el que sostiene a mas; el que ya domina no sale';
  assert not exists (select 1 from repasar_antes(array[c], array[b], v_hoy - 6)), 'lo que se vio despues no cuenta';

  j := planificar(v_hoy, v_hoy + 13);
  select string_agg(motivo, ' | ' order by inicio_programado) into v_txt from sesiones_estudio where tarea_id = v_ex;
  assert v_txt like 'Estudia: Zanahoria%' and v_txt like '%Antes repasa: Viejo flojo%' and v_txt like '%De otra (TST2002)%'
     and v_txt not like '%Viejo firme%', v_txt;
  assert (length(v_txt) - length(replace(v_txt, 'Viejo flojo', ''))) = length('Viejo flojo'), 'no lo repite en cada sesion: ' || v_txt;

  -- Un ciclo no deberia existir, pero si se cuela no puede colgar el plan.
  insert into tema_requiere values (a, f);
  assert (select count(*) from temas_del_examen(v_ex)) = 5, 'con un ciclo salen todos una vez';

  update tareas set titulo = 'Examen final zz' where id = v_ex;
  assert (select count(*) from temas_del_examen(v_ex)) = 7, 'un final cubre todo el semestre';
  update tareas set titulo = 'Parcial 3 zz' where id = v_ex;
  insert into tareas (titulo, tipo, materia_id, estado, fecha_limite) values ('Parcial 2b zz', 'parcial', v_m, 'hecha', now() - interval '1 day');
  assert (select count(*) from temas_del_examen(v_ex)) = 5, 'sin clases despues del ultimo parcial, cuenta desde el anterior';
end $$;

\echo '38. borrar una materia se lleva lo suyo, aunque una tarea haya nacido de una idea'
do $$
declare v_m uuid; v_t uuid; v_i uuid;
begin
  call sp_registrar_materia('Semestre de prueba', 'TST3003', '9997', 'Para borrar', null, null, null, 3, v_m);
  insert into tareas (titulo, materia_id) values ('de idea zz', v_m) returning id into v_t;
  insert into ideas (titulo, materia_id, estado, tarea_id) values ('idea zz', v_m, 'convertida', v_t) returning id into v_i;
  assert (eliminar_materia(v_m) ->> 'ok')::boolean, 'debe borrarse';
  assert not exists (select 1 from tareas where id = v_t), 'con sus tareas';
  assert (select estado = 'nueva' and tarea_id is null and materia_id is null from ideas where id = v_i), 'la idea queda abierta';
end $$;

\echo '39. el programa de la materia: puntos, temas que los cubren y lo que falta'
do $$
declare
  v_m uuid; v_o uuid; v_s1 uuid; v_s2 uuid; a uuid; b uuid; c uuid; p1 uuid; p2 uuid; v_id uuid; j jsonb; e jsonb; v_lunes date;
begin
  call sp_registrar_materia('Semestre de prueba', 'TST4004', '9996', 'Con programa', null, null, null, 3, v_m);
  call sp_registrar_materia('Semestre de prueba', 'TST5005', '9995', 'Sin programa', null, null, null, 3, v_o);
  insert into temas (materia_id, nombre) values (v_m, 'Suma y resta')  returning id into a;
  insert into temas (materia_id, nombre) values (v_m, 'La división')   returning id into b;
  insert into temas (materia_id, nombre) values (v_m, 'Aviso suelto')  returning id into c;
  insert into sesiones_clase (materia_id, fecha) values (v_m, ((now() at time zone tz_local())::date) - 9) returning id into v_s1;
  insert into sesion_temas values (v_s1, a), (v_s1, b), (v_s1, c);
  insert into tarjetas (tema_id, materia_id, frente, reverso, reps, stability, ultimo_repaso) values (a, v_m, 'f', 'r', 3, 1000, now());

  assert programa_de(v_m) is null, 'sin programa, null';
  assert not (guardar_programa(v_m, '{"unidades": []}') ->> 'ok')::boolean, 'vacio no se guarda';

  j := guardar_programa(v_m, '{"a_mano": true, "unidades": [
         {"nombre": "Operaciones", "horas": 6, "puntos": ["Suma", "Resta", "La division", " "]},
         {"nombre": "Fracciones", "puntos": ["Division"]}, {"nombre": "Geometria"}],
       "evaluaciones": [{"nombre": "Parcial 1", "tipo": "parcial", "peso": 25, "semana": 3, "temas": null},
                        {"nombre": "Parcial 2", "tipo": "parcial", "peso": 25, "semana": 9, "temas": null},
                        {"nombre": "Final", "tipo": "parcial", "peso": 50, "semana": null, "temas": null}]}');
  assert (j ->> 'unidades')::int = 3 and (j ->> 'puntos')::int = 4, j::text;
  -- Con el mismo nombre se ubica solo; el resto espera al modelo.
  assert (select pp.unidad = 1 and pp.orden = 3 from tema_puntos tp join programa_puntos pp on pp.id = tp.punto_id where tp.tema_id = b),
    'La división es el punto 1.3';
  j := programa_de(v_m);
  assert (j ->> 'puntos')::int = 5 and (j ->> 'vistos')::int = 1 and (j ->> 'por_ubicar')::int = 2, 'una unidad sin puntos cuenta como uno: ' || (j - 'unidades')::text;

  select id into p1 from programa_puntos where materia_id = v_m and nombre = 'Suma';
  select id into p2 from programa_puntos where materia_id = v_m and nombre = 'Resta';
  assert (ubicar_tema(a, array[p1, p2, p1]) ->> 'ok')::boolean and (ubicar_tema(c, '{}') ->> 'ok')::boolean, 'un tema en dos puntos y otro fuera';
  j := programa_de(v_m);
  assert (j ->> 'vistos')::int = 3 and (j ->> 'por_ubicar')::int = 0 and jsonb_array_length(j -> 'fuera') = 1, 'suma, resta y division: ' || j::text;
  -- a (casi 100) cuenta una vez aunque cubra dos puntos; b, sin tarjetas, cuenta cero.
  assert (j #>> '{unidades,0,dominio}')::numeric between 48 and 50, 'dominio de la unidad: ' || (j #>> '{unidades,0,dominio}');
  assert jsonb_array_length(j #> '{unidades,0,temas}') = 2 and j #>> '{unidades,1,dominio}' is null, 'cada tema una vez por unidad';

  -- Corregirlo: los puntos que siguen conservan sus temas aunque cambien de sitio.
  perform guardar_programa(v_m, '{"a_mano": true, "unidades": [{"nombre": "Geometria"},
            {"nombre": "Operaciones", "puntos": ["Division entera", "RESTA", "Suma"]}]}');
  assert (select unidad = 2 and orden = 3 from programa_puntos where id = p1), 'Suma conserva su id';
  assert (select unidad = 2 and orden = 2 and nombre = 'RESTA' from programa_puntos where id = p2), 'Resta tambien';
  assert (select count(*) from tema_puntos where tema_id = a) = 2, 'y el tema sigue en los dos';
  assert not exists (select 1 from tema_puntos where tema_id = b) and (select not ubicado from temas where id = b),
    'el que quedo sin punto se vuelve a buscar';
  assert jsonb_array_length((select evaluaciones from programas where materia_id = v_m)) = 3, 'sin evaluaciones nuevas, quedan las que habia';

  -- Un punto de otra materia no vale, y no deja nada a medias.
  perform guardar_programa(v_o, '{"unidades": [{"nombre": "Ajena"}]}');
  select id into v_id from programa_puntos where materia_id = v_o;
  assert not (ubicar_tema(a, array[p1, v_id]) ->> 'ok')::boolean and (select count(*) from tema_puntos where tema_id = a) = 2, 'de otra materia, no';

  -- Las evaluaciones: cuando caen y si ya estan en la lista.
  select date_trunc('week', s.fecha_inicio)::date into v_lunes from semestres s join materias m on m.semestre_id = s.id where m.id = v_m;
  insert into tareas (titulo, tipo, materia_id, peso_nota, fecha_limite) values ('Primer parcial (1)', 'parcial', v_m, 25, now() + interval '5 days');
  e := programa_de(v_m) -> 'evaluaciones';
  assert (e #>> '{0,desde}')::date = v_lunes + 14 and e #>> '{2,desde}' is null, 'la semana 3 empieza dos semanas despues: ' || e::text;
  assert (e #>> '{0,registrada}')::boolean and not (e #>> '{1,registrada}')::boolean and not (e #>> '{2,registrada}')::boolean,
    'el parcial 1 ya esta; el 2 pesa igual pero es otro: ' || e::text;
  assert numeros_en('I Parcial') = '{1}' and numeros_en('Taller I') = '{1}' and numeros_en('Parcial II') = '{2}'
     and numeros_en('Estructura del computador I') = '{}', 'la i romana, solo donde numera';
  -- Un titulo sin numero se reconoce por la semana en que cae.
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values ('Parcial de la otra', 'parcial', v_m, (v_lunes + 7 * 8 + 2)::timestamp at time zone tz_local());
  e := programa_de(v_m) -> 'evaluaciones';
  assert (e #>> '{1,registrada}')::boolean and not (e #>> '{2,registrada}')::boolean, 'semana 9, el parcial 2: ' || e::text;

  delete from programas where materia_id = v_m;
  assert not exists (select 1 from programa_puntos where materia_id = v_m) and exists (select 1 from temas where id = a), 'quitarlo deja los temas';

  -- Que archivo se lee: el que habla como un programa, y si cambia, otra vez.
  insert into materiales (materia_id, titulo, tipo, ruta_archivo) values (v_m, 'Curso zz', 'documento', 'zz/curso.pdf') returning id into p1;
  insert into materiales (materia_id, titulo, tipo, ruta_archivo) values (v_m, 'Taller zz', 'taller', 'zz/taller.pdf') returning id into p2;
  insert into material_lecturas (material_id, estado, version, tamano_bytes, palabras, modificado_en)
  values (p1, 'lista', 1, 1, 900, now() - interval '3 days'), (p2, 'lista', 1, 1, 900, now());
  insert into material_chunks (material_id, orden, texto, embedding)
  select x.m, x.n, x.t, array_fill(0.1::real, array[384])::vector from (values
    (p1, 1, 'Objetivos. Justificación. Competencias. Metodología. Contenido por unidad, horas y semana'),
    (p1, 2, 'Evaluación: parcial 30 %. Créditos: 3. Bibliografía. Requisitos'),
    (p2, 1, 'Evaluación del taller: unidad 2, semana 4')) as x(m, n, t);
  assert (select array_agg(material_id) from posibles_programas() where materia_id = v_m) = array[p1], 'el programa, no el taller';
  update material_lecturas set no_programa_en = modificado_en where material_id = p1;
  assert not exists (select 1 from posibles_programas() where materia_id = v_m), 'el que ya se miro y no era, no se repite';
  update material_lecturas set modificado_en = now() where material_id = p1;
  assert exists (select 1 from posibles_programas() where materia_id = v_m), 'pero si cambia, si';
  perform guardar_programa(v_m, jsonb_build_object('material_id', p1, 'archivo_en', (select modificado_en from material_lecturas where material_id = p1),
    'unidades', '[{"nombre": "Unica"}]'::jsonb));
  assert not exists (select 1 from posibles_programas() where materia_id = v_m), 'leido y sin cambios';
  update material_lecturas set modificado_en = now() + interval '1 hour' where material_id = p1;
  assert exists (select 1 from posibles_programas() where materia_id = v_m), 'el archivo cambio: se relee';
  update programas set a_mano = true where materia_id = v_m;
  assert not exists (select 1 from posibles_programas() where materia_id = v_m), 'lo que corrigio el estudiante no se pisa';
end $$;

\echo '40. Brightspace: propone lo nuevo, sigue sus fechas y respeta las tuyas'
do $$
declare
  v_m uuid; r jsonb; a uuid; b uuid; c uuid; p1 uuid; v propuestas;
  hoy date := (now() at time zone tz_local())::date;
  -- Una lectura: los dias se cuentan desde hoy.
  leer text := $q$ select guardar_brightspace(jsonb_agg(jsonb_build_object('uid', x.uid, 'materia', coalesce(x.materia, 'BRS4040'),
      'titulo', x.titulo, 'tipo', coalesce(x.tipo, 'taller'), 'url', 'https://campus.ejemplo.edu/d2l/' || x.uid,
      'fecha', ((now() at time zone tz_local())::date + x.dias + coalesce(x.hora, '23:59')::time) at time zone tz_local())))
    from jsonb_to_recordset($1) as x(uid text, titulo text, dias int, hora text, tipo text, materia text) $q$;
begin
  call sp_registrar_materia('Semestre de prueba', 'BRS4040', '4040', 'Materia zz Brightspace', null, null, null, null, v_m);

  -- Lo nuevo va a la bandeja; lo que ya paso y lo de otra materia, no.
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 5, "hora": "10:00"}, {"uid": "u2", "titulo": "Taller 2", "dias": -3},
                              {"uid": "u3", "titulo": "Quiz 9", "dias": 4, "materia": "NOEXISTE"}]'::jsonb;
  assert (r->>'nuevas')::int = 1 and (r->>'entregas')::int = 2, r::text;
  select * into v from propuestas where payload->>'materia' = 'BRS4040';
  assert v.payload->>'fecha_limite' like '%T10:00' and v.payload->>'origen' = 'brightspace' and v.payload->>'descripcion' like '[Abrir %/d2l/u1)', v.payload::text;
  assert (select titulo = 'Taller 1' and not vencida and fecha - hoy = 5 from v_propuestas where id = v.id), 'se ve en la bandeja';
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 5, "hora": "10:00"}]'::jsonb;
  assert (r->>'nuevas')::int = 0 and (select count(*) from propuestas where payload->>'materia' = 'BRS4040') = 1, 'no se repite';

  -- Sin decidir, la propuesta sigue a Brightspace. Aceptada, tambien la tarea, y queda dicho.
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1 (corregido)", "dias": 6, "hora": "10:00"}]'::jsonb;
  assert (select titulo = 'Taller 1 (corregido)' from v_propuestas where id = v.id), 'titulo y fecha nuevos';
  a := (aceptar_propuesta(v.id)->>'id')::uuid;
  assert (select origen = 'importado' and (fecha_limite at time zone tz_local())::date - hoy = 6 and descripcion like '[Abrir en Brightspace](%' from tareas where id = a), 'la tarea';
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 8, "hora": "10:00"}]'::jsonb;
  assert (select (fecha_limite at time zone tz_local())::date - hoy = 8 and titulo = 'Taller 1' and descripcion like E'%\nBrightspace movió la fecha: era el %' from tareas where id = a), 'la tarea la sigue';
  assert jsonb_array_length(r->'avisos') = 1, 'y se avisa: ' || r::text;

  -- Si la fecha la pusiste tu, se propone; con la misma de siempre, no se insiste.
  perform actualizar_tarea(a, p_fecha_limite => now() + interval '2 days');
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 8, "hora": "10:00"}]'::jsonb;
  assert not exists (select 1 from v_propuestas where materia = 'BRS4040'), 'tu fecha se queda';
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 9, "hora": "10:00"}]'::jsonb;
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 10, "hora": "10:00"}]'::jsonb;
  assert (select count(*) from v_propuestas where materia = 'BRS4040') = 1, 'un solo cambio propuesto';
  select * into v from propuestas where payload->>'materia' = 'BRS4040' and estado = 'pendiente';
  assert v.payload->>'titulo' = 'Cambiar la fecha: Taller 1' and v.cita_texto like 'Brightspace dice % en tu agenda está para el %', v::text;
  assert (select (fecha_limite at time zone tz_local())::date - hoy = 2 from tareas where id = a), 'aun no cambia';
  b := (aceptar_propuesta(v.id)->>'id')::uuid;
  assert b = a and (select (fecha_limite at time zone tz_local())::date - hoy = 10 from tareas where id = a), 'aceptarlo cambia esa tarea, no crea otra';
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 11, "hora": "10:00"}]'::jsonb;
  assert (select (fecha_limite at time zone tz_local())::date - hoy = 11 from tareas where id = a), 'y desde ahi la vuelve a seguir';
  -- Un cambio propuesto que ya no hace falta se retira.
  perform actualizar_tarea(a, p_fecha_limite => now() + interval '3 days');
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 12, "hora": "10:00"}]'::jsonb;
  perform actualizar_tarea(a, p_fecha_limite => now() + interval '12 days');
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 12, "hora": "10:00"}]'::jsonb;
  assert not exists (select 1 from v_propuestas where materia = 'BRS4040'), 'ya coinciden';
  update tareas set estado = 'hecha' where id = a;
  execute leer into r using '[{"uid": "u1", "titulo": "Taller 1", "dias": 20}]'::jsonb;
  assert (select (fecha_limite at time zone tz_local())::date - hoy = 12 from tareas where id = a) and not exists (select 1 from v_propuestas where materia = 'BRS4040'), 'lo entregado no se toca';

  -- Lo que ya tenias anotado se enlaza: el mismo dia toma la hora; otro dia, pregunta.
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values
    ('Taller 3 de normalización', 'taller', v_m, (hoy + 7 + time '23:59') at time zone tz_local()) returning id into b;
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values
    ('Parcial 2', 'parcial', v_m, (hoy + 9 + time '08:00') at time zone tz_local()) returning id into c;
  execute leer into r using '[{"uid": "u4", "titulo": "Taller 3", "dias": 7, "hora": "14:00"}, {"uid": "u5", "titulo": "Parcial 2", "dias": 11, "hora": "08:00", "tipo": "parcial"}, {"uid": "u6", "titulo": "Parcial 3", "dias": 11, "hora": "08:00", "tipo": "parcial"}]'::jsonb;
  assert (r->>'nuevas')::int = 1, 'solo el parcial 3 es nuevo: ' || r::text;
  assert (select to_char(fecha_limite at time zone tz_local(), 'HH24:MI') = '14:00' and titulo like '%normalización' from tareas where id = b), 'toma la hora y conserva tu titulo';
  assert (select (fecha_limite at time zone tz_local())::date - hoy = 9 from tareas where id = c)
     and exists (select 1 from propuestas where estado = 'pendiente' and payload->>'cambia' = c::text), 'el parcial 2, a la bandeja';

  -- Lo oido en clase queda con su cita y la fecha oficial.
  p1 := (registrar_propuesta('tarea', jsonb_build_object('titulo', 'Informe del laboratorio', 'materia', 'BRS4040', 'tipo', 'entrega',
           'fecha_limite', (hoy + 13)::text), 0.6, null, 'para la otra semana')->>'id')::uuid;
  execute leer into r using '[{"uid": "u7", "titulo": "Informe laboratorio", "dias": 15, "hora": "18:00", "tipo": "entrega"}]'::jsonb;
  assert (r->>'nuevas')::int = 0 and (select payload->>'fecha_limite' like '%T18:00' and confianza = 1 and cita_texto = 'para la otra semana'
            and payload->>'titulo' = 'Informe del laboratorio' from propuestas where id = p1), 'se junta con la de clase';

  -- Varias con el mismo nombre: cada una con la que cae su dia.
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values
    ('Control', 'quiz', v_m, (hoy + 14 + time '10:00') at time zone tz_local()) returning id into b;
  execute leer into r using '[{"uid": "u8", "titulo": "Control (7 ene)", "dias": 7, "hora": "10:00", "tipo": "quiz"}, {"uid": "u9", "titulo": "Control (14 ene)", "dias": 14, "hora": "10:00", "tipo": "quiz"}]'::jsonb;
  assert (r->>'nuevas')::int = 1 and (select tarea_id = b from brightspace_entregas where uid = 'u9')
     and (select tarea_id is null from brightspace_entregas where uid = 'u8'), 'la del dia 14 es la que ya estaba: ' || r::text;
  assert misma_entrega('Control', 'Control (14 ene)') and not misma_entrega('Parcial 1', 'Parcial 2'), 'la fecha al lado no la hace otra';
  assert (registrar_propuesta('tarea', jsonb_build_object('titulo', 'Control', 'materia', 'BRS4040', 'tipo', 'quiz'))->>'duplicada')::boolean, 'dicho en clase despues, no se repite';

  -- Descartada, no vuelve; pero si se descarto por vencida y dan mas plazo, si.
  select propuesta_id into p1 from brightspace_entregas where uid = 'u6';
  perform rechazar_propuestas(array[p1]);
  execute leer into r using '[{"uid": "u6", "titulo": "Parcial 3", "dias": 12, "hora": "08:00", "tipo": "parcial"}]'::jsonb;
  assert (r->>'nuevas')::int = 0, 'la descartaste';
  update brightspace_entregas set fecha = now() - interval '1 day' where uid = 'u6';
  execute leer into r using '[{"uid": "u6", "titulo": "Parcial 3", "dias": 12, "hora": "08:00", "tipo": "parcial"}]'::jsonb;
  assert (r->>'nuevas')::int = 1, 'mas plazo: ' || r::text;

  -- El estado para el panel.
  perform fallo_brightspace('el enlace ya no sirve');
  r := estado_brightspace();
  assert (r->>'conectado')::boolean and r->>'error' = 'el enlace ya no sirve' and r->>'bien_en' is not null, r::text;
  perform guardar_brightspace('[]', '[{"titulo": "Algo"}]');
  assert estado_brightspace()->>'error' is null and estado_brightspace() #>> '{resto,0,titulo}' = 'Algo', 'al volver a leer, se quita';
end $$;

\echo '41. MAPA: un tema se gana con pruebas'
-- agente_app no puede crear funciones, ni temporales: lo que repiten los
-- bloques 41 a 45 va como texto y se corre con EXECUTE.
-- responde: una respuesta cerrada. Tema, que (opcion, trampa, abierta o
-- explicacion), si acerto, confianza, hace cuantos dias y tipo de quiz.
do $d$ begin
perform set_config('pruebas.responde', $q$ do $r$
declare v_que text := %2$L; v_q uuid; v_p uuid;
begin
  v_q := (guardar_quiz(jsonb_build_object(
    'materia_id', (select materia_id from temas where id = %1$L), 'tipo', case v_que when 'explicacion' then v_que else %6$L end,
    'preguntas', jsonb_build_array(jsonb_build_object('tipo', case when v_que in ('opcion', 'trampa') then 'opcion' else 'abierta' end,
      'tema_id', %1$L, 'concepto', 'c' || random(), 'enunciado', 'e' || random(), 'solucion', 's', 'opciones', '["bien", "casi", "no", "nunca"]'::jsonb,
      'trampa', case v_que when 'trampa' then 'eso es de otra cosa' end, 'gemela', case v_que when 'trampa' then 'g' || random() end)))) ->> 'id')::uuid;
  select id into v_p from preguntas where quiz_id = v_q;
  perform cerrar_pregunta(v_p, %3$L, %4$L);
  update preguntas set respondida_en = now() - make_interval(days => %5$L) where id = v_p;
  perform set_config('pruebas.pregunta', v_p::text, true);
end $r$ $q$, true);
-- va: como esta un tema.
perform set_config('pruebas.va', 'select to_jsonb(e) from temas t, estado_temas(t.materia_id) e where t.id = $1 and e.tema_id = t.id', true);
end $d$;

do $$
declare
  v_m uuid := resolver_materia('TST1001'); a uuid; b uuid; c uuid; v_t uuid; j jsonb;
  resp text := current_setting('pruebas.responde'); va text := current_setting('pruebas.va');
begin
  insert into temas (materia_id, nombre) values (v_m, 'Mapa uno') returning id into a;
  insert into temas (materia_id, nombre) values (v_m, 'Mapa dos') returning id into b;
  insert into temas (materia_id, nombre) values (v_m, 'Mapa tres') returning id into c;
  execute format(resp, a, 'opcion', true, 1, 40, 'quiz');
  execute va into j using a;
  assert j ->> 'recuerda' is null and not (j ->> 'fallo')::boolean, 'adivinar no prueba nada, ni a favor ni en contra: ' || j;
  execute format(resp, a, 'opcion', true, 3, 30, 'quiz');
  execute va into j using a;
  assert j ->> 'recuerda' is not null and j ->> 'aplica' is null and j ->> 'explica' is null, 'una de memoria: ' || j;
  execute format(resp, a, 'trampa', true, 2, 29, 'quiz');
  execute format(resp, a, 'explicacion', true, 2, 28, 'quiz');
  execute va into j using a;
  assert j ->> 'aplica' is not null and j ->> 'explica' is not null and j ->> 'corona' is null, 'las tres, pero en la misma semana: ' || j;
  assert tema_en_mapa(a) ->> 'vuelve' = (current_date - 23)::text, 'la corona se puede ganar a los 7 dias del primer acierto';

  execute format(resp, a, 'opcion', true, 2, 20, 'quiz');
  execute va into j using a;
  assert (j ->> 'corona')::timestamptz::date = current_date - 20 and not (j ->> 'agrietada')::boolean, 'diez dias despues: ' || j;
  assert (j ->> 'vence')::date = current_date - 20 + 40, 'dura cuatro veces lo que va del primer acierto al ultimo: ' || j;
  execute format(resp, a, 'opcion', false, 2, 3, 'quiz');
  execute va into j using a;
  assert (j ->> 'agrietada')::boolean, 'fallar la agrieta';
  execute format(resp, a, 'opcion', true, 2, 0, 'quiz');
  execute va into j using a;
  assert not (j ->> 'agrietada')::boolean and (j ->> 'corona')::timestamptz::date = current_date - 20, 'un acierto la repara, con la fecha en que se gano: ' || j;

  -- Dejarla vencer: las pruebas siguen, la corona no.
  execute format(resp, b, 'trampa', true, 3, 90, 'quiz');
  execute format(resp, b, 'explicacion', true, 3, 89, 'quiz');
  execute format(resp, b, 'opcion', true, 3, 82, 'quiz');
  execute va into j using b;
  assert (j ->> 'vence')::date = current_date - 82 + 32 and (j ->> 'agrietada')::boolean and j ->> 'recuerda' is not null, 'vencida: ' || j;

  -- Una tarjeta cuenta otro dia, y fallarla no agrieta nada.
  insert into tarjetas (tema_id, materia_id, frente, reverso, creado_en)
  values (c, (select materia_id from temas where id = c), 'f mapa', 'r', now() - interval '5 days') returning id into v_t;
  insert into repasos (tarjeta_id, calificacion, revisado_en) values (v_t, 3, now() - interval '5 days');
  execute va into j using c;
  assert j ->> 'recuerda' is null, 'el mismo dia que se creo no dice nada';
  insert into repasos (tarjeta_id, calificacion, revisado_en) values (v_t, 3, now() - interval '3 days'), (v_t, 1, now());
  execute va into j using c;
  assert j ->> 'recuerda' is not null and not (j ->> 'fallo')::boolean, 'otro dia, si';

  -- Explicar se logra puliendo: vale el intento que queda completo, y cada
  -- uno guarda cuantas ideas traia.
  v_t := (guardar_quiz(jsonb_build_object('materia_id', (select materia_id from temas where id = c), 'tipo', 'explicacion', 'tema_id', c,
    'preguntas', '[{"tipo": "abierta", "concepto": "Explicar", "enunciado": "Explica", "solucion": "a, b", "rubrica": [{"idea": "a"}, {"idea": "b"}]}]'::jsonb)) ->> 'id')::uuid;
  assert ver_quiz(v_t) #> '{preguntas,0,rubrica}' is null, 'las ideas no se ven antes';
  select registrar_intento(id, 'solo a', false, 'y lo otro?', 2, '{"cubre": 1, "de": 2}') -> 'quiz' into j from preguntas where quiz_id = v_t;
  assert jsonb_array_length(j #> '{preguntas,0,intentos}') = 1 and j #>> '{preguntas,0,intentos,0,cubre}' = '1', 'el detalle va dentro del intento: ' || (j #> '{preguntas,0,intentos}')::text;
  execute va into j using c;
  assert j ->> 'explica' is null and not (j ->> 'fallo')::boolean, 'a medias no es un fallo';
  select registrar_intento(id, 'a y b', true, 'ya', 2) -> 'quiz' into j from preguntas where quiz_id = v_t;
  assert (j #>> '{preguntas,0,acierto}')::boolean and jsonb_array_length(j #> '{preguntas,0,rubrica}') = 2, 'al lograrlo se ven';
  execute va into j using c;
  assert j ->> 'explica' is not null, 'y cuenta';

  -- Cada hueco deja su tarjeta: la idea por la que hubo que preguntar (b) y la
  -- que nunca se dijo (d). La a y la c, que salieron solas, no.
  v_t := (guardar_quiz(jsonb_build_object('materia_id', (select materia_id from temas where id = c), 'tipo', 'explicacion', 'tema_id', c,
    'preguntas', '[{"tipo": "abierta", "concepto": "Explicar", "enunciado": "Explica lo otro", "solucion": "todas", "rubrica": [
      {"idea": "Idea a", "pregunta": "Hueco a?"}, {"idea": "Idea b", "pregunta": "Hueco b?", "fuente": "Clase 1, min 3"},
      {"idea": "Idea c", "pregunta": "Hueco c?"}, {"idea": "Idea d"}]}]'::jsonb)) ->> 'id')::uuid;
  perform registrar_intento(id, 'a', false, 'y b?', 2, '{"cubre": 1, "de": 4, "ideas": [1], "hueco": {"n": 2}}') from preguntas where quiz_id = v_t;
  assert not exists (select 1 from tarjetas where tema_id = c and frente like 'Hueco%'), 'mientras lo intentas, ninguna';
  select registrar_intento(id, 'a, b y c', true, 'ya', 2, '{"cubre": 3, "de": 4, "ideas": [1, 2, 3]}') -> 'quiz' into j from preguntas where quiz_id = v_t;
  assert (select array_agg(frente || ' = ' || replace(reverso, E'\n\n', ' | ') order by frente) from tarjetas where tema_id = c and origen = 'error')
         = array['Hueco b? = Idea b | Se explicó en: Clase 1, min 3',
                 '¿Qué no puede faltar al explicar ' || (select nombre from temas where id = c) || '? (idea 4) = Idea d'],
    (select string_agg(frente || ' = ' || reverso, ' // ') from tarjetas where tema_id = c and origen = 'error');
  assert (select array_agg(x ->> 'tarjeta' is not null) from jsonb_array_elements(j #> '{preguntas,0,rubrica}') x) = '{f,t,f,t}'
     and (j #>> '{preguntas,0,tarjeta}')::boolean, 'y el quiz dice cuales';
  -- Otra vez el mismo hueco: la tarjeta que ya existe, no una copia.
  v_t := (guardar_quiz(jsonb_build_object('materia_id', (select materia_id from temas where id = c), 'tipo', 'explicacion', 'tema_id', c,
    'preguntas', '[{"tipo": "abierta", "concepto": "Explicar", "enunciado": "Explica lo otro", "solucion": "b", "rubrica": [{"idea": "Idea b", "pregunta": "Hueco b?"}]}]'::jsonb)) ->> 'id')::uuid;
  perform terminar_quiz(v_t);
  assert (select tarjeta_id is null and not acierto from preguntas where quiz_id = v_t), 'sin intentarlo no se sabe que falta';
  update preguntas set respondida_en = null, acierto = null where quiz_id = v_t;
  perform registrar_intento(id, 'nada', false, 'y b?', 2, '{"cubre": 0, "de": 1, "ideas": [], "hueco": {"n": 1}}') from preguntas where quiz_id = v_t;
  perform revelar_pregunta(id) from preguntas where quiz_id = v_t;
  assert (select count(*) from tarjetas where frente = 'Hueco b?') = 1 and (select tarjeta_id is not null from preguntas where quiz_id = v_t), 'sin repetir la tarjeta';

  -- Lo de un simulacro cuenta al entregarlo: antes, el mapa diria como va.
  execute format(resp, c, 'trampa', true, 3, 0, 'simulacro');
  v_t := current_setting('pruebas.pregunta');
  update quices set terminado_en = null where id = (select quiz_id from preguntas where id = v_t);
  execute va into j using c;
  assert j ->> 'aplica' is null, 'sin entregar no se ve';
  update quices set terminado_en = now() where id = (select quiz_id from preguntas where id = v_t);
  execute va into j using c;
  assert j ->> 'aplica' is not null, 'entregado, si';
end $$;

\echo '42. CREIAS SABERLO: vuelve a los 3 dias, y en su version gemela a la semana'
do $$
declare
  v_m uuid := resolver_materia('TST1001'); a uuid; p uuid; q uuid; x preguntas; r preguntas; j jsonb;
  resp text := current_setting('pruebas.responde'); va text := current_setting('pruebas.va');
begin
  insert into temas (materia_id, nombre) values (v_m, 'Creias uno') returning id into a;
  execute format(resp, a, 'trampa', false, 2, 5, 'quiz');
  p := current_setting('pruebas.pregunta');
  assert not exists (select 1 from v_creias where pregunta_id = p), 'dudando no cuenta';
  execute format(resp, a, 'trampa', false, 3, 2, 'quiz');
  p := current_setting('pruebas.pregunta');
  assert (select vuelve = current_date + 1 and van = 0 from v_creias where pregunta_id = p), 'a los tres dias';
  update preguntas set respondida_en = now() - interval '10 days' where id = p;
  select * into r from preguntas where id = p;

  j := repetir_preguntas(array[p]);
  assert (j ->> 'ok')::boolean and (j ->> 'preguntas')::int = 1, j::text;
  q := (j ->> 'id')::uuid;
  assert repetir_preguntas(array[p]) ->> 'id' = q::text, 'si ya esta abierto se sigue ese';
  select * into x from preguntas where quiz_id = q;
  assert x.repite_id = p and x.enunciado = r.enunciado and x.opciones[x.correcta] = 'bien' and x.opciones[x.trampa_opcion] = 'casi',
    'la fallaste: vuelve la misma, con la misma trampa';
  perform responder_pregunta(x.id, x.correcta, 3);
  update preguntas set respondida_en = now() - interval '7 days' where id = x.id;
  execute va into j using a;
  assert j ->> 'recuerda' is not null and j ->> 'aplica' is null, 'repetir la misma es recordar, no aplicar';
  assert (select vuelve = current_date and van = 1 from v_creias where pregunta_id = p), 'una semana mas';

  q := (repetir_preguntas(array[x.id]) ->> 'id')::uuid;
  select * into x from preguntas where quiz_id = q;
  assert x.repite_id = p and x.enunciado = r.gemela and x.opciones[x.correcta] = 'casi' and x.opciones[x.trampa_opcion] = 'bien',
    'la acertaste: sale la gemela, donde la trampa es la buena';
  assert ver_quiz(q) #>> '{preguntas,0,antes}' is null, 'antes de responder no se dice que ya la fallo';
  perform responder_pregunta(x.id, x.correcta, 3);
  assert ver_quiz(q) #>> '{preguntas,0,antes,en}' is null, 'la primera se cerro sin elegir opcion';
  assert not exists (select 1 from v_creias where pregunta_id = p), 'dos seguidas: sale de la lista';
  execute va into j using a;
  assert j ->> 'aplica' is not null, 'la gemela no la habias visto';

  -- Lo que queda sin responder de un repaso no se acumula.
  execute format(resp, a, 'opcion', false, 3, 9, 'quiz');
  p := current_setting('pruebas.pregunta');
  q := (repetir_preguntas(array[p]) ->> 'id')::uuid;
  execute format(resp, a, 'opcion', false, 3, 9, 'quiz');
  perform repetir_preguntas(array[p, current_setting('pruebas.pregunta')::uuid]);
  assert not exists (select 1 from quices where id = q), 'el que no se empezo desaparece';
  assert (select count(*) from quices where materia_id = v_m and tipo = 'otra_vez' and terminado_en is null) = 1, 'queda uno abierto';
  -- Una por tema para las coronas; y de cual no hay.
  insert into temas (materia_id, nombre) values (v_m, 'Creias dos') returning id into q;
  j := repasar_temas(array[a, q]);
  assert (j ->> 'preguntas')::int = 1 and jsonb_array_length(j -> 'sin_preguntas') = 1, j::text;
end $$;

\echo '43. PRUEBA DE UBICACION: pocas preguntas que digan mucho'
do $$
declare
  v_m uuid; t uuid[]; v_c uuid; v_x uuid; v_q uuid; j jsonb;
  resp text := current_setting('pruebas.responde'); va text := current_setting('pruebas.va');
begin
  call sp_registrar_materia('Semestre de prueba', 'TST1003', '9993', 'Ubicar', null, null, null, null, v_m);
  insert into sesiones_clase (materia_id, fecha) values (v_m, current_date - 20) returning id into v_c;
  -- 1 <- 2 <- 3 <- 4 (cada uno necesita el anterior); 5 y 6 sueltos
  for i in 1 .. 6 loop
    insert into temas (materia_id, nombre) values (v_m, 'Ubicar ' || i) returning id into v_x;
    t[i] := v_x;
    insert into sesion_temas values (v_c, v_x);
  end loop;
  insert into tema_requiere values (t[2], t[1]), (t[3], t[2]), (t[4], t[3]);
  assert (select array_agg(tema_id) from temas_para_ubicar(v_m, null, 1)) = array[t[4]], 'primero el que mas dice';
  assert (select count(*) from temas_para_ubicar(v_m)) = 3, 'lo que sostiene al 4 no se pregunta aparte';
  assert mapa_de(v_m) #>> '{siguiente,tipo}' = 'ubicar', 'sin ninguna respuesta, se empieza por ubicarse';

  execute format(resp, t[4], 'trampa', true, 3, 0, 'ubicacion');
  assert (select count(*) from estado_temas(v_m) where por = t[4] and tema_id = any (t[1:3])) = 3, 'acertar el 4 deja los otros como probables';
  assert (select array_agg(tema_id order by tema_id) from temas_para_ubicar(v_m)) = (select array_agg(x order by x) from unnest(t[5:6]) x), 'y ya no se preguntan';
  assert mapa_de(v_m) #>> '{siguiente,tipo}' = 'tema', 'con uno de seis respondido, sigue el camino';
  insert into temas (materia_id, nombre) select v_m, 'Relleno ' || i from generate_series(1, 14) i;
  assert mapa_de(v_m) #>> '{siguiente,tipo}' = 'ubicar', 'con uno de veinte, todavia conviene ubicarse';
  delete from temas where materia_id = v_m and nombre like 'Relleno %';
  -- Fallar el 2 pesa mas que haber acertado el 4: el 2 ya no es probable.
  execute format(resp, t[2], 'opcion', false, null, 0, 'ubicacion');
  execute va into j using t[2];
  assert j ->> 'por' is null and (j ->> 'fallo')::boolean, j::text;
  assert not exists (select 1 from tarjetas where tema_id = t[2]) and not exists (select 1 from v_conceptos where tema_id = t[2]),
    'dejarla en blanco al ubicarse no crea tarjeta ni concepto flojo';

  -- A ciegas: hasta entregar no se ve nada.
  v_q := (guardar_quiz(jsonb_build_object('materia_id', v_m, 'tipo', 'ubicacion', 'preguntas', jsonb_build_array(
    jsonb_build_object('tema_id', t[5], 'concepto', 'x', 'enunciado', 'x', 'solucion', 'x', 'opciones', '["a","b","c","d"]'::jsonb),
    jsonb_build_object('tema_id', t[6], 'concepto', 'y', 'enunciado', 'y', 'solucion', 'y', 'opciones', '["a","b","c","d"]'::jsonb)))) ->> 'id')::uuid;
  select id into v_x from preguntas where quiz_id = v_q and orden = 1;
  j := responder_pregunta(v_x, 1, 3) -> 'quiz';
  assert (j ->> 'a_ciegas')::boolean and j ->> 'aciertos' is null and j #>> '{preguntas,0,correcta}' is null, 'no dice como va: ' || j;
  assert mapa_de(v_m) ->> 'ubicacion' = v_q::text, 'el mapa recuerda la que quedo a medias';
  j := terminar_quiz(v_q) -> 'quiz';
  assert j #>> '{preguntas,0,correcta}' is not null and j ->> 'aciertos' is not null, 'al entregar, si';
end $$;

\echo '44. NIVELES: orden, reto y siguiente paso'
do $$
declare
  v_m uuid; a uuid; b uuid; c uuid; d uuid; n1 uuid; n2 uuid; v_c1 uuid; v_c2 uuid; v_q uuid; v_x uuid; j jsonb;
  resp text := current_setting('pruebas.responde');
begin
  call sp_registrar_materia('Semestre de prueba', 'TST1004', '9992', 'Niveles', null, null, null, null, v_m);
  perform guardar_programa(v_m, '{"unidades": [{"nombre": "PRIMERA UNIDAD", "puntos": ["Uno", "Dos", "Por ver"]}, {"nombre": "SQL"}]}');
  insert into niveles (materia_id, unidad_id) select v_m, id from programa_puntos where materia_id = v_m and unidad = 2 and orden = 0 returning id into n2;
  insert into niveles (materia_id, unidad_id) select v_m, id from programa_puntos where materia_id = v_m and unidad = 1 and orden = 0 returning id into n1;
  assert (select array_agg(nombre order by numero) from niveles_de(v_m)) = '{Primera unidad,SQL}', 'en el orden del programa y sin gritar';
  assert not exists (select 1 from niveles_de(v_m) where sin_nombre), 'el nombre de la unidad basta';

  insert into sesiones_clase (materia_id, fecha) values (v_m, current_date - 60) returning id into v_c1;
  insert into sesiones_clase (materia_id, fecha) values (v_m, current_date - 50) returning id into v_c2;
  -- Sin unidad, manda la fecha del tema del medio. Aqui empatan: primero el que empezo antes, no el de menor id.
  insert into niveles (id, materia_id, nombre) values ('00000000-0000-4000-8000-000000000001', v_m, 'Empezo despues'),
                                                      ('ffffffff-ffff-4fff-bfff-ffffffffffff', v_m, 'Empezo antes');
  insert into temas (materia_id, nombre, nivel_id) values
    (v_m, 'E1', '00000000-0000-4000-8000-000000000001'), (v_m, 'E2', '00000000-0000-4000-8000-000000000001'),
    (v_m, 'E3', 'ffffffff-ffff-4fff-bfff-ffffffffffff'), (v_m, 'E4', 'ffffffff-ffff-4fff-bfff-ffffffffffff'), (v_m, 'E5', 'ffffffff-ffff-4fff-bfff-ffffffffffff');
  insert into sesion_temas select case nombre when 'E3' then v_c1 else v_c2 end, id from temas where materia_id = v_m and nombre like 'E_';
  assert (select array_agg(nombre order by numero) from niveles_de(v_m)) = '{Primera unidad,SQL,Empezo antes,Empezo despues}', 'un empate lo gana el que empezo antes';
  delete from temas where materia_id = v_m and nombre like 'E_';
  delete from niveles where materia_id = v_m and unidad_id is null;

  insert into temas (materia_id, nombre, nivel_id) values (v_m, 'Uno', n1) returning id into a;
  insert into temas (materia_id, nombre, nivel_id) values (v_m, 'Dos', n1) returning id into b;
  insert into temas (materia_id, nombre, nivel_id) values (v_m, 'Tres', n2) returning id into c;
  insert into sesion_temas values (v_c2, a), (v_c1, b), (v_c1, c);
  perform ubicar_temas(v_m);
  j := mapa_de(v_m);
  assert j #>> '{niveles,0,por_ver,0,nombre}' = 'Por ver' and jsonb_array_length(j #> '{niveles,0,por_ver}') = 1, 'lo que falta del programa: ' || (j #> '{niveles,0,por_ver}')::text;
  assert j #>> '{siguiente,tema}' = 'Dos', 'primero lo que se vio primero: ' || (j -> 'siguiente')::text;
  -- Dos necesita Tres, que esta en el segundo nivel: primero la base.
  insert into tema_requiere values (b, c), (a, b);
  j := mapa_de(v_m);
  assert j #>> '{siguiente,tema}' = 'Tres' and j #>> '{siguiente,para}' = 'Dos', 'la base primero: ' || (j -> 'siguiente')::text;
  assert j #>> '{niveles,0,temas,0,tema}' = 'Dos' and (j #>> '{niveles,0,temas,0,falta}')::boolean, 'en el camino, cada tema despues de lo que necesita';

  -- Coronar los dos del primer nivel abre su reto.
  foreach v_x in array array[a, b] loop
    execute format(resp, v_x, 'abierta', true, 3, 30, 'quiz');
    execute format(resp, v_x, 'explicacion', true, 3, 29, 'quiz');
  end loop;
  j := mapa_de(v_m);
  assert j #>> '{siguiente,tipo}' = 'corona' and (j #>> '{siguiente,n}')::int = 2, 'ya paso la semana: ' || (j -> 'siguiente')::text;
  assert not (j #>> '{niveles,0,reto,abre}')::boolean, 'todavia no';
  execute format(resp, a, 'opcion', true, 3, 10, 'quiz');
  execute format(resp, b, 'opcion', true, 3, 10, 'quiz');
  j := mapa_de(v_m);
  assert (j #>> '{niveles,0,reto,abre}')::boolean and j #>> '{siguiente,tipo}' = 'reto' and j #>> '{siguiente,nivel_id}' = n1::text, (j -> 'siguiente')::text;

  v_q := (guardar_quiz(jsonb_build_object('materia_id', v_m, 'nivel_id', n1, 'tipo', 'reto', 'preguntas', (
    select jsonb_agg(jsonb_build_object('tema_id', case when i % 2 = 0 then a else b end, 'concepto', 'r' || i, 'enunciado', 'r' || i,
      'solucion', 's', 'opciones', '["a","b","c","d"]'::jsonb)) from generate_series(1, 5) i))) ->> 'id')::uuid;
  assert mapa_de(v_m) #>> '{niveles,0,reto,quiz_id}' = v_q::text, 'el reto a medias se retoma';
  perform cerrar_pregunta(id, orden <= 3, 3) from preguntas where quiz_id = v_q;
  assert (select reto_en is null and reto_mejor = 60 from niveles_de(v_m) where nivel_id = n1), '60 % no alcanza';
  update preguntas set acierto = true where quiz_id = v_q and orden = 4;
  assert (select reto_en is not null and reto_mejor = 80 from niveles_de(v_m) where nivel_id = n1), 'con 80 % se supera';
  -- Un tema nuevo no quita lo ganado.
  insert into temas (materia_id, nombre, nivel_id) values (v_m, 'Recien visto', n1) returning id into d;
  insert into sesion_temas values (v_c2, d);
  j := mapa_de(v_m);
  assert j #>> '{niveles,0,reto,en}' is not null and (j #>> '{niveles,0,coronas}')::int = 2 and jsonb_array_length(j #> '{niveles,0,temas}') = 3, 'sigue superado';
  -- Lo del parcial que viene va primero.
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values ('Parcial zz', 'parcial', v_m, now() + interval '5 days');
  j := mapa_de(v_m);
  assert (j #>> '{examen,dias}')::int = 5 and (j #>> '{siguiente,examen}')::boolean, j - 'niveles' || '{}';
  assert (select jsonb_array_length(w -> 'tramos') >= 2 and jsonb_path_query_array(w, '$.tramos[*] ? (@.superado == true)') #>> '{0,coronas}' is not null
          from jsonb_array_elements(mundos()) w where w ->> 'codigo' = 'TST1004'), 'y en la portada';
end $$;

\echo '45. MAPA: nombres, mover, unir repetidos y no perder lo respondido'
do $$
declare
  v_m uuid := resolver_materia('TST1001'); n uuid; o uuid; t1 uuid; t2 uuid; t3 uuid; v_c uuid; p uuid; j jsonb;
  resp text := current_setting('pruebas.responde');
begin
  insert into temas (materia_id, nombre) values (v_m, 'Unir uno') returning id into t1;
  insert into temas (materia_id, nombre) values (v_m, 'Unir dos') returning id into t2;
  insert into temas (materia_id, nombre) values (v_m, 'Unir tres') returning id into t3;
  insert into niveles (materia_id) values (v_m) returning id into n;
  update temas set nivel_id = n where id = t1;
  assert (select sin_nombre and nombre like 'Nivel %' from niveles_de(v_m) where nivel_id = n), 'sin programa, espera un nombre';
  perform nombrar_nivel(n, '  Lo   basico ', false);
  assert (select nombre from niveles where id = n) = 'Lo basico', 'lo nombra el modelo';
  perform nombrar_nivel(n, 'El mio');
  j := nombrar_nivel(n, 'Otro', false);
  assert not (j ->> 'ok')::boolean and (select nombre from niveles where id = n) = 'El mio', 'y no pisa el del estudiante';
  perform mover_de_nivel(t2, n);
  assert (select nivel_fijo and nivel_id = n from temas where id = t2), 'mover lo deja fijo';
  insert into niveles (materia_id) select id from materias where codigo = 'TST1004' returning id into o;
  assert not (mover_de_nivel(t2, o) ->> 'ok')::boolean, 'a otra materia no';

  -- Parecidos: casi iguales y de clases distintas. El numero distingue.
  update temas set embedding = array_fill(0.1::real, array[384])::vector where id in (t1, t2, t3);
  update temas set nombre = 'Unir 3' where id = t3;
  assert (select count(*) from temas_parecidos(v_m) x where x.a in (t1, t2, t3) or x.b in (t1, t2, t3)) = 1, 'uno y dos; el 3 es otro';
  insert into temas_distintos values (least(t1, t2), greatest(t1, t2));
  assert not exists (select 1 from temas_parecidos(v_m) x where x.a in (t1, t2) and x.b in (t1, t2)), 'si dices que son distintos no se insiste';

  insert into sesiones_clase (materia_id, fecha, hora_inicio) values (v_m, current_date - 3, '06:00') returning id into v_c;
  insert into sesion_temas values (v_c, t1), (v_c, t2);
  insert into tema_requiere values (t2, t3), (t1, t2);
  execute format(resp, t2, 'trampa', false, 3, 1, 'quiz');
  p := current_setting('pruebas.pregunta');
  j := fusionar_temas(t1, t2);
  assert (j ->> 'ok')::boolean and not exists (select 1 from temas where id = t2), j::text;
  assert (select tema_id = t1 from preguntas where id = p) and exists (select 1 from tarjetas where tema_id = t1), 'las preguntas y tarjetas pasan';
  assert (select array_agg(requiere_id) from tema_requiere where tema_id = t1) = array[t3], 'y lo que necesitaba, sin quedar necesitandose a si mismo';
  assert not (fusionar_temas(t1, t1) ->> 'ok')::boolean, 'uno consigo mismo no';

  -- Al rehacer la extraccion, un tema que ya respondiste no se borra.
  delete from sesion_temas where tema_id in (t1, t3);
  delete from tarjetas where tema_id = t1;
  perform podar_temas_huerfanos('TST1001');
  assert exists (select 1 from temas where id = t1) and not exists (select 1 from temas where id = t3), 'el respondido queda; el suelto no';
end $$;

\echo '50. SESION GUIADA: que toca hoy'
do $$
declare
  a uuid; b uuid; c uuid; v_m uuid; v_n uuid; v_c uuid; v_t uuid; v_p uuid; i int; j jsonb;
  resp text := current_setting('pruebas.responde');
  -- La mezcla en corto: "GUA1001:2 GUB1002:2", en orden y con cuantos temas.
  mezcla text := $q$ select string_agg((x ->> 'codigo') || ':' || jsonb_array_length(x -> 'temas'), ' ' order by i)
                     from jsonb_array_elements(plan_guiada($1) -> 'pasos') p, jsonb_array_elements(p -> 'materias') with ordinality as m(x, i) $q$;
  s text;
begin
  delete from sesiones_estudio; delete from tarjetas; delete from tareas;
  call sp_configurar_semestre('Semestre guiado', current_date - 60, current_date + 60, 9, 'guiado', 'prueba', v_t);
  call sp_activar_semestre('Semestre guiado');
  call sp_registrar_materia('Semestre guiado', 'GUA1001', '8801', 'Guiada A', null, null, null, null, a);
  call sp_registrar_materia('Semestre guiado', 'GUB1002', '8802', 'Guiada B', null, null, null, null, b);
  call sp_registrar_materia('Semestre guiado', 'GUC1003', '8803', 'Guiada C', null, null, null, null, c);
  assert plan_guiada(25) -> 'pasos' = '[{"tipo": "cierre"}]', 'sin clases ni tarjetas no hay de que';
  assert not (empezar_guiada(25) ->> 'ok')::boolean and not exists (select 1 from sesiones_estudio), 'y no deja una sesion vacia';

  foreach v_m in array array[a, b, c] loop
    insert into niveles (materia_id) values (v_m) returning id into v_n;
    insert into sesiones_clase (materia_id, fecha) values (v_m, current_date - 40) returning id into v_c;
    for i in 1 .. 4 loop
      insert into temas (materia_id, nombre, nivel_id) values (v_m, 'Guiado ' || i, v_n) returning id into v_t;
      insert into sesion_temas values (v_c, v_t);
    end loop;
  end loop;
  execute mezcla into s using 25; assert s = 'GUA1001:3 GUB1002:3 GUC1003:3', 'sin nada que recordar, ese rato es para la mezcla: ' || s;

  -- Las tarjetas que tocan, hasta donde alcanza el tiempo.
  insert into tarjetas (materia_id, frente, reverso) select a, 'guiada ' || k, 'r' from generate_series(1, 9) k;
  assert plan_guiada(25) #>> '{pasos,0,tipo}' = 'recordar' and plan_guiada(25) #>> '{pasos,0,n}' = '9' and plan_guiada(10) #>> '{pasos,0,n}' = '7', 'siete en diez minutos';
  execute mezcla into s using 25; assert s = 'GUA1001:2 GUB1002:2 GUC1003:2', s;
  execute mezcla into s using 15; assert s = 'GUA1001:2 GUB1002:2', 'en poco tiempo, dos materias: ' || s;
  execute mezcla into s using 45; assert s = 'GUA1001:3 GUB1002:3 GUC1003:3', s;
  assert plan_guiada(5) ->> 'minutos' = '10' and plan_guiada(500) ->> 'minutos' = '90', 'con limites';

  -- La que acabas de practicar pasa al final, y su tema ganado ya no sale.
  select id into v_t from temas where materia_id = a and nombre = 'Guiado 1';
  execute format(resp, v_t, 'trampa', true, 3, 0, 'quiz');
  execute mezcla into s using 25; assert s = 'GUB1002:2 GUC1003:2 GUA1001:2', s;
  assert plan_guiada(25)::text not like '%' || v_t || '%', 'lo que ya recuerda y aplica no se pregunta';
  -- Al que solo se acordo le falta aplicarlo.
  select id into v_t from temas where materia_id = b and nombre = 'Guiado 1';
  execute format(resp, v_t, 'opcion', true, 3, 0, 'quiz');
  assert jsonb_path_exists(plan_guiada(25), format('$.pasos[*].materias[*].temas[*] ? (@.id == "%s" && @.falta == "aplica")', v_t)::jsonpath), 'pide aplicarlo';
  -- Y si ya aplico, explicarlo: solo en las largas.
  assert not jsonb_path_exists(plan_guiada(25), '$.pasos[*] ? (@.tipo == "explica")') and
         jsonb_path_query_first(plan_guiada(45), '$.pasos[*] ? (@.tipo == "explica")') ->> 'codigo' = 'GUA1001', 'primero el tema al que solo le falta eso';

  -- Un parcial cerca va primero, y en la ultima semana pesa el doble.
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values ('Parcial guiado', 'parcial', c, now() + interval '15 days') returning id into v_p;
  execute mezcla into s using 25; assert s like 'GUC1003:2 GU%:2 GU%:2', s;
  update tareas set fecha_limite = now() + interval '4 days' where id = v_p;
  execute mezcla into s using 25; assert s like 'GUC1003:4 GU%:2', s;
  delete from tareas;

  -- Punto flojo: lo de hoy todavia no; lo que creias saber gana a un fallo mas reciente.
  assert punto_flojo(3) is null, 'nada que corregir';
  select id into v_t from temas where materia_id = b and nombre = 'Guiado 2';
  execute format(resp, v_t, 'opcion', false, 2, 0, 'quiz');
  assert punto_flojo(3) is null, 'lo fallado hoy espera a manana';
  execute format(resp, v_t, 'opcion', false, 2, 1, 'quiz');
  j := punto_flojo(3);
  assert j ->> 'por' = 'fallo' and j ->> 'codigo' = 'GUB1002' and jsonb_array_length(j -> 'preguntas') = 1, j::text;
  select id into v_t from temas where materia_id = c and nombre = 'Guiado 2';
  execute format(resp, v_t, 'opcion', false, 3, 5, 'quiz');
  execute format(resp, v_t, 'opcion', true, 1, 6, 'quiz');
  j := punto_flojo(3);
  assert j ->> 'por' = 'creias' and j ->> 'codigo' = 'GUC1003' and jsonb_array_length(j -> 'preguntas') = 2, 'de una sola materia, y adivinar tambien es flojo: ' || j;
  assert punto_flojo(1) ->> 'n' = '1', 'hasta las que quepan';
  assert punto_flojo(1) -> 'preguntas' -> 0 = j -> 'preguntas' -> 0, 'primero lo que creias saber';
end $$;

\echo '51. SESION GUIADA: llevarla, dejarla a medias y cerrarla'
do $$
declare
  a uuid := resolver_materia('GUA1001'); b uuid := resolver_materia('GUB1002'); c uuid := resolver_materia('GUC1003');
  v_id uuid; v_x uuid; v_q uuid; v_q2 uuid; v_ex uuid; v_t uuid; v_ids uuid[]; j jsonb; i int;
begin
  -- Lo que el estudiante haya respondido de verdad hace un rato no entra en estas cuentas.
  update preguntas p set respondida_en = respondida_en - interval '1 day' from quices q
  where q.id = p.quiz_id and q.materia_id not in (a, b, c) and p.respondida_en > now() - interval '4 hours';

  j := empezar_guiada(25);
  assert (j ->> 'ok')::boolean and (select string_agg(x ->> 'tipo', ' ') from jsonb_array_elements(j #> '{sesion,pasos}') x) = 'recordar flojo mezcla cierre', j::text;
  v_id := j #>> '{sesion,id}';
  assert jsonb_array_length(j #> '{sesion,pasos,1,quices}') = 1 and j #> '{sesion,pasos,1,preguntas}' is null, 'el punto flojo ya tiene su quiz, y no se dice de que preguntas sale';
  assert empezar_guiada(45) #>> '{sesion,id}' = v_id::text and empezar_guiada(45) #>> '{sesion,minutos}' = '25', 'otra vez el boton: sigue la misma';
  assert not (iniciar_estudio(p_tema_id => (select id from temas where materia_id = a limit 1)) ->> 'ok')::boolean, 'una sesion a la vez';
  assert (tablero() #>> '{sesion_en_curso,guiada}')::boolean and tablero() #>> '{sesion_en_curso,titulo}' = 'Sesión guiada', 'asi la muestra Hoy';

  -- Empezo hace tres horas, estudio diez minutos y volvio ahora.
  update sesiones_estudio set inicio_real = now() - interval '180 minutes' where id = v_id;
  i := 0;
  for v_t in select id from tarjetas order by frente limit 2 loop
    i := i + 1;
    insert into repasos (tarjeta_id, calificacion, revisado_en) values (v_t, case i when 1 then 3 else 1 end, now() - make_interval(mins => 180 - 5 * i));
  end loop;
  j := ver_guiada();
  assert (j #>> '{pasos,0,van}')::int = 1, 'la que no supo sigue pendiente: ' || (j #> '{pasos,0}')::text;
  assert (j ->> 'van')::int = 20, 'cinco, cinco y una pausa que cuenta diez: ' || (j ->> 'van');
  j := paso_guiada(v_id, 0);
  assert (j #>> '{sesion,pasos,0,hecho}')::boolean and not (j #>> '{sesion,pasos,1,hecho}')::boolean, j::text;
  assert not (paso_guiada(v_id, 9) ->> 'ok')::boolean, 'ese paso no existe';

  -- La mezcla: un quiz por materia, en el orden en que se dieron.
  assert not (ver_guiada() #>> '{pasos,2,listo}')::boolean and (ver_guiada() #>> '{pasos,1,listo}')::boolean, 'la mezcla se esta escribiendo; el punto flojo ya esta';
  select jsonb_build_object('materia_id', a, 'titulo', 'Mezcla zz', 'preguntas', jsonb_agg(p)) into j
  from (select jsonb_build_object('tema_id', id, 'concepto', 'c', 'enunciado', 'mezcla ' || nombre, 'solucion', 's', 'opciones', '["a","b","c","d"]'::jsonb, 'trampa', 'otra cosa') as p
        from temas where materia_id = a and nombre in ('Guiado 2', 'Guiado 3')) x;
  i := (select count(*) from quices);
  assert not (preparar_guiada(v_id, 'explica', jsonb_build_array(j)) ->> 'ok')::boolean and (select count(*) from quices) = i, 'no hay paso de explicar: no guarda nada';
  j := preparar_guiada(v_id, 'mezcla', jsonb_build_array(jsonb_build_object('materia_id', b, 'preguntas', jsonb_build_array(
    jsonb_build_object('concepto', 'c', 'enunciado', 'mezcla b', 'solucion', 's', 'opciones', '["a","b","c","d"]'::jsonb))), j));
  assert (j #>> '{sesion,pasos,2,listo}')::boolean and jsonb_array_length(j #> '{sesion,pasos,2,quices}') = 2, j::text;
  v_q2 := j #>> '{sesion,pasos,2,quices,0}'; v_q := j #>> '{sesion,pasos,2,quices,1}';
  assert (select materia_id = b and tipo = 'guiada' from quices where id = v_q2) and (select materia_id = a from quices where id = v_q), 'en ese orden';
  assert resumen_practica() ->> 'quices' not like '%Mezcla zz%', 'no llena la lista de quices';

  select id into v_x from preguntas where quiz_id = v_q and enunciado = 'mezcla Guiado 2';
  perform responder_pregunta(v_x, (select correcta from preguntas where id = v_x), 3);
  j := terminar_guiada(v_id, '  me llevo la trampa  ');
  assert (j ->> 'ok')::boolean and (j ->> 'minutos')::int = 20 and j ->> 'frase' = 'me llevo la trampa', j::text;
  assert (j ->> 'preguntas')::int = 1 and (j ->> 'aciertos')::int = 1 and (j ->> 'tarjetas')::int = 2, j::text;
  assert j -> 'ganado' @> '[{"tema": "Guiado 2", "codigo": "GUA1001", "pruebas": ["recuerda", "aplica"]}]', 'lo que cambio en el mapa: ' || (j ->> 'ganado');
  assert (select count(*) from preguntas where quiz_id = v_q) = 1 and not exists (select 1 from quices where id = v_q2), 'lo que no respondio se retira';
  assert (select terminado_en is not null from quices where id = v_q), 'y el quiz queda cerrado';
  assert (select estado = 'completada' and fin_real = inicio_real + interval '20 minutes' from sesiones_estudio where id = v_id), 'con el tiempo de verdad';
  assert ver_guiada() is null, 'ya no esta en curso';

  -- La frase llega al cierre del dia, hasta que escriba la suya.
  delete from cierres;
  update sesiones_estudio set fin_real = now() where id = v_id;
  assert cierre_dia() ->> 'texto' = 'me llevo la trampa', cierre_dia() ->> 'texto';
  perform cerrar_dia('{"texto": "otra"}');
  assert cierre_dia() ->> 'texto' = 'otra', 'manda lo que escribio';

  -- Si a esta hora habia estudio agendado para un parcial, es ese.
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values ('Parcial guiado 2', 'parcial', c, now() + interval '3 days') returning id into v_ex;
  insert into sesiones_estudio (materia_id, tarea_id, inicio_programado, fin_programado, estado)
  values (c, v_ex, now() + interval '10 minutes', now() + interval '70 minutes', 'agendada') returning id into v_x;
  j := empezar_guiada(15);
  assert j #>> '{sesion,id}' = v_x::text, 'la agendada: ' || j;
  assert j #>> '{sesion,ultima,frase}' = 'me llevo la trampa', 'y le recuerda con que se quedo la vez pasada';
  update sesiones_estudio set inicio_real = now() - interval '8 minutes' where id = v_x;
  assert (terminar_sesion(v_x) ->> 'minutos')::int = 8, 'el boton de terminar de siempre tambien sirve';
  assert (select esfuerzo_real_min from tareas where id = v_ex) = 8, 'y cuenta para el parcial';
  -- La de un taller no: hacer el taller es otra cosa.
  update tareas set tipo = 'taller' where id = v_ex;
  insert into sesiones_estudio (materia_id, tarea_id, inicio_programado, fin_programado, estado)
  values (c, v_ex, now(), now() + interval '60 minutes', 'agendada') returning id into v_x;
  j := empezar_guiada(25);
  assert j #>> '{sesion,id}' <> v_x::text and (select estado from sesiones_estudio where id = v_x) = 'agendada', 'el taller sigue agendado';

  -- Aqui todo pasa en el mismo instante: lo de antes se corre una hora para que no parezca de esta sesion.
  -- Pasada la medianoche, menos: una hora atras ya seria ayer, y lo de ayer si se vuelve a preguntar.
  delete from repasos;
  update preguntas set respondida_en = respondida_en - least(interval '1 hour', (now() at time zone tz_local())::time - time '00:00')
  where respondida_en > now() - interval '30 minutes';

  -- Sin modelo: la mezcla sale de lo que ya vio otro dia, sin repetir lo del punto flojo ni tocar sus preguntas.
  v_id := j #>> '{sesion,id}';
  select id into v_t from temas where materia_id = c and nombre = 'Guiado 3';
  execute format(current_setting('pruebas.responde'), v_t, 'opcion', true, 3, 9, 'quiz');
  j := reserva_guiada(v_id);
  assert (j ->> 'ok')::boolean and (select count(*) from preguntas where quiz_id = (j #>> '{sesion,pasos,1,quices,0}')::uuid) = 2, 'el punto flojo sigue entero: ' || j;
  select array_agg(p.repite_id) into v_ids from preguntas p where p.quiz_id in (
    select jsonb_array_elements_text(x -> 'quices')::uuid from jsonb_array_elements(j #> '{sesion,pasos}') x);
  assert reserva_guiada(v_id) #> '{sesion,pasos}' = j #> '{sesion,pasos}', 'pedirla otra vez no cambia lo que ya hay';
  assert (j #>> '{sesion,pasos,2,reserva}')::boolean and not j #> '{sesion,pasos,0}' ? 'reserva', 'y el panel sabe que no son nuevas';
  assert cardinality(v_ids) = 4 and cardinality(v_ids) = (select count(distinct x) from unnest(v_ids) x), 'dos del punto flojo, una de B y otra de C: ' || v_ids::text;
  perform terminar_guiada(v_id);
  assert not exists (select 1 from preguntas p join quices q on q.id = p.quiz_id where q.tipo = 'guiada' and p.respondida_en is null and q.materia_id in (a, b, c)),
    'y no deja copias sueltas';
  assert not (preparar_guiada(v_id, 'mezcla', '[]') ->> 'ok')::boolean, 'si termino mientras se escribian, ya no entran';

  -- Abierta por error: no cuenta como estudio, y si era una agendada lo sigue siendo.
  assert not exists (select 1 from sesiones_estudio where id = v_id), 'esa ultima no tuvo actividad: no queda';
  update tareas set tipo = 'parcial' where id = v_ex;
  assert empezar_guiada(25) #>> '{sesion,id}' = v_x::text, 'ahora si es la del parcial';
  j := terminar_guiada(v_x);
  assert (j ->> 'vacia')::boolean and (select estado = 'agendada' and inicio_real is null and guia is null from sesiones_estudio where id = v_x), j::text;

  -- La que se dejo abierta ayer se cierra donde quedo, y hoy el plan es nuevo.
  v_id := empezar_guiada(25) #>> '{sesion,id}';
  update sesiones_estudio set inicio_real = now() - interval '20 hours' where id = v_id;
  update preguntas set respondida_en = respondida_en - interval '2 days' where respondida_en > now() - interval '1 day';
  insert into repasos (tarjeta_id, calificacion, revisado_en) select id, 3, now() - interval '19 hours 52 minutes' from tarjetas where frente = 'guiada 9';
  assert guiada_en_curso() is null, 'la de ayer ya no esta en curso';
  assert (select estado = 'completada' and fin_real = inicio_real + interval '8 minutes' from sesiones_estudio where id = v_id),
    'ocho minutos, no veinte horas: ' || (select (fin_real - inicio_real)::text from sesiones_estudio where id = v_id);
  -- Y la de hace un rato sigue en curso.
  v_id := empezar_guiada(25) #>> '{sesion,id}';
  update sesiones_estudio set inicio_real = now() - interval '5 hours' where id = v_id;
  assert guiada_en_curso() ->> 'id' = v_id::text, 'cinco horas despues todavia se puede seguir';
end $$;

\echo '52. BANCO DE PARCIALES: un ejercicio repetido es uno solo'
do $$
declare v_m uuid; v_sem uuid; t1 uuid; t2 uuid; t3 uuid; p1 uuid; p2 uuid; p3 uuid; p4 uuid; p5 uuid; v_e uuid; j jsonb; v_a jsonb; v_b jsonb; v_c jsonb; v_d jsonb;
begin
  assert mismo_enunciado('¿Cuántos bits tiene una trama de 8 KB a 33,6 Kbps?', 'Cuantos bits tiene una trama de 8 KB a 33,6 Kbps'), 'tildes y signos no lo hacen otro';
  assert mismo_enunciado('Seleccione la mascara que le corresponde a la subred de Ventas', 'Selecione la mascara que le coresponde a la subred de Ventas'), 'ni una errata';
  assert not mismo_enunciado('¿Cuántos bits tiene una trama de 8 KB a 33,6 Kbps?', '¿Cuántos bits tiene una trama de 24 KB a 33,6 Kbps?'), 'otros numeros, otro ejercicio';
  assert not mismo_enunciado('Una de estas SI corresponde a la capa de red', 'Una de estas NO corresponde a la capa de red'), 'un no lo cambia todo';
  assert not mismo_enunciado('Brasil, Argentina y Colombia comparten la red. Diga la mascara de Argentina', 'Brasil, Argentina y Colombia comparten la red. Diga la mascara de Colombia'),
    'las dos nombran a los mismos paises, y son dos';

  select id into v_sem from semestres where activo;
  insert into materias (semestre_id, codigo, nrc, nombre) values (v_sem, 'ZZB5200', '9952', 'Banco zz') returning id into v_m;
  insert into temas (materia_id, nombre) values (v_m, 'Capas zz') returning id into t1;
  insert into temas (materia_id, nombre) values (v_m, 'Mascaras zz') returning id into t2;
  insert into temas (materia_id, nombre) values (v_m, 'Rutas zz') returning id into t3;
  insert into materiales (materia_id, titulo, tipo, corte, ruta_archivo) values (v_m, 'P1 zz', 'evaluacion', 'Corte 1', 'zz/p1.pdf') returning id into p1;
  insert into materiales (materia_id, titulo, tipo, corte, ruta_archivo) values (v_m, 'P2 zz', 'evaluacion', 'Corte 1', 'zz/p2.pdf') returning id into p2;
  insert into materiales (materia_id, titulo, tipo, corte, ruta_archivo) values (v_m, 'Respuestas zz', 'evaluacion', 'Corte 1', 'zz/r.pdf') returning id into p3;
  insert into materiales (materia_id, titulo, tipo, corte, ruta_archivo) values (v_m, 'Escaneo zz', 'evaluacion', 'Corte 1', 'zz/e.pdf') returning id into p4;
  insert into materiales (materia_id, titulo, tipo, corte, ruta_archivo) values (v_m, 'Clase09 PARCIAL zz', 'evaluacion', 'Corte 1', 'zz/c.pdf') returning id into p5;
  insert into material_lecturas (material_id, estado, version, tamano_bytes, modificado_en, palabras)
    select x, 'lista', 1, 1, '2026-01-01', 300 from unnest(array[p1, p2, p3, p4, p5]) x;
  assert (select count(*) from evaluaciones_por_leer() where materia_id = v_m) = 4, 'los apuntes de una clase no son un parcial';

  v_a := jsonb_build_object('tipo', 'opcion', 'numero', '1', 'pagina', 1, 'concepto', 'Capa de la trama', 'enunciado', 'La trama es la unidad de datos de la capa que esta sobre la fisica. Esta capa es la de:',
    'opciones', jsonb_build_array('Red', 'Todas las anteriores', 'Enlace', 'Sesion', 'Transporte', 'Aplicacion'), 'temas', jsonb_build_array(t1));
  v_b := jsonb_build_object('tipo', 'opcion', 'numero', '2a', 'pagina', 1, 'concepto', 'Broadcast', 'enunciado', 'La direccion 10.0.0.255 con mascara /24 es de broadcast en su subred',
    'opciones', jsonb_build_array('Falso', 'Verdadero'), 'correcta', 2, 'solucion_de', 'archivo', 'temas', jsonb_build_array(t2, t1));
  v_c := jsonb_build_object('tipo', 'abierta', 'numero', '2b', 'pagina', 2, 'concepto', 'Dividir una red', 'contexto', 'Red 192.168.1.0/24', 'enunciado', 'Dividala en cuatro subredes iguales y diga la mascara de cada una', 'temas', jsonb_build_array(t2));
  v_d := jsonb_build_object('tipo', 'abierta', 'numero', '3', 'concepto', 'Montar la red', 'enunciado', 'Construya en el simulador la red de la figura y entregue el archivo', 'en_archivo', true, 'temas', jsonb_build_array(t3));
  j := guardar_evaluacion(p1, jsonb_build_object('clase', 'examen', 'archivo_en', '2026-01-01', 'leido_por', 'prueba', 'ejercicios', jsonb_build_array(v_a, v_b, v_c, v_d)));
  assert (j ->> 'nuevos')::int = 4, j::text;
  -- Tres puntos: el 2a y el 2b son uno solo.
  assert (select round(sum(peso), 2) = 1 from temas_de_parciales(v_m)), 'los temas se reparten todo el parcial';
  assert (select abs(peso - (1.0/3 + 1.0/18)) < 0.001 from temas_de_parciales(v_m) where tema_id = t1), 'un punto entero, y un tercio de medio';
  assert (select peso_parcial > 0.27 from temas where id = t2), 'y queda en el tema para el plan';

  -- Otro parcial trae el 1 con una errata y otro orden de opciones, y el 3 sale con puntos.
  j := guardar_evaluacion(p2, jsonb_build_object('clase', 'examen', 'archivo_en', '2026-01-01', 'leido_por', 'prueba', 'ejercicios', jsonb_build_array(
    v_a || jsonb_build_object('enunciado', 'La trama es la unidad de datos de la capa que esta sobre la fisca. Esta capa es la de:', 'opciones', jsonb_build_array('Enlace', 'Red', 'Sesion', 'Transporte', 'Aplicacion', 'Todas las anteriores'), 'valor', 1),
    jsonb_build_object('tipo', 'abierta', 'concepto', 'Ruta', 'enunciado', 'Escriba la ruta estatica de R1 hacia la red de Ventas', 'valor', 3, 'temas', jsonb_build_array(t3)))));
  assert (j ->> 'nuevos')::int = 1 and (j ->> 'ya_estaban')::int = 1, 'el repetido no se duplica: ' || j;
  assert (select examenes = 2 and de = 2 from temas_de_parciales(v_m) where tema_id = t1), 'salio en los dos';
  assert (select examenes = 1 from temas_de_parciales(v_m, array[p1]) where tema_id = t3) and not exists (select 1 from temas_de_parciales(v_m, array[p1]) where tema_id = t2), 'se puede mirar sin uno de ellos';

  -- La solucion del modelo cede ante la del archivo, y busca la opcion por su texto.
  select id into v_e from ejercicios where materia_id = v_m and concepto = 'Capa de la trama';
  perform solucionar_ejercicio(v_e, 1, 'Es la de red', null);
  j := guardar_evaluacion(p3, jsonb_build_object('clase', 'solucion', 'archivo_en', '2026-01-01', 'leido_por', 'prueba', 'ejercicios', jsonb_build_array(
    v_a || jsonb_build_object('opciones', jsonb_build_array('Enlace', 'Red', 'Sesion', 'Transporte', 'Aplicacion', 'Todas las anteriores')),
    v_c || jsonb_build_object('solucion', '/26: 255.255.255.192', 'solucion_de', 'archivo'))));
  assert (select solucion_de = 'modelo' from ejercicios where id = v_e), 'sin respuesta en el archivo no cambia nada';
  perform solucionar_ejercicio(v_e, null, null, 'otra cosa');
  assert (select correcta = 1 and duda is null from ejercicios where id = v_e), 'y lo resuelto no se pisa';
  update ejercicios set solucion_de = null, solucion = null, correcta = null where id = v_e;
  j := guardar_evaluacion(p3, jsonb_build_object('clase', 'solucion', 'archivo_en', '2026-01-01', 'leido_por', 'prueba', 'ejercicios', jsonb_build_array(
    v_a || jsonb_build_object('opciones', jsonb_build_array('Enlace', 'Red', 'Sesion', 'Transporte', 'Aplicacion', 'Todas las anteriores'), 'correcta', 1, 'solucion_de', 'archivo'),
    v_c || jsonb_build_object('solucion', '/26: 255.255.255.192', 'solucion_de', 'archivo'))));
  assert (select opciones[correcta] = 'Enlace' and solucion_de = 'archivo' from ejercicios where id = v_e), 'la primera de alla es la tercera de aca';
  assert (select de = 2 from temas_de_parciales(v_m) where tema_id = t1), 'un solucionario no es otro parcial';

  -- El mismo parcial escaneado otra vez no cuenta doble.
  perform guardar_evaluacion(p4, jsonb_build_object('clase', 'examen', 'archivo_en', '2026-01-01', 'leido_por', 'prueba', 'ejercicios', jsonb_build_array(v_a, v_b, v_c)));
  assert (select copia_de = p1 from v_evaluaciones where material_id = p4) and (select de = 2 from temas_de_parciales(v_m) where tema_id = t1), 'es copia del primero';
  assert not exists (select 1 from evaluaciones_por_leer() where materia_id = v_m), 'ya se leyeron todos';
  update material_lecturas set modificado_en = '2026-02-01' where material_id = p2;
  assert (select array_agg(material_id) = array[p2] from evaluaciones_por_leer() where materia_id = v_m), 'si el archivo cambia, se lee otra vez';
  assert not exists (select 1 from ejercicios_sin_solucion() where materia_id = v_m), 'y no se resuelve nada mientras falte leer';
  perform guardar_evaluacion(p2, jsonb_build_object('clase', 'no', 'archivo_en', '2026-02-01', 'leido_por', 'prueba'));
  assert (select count(*) from ejercicios where materia_id = v_m) = 4, 'al releerlo se va lo que solo estaba ahi';

  -- Un ejercicio sin tema espera a que haya temas nuevos.
  delete from ejercicio_temas where ejercicio_id = v_e;
  update ejercicios set temas_en = now() where id = v_e;
  assert not exists (select 1 from ejercicios_sin_tema() where id = v_e), 'sin temas nuevos no se insiste';
  update temas set creado_en = now() + interval '1 second' where id = t3;
  assert exists (select 1 from ejercicios_sin_tema() where id = v_e), 'con uno nuevo, si';
  perform enlazar_ejercicio(v_e, array[t1, t3]);
  assert (select tema_id = t1 from v_ejercicios where id = v_e), 'el principal es el primero';
  assert (fusionar_temas(t3, t1) ->> 'ok')::boolean;
  assert (select array_agg((tema_id, orden)) = array[(t3, 1::smallint)] from ejercicio_temas where ejercicio_id = v_e), 'al unir dos temas queda uno, y sigue siendo el principal';
end $$;

\echo '53. BANCO DE PARCIALES: practicar y lo que decide'
do $$
declare v_m uuid; v_mat uuid; t uuid[]; v_q uuid; j jsonb; x record; v_n int := 0; v_txt text; v_hoy date := (now() at time zone tz_local())::date; v_ex uuid; v_ses uuid; v_sin text;
begin
  select id into v_m from materias where codigo = 'ZZB5200';
  assert (quiz_de_banco(v_m, 'Corte 9') ->> 'ok')::boolean is false, 'de donde no hay, no sale';
  select id into v_mat from materiales where titulo = 'P1 zz';
  j := quiz_de_banco(v_m, p_material => v_mat);
  assert (j ->> 'preguntas')::int = 3, 'el del simulador no se practica: ' || j;
  v_q := (j ->> 'id')::uuid;
  j := ver_quiz(v_q);
  assert j #>> '{preguntas,0,opciones,5}' = 'Todas las anteriores', '"todas las anteriores" va al final: ' || (j #> '{preguntas,0,opciones}');
  assert j #> '{preguntas,1,opciones}' = '["Verdadero", "Falso"]', 'verdadero antes que falso';
  assert j #>> '{preguntas,2,enunciado}' like 'Red 192.168.1.0/24%Dividala%', 'con sus datos';
  assert not j #> '{preguntas,0}' ?| array['correcta', 'solucion', 'solucion_de', 'fuente'], 'la respuesta no sale antes de tiempo';
  for x in select * from preguntas where quiz_id = v_q order by orden loop
    if x.tipo = 'opcion' then
      assert x.opciones[x.correcta] in ('Enlace', 'Verdadero'), 'barajar no cambia la correcta';
      assert not (responder_pregunta(x.id, cardinality(x.opciones) + 1, 3) ->> 'ok')::boolean, 'una opcion que no hay';
      assert (responder_pregunta(x.id, x.correcta % cardinality(x.opciones) + 1, 3) ->> 'ok')::boolean;
    else
      perform registrar_intento(x.id, 'no se', false, 'Falta la mascara', 2);
      perform revelar_pregunta(x.id);
    end if;
  end loop;
  j := ver_quiz(v_q);
  assert j #>> '{preguntas,0,solucion_de}' = 'archivo' and j #>> '{preguntas,0,fuente}' like 'P1 zz, página 1, punto 1%', (j #> '{preguntas,0}')::text;
  assert (select count(*) from tarjetas where materia_id = v_m) = 2, 'las de opcion van al repaso; un punto de desarrollo no cabe en una tarjeta';
  assert (banco_de(v_m) ->> 'hechos')::int = 3 and (banco_de(v_m) ->> 'sabe')::int = 0, banco_de(v_m)::text;
  -- Lo que fallaste hoy espera; lo que fallaste hace dias vuelve de primero.
  update preguntas set respondida_en = now() - interval '4 days' where quiz_id = v_q and orden = 2;
  j := quiz_de_banco(v_m, p_n => 1);
  assert (select enunciado like 'La direccion 10.0.0.255%' from preguntas where quiz_id = (j ->> 'id')::uuid), 'vuelve la de hace cuatro dias';
  -- Al volver por "creias saberlo" sigue siendo del banco.
  assert (select pregunta_otra_vez(id) ->> 'solucion_de' = 'archivo' and pregunta_otra_vez(id) ->> 'ejercicio_id' is not null from preguntas where quiz_id = v_q and orden = 1);

  -- El plan: seis temas en tres sesiones y un repaso. Sin parciales viejos, dos por sesion.
  update tareas set estado = 'cancelada' where estado in ('pendiente', 'en_progreso');
  delete from sesiones_estudio where estado in ('propuesta', 'agendada');
  delete from quices where materia_id = v_m;
  delete from temas where materia_id = v_m;
  insert into sesiones_clase (materia_id, fecha) values (v_m, v_hoy - 5) returning id into v_ses;
  with n as (insert into temas (materia_id, nombre) select v_m, 'Tema ' || g || ' zz' from generate_series(1, 6) g returning id, nombre) select array_agg(id order by nombre) into t from n;
  insert into sesion_temas select v_ses, unnest(t);
  v_ex := (crear_tarea('Parcial 1 zz', 'ZZB5200', 'parcial', a_timestamp_local((v_hoy + 12)::text), 240) ->> 'id')::uuid;
  perform planificar(v_hoy, v_hoy + 13);
  select string_agg(motivo, ' | ' order by inicio_programado) into v_sin from sesiones_estudio where tarea_id = v_ex;
  assert v_sin = 'Estudia: Tema 1 zz, Tema 2 zz | Estudia: Tema 3 zz, Tema 4 zz | Estudia: Tema 5 zz, Tema 6 zz | Estudia: Repaso general y preguntas de todo lo que entra', v_sin;
  -- El 6 se ha llevado casi todo: se le da mas tiempo, sin dejar ninguno por fuera.
  delete from sesiones_estudio where tarea_id = v_ex;
  update temas set peso_parcial = 0.8 where id = t[6];
  update temas set peso_parcial = 0.2 where id = t[1];
  perform planificar(v_hoy, v_hoy + 13);
  select string_agg(motivo, ' | ' order by inicio_programado) into v_txt from sesiones_estudio where tarea_id = v_ex;
  assert v_txt = 'Estudia: Tema 1 zz, Tema 2 zz | Estudia: Tema 3 zz, Tema 4 zz, Tema 5 zz | Estudia: Tema 6 zz | '
    || 'Estudia: Repaso general y preguntas de todo lo que entra. Lo que más ha salido en parciales: Tema 6 zz, Tema 1 zz', v_txt;

  -- Y con el parcial cerca, la sesion guiada empieza por el.
  insert into niveles (materia_id, nombre) values (v_m, 'Nivel zz') returning id into v_mat;
  update temas set nivel_id = v_mat where materia_id = v_m;
  update tareas set fecha_limite = now() + interval '5 days' where id = v_ex;
  select m -> 'temas' into j from jsonb_array_elements(temas_para_mezclar(1, 3)) m where m ->> 'codigo' = 'ZZB5200';
  assert j #>> '{0,tema}' = 'Tema 6 zz' and j #>> '{1,tema}' = 'Tema 1 zz', 'primero lo que mas ha salido: ' || coalesce(j::text, 'nada');
end $$;

\echo '54. CICLO DE ESTUDIO: ejemplo resuelto, en papel, la ruta y el problema de la sesion'
do $$
declare v_m uuid; v_sem uuid; t1 uuid; t2 uuid; p1 uuid; v_ses uuid; j jsonb; v_q uuid; v_p uuid; v_e uuid; v_hoy date := (now() at time zone tz_local())::date; v_ex uuid;
  v_base jsonb := '{"tipo": "abierta", "solucion_de": "archivo"}';
begin
  select id into v_sem from semestres where activo;
  delete from quices where materia_id in (select id from materias where semestre_id = v_sem);
  delete from sesiones_estudio where estado in ('propuesta', 'agendada', 'en_progreso');
  update tareas set estado = 'cancelada' where estado in ('pendiente', 'en_progreso');
  insert into materias (semestre_id, codigo, nrc, nombre) values (v_sem, 'ZZC5400', '9954', 'Ciclo zz') returning id into v_m;
  assert not exists (select 1 from jsonb_array_elements(ruta_de_estudio()) x where x ->> 'codigo' = 'ZZC5400'), 'sin clases ni parciales no hay por donde ir';
  assert not (ejemplo_de_banco(v_m) ->> 'ok')::boolean, 'ni ejemplos';
  insert into temas (materia_id, nombre) values (v_m, 'Poco zz') returning id into t1;
  insert into temas (materia_id, nombre) values (v_m, 'Mucho zz') returning id into t2;
  insert into sesiones_clase (materia_id, fecha) values (v_m, v_hoy - 5) returning id into v_ses;
  insert into sesion_temas select v_ses, unnest(array[t1, t2]);
  insert into materiales (materia_id, titulo, tipo, corte, ruta_archivo) values (v_m, 'Ciclo P1 zz', 'evaluacion', 'Corte 1', 'zz/ciclo.pdf') returning id into p1;
  insert into material_lecturas (material_id, estado, version, tamano_bytes, modificado_en, palabras) values (p1, 'lista', 1, 1, '2026-01-01', 300);
  j := guardar_evaluacion(p1, jsonb_build_object('clase', 'examen', 'archivo_en', '2026-01-01', 'leido_por', 'prueba', 'ejercicios', jsonb_build_array(
    v_base || jsonb_build_object('numero', '1', 'pagina', 1, 'concepto', 'Uno', 'enunciado', 'Calcule la distancia minima del codigo dado', 'solucion', E'Primero se lista\nDespues se compara', 'temas', jsonb_build_array(t1)),
    v_base || jsonb_build_object('numero', '2', 'pagina', 1, 'concepto', 'Dos', 'enunciado', 'Halle la matriz generadora en forma estandar', 'solucion', E'Se reduce por filas\nQueda la identidad', 'temas', jsonb_build_array(t2), 'valor', 3),
    v_base || jsonb_build_object('numero', '3', 'pagina', 2, 'concepto', 'Tres', 'enunciado', 'Demuestre que el sindrome de una palabra valida es cero', 'solucion', 'Sale directo de la definicion', 'temas', jsonb_build_array(t2), 'valor', 3),
    '{"tipo": "opcion", "solucion_de": "archivo", "numero": "4", "concepto": "Cuatro", "enunciado": "Que corrige un codigo de distancia cinco", "opciones": ["Dos errores", "Cinco errores"], "correcta": 1}'::jsonb
      || jsonb_build_object('temas', jsonb_build_array(t1)))));
  assert (j ->> 'nuevos')::int = 4, j::text;

  -- El ejemplo: del tema que mas sale, con pasos y con otro parecido para despues.
  j := ejemplo_de_banco(v_m);
  assert j ->> 'concepto' = 'Dos' and (j ->> 'parecidos')::int = 1 and j ->> 'fuente' = 'Ciclo P1 zz, página 1, punto 2', j::text;
  v_e := (j ->> 'id')::uuid;
  assert ejemplo_de_banco(v_m, t1) ->> 'concepto' = 'Uno', 'del tema que se pide';
  assert ejemplo_de_banco(v_m, null, array[v_e]) ->> 'concepto' = 'Uno', 'otro ejemplo; el de un solo renglon no tiene pasos';
  assert ejemplo_de_banco(v_m, t2, array[v_e]) ->> 'error' like 'No quedan más%';
  j := quiz_de_banco(v_m, p_tema => t2, p_n => 1, p_problemas => true, p_sin => v_e);
  select id, concepto into v_p, j from (select id, to_jsonb(concepto) as concepto from preguntas where quiz_id = (j ->> 'id')::uuid) x;
  assert j = '"Tres"', 'ahora tu: uno parecido, no el que acabas de ver: ' || j;

  -- En papel: la solucion despues de decir que lo hiciste, y despues si te salio.
  assert not (en_papel(v_p, null) ->> 'ok')::boolean, 'falta que tan seguro';
  assert not (en_papel(v_p, 3, true) ->> 'ok')::boolean, 'primero hacerlo';
  j := en_papel(v_p, 3);
  assert j ->> 'solucion' = 'Sale directo de la definicion' and (select respondida_en is null from preguntas where id = v_p), j::text;
  perform en_papel(v_p, 1);
  assert (select jsonb_array_length(intentos) = 1 and confianza = 3 from preguntas where id = v_p), 'volver a mirar no es otro intento';
  assert (en_papel(v_p, null, true) ->> 'ok')::boolean;
  assert (select acierto and respondida_en is not null and confianza = 3 from preguntas where id = v_p), 'te salio';
  assert not (en_papel(v_p, null, false) ->> 'ok')::boolean, 'ya esta cerrada';
  -- Si antes lo escribiste mal, cuenta ese primer intento.
  j := quiz_de_banco(v_m, p_tema => t1, p_n => 1, p_problemas => true);
  select id into v_p from preguntas where quiz_id = (j ->> 'id')::uuid;
  perform registrar_intento(v_p, 'algo mal', false, 'No', 2);
  perform en_papel(v_p, 3);
  perform en_papel(v_p, null, true);
  assert (select not acierto and confianza = 2 from preguntas where id = v_p), 'cuenta el primer intento';
  j := quiz_de_banco(v_m, p_n => 1);
  select id into v_p from preguntas where quiz_id = (j ->> 'id')::uuid and tipo = 'opcion';
  assert v_p is null or not (en_papel(v_p, 3) ->> 'ok')::boolean, 'una de opcion no se hace en papel';

  -- La ruta: lo que falta decide el paso.
  delete from quices where materia_id = v_m;
  select x into j from jsonb_array_elements(ruta_de_estudio()) x where x ->> 'codigo' = 'ZZC5400';
  assert j ->> 'toca' = 'entiende' and (j ->> 'vistos')::int = 2 and (j ->> 'ejemplos')::int = 2 and (j ->> 'problemas')::int = 3, j::text;
  j := quiz_de_banco(v_m, p_tema => t2, p_n => 1, p_problemas => true);
  select id into v_p from preguntas where quiz_id = (j ->> 'id')::uuid;
  perform en_papel(v_p, 3); perform en_papel(v_p, null, true);
  select x into j from jsonb_array_elements(ruta_de_estudio()) x where x ->> 'codigo' = 'ZZC5400';
  assert (j ->> 'aplica')::int = 1 and j ->> 'toca' = 'mezcla', 'un problema resuelto cuenta como aplicarlo: ' || j;
  v_ex := (crear_tarea('Parcial ciclo zz', 'ZZC5400', 'parcial', a_timestamp_local((v_hoy + 5)::text), 60) ->> 'id')::uuid;
  select x into j from jsonb_array_elements(ruta_de_estudio()) x where x ->> 'codigo' = 'ZZC5400';
  assert j ->> 'toca' = 'simula' and (j ->> 'dias')::int = 5, 'con el parcial encima, un simulacro: ' || j;
  update preguntas set acierto = false, respondida_en = now() - interval '3 days' where id = v_p;
  update tareas set fecha_limite = now() + interval '15 days' where id = v_ex;
  select x into j from jsonb_array_elements(ruta_de_estudio()) x where x ->> 'codigo' = 'ZZC5400';
  assert j ->> 'toca' = 'corrige' and (j ->> 'errores')::int = 1, 'lo que fallaste otro dia: ' || j;

  -- La sesion guiada trae un problema de verdad, y la mezcla se acorta.
  j := plan_guiada(25);
  assert jsonb_path_exists(j, '$.pasos[*] ? (@.tipo == "resuelve" && @.codigo == "ZZC5400")'), j::text;
  assert jsonb_path_exists(j, '$.pasos[*] ? (@.tipo == "mezcla" && @.problema == false)'), 'el modelo ya no tiene que inventar otro: ' || j;
  assert not jsonb_path_exists(plan_guiada(15), '$.pasos[*] ? (@.tipo == "resuelve")'), 'en quince minutos no cabe';
  j := empezar_guiada(25);
  assert (j ->> 'ok')::boolean, j::text;
  select x -> 'quices' into j from jsonb_array_elements(j #> '{sesion,pasos}') x where x ->> 'tipo' = 'resuelve';
  assert jsonb_array_length(j) = 1 and (select tipo = 'abierta' and ejercicio_id is not null from preguntas where quiz_id = (j ->> 0)::uuid), j::text;
end $$;

\echo '55. LABORATORIOS: se proponen, el estudiante decide y no se repiten'
do $$
declare
  v_s uuid; v_m uuid; v_o uuid; v_p uuid; v_ajeno uuid; v_id uuid; j jsonb;
begin
  insert into semestres (nombre, fecha_inicio, fecha_fin, activo) values ('zz laboratorios', current_date - 30, current_date + 30, false) returning id into v_s;
  insert into materias (semestre_id, nrc, codigo, nombre, profesor) values (v_s, 'ZZL55', 'ZZL5500', 'Laboratorios zz', 'Ana Pérez de Zz') returning id into v_m;
  insert into materias (semestre_id, nrc, codigo, nombre) values (v_s, 'ZZL56', 'ZZL5600', 'Otra zz') returning id into v_o;
  perform guardar_programa(v_m, '{"unidades": [{"nombre": "Procesador", "puntos": ["Memoria cache", "Pipeline"]}, {"nombre": "Sola"}]}');
  perform guardar_programa(v_o, '{"unidades": [{"nombre": "Ajena", "puntos": ["De otra materia"]}]}');
  select id into v_p from programa_puntos where materia_id = v_m and nombre = 'Pipeline';
  select id into v_ajeno from programa_puntos where materia_id = v_o and orden = 1;

  j := pedido_laboratorios(v_m, array['logisim']);
  assert jsonb_path_query_array(j, '$.puntos[*].nombre') = '["Memoria cache", "Pipeline", "Sola"]', 'una unidad sin puntos cuenta como punto: ' || j;
  assert j -> 'privadas' ?& array['perez', 'zzl5500', 'zzl55', 'uninorte'] and not j -> 'privadas' ? 'de', 'lo que no puede salir: ' || j;

  j := guardar_laboratorios(v_m, jsonb_build_object('consultas', '["cache simulator"]'::jsonb, 'leidos', 9, 'sospechosos', 1, 'laboratorios', jsonb_build_array(
    jsonb_build_object('titulo', 'Bueno', 'url', 'https://example.org/Uno/', 'tipo', 'simulador', 'practica', 'Ves la cache.', 'pagina', 'https://example.org/usar', 'estrellas', 7, 'puntos', jsonb_build_array(v_p, v_ajeno)),
    jsonb_build_object('titulo', 'Tipo raro', 'url', 'https://example.org/dos', 'tipo', 'otra cosa', 'practica', 'Algo.', 'motivo', ' ', 'pagina', 'javascript:alert(1)'),
    jsonb_build_object('titulo', 'Sin web', 'url', 'javascript:alert(1)', 'practica', 'Nada.'),
    jsonb_build_object('titulo', 'Sin texto', 'url', 'https://example.org/tres', 'practica', ' '))));
  assert (j ->> 'nuevos')::int = 2, j::text;
  assert (select count(*) = 1 from laboratorio_puntos lp join laboratorios l on l.id = lp.laboratorio_id where l.materia_id = v_m), 'los puntos de otra materia no';
  assert (select tipo = 'laboratorio' and motivo is null from laboratorios where materia_id = v_m and titulo = 'Tipo raro');

  assert (select array_agg(pagina order by titulo) = array['https://example.org/usar', null] from laboratorios where materia_id = v_m), 'solo paginas web';
  assert laboratorios_de(v_m) -> 'sin' = '["Memoria cache", "Sola"]', 'lo que quedo sin nada: ' || (laboratorios_de(v_m) -> 'sin');
  select id into v_id from laboratorios where materia_id = v_m and titulo = 'Bueno';
  assert (mover_laboratorio(v_id, 'descartado') ->> 'ok')::boolean and not (mover_laboratorio(v_id, 'borrado') ->> 'ok')::boolean
     and not (mover_laboratorio(uuid_generate_v4(), 'hecho') ->> 'ok')::boolean;
  j := guardar_laboratorios(v_m, '{"laboratorios": [{"titulo": "Otra vez", "url": "https://example.org/uno", "practica": "Lo mismo.", "estrellas": 8}]}');
  assert (j ->> 'nuevos')::int = 0 and (select titulo = 'Bueno' and estado = 'descartado' and estrellas = 8 from laboratorios where id = v_id), 'el descartado no vuelve: ' || j;
  assert laboratorios_de(v_m) -> 'sin' ? 'Pipeline', 'un descartado no cubre su punto';
  assert pedido_laboratorios(v_m) -> 'conocidos' ? 'https://example.org/Uno', 'para no volver a leerlo';

  j := laboratorios_de(v_m);
  assert jsonb_array_length(j -> 'laboratorios') = 2 and j #>> '{laboratorios,0,puntos,0}' = 'Pipeline', 'primero los que tienen punto: ' || j;
  assert j #>> '{busqueda,nuevos}' = '0' and (j ->> 'programa')::boolean, j::text;
  assert laboratorios_de(v_o) -> 'busqueda' = 'null' and laboratorios_de(v_o) -> 'laboratorios' = '[]';
end $$;

\echo '56. PLAN: sigue donde iba, un parcial a la vez, partes de un examen y sesiones que ya pasaron'
do $$
declare v_m uuid; v_o uuid; t uuid[]; v_ses uuid; a uuid; b uuid; c uuid; d uuid; s uuid[]; j jsonb; v_txt text; v_q uuid; v_min int; v_n int;
  v_hoy date := (now() at time zone tz_local())::date; v_dia date := ((now() at time zone tz_local()) - interval '4 hours')::date - 2;
  v_ayer timestamptz := (v_dia + time '15:00') at time zone tz_local();
begin
  update tareas set estado = 'cancelada' where estado in ('pendiente', 'en_progreso');
  delete from sesiones_estudio; delete from dias_libres; delete from quices; delete from repasos;
  delete from preferencias where clave in ('max_min_dia', 'estudio_hasta', 'estudio_desde', 'bloque_min', 'bloque_max');
  update semestres set fecha_inicio = v_hoy - 60, fecha_fin = v_hoy + 60 where activo returning id into v_ses;
  insert into materias (semestre_id, codigo, nrc, nombre) values (v_ses, 'ZZP5600', '5601', 'Plan zz') returning id into v_m;
  insert into materias (semestre_id, codigo, nrc, nombre) values (v_ses, 'ZZP5700', '5701', 'Otra zz') returning id into v_o;
  insert into sesiones_clase (materia_id, fecha) values (v_m, v_hoy - 6) returning id into v_ses;
  with n as (insert into temas (materia_id, nombre) select v_m, 'Punto ' || g || ' zz' from generate_series(1, 6) g returning id, nombre) select array_agg(id order by nombre) into t from n;
  insert into sesion_temas select v_ses, unnest(t);

  -- Sigue por lo que falta: lo hecho cuenta, lo omitido y lo que duro poco vuelven a la fila.
  a := (crear_tarea('Parcial 1 zz', 'ZZP5600', 'parcial', a_timestamp_local((v_hoy + 12)::text), 360) ->> 'id')::uuid;
  insert into sesiones_estudio (materia_id, tarea_id, inicio_programado, fin_programado, estado)
    select v_m, a, now() - make_interval(days => 6 - g), now() - make_interval(days => 6 - g) + interval '1 hour', 'agendada' from generate_series(1, 3) g;
  select array_agg(id order by inicio_programado) into s from sesiones_estudio where tarea_id = a;
  insert into sesion_estudio_temas values (s[1], t[1]), (s[2], t[2]), (s[3], t[3]);
  perform marcar_sesion(s[1], 'completada'); perform marcar_sesion(s[2], 'omitida'); perform marcar_sesion(s[3], 'completada', 20);
  assert (select array_agg(tema_id) from temas_tocados(array[a])) = array[t[1]], 'solo cuenta la que se hizo de verdad';
  assert esfuerzo_pendiente(a) = 280, esfuerzo_pendiente(a)::text;
  perform planificar(v_hoy, v_hoy + 13);
  select string_agg(motivo, ' | ' order by inicio_programado) into v_txt from sesiones_estudio where tarea_id = a and estado = 'propuesta';
  assert v_txt = 'Estudia: Punto 2 zz | Estudia: Punto 3 zz | Estudia: Punto 4 zz | Estudia: Punto 5 zz, Punto 6 zz | '
    || 'Estudia: Repaso general y preguntas de todo lo que entra', v_txt;
  -- Planear otra vez no cambia nada, y al confirmar tampoco queda por pedir.
  perform planificar(v_hoy, v_hoy + 13);
  assert v_txt = (select string_agg(motivo, ' | ' order by inicio_programado) from sesiones_estudio where tarea_id = a and estado = 'propuesta'), 'dos veces da lo mismo';
  update sesiones_estudio set estado = 'agendada' where estado = 'propuesta';
  assert (planificar(v_hoy, v_hoy + 13) ->> 'sesiones_propuestas')::int = 0, 'confirmado, no falta nada';

  -- Cuando ya se vieron todos, otra vuelta por los menos vistos y el repaso en la vispera.
  delete from sesiones_estudio where tarea_id = a and estado = 'agendada';
  insert into sesion_estudio_temas select s[1], unnest(t) on conflict do nothing;
  perform planificar(v_hoy, v_hoy + 13);
  select string_agg(motivo, ' | ' order by inicio_programado) into v_txt from sesiones_estudio where tarea_id = a and estado = 'propuesta';
  assert v_txt like 'Estudia: Punto 1 zz, Punto 2 zz, Punto 3 zz (de nuevo) | Estudia: Punto 4 zz, Punto 5 zz, Punto 6 zz (de nuevo) |%' and v_txt like '%Repaso general%', v_txt;
  -- Con el tiempo ya cubierto, al parcial le queda el repaso de la vispera.
  update tareas set esfuerzo_real_min = 400 where id = a;
  perform planificar(v_hoy, v_hoy + 13);
  assert (select array_agg(motivo || ' ' || (inicio_programado at time zone tz_local())::date) from sesiones_estudio where tarea_id = a and estado = 'propuesta')
         = array['Estudia: Repaso general y preguntas de todo lo que entra ' || (select max(x.d) from (select g::date as d from generate_series(v_hoy, v_hoy + 11, interval '1 day') g where not es_dia_libre(g::date)) x)], 'solo el repaso';

  -- Un parcial no empieza antes de que pase el anterior.
  b := (crear_tarea('Parcial 2 zz', 'ZZP5600', 'parcial', a_timestamp_local((v_hoy + 26)::text)) ->> 'id')::uuid;
  perform planificar(v_hoy, v_hoy + 25);
  assert (select min((inicio_programado at time zone tz_local())::date) > v_hoy + 12 from sesiones_estudio where tarea_id = b) is not false, 'el segundo, despues del primero';
  assert not exists (select 1 from sesiones_estudio where tarea_id = b), 'faltan mas de dos semanas y no hay clases de ese corte: espera';
  insert into tareas (titulo, tipo, materia_id, fecha_limite) values ('Parcial lejano zz', 'parcial', v_o, a_timestamp_local((v_hoy + 20)::text)) returning id into d;
  j := planificar(v_hoy, v_hoy + 25);
  assert not exists (select 1 from sesiones_estudio where tarea_id = d) and (j ->> 'siguen_despues')::int >= 2, 'sin un solo tema visto, todavia no';
  update tareas set fecha_limite = a_timestamp_local((v_hoy + 8)::text) where id = d;
  perform planificar(v_hoy, v_hoy + 13);
  assert exists (select 1 from sesiones_estudio where tarea_id = d), 'pero de cerca si se planea, aunque no haya temas';
  update tareas set estado = 'cancelada' where id in (b, d);

  -- El teorico y el practico: un examen en dos partes, con el tiempo de uno.
  update tareas set titulo = '1P teorico zz', esfuerzo_est_min = null, esfuerzo_real_min = 0 where id = a;
  delete from sesiones_estudio;
  c := (crear_tarea('1P practico zz', 'ZZP5600', 'parcial', a_timestamp_local((v_hoy + 10)::text)) ->> 'id')::uuid;
  assert (select array_agg(x order by x) from unnest(mismo_examen(a)) x) = (select array_agg(x order by x) from unnest(array[a, c]) x);
  assert esfuerzo_pendiente(a) = 180 and esfuerzo_pendiente(c) = 180, 'seis horas entre los dos';
  assert (select count(*) from temas_del_examen(a)) = 6 and (select count(*) from temas_del_examen(c)) = 6, 'entran los mismos temas';
  perform planificar(v_hoy, v_hoy + 13);
  assert (select count(*) = 6 and count(distinct x.tema_id) = 6 from sesiones_estudio se join sesion_estudio_temas x on x.sesion_id = se.id where se.tarea_id in (a, c)), 'se reparten los temas sin repetir';
  assert (select count(*) from sesiones_estudio where tarea_id in (a, c) and motivo like '%Repaso general%') = 2, 'cada parte con su repaso';
  update tareas set titulo = 'Examen final zz' where id = c;
  assert mismo_examen(a) = array[a] and es_final('EF | Teorico') and not es_final('Parcial de efectos'), 'un final no es parte de un parcial';
  update tareas set titulo = '1P practico zz' where id = c;
  update tareas set estado = 'hecha', completada_en = now(), esfuerzo_real_min = 180 where id = c;
  assert esfuerzo_pendiente(a) = 0, 'presentar una parte no cambia lo que pide la otra, que ya tiene sus tres horas';

  -- Unir temas conserva lo que ya se vio.
  delete from sesiones_estudio where tarea_id = c;
  select x.sesion_id into v_ses from sesiones_estudio se join sesion_estudio_temas x on x.sesion_id = se.id where se.tarea_id = a order by se.inicio_programado limit 1;
  delete from sesion_estudio_temas; insert into sesion_estudio_temas values (v_ses, t[5]), (v_ses, t[6]);
  assert (fusionar_temas(t[4], t[5]) ->> 'ok')::boolean and (fusionar_temas(t[4], t[6]) ->> 'ok')::boolean;
  assert (select array_agg(tema_id) from sesion_estudio_temas where sesion_id = v_ses) = array[t[4]], 'pasa al tema que queda, una vez';

  -- Lo que ya paso: el quiz de ese dia marca la sesion del parcial, con sus minutos; la del taller hay que preguntarla.
  delete from sesiones_estudio;
  d := (crear_tarea('Taller zz', 'ZZP5600', 'taller', a_timestamp_local((v_hoy + 9)::text)) ->> 'id')::uuid;
  insert into sesiones_estudio (materia_id, tarea_id, inicio_programado, fin_programado, estado) values
    (v_m, a, v_ayer, v_ayer + interval '1 hour', 'agendada'), (v_m, a, v_ayer + interval '2 hours', v_ayer + interval '3 hours', 'agendada'),
    (v_m, d, v_ayer + interval '4 hours', v_ayer + interval '5 hours', 'agendada'), (v_m, a, v_ayer - interval '3 days', v_ayer - interval '71 hours', 'agendada'),
    (v_m, a, v_ayer + interval '6 hours', v_ayer + interval '7 hours', 'propuesta'), (v_m, c, now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'agendada'),
    (v_m, c, v_ayer + interval '8 hours', v_ayer + interval '9 hours', 'agendada');
  insert into sesiones_estudio (materia_id, tema_id, inicio_programado, fin_programado, estado) values
    (v_m, t[1], now() - interval '21 days', now() - interval '21 days' + interval '1 hour', 'agendada'), (v_m, t[1], v_ayer - interval '1 day', v_ayer - interval '23 hours', 'agendada');
  insert into quices (materia_id, tipo, titulo, minutos) values (v_m, 'quiz', 'Quiz zz', 25) returning id into v_q;
  insert into preguntas (quiz_id, orden, tipo, concepto, enunciado, solucion, opciones, correcta, respuesta, acierto, respondida_en)
    select v_q, g, 'opcion', 'x', 'p' || g, 's', array['a', 'b'], 1, 1, true, v_ayer + interval '4 hours' + make_interval(mins => 4 * g) from generate_series(1, 6) g;
  -- Una guiada a esa hora ya anoto diez minutos de ese rato.
  insert into sesiones_estudio (inicio_programado, fin_programado, inicio_real, fin_real, estado, motivo, guia)
    values (v_ayer + interval '4 hours', v_ayer + interval '5 hours', v_ayer + interval '4 hours 4 minutes', v_ayer + interval '4 hours 14 minutes', 'completada', 'Sesion guiada', '{"pasos": []}');
  select minutos_estudio into v_n from v_actividad_estudio where dia = v_dia;
  j := sesiones_al_dia();
  assert jsonb_array_length(j -> 'marcadas') = 1 and j #>> '{marcadas,0,titulo}' = '1P teorico zz' and (j #>> '{marcadas,0,minutos}')::int = 21, j::text;
  assert (select esfuerzo_real_min from tareas where id = a) = 21, 'con los minutos de verdad';
  select minutos_estudio into v_min from v_actividad_estudio where dia = v_dia;
  assert v_n = 10 and v_min = 21, format('el mismo rato no se cuenta dos veces: %s y %s', v_n, v_min);
  assert jsonb_array_length(j -> 'preguntar') = 3 and exists (select 1 from jsonb_array_elements(j -> 'preguntar') x where x ->> 'titulo' = 'Taller zz'), 'por las otras dos y el taller se pregunta: ' || (j -> 'preguntar');
  assert not exists (select 1 from sesiones_estudio where estado = 'propuesta'), 'la propuesta vieja se quita';
  assert (select array_agg(estado order by inicio_programado) from sesiones_estudio where tarea_id = c) = array['omitida', 'agendada'], 'la de una tarea ya hecha se cierra a la semana';
  assert (select array_agg(estado order by inicio_programado) from sesiones_estudio where tema_id = t[1] and tarea_id is null) = array['omitida', 'agendada'], 'y la de un tema suelto, tambien';
  j := planificar(v_hoy, v_hoy + 13);
  assert j -> 'marcadas_solas' = '[]' and jsonb_array_length(j -> 'sin_marcar') = 3, 'no la marca otra vez, y avisa de lo que falta';
end $$;

\echo
\echo 'Todas las pruebas pasaron. ROLLBACK: la base queda como estaba.'
rollback;
