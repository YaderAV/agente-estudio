// =============================================================
// Arranque del panel: menu, rutas y repintado.
//
// Las pantallas estan en vistas.js: el aula 3D (aula.js, en /aula) usa las
// mismas, con otro menu. De donde sale cada decision de navegacion (grupos,
// cinco lugares en la barra del celular, modo estudio): docs/interfaz.md.
// =============================================================

import {
  h, ico, agente, rutaActual, vaciar, esqueleto, vacio, boton, cargarCursos, estado,
  tablero, avisar, guardado, recientes,
} from "./nucleo.js";
import { VISTAS, DE_SECCION, tipoDeCambio, cambiar, quieto, contadores, salirDelPanel } from "./vistas.js";
import { montarChat, alternarChat, chatAbierto } from "./chat.js";
import { abrirBuscador } from "./buscador.js";
import { marcaDelMenu, alLlegar } from "./efectos.js";

const PANTALLAS = { ...VISTAS, mas };
// id: nombre, icono y que hay ahi (lo dicen "Mas" y el buscador).
const SECCIONES = {
  hoy: ["Hoy", "hoy", "Tu sesión, tu agenda y tus entregas"],
  estudio: ["Estudio", "estudio", "Qué toca en cada materia, quices y palacios"],
  mapa: ["Mapa", "mapa", "Qué tienes ganado y qué sigue"],
  calendario: ["Calendario", "calendario", "Clases, entregas y estudio"],
  cursos: ["Cursos", "cursos", "Clases, temas y materiales"],
  bandeja: ["Bandeja", "bandeja", "Entregas y fechas por aceptar"],
  semestre: ["Semestre", "semestre", "Materias y horario"],
  sistema: ["Sistema", "sistema", "Modelos, preferencias y accesos"],
};
// Lo de todos los dias, agrupado por para que sirve; lo que se toca un par
// de veces por semestre va plegado abajo.
const GRUPOS = [[null, ["hoy"]], ["Estudiar", ["estudio", "mapa"]], ["Organizar", ["calendario", "cursos", "bandeja"]]];
const AJUSTES = ["semestre", "sistema"];
const EN_BARRA = ["hoy", "estudio", "mapa"];      // en el celular; con el agente y "Mas" son cinco

let actual = { salir: null, fijo: false };
let turno = 0;
let pintadoEn = 0;
let rutaAnterior = null;
let volverA = "#/hoy";           // a donde se sale del modo estudio

// Modo estudio: con una prueba, un repaso o una sesion a medias, el menu se
// esconde y solo queda como salir.
const enEstudio = (nombre, d) => Boolean(d.fijo) && ["guiada", "quiz", "estudio", "palacio", "ejemplo"].includes(nombre);

