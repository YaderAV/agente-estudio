-- =============================================================
-- Agente secretario academico - ESQUEMA
-- PostgreSQL 16 + pgvector (imagen pgvector/pgvector:pg16)
-- =============================================================
-- Docker ejecuta los archivos de /docker-entrypoint-initdb.d en
-- orden alfabetico, SOLO la primera vez que se crea el volumen.
-- Todos los scripts son idempotentes: el servicio "migrar" los
-- puede volver a aplicar sobre una base existente sin romperla.
--
-- Los datos de cada semestre NO van aqui: se cargan desde
-- semestres/*.yaml con los procedimientos de 05_procedimientos.sql.
-- =============================================================


-- =============================================================
-- 1. EXTENSIONES
-- =============================================================

create extension if not exists "uuid-ossp";
create extension if not exists vector;        -- embeddings (pgvector)
create extension if not exists btree_gist;    -- restricciones de solape
create extension if not exists pg_trgm;       -- busqueda difusa por nombre
create extension if not exists unaccent;      -- tildes en busqueda de texto
-- Estadisticas por consulta (tiempo, llamadas). Necesita
-- shared_preload_libraries=pg_stat_statements, que pone docker-compose.
create extension if not exists pg_stat_statements;


-- Zona horaria de la base. Sin esto, Postgres interpreta las fechas
-- sin hora como medianoche UTC, que en Bogota son las 19:00 del dia
-- ANTERIOR.
do $$
begin
  execute format('alter database %I set timezone = %L',
                 current_database(), 'America/Bogota');
end $$;


-- Zona horaria de referencia para todo el sistema.
-- Bogota es UTC-5 fijo, sin horario de verano.
create or replace function tz_local() returns text
language sql immutable parallel safe as $$ select 'America/Bogota' $$;


-- Conversiones tolerantes. Lo que extrae un LLM de una transcripcion
-- llega como texto libre: "2026-09-15", pero tambien "proxima semana"
-- o "2 horas". Un cast directo (::date, ::int) con basura adentro
-- tumbaba la vista v_propuestas completa; estas devuelven NULL.
create or replace function fecha_segura(p_texto text) returns date
language plpgsql immutable parallel safe as $$
begin
  if p_texto is null or p_texto !~ '^\d{4}-\d{2}-\d{2}' then
    return null;
  end if;
  return left(p_texto, 10)::date;
exception when others then
  return null;                    -- "2026-02-31" tiene forma de fecha y no lo es
end $$;

create or replace function entero_seguro(p_texto text) returns int
language sql immutable parallel safe as $$
  select case when btrim(p_texto) ~ '^-?\d{1,9}(\.\d+)?$'
              then round(btrim(p_texto)::numeric)::int end
$$;

create or replace function numero_seguro(p_texto text) returns numeric
language sql immutable parallel safe as $$
  select case when btrim(p_texto) ~ '^-?\d{1,9}(\.\d+)?$'
              then btrim(p_texto)::numeric end
$$;


-- =============================================================
-- 2. SEMESTRES Y MATERIAS
-- =============================================================
-- Cada semestre es una fila, no una base de datos nueva. Archivar
-- un semestre es apagar un flag. Asi el historial de todos los
-- semestres queda consultable en el mismo lugar.

create table if not exists semestres (
  id            uuid primary key default uuid_generate_v4(),
  nombre        text not null unique,          -- "6to semestre (2026-30)"
  numero        smallint,                      -- 6
  periodo       text,                          -- "2026-30"
  carpeta       text,                          -- carpeta en disco: "6to semestre"
  fecha_inicio  date not null,
  fecha_fin     date not null,
  activo        boolean not null default false,
  creado_en     timestamptz not null default now(),

  constraint semestre_fechas_validas check (fecha_fin > fecha_inicio),
  constraint semestre_numero_valido  check (numero is null or numero between 1 and 20)
);

-- Solo un semestre activo a la vez.
create unique index if not exists semestre_unico_activo
  on semestres (activo) where activo;


create table if not exists materias (
  id            uuid primary key default uuid_generate_v4(),
  semestre_id   uuid not null references semestres(id) on delete cascade,
  nrc           text not null,          -- unico por semestre
  codigo        text not null,          -- estable entre semestres (IST7111)
  nombre        text not null,
  profesor      text,
  creditos      smallint,
  color         text,                   -- hex para la UI
  carpeta       text,                   -- subcarpeta dentro del semestre
  notas         text,
  creado_en     timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),

  constraint materia_nrc_unico_por_semestre unique (semestre_id, nrc),
  constraint materia_codigo_unico_por_semestre unique (semestre_id, codigo),
  -- Necesario para la FK compuesta desde bloques_horario.
  constraint materia_id_semestre unique (id, semestre_id),
  constraint materia_color_hex check (color is null or color ~ '^#[0-9A-Fa-f]{6}$')
);

create index if not exists materias_semestre_idx on materias (semestre_id);
create index if not exists materias_codigo_idx   on materias (codigo);
create index if not exists materias_nombre_trgm  on materias using gin (nombre gin_trgm_ops);


-- =============================================================
-- 3. HORARIO
-- =============================================================
-- Una materia puede NO tener bloques (Global Peer). Por eso esta
-- tabla es opcional respecto a materias y nunca al reves.
-- El salon vive aqui, no en materias: Bases de Datos esta en 23C
-- los martes y en 5-0G los jueves.

create table if not exists bloques_horario (
  id            uuid primary key default uuid_generate_v4(),
  materia_id    uuid not null,
  semestre_id   uuid not null,          -- denormalizado, ver FK compuesta
  dia_semana    smallint not null,      -- ISO: 1=lunes ... 7=domingo
  hora_inicio   time not null,
  hora_fin      time not null,
  salon         text,
  modalidad     text not null default 'presencial',

  -- Rango en minutos desde medianoche. Generado, se usa solo
  -- para la restriccion de solape de abajo.
  minutos int4range generated always as (
    int4range(
      (extract(hour from hora_inicio)::int * 60 + extract(minute from hora_inicio)::int),
      (extract(hour from hora_fin)::int   * 60 + extract(minute from hora_fin)::int)
    )
  ) stored,

  constraint bloque_dia_valido      check (dia_semana between 1 and 7),
  constraint bloque_horas_validas   check (hora_fin > hora_inicio),
  constraint bloque_modalidad_valida
    check (modalidad in ('presencial','virtual','hibrida')),

  -- Integridad referencial compuesta: garantiza que el semestre_id
  -- denormalizado siempre coincida con el de la materia.
  constraint bloque_materia_fk
    foreign key (materia_id, semestre_id)
    references materias (id, semestre_id) on delete cascade,

  -- No puedes estar en dos clases a la vez dentro del mismo semestre.
  constraint bloque_sin_solape
    exclude using gist (
      semestre_id with =,
      dia_semana  with =,
      minutos     with &&
    )
);

create index if not exists bloques_materia_idx on bloques_horario (materia_id);
create index if not exists bloques_dia_idx     on bloques_horario (semestre_id, dia_semana);


-- =============================================================
-- 4. TEMAS Y MATERIALES
-- =============================================================

create table if not exists temas (
  id            uuid primary key default uuid_generate_v4(),
  materia_id    uuid not null references materias(id) on delete cascade,
  nombre        text not null,
  descripcion   text,
  orden         smallint,               -- posicion en el programa
  peso_evaluacion numeric(5,2),         -- 0-100, cuanto pesa en la nota
  ultimo_contacto timestamptz,          -- alimenta el score de repaso
  creado_en     timestamptz not null default now(),

  constraint tema_unico_por_materia unique (materia_id, nombre),
  constraint tema_peso_valido check (peso_evaluacion is null
                                     or peso_evaluacion between 0 and 100)
);

create index if not exists temas_materia_idx on temas (materia_id);

-- Vector del nombre + descripcion del tema (mismo modelo que los chunks).
-- Sirve para encontrar temas parecidos en OTRAS materias: deteccion de
-- errores aparece en Teoria de Codigos y en Redes con nombres distintos.
alter table temas add column if not exists embedding vector(384);


-- Puentes: dos temas de materias DISTINTAS que tratan el mismo
-- concepto (CRC en Redes y codigos detectores en Teoria de Codigos).
-- Los embeddings proponen candidatos y un LLM decide cuales son
-- reales y explica por que. Solos, los embeddings unian
-- "Transacciones" con "Anualidades". Se guardan tambien los pares
-- descartados (valido = false) para no volver a preguntar por ellos.
create table if not exists tema_puentes (
  tema_a      uuid not null references temas(id) on delete cascade,
  tema_b      uuid not null references temas(id) on delete cascade,
  similitud   real,                     -- coseno entre embeddings
  valido      boolean not null,         -- veredicto del LLM
  explicacion text,                     -- por que estan relacionados
  creado_en   timestamptz not null default now(),
  primary key (tema_a, tema_b),
  -- par sin orden: (a,b) y (b,a) son el mismo puente
  constraint puente_ordenado check (tema_a < tema_b)
);

create index if not exists tema_puentes_b_idx on tema_puentes (tema_b);


-- Archivos de la carpeta del semestre: diapositivas, parciales,
-- talleres, scripts. El archivo sigue en disco; aqui va la ruta
-- relativa a la carpeta raiz de semestres.
create table if not exists materiales (
  id            uuid primary key default uuid_generate_v4(),
  semestre_id   uuid references semestres(id) on delete cascade,
  materia_id    uuid references materias(id) on delete cascade,  -- null = no es de una materia
  tema_id       uuid references temas(id) on delete set null,
  titulo        text not null,
  tipo          text not null default 'documento',
  corte         text,                   -- "Corte 2 - Parcial 2 (...)"
  ruta_archivo  text unique,            -- relativa a /datos
  extension     text,
  tamano_bytes  bigint,
  url_externa   text,
  notas         text,
  creado_en     timestamptz not null default now(),

  constraint material_tipo_valido
    check (tipo in ('documento','diapositivas','video','audio','libro','articulo',
                    'codigo','enlace','evaluacion','taller','otro')),
  constraint material_tiene_ubicacion
    check (ruta_archivo is not null or url_externa is not null)
);

create index if not exists materiales_materia_idx  on materiales (materia_id);
create index if not exists materiales_semestre_idx on materiales (semestre_id);
create index if not exists materiales_tema_idx     on materiales (tema_id);
create index if not exists materiales_titulo_trgm  on materiales using gin (titulo gin_trgm_ops);


-- =============================================================
-- 5. TRANSCRIPCIONES
-- =============================================================

create table if not exists sesiones_clase (
  id            uuid primary key default uuid_generate_v4(),
  materia_id    uuid not null references materias(id) on delete cascade,
  bloque_id     uuid references bloques_horario(id) on delete set null,
  fecha         date not null,
  hora_inicio   time,
  corte         text,                   -- carpeta de corte de donde salio
  tema_principal text,
  resumen       text,                   -- generado en la ingesta
  asistio       boolean default true,
  creado_en     timestamptz not null default now(),

  -- NULLS NOT DISTINCT: sin esto, dos sesiones sin hora se consideran
  -- distintas y se duplican en cada ingesta.
  constraint sesion_unica unique nulls not distinct (materia_id, fecha, hora_inicio)
);

create index if not exists sesiones_clase_fecha_idx   on sesiones_clase (fecha desc);
create index if not exists sesiones_clase_materia_idx on sesiones_clase (materia_id, fecha desc);


-- Que temas se vieron en cada clase. Relacion N:M: una clase cubre
-- varios temas y un tema se retoma en varias clases. Sin esta tabla
-- solo se sabia la ULTIMA vez que se toco un tema, no en cuales clases.
create table if not exists sesion_temas (
  sesion_clase_id uuid not null references sesiones_clase(id) on delete cascade,
  tema_id         uuid not null references temas(id) on delete cascade,
  primary key (sesion_clase_id, tema_id)
);

create index if not exists sesion_temas_tema_idx on sesion_temas (tema_id);


-- El texto crudo se guarda completo en la base (TOAST lo comprime).
-- Asi la transcripcion sobrevive aunque se mueva la carpeta.
create table if not exists transcripciones (
  id                uuid primary key default uuid_generate_v4(),
  sesion_clase_id   uuid not null unique references sesiones_clase(id) on delete cascade,
  ruta_origen       text,               -- archivo(s) de donde salio
  texto             text,
  duracion_seg      int,
  palabras          int,
  modelo_asr        text default 'whisper-large-v3-turbo',
  estado            text not null default 'pendiente',
  chunks_generados  int default 0,
  error             text,
  procesada_en      timestamptz,
  creado_en         timestamptz not null default now(),

  constraint transcripcion_estado_valido
    check (estado in ('pendiente','procesando','lista','error'))
);

create index if not exists transcripciones_estado_idx on transcripciones (estado)
  where estado <> 'lista';


create table if not exists transcripcion_chunks (
  id                uuid primary key default uuid_generate_v4(),
  transcripcion_id  uuid not null references transcripciones(id) on delete cascade,
  orden             int not null,
  texto             text not null,
  inicio_seg        int,                -- minuto de la grabacion, para citar
  fin_seg           int,
  -- 384 dims: intfloat/multilingual-e5-small. Lo calcula el
  -- microservicio "embeddings", el mismo para indexar y para buscar.
  embedding         vector(384),
  tsv               tsvector generated always as
                      (to_tsvector('spanish', texto)) stored,

  constraint chunk_orden_unico unique (transcripcion_id, orden)
);

create index if not exists chunks_transcripcion_idx on transcripcion_chunks (transcripcion_id);
create index if not exists chunks_tsv_idx on transcripcion_chunks using gin (tsv);

-- HNSW: busqueda aproximada, rapida y sin reentrenar como IVFFlat.
create index if not exists chunks_embedding_idx on transcripcion_chunks
  using hnsw (embedding vector_cosine_ops)
  with (m = 16, ef_construction = 64);


-- =============================================================
-- 6. TAREAS, EVENTOS Y SESIONES DE ESTUDIO
-- =============================================================
-- Los proyectos son tareas con hijos. parent_id evita una tabla
-- aparte y soporta cualquier profundidad de subtareas.

create table if not exists tareas (
  id            uuid primary key default uuid_generate_v4(),
  materia_id    uuid references materias(id) on delete cascade,  -- null = personal
  parent_id     uuid references tareas(id) on delete cascade,
  tema_id       uuid references temas(id) on delete set null,

  titulo        text not null,
  descripcion   text,
  tipo          text not null default 'pendiente',
  estado        text not null default 'pendiente',
  prioridad     smallint not null default 3,        -- 1 baja ... 5 critica

  fecha_limite      timestamptz,
  esfuerzo_est_min  int,                            -- estimado
  esfuerzo_real_min int,                            -- medido, para calibrar
  peso_nota         numeric(5,2),                   -- % de la nota final

  origen        text not null default 'manual',
  completada_en timestamptz,
  creado_en     timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),

  constraint tarea_tipo_valido
    check (tipo in ('parcial','quiz','taller','proyecto','lectura',
                    'entrega','exposicion','pendiente','personal')),
  constraint tarea_estado_valido
    check (estado in ('pendiente','en_progreso','hecha','cancelada')),
  constraint tarea_origen_valido
    check (origen in ('manual','transcripcion','agente','importado','configuracion')),
  constraint tarea_prioridad_valida check (prioridad between 1 and 5),
  constraint tarea_no_es_su_propio_padre check (parent_id is distinct from id),
  constraint tarea_esfuerzo_positivo
    check (esfuerzo_est_min is null or esfuerzo_est_min > 0),
  -- Si esta hecha, tiene fecha de completado. Y viceversa.
  -- El trigger trg_tareas_estado mantiene esto solo.
  constraint tarea_completada_coherente
    check ((estado = 'hecha') = (completada_en is not null))
);

create index if not exists tareas_materia_idx  on tareas (materia_id);
create index if not exists tareas_parent_idx   on tareas (parent_id);
create index if not exists tareas_abiertas_idx on tareas (fecha_limite)
  where estado in ('pendiente','en_progreso');


create table if not exists eventos (
  id              uuid primary key default uuid_generate_v4(),
  titulo          text not null,
  descripcion     text,
  inicio          timestamptz not null,
  fin             timestamptz not null,
  tipo            text not null default 'personal',
  ubicacion       text,
  materia_id      uuid references materias(id) on delete set null,
  bloquea_agenda  boolean not null default true,
  google_event_id text unique,
  creado_en       timestamptz not null default now(),

  constraint evento_rango_valido check (fin > inicio),
  constraint evento_tipo_valido
    check (tipo in ('personal','academico','trabajo','salud','viaje','otro'))
);

create index if not exists eventos_rango_idx on eventos using gist (
  tstzrange(inicio, fin)
) where bloquea_agenda;


create table if not exists sesiones_estudio (
  id                uuid primary key default uuid_generate_v4(),
  materia_id        uuid references materias(id) on delete cascade,
  tarea_id          uuid references tareas(id) on delete cascade,
  tema_id           uuid references temas(id) on delete set null,

  inicio_programado timestamptz not null,
  fin_programado    timestamptz not null,
  inicio_real       timestamptz,
  fin_real          timestamptz,

  estado            text not null default 'propuesta',
  motivo            text,               -- por que el planificador la agendo
  google_event_id   text unique,
  creado_en         timestamptz not null default now(),

  constraint sesion_rango_valido check (fin_programado > inicio_programado),
  constraint sesion_estado_valido
    check (estado in ('propuesta','agendada','en_progreso','completada','omitida')),
  -- Una sesion sin objeto no sirve de nada.
  constraint sesion_tiene_objetivo
    check (tarea_id is not null or tema_id is not null)
);

create index if not exists sesiones_estudio_rango_idx on sesiones_estudio (inicio_programado);
create index if not exists sesiones_estudio_activas_idx on sesiones_estudio (estado)
  where estado in ('propuesta','agendada','en_progreso');
-- huecos_libres y agendar_sesion preguntan por solape de rangos (&&).
create index if not exists sesiones_estudio_ocupa_idx on sesiones_estudio using gist (
  tstzrange(inicio_programado, fin_programado)
) where estado in ('agendada','en_progreso');


-- =============================================================
-- 7. IDEAS
-- =============================================================
-- Lo que se te ocurre y todavia no es tarea: un proyecto para el
-- semillero, un tema para la tesis, algo para aprender. Cuando una
-- idea madura se convierte en tarea y queda enlazada.

create table if not exists ideas (
  id            uuid primary key default uuid_generate_v4(),
  semestre_id   uuid references semestres(id) on delete set null,
  materia_id    uuid references materias(id) on delete set null,
  titulo        text not null,
  descripcion   text,
  etiquetas     text[] not null default '{}',
  estado        text not null default 'nueva',
  tarea_id      uuid references tareas(id) on delete set null,
  creado_en     timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),

  constraint idea_estado_valido
    check (estado in ('nueva','explorando','convertida','descartada')),
  constraint idea_convertida_coherente
    check ((estado = 'convertida') = (tarea_id is not null))
);

create index if not exists ideas_estado_idx on ideas (estado);
create index if not exists ideas_etiquetas_idx on ideas using gin (etiquetas);


-- =============================================================
-- 8. BANDEJA DE PROPUESTAS
-- =============================================================
-- Nada extraido de una transcripcion entra directo al calendario.
-- Cada propuesta guarda el chunk del que salio para poder auditarla.

create table if not exists propuestas (
  id                uuid primary key default uuid_generate_v4(),
  tipo              text not null,
  payload           jsonb not null,     -- la entidad que se crearia
  confianza         numeric(3,2),       -- 0.00 - 1.00
  chunk_id          uuid references transcripcion_chunks(id) on delete set null,
  cita_texto        text,               -- fragmento literal, para revisar rapido

  estado            text not null default 'pendiente',
  entidad_creada_id uuid,               -- id de lo que se creo al aceptar
  creado_en         timestamptz not null default now(),
  resuelta_en       timestamptz,

  constraint propuesta_tipo_valido
    check (tipo in ('tarea','evento','tema','sesion_estudio','material')),
  constraint propuesta_estado_valido
    check (estado in ('pendiente','aceptada','rechazada')),
  constraint propuesta_confianza_valida
    check (confianza is null or confianza between 0 and 1),
  constraint propuesta_resuelta_coherente
    check ((estado = 'pendiente') = (resuelta_en is null))
);

create index if not exists propuestas_pendientes_idx on propuestas (creado_en desc)
  where estado = 'pendiente';


-- =============================================================
-- 9. TARJETAS DE REPASO (FSRS, opcional)
-- =============================================================

create table if not exists tarjetas (
  id            uuid primary key default uuid_generate_v4(),
  tema_id       uuid references temas(id) on delete cascade,
  materia_id    uuid references materias(id) on delete cascade,
  frente        text not null,
  reverso       text not null,
  chunk_id      uuid references transcripcion_chunks(id) on delete set null,

  stability     real,
  difficulty    real,
  due           timestamptz not null default now(),
  state         smallint not null default 0,   -- 0 nueva, 1 aprendiendo, 2 repaso, 3 relapso
  reps          int not null default 0,
  lapses        int not null default 0,
  ultimo_repaso timestamptz,

  suspendida    boolean not null default false,
  creado_en     timestamptz not null default now(),

  constraint tarjeta_state_valido check (state between 0 and 3)
);

create index if not exists tarjetas_due_idx on tarjetas (due) where not suspendida;
create index if not exists tarjetas_tema_idx on tarjetas (tema_id);


create table if not exists repasos (
  id              uuid primary key default uuid_generate_v4(),
  tarjeta_id      uuid not null references tarjetas(id) on delete cascade,
  calificacion    smallint not null,   -- 1 again, 2 hard, 3 good, 4 easy
  revisado_en     timestamptz not null default now(),
  duracion_ms     int,
  stability_previo  real,
  difficulty_previo real,
  intervalo_dias    real,

  constraint repaso_calificacion_valida check (calificacion between 1 and 4)
);

create index if not exists repasos_tarjeta_idx on repasos (tarjeta_id, revisado_en desc);


-- =============================================================
-- 10. MEMORIA DE CONVERSACION
-- =============================================================

create table if not exists conversaciones (
  id          bigserial primary key,
  chat_id     text not null,
  rol         text not null,
  contenido   jsonb not null,
  creado_en   timestamptz not null default now(),
  constraint conv_rol_valido check (rol in ('user','assistant'))
);

create index if not exists conversaciones_chat_idx on conversaciones (chat_id, id desc);


-- =============================================================
-- 11. PREFERENCIAS
-- =============================================================
-- Ajustes personales que usan el planificador y huecos_libres: a que
-- hora empieza y termina el dia de estudio, tope diario, pausas.
-- Clave/valor en vez de columnas: agregar un ajuste nuevo no exige
-- alterar la tabla. Las claves validas las controla fijar_preferencia().

create table if not exists preferencias (
  clave          text primary key,
  valor          text not null,
  actualizado_en timestamptz not null default now()
);


-- =============================================================
-- 12. USO DEL LLM
-- =============================================================
-- Una fila por llamada a un modelo de lenguaje, exitosa o no. Con los
-- free tiers la cuota es el recurso escaso: sin medirla solo te
-- enteras de que se acabo cuando el agente deja de responder.

create table if not exists uso_llm (
  id             bigserial primary key,
  fecha          timestamptz not null default now(),
  servicio       text not null,            -- agente | cli
  proposito      text not null,            -- chat | extraccion | evaluacion
  proveedor      text not null,            -- nombre en la cadena: nube, local, extra
  modelo         text not null,
  estado         smallint not null,        -- codigo HTTP; 0 = sin respuesta
  tokens_entrada int,
  tokens_salida  int,
  duracion_ms    int,
  error          text
);

create index if not exists uso_llm_fecha_idx on uso_llm (fecha desc);


-- =============================================================
-- 13. AUDITORIA
-- =============================================================
-- La llenan los triggers de 06_triggers.sql con OLD y NEW de cada
-- cambio. El rol de la aplicacion solo puede LEERLA: no puede
-- borrar ni editar la bitacora (ver 07_roles.sh).

create table if not exists auditoria (
  id          bigserial primary key,
  tabla       text not null,
  operacion   text not null,
  registro_id uuid,
  antes       jsonb,                    -- OLD
  despues     jsonb,                    -- NEW
  cambios     jsonb,                    -- solo las columnas que cambiaron
  usuario     text not null default current_user,
  fecha       timestamptz not null default now(),
  constraint auditoria_operacion_valida check (operacion in ('INSERT','UPDATE','DELETE'))
);

create index if not exists auditoria_fecha_idx on auditoria (fecha desc);
create index if not exists auditoria_registro_idx on auditoria (tabla, registro_id);
