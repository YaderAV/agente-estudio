// =============================================================
// Piezas del aula 3D: materiales, formas, el personaje, el tutor, y lo
// que comparten las escenas (cielo, mar, carteles). Todo esto se
// dibuja con geometria; solo los objetos de los palacios son modelos (objetos3d.js).
// =============================================================

import * as T from "../lib/tres.js";

export const TINTA = "#17302b", TIZA = "#eef3ea", SOL = "#ffc93c", ORO = "#ffcf4a";

// El mismo numero siempre para la misma semilla: el mundo de una materia
// se ve igual cada vez que entras.
export function azar(semilla) {
  let a = 0;
  for (const c of String(semilla)) a = (Math.imul(a, 31) + c.charCodeAt(0)) | 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// ---------- materiales (se comparten entre escenas) ----------

export const reloj = { value: 0 };           // segundos, para el viento y el mar
const guardados = new Map();

// brillo: que tanto alumbra por si mismo. viento: se mece con el aire.
export function mat(color, { rug = 0.82, metal = 0, brillo = 0, plano = false, viento = 0, op = 1, doble = false } = {}) {
  const clave = [color, rug, metal, brillo, plano, viento, op, doble].join();
  if (guardados.has(clave)) return guardados.get(clave);
  const m = new T.MeshStandardMaterial({ color, roughness: rug, metalness: metal, flatShading: plano,
    transparent: op < 1, opacity: op, side: doble ? T.DoubleSide : 0 });
  if (brillo) {
    m.emissive = new T.Color(color);
    m.emissiveIntensity = brillo;
  }
  if (viento) {
    m.onBeforeCompile = (s) => {
      s.uniforms.uReloj = reloj;
      s.vertexShader = "uniform float uReloj;\n" + s.vertexShader.replace("#include <begin_vertex>", `#include <begin_vertex>
        vec4 enMundo = modelMatrix * vec4(position, 1.0);
        float fuerza = ${viento.toFixed(3)} * clamp(position.y * .35, 0., 1.6);
        transformed.x += sin(uReloj * 1.5 + enMundo.x * .6 + enMundo.z * .4) * fuerza;
        transformed.z += cos(uReloj * 1.2 + enMundo.z * .7) * fuerza * .6;`);
    };
    m.customProgramCacheKey = () => "viento" + viento;
  }
  guardados.set(clave, m);
  return m;
}

export const mezclar = (a, b, t) => "#" + new T.Color(a).lerp(new T.Color(b), t).getHexString();

// ---------- formas ----------

function malla(geo, color, op) {
  const m = new T.Mesh(geo, typeof color === "object" ? color : mat(color, op));
  m.castShadow = m.receiveShadow = true;
  return m;
}
export const caja = (w, a, f, color, r = 0.05, op) => malla(new T.RoundedBoxGeometry(w, a, f, 2, Math.min(r, w / 2.01, a / 2.01, f / 2.01)), color, op);
export const cil = (r1, r2, a, color, lados = 20, op) => malla(new T.CylinderGeometry(r1, r2, a, lados), color, op);
export const cono = (r, a, color, lados = 14, op) => malla(new T.ConeGeometry(r, a, lados), color, op);
export const bola = (r, color, op, detalle = 18) => malla(new T.SphereGeometry(r, detalle, Math.ceil(detalle * 0.7)), color, op);
export const roca = (r, color, op = { plano: true }) => malla(new T.DodecahedronGeometry(r, 0), color, op);
export const mata = (r, color, op = { plano: true, viento: 0.03 }) => malla(new T.IcosahedronGeometry(r, 1), color, op);
export const capsula = (r, largo, color, op) => malla(new T.CapsuleGeometry(r, largo, 6, 14), color, op);
export const aro = (r, grosor, color, op, arco = Math.PI * 2) => malla(new T.TorusGeometry(r, grosor, 10, 36, arco), color, op);

export function en(o, x = 0, y = 0, z = 0, ry = 0, rx = 0, rz = 0) {
  o.position.set(x, y, z);
  o.rotation.set(rx, ry, rz);
  return o;
}
export const grupo = (...hijos) => {
  const g = new T.Group();
  for (const x of hijos.flat()) if (x) g.add(x);
  return g;
};
export const suelto = (o) => { o.userData.suelto = true; return o; };
export const sinSombra = (o) => { o.traverse((x) => { x.castShadow = false; }); return o; };

// Une todo lo quieto de un grupo en una malla por material: de cientos de
// dibujos por cuadro se pasa a unas decenas. Lo marcado "suelto" (lo que
// se anima o lleva imagen) se queda aparte.
export function fundir(raiz) {
  raiz.updateMatrixWorld(true);
  const base = raiz.matrixWorld.clone().invert(), por = new Map(), quitar = [];
  (function ver(o) {
    if (o.userData.suelto) return;
    if (o.isMesh && !o.isInstancedMesh && !o.material.map) {
      const clave = `${o.material.uuid}${o.castShadow}${o.receiveShadow}`;
      if (!por.has(clave)) por.set(clave, { material: o.material, da: o.castShadow, recibe: o.receiveShadow, geos: [] });
      let g = o.geometry.index ? o.geometry.toNonIndexed() : o.geometry.clone();
      for (const k of Object.keys(g.attributes)) if (k !== "position" && k !== "normal") g.deleteAttribute(k);
      g.applyMatrix4(new T.Matrix4().multiplyMatrices(base, o.matrixWorld));
      por.get(clave).geos.push(g);
      quitar.push(o);
    }
    for (const x of [...o.children]) ver(x);
  })(raiz);
  for (const o of quitar) {
    o.geometry.dispose();
    // Quien tenga hijos sueltos se queda como grupo vacio, para no moverlos.
    if (o.children.length) o.geometry = new T.BufferGeometry();
    else o.removeFromParent();
  }
  for (const { material, da, recibe, geos } of por.values()) {
    const m = new T.Mesh(T.mergeGeometries(geos), material);
    geos.forEach((g) => g.dispose());
    m.castShadow = da;
    m.receiveShadow = recibe;
    raiz.add(m);
  }
  return raiz;
}

// ---------- carteles: texto dibujado en un lienzo ----------

export function lienzoTexto(ancho, alto, dibujar) {
  const c = document.createElement("canvas");
  c.width = ancho;
  c.height = alto;
  const tex = new T.CanvasTexture(c);
  tex.colorSpace = T.SRGBColorSpace;
  tex.anisotropy = 8;
  tex.pintar = (...datos) => {
    const x = c.getContext("2d");
    x.clearRect(0, 0, ancho, alto);
    dibujar(x, ancho, alto, ...datos);
    tex.needsUpdate = true;
  };
  return tex;
}
// Un plano con imagen. luz: cuanto se ve por si mismo, para leerlo de noche.
export function cartel(w, a, tex, { luz = 0.35, trans = false } = {}) {
  const m = new T.Mesh(new T.PlaneGeometry(w, a), new T.MeshStandardMaterial({ map: tex, roughness: 0.9, transparent: trans,
    emissive: "#ffffff", emissiveMap: tex, emissiveIntensity: luz }));
  m.receiveShadow = true;
  return m;
}
// Parte un texto en renglones que quepan; el ultimo se corta con "…".
export function renglones(x, texto, ancho, max = 2) {
  const out = [];
  let r = "";
  for (const p of String(texto).split(/\s+/)) {
    if (r && x.measureText(`${r} ${p}`).width > ancho) {
      out.push(r);
      r = p;
    } else r = r ? `${r} ${p}` : p;
  }
  out.push(r);
  if (out.length > max) {
    out.length = max;
    out[max - 1] += "…";
  }
  return out.map((l) => {
    while (x.measureText(l).width > ancho && l.length > 2) l = l.replace(/.…?$/, "") + "…";
    return l;
  });
}
export const letra = (px, peso = 600) => `${peso} ${px}px Fredoka, system-ui, sans-serif`;

// ---------- emblema de cada materia ----------
// Sale de su nombre, asi una materia nueva tambien trae el suyo.

const EMBLEMAS = [
  [/dato|sql/i, (x) => { for (const y of [-26, 0, 26]) { x.beginPath(); x.ellipse(0, y - 9, 34, 11, 0, 0, 7); x.stroke(); x.beginPath(); x.moveTo(-34, y - 9); x.lineTo(-34, y + 7); x.ellipse(0, y + 7, 34, 11, 0, Math.PI, 0, true); x.lineTo(34, y - 9); x.stroke(); } }],
  [/\bred(es)?\b|comunicaci/i, (x) => { const p = [[0, -34], [-34, 4], [34, 4], [-16, 36], [18, 36]]; for (const [a, b] of [[0, 1], [0, 2], [1, 3], [2, 4], [1, 2]]) { x.beginPath(); x.moveTo(...p[a]); x.lineTo(...p[b]); x.stroke(); } for (const [a, b] of p) { x.beginPath(); x.arc(a, b, 10, 0, 7); x.fill(); } }],
  [/c[oó]digo|cripto|algoritm|program|software|compilador/i, (x) => { x.beginPath(); x.moveTo(-16, -26); x.lineTo(-40, 0); x.lineTo(-16, 26); x.moveTo(16, -26); x.lineTo(40, 0); x.lineTo(16, 26); x.stroke(); }],
  [/comput|arquitec|digital|electr|sistema|operativo/i, (x) => { x.strokeRect(-24, -24, 48, 48); x.strokeRect(-9, -9, 18, 18); for (const k of [-14, 0, 14]) { x.beginPath(); x.moveTo(k, -24); x.lineTo(k, -38); x.moveTo(k, 24); x.lineTo(k, 38); x.moveTo(-24, k); x.lineTo(-38, k); x.moveTo(24, k); x.lineTo(38, k); x.stroke(); } }],
  [/proyecto|financ|econom|administ|contab|costos|empresa/i, (x) => { for (const [a, h] of [[-32, 26], [-8, 44], [16, 66]]) x.fillRect(a, 34 - h, 16, h); x.beginPath(); x.moveTo(-40, 38); x.lineTo(40, 38); x.stroke(); }],
  [/investig|metodolog|m[eé]todo/i, (x) => { x.beginPath(); x.arc(-7, -7, 24, 0, 7); x.stroke(); x.beginPath(); x.moveTo(11, 11); x.lineTo(34, 34); x.stroke(); }],
  [/global|ingl[eé]s|idioma|internac|peer|cultura|geogr/i, (x) => { x.beginPath(); x.arc(0, 0, 35, 0, 7); x.stroke(); x.beginPath(); x.ellipse(0, 0, 15, 35, 0, 0, 7); x.stroke(); x.beginPath(); x.moveTo(-35, 0); x.lineTo(35, 0); x.stroke(); }],
  [/f[ií]sic|qu[ií]mic|[aá]tom/i, (x) => { for (const g of [0, 1.05, 2.1]) { x.beginPath(); x.ellipse(0, 0, 38, 14, g, 0, 7); x.stroke(); } x.beginPath(); x.arc(0, 0, 6, 0, 7); x.fill(); }],
  [/c[aá]lculo|matem|[aá]lgebra|ecuac|estad|probab|num[eé]r|discret/i, (x) => { x.beginPath(); x.moveTo(26, -32); x.lineTo(-24, -32); x.lineTo(8, 0); x.lineTo(-24, 32); x.lineTo(26, 32); x.stroke(); }],
];
const LIBRO = (x) => { x.beginPath(); x.moveTo(0, -22); x.quadraticCurveTo(-20, -36, -38, -26); x.lineTo(-38, 26); x.quadraticCurveTo(-20, 16, 0, 30); x.quadraticCurveTo(20, 16, 38, 26); x.lineTo(38, -26); x.quadraticCurveTo(20, -36, 0, -22); x.lineTo(0, 30); x.stroke(); };

export function emblema(x, nombre, cx, cy, tam, color) {
  x.save();
  x.translate(cx, cy);
  x.scale(tam / 100, tam / 100);
  x.strokeStyle = x.fillStyle = color;
  x.lineWidth = 7;
  x.lineCap = x.lineJoin = "round";
  (EMBLEMAS.find(([re]) => re.test(nombre))?.[1] || LIBRO)(x);
  x.restore();
}

// ---------- el personaje ----------

export const ASPECTO = { piel: "#e2a67c", pelo: "#3a2a22", ropa: "#f2683c", morral: "#2f6fb5", peinado: "corto", extra: "nada" };
export const OPCIONES = {
  piel: ["#f6cfae", "#e2a67c", "#bd7c50", "#8a5533", "#5c3826"],
  pelo: ["#241d1b", "#3a2a22", "#7a4a26", "#c98a3b", "#b5452c", "#8d8f98", "#3f6fd1", "#c45fae"],
  ropa: ["#f2683c", "#f0b429", "#2e9c74", "#2f86c9", "#7a5bd0", "#d64f7f", "#39424a", "#f3efe4"],
  morral: ["#2f6fb5", "#c4432f", "#2e7d5b", "#6d4bb0", "#d99a2b", "#39424a"],
  peinado: [["corto", "Corto"], ["largo", "Largo"], ["rizado", "Rizado"], ["mona", "Moña"]],
  extra: [["nada", "Nada"], ["gafas", "Gafas"], ["audifonos", "Audífonos"], ["gorra", "Gorra"], ["birrete", "Birrete"]],
};

export function crearPersonaje(aspecto) {
  const raiz = new T.Group(), cuerpo = new T.Group();
  raiz.add(cuerpo);
  let partes = {};

  function vestir(a) {
    a = { ...ASPECTO, ...a };
    cuerpo.traverse((o) => o.geometry?.dispose());
    cuerpo.clear();
    const piel = a.piel, pantalon = "#35506e";
    const pierna = (x) => {
      const g = en(grupo(en(capsula(0.1, 0.2, pantalon), 0, -0.17, 0), en(caja(0.21, 0.13, 0.32, "#f4f1e8", 0.06), 0, -0.36, 0.04)), x, 0.43, 0);
      return g;
    };
    const brazo = (x) => en(grupo(en(capsula(0.082, 0.2, a.ropa), 0, -0.13, 0), en(bola(0.088, piel), 0, -0.32, 0)), x, 0.86, 0, 0, 0, x > 0 ? 0.22 : -0.22);
    const torso = grupo(
      en(malla(new T.LatheGeometry([[0, 0], [0.24, 0.01], [0.275, 0.1], [0.25, 0.32], [0.16, 0.5], [0, 0.52]].map(([x, y]) => new T.Vector2(x, y)), 22), a.ropa), 0, 0.42, 0),
      en(caja(0.4, 0.44, 0.2, a.morral, 0.09), 0, 0.68, -0.27),
      en(caja(0.28, 0.2, 0.1, mezclar(a.morral, "#000000", 0.18), 0.05), 0, 0.6, -0.39),
      en(caja(0.05, 0.4, 0.06, a.morral, 0.02), 0.14, 0.72, 0.2, 0, -0.12), en(caja(0.05, 0.4, 0.06, a.morral, 0.02), -0.14, 0.72, 0.2, 0, -0.12));

    const cabeza = en(new T.Group(), 0, 1.2, 0);
    const cara = bola(0.35, piel, undefined, 26);
    cara.scale.set(1, 0.95, 0.94);
    const ojo = (x) => { const o = en(bola(0.043, "#201a1a", { rug: 0.25 }), x, -0.01, 0.318); o.scale.set(0.85, 1.35, 0.5); return o; };
    const ojos = grupo(ojo(0.125), ojo(-0.125));
    const mejilla = (x) => { const o = en(bola(0.05, mezclar(piel, "#ff5b4d", 0.4)), x, -0.1, 0.285); o.scale.set(1.1, 0.7, 0.4); return o; };
    const boca = en(aro(0.045, 0.012, "#7a3527", undefined, Math.PI), 0, -0.09, 0.325, 0, 0, Math.PI);
    cabeza.add(cara, ojos, mejilla(0.2), mejilla(-0.2), boca, en(bola(0.07, piel), 0.34, -0.02, 0), en(bola(0.07, piel), -0.34, -0.02, 0));

    // Pelo: un casquete que deja libre la cara y lo propio de cada peinado.
    const casco = malla(new T.SphereGeometry(0.385, 24, 14, 0, Math.PI * 2, 0, Math.PI * 0.5), a.pelo);
    en(casco, 0, 0.035, -0.035, 0, -0.32);
    cabeza.add(casco);
    if (a.peinado === "corto") for (const [x, y, z, r] of [[0.13, 0.3, 0.2, 0.12], [-0.05, 0.33, 0.21, 0.13], [-0.2, 0.26, 0.17, 0.1], [0, 0.38, 0.02, 0.15]]) cabeza.add(en(bola(r, a.pelo), x, y, z));
    if (a.peinado === "rizado") for (let i = 0; i < 17; i++) { const g = i * 2.4, k = 0.16 + (i / 17) * 0.24; cabeza.add(en(bola(0.13, a.pelo), Math.cos(g) * k, 0.4 - (i / 17) * 0.24, Math.sin(g) * k - 0.05)); }
    if (a.peinado === "largo") {
      const melena = en(bola(0.36, a.pelo), 0, -0.14, -0.12);
      melena.scale.set(1.06, 1.12, 0.72);
      cabeza.add(melena, en(bola(0.13, a.pelo), 0.14, 0.27, 0.23), en(bola(0.13, a.pelo), -0.1, 0.29, 0.23));
    }
    if (a.peinado === "mona") cabeza.add(en(bola(0.17, a.pelo), 0, 0.47, -0.12), en(bola(0.12, a.pelo), 0.12, 0.28, 0.22), en(bola(0.12, a.pelo), -0.12, 0.28, 0.22));

    if (a.extra === "gafas") cabeza.add(en(aro(0.095, 0.014, "#2a2422"), 0.128, -0.01, 0.335), en(aro(0.095, 0.014, "#2a2422"), -0.128, -0.01, 0.335), en(caja(0.07, 0.018, 0.018, "#2a2422", 0.005), 0, 0, 0.345));
    if (a.extra === "audifonos") cabeza.add(en(aro(0.4, 0.028, "#2c3138", undefined, Math.PI), 0, 0.02, 0), en(cil(0.115, 0.115, 0.1, SOL), 0.39, -0.02, 0, 0, 0, Math.PI / 2), en(cil(0.115, 0.115, 0.1, SOL), -0.39, -0.02, 0, 0, 0, Math.PI / 2));
    if (a.extra === "gorra") {
      const copa = malla(new T.SphereGeometry(0.405, 24, 12, 0, Math.PI * 2, 0, Math.PI * 0.46), a.morral);
      const visera = en(cil(0.3, 0.3, 0.035, a.morral, 24), 0, 0.12, 0.3, 0, 0.16);
      cabeza.add(en(copa, 0, 0.06, -0.01, 0, -0.1), visera);
    }
    if (a.extra === "birrete") {
      cabeza.add(en(cil(0.34, 0.37, 0.18, "#22262e", 24), 0, 0.32, 0), en(caja(0.86, 0.045, 0.86, "#22262e", 0.02), 0, 0.42, 0, Math.PI / 4),
        en(cil(0.012, 0.012, 0.3, SOL, 6), 0.4, 0.29, 0.1), en(cono(0.045, 0.12, SOL, 8), 0.4, 0.12, 0.1), en(bola(0.035, SOL), 0, 0.45, 0));
    }
    partes = { ojos, cabeza, torso, izq: pierna(-0.13), der: pierna(0.13), brIzq: brazo(-0.29), brDer: brazo(0.29) };
    cuerpo.add(torso, cabeza, partes.izq, partes.der, partes.brIzq, partes.brDer);
  }

  let fase = 0, ritmo = 0, parpadeo = 2, saludo = 0;
  // velocidad: 0 quieto, 1 caminando, mas de 1 corriendo.
  function animar(dt, velocidad) {
    ritmo += (velocidad - ritmo) * Math.min(1, dt * 10);
    const antes = Math.sin(fase);
    fase += dt * (ritmo > 0.05 ? 7 + ritmo * 4.5 : 0);
    const s = Math.sin(fase) * Math.min(1, ritmo), t = reloj.value;
    partes.izq.rotation.x = s * 0.85;
    partes.der.rotation.x = -s * 0.85;
    partes.brIzq.rotation.x = -s * 0.75;
    partes.brDer.rotation.x = saludo > 0 ? -2.7 : s * 0.75;
    partes.brDer.rotation.z = saludo > 0 ? 0.35 + Math.sin(t * 14) * 0.35 : 0.22;
    saludo = Math.max(0, saludo - dt);
    cuerpo.position.y = Math.abs(Math.cos(fase)) * 0.055 * Math.min(1, ritmo) + Math.sin(t * 2.2) * 0.008;
    cuerpo.rotation.x = ritmo * 0.07;
    partes.cabeza.rotation.z = s * 0.04;
    partes.cabeza.rotation.y = ritmo < 0.1 ? Math.sin(t * 0.6) * 0.18 : 0;
    parpadeo -= dt;
    if (parpadeo < 0) parpadeo = 2 + Math.random() * 3;
    partes.ojos.scale.y = parpadeo < 0.12 ? 0.1 : 1;
    return ritmo > 0.3 && Math.sign(antes) !== Math.sign(Math.sin(fase));   // un paso: para el sonido
  }
  vestir(aspecto);
  return { raiz, vestir, animar, saludar: () => { saludo = 1.6; } };
}

// ---------- el tutor (abre el chat con el agente) ----------

export function crearRobot() {
  const g = new T.Group(), flota = new T.Group();
  const cabeza = en(new T.Group(), 0, 0.62, 0);
  const ojo = (x) => { const o = en(bola(0.062, "#8ff5d2", { brillo: 1.6 }), x, 0.02, 0.36); o.scale.set(1, 1.5, 0.4); return o; };
  const ojos = grupo(ojo(0.13), ojo(-0.13));
  cabeza.add(caja(0.86, 0.66, 0.6, "#f7f4ea", 0.24), en(caja(0.68, 0.46, 0.12, "#16322c", 0.12), 0, 0, 0.28), ojos,
    en(aro(0.06, 0.014, "#8ff5d2", { brillo: 1.4 }, Math.PI), 0, -0.1, 0.355, 0, 0, Math.PI),
    en(cil(0.02, 0.02, 0.2, "#9aa7a2", 8), 0, 0.42, 0), en(bola(0.075, SOL, { brillo: 0.9 }), 0, 0.55, 0),
    en(cil(0.13, 0.13, 0.1, SOL), 0.46, 0, 0, 0, 0, Math.PI / 2), en(cil(0.13, 0.13, 0.1, SOL), -0.46, 0, 0, 0, 0, Math.PI / 2));
  const mano = (x) => en(bola(0.11, "#f7f4ea"), x, 0.02, 0.1);
  const izq = mano(-0.52), der = mano(0.52);
  const cuerpo = en(bola(0.33, "#f7f4ea"), 0, 0, 0);
  cuerpo.scale.set(1, 1.05, 0.9);
  flota.add(cabeza, cuerpo, izq, der, en(caja(0.24, 0.17, 0.08, SOL, 0.05), 0, 0.04, 0.27), en(cono(0.17, 0.3, "#7fe9ff", 16, { brillo: 1.2, op: 0.55 }), 0, -0.48, 0, 0, Math.PI));
  g.add(flota);
  let parpadeo = 1.5;
  return {
    raiz: suelto(g),
    animar(dt, mira) {
      const t = reloj.value;
      flota.position.y = 1.15 + Math.sin(t * 1.8) * 0.09;
      izq.position.y = Math.sin(t * 1.8 + 1) * 0.06;
      der.position.y = Math.sin(t * 1.8 + 2) * 0.06 + (mira.cerca ? 0.32 + Math.sin(t * 11) * 0.1 : 0);
      const giro = Math.atan2(mira.x - g.position.x, mira.z - g.position.z);
      flota.rotation.y += Math.atan2(Math.sin(giro - flota.rotation.y), Math.cos(giro - flota.rotation.y)) * Math.min(1, dt * 4);
      cabeza.rotation.z = Math.sin(t * 0.9) * 0.06;
      parpadeo -= dt;
      if (parpadeo < 0) parpadeo = 1.6 + Math.random() * 3;
      ojos.scale.y = parpadeo < 0.12 ? 0.12 : 1;
    },
  };
}

// ---------- corona ----------

export function corona(color = ORO, op = { metal: 0.55, rug: 0.28, brillo: 0.35 }) {
  const g = grupo(cil(0.3, 0.27, 0.16, color, 20, op));
  for (let i = 0; i < 5; i++) {
    const a = (i / 5) * Math.PI * 2;
    g.add(en(cono(0.1, 0.26, color, 6, op), Math.cos(a) * 0.23, 0.19, Math.sin(a) * 0.23), en(bola(0.045, "#ff6b57", { brillo: 0.4 }, 8), Math.cos(a) * 0.23, 0.33, Math.sin(a) * 0.23));
  }
  return g;
}

// ---------- la luz segun la hora ----------
// Cada fila es una hora del dia; lo de en medio se mezcla.

const HORAS = [
  // h, cielo arriba, cielo abajo, sol, fuerza, luz de cielo, luz de suelo, fuerza, lamparas
  [0, "#0d1f47", "#2f5486", "#a9c2ff", 2.0, "#a9c0f7", "#76709a", 2.5, 1],
  [5, "#1a2f63", "#6673a6", "#b8c8ff", 2.0, "#afc1f4", "#7a7298", 2.4, 1],
  [6.2, "#5b8fd0", "#ffc59a", "#ffc48f", 2.2, "#d7def5", "#a8836a", 1.3, 0.5],
  [8, "#3f9fe6", "#c9ecff", "#fff0d2", 3.2, "#dff1ff", "#b59a78", 1.55, 0],
  [15.5, "#3a97e0", "#c4e9fb", "#ffeecb", 3.2, "#dff1ff", "#b59a78", 1.55, 0],
  [17.4, "#4b6fc0", "#ffb27a", "#ff9e5c", 2.6, "#f3d6cf", "#a87a5c", 1.3, 0.45],
  [18.6, "#223a78", "#b8789c", "#d3b0ea", 1.9, "#c0b6ee", "#85708c", 2.1, 1],
  [20, "#0d1f47", "#2f5486", "#a9c2ff", 2.0, "#a9c0f7", "#76709a", 2.5, 1],
  [24, "#0d1f47", "#2f5486", "#a9c2ff", 2.0, "#a9c0f7", "#76709a", 2.5, 1],
];
export function ambienteDe(hora) {
  const i = Math.max(1, HORAS.findIndex((f) => f[0] >= hora)), a = HORAS[i - 1], b = HORAS[i], t = (hora - a[0]) / (b[0] - a[0] || 1);
  const color = (k) => new T.Color(a[k]).lerp(new T.Color(b[k]), t), num = (k) => a[k] + (b[k] - a[k]) * t;
  // El sol va de derecha a izquierda; de noche alumbra la luna, quieta.
  const dia = hora > 5.6 && hora < 18.4, g = dia ? ((hora - 5.6) / 12.8) * Math.PI : 1.1;
  return { arriba: color(1), abajo: color(2), sol: color(3), fuerzaSol: num(4), cielo: color(5), suelo: color(6), fuerzaCielo: num(7), lamparas: num(8),
    dir: new T.Vector3(Math.cos(g) * 0.75, Math.max(0.42, Math.sin(g)), 0.55).normalize(), noche: !dia };
}

// Cielo, sol con sombra, estrellas y nubes. Devuelve lo que cambia con la hora.
export function ponerCielo(scene, hora, { niebla = [40, 150], nubes = 9 } = {}) {
  const amb = ambienteDe(hora), r = azar("nubes");
  const domo = new T.Mesh(new T.SphereGeometry(400, 32, 18), new T.ShaderMaterial({
    side: T.BackSide, depthWrite: false, fog: false,
    uniforms: { a: { value: amb.arriba }, b: { value: amb.abajo }, s: { value: amb.sol }, d: { value: amb.dir }, n: { value: amb.noche ? 1 : 0 }, uReloj: reloj },
    vertexShader: "varying vec3 v; void main(){ v = normalize(position); gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.); }",
    fragmentShader: `varying vec3 v; uniform vec3 a,b,s,d; uniform float n,uReloj;
      float az(vec3 p){ return fract(sin(dot(p, vec3(12.98,78.23,37.71))) * 43758.5); }
      void main(){
        float h = clamp(v.y, 0., 1.);
        vec3 c = mix(b, a, pow(h, .55));
        float k = max(dot(normalize(v), d), 0.);
        c += s * (pow(k, 900.) * 6. + pow(k, 60.) * .35 + pow(k, 8.) * .14) * (n > .5 ? .55 : 1.);
        if (n > .5) { vec3 q = floor(v * 150.); float e = az(q); c += step(.9972, e) * smoothstep(.02, .3, v.y) * (.6 + .4 * sin(uReloj * 2. + e * 900.)); }
        gl_FragColor = vec4(c, 1.);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }`,
  }));
  domo.renderOrder = -10;
  domo.frustumCulled = false;
  const sol = new T.DirectionalLight(amb.sol, amb.fuerzaSol), cielo = new T.HemisphereLight(amb.cielo, amb.suelo, amb.fuerzaCielo);
  sol.castShadow = true;
  sol.shadow.camera.near = 1;
  sol.shadow.camera.far = 90;
  sol.shadow.bias = -0.0004;
  sol.shadow.normalBias = 0.035;
  sol.shadow.radius = 3.5;
  scene.add(domo, sol, sol.target, cielo);
  scene.fog = new T.Fog(amb.abajo.clone(), ...niebla);

  const blanca = mat(amb.noche ? "#5b6c9a" : "#ffffff", { rug: 1, plano: true, brillo: amb.noche ? 0 : 0.22 });
  const flotan = Array.from({ length: nubes }, () => {
    const n = new T.Group();
    for (let i = 0; i < 4; i++) { const b = en(mata(3 + r() * 3, blanca), (i - 1.5) * 4.2, r() * 1.6, r() * 2); b.scale.y = 0.55; b.castShadow = b.receiveShadow = false; n.add(b); }
    const a = r() * 7, d = 110 + r() * 70;
    en(n, Math.cos(a) * d, 26 + r() * 26, Math.sin(a) * d, r() * 3);
    fundir(n);
    n.traverse((o) => { if (o.material) { o.material.fog = false; } });
    scene.add(n);
    return n;
  });
  return { amb, sol, mover(dt, donde) {
    domo.position.copy(donde);
    for (const n of flotan) { n.position.x += dt * 0.7; if (n.position.x > donde.x + 190) n.position.x -= 380; }
    // La sombra sigue al personaje, a saltos de un pixel para que no tiemble.
    const paso = (sol.shadow.camera.right * 2) / sol.shadow.mapSize.x, x = Math.round(donde.x / paso) * paso, z = Math.round(donde.z / paso) * paso;
    sol.target.position.set(x, donde.y, z);
    sol.position.set(x, donde.y, z).addScaledVector(amb.dir, 40);
  } };
}

// ---------- el mar ----------
// islas: [x, z, radio]; alrededor de cada una el agua es clara y hay espuma.

export function mar(amb, islas, y = 0) {
  const MAX = 24, lista = Array.from({ length: MAX }, (_, i) => new T.Vector3(...(islas[i] || [9999, 9999, 1])));
  const noche = amb.noche ? 1 : 0;
  const m = new T.Mesh(new T.PlaneGeometry(700, 700, 1, 1).rotateX(-Math.PI / 2), new T.ShaderMaterial({
    fog: true,
    uniforms: T.UniformsUtils.merge([T.UniformsLib.fog, { islas: { value: lista },
      hondo: { value: new T.Color(noche ? "#0d2a4a" : "#1583b8") }, claro: { value: new T.Color(noche ? "#1f6a86" : "#4fd3d0") },
      espuma: { value: new T.Color(noche ? "#9fc6de" : "#ffffff") }, brillo: { value: amb.sol.clone() }, cielo: { value: amb.abajo.clone() } }]),
    vertexShader: `varying vec3 w;
#include <fog_pars_vertex>
      void main(){ vec4 p = modelMatrix * vec4(position,1.); w = p.xyz; vec4 mvPosition = viewMatrix * p; gl_Position = projectionMatrix * mvPosition;
#include <fog_vertex>
      }`,
    fragmentShader: `varying vec3 w; uniform vec3 islas[${MAX}], hondo, claro, espuma, brillo, cielo; uniform float uReloj;
#include <fog_pars_fragment>
      float ola(vec2 p){ return sin(p.x * .9 + uReloj * .8 + sin(p.y * .7 + uReloj * .5)) * sin(p.y * 1.1 - uReloj * .6 + sin(p.x * .5)); }
      void main(){
        float d = 1e4;
        for (int i = 0; i < ${Math.max(1, Math.min(MAX, islas.length))}; i++) {
          vec2 q = w.xz - islas[i].xy; float a = atan(q.y, q.x);
          d = min(d, length(q) - islas[i].z * (1. + .035 * sin(a * 3. + islas[i].x) + .025 * sin(a * 5. + islas[i].y)));
        }
        float o = ola(w.xz) + .5 * ola(w.zx * 2.3 + 4.);
        vec3 c = mix(claro, hondo, smoothstep(0., 13., d + o * .5));
        c = mix(c, cielo, .16 + .1 * o * .5);
        float f = smoothstep(.55, .0, abs(d - .55 - .35 * sin(uReloj * 1.1) - o * .22));
        f = max(f, smoothstep(.2, .0, abs(d - 2.1 - .6 * sin(uReloj * .8 + 1.) - o * .4)) * .55);
        c = mix(c, espuma, f * .85);
        c += brillo * smoothstep(1.12, 1.3, o) * .28 * smoothstep(1., 6., d);
        gl_FragColor = vec4(c, 1.);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
        #include <fog_fragment>
      }`,
  }));
  m.material.uniforms.uReloj = reloj;
  m.position.y = y;
  return m;
}

// ---------- vegetacion y adornos de afuera ----------

// Una hoja de palma: ancha en el medio, en punta, doblada por el nervio y caida.
const PALMA = (() => {
  const n = 7, pos = [], v = (i, s) => { const t = i / n, ancho = 0.3 * Math.sin(Math.PI * Math.min(1, t * 0.86 + 0.1)) * (i % 2 ? 1 : 0.8); return [t * 1.75, 0.55 * Math.sin(t * 2.3) - t * t * 0.95 - Math.abs(s) * 0.11, s * ancho]; };
  for (let i = 0; i < n; i++) for (const s of [-1, 1]) {
    const a = v(i, 0), b = v(i + 1, 0), c = v(i, s), d = v(i + 1, s);
    for (const q of s > 0 ? [a, c, b, b, c, d] : [a, b, c, b, d, c]) pos.push(...q);
  }
  const g = new T.BufferGeometry();
  g.setAttribute("position", new T.Float32BufferAttribute(pos, 3));
  g.computeVertexNormals();
  g.setAttribute("uv", new T.Float32BufferAttribute(new Float32Array((pos.length / 3) * 2), 2));
  return g;
})();
export function palmera(r) {
  const g = new T.Group(), alto = 2.6 + r() * 1.2, giro = r() * 7;
  let x = 0;
  for (let i = 0; i < 6; i++) {
    x += 0.06 * i;
    g.add(en(cil(0.13 - i * 0.008, 0.17 - i * 0.008, alto / 6 + 0.05, i % 2 ? "#a87a4c" : "#b98a59", 8), x, (alto / 6) * (i + 0.5), 0, 0, 0, -0.1));
  }
  for (let i = 0; i < 8; i++) {
    const h = new T.Mesh(PALMA, mat(i % 2 ? "#4fae5c" : "#43a054", { viento: 0.05, plano: true, doble: true }));
    h.castShadow = true;
    const k = 0.85 + r() * 0.3;
    h.scale.set(k, k, k);
    g.add(en(h, x, alto, 0, (i / 8) * Math.PI * 2 + r() * 0.3, 0, (i % 2) * 0.16));
  }
  g.add(en(bola(0.13, "#7a5230", undefined, 8), x + 0.14, alto - 0.12, 0.1), en(bola(0.13, "#7a5230", undefined, 8), x - 0.12, alto - 0.14, 0.05));
  g.rotation.y = giro;
  return g;
}
export function arbusto(r, color = "#4fa35a") {
  const g = new T.Group();
  for (let i = 0; i < 3; i++) g.add(en(mata(0.28 + r() * 0.22, i % 2 ? color : mezclar(color, "#ffffff", 0.12)), (i - 1) * 0.34, 0.22, r() * 0.3));
  return g;
}
export function flor(r, color) {
  const x = 0.3 + r() * 0.2;
  return grupo(en(cil(0.02, 0.025, x, "#4c9a4e", 5, { viento: 0.03 }), 0, x / 2, 0), en(mata(0.1, color), 0, x + 0.04, 0), en(bola(0.045, SOL, undefined, 6), 0, x + 0.12, 0));
}
export function farol(encendido) {
  return grupo(en(cil(0.055, 0.08, 2.1, "#39453f", 8), 0, 1.05, 0), en(caja(0.3, 0.36, 0.3, encendido ? "#ffdf9a" : "#f3ead2", 0.06, { brillo: encendido ? 1.7 : 0.1 }), 0, 2.25, 0),
    en(cono(0.27, 0.2, "#39453f", 4), 0, 2.52, 0, Math.PI / 4));
}
export function letrero(texto, w = 2.2) {
  const tex = lienzoTexto(512, 220, (x, a, b) => {
    x.fillStyle = "#c99a63";
    x.fillRect(0, 0, a, b);
    x.fillStyle = "rgba(90,55,20,.18)";
    for (const y of [58, 118, 172]) x.fillRect(0, y, a, 3);
    x.fillStyle = "#3a2412";
    x.font = letra(54);
    x.textAlign = "center";
    x.textBaseline = "middle";
    const ls = renglones(x, texto, a - 50, 2);
    ls.forEach((l, i) => x.fillText(l, a / 2, b / 2 + (i - (ls.length - 1) / 2) * 62));
  });
  tex.pintar();
  const alto = w * 0.43;
  return grupo(en(cil(0.06, 0.07, 1.5, "#8a5f38", 7), -w * 0.32, 0.72, -0.06), en(cil(0.06, 0.07, 1.5, "#8a5f38", 7), w * 0.32, 0.72, -0.06),
    en(caja(w + 0.12, alto + 0.12, 0.09, "#8a5f38", 0.04), 0, 1.35, -0.02), en(suelto(cartel(w, alto, tex, { luz: 0.25 })), 0, 1.35, 0.035));
}
