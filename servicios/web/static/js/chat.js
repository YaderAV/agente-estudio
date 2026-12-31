// =============================================================
// Conversacion con el agente, en un panel lateral que acompana a
// cualquier pantalla. Cuando el agente cambia algo (crea una entrega,
// arma un plan, genera un palacio), la pantalla abierta se repinta.
// =============================================================

import { h, ico, agente, md, cambio, guardado, boton } from "./nucleo.js";

const CHAT_ID = "web";               // la misma conversacion que el chat simple del puerto 8002
const SUGERENCIAS = ["¿Qué tengo hoy?", "/pendientes", "Arma mi plan de estudio de la semana",
  "¿Qué vimos en la última clase de bases de datos?", "Crea el palacio de la última clase de redes"];
// Salidas de comandos (/hoy, /estado...): vienen ya formateadas en texto plano.
const PLANO = /^\w{3} \d\d\/\d\d|^\[|^Modelos|^Comandos|^Hoy |^Buenos/;

let lista, entrada, estadoEl, enviarBtn, cargado = false, ocupado = false;
let encima = false;                  // abierta en el celular: tapa la pantalla y ocupa un paso del historial

const ancha = () => window.matchMedia("(min-width: 1181px)").matches;
const angosta = () => window.matchMedia("(max-width: 820px)").matches;
const alFinal = () => { lista.scrollTop = lista.scrollHeight; };

function burbuja(clase, contenido) {
  const b = h("div", { class: "msj " + clase }, contenido);
  lista.append(b);
  alFinal();
  return b;
}

const cuerpo = (texto) => (PLANO.test(texto) ? h("pre", texto) : md(texto));

function pie(b, d) {
  const p = h("div", { class: "pie" });
  for (const x of d.herramientas || []) p.append(h("span", { class: x.ok ? "" : "mal", title: JSON.stringify(x.args) }, x.herramienta));
  if (d.modelo) {
    const m = d.modelo;
    p.append(h("span", { class: "modelo", title: (m.pasos || []).map((s) => `${s.clase}: ${s.modelo} ${(s.ms / 1000).toFixed(1)} s${s.carrera ? " (ganó la carrera)" : ""}`).join("\n") },
      m.modelo === "comando" ? "sin modelo · directo de la base" : `${m.modelo || "sin modelo"} · ${((m.ms || 0) / 1000).toFixed(1)} s`));
  }
  if (p.children.length) b.append(p);
}

async function enviarMensaje(texto) {
  texto = texto.trim();
  if (!texto || ocupado) return;
  ocupado = true;
  enviarBtn.disabled = true;
  entrada.value = "";
  entrada.style.height = "";
  burbuja("yo", texto);
  const espera = burbuja("pensando", "Pensando…");
  const t0 = Date.now();
  const tic = setInterval(() => { espera.textContent = `Pensando… ${Math.round((Date.now() - t0) / 1000)} s`; }, 1000);
  try {
    const d = await agente("/chat", { metodo: "POST", cuerpo: { texto, chat_id: CHAT_ID } });
    espera.remove();
    const b = burbuja("", cuerpo(d.respuesta));
    pie(b, d);
    alFinal();
    if ((d.herramientas || []).length || texto.startsWith("/plan")) cambio();
  } catch (e) {
    espera.remove();
    burbuja("error", e.message);
  }
  clearInterval(tic);
  ocupado = false;
  enviarBtn.disabled = false;
  if (ancha()) entrada.focus();
}

async function cargar() {
  if (cargado) return;
  cargado = true;
  try {
    const hist = await agente("/historial", { params: { chat_id: CHAT_ID, limite: 30 } });
    for (const m of hist) {
      const c = String(m.content || "");
      burbuja((m.role === "user" ? "yo " : "") + "antiguo", m.role === "user" ? c : cuerpo(c));
    }
    if (!hist.length) burbuja("", md("Hola. Pídeme lo que necesites: **agendar**, mover una entrega, armar el plan de la semana, o preguntar qué se dijo en una clase."));
  } catch (e) {
    burbuja("error", e.message);
  }
  try {
    const s = await agente("/salud");
    const m = (s.modelos || []).find((x) => x.disponible);
    estadoEl.textContent = !s.llm_configurado ? "sin modelo: solo comandos con /" : m ? `responde ${m.modelo}` : "modelos en pausa: solo comandos con /";
  } catch {
    estadoEl.textContent = "el agente no responde";
  }
}

export const chatAbierto = () => document.getElementById("app").classList.contains("con-chat");

function mostrar(abierto) {
  document.getElementById("app").classList.toggle("con-chat", abierto);
  for (const b of document.querySelectorAll("[data-chat]")) b.setAttribute("aria-expanded", String(abierto));
  guardado.poner("chat", abierto);
}

export function alternarChat(abrir) {
  const abierto = typeof abrir === "boolean" ? abrir : !chatAbierto();
  const cambia = abierto !== chatAbierto();
  if (cambia) mostrar(abierto);
  if (abierto) {
    if (cambia && angosta()) {
      encima = true;
      history.pushState({ chat: true }, "");
    }
    cargar().then(alFinal);
    if (ancha()) entrada.focus();
  } else if (encima) {
    encima = false;
    history.back();                  // quita el paso que puso al abrirse
  }
}

// En el celular la conversacion es una seccion mas: se cierra al ir a otra,
// y "atras" la cierra sin moverte de donde estabas.
function cerrarAlSalir() {
  const quitar = () => {
    if (!encima) return;
    encima = false;
    mostrar(false);
  };
  window.addEventListener("popstate", quitar);
  window.addEventListener("hashchange", quitar);
  document.addEventListener("click", (e) => {
    const a = encima && e.target.closest?.('a[href^="#"]');
    if (!a || e.ctrlKey || e.metaKey || e.shiftKey) return;
    e.preventDefault();
    const destino = a.getAttribute("href");
    if (destino === location.hash) alternarChat(false);
    else location.replace(destino);  // la seccion ocupa el paso de la conversacion
  });
  // Si se recargo con ella abierta, ese paso ya no es de nadie.
  if (history.state?.chat) history.replaceState(null, "");
}

// Desde el buscador: abre la conversacion y manda la pregunta.
export function preguntar(texto) {
  alternarChat(true);
  enviarMensaje(texto);
}

export function montarChat(aside) {
  lista = h("div", { id: "mensajes", "aria-live": "polite" });
  estadoEl = h("div", { class: "estado" }, "");
  entrada = h("textarea", { class: "campo", rows: 1, placeholder: "Escríbele al agente…", "aria-label": "Mensaje para el agente", maxlength: 4000 });
  enviarBtn = h("button", { class: "boton primario", type: "submit", "aria-label": "Enviar" }, ico("enviar"));
  entrada.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      enviarMensaje(entrada.value);
    }
  });
  entrada.addEventListener("input", () => {
    entrada.style.height = "";
    entrada.style.height = Math.min(entrada.scrollHeight + 2, 140) + "px";
  });
  aside.replaceChildren(
    h("header", ico("chat"), h("div", { class: "crece" }, h("b", "Agente"), estadoEl),
      boton("", () => alternarChat(false), "chico fantasma", "x")),
    lista,
    h("div", { id: "sugerencias" }, SUGERENCIAS.map((s) => h("button", { type: "button", onclick: () => enviarMensaje(s) }, s))),
    h("form", { onsubmit: (e) => { e.preventDefault(); enviarMensaje(entrada.value); } }, entrada, enviarBtn));
  cerrarAlSalir();
  if (ancha() && guardado.leer("chat", false)) alternarChat(true);
}
