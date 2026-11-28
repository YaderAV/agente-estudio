// =============================================================
// Semestre: el punto de partida. Crear el semestre, sus materias y el
// horario de cada una, a mano y sin archivos de configuracion. Las
// clases y los materiales se cargan despues, desde cada curso.
// =============================================================

import { h, ico, api, boton, botonAccion, vacio, seccion, diaCorto, estado, avisar } from "./nucleo.js";
import { formSemestre, activarSemestre, formMateria, formBloque } from "./carga.js";

const DIA = ["", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"];
const corto = (hhmmss) => (hhmmss || "").slice(0, 5);
const abrir = (p) => p.catch((e) => avisar(e.message, true));

function chipBloque(m, b) {
  return h("button", { class: "chip", type: "button", title: "Editar o quitar este bloque", style: { cursor: "pointer", border: 0 },
    onclick: () => abrir(formBloque(m, b)) },
  `${DIA[b.dia_semana].slice(0, 3)} ${corto(b.hora_inicio)}–${corto(b.hora_fin)}`,
  b.salon ? ` · ${b.salon}` : "", b.modalidad !== "presencial" ? ` · ${b.modalidad}` : "");
}

function tarjetaMateria(m, bloques) {
  const c = estado.porCodigo[m.codigo] || {};
  return h("div", { class: "tarjeta curso", color: m.color },
    h("div", { class: "fila entre", style: { alignItems: "flex-start" } },
      h("div", { class: "crece" }, h("div", { class: "nombre" }, m.nombre),
        h("div", { class: "pequeno tenue" }, [m.codigo, m.profesor, m.creditos ? `${m.creditos} créditos` : null].filter(Boolean).join(" · "))),
      h("div", { class: "fila", style: { gap: "4px" } },
        boton("Editar", () => abrir(formMateria(m)), "chico fantasma", "editar"),
        h("a", { class: "boton chico fantasma", href: `#/cursos/${m.codigo}`, title: "Ir al curso" }, ico("der")))),
    h("div", { class: "fila envuelve", style: { gap: "6px" } },
      bloques.length ? bloques.map((b) => chipBloque(m, b)) : h("span", { class: "pequeno tenue" }, "Sin horario fijo"),
      boton("Horario", () => abrir(formBloque(m)), "chico", "mas")),
    h("div", { class: "cifras" }, h("span", h("b", c.clases || 0), " clases"),
      h("span", h("b", c.materiales || 0), " materiales"), h("span", h("b", c.tareas_abiertas || 0), " entregas pendientes")));
}

function horarioSemanal(bloques, porId) {
  if (!bloques.length) return null;
  return seccion("Horario de la semana", null, h("div", { class: "tarjeta" }, h("div", { class: "tabla-desliza" },
    h("table", { class: "datos" },
      h("thead", h("tr", h("th", "Día"), h("th", "Hora"), h("th", "Materia"), h("th", "Salón"))),
      h("tbody", bloques.map((b, i) => h("tr",
        h("td", { style: { fontWeight: 600 } }, i && bloques[i - 1].dia_semana === b.dia_semana ? "" : DIA[b.dia_semana]),
        h("td", { class: "mono pequeno" }, `${corto(b.hora_inicio)}–${corto(b.hora_fin)}`),
        h("td", h("span", { class: "fila", style: { gap: "8px" } }, h("span", { class: "punto", color: porId[b.materia_id]?.color }), b.materia)),
        h("td", { class: "suave" }, [b.salon, b.modalidad !== "presencial" ? b.modalidad : null].filter(Boolean).join(" · ") || "—"))))))));
}

const pasos = () => seccion("Lo que sigue", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" },
  [["cursos", "Registra tus clases", "En cada curso → Clases → Registrar clase: el tema, un resumen, los temas vistos y, si la tienes, la transcripción o tus apuntes. Con texto, el agente puede buscar en ella."],
    ["subir", "Sube los materiales", "En cada curso → Materiales: diapositivas, talleres, parciales o enlaces."],
    ["calendario", "Anota entregas y parciales", "En Calendario o en cada curso → Evaluaciones. El planificador les reserva tiempo de estudio."]]
    .map(([icono, titulo, texto]) => h("div", { class: "item", style: { alignItems: "flex-start" } }, ico(icono),
      h("div", { class: "crece" }, h("div", { class: "titulo" }, titulo), h("div", { class: "meta" }, texto))))),
h("p", { class: "pequeno tenue", style: { marginTop: "10px" } },
  "¿Tienes todo en carpetas? También se puede cargar de una vez con un archivo YAML y la carpeta del semestre (ver GUIA.md).")));

export async function ver(lienzo) {
  const [semestres, activo, materias, bloques] = await Promise.all([
    api("/semestres"), api("/semestres/activo"), api("/materias"), api("/horario")]);
  const otros = semestres.filter((s) => !s.activo);

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", "Semestre"),
      h("div", { class: "sub" }, "Tus materias y tu horario. Lo que cargues aquí lo usan el calendario, el planificador y el agente.")),
    h("div", { class: "acciones" }, activo ? boton("Nuevo semestre", () => abrir(formSemestre()), "", "mas") : null)));

  if (!activo) {
    lienzo.append(h("div", { class: "tarjeta" }, vacio("Empieza por tu semestre",
      "Ponle un nombre y sus fechas. Después agregas las materias con su horario, y en cada curso registras las clases y subes los materiales.",
      boton("Crear semestre", () => abrir(formSemestre()), "primario", "mas"))));
  } else {
    const resumen = semestres.find((s) => s.id === activo.id) || {};
    lienzo.append(h("div", { class: "tarjeta fila envuelve" },
      h("div", { class: "crece" },
        h("div", { class: "pequeno suave" }, "Semestre activo"),
        h("div", { style: { fontSize: "19px", fontWeight: 650 } }, activo.nombre),
        h("div", { class: "pequeno tenue" }, [`${diaCorto(activo.fecha_inicio)} a ${diaCorto(activo.fecha_fin)}`, activo.periodo,
          `${resumen.materias ?? materias.length} materias`, `${resumen.clases_registradas ?? 0} clases registradas`].filter(Boolean).join(" · "))),
      boton("Editar", () => abrir(formSemestre(activo)), "chico", "editar")));

    const porMateria = (id) => bloques.filter((b) => b.materia_id === id);
    lienzo.append(seccion(`Materias · ${materias.length}`,
      boton("Nueva materia", () => abrir(formMateria()), "primario chico", "mas"),
      materias.length
        ? h("div", { class: "rejilla", style: { gridTemplateColumns: "repeat(auto-fill, minmax(320px, 1fr))" } },
          materias.map((m) => tarjetaMateria(m, porMateria(m.id))))
        : h("div", { class: "tarjeta" }, vacio("Aún no hay materias",
          "Agrega cada materia con un código corto (por ejemplo BDD1001) y luego su horario.",
          boton("Nueva materia", () => abrir(formMateria()), "primario", "mas")))));

    lienzo.append(horarioSemanal(bloques, Object.fromEntries(materias.map((m) => [m.id, m]))));
    if (materias.length) lienzo.append(pasos());
  }

  if (otros.length) {
    lienzo.append(seccion("Otros semestres", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" },
      otros.map((s) => h("div", { class: "item" },
        h("div", { class: "crece" }, h("div", { class: "titulo" }, s.nombre),
          h("div", { class: "meta" }, `${diaCorto(s.fecha_inicio)} a ${diaCorto(s.fecha_fin)} · ${s.materias} materias · ${s.clases_registradas} clases`)),
        botonAccion("Activar", () => activarSemestre(s.nombre), "chico")))))));
  }
}
