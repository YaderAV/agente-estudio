// =============================================================
// El aula 3D (/aula): barra, rutas, ventana y repintado. Es una entrada
// aparte del panel (app.js): las mismas pantallas (vistas.js) y los mismos
// datos, sobre un mundo que se camina.
//
// Hay dos modos (body[data-modo]): "escena", el mundo a pantalla
// completa, y "ventana", una pantalla del panel abierta encima. Que
// rutas son escena lo dice juego/juego.js.
// =============================================================

import {
  h, ico, agente, rutaActual, vaciar, cargando, vacio, boton, cargarCursos,
  tablero, avisar, dialogo, ir,
} from "./nucleo.js";
import { VISTAS, DE_SECCION, tipoDeCambio, cambiar, contadores, salirDelPanel } from "./vistas.js";
import { montarChat, alternarChat } from "./chat.js";

const PANTALLAS = { ...VISTAS, mas };
const SECCIONES = [
  ["hoy", "Hoy", "reloj"], ["mapa", "Mapa", "mapa"], ["estudio", "Estudio", "estudio"], ["calendario", "Calendario", "calendario"],
  ["cursos", "Cursos", "cursos"], ["bandeja", "Bandeja", "bandeja"], ["semestre", "Semestre", "semestre"],
  ["sistema", "Sistema", "sistema"],
];
const EN_BARRA = 3;              // en el celular, las demas secciones van en "Mas"

let actual = { salir: null, fijo: false };
let turno = 0;
let pintadoEn = 0;
let rutaAnterior = null;
let juego = null;                // juego/juego.js
const angosta = window.matchMedia("(max-width: 820px)");

// Pasar al mundo 3D: se cierra la ventana y su pantalla se despide.
async function entrarAlMundo(r) {
  const mio = ++turno, main = document.getElementById("vista"), venia = document.body.dataset.modo;
  try { actual.salir?.(); } catch { /* nada */ }
  actual = { salir: null, fijo: false };
  rutaAnterior = null;
  document.body.dataset.modo = "escena";
  if (venia === "ventana") juego.sonar("cerrar");
  marcarMenu(r.partes[0] === "mapa" ? "mapa" : r.partes[0] === "palacio" ? "estudio" : "aula");
  try {
    await juego.mostrar(r);
    if (mio === turno) vaciar(main);
  } catch (e) {
    if (mio !== turno) return;
    document.body.dataset.modo = "ventana";
    vaciar(main, vacio("No pude abrir este lugar", e.message, boton("Reintentar", () => pintar(), "primario", "recargar")));
  }
}

async function pintar(repintado = false) {
  const r = rutaActual();
  if (juego.esEscena(r)) return entrarAlMundo(r);
  const nombre = PANTALLAS[r.partes[0]] ? r.partes[0] : "hoy";
  const mio = ++turno;
  const main = document.getElementById("vista");
  const y = main.scrollTop, seAbre = document.body.dataset.modo === "escena";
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
    if (seAbre) {
      vaciar(main);
      document.body.dataset.modo = "ventana";
      juego.sonar("abrir");
    }
    juego.alFondo();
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
  const tipo = repintado || seAbre ? "suave" : tipoDeCambio(r, rutaAnterior);
  rutaAnterior = r;
  await cambiar(main, lienzo, tipo);
  main.scrollTop = repintado ? y : 0;
  devuelto.montado?.();
  pintadoEn = Date.now();
}

let seccionActual = "aula";
function marcarMenu(seccion) {
  seccionActual = seccion;
  const enMas = seccion !== "aula" && !SECCIONES.slice(0, EN_BARRA).some(([id]) => id === seccion);
  for (const a of document.querySelectorAll("#barra [data-sec]")) {
    const es = a.dataset.sec === seccion || (a.dataset.sec === "mas" && enMas);
    a.classList.toggle("activo", es);
    if (es) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
  }
  const [, texto, icono] = SECCIONES.find(([id]) => id === seccion) || ["", "Más", "menu"];
  vaciar(document.getElementById("ventana-titulo"), ico(icono), texto);
}

function buscador() {
  const campo = h("input", { class: "campo", type: "search", placeholder: "Buscar en clases…",
    "aria-label": "Buscar en clases", style: { width: "100%" } });
  return h("form", { class: "buscador", onsubmit: (e) => {
    e.preventDefault();
    document.querySelector("dialog[open]")?.close();
    if (campo.value.trim()) location.hash = "#/buscar?q=" + encodeURIComponent(campo.value.trim());
  } }, ico("buscar"), campo);
}
const preguntarBusqueda = () => dialogo({ titulo: "Buscar en tus clases", sub: "Encuentra dónde se dijo algo, por palabra o por significado.", cuerpo: buscador() });

// Solo en el celular: lo que no cabe en la barra de abajo.
async function mas(lienzo) {
  const t = await tablero().catch(() => ({}));
  const NOTAS = { cursos: "Clases, temas y materiales", bandeja: "Entregas y fechas por aceptar", semestre: "Materias y horario", sistema: "Modelos, preferencias y accesos" };
  const fila = (ruta, icono, texto, nota, cuenta) => h("a", { class: "item", href: `#/${ruta}` }, ico(icono),
    h("div", { class: "crece" }, h("div", { class: "titulo" }, texto), nota && h("div", { class: "meta" }, nota)),
    cuenta ? h("span", { class: "cuenta" }, cuenta) : null, ico("der"));
  lienzo.append(h("h1", { style: { marginBottom: "12px" } }, "Más"), buscador(),
    h("div", { class: "tarjeta", style: { marginTop: "12px" } }, h("div", { class: "lista menu-mas" },
      SECCIONES.slice(EN_BARRA).map(([id, texto, icono]) => fila(id, icono, texto, NOTAS[id], id === "bandeja" && t.propuestas)),
      fila("cierre", "ok", "Cerrar el día", "Qué hiciste y qué aprendiste"),
      fila("revision", "recargar", "Revisar la semana", "Qué funcionó y qué cambiar"))),
    h("div", { class: "fila envuelve", style: { marginTop: "16px" } }, boton("Volver al panel", alPanel, "primario"), boton("Ajustes", ajustes, "", "sistema"), boton("Cerrar sesión", salirDelPanel, "fantasma", "salir")));
}

