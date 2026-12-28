// =============================================================
// Un palacio mental para caminarlo: tu casa como una maqueta abierta,
// con un cuarto por estacion y en cada uno el mueble de ese lugar.
//
// Primero te pregunta que dejaste ahi; despues te lo muestra. El color
// de la luz de cada estacion es cuanto lo recuerdas (retencion de su
// tarjeta, la misma cuenta del repaso).
//
// Los muebles salen del nombre del lugar ("La nevera", "Tu cama"). Si no
// lo reconoce, pone un pedestal. Los objetos de la imagen esperan dentro
// de una caja, delante del mueble, y salen cuando la abres (objetos3d.js).
// =============================================================

import * as T from "../lib/tres.js";
import { h, ico, boton, dialogo, porciento, minutosDelDia } from "../nucleo.js";
import {
  azar, mat, mezclar, caja, cil, cono, bola, mata, aro, en, grupo, suelto, fundir, ponerCielo, mar, palmera, arbusto, flor, letrero, lienzoTexto, cartel, renglones, letra,
  reloj, SOL, TINTA,
} from "./piezas.js";
import { objetosDe } from "./objetos3d.js";

const ANCHO = 6.4, FONDO = 5.2, ALTO = 5.5, PASILLO = 3.4;
const M = "#a86f42", M2 = "#8a5733", CLARA = "#d8a670", GRIS = "#5b6b66", BLANCO = "#f4f1e8";
const PAREDES = ["#f6e3c0", "#cfe6df", "#f7d3c4", "#d5dcf3", "#e6e9c0", "#eed5e4"];

// ---------- los muebles de cada lugar ----------
// Cada uno se apoya en y = 0 y mira hacia +z (el pasillo).

const patas = (w, f, a, c = M2) => [[-w, -f], [w, -f], [-w, f], [w, f]].map(([x, z]) => en(cil(0.045, 0.05, a, c, 8), x, a / 2, z));
const cojin = (w, a, f, c) => caja(w, a, f, c, 0.12);

