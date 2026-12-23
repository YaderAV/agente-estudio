// =============================================================
// Carga manual: los formularios para meter a mano el semestre, las
// materias, el horario, las clases y los materiales. Cada uno es una
// llamada a la API (servicios/api/carga.py), que llama una funcion de
// la base (db/init/10_carga_manual.sql): las reglas viven alla.
// =============================================================

import {
  h, api, enviar, subirArchivo, formulario, confirmar, avisar, cambio, cursosCambiaron, estado,
  hoy, ir, miles, rutaActual, recargarVista,
} from "./nucleo.js";
import { pedirTranscripcion } from "./transcripcion.js";

const DIAS = [["lunes", "Lunes"], ["martes", "Martes"], ["miercoles", "Miércoles"], ["jueves", "Jueves"],
  ["viernes", "Viernes"], ["sabado", "Sábado"], ["domingo", "Domingo"]];
const MODALIDADES = [["presencial", "Presencial"], ["virtual", "Virtual"], ["hibrida", "Híbrida"]];
const TIPOS_MATERIAL = [["", "Automático (por el nombre)"], ["documento", "Documento"],
  ["diapositivas", "Diapositivas"], ["evaluacion", "Evaluación (parcial, quiz)"], ["taller", "Taller"],
  ["libro", "Libro"], ["articulo", "Artículo"], ["codigo", "Código"], ["audio", "Audio"],
  ["video", "Video"], ["otro", "Otro"]];
const TIPOS_ENLACE = [["enlace", "Enlace"], ["video", "Video"], ["libro", "Libro"],
  ["articulo", "Artículo"], ["documento", "Documento"]];
const PALETA = ["#F5A46B", "#8FA9F0", "#7FDCB4", "#C79BF0", "#F5867B", "#F5D26B", "#4FD1D9",
  "#B5D96B", "#F09BC6", "#9BB0C7"];

const hecho = (r, omision) => {
  avisar(r?.mensaje || omision);
  cambio();
  return r;
};
const materiasActivas = () => estado.cursos.map((c) => [c.codigo, `${c.materia} (${c.codigo})`]);

// ---------- semestre ----------

export function formSemestre(s = null) {
  return formulario({
    titulo: s ? "Editar semestre" : "Nuevo semestre",
    sub: s ? null : "El periodo académico que vas a organizar. Después le agregas las materias.",
    campos: [
      { n: "nombre", rotulo: "Nombre", valor: s?.nombre, requerido: true, marcador: "Semestre 2027-1" },
      [{ n: "fecha_inicio", rotulo: "Empieza", tipo: "fecha", valor: s?.fecha_inicio, requerido: true },
        { n: "fecha_fin", rotulo: "Termina", tipo: "fecha", valor: s?.fecha_fin, requerido: true }],
      { n: "periodo", rotulo: "Periodo (opcional)", valor: s?.periodo, marcador: "2027-10" },
      s ? null : { n: "activar", rotulo: "Dejarlo como semestre activo (si había otro, queda archivado sin borrar nada)",
        tipo: "casilla", valor: true },
    ],
    guardar: s ? "Guardar" : "Crear",
    al: async (v) => {
      const r = s
        ? await enviar(`/semestres/${s.id}`, { ...v, activar: false }, "PUT")
        : await enviar("/semestres", v);
      avisar(r.mensaje);
      await cursosCambiaron();
      return r;
    },
  });
}

export async function activarSemestre(nombre) {
  if (!(await confirmar(`¿Activar "${nombre}"?`, "El semestre activo es el que ven el calendario, los cursos y el agente. El actual queda archivado, sin borrar nada."))) return;
  await enviar(`/semestres/${encodeURIComponent(nombre)}/activar`);
  avisar(`"${nombre}" es ahora el semestre activo.`);
  await cursosCambiaron();
}

// ---------- materias ----------

const colorLibre = () => PALETA.find((c) => !estado.cursos.some((x) => (x.color || "").toUpperCase() === c)) || PALETA[0];

