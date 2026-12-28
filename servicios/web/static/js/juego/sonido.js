// =============================================================
// Sonidos cortos, hechos con osciladores: no hay archivos de audio.
// Se apagan en Ajustes; en el celular empiezan apagados.
// =============================================================

import { guardado } from "../nucleo.js";

let ctx = null, encendido = guardado.leer("sonido", !matchMedia("(pointer: coarse)").matches);

export const suena = () => encendido;
export function ponerSonido(si) {
  encendido = si;
  guardado.poner("sonido", si);
  if (si) son("logro");
}

function nota(f, cuando, dura, { tipo = "sine", vol = 0.05, hasta = null } = {}) {
  const o = ctx.createOscillator(), g = ctx.createGain(), t = ctx.currentTime + cuando;
  o.type = tipo;
  o.frequency.setValueAtTime(f, t);
  if (hasta) o.frequency.exponentialRampToValueAtTime(hasta, t + dura);
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(vol, t + 0.012);
  g.gain.exponentialRampToValueAtTime(0.0001, t + dura);
  o.connect(g).connect(ctx.destination);
  o.start(t);
  o.stop(t + dura + 0.03);
}

const SONES = {
  paso: () => nota(150 + Math.random() * 40, 0, 0.06, { tipo: "triangle", vol: 0.018, hasta: 80 }),
  cerca: () => nota(740, 0, 0.07, { vol: 0.018 }),
  abrir: () => { nota(392, 0, 0.1, { tipo: "triangle" }); nota(587, 0.07, 0.14, { tipo: "triangle" }); },
  cerrar: () => { nota(523, 0, 0.09, { tipo: "triangle", vol: 0.04 }); nota(349, 0.06, 0.12, { tipo: "triangle", vol: 0.04 }); },
  viaje: () => nota(220, 0, 0.5, { vol: 0.05, hasta: 880 }),
  logro: () => [523, 659, 784, 1047].forEach((f, i) => nota(f, i * 0.09, 0.28, { tipo: "triangle", vol: 0.055 })),
};

export function son(cual) {
  // El navegador solo deja sonar despues del primer clic o tecla.
  if (!encendido || !navigator.userActivation?.hasBeenActive) return;
  try {
    ctx ||= new AudioContext();
    if (ctx.state === "suspended") ctx.resume();
    SONES[cual]?.();
  } catch { /* sin audio no pasa nada */ }
}
