// =============================================================
// Los objetos de cada estacion de un palacio. imagen.js dice cuales son;
// aqui se traen sus modelos (hechos en Blender, static/modelos), se les
// escribe su texto y salen de la caja cuando ya intentaste recordarlos.
//
// Nombres que traen los modelos y aqui se mueven (tres/taller.py):
//   gira_ y contra_  dan vueltas de frente       late_  crece y se encoge
//   trompo_          da vueltas sobre su eje      un punto con "ancho" es
//                                                donde va escrito el texto
// =============================================================

import * as T from "../lib/tres.js";
import { mat, caja as cubo, en, mezclar, fundir, suelto, lienzoTexto, cartel, renglones, letra, reloj } from "./piezas.js";
import { queHay, flota } from "./imagen.js";

const SE_MUEVE = /^(gira|contra|trompo|late)_/;
const ANCHO = 3.7;                           // lo que cabe entre el personaje y la lampara
const VARIADOS = ["#e4572e", "#2f86c9", "#57b35f", "#ffc93c", "#7a5bd0", "#d64f7f"];
const quieto = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

// ---------- traer un modelo ----------

const traidos = new Map(), cargador = new T.GLTFLoader();

// De los materiales del archivo a los del aula, que se comparten.
function adaptar(m) {
  const max = (c) => Math.max(c.r, c.g, c.b), brillo = max(m.emissive) > 0.001 ? (max(m.emissive) / max(m.color)) * m.emissiveIntensity : 0;
  return mat("#" + m.color.getHexString(), { rug: +m.roughness.toFixed(2), metal: +m.metalness.toFixed(2), brillo: +brillo.toFixed(2), op: +m.opacity.toFixed(2) });
}

function preparar(escena) {
  const raiz = new T.Group(), mueven = [];
  raiz.add(...escena.children);
  raiz.traverse((o) => {
    if (o.isMesh) {
      const tinte = o.material.name.startsWith("tinte");
      o.material = adaptar(o.material);
      o.castShadow = o.receiveShadow = true;
      if (tinte) o.userData.tinte = true;
    }
    if (SE_MUEVE.test(o.name)) mueven.unshift(o);     // los de adentro primero
  });
  // El tinte se deja con un material propio para poder cambiarlo por copia.
  raiz.traverse((o) => {
    if (!o.userData.tinte) return;
    const k = "tinte" + o.material.uuid;
    if (!traidos.has(k)) traidos.set(k, Object.assign(o.material.clone(), { name: "tinte" }));
    o.material = traidos.get(k);
  });
  for (const o of mueven) suelto(o.isMesh ? o : fundir(o));
  return fundir(raiz);
}

export function traer(nombre) {
  if (!traidos.has(nombre)) {
    traidos.set(nombre, cargador.loadAsync(`/static/modelos/${nombre}.glb`).then((g) => preparar(g.scene)).catch((e) => {
      traidos.delete(nombre);                // la proxima vez se vuelve a intentar
      throw e;
    }));
  }
  return traidos.get(nombre);
}

// ---------- una copia con su color y su texto ----------

function rotular(punto, texto) {
  const { ancho, alto, tinta } = punto.userData, w = 512, a = Math.round((w * alto) / ancho);
  const tex = lienzoTexto(w, a, (x) => {
    x.textAlign = "center";
    x.textBaseline = "middle";
    x.fillStyle = tinta;
    // La letra mas grande con la que cabe entero.
    for (let px = Math.min(a * 0.92, 300); ; px -= 6) {
      x.font = letra(px, 700);
      const max = Math.max(1, Math.floor(a / (px * 1.05))), r = renglones(x, texto, w - 16, max), entero = r.join(" ") === String(texto).split(/\s+/).join(" ");
      if (!entero && px > 34) continue;
      r.forEach((l, i) => x.fillText(l, w / 2, a / 2 + (i - (r.length - 1) / 2) * px * 1.05 + px * 0.05));
      break;
    }
  });
  tex.pintar();
  const c = cartel(ancho, alto, tex, { luz: 0.25, trans: true });
  c.position.z = 0.004;
  punto.add(suelto(c));
}

async function copia(nombre, { texto, color }) {
  const o = (await traer(nombre)).clone(true);
  const tenido = color && mat(color);
  let punto = null;
  o.traverse((x) => {
    if (x.material?.name === "tinte" && tenido) x.material = tenido;
    if (x.userData.ancho) punto = x;
  });
  if (texto && punto) rotular(punto, texto);
  return o;
}

// ---------- lo que hay en una estacion ----------

