// =============================================================
// Sesion guiada: un boton para estudiar sin decidir por donde empezar.
//
// Los pasos salen de la base (plan_guiada, 25_sesion_guiada.sql): recordar,
// corregir un punto flojo, un problema de parcial en papel, preguntas nuevas de varias materias alternadas,
// explicar un tema y cerrar con una frase. Aqui van uno tras otro, con las
// mismas pantallas de repaso y de quiz. Lo nuevo lo escribe el agente
// mientras haces lo primero. Si sales a la mitad, al volver sigue donde iba.
// =============================================================

import { h, ico, api, agente, enviar, boton, botonAccion, minTexto, avisar, vaciar, vacio, cambio, cuando, ir } from "./nucleo.js";
import { abrirQuiz, enumerar, minutosGuiada, tarjetaGuiada } from "./acciones.js";
import { repaso } from "./estudio.js";
import { quiz } from "./practica.js";

const PASOS = {
  recordar: ["estudio", "Recuerda", () => "Lo que hoy está a punto de olvidarse. Contesta antes de mirar."],
  flojo: ["editar", "Corrige", (p) => ({
    creias: "Estabas seguro de esto y no era. Es el error que más vale la pena corregir.",
    grieta: "Un tema que ya tenías ganado empezó a fallar.",
    fallo: "Lo último que fallaste, otra vez y sin mirar los apuntes.",
  }[p.por])],
  resuelve: ["papel", "Resuelve", (p) => `Un problema de un parcial de ${p.materia}. Hazlo en papel y sin mirar: es lo que más se parece al examen.`],
  mezcla: ["rayo", "Mezcla", (p) => (p.reserva ? "No pude escribir preguntas nuevas: estas ya las viste otro día. Recordarlas también cuenta."
    : p.materias.length > 1
    ? `Preguntas nuevas de ${enumerar(p.materias.map((m) => m.materia))}, alternadas. Cuesta más que hacerlas por materia, y se recuerda más.`
    : `Preguntas nuevas de ${p.materias[0].materia}: los temas que siguen en tu mapa.`)],
  explica: ["chat", "Explica", (p) => `“${p.tema}” ya lo recuerdas. Falta contarlo con tus palabras.`],
  cierre: ["bandera", "Cierra", () => "Una frase, de memoria. La próxima vez te la muestro."],
};
const GANADO = { recuerda: "lo recuerdas", explica: "lo explicas", aplica: "lo aplicas", corona: "corona" };
const SIN_RED = /conexi/i;

export async function ver(lienzo) {
  const d = await api("/guiada", { params: { minutos: minutosGuiada() } });
  if (d.en_curso) return llevar(lienzo, d.en_curso);
  const lista = h("div", { class: "lista" });
  const pintar = (plan) => vaciar(lista, plan.pasos.map((p) => {
    const [icono, nombre, porque] = PASOS[p.tipo];
    return h("div", { class: "item" }, ico(icono), h("div", { class: "crece" }, h("div", { class: "titulo" }, nombre), h("div", { class: "meta" }, porque(p))));
  }));
  const tarjeta = tarjetaGuiada(d, pintar);
  if (tarjeta) pintar(d.plan);
  lienzo.append(
    h("div", { class: "cabecera" }, h("div", h("h1", "Sesión guiada"),
      h("div", { class: "sub" }, "Dices cuánto tiempo tienes y ella escoge qué toca, según tu mapa, tus tarjetas y tus parciales."))),
    tarjeta || h("div", { class: "tarjeta" }, vacio("Todavía no hay qué practicar", "Sale de tus clases y tus tarjetas: carga una clase para empezar.",
      h("a", { class: "boton primario", href: "#/semestre" }, "Cargar una clase"))),
    lista);
}

