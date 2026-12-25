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
  h, ico, api, agente, propio, rutaActual, vaciar, cargando, vacio, boton, cargarCursos, estado,
  tablero, avisar,
} from "./nucleo.js";
import * as hoy from "./hoy.js";
import * as calendario from "./calendario.js";
import * as cursos from "./cursos.js";
import * as estudio from "./estudio.js";
import * as guiada from "./guiada.js";
import * as practica from "./practica.js";
import * as mapa from "./mapa.js";
import * as cierre from "./cierre.js";
import * as revision from "./revision.js";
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
  guiada: guiada.ver,
  palacio: estudio.palacio,
  quiz: practica.quiz,
  mapa: mapa.ver,
  cierre: cierre.ver,
  revision: revision.ver,
  bandeja: bandeja.ver,
  semestre: semestre.ver,
  sistema: sistema.ver,
  mas,
};
const SECCIONES = [
  ["hoy", "Hoy", "hoy"], ["mapa", "Mapa", "mapa"], ["estudio", "Estudio", "estudio"], ["calendario", "Calendario", "calendario"],
  ["cursos", "Cursos", "cursos"], ["bandeja", "Bandeja", "bandeja"], ["semestre", "Semestre", "semestre"],
  ["sistema", "Sistema", "sistema"],
];
const EN_BARRA = 4;              // en el celular, las demas secciones van en "Mas"
const DE_SECCION = { clase: "cursos", buscar: "cursos", palacio: "estudio", quiz: "estudio", guiada: "estudio", cierre: "hoy", revision: "hoy" };

let actual = { salir: null, fijo: false };
let turno = 0;
let pintadoEn = 0;
let rutaAnterior = null;

// ---------- transiciones entre pantallas ----------
// Con la API de View Transitions del navegador: la pantalla vieja y la
// nueva se animan entre si (estilos en estilos.css, "transiciones").
// Sin esa API, o si el sistema pide menos movimiento, se cambia directo.
const ORDEN_PESTANAS = ["clases", "pendientes", "temas", "prerrequisitos", "materiales", "evaluaciones", "palacios"];
const quieto = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

function tipoDeCambio(r, antes) {
  if (!antes) return "seccion";
  const [a0, a1, a2] = antes.partes, [b0, b1, b2] = r.partes;
  if (a0 === "cursos" && b0 === "cursos" && a1 && a1 === b1 && a2 !== b2) {   // otra pestana del mismo curso
    const i = ORDEN_PESTANAS.indexOf(a2 || "clases"), j = ORDEN_PESTANAS.indexOf(b2 || "clases");
    return j >= i ? "pestana-derecha" : "pestana-izquierda";
  }
  return "seccion";
}

function cambiar(main, nuevo, tipo) {
  const aplicar = () => { main.classList.remove("esperando"); vaciar(main, nuevo); };
  if (quieto() || !document.startViewTransition) {
    aplicar();
    if (!quieto() && tipo !== "suave") nuevo.classList.add("entra");
    return Promise.resolve();
  }
  if (tipo !== "suave") nuevo.classList.add("aparece");
  document.documentElement.dataset.transicion = tipo;
  const t = document.startViewTransition(aplicar);
  // Si el navegador cancela la animacion (pestana oculta, otra navegacion
  // encima), el cambio de pantalla igual se hace: no es un error.
  t.ready.catch(() => {});
  t.finished.catch(() => {}).finally(() => { delete document.documentElement.dataset.transicion; });
  return t.updateCallbackDone.catch(aplicar);
}

async function pintar(repintado = false) {
  const r = rutaActual();
  const nombre = VISTAS[r.partes[0]] ? r.partes[0] : "hoy";
  const mio = ++turno;
  const main = document.getElementById("vista");
  const y = window.scrollY;
  let espera = null;

  if (!repintado) {
    try { actual.salir?.(); } catch { /* una pantalla rota no bloquea la siguiente */ }
    actual = { salir: null, fijo: false };
    // La pantalla vieja se atenua mientras llega la nueva; el aviso de
    // "Cargando" solo aparece si la espera se nota.
    main.classList.add("esperando");
    espera = setTimeout(() => {
      if (mio !== turno) return;
      main.classList.remove("esperando");
      vaciar(main, cargando());
    }, 450);
    marcarMenu(DE_SECCION[nombre] || nombre);
  }

  const lienzo = h("div");
  let devuelto;
  try {
    devuelto = (await VISTAS[nombre](lienzo, r)) || {};
  } catch (e) {
    clearTimeout(espera);
    if (mio !== turno) return;
    main.classList.remove("esperando");
    vaciar(main, vacio("No pude cargar esta pantalla", e.message, boton("Reintentar", () => pintar(), "primario", "recargar")));
    return;
  }
  clearTimeout(espera);
  if (mio !== turno) {            // el usuario ya se fue a otra pantalla
    try { devuelto.salir?.(); } catch { /* nada */ }
    return;
  }
  if (repintado) try { actual.salir?.(); } catch { /* nada */ }
  actual = devuelto;
  const tipo = repintado ? "suave" : tipoDeCambio(r, rutaAnterior);
  rutaAnterior = r;
  await cambiar(main, lienzo, tipo);
  window.scrollTo(0, repintado ? y : 0);
  devuelto.montado?.();
  pintadoEn = Date.now();
}

