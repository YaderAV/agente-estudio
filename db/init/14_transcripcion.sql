-- =============================================================
-- TRANSCRIPCION DESDE EL PANEL: cola de trabajos para Whisper
-- =============================================================
-- Subir la grabacion de una clase al panel y pedir "Transcribir" deja
-- un trabajo aqui. El servicio "transcriptor" (faster-whisper en la
-- GPU) lo toma, va avisando su avance y al final le entrega el texto
-- a la API, que lo trocea, lo vectoriza y lo guarda como la
-- transcripcion de la clase con registrar_transcripcion, la misma
-- funcion que usa la cli.
--
-- La cola vive en la base y no en la memoria de un servicio: si el
-- transcriptor se reinicia a mitad de una clase, el trabajo sigue
-- aqui y se retoma. Varios transcriptores (el portatil y el PC de
-- 12 GB) pueden tomar de la misma cola sin pisarse gracias a
-- FOR UPDATE SKIP LOCKED.
-- =============================================================

create table if not exists trabajos_transcripcion (
  id               uuid primary key default uuid_generate_v4(),
  sesion_clase_id  uuid not null references sesiones_clase(id) on delete cascade,
  material_id      uuid not null references materiales(id) on delete cascade,
  estado           text not null default 'pendiente',
  fase             text,                       -- lo que esta haciendo, para el panel
  progreso         real not null default 0,    -- 0 a 1, por minutos de audio
  duracion_seg     int,                        -- largo del audio (lo dice Whisper)
  modelo           text,
  intentos         int not null default 0,
  error            text,
  creado_en        timestamptz not null default now(),
  iniciado_en      timestamptz,
  latido_en        timestamptz,                -- ultima senal de vida del transcriptor
  terminado_en     timestamptz,

  constraint trabajo_estado_valido
    check (estado in ('pendiente','procesando','lista','error','cancelada')),
  constraint trabajo_progreso_valido check (progreso between 0 and 1)
);

-- Una clase no tiene dos trabajos vivos a la vez: pedirlo dos veces
-- (doble clic, dos pestanas) no transcribe dos veces.
create unique index if not exists trabajos_transcripcion_vivo_uq
  on trabajos_transcripcion (sesion_clase_id) where estado in ('pendiente','procesando');
create index if not exists trabajos_transcripcion_cola_idx
  on trabajos_transcripcion (creado_en) where estado in ('pendiente','procesando');
create index if not exists trabajos_transcripcion_clase_idx
  on trabajos_transcripcion (sesion_clase_id, creado_en desc);
create index if not exists trabajos_transcripcion_material_idx
  on trabajos_transcripcion (material_id);


