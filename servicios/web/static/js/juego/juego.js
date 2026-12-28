// =============================================================
// Director del juego: que escena va con cada ruta, de donde salen sus
// datos y como se pasa de una a otra. Lo usa aula.js (/aula); el panel no.
//
//   #/aula                 el aula
//   #/mapa/CODIGO          el mundo de una materia (con ?vista=plano, el mapa 2D)
//   #/palacio/ID/paseo     un palacio mental, para caminarlo
// =============================================================

import { h, api, tablero, estado, guardado, dialogo, ir, minutosDelDia, avisar, diaCorto } from "../nucleo.js";
import { alternarChat } from "../chat.js";
import { Motor } from "./motor.js";
import { crearAula, semana } from "./aula.js";
import { crearMundo } from "./mundo.js";
import { crearPalacio } from "./palacio3d.js";
import * as hud from "./hud.js";
import { son } from "./sonido.js";

const quieto = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
const espera = (ms) => new Promise((r) => setTimeout(r, ms));
const $ = (id) => document.getElementById(id);

let motor, actual = null, sucio = false, turno = 0, dibujarMinimapa = null, enEscena = false, vistiendo = false;

export const esEscena = (r) => {
  const [a, b, c] = r.partes;
  return a === "aula" || (a === "mapa" && !!b && r.q.get("vista") !== "plano") || (a === "palacio" && c === "paseo" && r.q.get("vista") !== "plano");
};
const claveDe = (r) => (r.partes[0] === "aula" ? "aula" : r.partes.slice(0, 2).join(":"));
// A donde se vuelve al cerrar una ventana.
export const rutaDeFondo = () => actual?.ruta || "#/aula";
const laHora = () => { const l = guardado.leer("luz", "hora"); return l === "hora" ? minutosDelDia() / 60 : Number(l); };

export async function iniciar() {
  await Promise.all(["600 40px Fredoka", "400 40px Fredoka"].map((f) => document.fonts.load(f).catch(() => {})));
  motor = new Motor({
    lienzo: $("lienzo"), rotulos: $("rotulos"), aspecto: hud.aspecto(), calidad: guardado.leer("calidad", "auto"),
    activo: () => enEscena && !vistiendo && !document.querySelector("dialog[open]"),
    alCercano: (p) => { hud.pintarCercano(p, (x) => motor.usar(x)); if (p) son("cerca"); },
    alPaso: () => son("paso"),
    tapan: () => [$("jugador"), $("minimapa"), ...$("misiones").querySelectorAll(".tarjeta, .mision")].map((x) => x.getBoundingClientRect()).filter((r) => r.width).map((r) => [r.left, r.top, r.right, r.bottom]),
  });
  if (location.hostname === "127.0.0.1" || location.hostname === "localhost") window.motor3d = motor;     // para mirarlo desde la consola
  const paso = () => {
    requestAnimationFrame(paso);
    if (enEscena && dibujarMinimapa) dibujarMinimapa(motor.pos, motor.giro);
  };
  paso();
}

// ---------- armar cada escena ----------

async function elegirPalacio() {
  const lista = await api("/palacios");
  dialogo({
    titulo: "Palacios de la memoria",
    sub: lista.length ? "Cada uno es una clase guardada en los lugares de tu casa. Recórrelo y recuerda qué dejaste en cada sitio." : "Aún no tienes ninguno. En Estudio puedes convertir una clase en un recorrido por tu casa.",
    cuerpo: (cerrar) => h("div", { class: "lista" }, lista.map((p) => h("a", { class: "item", href: `#/palacio/${p.id}/paseo`, onclick: () => cerrar(), style: { color: "inherit" } },
      h("span", { class: "franja", color: p.color }), h("div", { class: "crece" }, h("div", { class: "titulo" }, p.titulo),
        h("div", { class: "meta" }, [p.materia, p.fecha_clase && `clase del ${diaCorto(p.fecha_clase)}`, `${p.estaciones} estaciones`].filter(Boolean).join(" · "))), h("span", { class: "chip acento" }, "Entrar")))),
    acciones: [{ texto: "Cerrar" }, { texto: "Ir a Estudio", al: async () => ir("#/estudio") }],
  });
}

