// =============================================================
// Calendario: clases, eventos, entregas y sesiones de estudio en una
// sola rejilla. Los datos son la funcion calendario(desde, hasta) de
// la base, que une el horario, eventos, tareas y sesiones_estudio.
// =============================================================

import {
  h, api, boton, botonAccion, hoy, hora, fechaISO, sumarDias, lunesDe, DIAS3, numeroDia,
  mesDe, minutosDelDia, diaSemana, guardado, p2, ico,
} from "./nucleo.js";
import { abrirDelCalendario, nuevoEvento, nuevaTarea, planear } from "./acciones.js";

const ALTO = 46;                       // pixeles por hora
const VISTAS = { semana: "Semana", dias: "3 días", mes: "Mes" };

// Reparte en columnas los bloques que se cruzan en un mismo dia.
function acomodar(bloques) {
  const evs = bloques.map((f) => {
    const ini = minutosDelDia(f.inicio);
    const otroDia = fechaISO(f.fin) > fechaISO(f.inicio);
    return { f, ini, fin: otroDia ? 1440 : Math.max(minutosDelDia(f.fin), ini + 25) };
  }).sort((a, b) => a.ini - b.ini || b.fin - a.fin);
  const out = [];
  let grupo = [], finGrupo = -1;
  const cerrar = () => {
    const cols = Math.max(...grupo.map((e) => e.col)) + 1;
    for (const e of grupo) e.cols = cols;
    out.push(...grupo);
    grupo = [];
    finGrupo = -1;
  };
  for (const e of evs) {
    if (grupo.length && e.ini >= finGrupo) cerrar();
    const ocupadas = new Set(grupo.filter((g) => g.fin > e.ini).map((g) => g.col));
    e.col = 0;
    while (ocupadas.has(e.col)) e.col++;
    grupo.push(e);
    finGrupo = Math.max(finGrupo, e.fin);
  }
  if (grupo.length) cerrar();
  return out;
}

const tituloDe = (f) => `${f.titulo}\n${hora(f.inicio)}–${hora(f.fin)}${f.detalle ? "\n" + f.detalle : ""}`;

function bloque(e, h0) {
  const f = e.f;
  return h("button", {
    class: `cal-ev ${f.tipo} ${f.estado || ""}`, type: "button", color: f.color, title: tituloDe(f),
    style: {
      top: ((e.ini - h0 * 60) / 60) * ALTO + 1 + "px",
      height: Math.max(((e.fin - e.ini) / 60) * ALTO - 2, 20) + "px",
      left: `calc(${(e.col / e.cols) * 100}% + 2px)`, width: `calc(${100 / e.cols}% - 4px)`, right: "auto",
      ...(f.estado === "omitida" ? { opacity: ".45", textDecoration: "line-through" } : {}),
    },
    onclick: () => abrirDelCalendario(f),
  }, h("b", f.titulo), `${hora(f.inicio)}–${hora(f.fin)}`, f.tipo === "clase" && f.detalle ? ` · ${f.detalle}` : "");
}

const entrega = (f) => h("button", {
  class: "cal-entrega" + (f.estado === "hecha" ? " hecha" : ""), type: "button", color: f.color,
  title: `${f.titulo} · ${hora(f.inicio)}`, onclick: (e) => { e.stopPropagation(); abrirDelCalendario(f); },
}, `${hora(f.inicio)} ${f.titulo}`);

