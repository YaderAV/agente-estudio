// =============================================================
// El mundo de una materia: un archipielago. Cada nivel es una isla y
// cada tema una planta que crece con las pruebas que ganas:
//
//   nada ganado   la semilla en su parcela
//   una prueba    un brote          dos pruebas   un arbolito
//   tres pruebas  un arbol          dominado      dorado, con su corona
//   agrietado     marchito, con la corona caida
//
// Las tres piedras de la parcela dicen cuales pruebas van (lo recuerdo,
// lo explico, lo aplico). En el centro, un faro: es el reto final, y se
// enciende al superarlo. Los datos y las fichas son los del mapa plano.
// =============================================================

import * as T from "../lib/tres.js";
import { h, boton, dialogo, minutosDelDia } from "../nucleo.js";
import { cargar, paso, creias, reglas, verTema, abrirReto, comoVa, ganadas, listoParaCorona, son } from "../mapa.js";
import {
  azar, mat, mezclar, caja, cil, cono, bola, roca, mata, en, grupo, suelto, fundir, ponerCielo, mar, palmera, arbusto, flor, farol, letrero, corona,
  reloj, SOL, ORO,
} from "./piezas.js";

const ALTO = 0.95, PLAYA = 2.6;               // altura del pasto y ancho de la playa

// ---------- donde va cada cosa ----------

const borde = (i, a) => i.R * (1 + 0.035 * Math.sin(a * 3 + i.x) + 0.025 * Math.sin(a * 5 + i.z));   // igual que en el mar (piezas.js)

function disponer(m) {
  const islas = [];
  let x = 0, z = 0;
  m.niveles.forEach((n, k) => {
    const c = n.temas.length, aro = c ? Math.max(5.2, (c * 3.15 + 7) / (2 * Math.PI)) : 0, R = c ? aro + 2.5 : 5.2;
    const antes = islas.at(-1);
    if (antes) {
      const g = 0.85 * Math.sin(k * 1.35 + 0.4), d = antes.R + R + 2 * PLAYA + 3.4;
      x = antes.x + Math.cos(g) * d;
      z = antes.z + Math.sin(g) * d;
    }
    islas.push({ n, k, x, z, R, aro, temas: [] });
  });
  islas.forEach((i, k) => {
    const hacia = (o) => Math.atan2(o.z - i.z, o.x - i.x);
    i.sale = islas[k + 1] ? hacia(islas[k + 1]) : null;
    i.entra = k ? hacia(islas[k - 1]) : (i.sale ?? 0) + Math.PI;
    i.llegada = { x: i.x + Math.cos(i.entra) * (i.R - 0.6), z: i.z + Math.sin(i.entra) * (i.R - 0.6), giro: Math.atan2(-Math.cos(i.entra), -Math.sin(i.entra)) };
    // Los temas rodean el faro y dejan libre el paso de los puentes.
    const c = i.n.temas.length;
    if (!c) return;
    const libre = 2.5 / i.aro, dos = 2 * Math.PI, vuelta = (a) => ((a % dos) + dos) % dos;
    const tramos = i.sale == null ? [[i.entra + libre, dos - 2 * libre]] : (() => {
      const a = vuelta(i.sale - i.entra);
      return [[i.entra + libre, a - 2 * libre], [i.sale + libre, dos - a - 2 * libre]].filter(([, l]) => l > 0);
    })();
    const total = tramos.reduce((s, [, l]) => s + l, 0);
    i.n.temas.forEach((t, j) => {
      let l = ((j + 0.5) / c) * total, q = 0;
      while (q < tramos.length - 1 && l > tramos[q][1]) l -= tramos[q++][1];
      const a = tramos[q][0] + l;
      i.temas.push({ t, a, numero: `${i.n.numero}.${j + 1}`, x: i.x + Math.cos(a) * i.aro, z: i.z + Math.sin(a) * i.aro });
    });
  });
  return islas;
}

const suave = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
function alturaIsla(i, d, a) {
  const b = borde(i, a);
  return d < b ? ALTO + 0.12 * (1 - d / b) : ALTO - suave(b - 0.2, b + PLAYA, d) * (ALTO + 0.45);
}

// ---------- la isla ----------