const ARMAR = {
  async aula(r, { mismo, antes }) {
    const [t, mundos, palacios] = await Promise.all([tablero(), api("/mapa"), api("/palacios").catch(() => [])]);
    // Al volver de una materia se sale por su puerta.
    let inicio = null;
    if (!mismo && antes?.startsWith("mapa:")) inicio = antes.slice(5);
    const escena = crearAula({ t, mundos, palacios, cursos: estado.cursos }, { ir, chat: () => alternarChat(true), palacios: elegirPalacio, hora: laHora() });
    const p = inicio && escena.puntos.find((x) => x.titulo === mundos.find((m) => m.codigo === inicio)?.materia);
    if (p) escena.inicio = { ...p.parada, giro: p.pos.x < 0 ? Math.PI / 2 : -Math.PI / 2 };
    return { escena, ruta: "#/aula", listo() {
      hud.pintarJugador(mundos, t.estudio.racha_dias, vestir);
      hud.pintarMisiones(hud.misionesDelAula(t, mundos));
      if (!mismo) hud.anunciar("Tu aula", semana(t.semestre));
      hud.ayudaInicial();
    } };
  },
  async mapa(r, { mismo }) {
    const [m, todos, t] = await Promise.all([crearMundo.datos(r.partes[1]), api("/mapa"), tablero()]);
    const escena = crearMundo(m, { ir, hora: laHora(), tema: r.q.get("tema"), anunciar: hud.anunciar });
    return { escena, ruta: `#/mapa/${m.codigo}`, islas: escena.islas, listo() {
      hud.pintarJugador(todos, t.estudio.racha_dias, vestir);
      hud.pintarMisiones(escena.mision());
      if (!mismo) hud.anunciar(m.materia, m.temas ? `${m.coronas} de ${m.temas} ${m.temas === 1 ? "tema dominado" : "temas dominados"}` : "Un mundo por descubrir", m.color);
      if (escena.festejo) { son("logro"); avisar(escena.festejo); }
      hud.ayudaInicial();
    } };
  },
  async palacio(r, { mismo }) {
    const [p, todos, t] = await Promise.all([api(`/palacios/${r.partes[1]}`), api("/mapa"), tablero()]), escena = crearPalacio(p, { ir, son, hora: laHora() });
    escena.alAvanzar = () => hud.pintarMisiones(escena.mision());
    return { escena, ruta: `#/palacio/${p.id}/paseo`, listo() {
      hud.pintarJugador(todos, t.estudio.racha_dias, vestir);
      hud.pintarMisiones(escena.mision());
      if (!mismo) hud.anunciar(p.titulo, `${p.estaciones.length} estaciones en “${p.recorrido}”`, p.color);
    } };
  },
};

async function montar(r, { fondo = false } = {}) {
  const mio = ++turno, clave = claveDe(r), mismo = actual?.clave === clave;
  const lista = await ARMAR[r.partes[0]](r, { mismo, antes: actual?.clave });
  if (mio !== turno) return;
  const donde = mismo && !r.q.get("tema") ? { x: motor.pos.x, z: motor.pos.z, giro: motor.giro, ojo: { ...motor.ojo } } : null;
  if (!mismo && !fondo) await cortina(true);
  if (mio !== turno) return cortina(false);
  if (donde) lista.escena.inicio = donde;
  motor.poner(lista.escena);
  if (donde) Object.assign(motor.ojo, donde.ojo);
  actual = { clave, r, ...lista };
  sucio = false;
  dibujarMinimapa = hud.minimapa(lista.islas, viajar);
  lista.listo();
  if (fondo) motor.pausar();
  if (!mismo && !fondo) cortina(false);
}

// ---------- lo que usa aula.js ----------

export async function mostrar(r) {
  enEscena = true;
  const mismo = actual?.clave === claveDe(r);
  if (!mismo || sucio || r.q.get("tema")) {
    if (mismo) motor.seguir();
    try {
      await montar(r);
    } catch (e) {
      cortina(false);
      throw e;
    }
  }
  if (enEscena) motor.seguir();
}

// Se abrio una ventana encima: el mundo queda quieto detras.
export async function alFondo() {
  enEscena = false;
  if (actual) return motor.pausar();
  await montar({ partes: ["aula"], q: new URLSearchParams() }, { fondo: true }).catch(() => {});
  if (enEscena) motor.seguir();
}

// Algo cambio en la base. Si se esta viendo el mundo se rearma ya, en el
// mismo sitio; si hay una ventana encima, al volver.
export function refrescar() {
  if (!actual) return;
  sucio = true;
  if (enEscena) montar(actual.r).then(() => motor.seguir()).catch((e) => avisar(e.message, true));
}

async function viajar(isla) {
  await cortina(true);
  motor.llevar(isla.llegada.x, isla.llegada.z, isla.llegada.giro);
  motor.ojo.yaw = isla.llegada.giro + Math.PI;
  await cortina(false);
}

function vestir() {
  vistiendo = true;
  const antes = { ...motor.ojo };
  document.body.classList.add("vistiendo");
  Object.assign(motor.ojo, { yaw: motor.giro + 0.35, pitch: 0.16, dist: 3.3 });
  hud.vestidor((a) => { motor.yo.vestir(a); motor.yo.saludar(); }, () => {
    vistiendo = false;
    document.body.classList.remove("vistiendo");
    Object.assign(motor.ojo, antes);
    refrescar();
  });
}

export const abrirAjustes = (extra) => hud.ajustes({
  calidad: () => ({ alta: "alta", media: "media", baja: "baja" })[motor.calidad],
  alCalidad: (v) => motor.ponerCalidad(v, true), alLuz: refrescar,
  alVestir: () => { if (enEscena) return vestir(); ir(rutaDeFondo()); espera(500).then(vestir); }, ...extra,
});

export const sonar = son;

// El circulo que se cierra y se abre al cambiar de lugar.
let cerrada = false;
async function cortina(cerrar) {
  if (cerrar === cerrada) return;
  cerrada = cerrar;
  if (cerrar) son("viaje");
  $("cortina").classList.toggle("ve", cerrar);
  await espera(quieto() ? 60 : 420);
}
