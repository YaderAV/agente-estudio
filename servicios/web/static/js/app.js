// =============================================================
// Arranque del panel: menu, rutas y repintado.
//
// Cada pantalla es una funcion ver(lienzo, ruta) que pide sus datos a
// la API y arma el contenido. Puede devolver {salir, fijo, montado}:
//   salir()    se llama al irse (parar relojes, audio).
//   fijo       no repintar cuando cambia algo en la base (un repaso o
//              un audio a medias no se deben reiniciar).
//   montado()  se llama cuando el contenido ya esta en la pagina.
// =============================================================

import {
  h, ico, agente, propio, rutaActual, vaciar, cargando, vacio, boton, cargarCursos, estado,
  tablero, avisar,
} from "./nucleo.js";
import * as hoy from "./hoy.js";
import * as calendario from "./calendario.js";
import * as cursos from "./cursos.js";
import * as estudio from "./estudio.js";
import * as bandeja from "./bandeja.js";
import * as semestre from "./semestre.js";
import * as sistema from "./sistema.js";
import { montarChat, alternarChat } from "./chat.js";

const VISTAS = {
  hoy: hoy.ver,
  calendario: calendario.ver,
  cursos: (l, r) => (r.partes[1] ? cursos.curso(l, r) : cursos.lista(l, r)),
  clase: cursos.clase,
  buscar: cursos.buscar,
  estudio: (l, r) => (r.partes[1] === "repaso" ? estudio.repaso(l, r) : estudio.inicio(l, r)),
  palacio: estudio.palacio,
  bandeja: bandeja.ver,
  semestre: semestre.ver,
  sistema: sistema.ver,
};
const SECCIONES = [
  ["hoy", "Hoy", "hoy"], ["calendario", "Calendario", "calendario"], ["cursos", "Cursos", "cursos"],
  ["estudio", "Estudio", "estudio"], ["bandeja", "Bandeja", "bandeja"], ["semestre", "Semestre", "semestre"],
  ["sistema", "Sistema", "sistema"],
];
const DE_SECCION = { clase: "cursos", buscar: "cursos", palacio: "estudio" };

let actual = { salir: null, fijo: false };
let turno = 0;
let pintadoEn = 0;

async function pintar(repintado = false) {
  const r = rutaActual();
  const nombre = VISTAS[r.partes[0]] ? r.partes[0] : "hoy";
  const mio = ++turno;
  const main = document.getElementById("vista");
  const y = window.scrollY;

  if (!repintado) {
    try { actual.salir?.(); } catch { /* una pantalla rota no bloquea la siguiente */ }
    actual = { salir: null, fijo: false };
    vaciar(main, cargando());
    window.scrollTo(0, 0);
    marcarMenu(DE_SECCION[nombre] || nombre);
  }

  const lienzo = h("div");
  let devuelto;
  try {
    devuelto = (await VISTAS[nombre](lienzo, r)) || {};
  } catch (e) {
    if (mio !== turno) return;
    vaciar(main, vacio("No pude cargar esta pantalla", e.message, boton("Reintentar", () => pintar(), "primario", "recargar")));
    return;
  }
  if (mio !== turno) {            // el usuario ya se fue a otra pantalla
    try { devuelto.salir?.(); } catch { /* nada */ }
    return;
  }
  if (repintado) try { actual.salir?.(); } catch { /* nada */ }
  actual = devuelto;
  vaciar(main, lienzo);
  if (repintado) window.scrollTo(0, y);
  devuelto.montado?.();
  pintadoEn = Date.now();
}

function marcarMenu(seccion) {
  for (const a of document.querySelectorAll("[data-sec]")) a.classList.toggle("activo", a.dataset.sec === seccion);
}

async function contadores() {
  try {
    const t = await tablero();
    const poner = (sec, n) => {
      for (const c of document.querySelectorAll(`[data-sec="${sec}"] .cuenta`)) {
        c.textContent = n;
        c.classList.toggle("oculto", !n);
      }
    };
    poner("estudio", t.repaso?.pendientes || 0);
    poner("bandeja", t.propuestas || 0);
  } catch { /* los contadores no son criticos */ }
}