function terreno(i, verdor) {
  const r = azar(`isla${i.k}`), S = 60, radios = [0];
  while (radios.at(-1) < 1) radios.push(Math.min(1, radios.at(-1) + 0.85 / i.R));
  const pos = [], col = [], c = new T.Color(), camino = i.aro - 2.1;
  const punto = (k, s) => {
    const a = (s / S) * Math.PI * 2, f = radios[Math.min(k, radios.length - 1)], b = borde(i, a);
    const d = k < radios.length ? f * b : b + (k - radios.length + 1) * (PLAYA + 0.9) / 4;
    return [Math.cos(a) * d, alturaIsla(i, d, a) + (k && k < radios.length - 1 ? Math.sin(a * 7 + d * 2.1) * 0.035 : 0), Math.sin(a) * d];
  };
  const seco = ["#cdbf7d", "#c4b672"], vivo = ["#7fce66", "#6fc25c"], n = radios.length + 4;
  const cara = (...ps) => {
    const x = (ps[0][0] + ps[1][0] + ps[2][0]) / 3, z = (ps[0][2] + ps[1][2] + ps[2][2]) / 3, d = Math.hypot(x, z), b = borde(i, Math.atan2(z, x));
    if (d > b - 0.75 + r() * 0.5) c.set(r() > 0.5 ? "#f3dfae" : "#eed69f");
    else if (i.aro && (Math.abs(d - camino) < 0.95 || (d > camino && [i.entra, i.sale].some((a) => a != null && Math.abs(Math.sin(Math.atan2(z, x) - a)) * d < 0.95 && Math.cos(Math.atan2(z, x) - a) > 0)))) c.set(r() > 0.5 ? "#e6cb94" : "#dfc188");
    else c.set(seco[r() > 0.5 ? 0 : 1]).lerp(new T.Color(vivo[r() > 0.5 ? 0 : 1]), 0.35 + 0.65 * verdor).offsetHSL(0, 0, (r() - 0.5) * 0.03);
    for (const p of ps) { pos.push(...p); col.push(c.r, c.g, c.b); }
  };
  for (let k = 0; k < n - 1; k++) for (let s = 0; s < S; s++) {
    const a = punto(k, s), b = punto(k, s + 1), e = punto(k + 1, s), f = punto(k + 1, s + 1);
    if (k) cara(a, b, e);
    cara(b, f, e);
  }
  const g = new T.BufferGeometry();
  g.setAttribute("position", new T.Float32BufferAttribute(pos, 3));
  g.setAttribute("color", new T.Float32BufferAttribute(col, 3));
  g.computeVertexNormals();
  const o = suelto(new T.Mesh(g, PISO));
  o.receiveShadow = true;
  o.position.set(i.x, 0, i.z);
  return o;
}
const PISO = new T.MeshStandardMaterial({ vertexColors: true, flatShading: true, roughness: 0.95 });

// ---------- las plantas ----------

// Cada isla tiene su especie, para que no se vean iguales.
function copa(especie, alto, hoja, hoja2, r, op) {
  const g = new T.Group(), o = { plano: true, viento: 0.035, ...op };
  if (especie === 0) for (const [x, y, z, k] of [[0, 0, 0, 0.82], [0.5, -0.22, 0.16, 0.55], [-0.46, -0.16, 0.22, 0.58], [0.05, -0.2, -0.5, 0.56], [0.08, 0.5, 0, 0.5]]) g.add(en(mata(k, r() > 0.45 ? hoja : hoja2, o), x, alto + y, z, r() * 3));
  if (especie === 1) for (let i = 0; i < 4; i++) g.add(en(cono(0.95 - i * 0.2, 0.86, i % 2 ? hoja2 : hoja, 9, o), 0, alto - 0.5 + i * 0.48, 0, r()));
  if (especie === 2) for (const [x, y, z, k] of [[0, 0.1, 0, 1.05], [0.72, -0.12, 0.2, 0.6], [-0.7, -0.08, -0.16, 0.64], [0.05, -0.1, 0.72, 0.52]]) { const q = en(mata(k, r() > 0.45 ? hoja : hoja2, o), x, alto + y, z, r() * 3); q.scale.y = 0.48; g.add(q); }
  if (especie === 3) for (let i = 0; i < 11; i++) { const a = i * 2.4, k = 0.24 + (i / 11) * 0.6; g.add(en(mata(0.36, i % 3 ? hoja : hoja2, o), Math.cos(a) * k, alto + 0.42 - (i / 11) * 0.7, Math.sin(a) * k)); }
  return g;
}
function hojas(n, largo, color, cae = 0) {
  return Array.from({ length: n }, (_, i) => {
    const a = (i / n) * Math.PI * 2, o = bola(largo * 0.5, color, { viento: 0.02 }, 10);
    o.scale.set(1, 0.16, 0.48);
    return en(grupo(en(o, largo * 0.45, 0, 0)), 0, 0, 0, a, 0, 0.5 - cae);
  });
}

