// =============================================================
// Temas de un curso, segun el programa de la materia: que puntos se han
// visto en clase, cuales faltan y como va cada unidad. Los temas salen de
// las clases; el programa, del PDF de la carpeta o escrito a mano
// (db/init/21_programa.sql).
// =============================================================

import {
  h, api, enviar, boton, botonAccion, chipMateria, vacio, seccion, diaCorto, sumarDias, archivoDe,
  dialogo, formulario, confirmar, estado,
} from "./nucleo.js";
import { botonQuiz, estudiarAhora, nuevaTarea, hecho } from "./acciones.js";

// El dominio llega de la base ya en porcentaje (0 a 100; v_dominio_temas, v_cursos).
export const pctDominio = (x) => (x == null ? "—" : Math.round(x) + "%");

export function barraDominio(x, ancho = "100%") {
  return h("div", { class: "barra", style: { width: ancho }, title: x == null ? "Sin tarjetas todavía" : `Dominio estimado: ${pctDominio(x)}` },
    h("i", { style: { width: Math.min(100, Number(x) || 0) + "%" } }));
}

// Que unidades dejo abiertas o cerradas: cada cambio repinta la pantalla.
const abiertas = new Map();

export async function pestanaTemas(c) {
  const [{ programa: p, archivo }, puentes] = await Promise.all([api(`/cursos/${c.codigo}/programa`), api("/puentes")]);
  return [p ? conPrograma(c, p) : await sinPrograma(c, archivo), conOtras(c, puentes)];
}

// ---------- con programa ----------

function conPrograma(c, p) {
  // Abierta, la unidad de la ultima clase: por ahi va el curso.
  const actual = p.unidades.reduce((a, u) => (u.ultima_clase && u.ultima_clase >= (a?.ultima_clase || "") ? u : a), null);
  return [
    h("div", { class: "tarjeta" },
      h("div", { class: "fila entre envuelve", style: { marginBottom: "10px" } },
        h("div", h("b", `${p.vistos} de ${p.puntos}`), " puntos del programa vistos en clase"),
        h("div", { class: "fila" },
          p.archivo && h("a", { class: "boton chico fantasma", href: archivoDe(p.archivo.id), target: "_blank", rel: "noopener" }, "Ver el archivo"),
          boton("Corregir", () => editarPrograma(c, p), "chico fantasma", "editar"))),
      h("div", { class: "barra", color: c.color }, h("i", { style: { width: `${p.puntos ? (100 * p.vistos) / p.puntos : 0}%` } })),
      h("p", { class: "pequeno suave", style: { margin: "10px 0 0" } },
        "El dominio de una unidad es el promedio de sus temas; los que no tienen tarjetas cuentan como cero.",
        p.por_ubicar ? ` ${p.por_ubicar === 1 ? "Un tema nuevo se ubica solo" : `${p.por_ubicar} temas nuevos se ubican solos`} en la próxima carga.` : "")),
    p.unidades.map((u) => bloque(u.id, u === actual,
      [h("span", { class: "crece" }, `${u.unidad}. ${u.nombre}`),
        h("span", { class: "pequeno suave" }, `${u.vistos} de ${u.total}`),
        u.temas.length ? h("span", { class: "fila pequeno suave" }, barraDominio(u.dominio, "70px"), pctDominio(u.dominio)) : null],
      h("ul", { class: "puntos" }, (u.puntos.length ? u.puntos : [{ ...u, visto: u.vistos > 0, marcado: u.marcada, temas: [] }]).map(punto)),
      u.temas.length ? [tablaTemas(u.temas, p),
        h("div", { style: { marginTop: "10px" } }, botonQuiz({ punto: u.id }, "Quiz de la unidad", "chico"))] : null)),
    p.fuera.length ? bloque(`fuera:${c.codigo}`, false,
      [h("span", { class: "crece" }, "Fuera del programa"), h("span", { class: "pequeno suave" }, p.fuera.length === 1 ? "1 tema" : `${p.fuera.length} temas`)],
      tablaTemas(p.fuera, p)) : null,
  ];
}

export function bloque(clave, abierto, titulo, ...contenido) {
  return h("details", { class: "tarjeta unidad", open: abiertas.get(clave) ?? abierto,
    ontoggle: (e) => abiertas.set(clave, e.target.open) }, h("summary", titulo), contenido);
}