function buscador() {
  const campo = h("input", { class: "campo", type: "search", placeholder: "Buscar en clases…",
    "aria-label": "Buscar en clases", style: { width: "100%" } });
  return h("form", { id: "buscador", style: { margin: "0 0 10px" }, onsubmit: (e) => {
    e.preventDefault();
    if (campo.value.trim()) location.hash = "#/buscar?q=" + encodeURIComponent(campo.value.trim());
  } }, ico("buscar"), campo);
}

async function salirDelPanel() {
  try {
    await propio("/auth/logout", { metodo: "POST", cuerpo: {} });
  } catch { /* igual se sale */ }
  location.href = "/login";
}

function armarMenu() {
  const enlace = ([id, texto, icono]) =>
    h("a", { class: "nav", href: `#/${id}`, "data-sec": id }, ico(icono), texto, h("span", { class: "cuenta oculto" }));
  vaciar(document.getElementById("lateral"),
    h("div", { class: "marca" }, h("img", { src: "/publico/icono.svg", alt: "" }), "Secretario"),
    buscador(),
    SECCIONES.map(enlace),
    h("div", { class: "cursos-mini" }, h("div", { class: "titulo" }, "Cursos"),
      estado.cursos.map((c) => h("a", { class: "curso-mini", href: `#/cursos/${c.codigo}`, title: c.materia },
        h("span", { class: "punto", color: c.color }), h("span", { class: "corta" }, c.materia)))),
    h("div", { class: "pie" },
      boton("Hablar con el agente", alternarChat, "primario", "chat"),
      boton("Salir", salirDelPanel, "fantasma", "salir")));

  vaciar(document.getElementById("barra-movil"),
    SECCIONES.slice(0, 4).map(([id, texto, icono]) =>
      h("a", { href: `#/${id}`, "data-sec": id }, ico(icono), texto)),
    h("a", { href: "#", onclick: (e) => { e.preventDefault(); alternarChat(); } }, ico("chat"), "Agente"));
}

async function arrancar() {
  try {
    await cargarCursos();
  } catch (e) {
    vaciar(document.getElementById("vista"),
      vacio("El panel no pudo leer la base", e.message, boton("Reintentar", () => location.reload(), "primario", "recargar")));
    return;
  }
  armarMenu();
  montarChat(document.getElementById("chat"));
  // Sin materias todavia (recien instalado), se empieza por cargarlas.
  if (!location.hash) history.replaceState(null, "", estado.cursos.length ? "#/hoy" : "#/semestre");
  window.addEventListener("hashchange", () => pintar());
  window.addEventListener("panel:recargar", () => pintar());
  // Se crearon, editaron o borraron materias: el menu lateral las lista.
  window.addEventListener("panel:cursos", () => {
    armarMenu();
    marcarMenu(DE_SECCION[rutaActual().partes[0]] || rutaActual().partes[0] || "hoy");
  });
  window.addEventListener("panel:cambio", () => {
    contadores();
    if (!actual.fijo) pintar(true);
  });
  // Al volver a la pestana despues de un rato, lo que se ve ya es viejo.
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden && !actual.fijo && Date.now() - pintadoEn > 10 * 60e3) pintar(true);
  });
  document.addEventListener("keydown", (e) => {
    const escribiendo = /^(input|textarea|select)$/i.test(e.target.tagName) || document.querySelector("dialog[open]");
    if (e.key === "/" && !escribiendo) {
      e.preventDefault();
      document.querySelector("#buscador input")?.focus();
    }
  });
  await pintar();
  contadores();
  // Si alguna ruta empieza por el modelo local, que se vaya cargando.
  agente("/calentar", { metodo: "POST", cuerpo: {} }).catch(() => {});
}

window.addEventListener("unhandledrejection", (e) => {
  if (e.reason?.message) avisar(e.reason.message, true);
});

arrancar();
