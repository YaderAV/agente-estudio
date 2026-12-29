// =============================================================
// El ciclo de estudio: entender, resolver, mezclar, simular y corregir.
//
// En ingenieria se aprende resolviendo, y el orden importa: un ejemplo
// resuelto mientras el tema es nuevo, despues problemas sin mirar, despues
// mezclados. Las fuentes estan en docs/interfaz.md; por donde va cada
// materia lo dice la base (ruta_de_estudio, db/init/27_ciclo_estudio.sql).
// =============================================================

import { h, ico, api, enviar, boton, botonAccion, chipMateria, vacio, seccion, insignia, md, vaciar, ir, archivoDe } from "./nucleo.js";
import { abrirQuiz, generarQuiz } from "./acciones.js";

const n = (x, uno, varios) => `${x} ${x === 1 ? uno : varios}`;

async function delBanco(c, pedido, desde) {
  const r = await enviar("/practica/banco", { materia: c.codigo, ...pedido });
  if (!r.ok) throw new Error(r.error);
  abrirQuiz(r.id, desde);
}

// ya: ese paso ya rindio lo suyo. puede: hay con que hacerlo. dice: por que toca hoy.
const PASOS = {
  entiende: { icono: "ojo", nombre: "Entiende", que: "Estudia un problema ya resuelto, paso a paso.",
    porque: "Con un tema nuevo se aprende más estudiando la solución que atascándose, pero solo si te explicas cada paso.",
    ya: (c) => 3 * c.recuerda >= c.vistos && c.vistos > 0, puede: (c) => c.ejemplos > 0, no: "Todavía no hay problemas resueltos de esta materia.",
    dice: (c) => `Tienes ${n(c.vistos - c.recuerda, "tema", "temas")} sin practicar. Empieza por un problema resuelto.`, boton: "Ver un ejemplo",
    al: (c) => ir(`#/ejemplo/${c.codigo}`) },
  resuelve: { icono: "papel", nombre: "Resuelve", que: "Haz problemas en papel, sin mirar la solución.",
    porque: "Leer la solución se siente como saberla. Resolver sin mirar muestra lo que falta, y es lo que pide el parcial.",
    ya: (c) => 2 * c.aplica >= c.vistos && c.vistos > 0, puede: () => true,
    dice: (c) => (c.recuerda ? `Recuerdas ${n(c.recuerda, "tema", "temas")}; ahora aplícalos en problemas.` : "Toca resolver, sin mirar los apuntes."), boton: "Resolver",
    al: (c) => (c.problemas ? delBanco(c, { problemas: true, cuantos: 3 }) : generarQuiz({ tipo: "quiz", materia: c.codigo })) },
  mezcla: { icono: "rayo", nombre: "Mezcla", que: "Ejercicios de varios temas, revueltos.",
    porque: "En el parcial nadie te dice de qué tema es cada punto. Mezclar enseña a reconocerlo; se siente más difícil y se aprende más.",
    ya: () => false, puede: () => true,
    dice: () => "Vas bien: ahora mezcla temas para aprender a reconocer cuál es cuál.", boton: "Mezclar temas",
    al: (c) => (c.practicables ? delBanco(c, { cuantos: 8 }) : generarQuiz({ tipo: "quiz", materia: c.codigo })) },
  simula: { icono: "reloj", nombre: "Simula", que: "Un simulacro con reloj, como el parcial.",
    porque: "Al final conviene practicar en las mismas condiciones: con tiempo, sin apuntes y sin saber cómo vas.",
    ya: (c) => Boolean(c.simulacro) && c.dias != null, puede: (c) => c.vistos > 0, no: "Hace falta cargar alguna clase.",
    dice: (c) => `${c.examen} ${c.dias === 0 ? "es hoy" : c.dias === 1 ? "es mañana" : `es en ${c.dias} días`}. Hazlo como si fuera el de verdad.`, boton: "Hacer un simulacro",
    al: (c) => generarQuiz({ tipo: "simulacro", materia: c.codigo }) },
  corrige: { icono: "editar", nombre: "Corrige", que: "Repite lo que fallaste, otro día.",
    porque: "Un error corregido el mismo día dice que leíste la respuesta. Días después dice que la aprendiste.",
    ya: () => false, puede: (c) => c.errores > 0, no: "No tienes errores de otros días por corregir.",
    dice: (c) => `${c.errores === 1 ? "Hay un error" : `Hay ${c.errores} errores`} de otros días por repetir.`, boton: "Corregir",
    al: (c) => generarQuiz({ tipo: "flojos", materia: c.codigo }) },
};

