// =============================================================
// Pestana "Prerrequisitos" de un curso: el grafo de Neo4j, dibujado.
//
// Cada flecha va de un prerrequisito al tema que lo necesita: lo mas
// basico queda a la izquierda. El tamano del punto es el PageRank (cuanto
// sostiene ese tema) y el color, su bloque de estudio (Louvain). Clic en
// un tema: se resalta todo lo que hay que entender antes y abajo sale su
// ruta de aprendizaje, con los dias que lleva cada tema sin repasarse.
//
// Sin librerias: SVG creado con createElementNS y el texto siempre como
// texto (la regla de nucleo.js: nada entra como HTML).
// =============================================================

import { h, api, vacio, seccion, chipMateria, estado } from "./nucleo.js";

const NS = "http://www.w3.org/2000/svg";
const COL = 236, ANCHO = 204, FILA = 32, ALTO = 24, MARGEN = 18;
const TONOS = [24, 210, 140, 280, 45, 330, 180, 95, 0, 250];

export function s(etiqueta, attrs = {}, ...hijos) {
  const el = document.createElementNS(NS, etiqueta);
  for (const [k, v] of Object.entries(attrs)) if (v != null) el.setAttribute(k, v);
  for (const x of hijos.flat(Infinity)) if (x != null) el.append(x instanceof Node ? x : document.createTextNode(String(x)));
  return el;
}

const recorta = (t, n = 28) => (t.length > n ? t.slice(0, n - 1) + "…" : t);
const tono = (bloque) => (bloque == null ? null : TONOS[bloque % TONOS.length]);

// Nivel = largo del camino mas largo hacia un tema base (sin prerrequisitos).
function niveles(nodos, requiere) {
  const nivel = new Map();
  const calcular = (id, pila) => {
    if (nivel.has(id)) return nivel.get(id);
    if (pila.has(id)) return 0;                       // no deberia pasar: el grafo es aciclico
    pila.add(id);
    const ps = requiere.get(id) || [];
    const v = ps.length ? 1 + Math.max(...ps.map((p) => calcular(p, pila))) : 0;
    pila.delete(id);
    nivel.set(id, v);
    return v;
  };
  for (const n of nodos) calcular(n.id, new Set());
  return nivel;
}

function ancestros(id, requiere, acc = new Set()) {
  for (const p of requiere.get(id) || []) {
    if (!acc.has(p)) {
      acc.add(p);
      ancestros(p, requiere, acc);
    }
  }
  return acc;
}