// m: fila de GET /materias (id, codigo, nombre, profesor, nrc, color, creditos, carpeta)
export function formMateria(m = null) {
  return formulario({
    titulo: m ? `Editar ${m.nombre}` : "Nueva materia",
    sub: m ? null : "Se agrega al semestre activo. El horario se pone después, bloque por bloque.",
    campos: [
      [{ n: "codigo", rotulo: "Código", valor: m?.codigo, requerido: true, marcador: "BDD1001",
        ayuda: "Corto y sin espacios. Así la nombras ante el agente." },
      { n: "color", rotulo: "Color", tipo: "color", valor: m?.color || colorLibre() }],
      { n: "nombre", rotulo: "Nombre", valor: m?.nombre, requerido: true, marcador: "Bases de Datos" },
      { n: "profesor", rotulo: "Profesor (opcional)", valor: m?.profesor },
      [{ n: "nrc", rotulo: "NRC o sección (opcional)", valor: m?.nrc && m.nrc !== m.codigo ? m.nrc : "" },
        { n: "creditos", rotulo: "Créditos (opcional)", tipo: "numero", min: 0, max: 30, valor: m?.creditos }],
      { n: "carpeta", rotulo: "Carpeta (opcional)", valor: m?.carpeta,
        ayuda: "Solo si también cargas archivos por carpeta (cli ingestar): el nombre de la subcarpeta de esta materia." },
    ],
    extra: m ? [{ texto: "Eliminar materia", clase: "fantasma peligro", al: () => eliminarMateria(m) }] : [],
    guardar: m ? "Guardar" : "Crear",
    al: async (v) => {
      const r = m ? await enviar(`/materias/${m.id}`, v, "PUT") : await enviar("/materias", v);
      avisar(r.mensaje);
      await cursosCambiaron();
      // Si se cambio el codigo estando en su curso, la direccion vieja ya no existe.
      const ruta = rutaActual();
      if (m && ruta.partes[0] === "cursos" && ruta.partes[1] === m.codigo && r.codigo !== m.codigo) ir(`#/cursos/${r.codigo}`);
      return r;
    },
  });
}

export async function eliminarMateria(m) {
  const c = estado.porCodigo[m.codigo] || {};
  const cuenta = [c.clases && `${c.clases} clases`, c.materiales && `${c.materiales} materiales`,
    (c.tareas_abiertas || c.tareas_hechas) && `${Number(c.tareas_abiertas || 0) + Number(c.tareas_hechas || 0)} tareas`,
    c.temas && `${c.temas} temas`].filter(Boolean);
  const sub = (cuenta.length ? `Se borra junto con ${cuenta.join(", ")}, sus palacios y tarjetas. ` : "") +
    "No se puede deshacer (salvo restaurando un respaldo).";
  if (!(await confirmar(`¿Eliminar ${m.nombre} (${m.codigo})?`, sub, "Eliminar", true))) return false;
  const r = await api(`/materias/${m.id}`, { metodo: "DELETE" });
  avisar(r.mensaje);
  await cursosCambiaron();
  if (rutaActual().partes[0] === "cursos") ir("#/semestre");
  return true;
}

// ---------- horario ----------

// materia: {id, codigo, nombre}; b: fila de v_horario (bloque_id, dia_semana, hora_inicio...)
export function formBloque(materia, b = null) {
  return formulario({
    titulo: b ? `Bloque de ${materia.nombre}` : `Agregar horario a ${materia.nombre}`,
    sub: "Un bloque es una clase fija a la semana. Si se cruza con otra materia, te digo con cuál.",
    campos: [
      { n: "dia", rotulo: "Día", tipo: "select", opciones: DIAS, valor: b ? DIAS[b.dia_semana - 1][0] : "lunes" },
      [{ n: "inicio", rotulo: "Desde", tipo: "hora", valor: b?.hora_inicio?.slice(0, 5) || "08:00", requerido: true },
        { n: "fin", rotulo: "Hasta", tipo: "hora", valor: b?.hora_fin?.slice(0, 5) || "10:00", requerido: true }],
      [{ n: "salon", rotulo: "Salón (opcional)", valor: b?.salon },
        { n: "modalidad", rotulo: "Modalidad", tipo: "select", opciones: MODALIDADES, valor: b?.modalidad || "presencial" }],
    ],
    extra: b ? [{ texto: "Quitar", clase: "fantasma peligro", al: async () => {
      hecho(await api(`/bloques/${b.bloque_id}`, { metodo: "DELETE" }));
    } }] : [],
    guardar: b ? "Guardar" : "Agregar",
    al: async (v) => {
      const cuerpo = { ...v, materia_id: materia.id };
      return hecho(b ? await enviar(`/bloques/${b.bloque_id}`, cuerpo, "PUT") : await enviar("/bloques", cuerpo));
    },
  });
}

