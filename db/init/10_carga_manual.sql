-- =============================================================
-- CARGA MANUAL DESDE EL PANEL
-- =============================================================
-- El semestre, las materias, el horario, las clases y los materiales
-- se pueden cargar a mano desde el panel (pantalla Semestre y cada
-- curso), sin archivo YAML ni carpeta. Es la alternativa a
-- "cli configurar" / "cli ingestar", y las dos conviven: lo que entra
-- por un lado se ve y se edita por el otro.
--
-- Las reglas son las mismas que en la carga por YAML. Estas funciones
-- llaman a los mismos procedimientos (sp_configurar_semestre,
-- sp_activar_semestre, sp_registrar_materia, registrar_sesion_clase,
-- registrar_tema) y el horario sin cruces lo sigue garantizando la
-- restriccion de exclusion bloque_sin_solape: aqui solo se busca ANTES
-- con que choca, para decirlo en una frase.
--
-- Devuelven jsonb {ok, id, mensaje} o {ok: false, error}, como el
-- resto de funciones que usa la API. Las frases van sin tildes (el
-- SQL es ASCII), igual que en 03_funciones.sql.
--
-- Idempotente: se puede volver a correr con "docker compose run --rm migrar".
-- =============================================================


-- Dia de la semana desde texto: "lunes".."domingo" (con o sin tilde)
-- o "1".."7" (ISO). NULL si no lo entiende.
create or replace function dia_desde_texto(p_dia text)
returns int
language sql stable
set search_path = public
as $$
  select case
    when btrim(p_dia) ~ '^[1-7]$' then btrim(p_dia)::int
    else array_position(array['lunes','martes','miercoles','jueves','viernes','sabado','domingo'],
                        unaccent(lower(btrim(p_dia))))
  end;
$$;


-- =============================================================
-- 1. SEMESTRE
-- =============================================================
-- Sin p_id crea uno nuevo; con p_id lo edita (nombre y fechas).
-- p_activar deja este como el semestre activo y archiva el anterior
-- (no se borra nada: sigue consultable).

create or replace function guardar_semestre(
  p_nombre       text,
  p_fecha_inicio date,
  p_fecha_fin    date,
  p_activar      boolean default true,
  p_periodo      text    default null,
  p_id           uuid    default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_id     uuid := p_id;
  v_nombre text := btrim(coalesce(p_nombre, ''));
  v_antes  text;
begin
  if v_nombre = '' then
    return jsonb_build_object('ok', false, 'error', 'El semestre necesita un nombre.');
  end if;
  if p_fecha_inicio is null or p_fecha_fin is null then
    return jsonb_build_object('ok', false, 'error', 'Indica la fecha de inicio y la de fin.');
  end if;
  if p_fecha_fin <= p_fecha_inicio then
    return jsonb_build_object('ok', false, 'error',
      format('El semestre termina (%s) antes de empezar (%s).', p_fecha_fin, p_fecha_inicio));
  end if;
  if exists (select 1 from semestres where nombre = v_nombre and id is distinct from v_id) then
    return jsonb_build_object('ok', false, 'error',
      format('Ya existe un semestre llamado "%s". Usa otro nombre.', v_nombre));
  end if;

  select nombre into v_antes from semestres where activo and id is distinct from v_id;

  if v_id is null then
    call sp_configurar_semestre(v_nombre, p_fecha_inicio, p_fecha_fin, null,
                                nullif(btrim(p_periodo), ''), null, v_id);
  else
    update semestres
    set nombre = v_nombre, fecha_inicio = p_fecha_inicio, fecha_fin = p_fecha_fin,
        periodo = coalesce(nullif(btrim(p_periodo), ''), periodo)
    where id = v_id;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'No existe ese semestre.');
    end if;
  end if;

  if p_activar then
    call sp_activar_semestre(v_nombre);
  end if;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', case
      when p_id is not null then format('Semestre "%s" guardado.', v_nombre)
      when p_activar and v_antes is not null
        then format('Semestre "%s" creado y activo. "%s" queda archivado.', v_nombre, v_antes)
      when p_activar then format('Semestre "%s" creado y activo.', v_nombre)
      else format('Semestre "%s" creado (sin activar).', v_nombre)
    end);
end $$;


