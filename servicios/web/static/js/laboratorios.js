// =============================================================
// Laboratorios de un curso: repositorios publicos para practicar los
// puntos del programa. Los busca el agente cuando se le pide y el
// estudiante decide cual se queda (db/init/28_laboratorios.sql).
// =============================================================

import { h, ico, api, agente, enviar, boton, botonAccion, avisar, cambio, recargarVista, vacio, seccion, diaCorto, rutaActual } from "./nucleo.js";
import { bloque } from "./programa.js";

const TIPOS = { laboratorio: "Laboratorio", ejercicios: "Ejercicios", simulador: "Simulador", guia: "Guía paso a paso" };
const AVISO = "Son páginas de otras personas: mira qué trae cada una antes de descargar o ejecutar algo.";

// materia -> { id del trabajo, en que va }. Sobrevive a cambiar de pantalla; al recargar se le pregunta al agente.
const buscando = new Map();

export async function pestanaLaboratorios(c) {
  const [d, activos] = await Promise.all([api(`/cursos/${encodeURIComponent(c.codigo)}/laboratorios`), agente("/generar").catch(() => [])]);
  const t = activos.find((x) => x.clave === `laboratorios:${c.codigo.toUpperCase()}`);
  if (t && !buscando.has(c.codigo)) seguir(c, t);

  const de = (e) => d.laboratorios.filter((l) => l.estado === e);
  const [propuestos, guardados, hechos, descartados] = ["propuesto", "guardado", "hecho", "descartado"].map(de);
  if (!d.programa && !d.temas) {
    return [vacio("Primero, el programa", "Los laboratorios se buscan con los temas de la materia. Pon el PDF del programa en su carpeta, o escríbelo en la pestaña Temas.")];
  }
  if (!d.laboratorios.length) {
    return [vacio(d.busqueda ? "Nada que valga la pena" : "Aún no hay laboratorios",
      "El agente busca en GitHub laboratorios, ejercicios y simuladores sobre los temas de tu programa, lee qué traen y te propone unos pocos. Tarda unos tres minutos y puedes seguir en otra pantalla.",
      accionBuscar(c, d.busqueda ? "Buscar otra vez" : "Buscar laboratorios", "primario")), pie(d.busqueda)];
  }
  return [
    h("div", { class: "fila entre envuelve" }, h("p", { class: "pequeno suave", style: { margin: 0 } }, AVISO), accionBuscar(c, "Buscar más")),
    propuestos.length ? seccion(`Propuestas · ${propuestos.length}`, null, lista(propuestos)) : null,
    guardados.length ? seccion(`Guardados · ${guardados.length}`, null, lista(guardados)) : null,
    hechos.length ? seccion(`Hechos · ${hechos.length}`, null, lista(hechos)) : null,
    descartados.length ? bloque(`laboratorios:${c.codigo}`, false,
      [h("span", { class: "crece" }, "Descartados"), h("span", { class: "pequeno suave" }, descartados.length)], lista(descartados)) : null,
    pie(d.busqueda, d.sin)];
}

const lista = (ls) => h("div", { class: "lista" }, ls.map(fila));

const mover = (l, estado, texto, clase = "chico fantasma", icono = null) => botonAccion(texto, async () => {
  avisar((await enviar(`/laboratorios/${l.id}`, { estado }, "PUT")).mensaje);
  cambio();
}, clase, icono);