// ---------- clases ----------

const separarTemas = (t) => (t || "").split(/[\n,;]+/).map((x) => x.trim()).filter(Boolean);
const esVideo = (f) => (f.type || "").startsWith("video/") || /\.(mp4|mkv|webm|mov)$/i.test(f.name);

// clase: lo que devuelve GET /clases/{id} (para editar); codigo: materia al crear
export function formClase({ codigo = "", clase = null } = {}) {
  const editar = !!clase;
  return formulario({
    titulo: editar ? "Editar la clase" : "Registrar una clase",
    sub: editar ? `${clase.materia} · ${clase.fecha}`
      : "Lo que se vio en una clase. Todo es opcional menos la materia y la fecha.",
    campos: [
      editar ? null : { n: "materia", rotulo: "Materia", tipo: "select", opciones: materiasActivas(),
        valor: codigo || estado.cursos[0]?.codigo, requerido: true },
      [{ n: "fecha", rotulo: "Fecha", tipo: "fecha", valor: clase?.fecha || hoy(), requerido: true },
        { n: "hora", rotulo: "Hora (opcional)", tipo: "hora", valor: clase?.hora_inicio?.slice(0, 5),
          ayuda: "Vacía = la de tu horario ese día." }],
      { n: "tema_principal", rotulo: "Tema de la clase", valor: clase?.tema_principal, marcador: "Normalización: 1FN a 3FN" },
      { n: "resumen", rotulo: "Resumen", tipo: "area", filas: 4, valor: clase?.resumen },
      { n: "temas", rotulo: "Temas vistos", tipo: "area", filas: 2, valor: (clase?.temas || []).map((t) => t.nombre).join("\n"),
        ayuda: "Uno por línea o separados por comas. Alimentan el repaso y el mapa de temas." },
      { n: "corte", rotulo: "Corte (opcional)", valor: clase?.corte, marcador: "Corte 1" },
      { n: "texto", rotulo: "Transcripción o apuntes", tipo: "area", filas: 6,
        marcador: "Pega aquí la transcripción o tus apuntes de la clase…",
        ayuda: clase?.palabras
          ? `Vacío conserva el texto que ya tiene (${miles(clase.palabras)} palabras). Lo que pegues lo reemplaza.`
          : "Opcional. Con texto, la clase se puede buscar, el agente puede citarla y sirve para crear su palacio mental." },
      { n: "archivo_texto", rotulo: "…o súbela como archivo", tipo: "archivo", acepta: ".txt,.srt,.vtt,.md,text/plain",
        ayuda: ".txt, .srt o .vtt. Si eliges un archivo, se usa en lugar del texto pegado." },
      { n: "grabacion", rotulo: "Grabación (opcional)", tipo: "archivo", acepta: "audio/*,video/*",
        ayuda: "El audio o video de la clase: queda en la página de la clase para oírlo." },
      { n: "transcribir", rotulo: "Si subes una grabación, transcribirla con Whisper (en este PC)", tipo: "casilla", valor: true },
    ],
    extra: editar ? [{ texto: "Eliminar clase", clase: "fantasma peligro", al: () => eliminarClase(clase) }] : [],
    guardar: editar ? "Guardar" : "Registrar",
    al: async (v) => {
      const texto = v.archivo_texto ? await v.archivo_texto.text() : v.texto;
      const cuerpo = {
        materia: v.materia, fecha: v.fecha, hora: v.hora, corte: v.corte, tema_principal: v.tema_principal,
        resumen: v.resumen, temas: separarTemas(v.temas), texto: texto || null,
        archivo: v.archivo_texto?.name || null,
      };
      const r = editar ? await enviar(`/clases/${clase.id}`, cuerpo, "PUT") : await enviar("/clases", cuerpo);
      const cod = r.codigo || clase?.codigo;
      if (v.grabacion) {
        avisar("Subiendo la grabación…");
        // La pagina de la clase reconoce su audio por el nombre: CODIGO_FECHA...
        const m = await subirArchivo("/materiales/subir", v.grabacion, { nombre: v.grabacion.name,
          titulo: `${cod}_${v.fecha}_grabacion`, materia: cod, tipo: esVideo(v.grabacion) ? "video" : "audio" });
        // Al terminar, el texto de Whisper reemplaza el que se haya pegado.
        if (v.transcribir) await pedirTranscripcion(r.id || clase.id, m.id);
      }
      hecho(r);
      if (!editar) ir(`#/clase/${r.id}`);
      // La pagina de la clase no se repinta sola (cortaria el audio): se recarga.
      else if (rutaActual().partes[0] === "clase") recargarVista();
      return r;
    },
  });
}