function planta(t, especie, color, r) {
  const n = ganadas(t), g = new T.Group(), tierra = n ? "#6b4527" : "#8a6440";
  const hoja = mezclar("#3f9f52", color, 0.12), hoja2 = mezclar("#5cb95c", color, 0.2), tronco = "#8b6040";
  g.add(en(cil(0.88, 1.0, 0.16, tierra, 18), 0, 0.06, 0), en(cil(0.72, 0.8, 0.08, mezclar(tierra, "#000000", 0.14), 16), 0, 0.15, 0));
  // Las piedras miran al faro (hacia -x: la parcela se gira despues).
  ["recuerda", "explica", "aplica"].forEach((k, i) => {
    const a = Math.PI + (i - 1) * 0.62, o = bola(0.15, t[k] ? color : "#a9aba2", t[k] ? { brillo: 0.75, rug: 0.4 } : { rug: 1 }, 10);
    o.scale.y = 0.72;
    g.add(en(o, Math.cos(a) * 1.02, 0.13, Math.sin(a) * 1.02));
  });
  let alto = 0.6;
  if (t.corona === "si") {
    alto = 3.3;
    const oro = { brillo: 0.22, rug: 0.5 };
    g.add(en(cil(0.13, 0.22, 1.9, tronco, 9), 0, 1.0, 0), copa(especie, 2.2, ORO, "#ffb936", r, oro));
  } else if (t.corona) {                      // marchito
    alto = 2.2;
    g.add(en(cil(0.09, 0.19, 1.7, "#7d6a58", 8), 0, 0.9, 0, 0, 0, 0.1));
    for (let i = 0; i < 6; i++) g.add(en(cil(0.02, 0.045, 0.75, "#7d6a58", 6), Math.cos(i * 1.05) * 0.27, 1.6 + (i % 3) * 0.14, Math.sin(i * 1.05) * 0.27, 0, Math.sin(i * 1.05) * 0.9, -Math.cos(i * 1.05) * 0.9));
    for (let i = 0; i < 7; i++) g.add(en(mata(0.17 + r() * 0.1, i % 2 ? "#b98a4e" : "#a06f3f"), Math.cos(i * 0.9) * 0.55, 1.75 + r() * 0.4, Math.sin(i * 0.9) * 0.55), en(mata(0.08, "#b98a4e", { plano: true }), Math.cos(i * 1.9) * 0.7, 0.22, Math.sin(i * 1.9) * 0.7));
    g.add(en(corona("#9a7a4a", { rug: 0.8 }), 0.5, 0.33, 0.42, 0.4, 0.5, 0.45));
  } else if (n === 3) {
    alto = 3;
    g.add(en(cil(0.12, 0.2, 1.75, tronco, 9), 0, 0.95, 0), copa(especie, 2.0, hoja, hoja2, r));
    // Con las tres pruebas da flor, del color de la materia; el dorado es solo del dominio.
    if (especie !== 1) for (let i = 0; i < 9; i++) { const a = i * 2.4, k = 0.62 + (i % 3) * 0.16; g.add(en(mata(0.1, mezclar(color, "#ffffff", 0.25)), Math.cos(a) * k, 1.75 + (i / 9) * 0.75, Math.sin(a) * k)); }
  } else if (n === 2) {
    alto = 1.9;
    g.add(en(cil(0.06, 0.1, 1.0, tronco, 8), 0, 0.65, 0));
    const c = copa(especie, 1.3, hoja, hoja2, r);
    c.scale.setScalar(0.62);
    c.position.y = 0.45;
    g.add(c);
  } else if (n === 1) {
    alto = 1.05;
    g.add(en(cil(0.035, 0.05, 0.6, "#5fae55", 7), 0, 0.45, 0), en(grupo(hojas(3, 0.5, hoja)), 0, 0.72, 0), en(grupo(hojas(2, 0.4, hoja2)), 0, 0.48, 0, 0.9), en(mata(0.11, color), 0, 0.82, 0));
  } else if (t.fallo) {                       // lo fallo: un brote caido
    alto = 0.8;
    g.add(en(cil(0.03, 0.04, 0.45, "#a9824a", 7), 0.05, 0.36, 0, 0, 0, -0.35), en(grupo(hojas(3, 0.42, "#cf7a55", 0.9)), 0.13, 0.56, 0));
  } else if (t.por) {                         // quiza ya lo sabe: un brote de luz
    alto = 0.8;
    g.add(en(cil(0.025, 0.035, 0.36, mezclar(color, "#ffffff", 0.5), 7, { brillo: 0.6 }), 0, 0.35, 0), en(grupo(hojas(2, 0.36, mezclar(color, "#ffffff", 0.45))), 0, 0.52, 0));
  } else {                                    // la semilla
    const s = en(bola(0.17, "#c79a5e", { rug: 0.6 }, 12), 0, 0.27, 0, 0, 0, 0.3);
    s.scale.set(0.8, 1.15, 0.8);
    g.add(s, en(cil(0.022, 0.022, 0.55, "#a67c4e", 6), 0.42, 0.42, 0.3), en(caja(0.3, 0.2, 0.03, "#f4e6c4", 0.02), 0.42, 0.62, 0.32, 0.5));
  }
  return { g, alto };
}

// ---------- el faro ----------