async function pintar(repintado = false) {
  const r = rutaActual();
  const nombre = PANTALLAS[r.partes[0]] ? r.partes[0] : "hoy";
  const mio = ++turno, hash = location.hash;
  const main = document.getElementById("vista");
  const y = window.scrollY;
  let espera = null;

  if (!repintado) {
    try { actual.salir?.(); } catch { /* una pantalla rota no bloquea la siguiente */ }
    actual = { salir: null, fijo: false };
    // La pantalla vieja se atenua mientras llega la nueva; el esqueleto
    // solo aparece si la espera se nota.
    main.classList.add("esperando");
    espera = setTimeout(() => {
      if (mio !== turno) return;
      main.classList.remove("esperando");
      vaciar(main, esqueleto());
    }, 450);
    marcarMenu(DE_SECCION[nombre] || nombre, nombre === "cursos" ? r.partes[1] : null);
  }

  const lienzo = h("div");
  let devuelto;
  try {
    devuelto = (await PANTALLAS[nombre](lienzo, r)) || {};
  } catch (e) {
    clearTimeout(espera);
    if (mio !== turno) return;
    main.classList.remove("esperando");
    document.body.classList.remove("enfoque");
    recientes.quitar(hash);      // si era algo que ya se borro, que no se siga ofreciendo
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
  const estudiando = enEstudio(nombre, devuelto);
  if (!estudiando) volverA = hash || "#/hoy";
  await cambiar(main, lienzo, tipo, () => document.body.classList.toggle("enfoque", estudiando));
  window.scrollTo(0, repintado ? y : 0);
  devuelto.montado?.();
  if (!repintado && !estudiando) alLlegar(lienzo);
  pintadoEn = Date.now();
  if (!repintado) anotar(nombre, r, hash, lienzo);
}

// El titulo de la pestana del navegador dice donde estas, y lo que es
// contenido (una clase, un palacio, una materia) queda en lo ultimo que abriste.
function anotar(nombre, r, hash, lienzo) {
  const titulo = lienzo.querySelector("h1")?.textContent || SECCIONES[nombre]?.[0] || "";
  document.title = nombre === "hoy" ? "Secretario académico" : `${titulo} · Secretario`;
  if (!r.partes[1]) return;
  if (nombre === "clase") recientes.anotar(`#/clase/${r.partes[1]}`, titulo, "clase", lienzo.querySelector("[data-color]")?.dataset.color);
  if (nombre === "palacio") recientes.anotar(`#/palacio/${r.partes[1]}`, titulo, "palacio", lienzo.querySelector("[data-color]")?.dataset.color);
  if (nombre === "cursos") recientes.anotar(`#/cursos/${r.partes[1]}`, titulo, "materia", estado.porCodigo[r.partes[1]]?.color);
}

function marcarMenu(seccion, codigo = null) {
  const mover = marcaDelMenu();
  const enMas = !EN_BARRA.includes(seccion);
  const plegadas = document.querySelector("#lateral details.materias")?.open === false;
  for (const a of document.querySelectorAll("[data-sec], [data-curso]")) {
    const es = a.dataset.curso ? a.dataset.curso === codigo && !plegadas
      : a.dataset.sec === seccion || (a.dataset.sec === "mas" && enMas);
    // Dentro de una materia la marca es la materia y "Cursos" queda en negrita;
    // con las materias plegadas, la marca es "Cursos".
    const padre = es && a.dataset.sec === "cursos" && a.classList.contains("nav") && Boolean(estado.porCodigo[codigo]) && !plegadas;
    a.classList.toggle("activo", es && !padre);
    a.classList.toggle("padre", padre);
    if (es && !padre) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
  }
  const ajustes = document.querySelector("#lateral details.ajustes");
  if (ajustes) ajustes.open = AJUSTES.includes(seccion) || guardado.leer("ajustes", false);
  mover();
}

function marcarRuta() {
  const r = rutaActual();
  marcarMenu(DE_SECCION[r.partes[0]] || r.partes[0] || "hoy", r.partes[0] === "cursos" ? r.partes[1] : null);
}

const irA = () => abrirBuscador(Object.entries(SECCIONES).map(([id, [texto, icono, nota]]) => [id, texto, icono, nota]));
const botonBuscar = () => h("button", { class: "ir-a", type: "button", "aria-keyshortcuts": "Control+K /", onclick: irA },
  ico("buscar"), h("span", { class: "crece" }, "Buscar o ir a…"), h("kbd", { class: "con-teclado" }, "Ctrl K"));

// Solo en el celular: lo que no cabe en la barra de abajo.
async function mas(lienzo) {
  const t = await tablero().catch(() => ({}));
  const fila = (href, icono, texto, nota, cuenta) => h("a", { class: "item", href }, ico(icono),
    h("div", { class: "crece" }, h("div", { class: "titulo" }, texto), nota && h("div", { class: "meta" }, nota)),
    cuenta ? h("span", { class: "cuenta" }, cuenta) : null, ico("der"));
  const seccion = (id) => fila(`#/${id}`, SECCIONES[id][1], SECCIONES[id][0], SECCIONES[id][2], id === "bandeja" && t.propuestas);
  const grupo = (titulo, ...filas) => h("section", { class: "grupo-mas" }, h("h2", titulo), h("div", { class: "tarjeta" }, h("div", { class: "lista menu-mas" }, filas)));
  lienzo.append(h("h1", { style: { marginBottom: "12px" } }, "Más"), botonBuscar(),
    grupo("Organizar", ["calendario", "cursos", "bandeja"].map(seccion)),
    grupo("Cerrar", fila("#/cierre", "ok", "Cerrar el día", "Qué hiciste y qué aprendiste"),
      fila("#/revision", "recargar", "Revisar la semana", "Qué funcionó y qué cambiar")),
    grupo("Ajustes y más", AJUSTES.map(seccion), fila("/aula", "palacio", "Aula 3D", "Las mismas pantallas en un salón que se camina")),
    h("div", { style: { marginTop: "16px" } }, boton("Salir", salirDelPanel, "fantasma", "salir")));
}

function armarMenu() {
  const enlace = (id) => h("a", { class: "nav", href: `#/${id}`, "data-sec": id }, ico(SECCIONES[id][1]), SECCIONES[id][0],
    h("span", { class: "cuenta oculto" }));
  vaciar(document.getElementById("lateral"),
    h("a", { class: "marca", href: "#/hoy" }, h("img", { src: "/publico/icono.svg", alt: "" }), "Secretario"),
    botonBuscar(),
    h("div", { class: "medio" },
      GRUPOS.map(([titulo, ids]) => h("div", { class: "grupo", role: "group", "aria-label": titulo }, titulo && h("div", { class: "titulo" }, titulo), ids.map(enlace))),
      // Se pliega, y queda como la dejaste.
      estado.cursos.length ? h("details", { class: "grupo materias", open: guardado.leer("materias", true),
        ontoggle: (e) => { guardado.poner("materias", e.currentTarget.open); marcarRuta(); } }, h("summary", { class: "titulo" }, "Materias"),
        estado.cursos.map((c) => h("a", { class: "curso-mini", href: `#/cursos/${c.codigo}`, "data-curso": c.codigo, title: c.materia },
          h("span", { class: "punto", color: c.color }), h("span", { class: "corta" }, c.materia)))) : null),
    h("div", { class: "pie" },
      boton("Hablar con el agente", alternarChat, "", "chat"),
      h("details", { class: "ajustes", open: guardado.leer("ajustes", false) },
        h("summary", { onclick: (e) => guardado.poner("ajustes", !e.currentTarget.parentNode.open) }, "Ajustes y más"),
        AJUSTES.map(enlace),
        h("a", { class: "nav", href: "/aula" }, ico("palacio"), "Aula 3D"),
        h("button", { class: "nav", type: "button", onclick: salirDelPanel }, ico("salir"), "Salir"))));

  const deBarra = (id, texto, icono) =>
    h("a", { href: `#/${id}`, "data-sec": id }, h("span", { class: "pastilla" }, ico(icono), h("span", { class: "cuenta oculto" })), texto);
  vaciar(document.getElementById("barra-movil"),
    EN_BARRA.map((id) => deBarra(id, ...SECCIONES[id])),
    h("button", { type: "button", "data-chat": "", "aria-expanded": String(chatAbierto()), "aria-controls": "chat", onclick: alternarChat },
      h("span", { class: "pastilla" }, ico("chat")), "Agente"),
    deBarra("mas", "Más", "menu"));

  vaciar(document.getElementById("salida"),
    boton("Salir", () => { location.hash = volverA === location.hash ? "#/hoy" : volverA; }, "chico fantasma", "izq"),
    boton("Preguntarle al agente", alternarChat, "chico fantasma", "chat"));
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
    marcarRuta();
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
    const escribiendo = /^(input|textarea|select)$/i.test(e.target.tagName);
    if ((e.key.toLowerCase() === "k" && (e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey) || (e.key === "/" && !escribiendo && !e.ctrlKey && !e.metaKey)) {
      e.preventDefault();
      irA();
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
