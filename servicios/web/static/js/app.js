// =============================================================
// Arranque del panel: menu, rutas y repintado.
//
// Las pantallas estan en vistas.js: el aula 3D (aula.js, en /aula) usa las
// mismas, con otro menu.
// =============================================================

import {
  h, ico, agente, rutaActual, vaciar, cargando, vacio, boton, cargarCursos, estado,
  tablero, avisar,
} from "./nucleo.js";
import { VISTAS, DE_SECCION, tipoDeCambio, cambiar, quieto, contadores, salirDelPanel } from "./vistas.js";
import { montarChat, alternarChat } from "./chat.js";

const PANTALLAS = { ...VISTAS, mas };
const SECCIONES = [
  ["hoy", "Hoy", "hoy"], ["mapa", "Mapa", "mapa"], ["estudio", "Estudio", "estudio"], ["calendario", "Calendario", "calendario"],
  ["cursos", "Cursos", "cursos"], ["bandeja", "Bandeja", "bandeja"], ["semestre", "Semestre", "semestre"],
  ["sistema", "Sistema", "sistema"],
];
const EN_BARRA = 4;              // en el celular, las demas secciones van en "Mas"

let actual = { salir: null, fijo: false };
let turno = 0;
let pintadoEn = 0;
let rutaAnterior = null;

async function pintar(repintado = false) {
  const r = rutaActual();
  const nombre = PANTALLAS[r.partes[0]] ? r.partes[0] : "hoy";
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
    devuelto = (await PANTALLAS[nombre](lienzo, r)) || {};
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

function buscador() {
  const campo = h("input", { class: "campo", type: "search", placeholder: "Buscar en clases…",
    "aria-label": "Buscar en clases", style: { width: "100%" } });
  return h("form", { class: "buscador", style: { margin: "0 0 10px" }, onsubmit: (e) => {
    e.preventDefault();
    if (campo.value.trim()) location.hash = "#/buscar?q=" + encodeURIComponent(campo.value.trim());
  } }, ico("buscar"), campo);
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
      fila("revision", "recargar", "Revisar la semana", "Qué funcionó y qué cambiar"),
      h("a", { class: "item", href: "/aula" }, ico("palacio"), h("div", { class: "crece" }, h("div", { class: "titulo" }, "Aula 3D"),
        h("div", { class: "meta" }, "Camina por tus materias, como en un videojuego")), ico("der")))),
    h("div", { style: { marginTop: "16px" } }, boton("Salir", salirDelPanel, "fantasma", "salir")));
}

function armarMenu() {
  const enlace = ([id, texto, icono]) =>
    h("a", { class: "nav", href: `#/${id}`, "data-sec": id }, ico(icono), texto, h("span", { class: "cuenta oculto" }));
  vaciar(document.getElementById("lateral"),
    h("div", { class: "marca" }, h("img", { src: "/publico/icono.svg", alt: "" }), "Secretario"),
    buscador(),
    SECCIONES.map(enlace),
    h("a", { class: "nav", href: "/aula" }, ico("palacio"), "Aula 3D"),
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