function faro(n, color, noche) {
  const g = new T.Group(), { en: ya, abre } = n.reto;
  for (let i = 0; i < 9; i++) g.add(en(roca(0.4 + (i % 3) * 0.12, i % 2 ? "#9a988e" : "#b0ada1"), Math.cos(i * 0.7) * 1.28, 0.16, Math.sin(i * 0.7) * 1.28, i));
  g.add(en(cil(1.18, 1.32, 0.5, "#c9c4b4", 24), 0, 0.28, 0));
  const vivo = ya || abre ? 0 : 0.42;         // cerrado se ve apagado
  for (let i = 0; i < 5; i++) { const a = 0.98 - i * 0.09, b = 0.98 - (i + 1) * 0.09; g.add(en(cil(b, a, 0.86, mezclar(i % 2 ? color : "#fffaf0", "#8d918a", vivo), 24), 0, 0.95 + i * 0.86, 0)); }
  g.add(en(cil(0.82, 0.62, 0.16, "#4a5a55", 24), 0, 4.88, 0), en(cil(0.4, 0.4, 0.62, ya ? "#fff2b8" : "#c9d6d2", 16, ya ? { brillo: 2.3 } : { rug: 0.2 }), 0, 5.25, 0), en(cono(0.62, 0.55, mezclar(color, "#17302b", 0.25), 20), 0, 5.84, 0), en(bola(0.09, SOL), 0, 6.15, 0));
  for (let i = 0; i < 8; i++) g.add(en(cil(0.025, 0.025, 0.4, "#4a5a55", 5), Math.cos(i * 0.785) * 0.74, 5.12, Math.sin(i * 0.785) * 0.74));
  g.add(en(caja(0.12, 1.2, 0.72, "#5d3d24", 0.05), -0.98, 0.98, 0), en(caja(0.1, 0.98, 0.54, abre && !ya ? "#ffd98a" : "#7a5230", 0.04, { brillo: abre && !ya ? 1.6 : 0 }), -1.03, 0.94, 0), en(caja(0.08, 0.34, 0.26, ya || noche ? "#ffe2a0" : "#5d6f6a", 0.03, { brillo: ya ? 1.4 : 0 }), -0.82, 2.6, 0));
  let haces = null;
  if (ya) {
    haces = suelto(new T.Group());
    for (const s of [0, Math.PI]) {
      const c = new T.Mesh(new T.ConeGeometry(1.9, 13, 20, 1, true).translate(0, -6.5, 0).rotateZ(Math.PI / 2), new T.ShaderMaterial({ transparent: true, depthWrite: false, blending: T.AdditiveBlending, side: T.DoubleSide,
        vertexShader: "varying float d; void main(){ d = position.x / 13.; gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.); }", fragmentShader: `varying float d; void main(){ gl_FragColor = vec4(1., .88, .55, ${noche ? 0.26 : 0.13} * pow(1. - clamp(d, 0., 1.), 1.6)); }` }));
      c.rotation.y = s;
      haces.add(c);
    }
    haces.position.y = 5.25;
    g.add(haces);
  }
  return { g, haces };
}

// ---------- puentes y muelle ----------

function puente(a, b) {
  const g = new T.Group(), dx = b.x - a.x, dz = b.z - a.z, L = Math.hypot(dx, dz), n = Math.round(L / 0.46), giro = Math.atan2(-dz, dx);
  const y = (t) => a.y + (b.y - a.y) * t + Math.sin(t * Math.PI) * (a.arco ?? 0.55);
  for (let i = 0; i <= n; i++) { const t = i / n; g.add(en(caja(0.38, 0.09, 1.9, i % 3 ? "#c08d58" : "#b07d4a", 0.03), a.x + dx * t, y(t) - 0.05, a.z + dz * t, giro)); }
  const nx = -dz / L, nz = dx / L, postes = Math.max(2, Math.round(L / 2.1));
  for (const s of [-0.95, 0.95]) for (let i = 0; i <= postes; i++) {
    const t = i / postes, x = a.x + dx * t + nx * s, z = a.z + dz * t + nz * s;
    g.add(en(cil(0.055, 0.065, 1.0, "#8a5f38", 7), x, y(t) + 0.3, z));
    if (i < postes) { const u = (i + 0.5) / postes, dy = y((i + 1) / postes) - y(t), q = L / postes; g.add(en(caja(Math.hypot(q, dy), 0.05, 0.05, "#e8d5a8", 0.02), a.x + dx * u + nx * s, y(u) + 0.66, a.z + dz * u + nz * s, giro, 0, Math.atan2(dy, q))); }
  }
  return { g, a, b, L, dx, dz, y };
}
function bote(color) {
  const s = new T.Shape();
  s.moveTo(-1.5, 0);
  s.quadraticCurveTo(-1.3, -0.62, -0.4, -0.66);
  s.lineTo(0.6, -0.62);
  s.quadraticCurveTo(1.5, -0.4, 1.9, 0);
  s.quadraticCurveTo(1.5, 0.4, 0.6, 0.62);
  s.lineTo(-0.4, 0.66);
  s.quadraticCurveTo(-1.3, 0.62, -1.5, 0);
  const capa = (alto, k, y, c) => { const g = new T.Mesh(new T.ExtrudeGeometry(s, { depth: alto, bevelEnabled: false, curveSegments: 10 }).rotateX(-Math.PI / 2), mat(c)); g.scale.set(k, 1, k); g.position.y = y; g.castShadow = true; return g; };
  const vela = new T.Shape();
  vela.moveTo(0, 0);
  vela.lineTo(0, 2.3);
  vela.quadraticCurveTo(1.3, 1.1, 1.35, 0);
  const lona = new T.Mesh(new T.ShapeGeometry(vela, 12), mat("#fffaf0", { doble: true, viento: 0.02 }));
  lona.castShadow = true;
  return suelto(fundir(grupo(capa(0.36, 0.86, -0.24, "#8a5f38"), capa(0.2, 1, 0.1, color), capa(0.04, 0.84, 0.3, "#d8a670"), en(caja(0.3, 0.08, 1.05, "#8a5f38", 0.02), -0.5, 0.42, 0), en(cil(0.05, 0.06, 2.9, "#8a5f38", 8), 0.45, 1.75, 0), en(lona, 0.5, 0.75, 0, 0.35))));
}

