// =============================================================
// Practicar: quices, simulacros y ejercicios corregidos.
//
// La base decide que se puede ver (funcion ver_quiz): la respuesta no
// llega al navegador hasta que contestas, y de un simulacro no llega
// nada hasta entregarlo. Antes de saber si acertaste dices que tan
// seguro estabas; lo que fallas o adivinas queda como tarjeta.
// Las pruebas del mapa (ubicacion, reto, Explicamelo y las que vuelven)
// se contestan aqui mismo.
// =============================================================

import {
  h, ico, api, agente, enviar, boton, botonAccion, chipMateria, vacio, seccion, haceCuanto, diaCorto, md, reloj,
  avisar, confirmar, ir, estado, archivoDe, guardado, vaciar,
} from "./nucleo.js";
import { generarQuiz, vueltaDe } from "./acciones.js";
import { dictado } from "./dictado.js";

const CONFIANZA = [[1, "Adiviné", "no estoy seguro"], [2, "Dudo", "creo que sí"], [3, "Seguro", "lo sé"]];
const LETRAS = [..."ABCDEFGH"];      // las de un parcial real pueden ser mas de cuatro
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
  const flojos = p.flojos.slice(0, 12);
  return seccion("Cómo te va", null, h("div", { class: "tarjeta" },
    p.respondidas
      ? h("p", { class: "pequeno suave", style: { marginTop: "10px" } }, `${p.respondidas} preguntas respondidas · ${pct(p.aciertos, p.respondidas)} de aciertos`)
      : h("p", { class: "pequeno suave", style: { marginTop: "10px" } }, "Todavía no has respondido preguntas. Lo que falles queda en tu repaso."),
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
          q.terminado_en ? `${q.aciertos} de ${q.preguntas}` : `van ${q.respondidas} de ${q.preguntas}`)))) : null,
    h("div", { class: "fila envuelve", style: { gap: "8px", marginTop: "14px" } }, materia,
      botonAccion("Escribir preguntas nuevas", () => generarQuiz({ tipo: "quiz", materia: materia.value }), "", "rayo"))));
}

// ---------- un quiz ----------

function fuente(p, antes = "De: ") {
  if (!p.fuente) return null;
  const href = p.fuente_clase ? `#/clase/${p.fuente_clase}?t=${p.fuente_seg || 0}`
    : p.fuente_material ? archivoDe(p.fuente_material) + (p.fuente_pagina ? `#page=${p.fuente_pagina}` : "") : null;
  return h("p", { class: "pequeno suave" }, antes,
    href ? h("a", { href, target: "_blank", rel: "noopener noreferrer" }, p.fuente) : p.fuente);
}

// Varios quices como uno solo, con las preguntas alternadas entre materias
// (la mezcla de una sesion guiada: guiada.js).
function juntar(quices) {
  if (quices.length === 1) return quices[0];
  const turnos = Math.max(...quices.map((q) => q.preguntas.length));
  return { ...quices[0], id: quices.map((q) => q.id).join(), titulo: "Mezcla de materias", codigo: null, color: null,
    aciertos: quices.reduce((n, q) => n + (q.aciertos || 0), 0), terminado_en: quices.every((q) => q.terminado_en) || null,
    preguntas: Array.from({ length: turnos }, (_, k) => quices.flatMap((q) =>
      (q.preguntas[k] ? { ...q.preguntas[k], codigo: q.codigo, color: q.color } : []))).flat() };
}