function llevar(lienzo, s) {
  const tira = h("ol", { class: "guia" }), cuerpo = h("div");
  let vivo = true, turno = 0, salirPaso = null, esperando = false, ultimo = -1;
  lienzo.append(tira, cuerpo);
  const falta = () => s.pasos.some((p) => !p.hecho && p.listo === false);

  function pintar(cual = s.pasos.findIndex((p) => !p.hecho)) {
    const k = cual < 0 ? s.pasos.length - 1 : cual, p = s.pasos[k];
    const [, nombre, porque] = PASOS[p.tipo];
    turno++;
    salirPaso?.();
    salirPaso = null;
    esperando = false;
    vaciar(tira, s.pasos.map((x, i) => h("li", { class: i === k ? "va" : x.hecho ? (i === ultimo ? "ya nuevo" : "ya") : "", "aria-current": i === k ? "step" : null },
      h("i", ico(x.hecho && i !== k ? "ok" : PASOS[x.tipo][0])), h("span", PASOS[x.tipo][1]))));
    ultimo = -1;
    const caja = h("div", { class: "entra" });
    vaciar(cuerpo, h("div", { class: "cabecera repaso" }, h("div", h("h1", nombre), h("div", { class: "sub" }, porque(p)))),
    s.ultima && !s.pasos[0].hecho && k === 0 ? h("p", { class: "repaso pequeno suave" }, `La vez pasada (${cuando(s.ultima.en, false)}) te quedaste con: `, h("i", `“${s.ultima.frase}”`)) : null,
    caja,
    p.tipo === "cierre" ? null : h("div", { class: "repaso fila entre", style: { marginTop: "18px" } },
      botonAccion("Saltar este paso", () => seguir(k), "chico fantasma"),
      boton("Terminar aquí", () => pintar(s.pasos.length - 1), "chico fantasma")));
    if (p.tipo === "cierre") return cerrar(caja);
    if (p.tipo === "recordar") {
      return p.van >= p.n ? seguir(k) : incrustar(repaso, caja, { limite: p.n - p.van }, k);
    }
    if (p.listo === false) return esperar(caja, p);
    if (!p.quices.length) return seguir(k);            // no hubo de que preguntar, o las borraste
    return incrustar(quiz, caja, { partes: ["quiz", p.quices.join()] }, k);
  }

  // Una pantalla del panel dentro de la sesion: al terminar sigue el proximo paso.
  async function incrustar(vista, caja, r, k) {
    const mio = turno;
    try {
      const d = await vista(caja, { partes: [], q: new URLSearchParams(), ...r, seguir: () => seguir(k) });
      if (mio === turno) salirPaso = d?.salir;
      else d?.salir?.();
    } catch (e) {
      if (mio === turno) fallo(caja, e, () => pintar(k));
    }
  }
  const fallo = (caja, e, otra) => vaciar(caja, h("div", { class: "naipe repaso" }, h("p", e.message), h("div", boton("Reintentar", otra, "primario", "recargar"))));

  async function seguir(k) {
    const mio = turno;
    try {
      const r = await enviar(`/guiada/${s.id}/paso`, { paso: k });
      if (!vivo || mio !== turno) return;
      s = r.sesion;
      ultimo = k;                                       // su marca se anima una vez
      pintar();
      cambio();                                         // los contadores del menu
    } catch (e) {
      if (vivo && mio === turno) fallo(cuerpo, e, () => seguir(k));
    }
  }

  function esperar(caja, p) {
    esperando = true;
    const temas = p.tipo === "mezcla" ? p.materias.flatMap((m) => m.temas.map((t) => [t.tema, m.color])) : [[p.tema, p.color]];
    vaciar(caja, h("div", { class: "naipe repaso" },
      h("div", { class: "pregunta" }, "Escribiendo tus preguntas…"),
      h("p", { class: "suave" }, `Suele tardar menos de un minuto. Mientras, sin mirar los apuntes: ¿qué recuerdas de ${temas.length > 1 ? "cada uno" : "esto"}?`),
      h("div", { class: "temas-chips" }, temas.map(([t, color]) => h("span", { class: "chip materia", color }, t)))));
  }

  // Lo que falta por escribir. Si el agente no puede, la mezcla sale de
  // preguntas que ya viste otro dia y el paso de explicar se salta.
  async function preparar() {
    const pedir = (ruta, op) => agente(ruta, op).catch((e) => (SIN_RED.test(e.message) ? null : { estado: "error" }));
    let t = await pedir("/generar/guiada", { metodo: "POST", cuerpo: { sesion: s.id } });
    while (vivo && falta()) {
      await new Promise((ok) => setTimeout(ok, 2500));
      if (!vivo) return;
      // Primero el trabajo y despues la sesion: si ya termino, lo suyo esta en ella.
      const e = t?.estado === "error" ? t : t ? await pedir(`/generar/${t.id}`) : await pedir("/generar/guiada", { metodo: "POST", cuerpo: { sesion: s.id } });
      t ||= e;
      const nueva = e && await api(`/guiada/${s.id}`).catch(() => null);
      if (!nueva || !vivo) continue;                    // sin conexion: se intenta de nuevo
      nueva.pasos.forEach((p, i) => { p.hecho ||= s.pasos[i].hecho; });      // pudo leerse justo antes de terminar un paso
      s = nueva;
      if (falta() && !["en_cola", "generando"].includes(e.estado)) {
        const explica = s.pasos.findIndex((p) => p.tipo === "explica" && !p.hecho && !p.listo);
        const r = await enviar(`/guiada/${s.id}/reserva`)
          .then((x) => (explica < 0 ? x : enviar(`/guiada/${s.id}/paso`, { paso: explica }))).catch(() => null);
        if (!r || !vivo) continue;
        s = r.sesion;
      }
      if (esperando && s.pasos.find((p) => !p.hecho)?.listo !== false) pintar();
    }
  }

  function cerrar(caja) {
    const area = h("textarea", { class: "campo", rows: 3, maxlength: 500, "aria-label": "Con qué te quedas",
      placeholder: "Lo que no quiero olvidar es…" });
    const terminar = async () => {
      const r = await enviar(`/guiada/${s.id}/terminar`, { frase: area.value });
      vivo = false;
      cambio();
      if (r.vacia) {
        avisar(r.mensaje);
        ir("#/hoy");
      } else resumen(r);
    };
    vaciar(caja, h("div", { class: "naipe repaso" },
      h("div", { class: "pregunta" }, "¿Con qué te quedas?"), area,
      h("div", { class: "fila envuelve" }, botonAccion("Terminar", terminar, "primario", "ok"),
        s.pasos.slice(0, -1).every((p) => p.hecho) ? null : boton("Seguir estudiando", () => pintar(), "fantasma"))));
    area.focus();
  }

  function resumen(r) {
    const cuenta = (n, una, varias) => (n ? `${n} ${n === 1 ? una : varias}` : null);
    const hecho = [cuenta(r.tarjetas, "tarjeta", "tarjetas"), r.preguntas ? `${r.aciertos} de ${r.preguntas} preguntas bien` : null].filter(Boolean);
    vaciar(tira, []);
    vaciar(cuerpo, h("div", { class: "naipe repaso entra", color: "var(--acento)", style: { textAlign: "center", justifyItems: "center" } },
      h("div", { class: "pregunta" }, `Listo: ${minTexto(r.minutos)}`),
      hecho.length ? h("p", { class: "suave" }, hecho.join(" · ")) : null,
      r.frase ? h("blockquote", { class: "frase" }, r.frase) : null,
      r.ganado.length ? h("div", { class: "ganado" }, h("div", { class: "pequeno tenue" }, "Lo que ganaste en el mapa"),
        h("div", { class: "temas-chips", style: { justifyContent: "center" } }, r.ganado.map((g) =>
          h("a", { class: "chip materia", color: g.color, href: `#/mapa/${g.codigo}` }, `${g.tema}: ${enumerar(g.pruebas.map((x) => GANADO[x]))}`)))) : null,
      r.quedan ? h("p", { class: "pequeno tenue" }, `${r.quedan === 1 ? "Queda una tarjeta" : `Quedan ${r.quedan} tarjetas`} para hoy, si te alcanza.`) : null,
      h("div", { class: "fila envuelve", style: { justifyContent: "center" } },
        r.quices.length ? boton("Revisar las respuestas", () => abrirQuiz(r.quices.join(), "#/hoy")) : null,
        h("a", { class: "boton primario", href: "#/hoy" }, "Volver a Hoy"))));
  }

  pintar();
  if (falta()) preparar();
  return { fijo: true, salir: () => { vivo = false; turno++; salirPaso?.(); } };
}