export async function eliminarClase(c) {
  if (!(await confirmar(`¿Eliminar la clase del ${c.fecha}?`,
    "Se borran su transcripción, su resumen y su palacio mental. Los temas quedan en la materia.", "Eliminar", true))) return false;
  hecho(await api(`/clases/${c.id}`, { metodo: "DELETE" }));
  ir(`#/cursos/${c.codigo}`);
  return true;
}

// ---------- materiales ----------

export function formSubirMaterial(codigo) {
  return formulario({
    titulo: "Subir un material",
    sub: "Diapositivas, talleres, parciales, lecturas… Se guarda en este PC, dentro de Docker.",
    campos: [
      { n: "archivo", rotulo: "Archivo", tipo: "archivo", requerido: true,
        alElegir: (f, campos) => {
          if (f && !campos.titulo.value) campos.titulo.value = f.name.replace(/\.[^.]+$/, "");
        } },
      { n: "titulo", rotulo: "Título", marcador: "Se toma del nombre del archivo" },
      [{ n: "tipo", rotulo: "Tipo", tipo: "select", opciones: TIPOS_MATERIAL, valor: "" },
        { n: "corte", rotulo: "Corte (opcional)", marcador: "Corte 1" }],
    ],
    guardar: "Subir",
    al: async (v) => hecho(await subirArchivo("/materiales/subir", v.archivo,
      { nombre: v.archivo.name, titulo: v.titulo, materia: codigo, tipo: v.tipo, corte: v.corte })),
  });
}

export function formEnlace(codigo) {
  return formulario({
    titulo: "Agregar un enlace",
    sub: "Un material que vive en internet: un video, un libro en línea, una carpeta compartida.",
    campos: [
      { n: "titulo", rotulo: "Título", requerido: true },
      { n: "url", rotulo: "Dirección", requerido: true, marcador: "https://…" },
      [{ n: "tipo", rotulo: "Tipo", tipo: "select", opciones: TIPOS_ENLACE, valor: "enlace" },
        { n: "corte", rotulo: "Corte (opcional)" }],
    ],
    guardar: "Agregar",
    al: async (v) => hecho(await enviar("/materiales/enlace", { ...v, materia: codigo })),
  });
}

export async function eliminarMaterial(m) {
  if (!(await confirmar(`¿Eliminar "${m.titulo}"?`, m.url_externa ? "Se quita el enlace." : "Se borra el archivo subido.", "Eliminar", true))) return;
  hecho(await api(`/materiales/${m.id}`, { metodo: "DELETE" }));
}