function materia(c) {
  const toca = PASOS[c.toca];
  return h("div", { class: "tarjeta ciclo" },
    h("div", { class: "fila" }, insignia(c.nombre, c.color),
      h("div", { class: "crece" }, h("a", { class: "titulo corta", href: `#/cursos/${c.codigo}` }, c.nombre), h("div", { class: "pequeno suave" }, toca.dice(c))),
      botonAccion(toca.boton, () => toca.al(c), "", toca.icono)),
    h("ol", { class: "vias", "aria-label": `Pasos de ${c.nombre}` }, Object.entries(PASOS).map(([id, p]) => {
      const es = id === c.toca, puede = p.puede(c), ya = !es && p.ya(c);
      const b = botonAccion(p.nombre, () => p.al(c), "via");
      b.className = "via";
      b.prepend(h("i", ico(ya ? "ok" : p.icono)));
      b.disabled = !puede;
      b.title = puede ? p.que : p.no;
      if (es) b.setAttribute("aria-current", "step");
      if (id === "corrige" && c.errores) b.append(h("span", { class: "cuenta" }, c.errores));
      return h("li", { class: es ? "va" : ya ? "ya" : "" }, b);
    })));
}

export function rutaMaterias(ruta) {
  if (!ruta.length) return null;
  return seccion("Por dónde va cada materia", null, h("div", { class: "materias-ciclo" }, ruta.map(materia)),
    h("details", { class: "mas-detalle" }, h("summary", "Por qué en este orden"),
      h("ol", { class: "porques" }, Object.values(PASOS).map((p) => h("li", h("b", `${p.nombre}. `), p.porque)))));
}

// ---------- un problema resuelto, paso a paso ----------

// Los renglones de la solucion, en pasos. Un encabezado ("Relaciones:") va con
// su lista; si asi salen menos de tres pasos, cada punto es uno. Un bloque de
// codigo largo (una consulta SQL) se parte donde empieza cada clausula, y
// nunca salen mas de ocho.
export function pasosDe(solucion) {
  const trozos = [];
  for (const t of String(solucion || "").trim().match(/```[^\n]*\n[\s\S]*?(?:```|$)|(?:\|[^\n]*(?:\n|$))+|[^\n]+/g) || []) {
    if (!t.startsWith("```")) { trozos.push(t.trim()); continue; }
    const [, clase, dentro] = t.match(/^```([^\n]*)\n([\s\S]*?)(?:```)?$/) || [null, "", t];
    const partes = dentro.replace(/\s+$/, "").split(/\n(?=[^\s)])/);
    const juntas = partes.length > 1 && dentro.split("\n").length > 3 ? partes : [dentro.replace(/\s+$/, "")];
    trozos.push(...juntas.map((x) => "```" + clase + "\n" + x + "\n```"));
  }
  const punto = (t) => /^([-*•]|\d+[.)])\s/.test(t);
  const juntar = (conLista) => {
    const pasos = [];
    let lista = false;                             // dentro de la lista de un encabezado
    for (const t of trozos.filter(Boolean)) {
      const antes = pasos.at(-1), sigue = antes && !antes.endsWith("```");
      if (sigue && (antes.endsWith(":") || (lista && punto(t)) || (antes.length < 28 && !punto(antes)))) {
        lista = conLista && punto(t);
        pasos[pasos.length - 1] += "\n" + t;
      } else {
        lista = false;
        pasos.push(t);
      }
    }
    return pasos;
  };
  const porTitulo = juntar(true), pasos = porTitulo.length >= 3 ? porTitulo : juntar(false);
  while (pasos.length > 8) {                       // se unen los dos vecinos mas cortos
    let k = 0;
    for (let i = 1; i < pasos.length - 1; i++) if ((pasos[i] + pasos[i + 1]).length < (pasos[k] + pasos[k + 1]).length) k = i;
    pasos.splice(k, 2, pasos[k] + "\n" + pasos[k + 1]);
  }
  return pasos;
}