function fila(l) {
  const botones = {
    propuesto: [mover(l, "guardado", "Guardar", "chico", "ok"), mover(l, "descartado", "Descartar")],
    guardado: [mover(l, "hecho", "Ya lo hice", "chico", "ok"), mover(l, "descartado", "Quitar")],
    hecho: [mover(l, "guardado", "Lo haré otra vez")],
    descartado: [mover(l, "propuesto", "Recuperar")],
  }[l.estado];
  const sitio = l.url.replace(/^https?:\/\/(www\.)?/i, "").split("/")[0];
  return h("div", { class: "item laboratorio" }, h("div", { class: "crece" },
    h("div", { class: "fila envuelve", style: { gap: "6px 10px" } },
      h("a", { href: /^https?:\/\//i.test(l.url) ? l.url : "#", target: "_blank", rel: "noopener noreferrer", class: "nombre" }, l.titulo, ico("enlace")),
      h("span", { class: "chip" }, TIPOS[l.tipo] || l.tipo),
      h("span", { class: "pequeno tenue" }, [sitio, l.cambiado_en && `último cambio en ${l.cambiado_en.slice(0, 4)}`].filter(Boolean).join(" · "))),
    h("p", l.practica),
    l.motivo ? h("p", { class: "suave" }, l.motivo) : null,
    h("dl", dato("Temas", l.puntos.join(", ")), dato("Necesitas", l.necesita),
      /^https?:\/\//i.test(l.pagina || "") ? dato("Página", h("a", { href: l.pagina, target: "_blank", rel: "noopener noreferrer" }, l.pagina.replace(/^https?:\/\/|\/$/g, ""))) : null, dato("Ojo", l.avisos.join(" ")))),
  h("div", { class: "fila" }, botones));
}

const dato = (nombre, texto) => (texto ? h("div", h("dt", nombre), h("dd", texto)) : null);

const pie = (b, sin = []) => (b ? h("details", { class: "pequeno suave", style: { marginTop: "18px" } },
  h("summary", `Última búsqueda: ${diaCorto(b.fecha)}, ${b.leidos} repositorios leídos`,
    b.sospechosos ? ` y ${b.sospechosos === 1 ? "uno descartado por sospechoso" : `${b.sospechosos} descartados por sospechosos`}` : ""),
  sin.length ? h("p", h("b", "Puntos del programa sin nada: "), sin.join(", "), ".") : null,
  h("p", "Lo único que se le envió a GitHub: ", b.consultas.join(", ") || "nada", ".")) : null);

// ---------- buscar ----------

function accionBuscar(c, texto, clase = "") {
  const t = buscando.get(c.codigo);
  if (t) return h("div", { class: "fila", role: "status", "data-busca": c.codigo }, h("span", { class: "girando", "aria-hidden": "true" }), h("span", t.paso));
  return boton(texto, async (e) => {
    const b = e.currentTarget;
    b.disabled = true;
    try {
      seguir(c, await agente("/generar/laboratorios", { metodo: "POST", cuerpo: { materia: c.codigo } }));
      b.replaceWith(accionBuscar(c, texto, clase));
    } catch (x) {
      b.disabled = false;
      avisar(x.message, true);
    }
  }, clase, "buscar");
}

async function seguir(c, t) {
  const yo = { paso: t.paso || "Empezando…" };
  buscando.set(c.codigo, yo);
  const enPantalla = () => {
    const p = rutaActual().partes;
    return p[0] === "cursos" && p[1] === c.codigo && p[2] === "laboratorios";
  };
  let caidas = 0;
  try {
    for (let i = 0; i < 240; i++) {
      await new Promise((r) => setTimeout(r, 2500));
      let e;
      try {
        e = await agente(`/generar/${t.id}`);
        caidas = 0;
      } catch (x) {                      // un corte de red no es el fin de la busqueda
        if (++caidas > 4) throw x;
        continue;
      }
      if (e.estado === "listo") {
        avisar(e.resultado.mensaje || "Búsqueda terminada.");
        return;
      }
      if (e.estado === "error") throw new Error(`No pude buscar: ${e.error || ""}`);
      yo.paso = e.paso || (e.estado === "en_cola" ? "En espera…" : yo.paso);
      const s = document.querySelector(`[data-busca="${CSS.escape(c.codigo)}"] span:last-child`);
      if (s && s.textContent !== yo.paso) s.textContent = yo.paso;
    }
    throw new Error("La búsqueda tardó demasiado.");
  } catch (e) {
    avisar(e.message, true);
  } finally {
    buscando.delete(c.codigo);
    if (enPantalla()) recargarVista();
  }
}
