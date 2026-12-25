// =============================================================
// Practicar: quices, simulacros y ejercicios corregidos.
//
// La base decide que se puede ver (funcion ver_quiz): la respuesta no
// llega al navegador hasta que contestas, y de un simulacro no llega
// nada hasta entregarlo. Antes de saber si acertaste dices que tan
// seguro estabas; lo que fallas o adivinas queda como tarjeta.
// =============================================================

import {
  h, ico, api, agente, enviar, boton, botonAccion, chipMateria, vacio, seccion, haceCuanto, md, reloj,
  avisar, confirmar, ir, estado, archivoDe, guardado, vaciar,
} from "./nucleo.js";
import { generarQuiz } from "./acciones.js";

const CONFIANZA = [[1, "Adiviné", "no estoy seguro"], [2, "Dudo", "creo que sí"], [3, "Seguro", "lo sé"]];
const LETRAS = ["A", "B", "C", "D"];
const pct = (a, b) => (b ? Math.round((100 * a) / b) + "%" : "—");

// ---------- portada (dentro de Estudio) ----------

function calibracion(p) {
  const seguro = p.calibracion.find((c) => c.confianza === 3);
  if (!seguro || seguro.total < 8) return null;
  const x = seguro.aciertos / seguro.total;
  return h("p", { class: "pequeno suave", style: { marginTop: "10px" } },
    `Cuando dices “seguro” aciertas el ${Math.round(x * 100)}%. `,
    x < 0.8 ? "Hay cosas que crees saber y no: por eso conviene practicar y no solo releer." : "Buena señal: sabes lo que sabes.");
}

function trampas(p) {
  const t = p.trampas;
  if (!t || t.total < 4 || !t.caidas) return null;
  return h("p", { class: "pequeno suave", style: { marginTop: "6px" } },
    `Caíste en ${t.caidas} de ${t.total} preguntas con trampa: opciones ciertas que no respondían lo que pedían. `,
    "Antes de mirar las opciones, di con tus palabras qué te preguntan.");
}

export function portada(p) {
  const materia = h("select", { class: "campo", style: { maxWidth: "280px" }, "aria-label": "Materia" },
    estado.cursos.map((c) => h("option", { value: c.codigo }, c.materia)));
  const lanzar = (tipo) => () => generarQuiz({ tipo, materia: materia.value });
  const flojos = p.flojos.slice(0, 12);
  return seccion("Practicar", null, h("div", { class: "tarjeta" },
    h("div", { class: "fila envuelve", style: { gap: "8px" } }, materia,
      botonAccion("Hazme un quiz", lanzar("quiz"), "primario", "rayo"),
      botonAccion("Lo que me falla", lanzar("flojos"), "", "recargar"),
      botonAccion("Simulacro", lanzar("simulacro"), "", "reloj")),
    p.respondidas
      ? h("p", { class: "pequeno suave", style: { marginTop: "10px" } }, `${p.respondidas} preguntas respondidas · ${pct(p.aciertos, p.respondidas)} de aciertos`)
      : h("p", { class: "pequeno suave", style: { marginTop: "10px" } }, "Preguntas nuevas sacadas de tus clases, diapositivas y parciales viejos. Lo que falles queda en tu repaso."),
    calibracion(p),
    trampas(p),
    flojos.length ? h("div", { style: { marginTop: "12px" } }, h("div", { class: "pequeno tenue" }, "Por reforzar"),
      h("div", { class: "temas-chips" }, flojos.map((f) => h("span", { class: "chip aviso", title: `${f.codigo} · ${f.tema || ""}` }, f.concepto)))) : null,
    p.quices.length ? h("div", { class: "lista", style: { marginTop: "12px" } }, p.quices.slice(0, 6).map((q) =>
      h("a", { class: "item", href: `#/quiz/${q.id}`, style: { color: "inherit", textDecoration: "none" } },
        h("span", { class: "franja", color: estado.porCodigo[q.codigo]?.color }),
        h("div", { class: "crece" }, h("div", { class: "titulo" }, q.titulo),
          h("div", { class: "meta" }, `${q.codigo} · ${haceCuanto(q.creado_en)}`)),
        h("span", { class: "chip" + (q.terminado_en ? "" : " acento") },
          q.terminado_en ? `${q.aciertos} de ${q.preguntas}` : `van ${q.respondidas} de ${q.preguntas}`)))) : null));
}

// ---------- un quiz ----------

function fuente(p) {
  if (!p.fuente) return null;
  const href = p.fuente_clase ? `#/clase/${p.fuente_clase}?t=${p.fuente_seg || 0}`
    : p.fuente_material ? archivoDe(p.fuente_material) + (p.fuente_pagina ? `#page=${p.fuente_pagina}` : "") : null;
  return h("p", { class: "pequeno suave" }, "De: ",
    href ? h("a", { href, target: "_blank", rel: "noopener noreferrer" }, p.fuente) : p.fuente);
}