const vistos = {};                                 // por materia, los de esta visita: "Otro ejemplo" no repite

export async function ejemplo(lienzo, r) {
  const codigo = r.partes[1], tema = r.q.get("tema"), clave = `${codigo}|${tema || ""}`;
  const e = await api(`/practica/ejemplo?${new URLSearchParams([["materia", codigo], ...(tema ? [["tema", tema]] : []), ...(vistos[clave] || []).map((x) => ["sin", x])])}`);
  if (!e.ok) {
    const habia = vistos[clave]?.length;
    vistos[clave] = [];
    lienzo.append(vacio(habia ? "Ya viste todos los ejemplos" : "No hay ejemplos", e.error,
      habia ? boton("Empezar otra vez", () => window.dispatchEvent(new Event("panel:recargar")), "primario", "recargar") : h("a", { class: "boton primario", href: "#/estudio" }, "Volver a Estudio")));
    return {};
  }
  const pasos = pasosDe(e.solucion), lista = h("ol", { class: "pasos-ejemplo" }), pie = h("div", { class: "naipe sin-alto sigue-paso" });
  let van = 0;

  const pintar = () => {
    if (van < pasos.length) {
      vaciar(pie, h("div", h("b", van ? "¿Qué sigue, y por qué?" : "¿Por dónde empezarías?"),
        h("p", { class: "suave" }, van ? "Dilo en voz alta o anótalo antes de mirar." : "Piensa qué te piden y qué datos tienes. Después compara.")),
      boton(pasos.length === 1 ? "Ver la solución" : `Ver el paso ${van + 1} de ${pasos.length}`, avanzar, "primario", "ojo"));
      return;
    }
    vaciar(pie, h("div", h("b", e.parecidos ? "Ahora tú, sin mirar" : "Ciérralo con tus palabras"),
      h("p", { class: "suave" }, e.parecidos ? `Haz uno parecido en papel. Hay ${n(e.parecidos, "problema", "problemas")} más de este tema.` : "Di qué idea resolvió este problema y cuándo la usarías otra vez.")),
    h("div", { class: "fila envuelve" },
      e.parecidos ? botonAccion("Hacer uno parecido", () => delBanco({ codigo }, { tema: e.tema_id, problemas: true, cuantos: 1, sin: e.id }, "#/estudio"), "primario", "papel") : null,
      boton("Otro ejemplo", () => { (vistos[clave] ||= []).push(e.id); window.dispatchEvent(new Event("panel:recargar")); }, e.parecidos ? "" : "primario", "recargar")));
  };
  function avanzar() {
    lista.append(h("li", { class: "llega" }, h("div", { class: "enunciado" }, md(pasos[van]))));
    van++;
    pintar();
    pie.querySelector("button")?.focus({ preventScroll: true });
    pie.scrollIntoView({ block: "nearest", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
  }

  const href = e.fuente_material ? archivoDe(e.fuente_material) + (e.fuente_pagina ? `#page=${e.fuente_pagina}` : "") : null;
  lienzo.append(
    h("div", { class: "cabecera" }, h("div", h("h1", "Un problema resuelto"),
      h("div", { class: "fila envuelve sub", style: { gap: "6px" } }, chipMateria(e.codigo, e.color), h("span", { class: "chip" }, e.tema)))),
    h("div", { class: "repaso" },
      h("div", { class: "naipe sin-alto", color: e.color }, h("div", { class: "enunciado" }, md(e.enunciado)),
        h("p", { class: "pequeno suave" }, "De: ", href ? h("a", { href, target: "_blank", rel: "noopener noreferrer" }, e.fuente) : e.fuente,
          e.solucion_de === "modelo" ? ". La solución la escribió un modelo: si algo no te cuadra, pregúntale al profesor." : null)),
      lista, pie));
  pintar();
  return { fijo: true };
}