-- =============================================================
-- 2. MATERIAS
-- =============================================================
-- Sin p_id la crea en el semestre activo; con p_id la edita.
-- El NRC es opcional (no todas las universidades lo usan): si falta,
-- se usa el codigo. Sin color, se elige uno de la paleta que no use
-- otra materia del semestre.

create or replace function guardar_materia(
  p_codigo    text,
  p_nombre    text,
  p_nrc       text default null,
  p_profesor  text default null,
  p_color     text default null,
  p_creditos  int  default null,
  p_carpeta   text default null,
  p_id        uuid default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_codigo   text := upper(btrim(coalesce(p_codigo, '')));
  v_nombre   text := btrim(coalesce(p_nombre, ''));
  v_nrc      text := coalesce(nullif(btrim(p_nrc), ''), upper(btrim(coalesce(p_codigo, ''))));
  v_color    text := nullif(btrim(p_color), '');
  v_semestre record;
  v_id       uuid := p_id;
  v_paleta   text[] := array['#F5A46B','#8FA9F0','#7FDCB4','#C79BF0','#F5867B','#F5D26B',
                             '#4FD1D9','#B5D96B','#F09BC6','#9BB0C7'];
begin
  if v_codigo !~ '^[A-Z0-9_-]{2,15}$' then
    return jsonb_build_object('ok', false, 'error',
      'El codigo debe tener de 2 a 15 letras o numeros, sin espacios (por ejemplo BDD1001).');
  end if;
  if v_nombre = '' then
    return jsonb_build_object('ok', false, 'error', 'La materia necesita un nombre.');
  end if;
  if v_color is not null and v_color !~ '^#[0-9A-Fa-f]{6}$' then
    return jsonb_build_object('ok', false, 'error', 'El color debe tener el formato #RRGGBB.');
  end if;
  if p_creditos is not null and (p_creditos < 0 or p_creditos > 30) then
    return jsonb_build_object('ok', false, 'error', 'Los creditos deben estar entre 0 y 30.');
  end if;

  if v_id is null then
    select id, nombre into v_semestre from semestres where activo;
  else
    select s.id, s.nombre into v_semestre
    from materias m join semestres s on s.id = m.semestre_id where m.id = v_id;
  end if;
  if v_semestre.id is null then
    return jsonb_build_object('ok', false, 'error', case when v_id is null
      then 'No hay un semestre activo. Crea el semestre primero.'
      else 'No existe esa materia.' end);
  end if;

  if exists (select 1 from materias where semestre_id = v_semestre.id and codigo = v_codigo
             and id is distinct from v_id) then
    return jsonb_build_object('ok', false, 'error',
      format('Ya hay una materia %s en "%s".', v_codigo, v_semestre.nombre));
  end if;
  if exists (select 1 from materias where semestre_id = v_semestre.id and nrc = v_nrc
             and id is distinct from v_id) then
    return jsonb_build_object('ok', false, 'error',
      format('El NRC %s ya lo usa otra materia de "%s".', v_nrc, v_semestre.nombre));
  end if;

  if v_color is null and v_id is null then
    select c into v_color from unnest(v_paleta) with ordinality as x(c, n)
    where upper(c) not in (select upper(color) from materias
                           where semestre_id = v_semestre.id and color is not null)
    order by n limit 1;
    v_color := coalesce(v_color, v_paleta[1 + (select count(*) from materias
                                               where semestre_id = v_semestre.id)::int % 10]);
  end if;

  if v_id is null then
    call sp_registrar_materia(v_semestre.nombre, v_codigo, v_nrc, v_nombre,
                              nullif(btrim(p_profesor), ''), v_color,
                              nullif(btrim(p_carpeta), ''), p_creditos, v_id);
  else
    update materias
    set codigo = v_codigo, nrc = v_nrc, nombre = v_nombre,
        profesor = nullif(btrim(p_profesor), ''),
        color = coalesce(v_color, color),
        creditos = p_creditos::smallint,
        carpeta = nullif(btrim(p_carpeta), '')
    where id = v_id;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id, 'codigo', v_codigo,
    'mensaje', format(case when p_id is null then 'Materia %s (%s) creada.'
                           else 'Materia %s (%s) guardada.' end, v_nombre, v_codigo));
end $$;