const MUEBLES = [
  [/cama|dormitorio/i, () => grupo(en(caja(2.0, 0.34, 2.7, M, 0.05), 0, 0.28, 0), en(cojin(1.9, 0.34, 2.5, BLANCO), 0, 0.58, 0.05), en(cojin(1.96, 0.24, 1.7, "#2f86c9"), 0, 0.7, 0.5), en(cojin(0.78, 0.22, 0.46, "#fffdf6"), -0.45, 0.84, -0.86), en(cojin(0.78, 0.22, 0.46, "#fffdf6"), 0.45, 0.84, -0.86), en(caja(2.1, 1.35, 0.14, M2, 0.08), 0, 0.72, -1.38))],
  [/cl[oó]set|armario|ropero/i, () => grupo(en(caja(2.5, 2.9, 0.9, M, 0.05), 0, 1.45, 0), en(caja(1.14, 2.6, 0.06, CLARA, 0.03), -0.6, 1.45, 0.46), en(caja(1.14, 2.6, 0.06, CLARA, 0.03), 0.6, 1.45, 0.46), en(caja(0.05, 0.5, 0.06, SOL, 0.02), -0.12, 1.45, 0.52), en(caja(0.05, 0.5, 0.06, SOL, 0.02), 0.12, 1.45, 0.52))],
  [/escritorio|estudio|computador/i, () => grupo(en(caja(2.3, 0.1, 1.0, CLARA, 0.04), 0, 0.95, 0), patas(1.05, 0.4, 0.92), en(caja(0.95, 0.62, 0.05, TINTA, 0.03), 0, 1.45, -0.2), en(caja(0.86, 0.52, 0.02, "#7fe0c6", 0.01, { brillo: 0.7 }), 0, 1.45, -0.165), en(cil(0.05, 0.14, 0.18, GRIS), 0, 1.07, -0.2), en(caja(0.7, 0.04, 0.24, BLANCO, 0.02), 0, 1.02, 0.2), en(cono(0.17, 0.2, SOL), 0.86, 1.5, -0.2), en(cil(0.02, 0.02, 0.45, GRIS, 6), 0.86, 1.22, -0.2))],
  [/nevera|refrigerador/i, () => grupo(en(caja(1.35, 2.7, 1.1, "#dfe8e6", 0.12), 0, 1.38, 0), en(caja(1.27, 0.03, 0.02, "#9fb0ab", 0.005), 0, 1.85, 0.56), en(caja(0.06, 0.6, 0.08, GRIS, 0.03), 0.48, 1.4, 0.59), en(caja(0.06, 0.4, 0.08, GRIS, 0.03), 0.48, 2.2, 0.59), en(caja(0.22, 0.26, 0.02, "#fff3a8", 0.01), -0.25, 2.2, 0.565, 0, 0, 0.1), en(caja(0.16, 0.16, 0.02, "#e4572e", 0.02), -0.3, 1.5, 0.565))],
  [/estufa|horno|cocina/i, () => grupo(en(caja(1.7, 1.05, 1.05, BLANCO, 0.05), 0, 0.53, 0), en(caja(1.3, 0.55, 0.05, "#2b3532", 0.04), 0, 0.45, 0.53), en(caja(1.1, 0.05, 0.08, GRIS, 0.02), 0, 0.82, 0.57), [[-0.42, -0.24], [0.42, -0.24], [-0.42, 0.26], [0.42, 0.26]].map(([x, z], i) => en(aro(0.18, 0.03, i === 3 ? "#ff7a45" : "#2b3532", i === 3 ? { brillo: 1.2 } : undefined), x, 1.08, z, 0, Math.PI / 2)), en(cil(0.27, 0.24, 0.3, "#d8412f"), -0.42, 1.25, 0.26), en(caja(1.9, 0.5, 0.8, "#c3cfcb", 0.05), 0, 3.1, -0.1))],
  [/lavaplatos|lavamanos|fregadero|lavadero|lavadora/i, () => grupo(en(caja(2.3, 1.0, 0.95, "#5fa6b3", 0.05), 0, 0.5, 0), en(caja(2.4, 0.1, 1.05, BLANCO, 0.04), 0, 1.04, 0), en(caja(0.95, 0.06, 0.6, "#8d9f9b", 0.04), 0, 1.075, 0.04), en(cil(0.035, 0.035, 0.45, GRIS, 8), 0, 1.3, -0.32), en(aro(0.16, 0.034, GRIS, undefined, Math.PI), 0, 1.52, -0.16, Math.PI / 2), [0, 1, 2].map((i) => en(cil(0.24, 0.24, 0.03, BLANCO, 20), 0.8, 1.14 + i * 0.05, 0)))],
  [/mesa|comedor/i, () => grupo(en(cil(1.25, 1.25, 0.1, CLARA, 30), 0, 1.0, 0), en(cil(0.12, 0.38, 0.95, M2), 0, 0.48, 0), [0, 1, 2, 3].map((i) => { const a = i * 1.571 + 0.785; return en(grupo(en(caja(0.55, 0.08, 0.55, "#e4572e", 0.04), 0, 0.58, 0), en(caja(0.55, 0.6, 0.07, "#e4572e", 0.03), 0, 0.92, 0.26), patas(0.2, 0.2, 0.55)), Math.sin(a) * 1.5, 0, Math.cos(a) * 1.5, a); }), en(cil(0.32, 0.2, 0.15, "#fffdf6"), 0, 1.12, 0), en(bola(0.12, SOL), 0.08, 1.22, 0), en(bola(0.12, "#d8412f"), -0.1, 1.22, 0.05))],
  [/sof[aá]|sala|sill[oó]n/i, () => grupo(en(cojin(2.7, 0.45, 1.1, "#e4572e"), 0, 0.42, 0), en(cojin(2.7, 0.85, 0.36, "#d24a24"), 0, 0.85, -0.45), en(cojin(0.38, 0.72, 1.1, "#d24a24"), -1.3, 0.6, 0), en(cojin(0.38, 0.72, 1.1, "#d24a24"), 1.3, 0.6, 0), en(cojin(0.5, 0.5, 0.2, SOL), -0.75, 0.85, -0.15, 0.2, -0.2), en(cojin(0.5, 0.5, 0.2, "#2f86c9"), 0.8, 0.85, -0.15, -0.2, -0.2))],
  [/televis|\btv\b|pantalla/i, () => grupo(en(caja(2.5, 0.6, 0.65, M, 0.05), 0, 0.3, 0), en(caja(2.1, 1.25, 0.1, TINTA, 0.05), 0, 1.42, 0), en(caja(1.96, 1.1, 0.02, "#5fb8e8", 0.02, { brillo: 0.6 }), 0, 1.42, 0.06), en(caja(0.7, 0.12, 0.3, TINTA, 0.03), 0, 0.68, 0))],
  [/espejo/i, () => grupo(en(cil(0.78, 0.78, 0.1, SOL, 32), 0, 2.1, 0, 0, Math.PI / 2), en(cil(0.69, 0.69, 0.04, "#cfeaf0", 32, { rug: 0.06, metal: 0.55, brillo: 0.18 }), 0, 2.1, 0.06, 0, Math.PI / 2), en(caja(1.4, 0.12, 0.6, BLANCO, 0.05), 0, 1.0, 0.1), en(cil(0.09, 0.09, 0.26, "#57b35f"), -0.42, 1.18, 0.1), en(cil(0.13, 0.4, 0.95, BLANCO), 0, 0.48, 0.1))],
  [/ducha|ba[nñ]o|tina|sanitario/i, () => grupo(en(caja(1.7, 0.16, 1.5, BLANCO, 0.05), 0, 0.08, 0), en(caja(0.05, 2.6, 1.5, "#bfe6ee", 0.02, { op: 0.42, rug: 0.1 }), 0.84, 1.42, 0), en(caja(0.05, 2.6, 1.5, "#bfe6ee", 0.02, { op: 0.42, rug: 0.1 }), -0.84, 1.42, 0), en(cil(0.035, 0.035, 2.3, GRIS, 8), 0, 1.35, -0.66), en(cil(0.24, 0.16, 0.1, GRIS), 0, 2.5, -0.35), en(cil(0.03, 0.03, 0.34, GRIS, 6), 0, 2.52, -0.5, 0, Math.PI / 2), Array.from({ length: 9 }, (_, i) => en(cil(0.012, 0.012, 1.7, "#7fd0ea", 5, { op: 0.6, brillo: 0.4 }), Math.cos(i * 2.4) * 0.05 * (i % 5), 1.55, -0.35 + Math.sin(i * 2.4) * 0.05 * (i % 5))))],
  [/perchero|abrigo|recibidor/i, () => grupo(en(cil(0.4, 0.45, 0.1, M2), 0, 0.05, 0), en(cil(0.055, 0.07, 2.4, M), 0, 1.2, 0), [0, 1, 2, 3].map((i) => en(cil(0.03, 0.03, 0.45, M, 6), Math.sin(i * 1.571) * 0.18, 2.2, Math.cos(i * 1.571) * 0.18, i * 1.571, 0.9)), en(cojin(0.62, 1.05, 0.26, "#2f7d63"), 0.32, 1.55, 0.14), en(cil(0.34, 0.34, 0.05, SOL, 22), -0.2, 2.36, 0.1), en(cil(0.18, 0.21, 0.2, SOL), -0.2, 2.46, 0.1))],
  [/balc[oó]n|terraza|patio|jard[ií]n/i, () => grupo(en(caja(3.4, 0.14, 1.5, "#e6d9bd", 0.04), 0, 0.07, 0), Array.from({ length: 11 }, (_, i) => en(cil(0.04, 0.04, 1.0, BLANCO, 7), -1.6 + i * 0.32, 0.6, 0.62)), en(caja(3.4, 0.1, 0.14, BLANCO, 0.04), 0, 1.12, 0.62), [-1.2, 1.2].map((x) => grupo(en(cil(0.27, 0.2, 0.42, "#d8593a"), x, 0.35, -0.1), en(mata(0.42, "#57b35f"), x, 0.85, -0.1), en(mata(0.1, "#ff8fa3"), x + 0.2, 1.05, 0.15))))],
  [/escalera|grada|escal[oó]n/i, () => grupo(Array.from({ length: 8 }, (_, i) => en(caja(1.9, 0.3 * (i + 1), 0.34, i % 2 ? CLARA : M, 0.03), 0, 0.15 * (i + 1), 1.1 - i * 0.34)), [-1, 1].map((s) => en(caja(0.08, 0.1, 3.5, M2, 0.03), s, 2.15, -0.1, 0, 0.72)))],
  [/garaje|carro|coche|parqueadero|moto/i, () => grupo(en(caja(2.9, 0.62, 1.4, "#d8412f", 0.2), 0, 0.62, 0), en(caja(1.6, 0.62, 1.2, "#d8412f", 0.24), -0.1, 1.15, 0), en(caja(1.3, 0.4, 1.23, "#bfe6ee", 0.1, { rug: 0.15 }), -0.1, 1.18, 0), [[-0.9, 0.7], [0.9, 0.7], [-0.9, -0.7], [0.9, -0.7]].map(([x, z]) => en(cil(0.32, 0.32, 0.22, "#262d2b", 20), x, 0.32, z, 0, Math.PI / 2)), en(bola(0.13, "#fff2b8", { brillo: 0.8 }), 1.4, 0.68, 0.45), en(bola(0.13, "#fff2b8", { brillo: 0.8 }), 1.4, 0.68, -0.45))],
  [/acera|calle|andén|anden|esquina|parque/i, () => grupo(en(caja(3.6, 0.16, 1.6, "#c5c2b8", 0.03), 0, 0.08, 0), en(cil(0.06, 0.09, 3.0, "#39453f", 8), -1.1, 1.6, 0), en(caja(0.34, 0.42, 0.34, "#ffdf9a", 0.06, { brillo: 1.4 }), -1.1, 3.25, 0), en(cil(0.12, 0.17, 1.4, M2), 1.0, 0.8, -0.1), en(mata(0.8, "#57b35f"), 1.0, 2.0, -0.1), en(caja(1.1, 0.09, 0.4, M, 0.03), 0, 0.6, 0.25), en(caja(0.08, 0.5, 0.36, GRIS, 0.02), -0.42, 0.36, 0.25), en(caja(0.08, 0.5, 0.36, GRIS, 0.02), 0.42, 0.36, 0.25))],
  [/ventana/i, () => grupo(en(caja(2.4, 2.0, 0.12, M, 0.05), 0, 2.15, 0), en(caja(2.1, 1.7, 0.1, "#a8dcf5", 0.03, { brillo: 0.5, rug: 0.15 }), 0, 2.15, 0.03), en(caja(0.08, 1.7, 0.14, M, 0.02), 0, 2.15, 0.04), en(caja(2.1, 0.08, 0.14, M, 0.02), 0, 2.15, 0.04), en(cojin(0.5, 2.3, 0.14, SOL), -1.35, 2.05, 0.1), en(cojin(0.5, 2.3, 0.14, SOL), 1.35, 2.05, 0.1), en(cil(0.04, 0.04, 3.3, M2, 8), 0, 3.25, 0.1, 0, 0, Math.PI / 2))],
  [/bibliotec|estante|repisa|libro/i, () => { const r = azar("libros"), g = grupo(en(caja(2.4, 3.0, 0.1, M2, 0.03), 0, 1.5, -0.25)); for (let e = 0; e < 4; e++) { g.add(en(caja(2.4, 0.08, 0.55, M, 0.02), 0, 0.1 + e * 0.92, 0)); if (e < 3) for (let x = -1.1; x < 1.05;) { const w = 0.1 + r() * 0.12, a = 0.5 + r() * 0.26; g.add(en(caja(w, a, 0.36, ["#e4572e", SOL, "#2f86c9", "#57b35f", "#d64f7f", BLANCO][Math.floor(r() * 6)], 0.015), x + w / 2, 0.14 + e * 0.92 + a / 2, 0.03)); x += w + 0.01; } } return g; }],
  [/puerta|entrada|port[oó]n/i, () => grupo(en(caja(1.85, 3.2, 0.2, M2, 0.05), 0, 1.6, 0), en(caja(1.5, 2.95, 0.12, "#2f7d63", 0.04), 0, 1.5, 0.08), en(caja(1.05, 0.95, 0.05, "#3c9478", 0.04), 0, 2.2, 0.15), en(caja(1.05, 0.95, 0.05, "#3c9478", 0.04), 0, 0.95, 0.15), en(bola(0.09, SOL, { metal: 0.5, rug: 0.3 }), 0.58, 1.5, 0.2), en(caja(1.7, 0.05, 0.9, "#c98f57", 0.02), 0, 0.03, 0.65))],
  [/pasillo|corredor/i, () => grupo(en(caja(1.2, 0.03, 3.6, "#d64f7f", 0.01), 0, 0.02, 0.3), en(caja(0.7, 0.9, 0.06, M, 0.03), -1.3, 2.2, -0.9), en(caja(0.56, 0.76, 0.03, "#cfe0ff", 0.01), -1.3, 2.2, -0.86), en(caja(0.7, 0.9, 0.06, M, 0.03), 1.3, 2.2, -0.9), en(caja(0.56, 0.76, 0.03, "#ffd0c4", 0.01), 1.3, 2.2, -0.86), en(cil(0.04, 0.05, 1.5, GRIS, 8), 0, 0.75, -0.85), en(cono(0.4, 0.5, SOL), 0, 1.65, -0.85))],
];
const pedestal = () => grupo(en(cil(0.62, 0.72, 0.18, BLANCO, 26), 0, 0.09, 0), en(cil(0.42, 0.46, 0.8, BLANCO, 26), 0, 0.55, 0), en(cil(0.6, 0.52, 0.12, BLANCO, 26), 0, 1.0, 0), en(cil(0.15, 0.24, 0.55, "#2f86c9", 18), 0, 1.33, 0), en(mata(0.36, "#57b35f"), 0, 1.85, 0));
// La puerta de un cuarto es una puerta, la ventana del cuarto una ventana: manda la primera palabra que reconozca.
const muebleDe = (lugar) => {
  const con = MUEBLES.map(([re, f]) => [lugar.search(re), f]).filter(([i]) => i >= 0).sort((a, b) => a[0] - b[0])[0];
  return (con?.[1] || pedestal)();
};