// ---------- ir y volver del panel ----------

// La pantalla abierta se abre igual alla; el aula misma no existe en el panel.
const alPanel = () => { location.href = "/" + (location.hash.startsWith("#/aula") ? "" : location.hash); };
const ajustes = () => juego.abrirAjustes({ alPanel, alSalir: salirDelPanel });

// Sin aula no se puede hacer nada aqui: se dice por que y se ofrece el panel.
function noAbre(titulo, texto) {
  vaciar(document.getElementById("entrando"), h("b", titulo), h("p", texto),
    h("div", { class: "fila" }, boton("Ir al panel", alPanel, "primario"), boton("Reintentar", () => location.reload(), "", "recargar")));
}

const cerrarVentana = () => ir(juego.rutaDeFondo());

function armarMenu() {
  const enlace = ([id, texto, icono]) =>
    h("a", { href: `#/${id}`, "data-sec": id }, ico(icono), texto, h("span", { class: "cuenta oculto" }));
  const accion = (texto, icono, al) => h("button", { type: "button", onclick: al }, ico(icono), texto);
  const aula = enlace(["aula", "Aula", "palacio"]);
  vaciar(document.getElementById("barra"), angosta.matches
    ? [aula, SECCIONES.slice(0, EN_BARRA).map(enlace), accion("Tutor", "chat", () => alternarChat()), enlace(["mas", "Más", "menu"])]
    : [aula, SECCIONES.map(enlace), h("span", { class: "raya" }), accion("Tutor", "chat", () => alternarChat()), accion("Buscar", "buscar", preguntarBusqueda), accion("Ajustes", "menu", ajustes), accion("Panel", "salir", alPanel)]);
  vaciar(document.getElementById("ventana-barra"), h("span", { class: "fila crece", id: "ventana-titulo" }), buscador(),
    h("button", { type: "button", id: "cerrar-ventana", title: "Cerrar (Esc)", onclick: cerrarVentana }, ico("x"), "Cerrar"));
  marcarMenu(seccionActual);
}

async function arrancar() {
  try {
    await cargarCursos();
  } catch (e) {
    return noAbre("No pude leer tus materias", e.message);
  }
  try {
    const { hay3D } = await import("./juego/motor.js");
    if (!hay3D()) return noAbre("Este equipo no puede mostrar el aula", "Necesita gráficos 3D (WebGL 2) en el navegador. El panel tiene todo lo mismo.");
    juego = await import("./juego/juego.js");
    await juego.iniciar();
  } catch (e) {
    console.warn("Sin aula:", e);
    return noAbre("No pude abrir el aula", "El panel sigue funcionando y tiene todo lo mismo.");
  }
  armarMenu();
  angosta.addEventListener("change", armarMenu);
  montarChat(document.getElementById("chat"));
  if (!location.hash) history.replaceState(null, "", "#/aula");
  window.addEventListener("hashchange", () => pintar());
  window.addEventListener("panel:recargar", () => pintar());
  window.addEventListener("panel:cambio", () => {
    contadores();
    juego.refrescar();
    if (document.body.dataset.modo === "ventana" && !actual.fijo) pintar(true);
  });
  // Al volver a la pestana despues de un rato, lo que se ve ya es viejo.
  document.addEventListener("visibilitychange", () => {
    if (document.hidden || actual.fijo || Date.now() - pintadoEn < 10 * 60e3) return;
    pintadoEn = Date.now();
    if (document.body.dataset.modo === "escena") juego.refrescar(); else pintar(true);
  });
  document.addEventListener("keydown", (e) => {
    const escribiendo = /^(input|textarea|select)$/i.test(e.target.tagName) || document.querySelector("dialog[open]");
    // Esc cierra el tutor aunque se este escribiendo en el.
    if (e.key === "Escape" && e.target.closest?.("#chat") && !document.querySelector("dialog[open]")) {
      alternarChat(false);
      return;
    }
    if (escribiendo || e.ctrlKey || e.metaKey || e.altKey) return;
    if (e.key === "/") {
      e.preventDefault();
      preguntarBusqueda();
    } else if (e.key === "Escape") {
      if (document.getElementById("app").classList.contains("con-chat")) alternarChat(false);
      // Un quiz o un repaso a medias no se cierran sin querer: solo con el boton.
      else if (document.body.dataset.modo === "ventana" && !actual.fijo) cerrarVentana();
    } else if (document.body.dataset.modo === "escena" && /^[1-9]$/.test(e.key)) {
      document.querySelectorAll("#barra a")[e.key - 1]?.click();
    }
  });
  await pintar();
  document.getElementById("entrando").classList.add("listo");
  contadores();
  // Si alguna ruta empieza por el modelo local, que se vaya cargando.
  agente("/calentar", { metodo: "POST", cuerpo: {} }).catch(() => {});
}

window.addEventListener("unhandledrejection", (e) => {
  if (e.reason?.message) avisar(e.reason.message, true);
});

arrancar();