// La ruta trae uno o varios quices separados por coma. Dentro de otra
// pantalla (r.seguir) va sin cabecera, y al terminar la llama a ella.
export async function quiz(lienzo, r) {
  let partes = await Promise.all(r.partes[1].split(",").map((id) => api(`/practica/quices/${id}`)));
  let q = juntar(partes);
  // A ciegas: no se sabe como va hasta entregarlo (simulacro, ubicacion y reto).
  const ciego = q.a_ciegas, ubicacion = q.tipo === "ubicacion", explicacion = q.tipo === "explicacion";
  const volver = vueltaDe(q.id) || (["ubicacion", "reto", "explicacion", "otra_vez"].includes(q.tipo) ? `#/mapa/${q.codigo}` : "#/estudio");
  const enBlanco = new Set();        // "No lo se": se dejan atras, pero se puede volver a ellas
  const pendiente = () => q.preguntas.findIndex((p) => !p.respondida && !enBlanco.has(p.id));
  let i = Math.max(0, pendiente()), elegida = null, ocupado = false, recien = null;
  const borradores = {}, enPapel = {}, comparar = {};    // comparar: la solucion que ya se puede ver al lado de la tuya
  const caja = h("div", { class: "repaso" });
  const cronometro = h("span", { class: "chip" });

  const actualizar = (res) => {
    if (!res.ok) throw new Error(res.error || "No se pudo guardar.");
    partes = partes.map((x) => (x.id === res.quiz.id ? res.quiz : x));
    q = juntar(partes);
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
    if (ciego) avanzar();
    else recien = p.id;
  });

  // Los problemas se hacen a mano: dices que ya, ves la solucion y dices si te
  // salio. Los de un parcial vienen asi; los demas se escriben y los corrige el agente.
  const sePuedeEnPapel = (p) => p.tipo === "abierta" && !ciego && !explicacion;
  const esEnPapel = (p) => sePuedeEnPapel(p) && (p.intentos.at(-1)?.en_papel || (enPapel[p.id] ?? q.tipo === "banco"));
  const hecho = (confianza) => conCuidado(async () => {
    const p = q.preguntas[i], x = await enviar(`/practica/preguntas/${p.id}/papel`, { confianza });
    if (!x.ok) throw new Error(x.error);
    comparar[p.id] = x;
  });
  const salio = (si) => conCuidado(async () => {
    const p = q.preguntas[i];
    actualizar(await enviar(`/practica/preguntas/${p.id}/papel`, { salio: si }));
    recien = p.id;
  });
  const entregar = async () => {
    const faltan = q.preguntas.filter((p) => !p.respondida && !enBlanco.has(p.id)).length;
    if (faltan && !(await confirmar(ubicacion ? "¿Terminar la ubicación?" : q.tipo === "reto" ? "¿Entregar el reto?" : "¿Entregar el simulacro?",
      `Te faltan ${faltan}; ${ubicacion ? "quedan como “aún no lo sé”" : "cuentan como falladas"}.`, "Entregar"))) return;
    await conCuidado(async () => {
      actualizar(await enviar(`/practica/quices/${q.id}/terminar`));
      i = q.preguntas.length;           // primero como le fue; las respuestas se revisan desde ahi
    });
  };
  function avanzar() {
    elegida = null;
    const sig = q.preguntas.findIndex((p, k) => k > i && !p.respondida && !enBlanco.has(p.id));
    i = sig >= 0 ? sig : pendiente() >= 0 ? pendiente() : ciego ? q.preguntas.length : Math.min(i + 1, q.preguntas.length);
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
    let dictando = false;              // mientras hablas no se puede enviar: se perderia lo que vas diciendo
    const botones = () => {
      if (area.isConnected) for (const b of caja.querySelectorAll(".notas button")) b.disabled = dictando || !area.value.trim();
    };
    const area = h("textarea", { class: "campo", rows: explicacion ? 10 : 7, disabled: ocupado,
      placeholder: explicacion ? "Escríbelo o díctalo como se lo contarías: no hace falta que quede bonito." : "Escribe tu solución, con los pasos.",
      oninput: (e) => {
        const antes = !!(borradores[p.id] || "").trim(), ahora = !!e.target.value.trim();
        borradores[p.id] = e.target.value;
        botones();
        if (antes !== ahora) caja.querySelector(".pide-confianza")?.classList.toggle("tenue", !ahora);
      } });
    area.value = borradores[p.id] ?? p.intentos.at(-1)?.texto ?? "";
    borradores[p.id] = area.value;
    return [
      p.intentos.map((t, k) => h("div", { class: "intento" },
        h("div", { class: "pequeno tenue" }, `Intento ${k + 1}`, t.de ? ` · ${t.cubre} de ${t.de} ideas` : ""),
        p.respondida ? h("div", { style: { whiteSpace: "pre-wrap" } }, t.texto) : null,
        t.comentario ? h("div", { class: "correccion " + (t.ok ? "bien" : explicacion ? "duda" : "mal") }, md(t.comentario),
          t.hueco ? fuente(t.hueco, "Se explicó en: ") : null) : null)),
      p.respondida || esEnPapel(p) ? null : area,
      comparar[p.id] && !p.respondida ? h("div", { class: "respuesta" }, h("b", "La solución"), md(comparar[p.id].solucion),
        comparar[p.id].solucion_de === "modelo" ? h("p", { class: "pequeno tenue" }, "Esta la escribió un modelo, no el profesor.") : null) : null,
      explicacion && !p.respondida && !ocupado ? dictado(area, p.id, (si) => { dictando = si; botones(); }) : null];
  }

  function confianza(p) {
    const papel = esEnPapel(p);
    if (comparar[p.id]) {
      return [h("p", { class: "pequeno pide-confianza", style: { margin: "14px 0 0", textAlign: "center" } }, "Compárala con la tuya, paso a paso. ¿Te salió?"),
        h("div", { class: "notas dos" }, h("button", { class: "boton", type: "button", disabled: ocupado, onclick: () => salio(false) }, h("span", "No"), h("small", "me faltó algo")),
          h("button", { class: "boton", type: "button", disabled: ocupado, onclick: () => salio(true) }, h("span", "Sí"), h("small", "el procedimiento y el resultado")))];
    }
    if (papel && p.intentos.at(-1)?.en_papel) return h("div", { class: "notas una" }, boton("Ver la solución y comparar", () => hecho(null), "primario", "ojo"));
    const lista = papel || (p.tipo === "opcion" ? elegida != null : !!(borradores[p.id] || "").trim());
    if (explicacion) {
      return [
        ocupado ? h("p", { class: "pequeno", style: { margin: "14px 0 0", textAlign: "center" } }, "Leyendo tu explicación…") : null,
        h("div", { class: "notas una" }, h("button", { class: "boton primario", type: "button", disabled: !lista || ocupado, onclick: () => responder(2) },
          p.intentos.length ? "Completé lo que faltaba" : "Así se lo explicaría"))];
    }
    return [
      h("p", { class: "pequeno pide-confianza" + (lista ? "" : " tenue"), style: { margin: "14px 0 0", textAlign: "center" } },
        ocupado ? "Revisando…" : p.intentos.length ? "Corrígelo y envíalo otra vez. ¿Qué tan seguro estás?"
          : papel ? "Resuélvelo en papel, sin mirar. Cuando termines: ¿qué tan seguro estás? Al elegir verás la solución." : "¿Qué tan seguro estás? Al elegir se envía tu respuesta."),
      h("div", { class: "notas tres" }, CONFIANZA.map(([n, t1, t2]) =>
        h("button", { class: "boton", type: "button", disabled: !lista || ocupado, onclick: () => (papel ? hecho(n) : responder(n)) }, h("span", t1), h("small", t2)))),
      sePuedeEnPapel(p) ? h("div", { style: { textAlign: "center", marginTop: "10px" } }, h("button", { class: "enlace", type: "button", disabled: ocupado,
        onclick: () => { enPapel[p.id] = !papel; pintar(); } }, papel ? "Prefiero escribirla y que la corrija el agente" : "La hice en papel")) : null,
      ubicacion ? h("div", { style: { textAlign: "center", marginTop: "8px" } },
        boton("No lo sé todavía", () => { enBlanco.add(p.id); avanzar(); pintar(); }, "fantasma")) : null];
  }

  function final() {
    const total = q.preguntas.length, bien = q.aciertos;
    const mal = explicacion ? q.preguntas[0].rubrica?.filter((x) => x.tarjeta).length : q.preguntas.filter((p) => p.tarjeta).length;
    const que = explicacion ? ["Una idea que te costó quedó", "ideas que te costaron quedaron"] : ["Una pregunta quedó", "preguntas quedaron"];
    const alRepaso = mal ? `${mal === 1 ? que[0] : `${mal} ${que[1]}`} en tu repaso.` : null;
    const temas = [...new Set(q.preguntas.filter((p) => !p.acierto).map((p) => p.tema))].filter(Boolean).join(", ");
    const [titulo, texto] = {
      ubicacion: () => [`Ya sabes ${bien} de ${total}`, bien ? "Quedaron ganadas en el mapa, y lo que esos temas necesitan aparece como “quizá ya lo sabes”. Con otra ronda se afina."
        : "Entonces el camino empieza por el principio. Lo que no sabías no cuenta en contra."],
      reto: () => (bien >= 0.8 * total ? ["¡Nivel superado!", `Acertaste ${bien} de ${total} casos nuevos.`]
        : [`${bien} de ${total}`, `Para superar el nivel hacen falta ${Math.ceil(0.8 * total)}. Flojeó: ${temas}.`]),
      explicacion: () => (bien ? ["Lo explicaste completo", [q.preguntas[0].intentos.at(-1)?.comentario, alRepaso].filter(Boolean).join(" ")]
        : ["Todavía hay un hueco", [alRepaso, "Mira dónde se explicó y vuelve a contarlo otro día."].filter(Boolean).join(" ")]),
      otra_vez: () => [`${bien} de ${total}`, bien === total ? "Las recordaste con días de por medio: así se fijan." : alRepaso],
    }[q.tipo]?.() || [`${bien} de ${total}`, alRepaso || "Nada para repasar de este quiz."];
    return h("div", { class: "naipe", color: q.color, style: { textAlign: "center", justifyItems: "center" } },
      h("div", { class: "pregunta" }, titulo), texto ? h("p", { class: "suave" }, texto) : null,
      h("div", { class: "fila envuelve", style: { justifyContent: "center" } },
        boton(explicacion ? "Ver las ideas" : "Revisar las respuestas", () => irA(0)),
        mal ? h("a", { class: "boton", href: "#/estudio/repaso" }, "Ir al repaso") : null,
        ubicacion ? botonAccion("Otra ronda", () => generarQuiz({ tipo: "ubicacion", materia: q.codigo }), "", "mapa") : null,
        h("a", { class: "boton primario", href: volver }, volver.startsWith("#/mapa") ? "Ver en el mapa" : volver.startsWith("#/estudio") ? "Volver a Estudio" : "Volver")));
  }

  function pintar() {
    if (r.seguir && i >= q.preguntas.length) return r.seguir();
    const puntos = q.preguntas.length === 1 ? null : h("div", { class: "fila envuelve", style: { gap: "5px", marginBottom: "12px" } }, q.preguntas.map((p, k) =>
      h("button", { class: "num-pregunta" + (k === i ? " actual" : "") + (p.acierto === true ? " bien" : p.acierto === false ? " mal" : p.respondida ? " hecha" : ""),
        type: "button", "aria-label": `Pregunta ${k + 1}`, onclick: () => irA(k) }, k + 1)));
    const p = q.preguntas[i];
    if (!p) {
      vaciar(caja, puntos, q.terminado_en ? final()
        : h("div", { class: "naipe" }, h("p", "Terminaste las preguntas.", enBlanco.size ? ` Dejaste ${enBlanco.size} en blanco: puedes volver a ${enBlanco.size === 1 ? "ella" : "ellas"} arriba.` : ""),
          h("div", boton("Entregar", entregar, "primario"))));
      return;
    }
    const revelada = p.acierto !== undefined;
    // En una mezcla, reconocer de que se trata es parte del ejercicio: la materia y el tema salen al responder.
    const oculta = p.codigo && !p.respondida;
    vaciar(caja, puntos,
      h("div", { class: "naipe" + (revelada && recien === p.id ? " recien" : ""), color: (!oculta && (p.color || q.color)) || "var(--acento)" },
        !oculta && (p.tema || p.codigo) ? h("div", { class: "fila envuelve", style: { gap: "6px" } }, chipMateria(p.codigo, p.color),
          p.tema ? h("span", { class: "chip" }, p.tema) : null) : null,
        h("div", { class: "enunciado" }, md(p.enunciado)),
        p.tipo === "opcion" ? opciones(p) : abierta(p),
        revelada ? h("div", { class: "respuesta" },
          explicacion ? h("b", "Lo que no podía faltar") : h("b", { class: "veredicto " + (p.acierto ? "bien" : "mal") }, ico(p.acierto ? "ok" : "x"),
            p.acierto ? "Correcto" : p.tipo === "abierta" ? "Así se resolvía" : p.respuesta ? "No era esa" : "Quedó en blanco"),
          p.antes && !p.acierto && p.antes.dijiste === p.opciones?.[p.respuesta - 1]
            ? h("p", { class: "pequeno suave" }, `Es lo mismo que respondiste el ${diaCorto(p.antes.en)}.`)
            : p.antes && p.acierto ? h("p", { class: "pequeno suave" }, `El ${diaCorto(p.antes.en)} habías dicho: “${p.antes.dijiste}”.`) : null,
          p.trampa && p.respuesta === p.trampa_opcion
            ? h("div", { class: "correccion mal" }, h("b", "Caíste en la trampa. "), md(p.trampa)) : null,
          p.rubrica ? h("div", { class: "lista" }, p.rubrica.map((x, k) => h("div", { class: "item" },
            h("span", { class: "chip" + (p.intentos.at(-1)?.ideas?.includes(k + 1) ? " ok" : "") }, p.intentos.at(-1)?.ideas?.includes(k + 1) ? "✓" : "○"),
            h("div", { class: "crece" }, x.idea, fuente(x), x.tarjeta ? h("span", { class: "chip" }, "en tu repaso") : null)))) : md(p.solucion),
          p.trampa && p.respuesta !== p.trampa_opcion
            ? h("div", { class: "pequeno suave" }, h("b", `La trampa era la ${LETRAS[p.trampa_opcion - 1]}. `), md(p.trampa)) : null,
          p.solucion_de === "modelo" ? h("p", { class: "pequeno tenue" }, "El archivo no trae la solución: esta la escribió un modelo. Si algo no te cuadra, pregúntale al profesor.") : null,
          fuente(p),
          p.tarjeta && !explicacion ? h("p", { class: "pequeno tenue" }, p.acierto ? "Acertaste adivinando: queda en tu repaso." : "Queda en tu repaso.") : null) : null),
      p.respondida ? null : confianza(p),
      h("div", { class: "fila entre", style: { marginTop: "14px" } },
        !p.respondida && p.tipo === "abierta" && p.intentos.length && !esEnPapel(p)
          ? boton(explicacion ? "Ver las ideas que faltan" : "Ver la solución", () => conCuidado(async () => actualizar(await enviar(`/practica/preguntas/${p.id}/solucion`))), "fantasma", "ojo") : h("span"),
        ciego && !q.terminado_en ? boton("Entregar", entregar, "") : null,
        p.respondida ? boton(q.terminado_en && i === q.preguntas.length - 1 ? (r.seguir ? "Seguir" : "Ver resultado") : "Siguiente",
          () => { if (q.terminado_en) i++; else avanzar(); elegida = null; pintar(); }, "primario", "der") : null));
    if (revelada) recien = null;
  }

  if (!r.seguir) lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", q.titulo), h("div", { class: "fila envuelve sub", style: { gap: "6px" } }, partes.map((x) => chipMateria(x.codigo, x.color)),
      explicacion ? null : q.preguntas.length === 1 ? "1 pregunta" : `${q.preguntas.length} preguntas`, q.minutos && !q.terminado_en ? cronometro : null)),
    h("div", { class: "acciones" },
      partes.length > 1 ? null : botonAccion("", async () => {
        if (!(await confirmar("¿Eliminar este quiz?", "Las tarjetas que dejó siguen en tu repaso, pero lo que ganaste con él desaparece del mapa.", "Eliminar", true))) return;
        avisar((await api(`/practica/quices/${q.id}`, { metodo: "DELETE" })).mensaje);
        ir(volver);
      }, "fantasma", "borrar"),
      h("a", { class: "boton fantasma salida", href: volver }, ico("x"), "Salir"))));
  lienzo.append(caja);
  if (!q.preguntas?.length) caja.append(vacio("Este quiz no tiene preguntas", ""));
  else {
    if (q.terminado_en) i = q.preguntas.length;
    pintar();
  }

  // El reloj cuenta desde que abres el simulacro, no desde que se genero.
  let marca = null;
  if (q.minutos && !q.terminado_en) {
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