-- Borra una materia y todo lo suyo (clases, temas, tareas, materiales,
-- palacios): las llaves foraneas estan en ON DELETE CASCADE. Devuelve
-- las rutas de los archivos que se subieron desde el panel, para que
-- la API los borre del disco.
create or replace function eliminar_materia(p_id uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_m        record;
  v_clases   int;
  v_tareas   int;
  v_archivos text[];
begin
  select id, codigo, nombre into v_m from materias where id = p_id;
  if v_m.id is null then
    return jsonb_build_object('ok', false, 'error', 'No existe esa materia.');
  end if;
  select count(*) into v_clases from sesiones_clase where materia_id = p_id;
  select count(*) into v_tareas from tareas where materia_id = p_id;
  select coalesce(array_agg(ruta_archivo), '{}') into v_archivos
  from materiales where materia_id = p_id and ruta_archivo like '@subidos/%';

  -- Primero sus tareas: asi una idea convertida en tarea se suelta antes, sin
  -- depender del orden de las llaves (cambia en una base restaurada).
  delete from tareas where materia_id = p_id;
  delete from materias where id = p_id;

  return jsonb_build_object('ok', true, 'archivos', to_jsonb(v_archivos),
    'mensaje', format('Materia %s (%s) eliminada, con %s clases y %s tareas.',
                      v_m.nombre, v_m.codigo, v_clases, v_tareas));
end $$;


-- =============================================================
-- 3. HORARIO
-- =============================================================
-- Un bloque a la vez (sp_reemplazar_horario, el de la carga por YAML,
-- reemplaza el horario entero de una materia). Sin p_id lo agrega;
-- con p_id lo edita.

create or replace function guardar_bloque(
  p_materia_id uuid,
  p_dia        text,
  p_inicio     time,
  p_fin        time,
  p_salon      text default null,
  p_modalidad  text default null,
  p_id         uuid default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_m     record;
  v_dia   int := dia_desde_texto(p_dia);
  v_mod   text := coalesce(nullif(lower(btrim(p_modalidad)), ''), 'presencial');
  v_otro  record;
  v_id    uuid := p_id;
  v_dias  text[] := array['lunes','martes','miercoles','jueves','viernes','sabado','domingo'];
begin
  select id, semestre_id, codigo into v_m from materias where id = p_materia_id;
  if v_m.id is null then
    return jsonb_build_object('ok', false, 'error', 'No existe esa materia.');
  end if;
  if v_dia is null then
    return jsonb_build_object('ok', false, 'error',
      format('Dia invalido "%s". Usa lunes a domingo.', p_dia));
  end if;
  if p_inicio is null or p_fin is null or p_fin <= p_inicio then
    return jsonb_build_object('ok', false, 'error', 'La hora de fin debe ser despues de la de inicio.');
  end if;
  if v_mod not in ('presencial', 'virtual', 'hibrida') then
    return jsonb_build_object('ok', false, 'error', 'La modalidad es presencial, virtual o hibrida.');
  end if;

  -- La misma regla que bloque_sin_solape, consultada antes para poder
  -- decir con que clase se cruza.
  select m.codigo, m.nombre, b.hora_inicio, b.hora_fin into v_otro
  from bloques_horario b join materias m on m.id = b.materia_id
  where b.semestre_id = v_m.semestre_id and b.dia_semana = v_dia
    and b.id is distinct from v_id
    and b.hora_inicio < p_fin and p_inicio < b.hora_fin
  order by b.hora_inicio limit 1;
  if v_otro.codigo is not null then
    return jsonb_build_object('ok', false, 'error',
      format('Se cruza con %s (%s) el %s de %s a %s.', v_otro.nombre, v_otro.codigo,
             v_dias[v_dia], to_char(v_otro.hora_inicio, 'HH24:MI'),
             to_char(v_otro.hora_fin, 'HH24:MI')));
  end if;

  if v_id is null then
    insert into bloques_horario (materia_id, semestre_id, dia_semana, hora_inicio, hora_fin,
                                 salon, modalidad)
    values (v_m.id, v_m.semestre_id, v_dia, p_inicio, p_fin, nullif(btrim(p_salon), ''), v_mod)
    returning id into v_id;
  else
    update bloques_horario
    set dia_semana = v_dia, hora_inicio = p_inicio, hora_fin = p_fin,
        salon = nullif(btrim(p_salon), ''), modalidad = v_mod
    where id = v_id and materia_id = v_m.id;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'No existe ese bloque en esa materia.');
    end if;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', format('%s: %s de %s a %s.', v_m.codigo, v_dias[v_dia],
                      to_char(p_inicio, 'HH24:MI'), to_char(p_fin, 'HH24:MI')));