-- Pide transcribir la grabacion de una clase. Sin material, toma la
-- grabacion de la clase: la que se llama CODIGO_FECHA... (igual que la
-- pagina de la clase). Si ya hay un trabajo vivo, devuelve ese.
create or replace function encolar_transcripcion(
  p_clase_id    uuid,
  p_material_id uuid default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_clase    record;
  v_mat      record;
  v_id       uuid;
  v_delante  int;
begin
  select sc.id, sc.fecha, sc.materia_id, m.codigo
    into v_clase
  from sesiones_clase sc
  join materias m on m.id = sc.materia_id
  where sc.id = p_clase_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe esa clase.');
  end if;

  if p_material_id is not null then
    select mt.id, mt.titulo, mt.tipo, mt.ruta_archivo, mt.materia_id
      into v_mat
    from materiales mt where mt.id = p_material_id;
  else
    select mt.id, mt.titulo, mt.tipo, mt.ruta_archivo, mt.materia_id
      into v_mat
    from materiales mt
    where mt.materia_id = v_clase.materia_id
      and mt.tipo in ('audio', 'video')
      and mt.ruta_archivo is not null
      and mt.titulo like replace(v_clase.codigo, '_', '\_') || '\_' || v_clase.fecha::text || '%'
    order by mt.titulo
    limit 1;
  end if;

  if v_mat.id is null then
    return jsonb_build_object('ok', false, 'error', case when p_material_id is null
      then 'Esta clase no tiene grabacion. Subela primero.'
      else 'No existe ese material.' end);
  end if;
  if v_mat.tipo not in ('audio', 'video') or v_mat.ruta_archivo is null then
    return jsonb_build_object('ok', false, 'error',
      'Solo se transcriben grabaciones (audio o video) guardadas en este PC, no enlaces ni documentos.');
  end if;
  if v_mat.materia_id is distinct from v_clase.materia_id then
    return jsonb_build_object('ok', false, 'error', 'Esa grabacion es de otra materia.');
  end if;

  begin
    insert into trabajos_transcripcion (sesion_clase_id, material_id)
    values (p_clase_id, v_mat.id)
    returning id into v_id;
  exception when unique_violation then
    -- Ya hay uno vivo para esta clase (trabajos_transcripcion_vivo_uq).
    select id into v_id from trabajos_transcripcion
    where sesion_clase_id = p_clase_id and estado in ('pendiente', 'procesando');
    return jsonb_build_object('ok', true, 'id', v_id, 'ya_estaba', true,
                              'mensaje', 'Esta clase ya se esta transcribiendo.');
  end;

  select count(*) into v_delante
  from trabajos_transcripcion
  where estado in ('pendiente', 'procesando') and id <> v_id;

  return jsonb_build_object('ok', true, 'id', v_id, 'delante', v_delante,
    'mensaje', case when v_delante = 0
      then format('"%s" en cola para transcribir.', v_mat.titulo)
      else format('"%s" en cola para transcribir, detras de %s %s.', v_mat.titulo, v_delante,
                  case when v_delante = 1 then 'grabacion' else 'grabaciones' end) end);
end $$;


-- El transcriptor pide el siguiente trabajo. Toma el mas viejo de los
-- pendientes, o uno "procesando" cuyo transcriptor dejo de dar senales
-- (se cayo o se reinicio). SKIP LOCKED: si otro transcriptor esta
-- tomando una fila en este instante, se salta esa en vez de esperar.
-- Un audio que tumbo al transcriptor 3 veces no se reintenta mas.
create or replace function tomar_transcripcion(
  p_modelo        text default null,
  p_latido_maximo interval default interval '3 minutes'
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_id uuid;
begin
  update trabajos_transcripcion
  set estado = 'error', terminado_en = now(),
      error = 'El transcriptor se detuvo 3 veces con esta grabacion. Revisa: docker compose logs transcriptor'
  where estado = 'procesando' and latido_en < now() - p_latido_maximo and intentos >= 3;

  select id into v_id
  from trabajos_transcripcion
  where estado = 'pendiente'
     or (estado = 'procesando' and latido_en < now() - p_latido_maximo)
  order by creado_en
  limit 1
  for update skip locked;

  if v_id is null then
    return null;
  end if;

  update trabajos_transcripcion
  set estado = 'procesando', fase = 'Empezando', progreso = 0, error = null,
      modelo = coalesce(p_modelo, modelo), intentos = intentos + 1,
      iniciado_en = now(), latido_en = now()
  where id = v_id;

  return (
    select jsonb_build_object(
      'id', t.id, 'clase_id', t.sesion_clase_id, 'material_id', t.material_id,
      'titulo', mt.titulo, 'extension', mt.extension, 'tamano', mt.tamano_bytes,
      'codigo', m.codigo, 'materia', m.nombre, 'fecha', sc.fecha, 'intento', t.intentos)
    from trabajos_transcripcion t
    join materiales mt     on mt.id = t.material_id
    join sesiones_clase sc on sc.id = t.sesion_clase_id
    join materias m        on m.id = sc.materia_id
    where t.id = v_id);
end $$;


-- Senal de vida y avance. Devuelve false si el trabajo ya no sigue
-- (lo cancelaron, o borraron la clase o la grabacion): el
-- transcriptor deja de trabajar en el.
create or replace function avance_transcripcion(
  p_id           uuid,
  p_progreso     real default null,
  p_fase         text default null,
  p_duracion_seg int  default null
) returns boolean
language plpgsql
set search_path = public
as $$
begin
  update trabajos_transcripcion
  set latido_en    = now(),
      progreso     = coalesce(least(greatest(p_progreso, 0), 1), progreso),
      fase         = coalesce(p_fase, fase),
      duracion_seg = coalesce(p_duracion_seg, duracion_seg)
  where id = p_id and estado = 'procesando';
  return found;
end $$;


-- El texto ya quedo guardado (lo hace la API en la misma transaccion):
-- se cierra el trabajo. Si mientras tanto lo cancelaron, devuelve false
-- y la API deshace todo.
create or replace function completar_transcripcion(
  p_id           uuid,
  p_duracion_seg int default null
) returns boolean
language plpgsql
set search_path = public
as $$
begin
  update trabajos_transcripcion
  set estado = 'lista', progreso = 1, fase = null, terminado_en = now(), latido_en = now(),
      duracion_seg = coalesce(p_duracion_seg, duracion_seg)
  where id = p_id and estado = 'procesando';
  return found;
end $$;


create or replace function fallo_transcripcion(
  p_id    uuid,
  p_error text
) returns boolean
language plpgsql
set search_path = public
as $$
begin
  update trabajos_transcripcion
  set estado = 'error', fase = null, terminado_en = now(),
      error = left(coalesce(nullif(btrim(p_error), ''), 'Error desconocido.'), 2000)
  where id = p_id and estado = 'procesando';
  return found;
end $$;


create or replace function cancelar_transcripcion(p_id uuid) returns jsonb
language plpgsql
set search_path = public
as $$
declare v_estado text;
begin
  update trabajos_transcripcion
  set estado = 'cancelada', fase = null, terminado_en = now()
  where id = p_id and estado in ('pendiente', 'procesando')
  returning estado into v_estado;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Ese trabajo ya no esta en curso.');
  end if;
  return jsonb_build_object('ok', true, 'mensaje',
    'Transcripcion cancelada. El texto que tenia la clase sigue igual.');
end $$;


-- Los trabajos con todo lo que el panel muestra: clase, materia,
-- grabacion y el puesto en la cola de los que esperan.
create or replace view v_trabajos_transcripcion as
select
  t.id, t.estado, t.fase, t.progreso, t.duracion_seg, t.modelo, t.intentos, t.error,
  t.creado_en, t.iniciado_en, t.latido_en, t.terminado_en,
  case when t.estado in ('pendiente', 'procesando')
       then row_number() over (partition by t.estado in ('pendiente', 'procesando')
                               order by t.creado_en) end      as puesto,
  extract(epoch from (coalesce(t.terminado_en, now()) - t.iniciado_en))::int as segundos,
  sc.id   as clase_id,
  sc.fecha,
  sc.tema_principal,
  m.codigo,
  m.nombre as materia,
  m.color,
  mt.id    as material_id,
  mt.titulo as grabacion,
  mt.extension,
  mt.tamano_bytes
from trabajos_transcripcion t
join sesiones_clase sc on sc.id = t.sesion_clase_id
join materias m        on m.id = sc.materia_id
join materiales mt     on mt.id = t.material_id;


comment on table trabajos_transcripcion is 'Cola de transcripciones pedidas desde el panel. El servicio transcriptor (faster-whisper) toma cada trabajo, informa su avance y entrega el texto a la API, que lo guarda con registrar_transcripcion.';
comment on column trabajos_transcripcion.latido_en is 'Ultima senal de vida del transcriptor. Un trabajo procesando sin latido reciente se considera abandonado y se vuelve a tomar.';
comment on function encolar_transcripcion is 'Pide transcribir la grabacion de una clase. Sin material, usa la grabacion que se llama CODIGO_FECHA. Si ya hay un trabajo vivo para la clase, devuelve ese en vez de duplicarlo.';
comment on function tomar_transcripcion is 'El transcriptor toma el trabajo mas antiguo: pendiente, o procesando sin latido reciente (su transcriptor se cayo). FOR UPDATE SKIP LOCKED deja que varios transcriptores compartan la cola sin tomar el mismo trabajo.';
comment on function avance_transcripcion is 'Latido y avance de un trabajo. Devuelve false si ya no sigue (cancelado o borrado) para que el transcriptor lo abandone.';
comment on function completar_transcripcion is 'Cierra un trabajo cuyo texto ya se guardo en la misma transaccion. Devuelve false si lo cancelaron entretanto, y la API deshace el guardado.';
comment on function fallo_transcripcion is 'Marca un trabajo como fallido con el motivo, para mostrarlo en el panel.';
comment on function cancelar_transcripcion is 'Cancela un trabajo pendiente o en curso. La transcripcion anterior de la clase no se toca.';
comment on view v_trabajos_transcripcion is 'Trabajos de transcripcion con su clase, materia y grabacion, y el puesto en la cola de los que siguen vivos.';