// Devuelve { raiz, tick(dt), abrir() }. abrir() destapa la caja y resuelve cuando ya se ve todo.
export async function objetosDe(e, color) {
  const raiz = new T.Group(), lista = queHay(e.imagen, e.concepto, e.lugar), vuela = flota(e.imagen);
  const caja = await copia("sorpresa", { color }), tapa = caja.children.find((o) => o.name.startsWith("tapa"));
  raiz.add(caja);
  let piezas = null, t = -1, mueven = [], lista3d = null, tarima = null, avisar = null;

  const armar = () => (lista3d ||= (async () => {
    const pedidas = lista.flatMap((c) => c.copias.map((x, k) => ({ ...x, modelo: x.modelo || c.modelo, color: x.color || (c.copias.length > 1 && c.modelo !== "vidrio" ? VARIADOS[k % 6] : null) })));
    const hechas = (await Promise.allSettled(pedidas.map(async (x) => ({ x, o: await copia(x.modelo, x) })))).filter((r) => r.status === "fulfilled").map((r) => r.value);
    for (const p of hechas) {
      const b = new T.Box3().setFromObject(p.o);
      p.alto = b.max.y * p.x.tam;
      p.w = (b.max.x - b.min.x) * p.x.tam;
      p.cx = ((b.max.x + b.min.x) / 2) * p.x.tam;
    }
    // Hasta tres van en una fila si caben sin encogerse mucho; si no, los mas altos suben a una tarima atras.
    const total = hechas.reduce((s, p) => s + p.w, 0);
    const iguales = lista.length === 1, dos = hechas.length > 3 || (hechas.length === 3 && total >= 4.9), orden = dos && !iguales ? [...hechas].sort((a, b) => b.alto - a.alto) : hechas;
    const corte = hechas.length === 3 && !iguales ? 1 : Math.ceil(hechas.length / 2), filas = dos ? [orden.slice(0, corte), orden.slice(corte)] : [hechas];
    const cabe = (f) => Math.min(hechas.length === 1 ? 1.3 : 1.08, (ANCHO - 0.16 * (f.length - 1)) / f.reduce((s, p) => s + p.w, 0)), parejo = Math.min(...filas.map(cabe));
    filas.forEach((f, k) => {
      const suma = f.reduce((s, p) => s + p.w, 0), aire = 0.16 * (f.length - 1), esc = iguales ? parejo : cabe(f);
      let x = -(suma * esc + aire) / 2;
      for (const p of f) {
        const e = dos && !k ? Math.min(esc, 1.75 / p.alto) : esc;      // en la tarima, sin llegar a las luces del techo
        p.tam = p.x.tam * e;
        p.o.position.set(x + (p.w * esc) / 2 - p.cx * e, (p.y = filas.length > 1 && !k ? 0.62 : 0), filas.length === 1 ? 0 : k ? 0.72 : -0.62);
        x += p.w * esc + 0.16;
      }
    });
    if (filas.length > 1) {
      const t = suelto(cubo(ANCHO + 0.1, 0.6, 1.05, mezclar(color, "#ffffff", 0.35), 0.08));
      raiz.add(en(t, 0, 0.3, -0.62));
      t.visible = false;
      tarima = t;
    }
    hechas.forEach((p, i) => {
      p.i = i;
      p.o.visible = false;
      raiz.add(p.o);
      p.o.traverse((o) => { if (SE_MUEVE.test(o.name)) mueven.push({ o, tipo: o.name.split("_")[0], fase: i + mueven.length, tam: o.scale.clone() }); });
    });
    piezas = hechas;
  })());

  const rebote = (k) => (k <= 0 ? 0 : k >= 1 ? 1 : 1 + 2.4 * (k - 1) ** 3 + 1.4 * (k - 1) ** 2);
  return {
    raiz, armar,
    async abrir() {
      await armar();
      if (t < 0) t = quieto() ? 9 : 0;
      // Se espera a la animacion, no al reloj: en un equipo cargado va mas lento.
      await new Promise((ok) => { avisar = ok; setTimeout(ok, quieto() ? 150 : 5000); });
    },
    tick(dt) {
      if (t < 0) {                           // cerrada: se menea de vez en cuando
        const s = Math.max(0, Math.sin(reloj.value * 0.9 + e.orden * 1.7) - 0.9) * 10;
        if (!quieto()) caja.rotation.z = Math.sin(reloj.value * 26) * 0.035 * s;
        return;
      }
      if (t < 4) {
        t += dt;
        if (t > 1.2 + 0.11 * piezas.length) avisar?.();
        if (tapa) {
          tapa.position.y = 0.84 + Math.sin(Math.min(1, t / 0.7) * Math.PI * 0.62) * 2.1;
          tapa.rotation.z = t * 3.4;
        }
        const s = Math.max(0, 1 - Math.max(0, t - 0.32) / 0.38);
        caja.scale.setScalar(Math.max(0.001, s * (1 + 0.16 * Math.sin(Math.min(1, t / 0.3) * Math.PI))));
        caja.visible = s > 0;
      } else caja.visible = false;
      if (tarima) {
        const k = Math.min(1, Math.max(0, (t - 0.3) / 0.35));
        tarima.visible = k > 0;
        tarima.scale.y = Math.max(0.01, k);
        tarima.position.y = 0.3 * k;
      }
      for (const p of piezas) {
        const k = (t - 0.42 - p.i * 0.11) / 0.55;
        p.o.visible = k > 0;
        p.o.scale.setScalar(Math.max(0.001, p.tam * rebote(k)));
        p.o.position.y = p.y + (k < 1 ? Math.sin(Math.max(0, k) * Math.PI) * 0.7 : 0) + (vuela ? 0.28 + Math.sin(reloj.value * 1.7 + p.i * 1.3) * 0.1 : 0);
      }
      if (quieto()) return;
      for (const m of mueven) {
        if (m.tipo === "gira") m.o.rotation.z -= dt * 1.1;
        else if (m.tipo === "contra") m.o.rotation.z += dt * 1.9;
        else if (m.tipo === "trompo") m.o.rotation.y += dt * 1.2;
        else m.o.scale.copy(m.tam).multiplyScalar(1 + Math.sin(reloj.value * 5 + m.fase * 1.9) * 0.08);
      }
    },
  };
}