exception
  when exclusion_violation then      -- carrera con otra escritura: la restriccion manda
    return jsonb_build_object('ok', false, 'error', 'Ese bloque se cruza con otra clase del semestre.');
end $$;


create or replace function eliminar_bloque(p_id uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
begin
  delete from bloques_horario where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'No existe ese bloque.');
  end if;
  return jsonb_build_object('ok', true, 'mensaje', 'Bloque quitado del horario.');
end $$;


-- =============================================================
-- 4. CLASES
-- =============================================================
-- Registra (o edita) una clase con lo que escribe el estudiante:
-- tema, resumen y temas vistos. La transcripcion o los apuntes se
-- trocean y vectorizan en la API (necesita el servicio de embeddings)
-- y entran con registrar_transcripcion, la misma funcion de la cli.
--
-- p_temas reemplaza los temas de ESA clase; NULL los deja como estan.
-- Sin p_hora, registrar_sesion_clase la toma del horario si ese dia
-- hay un solo bloque de la materia.

-- p_materia solo hace falta al crear (al editar, la clase ya tiene la
-- suya); por eso las dos primeras tienen DEFAULT y se validan adentro.
create or replace function guardar_clase(
  p_materia  text   default null,
  p_fecha    date   default null,
  p_hora     time   default null,
  p_corte    text   default null,
  p_tema     text   default null,
  p_resumen  text   default null,
  p_temas    text[] default null,
  p_id       uuid   default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_id       uuid := p_id;
  v_codigo   text;
  v_r        jsonb;
  v_t        text;
  v_n        int := 0;
begin
  if p_fecha is null then
    return jsonb_build_object('ok', false, 'error', 'La clase necesita una fecha.');
  end if;

  if v_id is null then
    select m.codigo into v_codigo
    from materias m join semestres s on s.id = m.semestre_id
    where s.activo and m.id = resolver_materia(p_materia);
    if v_codigo is null then
      return jsonb_build_object('ok', false, 'error',
        format('No existe "%s" en el semestre activo. Disponibles: %s',
               p_materia, coalesce(materias_disponibles(), 'ninguna')));
    end if;
    v_r := registrar_sesion_clase(v_codigo, p_fecha, p_hora, nullif(btrim(p_corte), ''));
    if not (v_r->>'ok')::boolean then
      return v_r;
    end if;
    v_id := (v_r->>'id')::uuid;
  else
    select m.codigo into v_codigo
    from sesiones_clase sc join materias m on m.id = sc.materia_id where sc.id = v_id;
    if v_codigo is null then
      return jsonb_build_object('ok', false, 'error', 'No existe esa clase.');
    end if;
    begin
      update sesiones_clase
      set fecha = p_fecha, hora_inicio = coalesce(p_hora, hora_inicio),
          corte = nullif(btrim(p_corte), '')
      where id = v_id;
    exception when unique_violation then
      return jsonb_build_object('ok', false, 'error',
        'Ya hay otra clase de esa materia ese dia a esa hora.');
    end;
  end if;

  update sesiones_clase
  set tema_principal = nullif(btrim(p_tema), ''), resumen = nullif(btrim(p_resumen), '')
  where id = v_id;

  if p_temas is not null then
    delete from sesion_temas where sesion_clase_id = v_id;
    foreach v_t in array p_temas loop
      if btrim(coalesce(v_t, '')) <> '' then
        v_r := registrar_tema(v_codigo, btrim(v_t), null, null, p_fecha, v_id);
        v_n := v_n + (v_r->>'ok')::boolean::int;
      end if;
    end loop;
  end if;

  return jsonb_build_object('ok', true, 'id', v_id, 'codigo', v_codigo,
    'mensaje', format('Clase de %s del %s guardada%s.', v_codigo, to_char(p_fecha, 'DD/MM/YYYY'),
                      case when v_n = 1 then ' con 1 tema'
                           when v_n > 1 then format(' con %s temas', v_n) else '' end));
end $$;


create or replace function eliminar_clase(p_id uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare v_c record;
begin
  select sc.fecha, m.codigo into v_c
  from sesiones_clase sc join materias m on m.id = sc.materia_id where sc.id = p_id;
  if v_c.codigo is null then
    return jsonb_build_object('ok', false, 'error', 'No existe esa clase.');
  end if;
  -- Transcripcion, fragmentos, temas de la clase y su palacio se van en
  -- cascada. Los temas quedan en la materia (los puede usar otra clase).
  delete from sesiones_clase where id = p_id;
  return jsonb_build_object('ok', true,
    'mensaje', format('Clase de %s del %s eliminada.', v_c.codigo, to_char(v_c.fecha, 'DD/MM/YYYY')));
end $$;


-- =============================================================
-- 5. MATERIALES
-- =============================================================
-- Un archivo subido desde el panel (ruta "@subidos/...", vive en el
-- volumen agente_subidos) o un enlace (url_externa). Los de la carpeta
-- del semestre siguen entrando con registrar_material (cli materiales).

create or replace function registrar_material_manual(
  p_materia   text,
  p_titulo    text,
  p_tipo      text   default 'documento',
  p_corte     text   default null,
  p_ruta      text   default null,
  p_url       text   default null,
  p_extension text   default null,
  p_tamano    bigint default null
) returns jsonb
language plpgsql
set search_path = public
as $$
declare
  v_materia record;
  v_id      uuid;
  v_tipo    text := coalesce(nullif(lower(btrim(p_tipo)), ''), 'documento');
begin
  if btrim(coalesce(p_titulo, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'El material necesita un titulo.');
  end if;
  if p_ruta is null and nullif(btrim(p_url), '') is null then
    return jsonb_build_object('ok', false, 'error', 'Sube un archivo o pega un enlace.');
  end if;
  if p_url is not null and btrim(p_url) !~* '^https?://' then
    return jsonb_build_object('ok', false, 'error', 'El enlace debe empezar por http:// o https://');
  end if;
  if p_ruta is not null and p_ruta !~ '^@subidos/' then
    return jsonb_build_object('ok', false, 'error', 'Ruta de archivo invalida.');
  end if;
  if v_tipo not in ('documento','diapositivas','video','audio','libro','articulo',
                    'codigo','enlace','evaluacion','taller','otro') then
    return jsonb_build_object('ok', false, 'error', format('Tipo de material desconocido: %s.', p_tipo));
  end if;

  select m.id, m.semestre_id into v_materia
  from materias m join semestres s on s.id = m.semestre_id
  where s.activo and m.id = resolver_materia(p_materia);
  if v_materia.id is null and nullif(btrim(p_materia), '') is not null then
    return jsonb_build_object('ok', false, 'error',
      format('No existe "%s" en el semestre activo.', p_materia));
  end if;

  insert into materiales (semestre_id, materia_id, titulo, tipo, corte, ruta_archivo,
                          url_externa, extension, tamano_bytes)
  values (coalesce(v_materia.semestre_id, (select id from semestres where activo)),
          v_materia.id, btrim(p_titulo), v_tipo, nullif(btrim(p_corte), ''), p_ruta,
          nullif(btrim(p_url), ''), lower(nullif(btrim(p_extension), '')), p_tamano)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id,
    'mensaje', format('"%s" agregado a los materiales.', btrim(p_titulo)));
end $$;


-- Solo se borran los que se cargaron a mano. Los de la carpeta del
-- semestre vuelven a aparecer con "cli materiales": esos se quitan de
-- la carpeta. Devuelve la ruta del archivo para que la API lo borre.
create or replace function eliminar_material(p_id uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare v_m record;
begin
  select titulo, ruta_archivo, url_externa into v_m from materiales where id = p_id;
  if v_m.titulo is null then
    return jsonb_build_object('ok', false, 'error', 'No existe ese material.');
  end if;
  if coalesce(v_m.ruta_archivo, '') not like '@subidos/%' and v_m.url_externa is null then
    return jsonb_build_object('ok', false, 'error',
      'Ese material viene de la carpeta del semestre: quitalo de la carpeta y vuelve a correr '
      || '"docker compose run --rm cli materiales".');
  end if;
  delete from materiales where id = p_id;
  return jsonb_build_object('ok', true, 'archivo', v_m.ruta_archivo,
    'mensaje', format('"%s" eliminado.', v_m.titulo));
end $$;
