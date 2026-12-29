// =============================================================
// Lo que comparten el panel (app.js) y el aula 3D (aula.js): que
// pantalla va con cada ruta, como se pasa de una a otra y los contadores
// del menu. Una pantalla nueva se agrega aqui y sale en los dos.
//
// Cada pantalla es una funcion ver(lienzo, ruta) que pide sus datos a
// la API y arma el contenido. Puede devolver {salir, fijo, montado}:
//   salir()    se llama al irse (parar relojes, audio).
//   fijo       no repintar cuando cambia algo en la base (un repaso o
//              un audio a medias no se deben reiniciar).
//   montado()  se llama cuando el contenido ya esta en la pagina.
// =============================================================

import { api, propio, tablero, vaciar, recientes } from "./nucleo.js";
import * as hoy from "./hoy.js";
import * as calendario from "./calendario.js";
import * as cursos from "./cursos.js";
import * as estudio from "./estudio.js";
import * as guiada from "./guiada.js";
import * as ciclo from "./ciclo.js";
import * as practica from "./practica.js";
import * as mapa from "./mapa.js";
import * as cierre from "./cierre.js";
import * as revision from "./revision.js";
import * as bandeja from "./bandeja.js";
import * as semestre from "./semestre.js";
import * as sistema from "./sistema.js";

export const VISTAS = {
  hoy: hoy.ver,
  calendario: calendario.ver,
  cursos: (l, r) => (r.partes[1] ? cursos.curso(l, r) : cursos.lista(l, r)),
  clase: cursos.clase,
  buscar: cursos.buscar,
  estudio: (l, r) => (r.partes[1] === "repaso" ? estudio.repaso(l, r) : estudio.inicio(l, r)),
  guiada: guiada.ver,
  ejemplo: ciclo.ejemplo,
  palacio: estudio.palacio,
  quiz: practica.quiz,
  mapa: mapa.ver,
  cierre: cierre.ver,
  revision: revision.ver,
  bandeja: bandeja.ver,
  semestre: semestre.ver,
  sistema: sistema.ver,
};
// El menu solo tiene secciones: estas pantallas marcan la suya.
export const DE_SECCION = { clase: "cursos", buscar: "cursos", palacio: "estudio", quiz: "estudio", guiada: "estudio", ejemplo: "estudio", cierre: "hoy", revision: "hoy" };

// ---------- transiciones entre pantallas ----------
// Con la API de View Transitions del navegador: la pantalla vieja y la
// nueva se animan entre si (estilos en estilos.css, "transiciones").
// Sin esa API, o si el sistema pide menos movimiento, se cambia directo.
const ORDEN_PESTANAS = ["clases", "pendientes", "temas", "prerrequisitos", "materiales", "evaluaciones", "parciales", "palacios"];
const DE_ESTUDIO = [undefined, "palacios"];
export const quieto = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

export function tipoDeCambio(r, antes) {
  if (!antes) return "seccion";
  const [a0, a1, a2] = antes.partes, [b0, b1, b2] = r.partes;
  if (a0 === "cursos" && b0 === "cursos" && a1 && a1 === b1 && a2 !== b2) {   // otra pestana del mismo curso
    const i = ORDEN_PESTANAS.indexOf(a2 || "clases"), j = ORDEN_PESTANAS.indexOf(b2 || "clases");
    return j >= i ? "pestana-derecha" : "pestana-izquierda";
  }
  if (a0 === "estudio" && b0 === "estudio" && a1 !== b1 && DE_ESTUDIO.includes(a1) && DE_ESTUDIO.includes(b1)) {
    return b1 ? "pestana-derecha" : "pestana-izquierda";
  }
  return "seccion";
}

// alAplicar(): lo que cambia fuera de la pantalla en el mismo instante (app.js).
export function cambiar(main, nuevo, tipo, alAplicar = () => {}) {
  const aplicar = () => { main.classList.remove("esperando"); vaciar(main, nuevo); alAplicar(); };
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

// ---------- menu ----------

export async function contadores() {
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

export async function salirDelPanel() {
  try {
    await propio("/auth/logout", { metodo: "POST", cuerpo: {} });
  } catch { /* igual se sale */ }
  recientes.borrar();
  location.href = "/login";
}