function rejillaDias(filas, desde, n) {
  const dias = Array.from({ length: n }, (_, i) => sumarDias(desde, i));
  const porDia = Object.fromEntries(dias.map((d) => [d, { bloques: [], entregas: [] }]));
  let h0 = 7, h1 = 21;
  for (const f of filas) {
    const d = porDia[fechaISO(f.inicio)];
    if (!d) continue;
    if (f.tipo === "entrega") d.entregas.push(f);
    else {
      d.bloques.push(f);
      h0 = Math.min(h0, Math.floor(minutosDelDia(f.inicio) / 60));
      h1 = Math.max(h1, fechaISO(f.fin) > fechaISO(f.inicio) ? 24 : Math.ceil(minutosDelDia(f.fin) / 60));
    }
  }
  const hoyISO = hoy();
  const alto = (h1 - h0) * ALTO;

  const cabecera = h("div", { class: "cal-dias" }, h("div"),
    dias.map((d) => h("div", { class: d === hoyISO ? "hoy" : "" }, DIAS3[diaSemana(d)], h("b", numeroDia(d)))));
  const filaEntregas = h("div", { class: "cal-todo-dia" },
    h("div", { class: "pequeno tenue", style: { fontSize: "10px", textAlign: "right", paddingTop: "8px" } }, "entregas"),
    dias.map((d) => h("div", porDia[d].entregas.map(entrega))));
  const horas = h("div", { class: "cal-horas" },
    Array.from({ length: h1 - h0 }, (_, i) => h("div", `${p2(h0 + i)}:00`)));
  const columnas = dias.map((d) => {
    const col = h("div", { class: "cal-col" + (d === hoyISO ? " hoy" : ""), style: { height: alto + "px" } },
      acomodar(porDia[d].bloques).map((e) => bloque(e, h0)));
    if (d === hoyISO) {
      const m = minutosDelDia();
      if (m >= h0 * 60 && m <= h1 * 60) col.append(h("div", { class: "cal-ahora", style: { top: ((m - h0 * 60) / 60) * ALTO + "px" } }));
    }
    // Clic en un espacio vacio: evento nuevo a esa hora.
    col.addEventListener("click", (e) => {
      if (e.target !== col) return;
      const min = Math.floor(((e.offsetY / ALTO) * 60 + h0 * 60) / 30) * 30;
      nuevoEvento({ fecha: d, inicio: `${p2(Math.floor(min / 60))}:${p2(min % 60)}` });
    });
    return col;
  });
  return h("div", { class: "cal", style: { "--n": n, "--alto-hora": ALTO + "px" } },
    h("div", { class: "cal-desliza" }, cabecera, filaEntregas, h("div", { class: "cal-cuerpo" }, horas, columnas)));
}

function rejillaMes(filas, primero, desde) {
  const porDia = {};
  for (const f of filas) (porDia[fechaISO(f.inicio)] ||= []).push(f);
  const hoyISO = hoy();
  const mes = primero.slice(0, 7);
  const celdas = Array.from({ length: 42 }, (_, i) => {
    const d = sumarDias(desde, i);
    const del = porDia[d] || [];
    const entregas = del.filter((f) => f.tipo === "entrega");
    const eventos = del.filter((f) => f.tipo === "evento");
    const estudio = del.filter((f) => f.tipo === "estudio" && f.estado !== "omitida");
    const clases = del.filter((f) => f.tipo === "clase").length;
    return h("div", { class: (d.slice(0, 7) !== mes ? "fuera " : "") + (d === hoyISO ? "hoy" : ""),
      onclick: () => { location.hash = `#/calendario/dias/${d}`; } },
    h("div", { class: "n" }, numeroDia(d)),
    entregas.slice(0, 3).map(entrega),
    entregas.length > 3 ? h("div", { class: "mas" }, `+${entregas.length - 3} entregas`) : null,
    eventos.slice(0, 2).map((f) => h("div", { class: "mas", style: { color: "var(--acento)" }, title: tituloDe(f) }, `${hora(f.inicio)} ${f.titulo}`)),
    (clases || estudio.length) ? h("div", { class: "mas" },
      [clases ? `${clases} clase${clases > 1 ? "s" : ""}` : null, estudio.length ? `${estudio.length} estudio` : null].filter(Boolean).join(" · ")) : null);
  });
  return h("div", { class: "cal" }, h("div", { class: "cal-mes" },
    ["lun", "mar", "mié", "jue", "vie", "sáb", "dom"].map((d) => h("div", { class: "cab" }, d)), celdas));
}