function punto(x) {
  const temas = x.temas.filter((t) => t.toLowerCase() !== x.nombre.toLowerCase());
  const marcar = (visto, texto) => botonAccion(texto, async () => hecho(await enviar(`/programa/puntos/${x.id}`, { visto }, "PUT")), "chico fantasma");
  return h("li", { class: x.visto ? "visto" : "" },
    h("span", { class: "marca", title: x.visto ? "Visto en clase" : "Sin ver" }, x.visto ? "✓" : "○"),
    h("span", { class: "crece" }, x.nombre,
      temas.length ? h("span", { class: "pequeno tenue" }, " · ", temas.slice(0, 3).join(", "), temas.length > 3 ? ` y ${temas.length - 3} más` : "")
        : x.marcado ? h("span", { class: "pequeno tenue" }, " · lo marcaste tú") : null),
    x.marcado ? marcar(false, "Quitar") : x.visto ? null : marcar(true, "Ya lo vimos"));
}

function tablaTemas(temas, p = null) {
  return h("div", { class: "tabla-desliza" }, h("table", { class: "datos" },
    h("thead", h("tr", h("th", "Tema"), h("th", { class: "num" }, "Clases"), h("th", "Visto"), h("th", { class: "num" }, "Tarjetas"),
      h("th", { style: { width: "130px" } }, "Dominio"), h("th"))),
    h("tbody", temas.map((t) => h("tr",
      h("td", h("div", { style: { fontWeight: 600 } }, t.tema), t.descripcion && h("div", { class: "pequeno suave" }, t.descripcion)),
      h("td", { class: "num" }, t.clases),
      h("td", { class: "pequeno suave", style: { whiteSpace: "nowrap" } }, t.ultima_clase ? diaCorto(t.ultima_clase) : "—"),
      h("td", { class: "num" }, t.tarjetas ? `${t.vistas}/${t.tarjetas}` : "—"),
      h("td", t.tarjetas ? [barraDominio(t.dominio), h("div", { class: "pequeno tenue" }, pctDominio(t.dominio))] : h("span", { class: "tenue pequeno" }, "sin tarjetas")),
      h("td", { style: { whiteSpace: "nowrap" } }, botonQuiz({ tema: t.id }, "Quiz", "chico fantasma"),
        botonAccion("Estudiar", () => estudiarAhora({ tema_id: t.id }), "chico fantasma", "play"),
        p && boton("Puntos", () => elegirPuntos(t, p), "chico fantasma", "editar")))))));
}

function elegirPuntos(t, p) {
  const casillas = new Map();
  const casilla = (x, titulo) => {
    const e = h("input", { type: "checkbox", checked: t.puntos.includes(x.id) });
    casillas.set(x.id, e);
    return h("label", { class: titulo ? "titulo" : "" }, e, x.nombre);
  };
  setTimeout(() => [...casillas.values()].find((e) => e.checked)?.scrollIntoView({ block: "center" }), 30);
  return dialogo({
    titulo: t.tema, sub: "¿Qué puntos del programa cubre? Si no marcas ninguno, queda fuera del programa.",
    cuerpo: h("div", { class: "elegir-puntos" }, p.unidades.map((u) => [casilla(u, true), u.puntos.map((x) => casilla(x))])),
    acciones: [{ texto: "Cancelar" }, {
      texto: "Guardar", clase: "primario",
      al: async () => hecho(await enviar(`/temas/${t.id}/puntos`, { puntos: [...casillas].filter(([, e]) => e.checked).map(([id]) => id) }, "PUT")),
    }],
  });
}

// ---------- sin programa ----------

async function sinPrograma(c, archivo) {
  const temas = await api(`/cursos/${c.codigo}/temas`);
  return [
    h("div", { class: "tarjeta" },
      h("b", "Esta materia no tiene programa"),
      h("p", { class: "suave", style: { margin: "6px 0 12px" } }, archivo
        ? `“${archivo}” parece serlo: se lee solo en la próxima carga automática.`
        : "Con él se ve cuánto va del curso, qué falta y qué unidad está floja. Pon el PDF en la carpeta de la materia y se lee solo, o escríbelo."),
      boton("Escribir el programa", () => editarPrograma(c), "", "editar")),
    temas.length ? [
      h("p", { class: "suave", style: { marginTop: "18px" } }, "El dominio de un tema es qué tan probable es que hoy recuerdes sus tarjetas (repaso espaciado). Sube al repasar y baja con los días."),
      tablaTemas(temas.map((t) => ({ ...t, id: t.tema_id })))]
      : vacio("Sin temas", "Los temas salen de las clases que cargues."),
  ];
}

// ---------- escribirlo o corregirlo ----------

const aTexto = (p) => p.unidades.map((u) => [u.horas ? `${u.nombre} (${u.horas} h)` : u.nombre,
  ...u.puntos.map((x) => `- ${x.nombre}`)].join("\n")).join("\n\n");