const recuerdo = (e) => (!e.reps ? ["#c9d6d2", "Aún no la has repasado"] : e.retencion >= 0.85 ? ["#5fd08a", `La recuerdas (${porciento(e.retencion)})`]
  : e.retencion >= 0.6 ? ["#ffc93c", `Se está borrando (${porciento(e.retencion)})`] : ["#ff7a5c", `Casi se fue (${porciento(e.retencion)})`]);

// ---------- la escena ----------

export function crearPalacio(p, { ir, son, hora = minutosDelDia() / 60 }) {
  const scene = new T.Scene(), g = new T.Group(), color = p.color || "#8aa39b", n = p.estaciones.length;
  const cielo = ponerCielo(scene, hora, { niebla: [50, 190] }), { amb } = cielo, r = azar(p.id);
  scene.add(g);
  const L = n * ANCHO, x0 = -L / 2, choques = [], puntos = [], luces = [], cuadros = [], cajas = [];
  let vistas = 0, terminado = false, fuera = false;

  // Afuera
  const islas = [];
  for (let x = x0; x <= -x0 + 1; x += 14) islas.push([x, 1.5, 15.5]);
  scene.add(mar(amb, islas, -1.2));
  g.add(en(caja(L + 20, 1.0, 26, "#7cc26a", 0.5), 0, -0.62, 2), en(caja(L + 25, 0.7, 31, "#eed69f", 0.35), 0, -0.98, 2));
  for (let i = 0; i < 6 + n; i++) { const x = x0 - 6 + r() * (L + 12); g.add(en(i % 3 ? arbusto(r) : palmera(r), x, -0.12, 10.5 + r() * 3)); }

  for (let i = 0; i < 5 + n; i++) g.add(en(palmera(r), x0 - 7 + ((i + r()) / (5 + n)) * (L + 14), -0.15, -8.2 - r() * 1.6));
  for (const s of [-1, 1]) for (let i = 0; i < 12; i++) { const x = s * (-x0 + 1.2 + r() * 6), z = -8 + r() * 19; g.add(en(i % 4 ? (i % 2 ? flor(r, color) : arbusto(r)) : palmera(r), x, -0.13, z)); }
  for (let i = 0; i < n * 5; i++) g.add(en(flor(r, [color, "#ff9db0", "#fff6e4", "#ffd35c"][i % 4]), x0 + r() * L, -0.13, PASILLO + 1 + r() * 4.5));

  // La casa: piso, muros de una sola cara y el pasillo delante de los cuartos
  const tablas = lienzoTexto(512, 256, (x, w, a) => {
    const q = azar("piso");
    for (let f = 0; f < 4; f++) for (let k = -q() * 200; k < w;) { const l = 170 + q() * 130; x.fillStyle = mezclar("#c89766", q() > 0.5 ? "#e6bd8c" : "#a87246", q() * 0.4); x.fillRect(k, f * 64, l, 64); x.fillStyle = "rgba(60,32,12,.35)"; x.fillRect(k, f * 64, 2, 64); x.fillRect(k, f * 64, l, 2); k += l; }
  });
  tablas.pintar();
  tablas.wrapS = tablas.wrapT = 1000;
  tablas.repeat.set(L / 5, (FONDO + PASILLO) / 3);
  const piso = suelto(new T.Mesh(new T.PlaneGeometry(L, FONDO + PASILLO).rotateX(-Math.PI / 2), new T.MeshStandardMaterial({ map: tablas, roughness: 0.65 })));
  piso.receiveShadow = true;
  g.add(en(piso, 0, 0.01, (PASILLO - FONDO) / 2 + 0.0), en(caja(L + 0.4, 0.4, 0.4, M2, 0.05), 0, -0.16, PASILLO + 0.1));
  const muro = (w, a, c, x, y, z, ry) => { const m = new T.Mesh(new T.PlaneGeometry(w, a), mat(c, { rug: 0.95 })); m.receiveShadow = true; g.add(en(m, x, y, z, ry)); };
  g.add(en(caja(L - 0.6, 0.02, 1.5, mezclar(color, "#ffffff", 0.15), 0.01), 0, 0.03, PASILLO * 0.5), en(caja(L - 0.9, 0.022, 1.15, mezclar(color, "#17302b", 0.25), 0.01), 0, 0.034, PASILLO * 0.5), en(caja(L - 1.1, 0.024, 0.95, mezclar(color, "#ffffff", 0.15), 0.01), 0, 0.038, PASILLO * 0.5));
  muro(FONDO + PASILLO, ALTO, PAREDES[0], x0, ALTO / 2, (PASILLO - FONDO) / 2, Math.PI / 2);
  muro(FONDO + PASILLO, ALTO, PAREDES[(n - 1) % 6], -x0, ALTO / 2, (PASILLO - FONDO) / 2, -Math.PI / 2);

  p.estaciones.forEach((e, i) => {
    const cx = x0 + ANCHO * (i + 0.5), pared = PAREDES[i % 6], [tono, dice] = recuerdo(e);
    muro(ANCHO, ALTO, pared, cx, ALTO / 2, -FONDO, 0);
    muro(ANCHO, 0.9, mezclar(pared, "#17302b", 0.25), cx, 0.45, -FONDO + 0.02, 0);
    muro(ANCHO, 0.1, BLANCO, cx, 0.94, -FONDO + 0.04, 0);
    if (i) {                                  // tabique entre cuartos, con canto a la vista
      g.add(en(caja(0.18, ALTO, FONDO, mezclar(pared, "#ffffff", 0.35), 0.03), cx - ANCHO / 2, ALTO / 2, -FONDO / 2));
      choques.push({ x: cx - ANCHO / 2, z: -FONDO / 2, w: 0.1, f: FONDO / 2 });
    }
    const mueble = muebleDe(e.lugar);
    g.add(en(mueble, cx, 0, -FONDO + 1.65));
    choques.push({ x: cx, z: -FONDO + 1.5, w: 1.45, f: 1.3 });
    g.add(en(cil(1.75, 1.75, 0.02, mezclar(pared, "#17302b", 0.55), 34), cx, 0.022, -1.2), en(cil(1.5, 1.5, 0.024, mezclar(pared, "#17302b", 0.2), 34), cx, 0.026, -1.2));

    // El atril de la estacion: su luz es cuanto la recuerdas.
    const lampara = suelto(bola(0.24, new T.MeshStandardMaterial({ color: tono, emissive: tono, emissiveIntensity: 1.1 }), undefined, 20));
    lampara.castShadow = false;
    g.add(en(cil(0.32, 0.4, 0.12, M2, 20), cx + 2.15, 0.06, -0.6), en(cil(0.07, 0.09, 1.0, M, 10), cx + 2.15, 0.6, -0.6), en(cil(0.2, 0.1, 0.12, M2, 16), cx + 2.15, 1.12, -0.6), en(lampara, cx + 2.15, 1.45, -0.6));
    choques.push({ x: cx + 2.15, z: -0.6, r: 0.3 });
    luces.push({ o: lampara, i });
    const cuadro = lienzoTexto(720, 400, (x, w, a, visto) => {
      x.fillStyle = visto ? "#fffdf6" : mezclar(pared, "#ffffff", 0.55);
      x.fillRect(0, 0, w, a);
      x.textAlign = "center";
      x.fillStyle = TINTA;
      if (!visto) {
        x.font = letra(200, 700);
        x.globalAlpha = 0.32;
        x.fillText("?", w / 2, a / 2 + 72);
        x.globalAlpha = 1;
        return;
      }
      x.font = letra(44);
      const t = renglones(x, e.concepto, w - 60, 2);
      t.forEach((l, k) => x.fillText(l, w / 2, 62 + k * 50));
      x.font = letra(29, 400);
      x.fillStyle = "#3d5a53";
      renglones(x, e.imagen, w - 70, 7).forEach((l, k) => x.fillText(l, w / 2, 78 + t.length * 50 + k * 37));
    });
    cuadro.pintar(false);
    cuadros.push(cuadro);
    g.add(en(caja(2.66, 1.52, 0.08, M2, 0.04), cx, 4.35, -FONDO + 0.05), en(suelto(cartel(2.5, 1.38, cuadro, { luz: 0.2 })), cx, 4.35, -FONDO + 0.1));
    choques.push({ x: cx, z: -1.35, w: 1.35, f: 0.75 });
    puntos.push({ i, pos: new T.Vector3(cx, 0, -1.2), parada: { x: cx - 2.35, z: 0.3 }, radio: 3.05, exacto: true, alto: 1.8, ancho: 1.3, titulo: e.lugar, verbo: "Recordar", dice,
      rotulo: { texto: `${i + 1}. ${e.lugar}`, alto: 6.0, lejos: 17, color: tono }, al: () => estacion(i) });
  });

  // La salida
  g.add(en(letrero("Salir", 1.1), x0 + 0.8, 0, PASILLO - 0.7));
  puntos.push({ pos: new T.Vector3(x0 + 0.7, 0, PASILLO - 0.5), radio: 1.5, alto: 1.7, titulo: "Salir de la casa", verbo: "Volver al aula", al: () => ir("#/aula") });
  if (amb.lamparas > 0.05) for (let i = 0; i < Math.min(5, Math.ceil(n / 2)); i++) { const l = new T.PointLight("#ffd29a", 26 * amb.lamparas, 15, 1.6); l.position.set(x0 + (L * (i + 0.5)) / Math.min(5, Math.ceil(n / 2)), 3.7, 0.2); scene.add(l); }
  scene.add(new T.AmbientLight("#ffe9cc", amb.noche ? 0.5 : 0.12));
  fundir(g);

  // Las cajas llegan despues de la casa, de la primera a la ultima. Sin ellas el recorrido sigue igual.
  (async () => {
    for (const [i, e] of p.estaciones.entries()) {
      const c = await objetosDe(e, color);
      if (fuera) return;
      c.raiz.position.set(x0 + ANCHO * (i + 0.5) - 0.05, 0.03, -1.35);
      scene.add(c.raiz);
      cajas[i] = c;
    }
    for (const c of cajas) if (!fuera) await c.armar();
  })().catch((x) => console.warn("Sin objetos 3D:", x.message));

  // Primero se intenta recordar; la respuesta sale despues.
  async function estacion(i) {
    const e = p.estaciones[i], ya = cuadros[i].visto;
    if (!ya) {
      const ver = await dialogo({ titulo: e.lugar, sub: `Estación ${i + 1} de ${n}. ${e.reps ? recuerdo(e)[1] + "." : ""}`,
        cuerpo: h("p", { style: { fontSize: "17px" } }, "Mira este lugar. ¿Qué imagen dejaste aquí y qué idea guarda? Dilo en voz alta antes de verla."),
        acciones: [{ texto: "Sigo pensando" }, { texto: "Ver qué hay aquí", clase: "primario", valor: true }] });
      if (!ver) return;
      cuadros[i].visto = true;
      cuadros[i].pintar(true);
      vistas++;
      son("abrir");
      escena.alAvanzar?.();
      await cajas[i]?.abrir().catch(() => {});
      if (fuera) return;
    }
    const sigue = i + 1 < n;
    const que = await dialogo({ titulo: e.concepto, sub: `${i + 1}. ${e.lugar}`,
      cuerpo: h("div", { class: "estacion", color }, h("div", { class: "imagen" }, e.imagen), e.explicacion ? h("div", { class: "explicacion" }, e.explicacion) : null),
      acciones: [{ texto: "Cerrar" }, sigue ? { texto: "Ir a la siguiente", clase: "primario", valor: "sigue" } : { texto: "Terminar el recorrido", clase: "primario", valor: "fin" }] });
    if (que === "sigue") escena.motorIr?.(puntos[i + 1]);
    if (que === "fin") {
      if (!terminado) son("logro");
      terminado = true;
      escena.alAvanzar?.();
      const ya2 = await dialogo({ titulo: "Recorrido completo", sub: `${vistas} de ${n} estaciones vistas.`, cuerpo: h("p", "Ahora comprueba cuánto quedó: repasa las tarjetas de este palacio."),
        acciones: [{ texto: "Quedarme en la casa" }, { texto: "Repasar sus tarjetas", clase: "primario", valor: true }] });
      if (ya2) ir(`#/estudio/repaso?palacio=${p.id}`);
    }
  }

  const escena = {
    scene, cielo, choques, puntos, sombra: 15, paso: 5.2, nivelMar: -1.2,
    limites: { x0, x1: -x0, z0: -FONDO, z1: PASILLO },
    camara: { dist: 11.4, pitch: 0.3, yaw: 0, sigue: 0, min: 4, max: 20 },
    inicio: { x: x0 + ANCHO * 0.72, z: PASILLO * 0.45, giro: Math.PI * 0.85 },
    suelo: (x, z) => (Math.abs(x) > L / 2 - 0.4 || z < -FONDO + 0.35 || z > PASILLO - 0.25 ? null : 0),
    mision: () => {
      const falta = p.estaciones.findIndex((_, i) => !cuadros[i].visto);
      return h("div", { class: "mision-mundo", color }, h("div", { class: "tarjeta" }, h("b", p.titulo),
        h("div", { class: "barra", style: { margin: "8px 0" } }, h("i", { style: { width: `${(100 * vistas) / n}%` } })),
        h("p", { class: "pequeno suave" }, falta < 0 ? "Viste todas las estaciones." : `${vistas} de ${n} estaciones. Sigue: ${p.estaciones[falta].lugar}.`),
        h("div", { class: "fila envuelve", style: { gap: "6px" } }, falta >= 0 ? boton(vistas ? "Ir a la siguiente" : "Empezar", () => escena.motorIr?.(puntos[falta]), "primario chico") : null,
          h("a", { class: "boton chico", href: `#/estudio/repaso?palacio=${p.id}` }, ico("estudio"), "Repasar"), h("a", { class: "boton chico fantasma", href: `#/palacio/${p.id}` }, "Ver y editar"))));
    },
    salir() { fuera = true; },
    tick(dt) { for (const c of cajas) c?.tick(dt); for (const l of luces) { l.o.position.y = 1.45 + Math.sin(reloj.value * 1.6 + l.i) * 0.05; l.o.material.emissiveIntensity = 1 + Math.sin(reloj.value * 2 + l.i) * 0.25; } },
  };
  return escena;
}