export async function ver(lienzo, r) {
  const angosta = window.matchMedia("(max-width: 820px)").matches;
  const vista = VISTAS[r.partes[1]] ? r.partes[1] : guardado.leer("calendario", angosta ? "dias" : "semana");
  const ancla = /^\d{4}-\d\d-\d\d$/.test(r.partes[2] || "") ? r.partes[2] : hoy();
  guardado.poner("calendario", vista);

  let desde, n, titulo, antes, despues, contenido;
  if (vista === "mes") {
    const primero = ancla.slice(0, 8) + "01";
    desde = lunesDe(primero);
    n = 42;
    titulo = `${mesDe(primero).charAt(0).toUpperCase() + mesDe(primero).slice(1)} de ${primero.slice(0, 4)}`;
    antes = sumarDias(primero, -1).slice(0, 8) + "01";
    despues = sumarDias(primero, 32).slice(0, 8) + "01";
    contenido = (filas) => rejillaMes(filas, primero, desde);
  } else {
    n = vista === "semana" ? 7 : 3;
    desde = vista === "semana" ? lunesDe(ancla) : ancla;
    const hasta = sumarDias(desde, n - 1);
    titulo = desde.slice(0, 7) === hasta.slice(0, 7)
      ? `${numeroDia(desde)} – ${numeroDia(hasta)} de ${mesDe(hasta)}`
      : `${numeroDia(desde)} de ${mesDe(desde)} – ${numeroDia(hasta)} de ${mesDe(hasta)}`;
    antes = sumarDias(desde, -n);
    despues = sumarDias(desde, n);
    contenido = (filas) => rejillaDias(filas, desde, n);
  }
  const filas = await api("/calendario", { params: { desde, hasta: sumarDias(desde, n - 1) } });
  const a = (fecha) => `#/calendario/${vista}/${fecha}`;
  const propuestas = filas.filter((f) => f.estado === "propuesta").length;

  lienzo.append(
    h("div", { class: "cabecera" },
      h("div", h("h1", titulo), h("div", { class: "sub" },
        propuestas ? `${propuestas} sesiones de estudio propuestas, sin confirmar` : "Clases, eventos, entregas y estudio")),
      h("div", { class: "acciones" },
        h("a", { class: "boton chico", href: a(antes), "aria-label": "Anterior" }, ico("izq")),
        h("a", { class: "boton chico", href: a(hoy()) }, "Hoy"),
        h("a", { class: "boton chico", href: a(despues), "aria-label": "Siguiente" }, ico("der")),
        h("span", { class: "segmento", role: "group", "aria-label": "Cuánto se ve" }, Object.entries(VISTAS).map(([k, t]) =>
          h("a", { class: "boton chico fantasma" + (k === vista ? " activo" : ""), href: `#/calendario/${k}/${ancla}`, "aria-current": k === vista ? "true" : null }, t))),
        botonAccion("Planear", () => planear(ancla < hoy() ? hoy() : (vista === "semana" && desde > hoy() ? desde : hoy())), "", "rayo"),
        boton("Evento", () => nuevoEvento({ fecha: ancla }), "", "mas"),
        boton("Entrega", () => nuevaTarea({ fecha: ancla }), "primario", "mas"))),
    contenido(filas),
    h("div", { class: "leyenda" },
      h("span", h("i", { class: "punto" }), "Clase (color de la materia)"),
      h("span", h("i", { class: "punto", style: { opacity: ".45" } }), "Estudio agendado"),
      h("span", h("i", { class: "punto", style: { background: "none", border: "1.5px dashed var(--suave)" } }), "Estudio propuesto"),
      h("span", h("i", { class: "punto", color: "var(--azul)" }), "Evento"),
      vista !== "mes" ? h("span", "Toca un espacio vacío para crear un evento") : null));
}