function marcarMenu(seccion) {
  const enMas = !SECCIONES.slice(0, EN_BARRA).some(([id]) => id === seccion);
  for (const a of document.querySelectorAll("[data-sec]")) {
    a.classList.toggle("activo", a.dataset.sec === seccion || (a.dataset.sec === "mas" && enMas));
  }
}

async function contadores() {
  try {
    const [t, mundos] = await Promise.all([tablero(), api("/mapa").catch(() => [])]);
    const poner = (sec, n) => {
      for (const c of document.querySelectorAll(`[data-sec="${sec}"] .cuenta`)) {
        c.textContent = n;
        c.classList.toggle("oculto", !n);
      }
    };
    poner("estudio", t.repaso?.pendientes || 0);
    poner("bandeja", t.propuestas || 0);
    poner("mas", t.propuestas || 0);
    poner("mapa", mundos.filter((m) => m.activo).reduce((n, m) => n + m.creias + m.grietas + m.por_ganar, 0));
  } catch { /* los contadores no son criticos */ }
}

function buscador() {
  const campo = h("input", { class: "campo", type: "search", placeholder: "Buscar en clases…",
    "aria-label": "Buscar en clases", style: { width: "100%" } });
  return h("form", { class: "buscador", style: { margin: "0 0 10px" }, onsubmit: (e) => {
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

// Solo en el celular: lo que no cabe en la barra de abajo.
async function mas(lienzo) {
  const t = await tablero().catch(() => ({}));
  const NOTAS = { cursos: "Clases, temas y materiales", bandeja: "Entregas y fechas por aceptar", semestre: "Materias y horario", sistema: "Modelos, preferencias y accesos" };
  const fila = (ruta, icono, texto, nota, cuenta) => h("a", { class: "item", href: `#/${ruta}` }, ico(icono),
    h("div", { class: "crece" }, h("div", { class: "titulo" }, texto), nota && h("div", { class: "meta" }, nota)),
    cuenta ? h("span", { class: "cuenta" }, cuenta) : null, ico("der"));
  lienzo.append(h("h1", { style: { marginBottom: "12px" } }, "Más"), buscador(),
    h("div", { class: "tarjeta" }, h("div", { class: "lista menu-mas" },
      SECCIONES.slice(EN_BARRA).map(([id, texto, icono]) => fila(id, icono, texto, NOTAS[id], id === "bandeja" && t.propuestas)),
      fila("cierre", "ok", "Cerrar el día", "Qué hiciste y qué aprendiste"),
      fila("revision", "recargar", "Revisar la semana", "Qué funcionó y qué cambiar"))),
    h("div", { style: { marginTop: "16px" } }, boton("Salir", salirDelPanel, "fantasma", "salir")));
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

  const deBarra = ([id, texto, icono]) =>
    h("a", { href: `#/${id}`, "data-sec": id }, ico(icono), texto, h("span", { class: "cuenta oculto" }));
  vaciar(document.getElementById("barra-movil"),
    SECCIONES.slice(0, EN_BARRA).map(deBarra),
    h("a", { href: "#", onclick: (e) => { e.preventDefault(); alternarChat(); } }, ico("chat"), "Agente"),
    deBarra(["mas", "Más", "menu"]));
}

async function arrancar() {
  try {
    await cargarCursos();
  } catch (e) {
    vaciar(document.getElementById("vista"),
      vacio("El panel no pudo leer la base", e.message, boton("Reintentar", () => location.reload(), "primario", "recargar")));
    return;
  }
  // Al cargar o recargar la pagina: el menu entra de lado y el contenido
  // sube escalonado (clase "arranque", estilos.css).
  if (!quieto()) {
    document.documentElement.classList.add("arranque");
    setTimeout(() => document.documentElement.classList.remove("arranque"), 1400);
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
      document.querySelector("#lateral .buscador input")?.focus();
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