// Una linea es una unidad; con guion delante, o numerada 1.1, un punto.
export function deTexto(texto) {
  const unidades = [];
  for (const linea of texto.split("\n").map((x) => x.trim()).filter(Boolean)) {
    const suyo = linea.match(/^(?:[-•*·–]|\d+(?:\.\d+)+\.?)\s*(.+)$/)?.[1];
    if (suyo && unidades.length) {
      unidades.at(-1).puntos.push(suyo);
      continue;
    }
    const [, nombre, horas] = (suyo || linea.replace(/^\d+[.)]\s+/, "")).match(/^(.*?)(?:\s*\((\d+(?:[.,]\d+)?)\s*h(?:oras)?\.?\))?$/);
    unidades.push({ nombre, horas: horas ? Number(horas.replace(",", ".")) : null, puntos: [] });
  }
  return unidades;
}

function editarPrograma(c, p = null) {
  const quitar = async () => {
    if (!await confirmar("¿Quitar el programa?", p.archivo
      ? "Los temas se quedan. Si el archivo sigue en la carpeta, la próxima carga lo vuelve a leer."
      : "Los temas se quedan, pero lo que escribiste se borra.", "Quitar", true)) return false;
    hecho(await api(`/cursos/${c.codigo}/programa`, { metodo: "DELETE" }));
  };
  return formulario({
    titulo: p ? "Corregir el programa" : "Escribir el programa",
    sub: "Una línea por unidad y, debajo, sus puntos con guion. También puedes pegarlo numerado (1., 1.1, 1.2).",
    campos: [{ n: "texto", rotulo: "Unidades y puntos", tipo: "area", filas: 16, requerido: true, valor: p ? aTexto(p) : null,
      marcador: "Introducción (6 h)\n- Conceptos básicos\n- Historia\n\nSegunda unidad\n- Primer punto" }],
    extra: p ? [{ texto: "Quitar", clase: "peligro", al: quitar }] : [],
    al: async (v) => {
      const r = await enviar(`/cursos/${c.codigo}/programa`, { unidades: deTexto(v.texto) }, "PUT");
      if (!r.ok) throw new Error(r.error);
      hecho(r);
    },
  });
}

// ---------- en Evaluaciones: las que anuncia y no estan ----------

export function segunPrograma(c, evaluaciones = []) {
  const faltan = evaluaciones.filter((e) => !e.registrada);
  if (!faltan.length) return null;
  const primera = Math.min(...c.horario.map((x) => x.dia_semana), 7);     // el primer dia de clase de la semana
  return seccion("Según el programa", null,
    h("p", { class: "suave pequeno" }, "El programa las anuncia y no están en tu lista. Con la fecha entran al plan de estudio; con la nota, a tus promedios."),
    h("div", { class: "tarjeta" }, h("div", { class: "lista" }, faltan.map((e) => h("div", { class: "item" },
      h("div", { class: "crece" }, h("div", { class: "titulo" }, e.nombre),
        h("div", { class: "meta" }, [`${e.peso}% de la nota`, e.semana && `semana ${e.semana} (desde el ${diaCorto(e.desde)})`,
          e.temas && `temas: ${e.temas}`].filter(Boolean).join(" · "))),
      boton("Agregar", () => nuevaTarea({
        materia: c.codigo, titulo: e.nombre, tipo: e.tipo, peso: e.peso, fecha: e.desde ? sumarDias(e.desde, primera - 1) : "",
        sub: e.semana ? `El programa solo dice la semana ${e.semana}: revisa el día.` : "El programa no dice la fecha.",
      }), "chico", "mas"))))));
}

// ---------- puentes ----------

function conOtras(c, puentes) {
  const mios = puentes.filter((p) => p.materia_a === c.codigo || p.materia_b === c.codigo);
  return mios.length ? seccion("Puentes con otras materias", null,
    h("p", { class: "suave pequeno" }, "Temas de materias distintas que tratan la misma idea: estudiar uno refuerza el otro."),
    h("div", { class: "lista" }, mios.map((p) => {
      const [aqui, alla, otra] = p.materia_a === c.codigo ? [p.tema_a, p.tema_b, p.materia_b] : [p.tema_b, p.tema_a, p.materia_a];
      return h("div", { class: "item" }, h("div", { class: "crece" },
        h("div", { class: "titulo" }, aqui, h("span", { class: "tenue" }, "  ↔  "), alla, " ", chipMateria(otra, estado.porCodigo[otra]?.color)),
        h("div", { class: "meta" }, p.explicacion)));
    }))) : null;
}