// ---------- la escena ----------

export function crearMundo(m, { ir, hora = minutosDelDia() / 60, tema, anunciar }) {
  const color = m.color || "#7fb7a0", islas = disponer(m), scene = new T.Scene(), q = m.siguiente;
  const cielo = ponerCielo(scene, hora, { niebla: [48, 170], nubes: 11 }), { amb } = cielo, g = new T.Group();
  scene.add(g);
  const choques = [], puntos = [], puentes = [], giran = [], crecen = [], haces = [], porId = new Map();
  if (!islas.length) islas.push({ n: { numero: 1, nombre: "Tierra por descubrir", temas: [], por_ver: [], reto: {} }, k: 0, x: 0, z: 0, R: 5.2, aro: 0, temas: [], entra: Math.PI, sale: null, llegada: { x: -4.6, z: 0, giro: Math.PI / 2 } });
  scene.add(mar(amb, islas.map((i) => [i.x, i.z, i.R + PLAYA * 0.72])));

  const orilla = (i, a, d = -0.5) => { const b = borde(i, a) + d; return { x: i.x + Math.cos(a) * b, z: i.z + Math.sin(a) * b, y: alturaIsla(i, b, a) + 0.05 }; };
  const sigueEn = (i) => i.temas.some((p) => m.sigue.has(p.t.id)) || (q?.tipo === "reto" && q.nivel_id === i.n.id);

  for (const i of islas) {
    const { n } = i, r = azar(m.codigo + i.k), total = n.temas.length, verdor = total ? Math.min(1, n.temas.reduce((s, t) => s + ganadas(t) + (t.corona === "si" ? 1 : 0), 0) / (3.4 * total)) : 0;
    g.add(terreno(i, verdor));
    const isla = new T.Group();
    g.add(isla);
    const lugar = (a, d) => { const x = i.x + Math.cos(a) * d, z = i.z + Math.sin(a) * d; return [x, alturaIsla(i, d, a), z]; };

    if (total) {
      const f = faro(n, color, amb.noche), mira = Math.atan2(-Math.sin(i.entra), Math.cos(i.entra)) + Math.PI;
      isla.add(en(f.g, i.x, ALTO + 0.05, i.z, mira));
      if (f.haces) haces.push(f.haces);
      choques.push({ x: i.x, z: i.z, r: 1.5 });
      const faltan = n.temas.filter((t) => t.corona !== "si").length;
      puntos.push({ pos: new T.Vector3(i.x, ALTO, i.z), radio: 2.9, alto: 6, ancho: 1.1, titulo: `Faro de ${n.nombre}`, verbo: n.reto.en ? "Ver" : n.reto.abre ? "Hacer el reto" : "Ver el reto",
        dice: n.reto.en ? `Encendido: lo superaste con ${n.reto.mejor} %` : n.reto.abre ? "Dominas todos los temas. Con 80 % lo enciendes" : `Se enciende con el reto final. ${faltan === 1 ? "Falta 1 tema" : `Faltan ${faltan} temas`} por dominar`,
        rotulo: { texto: `${n.numero}. ${n.nombre}`, sub: n.reto.en ? "Superada" : `${n.coronas} de ${total} dominados`, alto: 7, lejos: 58, clase: "isla", color }, al: () => abrirReto(n) });
    }

    for (const p of i.temas) {
      const { t } = p, [x, y, z] = [p.x, alturaIsla(i, i.aro, p.a), p.z], { g: pl, alto } = planta(t, i.k % 4, color, r);
      const nuevo = m.cambios && (m.cambios.pruebas.has(t.id) || m.cambios.corona.has(t.id));
      en(pl, x, y - 0.04, z, -p.a);
      if (nuevo) { crecen.push({ o: suelto(fundir(pl)), t: -0.5 - crecen.length * 0.35, x, y, z }); pl.scale.setScalar(0.01); }
      isla.add(pl);
      if (t.corona === "si") { const c = suelto(fundir(corona())); g.add(en(c, x, y + alto + 0.35, z)); giran.push({ o: c, y: y + alto + 0.35 }); }
      if (ganadas(t) >= 2) choques.push({ x, z, r: 0.3 });
      const sigue = m.sigue.has(t.id), pos = new T.Vector3(x, y, z);
      const punto = { pos, radio: 2.1, alto, titulo: t.tema, verbo: "Ver el tema", dice: comoVa(t).replace(/^./, (c) => c.toUpperCase()) + (t.examen && m.examen ? ` · entra en ${m.examen.titulo}` : ""), t,
        parada: { x: i.x + Math.cos(p.a) * (i.aro - 1.65), z: i.z + Math.sin(p.a) * (i.aro - 1.65) },
        rotulo: { texto: t.tema, sub: sigue ? "Sigue aquí" : m.nuevos.has(t.id) ? "Nuevo" : listoParaCorona(t) ? "Lista para su corona" : t.corona === "grieta" ? "Marchito" : null, lejos: sigue ? 30 : 8.5, clase: sigue ? "sigue" : t.corona === "grieta" ? "mal" : t.corona ? "oro" : "", color }, al: () => verTema(t.id, m) };
      puntos.push(punto);
      porId.set(t.id, punto);
      if (sigue) senal(x, y, z, alto);
      if (t.examen) isla.add(en(cil(0.025, 0.025, 1.3, "#5b6b66", 6), x + Math.cos(p.a) * 0.8, y + 0.65, z + Math.sin(p.a) * 0.8), en(caja(0.46, 0.3, 0.03, "#e4572e", 0.02, { viento: 0.03 }), x + Math.cos(p.a) * 0.8 + 0.24, y + 1.12, z + Math.sin(p.a) * 0.8));
    }
    if (q?.tipo === "reto" && q.nivel_id === n.id) senal(i.x, ALTO, i.z, 6.2);

    // Lo que falta por ver en clase, en un letrero. Una isla sin temas es solo arena y eso.
    const ver = n.por_ver.filter((p) => !p.visto), vistos = n.por_ver.filter((p) => p.visto);
    if (n.por_ver.length || !total) {
      const a = i.entra + (total ? 0.62 : 0), d = total ? 2.75 : 0, [x, y, z] = lugar(a, d);
      isla.add(en(letrero(total ? "Por ver en clase" : n.nombre, total ? 1.7 : 2.5), x, y, z, Math.atan2(Math.cos(i.entra), Math.sin(i.entra))));
      choques.push({ x, z, r: 0.35 });
      puntos.push({ pos: new T.Vector3(x, y, z), radio: 2.2, alto: 1.8, titulo: total ? "Letrero" : `${n.numero}. ${n.nombre}`, verbo: "Leer", dice: total ? `${son(n.por_ver.length, "punto", "puntos")} del programa sin clase grabada` : "Esta isla se llena con las clases que cargues",
        rotulo: total ? null : { texto: `${n.numero}. ${n.nombre}`, sub: m.terminado ? "No quedó en ninguna clase" : "Por ver en clase", alto: 2.4, lejos: 58, clase: "isla lapiz", color },
        al: () => dialogo({ titulo: n.nombre, sub: m.terminado || !ver.length ? "Está en el programa, pero no quedó en ninguna clase grabada." : "Aparecerán aquí como plantas cuando se vean en clase.",
          cuerpo: h("div", { class: "temas-chips" }, [...ver, ...vistos].map((p) => h("span", { class: "chip" }, p.nombre))), acciones: [{ texto: "Cerrar" }, { texto: "Ir a los temas del curso", al: async () => ir(`#/cursos/${m.codigo}/temas`) }] }) });
    }

    // Vegetacion: mas verde y con mas flores cuanto mas se ha ganado.
    const cuantos = Math.round(i.R * 1.1);
    for (let k = 0; k < cuantos; k++) { const a = r() * 7, d = borde(i, a) + 0.1 + r() * 0.9; if (despejado(i, a, d, 1.5)) isla.add(en(r() < 0.36 ? palmera(r) : r() < 0.6 ? roca(0.24 + r() * 0.3, "#b7b2a2") : arbusto(r, mezclar("#a9a35a", "#4fa35a", 0.3 + 0.7 * verdor)), ...lugar(a, d), r() * 6)); }
    for (let k = 0; k < i.R * (2 + verdor * 7); k++) { const a = r() * 7, d = (i.aro || 1.5) + 1.25 + r() * 0.9; if (despejado(i, a, d, 0.7)) isla.add(en(r() < 0.35 + verdor * 0.4 ? flor(r, [color, "#ff9db0", "#fff6e4", "#ffd35c"][Math.floor(r() * 4)]) : sinSombra(mata(0.13 + r() * 0.1, mezclar("#b3aa5e", "#57b158", 0.25 + 0.75 * verdor))), ...lugar(a, Math.min(d, borde(i, a) - 0.5)), r() * 6)); }

    if (i.sale != null) {
      const o = islas[i.k + 1], p = puente(orilla(i, i.sale), orilla(o, o.entra));
      isla.add(p.g);
      puentes.push(p);
      const f = lugar(i.sale + 1.75 / i.R, i.R - 0.7);
      isla.add(en(farol(amb.lamparas > 0.3), ...f));
      choques.push({ x: f[0], z: f[2], r: 0.12 });
    }
    fundir(isla);
  }

  // El muelle de la primera isla: de ahi se vuelve al aula.
  const uno = islas[0], a0 = orilla(uno, uno.entra, -0.3), a1 = orilla(uno, uno.entra, 6.4), muelle = puente({ ...a0, arco: 0 }, { ...a1, y: 0.62 });
  g.add(fundir(muelle.g));
  puentes.push(muelle);
  const barco = bote(color), nx = -Math.sin(uno.entra), nz = Math.cos(uno.entra), xb = a1.x + nx * 1.95 - Math.cos(uno.entra) * 1.2, zb = a1.z + nz * 1.95 - Math.sin(uno.entra) * 1.2;
  g.add(en(barco, xb, 0, zb, -uno.entra));
  puntos.push({ pos: new T.Vector3(xb, 0.6, zb), parada: { x: a1.x - Math.cos(uno.entra) * 1.2, z: a1.z - Math.sin(uno.entra) * 1.2 }, radio: 2.7, alto: 2.4, ancho: 1.3, titulo: "Tu bote", verbo: "Volver al aula", dice: "Navega de regreso", rotulo: { texto: "Volver al aula", alto: 3.4, lejos: 26 }, al: () => ir("#/aula") });

  function despejado(i, a, d, hueco) {
    const x = i.x + Math.cos(a) * d, z = i.z + Math.sin(a) * d;
    if ([i.entra, i.sale].some((s) => s != null && Math.cos(a - s) > 0 && Math.abs(Math.sin(a - s)) * d < 1.7)) return false;
    return i.temas.every((p) => Math.hypot(p.x - x, p.z - z) > hueco + 0.4);
  }

  // La senal de "sigue por aqui": un rayo de luz y una flecha que baja.
  function senal(x, y, z, alto) {
    const rayo = new T.Mesh(new T.CylinderGeometry(0.5, 0.85, 15, 24, 1, true).translate(0, 7.5, 0), new T.ShaderMaterial({ transparent: true, depthWrite: false, side: T.DoubleSide, blending: T.AdditiveBlending, uniforms: { uReloj: reloj },
      vertexShader: "varying float d; void main(){ d = position.y / 15.; gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.); }",
      fragmentShader: "varying float d; uniform float uReloj; void main(){ gl_FragColor = vec4(1., .78, .25, (.3 + .06 * sin(uReloj * 3.)) * pow(1. - d, 1.7)); }" }));
    const flecha = fundir(grupo(en(cono(0.34, 0.5, SOL, 4, { brillo: 0.6 }), 0, 0, 0, Math.PI / 4, Math.PI), en(caja(0.24, 0.36, 0.24, SOL, 0.04, { brillo: 0.6 }), 0, 0.4, 0, Math.PI / 4)));
    scene.add(en(rayo, x, y, z), flecha);
    giran.push({ o: en(flecha, x, y + alto + 1.35, z), y: y + alto + 1.35, salta: 0.24 });
  }

  // ---------- vida ----------

  const gaviotas = Array.from({ length: 5 }, (_, k) => {
    const ala = (s) => { const x = caja(0.62, 0.035, 0.2, "#ffffff", 0.015); x.position.x = 0.31 * s; const p = new T.Group(); p.add(x); return p; }, a = ala(1), b = ala(-1), o = grupo(a, b, en(caja(0.13, 0.11, 0.46, "#f4f1e8", 0.05), 0, 0, 0));
    scene.add(o);
    return { o, a, b, k, c: islas[k % islas.length] };
  });

  const chispas = [];
  function estallar(x, y, z) {
    const n = 46, p = new Float32Array(n * 3), v = [];
    for (let i = 0; i < n; i++) { p.set([x, y, z], i * 3); const a = Math.random() * 7, k = 1 + Math.random() * 2.6; v.push([Math.cos(a) * k, 3 + Math.random() * 4, Math.sin(a) * k]); }
    const geo = new T.BufferGeometry();
    geo.setAttribute("position", new T.BufferAttribute(p, 3));
    const o = new T.Points(geo, new T.PointsMaterial({ color: SOL, size: 0.17, transparent: true, depthWrite: false }));
    scene.add(o);
    chispas.push({ o, v, t: 0 });
  }

  // Al acercarse a un tema, un arco de luz lo une con los que hay que saber antes.
  let lazos = null;
  function alCercano(p) {
    lazos?.traverse((o) => o.geometry?.dispose());
    lazos?.removeFromParent();
    lazos = null;
    if (!p?.t?.necesita.length) return;
    lazos = new T.Group();
    for (const id of p.t.necesita) {
      const o = porId.get(id);
      if (!o) continue;
      const a = o.pos.clone().setY(o.pos.y + 0.5), b = p.pos.clone().setY(p.pos.y + 0.5), medio = a.clone().lerp(b, 0.5);
      medio.y += 1.6 + a.distanceTo(b) * 0.2;
      lazos.add(new T.Mesh(new T.TubeGeometry(new T.CatmullRomCurve3([a, medio, b]), 30, 0.045, 6), mat(ganadas(o.t) ? "#8ff5a8" : "#ffd35c", { brillo: 1.5, op: 0.85 })));
    }
    scene.add(lazos);
  }

  function suelo(x, z) {
    let y = null;
    for (const i of islas) {
      const dx = x - i.x, dz = z - i.z, d = Math.hypot(dx, dz);
      if (d > i.R * 1.07 + 1.4) continue;
      const a = Math.atan2(dz, dx);
      if (d < borde(i, a) + 1.15) y = alturaIsla(i, d, a);
    }
    for (const p of puentes) {
      const t = ((x - p.a.x) * p.dx + (z - p.a.z) * p.dz) / (p.L * p.L);
      if (t < 0 || t > 1 || Math.abs((x - p.a.x) * p.dz - (z - p.a.z) * p.dx) / p.L > 0.78) continue;
      y = Math.max(y ?? -1, p.y(t));
    }
    return y;
  }

  // ---------- por donde se empieza ----------

  const pedido = tema && porId.get(tema), destino = islas.find(sigueEn) || uno;
  const frente = (p) => ({ ...p.parada, giro: Math.atan2(p.pos.x - p.parada.x, p.pos.z - p.parada.z) });
  const inicio = pedido ? frente(pedido) : destino === uno ? { x: a0.x + Math.cos(uno.entra) * 2.6, z: a0.z + Math.sin(uno.entra) * 2.6, giro: uno.llegada.giro } : destino.llegada;
  let enIsla = destino.k;
  const xs = islas.flatMap((i) => [i.x - i.R - 10, i.x + i.R + 10]), zs = islas.flatMap((i) => [i.z - i.R - 10, i.z + i.R + 10]);

  return {
    scene, cielo, choques, puntos, suelo, alCercano, inicio, sombra: 19, paso: 6.4, nivelMar: 0,
    limites: { x0: Math.min(...xs), x1: Math.max(...xs), z0: Math.min(...zs), z1: Math.max(...zs) },
    camara: { dist: 11, pitch: 0.5, yaw: inicio.giro + Math.PI, sigue: 1.5, min: 4, max: 26 },
    islas: islas.map((i) => ({ x: i.x, z: i.z, r: i.R, numero: i.n.numero, color, temas: i.n.temas.length, va: i.n.temas.length ? i.n.pruebas / (3 * i.n.temas.length) : 0, superada: !!i.n.reto.en, sigue: sigueEn(i), llegada: i.llegada })),
    festejo: m.cambios?.bueno ? m.cambios.dice.join(" · ") : null,
    mision: () => h("div", { class: "mision-mundo", color }, paso(m), q?.tipo === "creias" ? null : creias(m),
      h("div", { class: "fila envuelve", style: { gap: "4px" } }, h("a", { class: "boton chico fantasma", href: `#/mapa/${m.codigo}?vista=plano` }, "Ver el mapa"), h("a", { class: "boton chico fantasma", href: `#/cursos/${m.codigo}` }, "Ir al curso"), boton("Cómo crecen", reglas, "chico fantasma"))),
    tick(dt, yo) {
      const t = reloj.value;
      for (const x of giran) { x.o.rotation.y += dt * 1.3; x.o.position.y = x.y + Math.sin(t * (x.salta ? 4 : 1.8)) * (x.salta || 0.08); }
      for (const x of haces) x.rotation.y = t * 0.5;
      barco.position.y = Math.sin(t * 1.1) * 0.06 + 0.04;
      barco.rotation.z = Math.sin(t * 0.9) * 0.03;
      for (const v of gaviotas) {
        const a = t * (0.16 + v.k * 0.02) + v.k * 1.7, d = 9 + v.k * 3;
        v.o.position.set(v.c.x + Math.cos(a) * d, 9 + v.k * 0.8 + Math.sin(t * 0.5 + v.k), v.c.z + Math.sin(a) * d);
        v.o.rotation.y = -a;
        v.a.rotation.z = Math.sin(t * 5 + v.k) * 0.45;
        v.b.rotation.z = -v.a.rotation.z;
      }
      for (const c of crecen) {
        const antes = c.t;
        c.t += dt * 1.1;
        if (c.t <= 0 || antes >= 1) continue;
        const k = Math.min(1, c.t), rebote = 1 + 2.7 * (k - 1) ** 3 + 1.7 * (k - 1) ** 2;
        c.o.scale.setScalar(Math.max(0.01, rebote));
        if (antes <= 0) estallar(c.x, c.y + 1, c.z);
      }
      for (const c of [...chispas]) {
        c.t += dt;
        const p = c.o.geometry.attributes.position;
        c.v.forEach((v, i) => { v[1] -= 9 * dt; p.setXYZ(i, p.getX(i) + v[0] * dt, p.getY(i) + v[1] * dt, p.getZ(i) + v[2] * dt); });
        p.needsUpdate = true;
        c.o.material.opacity = Math.max(0, 1 - c.t / 1.6);
        if (c.t > 1.6) { c.o.removeFromParent(); c.o.geometry.dispose(); chispas.splice(chispas.indexOf(c), 1); }
      }
      const i = islas.find((x) => Math.hypot(yo.x - x.x, yo.z - x.z) < x.R);
      if (i && i.k !== enIsla) { enIsla = i.k; anunciar(`Nivel ${i.n.numero}`, i.n.nombre, color); }
    },
  };
}
crearMundo.datos = cargar;

function sinSombra(o) { o.castShadow = false; return o; }