export async function quiz(lienzo, r) {
  let q = await api(`/practica/quices/${r.partes[1]}`);
  const simulacro = q.tipo === "simulacro";
  const pendiente = () => q.preguntas.findIndex((p) => !p.respondida);
  let i = Math.max(0, pendiente()), elegida = null, ocupado = false;
  const borradores = {};
  const caja = h("div", { class: "repaso" });
  const cronometro = h("span", { class: "chip" });

  const actualizar = (res) => {
    if (!res.ok) throw new Error(res.error || "No se pudo guardar.");
    q = res.quiz;
  };
  const conCuidado = async (fn) => {
    if (ocupado) return;
    ocupado = true;
    pintar();
    try {
      await fn();
    } catch (e) {
      avisar(e.message, true);
    }
    ocupado = false;
    pintar();
  };

  const responder = (confianza) => conCuidado(async () => {
    const p = q.preguntas[i];
    if (p.tipo === "opcion") {
      actualizar(await enviar(`/practica/preguntas/${p.id}/responder`, { opcion: elegida, confianza }));
    } else {
      actualizar(await agente("/generar/correccion", { metodo: "POST",
        cuerpo: { pregunta: p.id, texto: borradores[p.id] || "", confianza } }));
    }
    if (simulacro) avanzar();
  });
  const entregar = async () => {
    const faltan = q.preguntas.filter((p) => !p.respondida).length;
    if (faltan && !(await confirmar("¿Entregar el simulacro?", `Te faltan ${faltan}; cuentan como falladas.`, "Entregar"))) return;
    await conCuidado(async () => actualizar(await enviar(`/practica/quices/${q.id}/terminar`)));
    i = 0;
    pintar();
  };
  function avanzar() {
    elegida = null;
    const sig = q.preguntas.findIndex((p, k) => k > i && !p.respondida);
    i = sig >= 0 ? sig : pendiente() >= 0 ? pendiente() : Math.min(i + 1, q.preguntas.length);
  }
  const irA = (k) => { i = k; elegida = null; pintar(); };

  function opciones(p) {
    const revelada = p.acierto !== undefined;
    return h("div", { class: "opciones" }, p.opciones.map((o, k) => {
      const n = k + 1;
      const clase = revelada ? (n === p.correcta ? " bien" : n === p.respuesta ? " mal" : "")
        : (p.respondida ? p.respuesta : elegida) === n ? " elegida" : "";
      return h("button", { class: "opcion" + clase, type: "button", disabled: p.respondida || ocupado,
        "aria-pressed": String(elegida === n), onclick: () => { elegida = n; pintar(); } },
      h("b", LETRAS[k]), h("div", { class: "crece" }, md(o)));
    }));
  }

  function abierta(p) {
    const area = h("textarea", { class: "campo", rows: 7, placeholder: "Escribe tu solución, con los pasos.", disabled: ocupado,
      oninput: (e) => {
        const antes = !!(borradores[p.id] || "").trim(), ahora = !!e.target.value.trim();
        borradores[p.id] = e.target.value;
        for (const b of caja.querySelectorAll(".notas button")) b.disabled = !ahora;
        if (antes !== ahora) caja.querySelector(".pide-confianza")?.classList.toggle("tenue", !ahora);
      } });
    area.value = borradores[p.id] ?? p.intentos.at(-1)?.texto ?? "";
    borradores[p.id] = area.value;
    return [
      p.intentos.map((t, k) => h("div", { class: "intento" },
        h("div", { class: "pequeno tenue" }, `Intento ${k + 1}`),
        p.respondida ? h("div", { style: { whiteSpace: "pre-wrap" } }, t.texto) : null,
        t.comentario ? h("div", { class: "correccion " + (t.ok ? "bien" : "mal") }, md(t.comentario)) : null)),
      p.respondida ? null : area];
  }

  function confianza(p) {
    const lista = p.tipo === "opcion" ? elegida != null : !!(borradores[p.id] || "").trim();
    return [
      h("p", { class: "pequeno pide-confianza" + (lista ? "" : " tenue"), style: { margin: "14px 0 0", textAlign: "center" } },
        ocupado ? "Revisando…" : p.intentos.length ? "Corrígelo y envíalo otra vez. ¿Qué tan seguro estás?" : "¿Qué tan seguro estás? Al elegir se envía tu respuesta."),
      h("div", { class: "notas tres" }, CONFIANZA.map(([n, t1, t2]) =>
        h("button", { class: "boton", type: "button", disabled: !lista || ocupado, onclick: () => responder(n) }, h("span", t1), h("small", t2))))];
  }

  function final() {
    const total = q.preguntas.length;
    const mal = q.preguntas.filter((p) => p.tarjeta).length;
    return h("div", { class: "naipe", color: q.color, style: { textAlign: "center", justifyItems: "center" } },
      h("div", { class: "pregunta" }, `${q.aciertos} de ${total}`),
      h("p", { class: "suave" }, mal ? `${mal === 1 ? "Una pregunta quedó" : mal + " preguntas quedaron"} en tu repaso.` : "Nada para repasar de este quiz."),
      h("div", { class: "fila envuelve", style: { justifyContent: "center" } },
        boton("Revisar las respuestas", () => irA(0)),
        h("a", { class: "boton", href: "#/estudio/repaso" }, "Ir al repaso"),
        h("a", { class: "boton primario", href: "#/estudio" }, "Volver a Estudio")));
  }

  function pintar() {
    const puntos = h("div", { class: "fila envuelve", style: { gap: "5px", marginBottom: "12px" } }, q.preguntas.map((p, k) =>
      h("button", { class: "num-pregunta" + (k === i ? " actual" : "") + (p.acierto === true ? " bien" : p.acierto === false ? " mal" : p.respondida ? " hecha" : ""),
        type: "button", "aria-label": `Pregunta ${k + 1}`, onclick: () => irA(k) }, k + 1)));
    const p = q.preguntas[i];
    if (!p) {
      vaciar(caja, puntos, q.terminado_en ? final()
        : h("div", { class: "naipe" }, "Terminaste las preguntas.", boton("Entregar", entregar, "primario")));
      return;
    }
    const revelada = p.acierto !== undefined;
    vaciar(caja, puntos,
      h("div", { class: "naipe", color: q.color || "var(--acento)" },
        p.tema ? h("div", h("span", { class: "chip" }, p.tema)) : null,
        h("div", { class: "enunciado" }, md(p.enunciado)),
        p.tipo === "opcion" ? opciones(p) : abierta(p),
        revelada ? h("div", { class: "respuesta" },
          h("b", p.acierto ? "Correcto" : p.tipo === "abierta" ? "Solución" : p.respuesta ? "No era esa" : "Quedó en blanco"),
          p.trampa && p.respuesta === p.trampa_opcion
            ? h("div", { class: "correccion mal" }, h("b", "Caíste en la trampa. "), md(p.trampa)) : null,
          md(p.solucion),
          p.trampa && p.respuesta !== p.trampa_opcion
            ? h("div", { class: "pequeno suave" }, h("b", `La trampa era la ${LETRAS[p.trampa_opcion - 1]}. `), md(p.trampa)) : null,
          fuente(p),
          p.tarjeta ? h("p", { class: "pequeno tenue" }, p.acierto ? "Acertaste adivinando: queda en tu repaso." : "Queda en tu repaso.") : null) : null),
      p.respondida ? null : confianza(p),
      h("div", { class: "fila entre", style: { marginTop: "14px" } },
        !p.respondida && p.tipo === "abierta" && p.intentos.length
          ? boton("Ver la solución", () => conCuidado(async () => actualizar(await enviar(`/practica/preguntas/${p.id}/solucion`))), "fantasma", "ojo") : h("span"),
        simulacro && !q.terminado_en ? boton("Entregar", entregar, "") : null,
        p.respondida ? boton(q.terminado_en && i === q.preguntas.length - 1 ? "Ver resultado" : "Siguiente",
          () => { if (q.terminado_en) i++; else avanzar(); elegida = null; pintar(); }, "primario", "der") : null));
  }

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", q.titulo), h("div", { class: "fila envuelve sub", style: { gap: "6px" } }, chipMateria(q.codigo, q.color),
      `${q.preguntas.length} preguntas`, simulacro && !q.terminado_en ? cronometro : null)),
    h("div", { class: "acciones" },
      botonAccion("", async () => {
        if (!(await confirmar("¿Eliminar este quiz?", "Las tarjetas que dejó siguen en tu repaso.", "Eliminar", true))) return;
        avisar((await api(`/practica/quices/${q.id}`, { metodo: "DELETE" })).mensaje);
        ir("#/estudio");
      }, "fantasma", "borrar"),
      h("a", { class: "boton fantasma", href: "#/estudio" }, ico("x"), "Salir"))), caja);
  if (!q.preguntas?.length) caja.append(vacio("Este quiz no tiene preguntas", ""));
  else {
    if (q.terminado_en) i = q.preguntas.length;
    pintar();
  }

  // El reloj cuenta desde que abres el simulacro, no desde que se genero.
  let marca = null;
  if (simulacro && !q.terminado_en) {
    const clave = `simulacro:${q.id}`;
    const inicio = Number(guardado.leer(clave)) || Date.now();
    guardado.poner(clave, String(inicio));
    const tic = () => {
      const queda = q.minutos * 60 - (Date.now() - inicio) / 1000;
      cronometro.textContent = q.terminado_en ? "entregado" : queda >= 0 ? `quedan ${reloj(queda)}` : `te pasaste ${reloj(-queda)}`;
      cronometro.classList.toggle("alerta", !q.terminado_en && queda < 300);
    };
    tic();
    marca = setInterval(tic, 1000);
  }
  return { fijo: true, salir: () => clearInterval(marca) };
}