export async function pestanaPrerrequisitos(c) {
  let m, clave;
  try {
    [m, clave] = await Promise.all([
      api(`/grafo/mapa?materia=${encodeURIComponent(c.codigo)}`),
      api(`/grafo/clave?materia=${encodeURIComponent(c.codigo)}&limite=6`),
    ]);
  } catch (e) {
    return vacio("El grafo no responde", e.message);
  }
  if (!m.aristas.length) {
    return vacio("Sin prerrequisitos", "Carga el grafo con: docker compose run --rm cli grafo cargar");
  }

  const porId = new Map(m.nodos.map((n) => [n.id, n]));
  const requiere = new Map(m.nodos.map((n) => [n.id, []]));
  for (const e of m.aristas) requiere.get(e.a)?.push(e.b);
  const nivel = niveles(m.nodos, requiere);

  // Columnas por nivel; dentro de cada una, cerca de sus prerrequisitos.
  const columnas = [];
  for (const n of m.nodos) (columnas[nivel.get(n.id)] ||= []).push(n);
  const fila = new Map();
  columnas.forEach((col) => {
    const centro = (n) => {
      const ps = (requiere.get(n.id) || []).filter((p) => fila.has(p));
      return ps.length ? ps.reduce((a, p) => a + fila.get(p), 0) / ps.length : Infinity;
    };
    col.sort((a, b) => centro(a) - centro(b) || a.tema.localeCompare(b.tema));
    col.forEach((n, i) => fila.set(n.id, i));
  });
  const xy = (id) => [MARGEN + nivel.get(id) * COL, MARGEN + fila.get(id) * FILA];
  const W = MARGEN * 2 + (columnas.length - 1) * COL + ANCHO;
  const H = MARGEN * 2 + Math.max(...columnas.map((c) => c.length)) * FILA;
  const maxPr = Math.max(...m.nodos.map((n) => n.puntaje), 0.001);

  const aristas = m.aristas.map((e) => {
    const [xb, yb] = xy(e.b), [xa, ya] = xy(e.a);
    const x1 = xb + ANCHO, y1 = yb + ALTO / 2, x2 = xa, y2 = ya + ALTO / 2, dx = Math.max(30, (x2 - x1) / 2);
    const p = s("path", { class: "arista", d: `M${x1},${y1} C${x1 + dx},${y1} ${x2 - dx},${y2} ${x2},${y2}`,
                          "marker-end": "url(#flecha)" },
      s("title", {}, `${porId.get(e.a).tema} necesita ${porId.get(e.b).tema}${e.por_que ? ": " + e.por_que : ""}` +
                     (e.fuente && e.fuente !== "semilla" ? ` (lo propuso: ${e.fuente})` : "")));
    p.dataset.a = e.a;
    p.dataset.b = e.b;
    return p;
  });

  const nodos = m.nodos.map((n) => {
    const [x, y] = xy(n.id);
    const ajena = n.materia !== c.codigo, t = tono(n.bloque);
    const r = 3 + 8 * Math.sqrt(n.puntaje / maxPr);
    const g = s("g", { class: "nodo" + (ajena ? " ajeno" : "") + (n.revisado ? "" : " pendiente"),
                       transform: `translate(${x},${y})`, tabindex: 0 },
      s("title", {}, `${n.tema} (${n.materia})\nPageRank ${n.puntaje}` + (n.revisado ? "" : "\nPendiente: sin prerrequisitos revisados")),
      s("rect", { width: ANCHO, height: ALTO, rx: 6,
                  style: ajena || t == null ? null : `fill: hsl(${t} 65% 50% / .13); stroke: hsl(${t} 55% 45%)` }),
      s("circle", { cx: 12, cy: ALTO / 2, r: Math.min(r, 10),
                    style: ajena || t == null ? null : `fill: hsl(${t} 60% 45%)` }),
      s("text", { x: 26, y: ALTO / 2 + 4 }, (ajena ? `${n.materia} · ` : "") + recorta(n.tema, ajena ? 20 : 28)));
    g.dataset.id = n.id;
    return g;
  });

  const svg = s("svg", { class: "grafo", width: W, height: H, viewBox: `0 0 ${W} ${H}`, role: "img",
                         "aria-label": `Prerrequisitos de ${c.materia}: ${m.nodos.length} temas, ${m.aristas.length} relaciones` },
    s("defs", {}, s("marker", { id: "flecha", viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 6, markerHeight: 6, orient: "auto-start-reverse" },
      s("path", { d: "M0,0 L10,5 L0,10 z", class: "punta" }))),
    s("g", {}, aristas), s("g", {}, nodos));

  const detalle = h("div", { class: "grafo-detalle" },
    h("p", { class: "suave pequeno" }, "Toca un tema para ver todo lo que hay que entender antes."));

  let elegido = null;
  const limpiar = () => {
    elegido = null;
    svg.classList.remove("enfocado");
    for (const el of svg.querySelectorAll(".activo")) el.classList.remove("activo");
  };
  const elegir = async (id) => {
    if (elegido === id) return limpiar();
    limpiar();
    elegido = id;
    const ruta = ancestros(id, requiere);
    ruta.add(id);
    svg.classList.add("enfocado");
    for (const g of nodos) if (ruta.has(g.dataset.id)) g.classList.add("activo");
    for (const p of aristas) if (ruta.has(p.dataset.a) && ruta.has(p.dataset.b)) p.classList.add("activo");
    detalle.replaceChildren(h("p", { class: "suave" }, "Cargando la ruta…"));
    try {
      const r = await api(`/grafo/ruta?tema=${encodeURIComponent(id)}`);
      if (elegido !== id) return;
      detalle.replaceChildren(
        h("h3", { style: { margin: "0 0 6px" } }, `Ruta hacia «${r.tema}»`),
        r.ruta.length
          ? h("ol", { class: "grafo-ruta" }, r.ruta.map((p) => h("li",
              h("span", { class: "titulo" }, p.tema), " ",
              p.materia !== c.codigo ? chipMateria(p.materia, estado.porCodigo[p.materia]?.color) : null,
              p.dias_sin_repasar != null ? h("span", { class: "tenue pequeno" }, ` · sin repasar hace ${p.dias_sin_repasar} d`) : null,
              p.directo && p.por_que ? h("div", { class: "pequeno suave" }, p.por_que) : null)))
          : h("p", { class: "suave" }, r.revisado ? "Es un tema base: no necesita nada antes." : "Aún no se le han buscado prerrequisitos."),
        r.desbloquea.length ? h("p", { class: "pequeno suave" }, "Después se puede ver: " + r.desbloquea.map((d) => d.tema).join(", ")) : null);
    } catch (e) {
      detalle.replaceChildren(h("p", { class: "suave" }, e.message));
    }
  };
  for (const g of nodos) {
    g.addEventListener("click", (ev) => { ev.stopPropagation(); elegir(g.dataset.id); });
    g.addEventListener("keydown", (ev) => { if (ev.key === "Enter") elegir(g.dataset.id); });
  }
  svg.addEventListener("click", limpiar);

  // Bloques de estudio de esta materia (los colores del grafo).
  const bloques = new Map();
  for (const n of m.nodos) if (n.materia === c.codigo && n.bloque != null) (bloques.get(n.bloque) || bloques.set(n.bloque, []).get(n.bloque)).push(n);
  const listaBloques = [...bloques.entries()].filter(([, ns]) => ns.length > 1).sort((a, b) => b[1].length - a[1].length);

  return [
    h("p", { class: "suave" }, "Cada flecha va de un prerrequisito al tema que lo necesita: lo más básico queda a la izquierda. ",
      "El tamaño del punto es cuánto sostiene ese tema (PageRank) y el color, su bloque de estudio (Louvain). ",
      `${m.nodos.length} temas y ${m.aristas.length} relaciones, guardadas en Neo4j.`),
    clave.temas?.length ? h("div", { class: "fila envuelve", style: { gap: "6px", margin: "4px 0 12px" } },
      h("span", { class: "pequeno suave" }, "Temas clave:"),
      clave.temas.map((t) => h("button", { class: "chip clic", onclick: () => elegir(t.id) }, `${t.tema} · sostiene ${t.sostiene}`))) : null,
    h("div", { class: "grafo-lienzo" }, svg),
    detalle,
    listaBloques.length ? seccion("Bloques de estudio", null,
      h("p", { class: "pequeno suave" }, "Temas muy conectados entre sí: conviene estudiarlos juntos."),
      h("div", { class: "lista" }, listaBloques.map(([b, ns]) => h("div", { class: "item" },
        h("span", { class: "muestra", style: { background: `hsl(${tono(b)} 60% 45%)` } }),
        h("div", { class: "crece" }, h("div", { class: "meta" }, ns.map((n) => n.tema).sort().join(" · "))))))) : null,
  ];
}
