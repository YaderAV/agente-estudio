-- =============================================================
-- CATALOGO: la base se documenta sola
-- =============================================================
-- Generado por scripts/generar_comentarios.py a partir de los
-- comentarios escritos encima de cada objeto en db/init/*.sql.
-- COMMENT ON es idempotente: se puede volver a aplicar.
-- =============================================================
comment on function tz_local is 'Zona horaria de referencia para todo el sistema. Bogota es UTC-5 fijo, sin horario de verano.';
comment on function fecha_segura is 'Conversiones tolerantes. Lo que extrae un LLM de una transcripcion llega como texto libre: "2026-09-15", pero tambien "proxima semana" o "2 horas". Un cast directo (::date, ::int) con basura adentro tumbaba la vista v_propuestas completa; estas devuelven NULL.';
comment on function entero_seguro is 'Convierte texto a entero; si no es un numero devuelve NULL en vez de fallar (tolera lo que extrae un modelo).';
comment on function numero_seguro is 'Convierte texto a numero; si no es un numero devuelve NULL en vez de fallar.';
comment on view v_horario is 'Horario legible del semestre activo.';
comment on view v_pendientes is 'Pendientes abiertos con un score de urgencia. El score sube cuando se acerca el deadline y cuando la tarea pesa mas en la nota.';
comment on view v_temas_a_repasar is 'Temas que llevan mas tiempo sin tocarse, ponderados por peso.';
comment on view v_propuestas is 'Bandeja de revision de propuestas.';
comment on view v_ingesta is 'Progreso de la ingesta por materia.';
comment on view v_resumen_materias is 'Tablero por materia del semestre activo.';
comment on view v_semestres is 'Todos los semestres con sus cifras. Es la vista "historica".';
comment on view v_materiales is 'Materiales con su materia, para buscar "las diapositivas de X".';
comment on view v_auditoria is 'Bitacora legible.';
comment on view v_temas is 'Mapa de temas: en cuantas clases se vio cada uno y cuando. Sale de la tabla N:M sesion_temas.';
comment on view v_puentes is 'Puentes entre materias, legibles.';
comment on view v_uso_llm is 'Consumo de modelos de lenguaje por dia y proveedor: cuantas peticiones salieron bien, cuantas rebotaron por cuota (429) y cuanto tardan. Es lo que responde "cuanta cuota me queda".';
comment on materialized view mv_carga_semanal is 'Vista materializada: minutos de trabajo y peso en la nota que vencen cada semana, por materia. Se refresca en sp_mantenimiento.';
comment on materialized view mv_lexemas is 'Vista materializada: cada termino de las clases con su IDF y si es comun; buscar_transcripciones la usa para ignorar palabras que no distinguen.';
comment on view v_consultas_lentas is 'Las consultas que mas tiempo acumulan (pg_stat_statements).';
comment on view v_tamanos is 'Cuanto ocupa cada tabla y cuanto de eso son indices.';
comment on view v_indices is 'Uso real de cada indice: uno con cero usos solo cuesta escrituras.';
comment on function a_timestamp_local is 'Fechas que llegan como texto (del LLM, del YAML, de la API). "2026-09-15" -> ese dia a las 23:59 hora local (un deadline sin hora es el FIN del dia, no la medianoche UTC del dia anterior) "2026-09-15T14:00" -> hora local "2026-09-15T14:00-05:00" -> tal cual Si no se entiende, el error sale en prosa para que el modelo corrija.';
comment on function numeros_en is 'Numeros que aparecen en un titulo, con los ordinales normalizados: "Segundo Parcial" -> {2}, "Taller 3" -> {3}, "Parcial II" -> {2}. La similitud de trigramas entre "Parcial 1" y "Parcial 2" es 0.67: sin comparar esto, el segundo parcial se descartaba como duplicado del primero.';
comment on function pref is 'Valor de una preferencia, o el valor por defecto que se le pase.';
comment on function preferencias_efectivas is 'Todas las preferencias del planificador con su valor efectivo (guardado o de fabrica).';
comment on function fijar_preferencia is 'Valida antes de guardar: una preferencia mal escrita romperia el planificador en el siguiente uso, lejos de donde se cometio el error.';
comment on function proxima_clase is 'Proxima ocurrencia de clase. Si p_materia_id es null, devuelve la proxima clase de cualquier materia.';
comment on function huecos_libres is 'Huecos libres en un rango de fechas. Resta de la ventana diaria: clases + eventos que bloquean + sesiones de estudio comprometidas. La ventana sale de las preferencias (estudio_desde / estudio_hasta) salvo que se pase explicita.';
comment on function agenda is 'Agenda entre dos fechas: clases del horario, eventos, entregas y sesiones de estudio, en orden de inicio.';
comment on function buscar_transcripciones is 'Busqueda hibrida en transcripciones de TODOS los semestres: vectorial + texto completo, combinadas con Reciprocal Rank Fusion. El texto completo rescata nombres propios, formulas y siglas que el embedding suele diluir. Cada pata busca SOLO ids y usa su indice (HNSW para los vectores, GIN para el texto); el texto de los fragmentos se lee al final, para las 8 filas que se devuelven. La version anterior metia los 2.572 fragmentos completos (texto + vector + tsvector) en una CTE materializada en cada llamada y ordenaba sobre eso: ningun indice podia usarse y el costo crecia con cada clase ingerida';
comment on function historial is 'Devuelve los ultimos N turnos en orden cronologico.';
comment on function guardar_turno is 'Solo se persiste el turno humano y la respuesta final. Los bloques de tool_call inflan el contexto sin aportar al historial.';
comment on function registrar_uso_llm is 'Bitacora de llamadas al LLM (la escriben el agente y la cli).';
comment on function resolver_materia is 'De un texto (''BD'', ''redes'', ''IST7111'') al id de la materia del semestre activo: por codigo, nombre, sigla o parecido (trigramas).';
comment on function materias_disponibles is 'Lista en texto de las materias del semestre activo, para los mensajes de error.';
comment on function resolver_tarea is 'Tarea por id, prefijo de id (los 8 primeros caracteres que muestra el agente) o por titulo aproximado. Si hay varias candidatas igual de buenas NO adivina: devuelve la lista para que el usuario elija.';
comment on function resolver_evento is 'Evento por id / prefijo o por titulo, entre los que no han pasado hace mas de un dia.';
comment on function resolver_tema is 'Tema del semestre activo por id / prefijo o por nombre aproximado.';
comment on function resolver_sesion is 'Sesion de estudio por id / prefijo (los muestra agenda).';
comment on function crear_tarea is 'Crea una tarea: valida titulo y fecha, resuelve la materia por texto, no duplica (misma materia, titulo y padre) y devuelve {ok, id, mensaje} o {ok: false, error} en una frase.';
comment on function completar_tarea is 'Marcar como hecha. El resto (completada_en, sesiones futuras, cerrar el proyecto padre) lo hacen los triggers de 06_triggers.sql.';
comment on function actualizar_tarea is 'Cambiar una tarea que ya existe: mover la entrega, subir la prioridad, cancelarla, reabrirla. Solo toca lo que se pasa; lo que llega en NULL se deja como estaba.';
comment on function crear_evento is 'Crea un evento con inicio y fin, resuelve la materia por texto y avisa si choca con una clase.';
comment on function actualizar_evento is 'Mover o corregir un evento. Si solo se pasa el inicio, el evento conserva su duracion.';
comment on function eliminar_evento is 'Borra un evento y responde con una frase.';
comment on function crear_idea is 'Anota una idea con etiquetas en el semestre activo.';
comment on function convertir_idea is 'Una idea que madura se vuelve tarea (o proyecto) y queda enlazada.';
comment on function agendar_sesion is 'Agenda una sesion de estudio para una tarea o un tema; la rechaza si choca con clases, eventos u otras sesiones y dice con que choca.';
comment on function planificar is 'Propone sesiones de estudio en los huecos libres para las tareas con fecha, por urgencia, respetando tope diario, bloque minimo y maximo y descansos (multirangos). Solo propone: no agenda.';
comment on function confirmar_plan is 'Pasa a ''agendada'' las sesiones propuestas de un rango de fechas.';
comment on function completar_sesion is 'Registrar que una sesion de estudio se hizo. El trigger trg_sesion_completada actualiza el tema y el esfuerzo real.';
comment on function marcar_sesion is 'Lo que usa el agente: "ya estudie" / "no pude". Con p_minutos se registra el tiempo real en vez del programado.';
comment on function resumen_diario is 'Parte del dia: lo que el agente manda cada manana y lo que responde el comando /hoy. Es SQL puro a proposito: tiene que funcionar aunque no haya cuota de LLM.';
comment on function aceptar_propuesta is 'Acepta una propuesta detectada en clase: crea la tarea o el evento y la marca como aceptada.';
comment on function rechazar_propuesta is 'Marca una propuesta como rechazada.';
comment on function aceptar_propuestas is 'Acepta varias propuestas a la vez (arreglo de ids).';
comment on function rechazar_propuestas is 'Rechaza varias propuestas a la vez (arreglo de ids).';
comment on function resolver_propuestas is 'Propuesta por id o prefijo de id (para el agente).';
comment on function refrescar_carga_semanal is 'Refrescar la vista materializada exige ser su duenio. SECURITY DEFINER deja que el rol de la app lo pida sin darle mas permisos.';
comment on function refrescar_lexemas is 'Refresca la vista materializada mv_lexemas.';
comment on function analizar_tablas is 'ANALYZE exige ser duenio de la tabla. Tras una ingesta grande las estadisticas quedan viejas y el planificador elige mal; con esto el rol de la app puede pedirlo sin mas permisos.';
comment on function uso_llm_del_dia is 'Peticiones exitosas a cada proveedor desde el ultimo reinicio de cuota (Gemini la reinicia a medianoche del Pacifico). El agente y la cli comparten la misma clave, asi que el contador tiene que vivir en la base: es lo unico que los dos ven.';
comment on function registrar_sesion_clase is 'Crea, o devuelve si ya existe, la clase de una materia en una fecha.';
comment on function registrar_transcripcion is 'Crea o reinicia la transcripcion de una sesion. Borra los chunks anteriores para que reingerir no duplique.';
comment on function guardar_resumen_sesion is 'Guarda el resumen y el tema principal de una clase.';
comment on function registrar_tema is 'Crea un tema en una materia, o lo une a uno de nombre casi igual, y lo enlaza a la clase donde se vio (sesion_temas).';
comment on function candidatos_puente is 'Pares de temas de materias distintas parecidos por vector y por terminos poco comunes: candidatos a puente para que los valide el modelo.';
comment on function registrar_puente is 'Guarda el veredicto del modelo (valido o no) y la explicacion de un par de temas.';
comment on function podar_temas_huerfanos is 'Al rehacer la extraccion de una materia, los temas de la pasada anterior que ya ninguna clase cubre quedan sueltos. Se borran solo si nada mas los usa (tareas, sesiones de estudio, tarjetas, materiales).';
comment on function registrar_propuesta is 'Guarda lo que el modelo detecto en una clase como propuesta pendiente, con la cita y el fragmento de origen; descarta duplicados.';
comment on function purgar_propuestas_vencidas is 'Descarta propuestas cuya fecha ya paso. Util tras el backfill.';
comment on function registrar_material is 'Registra un archivo de la carpeta del semestre como material, con su tipo y corte.';
comment on procedure sp_configurar_semestre is 'Crea o actualiza un semestre. Devuelve su id por el parametro INOUT. ''2026-12-12'', 6, ''2026-30'', ''6to semestre'', null);';
comment on procedure sp_activar_semestre is 'Deja un solo semestre activo. Las dos actualizaciones van en este orden por el indice unico parcial semestre_unico_activo.';
comment on procedure sp_registrar_materia is 'Crea o actualiza una materia dentro de un semestre.';
comment on procedure sp_reemplazar_horario is 'Reemplaza el horario completo de una materia. p_bloques es un arreglo JSON: [{"dia":"martes","inicio":"12:00","fin":"14:00", "salon":"23C","modalidad":"presencial"}, ...] Todo o nada: si un bloque choca, no queda ninguno a medias.';
comment on procedure sp_cerrar_semestre is 'Archiva un semestre: cancela lo que quedo abierto, descarta las sesiones de estudio pendientes y lo desactiva. Nada se borra: el semestre sigue consultable en v_semestres y en la busqueda.';
comment on procedure sp_mantenimiento is 'Mantenimiento periodico. Hace COMMIT entre pasos: si el ultimo falla, los anteriores ya quedaron guardados. Por eso es PROCEDURE y no FUNCTION (una funcion no puede hacer COMMIT). Debe llamarse con CALL fuera de una transaccion explicita. Sin clausula SET: un procedimiento con SET no puede hacer COMMIT.';
comment on function fn_set_actualizado_en is 'Trigger BEFORE UPDATE: pone actualizado_en = now() en la fila que cambia.';
comment on function fn_normalizar_materia is 'Trigger BEFORE: deja el codigo en mayusculas y sin espacios, y el color en mayusculas, para que UNIQUE detecte duplicados.';
comment on function fn_tareas_estado is 'Trigger BEFORE: si la tarea pasa a ''hecha'' pone completada_en; si sale de ''hecha'' la borra (mantiene el CHECK de coherencia). Una parte creada sin materia hereda la de su proyecto.';
comment on function fn_tareas_completada is 'Trigger AFTER: al completar o cancelar una tarea descarta sus sesiones futuras y lleva a sus partes abiertas al mismo estado; cierra el proyecto padre si ya no le quedan partes abiertas. Si una parte se crea o se reabre, reabre el proyecto que estaba hecho.';
comment on trigger trg_tareas_completada on tareas is 'Sin WHEN: en un trigger de INSERT no existe OLD, asi que la condicion "cambio el estado" se revisa dentro de la funcion.';
comment on function fn_sesion_completada is 'Trigger AFTER: una sesion de estudio completada actualiza el ultimo contacto del tema y suma los minutos al esfuerzo real de la tarea.';
comment on function fn_propuestas_resuelta is 'Trigger BEFORE: pone resuelta_en cuando una propuesta deja de estar pendiente.';
comment on function fn_proteger_semestre_cerrado is 'Trigger BEFORE INSERT: impide crear tareas en un semestre inactivo cuya fecha de fin ya paso.';
comment on function fn_auditoria is 'Trigger generico de auditoria (AFTER, SECURITY DEFINER): guarda OLD y NEW como jsonb y, en los UPDATE, solo las columnas que cambiaron. Lo usan 10 tablas.';
comment on function guardar_recorrido is 'Crea o actualiza un recorrido (lugares en orden) para los palacios mentales.';
comment on function eliminar_recorrido is 'Borra un recorrido.';
comment on function recorrido_para_clase is 'Que recorrido le toca a una materia y desde que lugar arranca una clase. Cada clase empieza donde termino la anterior (7 lugares mas adelante), dando la vuelta al llegar al final: dos clases seguidas de la misma materia no ponen imagenes en los mismos lugares.';
comment on function guardar_palacio is 'Guarda un palacio completo: cabecera, estaciones y una tarjeta por estacion. Todo o nada: si una estacion viene mal, no queda medio palacio. Regenerar el de una clase reemplaza el anterior (y sus tarjetas, con su historial de repaso). p = { "sesion_clase_id": uuid | "materia": texto, "titulo", "hilo", "modelo", "origen", "recorrido_id", "estaciones": [ { "lugar", "concepto", "imagen", "explicacion", "tema", "pregunta", "respuesta" } ] }';
comment on function actualizar_estacion is 'Editar una estacion a mano. Una imagen que tu mismo ajustas se recuerda mejor que la que te dieron hecha.';
comment on function eliminar_palacio is 'Borra un palacio mental con sus estaciones.';
comment on function fsrs_pesos is 'Parametros por omision de FSRS-4.5. Con suficientes repasos propios se podrian ajustar; estos son el punto de partida estandar.';
comment on function retencion is 'Probabilidad de recordar una tarjeta de estabilidad S a los t dias.';
comment on function repasar_tarjeta is 'Registra un repaso (1 a 4) y calcula con FSRS-4.5 la nueva estabilidad, la dificultad y la proxima fecha de repaso.';
comment on function crear_tarjeta is 'Crea una tarjeta de repaso para un tema.';
comment on function iniciar_sesion is 'Empezar ahora una sesion ya agendada.';
comment on function iniciar_estudio is 'Sentarse a estudiar algo sin haberlo planeado.';
comment on function terminar_sesion is 'Terminar la sesion en curso con el tiempo REAL. El trigger trg_sesion_completada suma ese tiempo a la tarea y marca el tema.';
comment on view v_palacios is 'Palacios mentales con su materia, clase, recorrido y avance de sus tarjetas.';
comment on view v_tarjetas is 'Tarjetas con todo lo que hace falta para mostrarlas: de donde salieron y la probabilidad de recordarlas AHORA.';
comment on function tarjetas_para_repasar is 'La cola de hoy: primero lo que toca repasar, despues tarjetas nuevas hasta el cupo diario (preferencia tarjetas_nuevas_dia). Sin cupo, generar los palacios de un semestre dejaria 400 tarjetas "para hoy". Estudiar un palacio concreto se salta el cupo: lo pediste tu.';
comment on function resumen_repaso is 'Cuanto hay por repasar hoy, con el cupo de nuevas ya aplicado.';
comment on view v_dominio_temas is 'Dominio de cada tema del semestre activo: que tanto de sus tarjetas ya viste y que tan frescas estan. Es lo que pinta el panel.';
comment on view v_cursos is 'Un curso por materia: todo lo que el panel muestra en su tarjeta.';
comment on view v_actividad_estudio is 'Actividad de estudio de las ultimas 12 semanas, dia por dia (los dias sin nada tambien salen, con ceros): minutos de sesiones completadas y tarjetas repasadas.';
comment on function fn_repaso_contacto is 'Repasar una tarjeta cuenta como contacto con su tema: alimenta v_temas_a_repasar igual que una sesion de estudio completada.';
comment on function fn_estacion_renumerar is 'Las estaciones de un palacio deben quedar numeradas 1..n sin huecos: al borrar una, las siguientes se corren.';
comment on trigger trg_palacios_auditoria on palacios is 'Bitacora: quien creo, cambio o borro un palacio o un recorrido.';
comment on function panel_puede_intentar is 'Puede esta IP intentar entrar ahora? Dos frenos: * por IP: 5 fallos en 15 minutos la bloquean hasta que el mas viejo de esos 5 cumpla 15 minutos; * global: 40 fallos en 15 minutos (muchas IP probando a la vez) cierran el login para todos durante ese tiempo. Con eso, adivinar una clave de 12 caracteres al azar es imposible en la practica: como mucho 480 intentos por hora.';
comment on function panel_registrar_intento is 'Anota un intento de entrar al panel (IP y si tuvo exito).';
comment on function panel_abrir_sesion is 'Guarda una sesion del panel: hash SHA-256 del token, vencimiento, IP y dispositivo.';
comment on function panel_validar_sesion is 'Valida el token de una peticion. De paso anota el ultimo uso, pero como mucho una vez por minuto: no vale una escritura por peticion.';
comment on function panel_cerrar_sesion is 'Revoca la sesion de un token.';
comment on function panel_revocar is 'Cerrar la sesion de otro dispositivo (o todas menos la actual).';
comment on function panel_limpiar is 'Borra sesiones vencidas y accesos viejos del panel.';
comment on view v_panel_sesiones is 'Lo que el panel muestra en "Seguridad". Sin el hash del token.';
comment on view v_panel_accesos is 'Intentos de entrar al panel, los recientes primero.';
comment on function calendario is 'Todo lo de un rango de fechas para el calendario del panel (clases, eventos, entregas y sesiones) en un solo viaje a la base.';
comment on function tablero is 'Los datos de la pantalla Hoy del panel en un solo jsonb: agenda del dia, entregas, racha y pendientes.';
comment on function tareas_del_curso is 'Las tareas de un curso como arbol: cada proyecto seguido de sus partes (y las partes de sus partes), en orden de entrega. WITH RECURSIVE baja por parent_id desde las tareas raiz; la columna ruta (la fecha de cada ancestro) ordena en profundidad, y visitados corta un ciclo si alguien encadenara A -> B -> A desde fuera de la API. grupo dice en que seccion va cada tarea: vencida, semana (vence en 7 dias), despues, sin_fecha o hecha. Las canceladas no salen.';
comment on function uso_llm_por_proposito is 'Uso de los modelos por clase de trabajo Cada llamada a un modelo queda en uso_llm con su proposito (decidir, redactar, sintetizar, palacio, extraccion...). Esta funcion responde "que modelo hizo que, y cuanto tardo": con ella se ve en el panel si repartir el trabajo entre la nube y el modelo local esta sirviendo.';
comment on function dia_desde_texto is 'Dia de la semana desde texto: "lunes".."domingo" (con o sin tilde) o "1".."7" (ISO). NULL si no lo entiende.';
comment on function guardar_semestre is 'Crea o actualiza un semestre desde el panel; usa sp_configurar_semestre y sp_activar_semestre.';
comment on function guardar_materia is 'Crea o actualiza una materia desde el panel; usa sp_registrar_materia.';
comment on function eliminar_materia is 'Borra una materia y todo lo suyo (clases, temas, tareas, materiales, palacios): las llaves foraneas estan en ON DELETE CASCADE. Devuelve las rutas de los archivos que se subieron desde el panel, para que la API los borre del disco.';
comment on function guardar_bloque is 'Crea o cambia un bloque del horario; antes busca con que choca para decirlo en una frase (la restriccion de exclusion lo garantiza).';
comment on function eliminar_bloque is 'Quita un bloque del horario.';
comment on function guardar_clase is 'p_materia solo hace falta al crear (al editar, la clase ya tiene la suya); por eso las dos primeras tienen DEFAULT y se validan adentro.';
comment on function eliminar_clase is 'Borra una clase con su transcripcion.';
comment on function registrar_material_manual is 'Registra un archivo subido o un enlace desde el panel.';
comment on function eliminar_material is 'Solo se borran los que se cargaron a mano. Los de la carpeta del semestre vuelven a aparecer con "cli materiales": esos se quitan de la carpeta. Devuelve la ruta del archivo para que la API lo borre.';
comment on function mapa_de_tema is 'Para un tema: clases donde se vio, temas que se ven en esas mismas clases y puentes a otras materias (recorrido de 2 o 3 saltos en SQL).';
comment on function que_repasar_para is 'Lo que entra en una evaluacion: los temas de su materia vistos en clase durante las p_dias anteriores a la fecha de entrega (o a hoy, si no tiene fecha), mas el tema que tenga asignado la tarea. Es una derivacion, no un dato capturado: por eso es una consulta y no una tabla.';
comment on function fn_grafo_cola is 'Trigger AFTER: cada alta, cambio de nombre o baja de un tema deja una fila en grafo_cola para sincronizar el grafo de Neo4j.';
comment on trigger trg_temas_grafo on temas is 'Solo lo que el grafo guarda del tema: su nombre y su materia.';
comment on trigger trg_semestres_auditoria on semestres is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_materias_auditoria on materias is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_bloques_horario_auditoria on bloques_horario is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_tareas_auditoria on tareas is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_eventos_auditoria on eventos is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_sesiones_estudio_auditoria on sesiones_estudio is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_propuestas_auditoria on propuestas is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';
comment on trigger trg_ideas_auditoria on ideas is 'Auditoria: guarda en la tabla auditoria cada INSERT, UPDATE y DELETE con OLD, NEW y quien lo hizo (fn_auditoria).';

-- Catalogo legible: cada funcion, procedimiento, vista y trigger con sus
-- parametros y lo que hace (el COMMENT de arriba). Asi se consulta en vivo:
--   select * from v_catalogo where nombre like '%tarea%';
create or replace view v_catalogo as
select case p.prokind when 'p' then 'procedimiento' else 'funcion' end as tipo,
       p.proname as nombre,
       pg_get_function_arguments(p.oid) as parametros,
       case when p.prokind = 'p' then null else pg_get_function_result(p.oid) end as devuelve,
       obj_description(p.oid, 'pg_proc') as que_hace
from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.prokind in ('f', 'p')
  and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
union all
select case c.relkind when 'm' then 'vista materializada' else 'vista' end, c.relname,
       null, null, obj_description(c.oid, 'pg_class')
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')
  and c.relname not like 'pg_stat%'
union all
select 'trigger', t.tgname, 'en ' || t.tgrelid::regclass::text,
       'ejecuta ' || t.tgfoid::regproc::text,
       coalesce(obj_description(t.oid, 'pg_trigger'), obj_description(t.tgfoid, 'pg_proc'))
from pg_trigger t
where not t.tgisinternal;

comment on view v_catalogo is 'Catalogo de la base: cada funcion, procedimiento, vista y trigger con sus parametros y lo que hace.';
