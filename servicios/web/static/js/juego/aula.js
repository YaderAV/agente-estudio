// =============================================================
// El aula: el lugar de llegada. Cada objeto abre una pantalla del panel
// y muestra de verdad lo que hay en ella: la pizarra trae tu agenda, el
// escritorio las tarjetas por repasar, la vitrina una copa por materia
// y cada puerta lleva al mundo de una materia.
//
// Los datos son los mismos de siempre (tablero() y mundos() de la base).
// =============================================================

import * as T from "../lib/tres.js";
import {
  hoy, hora, diaSemana, numeroDia, mesDe, diaLargo, sumarDias, fechaISO, cuando, minutosDelDia,
} from "../nucleo.js";
import {
  azar, mat, mezclar, caja, cil, cono, bola, mata, aro, capsula, en, grupo, suelto, fundir, cartel, lienzoTexto, renglones, letra,
  emblema, crearRobot, ponerCielo, mar, palmera, arbusto, reloj, SOL, TIZA, ORO, TINTA,
} from "./piezas.js";

const W = 15, F = 10, ALTO = 7.4;            // medio ancho, medio fondo y altura del salon
const MADERA = "#a86f42", MADERA2 = "#8a5733", CLARA = "#d8a670", MURO = "#f4ead6", VERDE = "#2f7d63";
const son = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;

export const semana = (s) => (!s ? "Sin semestre activo" : s.semana > s.semanas ? "El semestre ya terminó" : `Semana ${s.semana} de ${s.semanas}`);

// ---------- lo que se dibuja con texto ----------

function pintarPizarra(x, w, a, t) {
  x.fillStyle = "#23483e";
  x.fillRect(0, 0, w, a);
  const r = azar("tiza");                     // restos de borrador
  for (let i = 0; i < 70; i++) {
    x.fillStyle = `rgba(238,243,234,${0.012 + r() * 0.022})`;
    x.beginPath();
    x.ellipse(r() * w, r() * a, 60 + r() * 170, 14 + r() * 34, r() * 0.8 - 0.4, 0, 7);
    x.fill();
  }
  x.textBaseline = "alphabetic";
  x.fillStyle = TIZA;
  x.font = letra(74);
  const dia = diaLargo(t.fecha);
  x.fillText(dia[0].toUpperCase() + dia.slice(1), 64, 104);
  x.font = letra(36, 400);
  x.fillStyle = "#b9d3c6";
  x.fillText(semana(t.semestre), 66, 156);
  x.strokeStyle = "rgba(238,243,234,.5)";
  x.lineWidth = 5;
  x.lineCap = "round";
  x.setLineDash([26, 10]);
  x.beginPath();
  x.moveTo(64, 186);
  x.lineTo(w - 64, 190);
  x.stroke();
  x.setLineDash([]);

  const col = (titulo, x0, ancho, filas, nada) => {
    x.font = letra(40);
    x.fillStyle = SOL;
    x.fillText(titulo, x0, 246);
    if (!filas.length) {
      x.font = letra(36, 400);
      x.fillStyle = "#cfe0d6";
      renglones(x, nada, ancho, 3).forEach((l, i) => x.fillText(l, x0, 306 + i * 46));
    }
    filas.slice(0, 5).forEach(([antes, texto, color, tachado], i) => {
      const y = 310 + i * 62;
      x.fillStyle = color || TIZA;
      x.beginPath();
      x.arc(x0 + 10, y - 12, 9, 0, 7);
      x.fill();
      x.font = letra(34, 500);
      x.fillStyle = tachado ? "#8fb0a2" : "#cfe0d6";
      x.fillText(antes, x0 + 34, y);
      const k = x0 + 48 + x.measureText(antes).width;
      x.fillStyle = tachado ? "#8fb0a2" : TIZA;
      x.fillText(renglones(x, texto, x0 + ancho - k, 1)[0], k, y);
    });
  };
  const ahora = new Date();
  col("Hoy", 66, w * 0.52, t.agenda.map((a) => [hora(a.inicio), a.titulo, a.color, new Date(a.fin) < ahora]), "Día libre: sin clases ni sesiones agendadas.");
  col("Entregas", w * 0.6, w * 0.36, t.entregas.map((e) => [cuando(e.fecha_limite, false), e.titulo, e.color]), "Nada pendiente.");
}

function pintarCalendario(x, w, a, t) {
  const iso = hoy(), marcados = new Map(t.entregas.filter((e) => e.fecha_limite).map((e) => [fechaISO(e.fecha_limite), e.color || "#e4572e"]));
  x.fillStyle = "#fffdf6";
  x.fillRect(0, 0, w, a);
  x.fillStyle = "#e4572e";
  x.fillRect(0, 0, w, 118);
  x.fillStyle = "#fff";
  x.font = letra(62);
  x.textAlign = "center";
  const mes = mesDe(iso);
  x.fillText(mes[0].toUpperCase() + mes.slice(1), w / 2, 80);
  const primero = iso.slice(0, 8) + "01", hueco = (diaSemana(primero) + 6) % 7, c = w / 7;
  x.font = letra(28, 500);
  ["L", "M", "M", "J", "V", "S", "D"].forEach((d, i) => { x.fillStyle = "#94949c"; x.fillText(d, c * (i + 0.5), 164); });
  for (let i = 0; ; i++) {
    const d = sumarDias(primero, i);
    if (d.slice(0, 7) !== iso.slice(0, 7)) break;
    const k = hueco + i, cx = c * ((k % 7) + 0.5), cy = 222 + Math.floor(k / 7) * 66;
    if (d === iso) { x.fillStyle = SOL; x.beginPath(); x.arc(cx, cy - 11, 29, 0, 7); x.fill(); }
    if (marcados.has(d)) { x.fillStyle = marcados.get(d); x.beginPath(); x.arc(cx, cy + 17, 6, 0, 7); x.fill(); }
    x.fillStyle = d < iso ? "#b8b4a8" : TINTA;
    x.font = letra(32, d === iso ? 700 : 500);
    x.fillText(numeroDia(d), cx, cy);
  }
  x.textAlign = "left";
}

function pintarCorcho(x, w, a, n) {
  x.fillStyle = "#c98f57";
  x.fillRect(0, 0, w, a);
  const r = azar("corcho");
  for (let i = 0; i < 900; i++) { x.fillStyle = r() > 0.5 ? "rgba(90,50,20,.13)" : "rgba(255,225,180,.13)"; x.fillRect(r() * w, r() * a, 2 + r() * 5, 2 + r() * 4); }
  x.textAlign = "center";
  if (!n) {
    x.fillStyle = "#fffdf6";
    x.fillRect(w / 2 - 150, a / 2 - 90, 300, 180);
    x.fillStyle = TINTA;
    x.font = letra(38);
    x.fillText("Todo al día", w / 2, a / 2 + 12);
  }
  for (let i = 0; i < Math.min(n, 9); i++) {
    x.save();
    x.translate((w / 3) * ((i % 3) + 0.5) + (r() - 0.5) * 22, 120 + Math.floor(i / 3) * 172);
    x.rotate((r() - 0.5) * 0.28);
    x.fillStyle = ["#fff3a8", "#ffd0c4", "#c8ecd9", "#cfe0ff"][i % 4];
    x.shadowColor = "rgba(0,0,0,.3)";
    x.shadowBlur = 12;
    x.shadowOffsetY = 6;
    x.fillRect(-66, -62, 132, 128);
    x.shadowColor = "transparent";
    x.fillStyle = "rgba(23,48,43,.4)";
    for (let k = 0; k < 4; k++) x.fillRect(-48, -26 + k * 22, 60 + r() * 36, 7);
    x.fillStyle = "#d8412f";
    x.beginPath();
    x.arc(0, -52, 10, 0, 7);
    x.fill();
    x.restore();
  }
  x.textAlign = "left";
}

function pintarPiso(x, w, a) {
  const r = azar("tablas"), filas = 8, alto = a / filas;
  for (let i = 0; i < filas; i++) {
    let k = -r() * 260;
    while (k < w) {
      const largo = 260 + r() * 240;
      x.fillStyle = mezclar("#d3a878", r() > 0.5 ? "#e6c497" : "#b98a5c", r() * 0.42);
      x.fillRect(k, i * alto, largo, alto);
      x.strokeStyle = "rgba(80,45,20,.16)";
      x.lineWidth = 1.5;
      for (let v = 0; v < 4; v++) { const y = i * alto + r() * alto; x.beginPath(); x.moveTo(k, y); x.bezierCurveTo(k + largo * 0.3, y + 5, k + largo * 0.6, y - 5, k + largo, y); x.stroke(); }
      x.fillStyle = "rgba(60,32,12,.42)";
      x.fillRect(k, i * alto, 3, alto);
      k += largo;
    }
    x.fillStyle = "rgba(60,32,12,.42)";
    x.fillRect(0, i * alto, w, 3);
  }
}

// ---------- muebles ----------

function pupitre(tela) {
  return grupo(en(caja(1.7, 0.1, 1.0, CLARA, 0.04), 0, 0.82, 0), en(caja(1.5, 0.2, 0.8, MADERA, 0.04), 0, 0.68, 0),
    [[-0.74, -0.4], [0.74, -0.4], [-0.74, 0.4], [0.74, 0.4]].map(([x, z]) => en(cil(0.04, 0.05, 0.76, "#5b6b66", 8), x, 0.38, z)), en(silla(tela), 0, 0, 0.95));
}
function silla(tela) {
  return grupo(en(caja(0.66, 0.1, 0.62, tela, 0.04), 0, 0.5, 0), en(caja(0.66, 0.46, 0.09, tela, 0.04), 0, 0.94, 0.3),
    [[-0.27, -0.24], [0.27, -0.24], [-0.27, 0.26], [0.27, 0.26]].map(([x, z]) => en(cil(0.028, 0.034, 0.5, "#5b6b66", 8), x, 0.25, z)));
}

function escritorio(n, r) {
  const g = grupo(en(caja(2.9, 0.13, 1.35, CLARA, 0.05), 0, 0.92, 0), en(caja(0.75, 0.82, 1.15, MADERA, 0.05), -0.98, 0.44, 0), en(caja(0.12, 0.86, 1.15, MADERA, 0.04), 1.28, 0.44, 0),
    [0.22, 0.48, 0.72].map((y) => en(caja(0.24, 0.04, 0.05, SOL, 0.015), -0.98, y, 0.6)), en(silla("#e4572e"), 0.15, 0, 1.15));
  // Lampara, portatil, cuaderno y taza
  g.add(en(cil(0.17, 0.2, 0.06, "#2f3d39"), -1.12, 1.01, -0.36), en(cil(0.025, 0.025, 0.6, "#2f3d39", 8), -1.12, 1.3, -0.36, 0, 0, -0.18), en(cono(0.2, 0.24, SOL, 18), -0.98, 1.62, -0.32, 0, 0.3, 0.5),
    en(bola(0.09, "#fff0c0", { brillo: 2.2 }, 10), -0.94, 1.54, -0.28));
  g.add(en(caja(0.86, 0.04, 0.56, "#c9d2d0", 0.02), 0.15, 1.01, 0.05), en(caja(0.86, 0.56, 0.035, "#c9d2d0", 0.02), 0.15, 1.28, -0.26, 0, -0.24), en(caja(0.78, 0.47, 0.012, "#7fe0c6", 0.005, { brillo: 0.75 }), 0.15, 1.28, -0.236, 0, -0.24));
  g.add(en(caja(0.42, 0.05, 0.54, "#2f86c9", 0.02), -0.5, 1.01, 0.28, 0.22), en(cil(0.09, 0.075, 0.18, "#e4572e", 16), 1.12, 1.08, -0.36), en(aro(0.055, 0.016, "#e4572e"), 1.22, 1.08, -0.36));
  // Una tarjeta por cada repaso pendiente (hasta 24).
  const colores = ["#fffdf6", "#ffe9a8", "#ffd6ca", "#cdeede"];
  for (let i = 0; i < Math.min(n, 24); i++) g.add(en(caja(0.42, 0.022, 0.3, colores[i % 4], 0.008), 0.95 + (r() - 0.5) * 0.04, 1.0 + i * 0.025, 0.24 + (r() - 0.5) * 0.04, (r() - 0.5) * 0.35));
  return g;
}

function estanteria(cursos, r) {
  const g = grupo(en(caja(3.7, 4.3, 0.12, MADERA2, 0.03), 0, 2.15, -0.3), en(caja(0.13, 4.3, 0.72, MADERA, 0.03), -1.8, 2.15, 0), en(caja(0.13, 4.3, 0.72, MADERA, 0.03), 1.8, 2.15, 0), en(caja(3.85, 0.14, 0.78, MADERA, 0.04), 0, 4.32, 0));
  const colores = cursos.flatMap((c) => Array(1 + Math.min(4, Math.ceil(c.clases / 5))).fill(c.color)).filter(Boolean);
  if (!colores.length) colores.push("#cfc6b4");
  for (let e = 0; e < 5; e++) {
    const y = 0.08 + e * 0.85;
    g.add(en(caja(3.6, 0.08, 0.68, MADERA, 0.02), 0, y, 0));
    if (e === 2) g.add(en(bola(0.24, "#4aa6d8"), 1.3, y + 0.36, 0), en(aro(0.27, 0.02, SOL), 1.3, y + 0.36, 0, 0.5), en(cil(0.1, 0.16, 0.08, MADERA2), 1.3, y + 0.08, 0));
    for (let x = -1.68; x < (e === 2 ? 0.85 : 1.55);) {
      if (r() < 0.07) { x += 0.3; continue; }
      const w = 0.09 + r() * 0.1, a = 0.46 + r() * 0.24, c = colores[Math.floor(r() * colores.length)];
      g.add(en(caja(w, a, 0.42, mezclar(c, r() > 0.5 ? "#ffffff" : "#1b2a26", r() * 0.3), 0.015), x + w / 2, y + 0.04 + a / 2, 0.04 + r() * 0.05, 0, 0, r() < 0.08 ? 0.14 : 0));
      x += w + 0.012;
    }
  }
  return g;
}

// Una copa por materia: el oro sube con los temas dominados.
function vitrina(mundos) {
  const g = grupo(en(caja(3.7, 4.3, 0.12, MADERA2, 0.03), 0, 2.15, -0.3), en(caja(0.13, 4.3, 0.72, MADERA, 0.03), -1.8, 2.15, 0), en(caja(0.13, 4.3, 0.72, MADERA, 0.03), 1.8, 2.15, 0), en(caja(3.85, 0.14, 0.78, MADERA, 0.04), 0, 4.32, 0), en(caja(3.6, 0.4, 0.7, MADERA2, 0.03), 0, 0.2, 0));
  for (let e = 0; e < 3; e++) g.add(en(caja(3.6, 0.07, 0.66, CLARA, 0.02), 0, 0.42 + e * 1.28, 0));
  mundos.slice(0, 9).forEach((m, i) => {
    const total = m.temas || 1, ya = Math.min(1, (m.coronas + m.pruebas / 6) / total), oro = m.coronas > 0;
    const metal = oro ? mezclar("#c98d3c", ORO, ya) : m.pruebas ? "#b98a5e" : "#a9b3ad", op = oro ? { metal: 0.6, rug: 0.25, brillo: 0.12 } : { metal: 0.2, rug: 0.6 };
    const alto = 0.62 + ya * 0.36, c = grupo(en(caja(0.44, 0.15, 0.36, m.color || "#8a8a8a", 0.03), 0, 0.075, 0), en(cil(0.05, 0.11, 0.2, metal, 14, op), 0, 0.25, 0), en(cil(0.23, 0.1, alto * 0.5, metal, 20, op), 0, 0.34 + alto * 0.25, 0),
      en(aro(0.11, 0.024, metal, op), 0.24, 0.36 + alto * 0.27, 0), en(aro(0.11, 0.024, metal, op), -0.24, 0.36 + alto * 0.27, 0));
    g.add(en(c, -1.15 + (i % 3) * 1.15, 0.46 + (2 - Math.floor(i / 3)) * 1.28, 0.05));
  });
  return g;
}

function consola() {
  return grupo(en(caja(1.9, 0.12, 1.0, CLARA, 0.04), 0, 0.84, 0), [[-0.82, -0.38], [0.82, -0.38], [-0.82, 0.38], [0.82, 0.38]].map(([x, z]) => en(cil(0.05, 0.05, 0.8, MADERA2, 8), x, 0.4, z)),
    en(caja(1.05, 0.8, 0.6, "#efe6d2", 0.1), 0, 1.36, -0.12), en(caja(0.82, 0.56, 0.06, "#16322c", 0.06), 0, 1.4, 0.18), [[-0.2, 0.13, 0.32], [-0.13, 0.03, 0.46], [-0.24, -0.07, 0.24]].map(([x, y, w]) => en(caja(w, 0.035, 0.01, "#8ff5d2", 0.004, { brillo: 1.5 }), x, 1.4 + y, 0.215)),
    en(caja(0.95, 0.07, 0.3, "#efe6d2", 0.03), 0, 0.94, 0.33), en(bola(0.03, "#e4572e", { brillo: 1.3 }, 8), 0.42, 1.05, 0.19));
}
function archivador() {
  return grupo(en(caja(1.0, 1.85, 0.8, "#4d8f9c", 0.06), 0, 0.93, 0), [0.38, 0.95, 1.52].map((y) => [en(caja(0.84, 0.48, 0.06, "#5fa6b3", 0.04), 0, y, 0.4), en(caja(0.3, 0.05, 0.06, "#f4ead6", 0.02), 0, y + 0.08, 0.45)]).flat(),
    en(caja(0.5, 0.34, 0.36, CLARA, 0.04), -0.1, 2.03, 0), en(caja(0.3, 0.4, 0.02, "#fffdf6", 0.005), -0.1, 2.16, 0.05, 0.1), en(caja(0.3, 0.4, 0.02, "#ffd0c4", 0.005), -0.06, 2.14, -0.05, -0.1));
}

// La maqueta de una casa sobre una mesa: por ahi se entra a los palacios.
function maqueta(hay) {
  const luz = { brillo: hay ? 1.3 : 0 }, v = (x, y) => en(caja(0.18, 0.2, 0.03, hay ? "#ffd98a" : "#7c8a86", 0.02, luz), x, y, 0.415);
  return grupo(en(cil(1.05, 1.05, 0.1, CLARA, 28), 0, 0.78, 0), en(cil(0.13, 0.3, 0.76, MADERA2, 14), 0, 0.38, 0), en(cil(0.9, 0.94, 0.07, "#6fbf6a", 26), 0, 0.86, 0),
    en(caja(1.05, 0.72, 0.8, "#fff6e4", 0.04), 0, 1.24, 0), en(caja(0.24, 0.4, 0.05, "#e4572e", 0.03), 0, 1.08, 0.41), v(-0.32, 1.3), v(0.32, 1.3), v(0, 1.46),
    en(cono(0.86, 0.52, "#d8593a", 4), 0, 1.86, 0, Math.PI / 4), en(caja(0.15, 0.32, 0.15, "#c9b79a", 0.02), 0.3, 1.92, -0.12), en(mata(0.17, "#4fa35a"), 0.66, 1.0, 0.34), en(mata(0.13, "#5db567"), -0.68, 0.98, 0.3));
}

// La planta de la racha: crece con los dias seguidos de estudio.
function planta(racha) {
  const n = Math.min(racha, 10), g = grupo(en(cil(0.4, 0.29, 0.62, "#d8593a", 22), 0, 0.31, 0), en(cil(0.43, 0.43, 0.1, "#c24a2d", 22), 0, 0.62, 0), en(cil(0.36, 0.36, 0.03, "#5b3a22", 20), 0, 0.66, 0));
  const alto = 0.25 + n * 0.16, r = azar("racha");
  g.add(en(cil(0.03, 0.045, alto, "#4c9a4e", 7, { viento: 0.02 }), 0, 0.66 + alto / 2, 0));
  for (let i = 0; i < 2 + n * 2; i++) {
    const a = i * 2.4, h = 0.72 + alto * (0.25 + (0.75 * i) / (2 + n * 2)), hoja = bola(0.17, i % 2 ? "#57b35f" : "#46a052", { viento: 0.02 }, 10);
    hoja.scale.set(1.5, 0.28, 0.75);
    g.add(en(hoja, Math.cos(a) * 0.22, h, Math.sin(a) * 0.22, -a, 0, 0.4));
  }
  if (n >= 3) for (let i = 0; i < n - 2; i++) { const a = i * 2.1; g.add(en(mata(0.1 + r() * 0.04, "#ff8fa3", { viento: 0.02 }), Math.cos(a) * 0.32, 0.8 + alto * (0.5 + (0.5 * i) / n), Math.sin(a) * 0.32), en(bola(0.045, SOL, { viento: 0.02 }, 8), Math.cos(a) * 0.37, 0.84 + alto * (0.5 + (0.5 * i) / n), Math.sin(a) * 0.37)); }
  return g;
}

// ---------- la puerta de una materia ----------

function arco(ancho, alto, r = ancho) {
  const s = new T.Shape();
  s.moveTo(-ancho, 0);
  s.lineTo(-ancho, alto - r);
  s.absarc(0, alto - r, r, Math.PI, 0, true);
  s.lineTo(ancho, 0);
  return s;
}
function puerta(m) {
  const c = m.color || "#8aa39b", oscuro = mezclar(c, "#17302b", 0.38);
  const marco = arco(1.28, 3.7), hueco = arco(1.0, 3.38);
  marco.holes.push(hueco);
  const solido = (s, prof, color, op) => { const x = new T.Mesh(new T.ExtrudeGeometry(s, { depth: prof, bevelEnabled: false, curveSegments: 20 }), mat(color, op)); x.castShadow = x.receiveShadow = true; return x; };
  // Detras de la hoja, la luz del mundo.
  const luz = suelto(new T.Mesh(new T.ShapeGeometry(arco(1.0, 3.38), 20), new T.ShaderMaterial({
    uniforms: { c: { value: new T.Color(c) }, uReloj: reloj, k: { value: 0 } },
    vertexShader: "varying vec2 q; void main(){ q = position.xy; gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.); }",
    fragmentShader: `varying vec2 q; uniform vec3 c; uniform float uReloj, k;
      void main(){ vec2 p = q - vec2(0., 1.8); float d = length(p * vec2(1., .62)), a = atan(p.y, p.x);
        float e = .5 + .5 * sin(d * 11. - uReloj * 2.4 + a * 3.);
        vec3 col = mix(c * .75, vec3(1.), smoothstep(1.1, 0., d) * .75 + e * .16);
        gl_FragColor = vec4(col * (1. + k * .25), 1.);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }`,
  })));
  luz.position.z = 0.03;
  const hoja = suelto(new T.Group()), tabla = solido(arco(0.98, 3.35), 0.1, mezclar(c, "#ffffff", 0.06), { rug: 0.6 });
  const tex = lienzoTexto(256, 256, (x) => {
    x.fillStyle = mezclar(c, "#ffffff", 0.75);
    x.beginPath();
    x.arc(128, 128, 118, 0, 7);
    x.fill();
    emblema(x, m.materia, 128, 128, 150, oscuro);
  });
  tex.pintar();
  tabla.position.x = 0.98;
  hoja.add(tabla, en(aro(0.56, 0.055, oscuro), 0.98, 2.25, 0.11), en(cartel(1.06, 1.06, tex, { luz: 0.3, trans: true }), 0.98, 2.25, 0.115),
    en(caja(1.4, 0.07, 0.04, oscuro, 0.02), 0.98, 1.25, 0.12), en(caja(1.4, 0.07, 0.04, oscuro, 0.02), 0.98, 0.4, 0.12), en(bola(0.075, SOL, { metal: 0.5, rug: 0.3 }), 1.74, 1.45, 0.16));
  hoja.position.set(-0.98, 0, 0.1);

  const placa = lienzoTexto(640, 190, (x, w, a) => {
    x.fillStyle = "#fffdf6";
    x.beginPath();
    x.roundRect(4, 4, w - 8, a - 8, 34);
    x.fill();
    x.strokeStyle = oscuro;
    x.lineWidth = 8;
    x.stroke();
    x.fillStyle = TINTA;
    x.textAlign = "center";
    x.textBaseline = "middle";
    let px = 50;
    do x.font = letra(px--); while (px > 32 && renglones(x, m.materia, w - 60, 9).length > 2);
    const ls = renglones(x, m.materia, w - 60, 2);
    ls.forEach((l, i) => x.fillText(l, w / 2, 70 + (i - (ls.length - 1) / 2) * px * 1.05));
    x.fillStyle = "#e6e0d0";
    x.beginPath();
    x.roundRect(50, 140, w - 100, 20, 10);
    x.fill();
    const va = m.temas ? m.pruebas / (3 * m.temas) : 0;
    if (va) { x.fillStyle = c; x.beginPath(); x.roundRect(50, 140, Math.max(20, (w - 100) * va), 20, 10); x.fill(); }
  });
  placa.pintar();
  const g = grupo(solido(marco, 0.34, MADERA), luz, hoja, en(suelto(cartel(2.5, 0.74, placa, { luz: 0.42, trans: true })), 0, 4.2, 0.2), en(caja(2.9, 0.14, 0.9, MADERA2, 0.04), 0, 0.05, 0.4));
  const aviso = m.creias + m.grietas + m.por_ganar;
  if (aviso) g.add(en(cil(0.02, 0.02, 0.3, "#39453f", 6), 1.5, 3.66, 0.34), en(caja(0.26, 0.34, 0.26, "#ffb84a", 0.07, { brillo: 1.9 }), 1.5, 3.36, 0.34));
  let abre = 0;
  return { g, mover(dt, cerca) {
    abre += ((cerca ? 1 : 0) - abre) * Math.min(1, dt * 5);
    hoja.rotation.y = -abre * 1.75;
    luz.material.uniforms.k.value = abre;
  } };
}

// ---------- el salon ----------

function salon(g, amb) {
  const piso = lienzoTexto(1024, 1024, pintarPiso);
  piso.pintar();
  piso.wrapS = piso.wrapT = 1000;             // RepeatWrapping
  piso.repeat.set(6.2, 4.2);
  const suelo = suelto(new T.Mesh(new T.PlaneGeometry(W * 2, F * 2).rotateX(-Math.PI / 2), new T.MeshStandardMaterial({ map: piso, roughness: 0.62 })));
  suelo.receiveShadow = true;
  g.add(suelo);

  // Muros de una sola cara: desde afuera se ve hacia adentro, como una casa de munecas.
  const plano = (w, a, color, x, y, z, ry, op) => { const p = new T.Mesh(new T.PlaneGeometry(w, a), mat(color, { rug: 0.95, ...op })); p.receiveShadow = true; g.add(en(p, x, y, z, ry)); return p; };
  for (const [w, x, z, ry] of [[W * 2, 0, -F, 0], [F * 2, -W, 0, Math.PI / 2], [F * 2, W, 0, -Math.PI / 2]]) {
    const n = [Math.sin(ry), Math.cos(ry)];
    plano(w, ALTO, MURO, x, ALTO / 2, z, ry);
    plano(w, 1.15, VERDE, x + n[0] * 0.02, 0.575, z + n[1] * 0.02, ry);
    plano(w, 0.12, MADERA, x + n[0] * 0.05, 1.19, z + n[1] * 0.05, ry);
    plano(w, 0.16, MADERA2, x + n[0] * 0.05, 0.08, z + n[1] * 0.05, ry);
    plano(w, 0.3, MADERA, x + n[0] * 0.05, ALTO - 0.15, z + n[1] * 0.05, ry);
  }
  // Ventanas altas a los lados, con el cielo de esta hora.
  const vidrio = new T.Color(amb.abajo).lerp(new T.Color(amb.arriba), 0.4);
  for (const lado of [-1, 1]) for (const z of [-4.2, 0, 4.2]) {
    const v = grupo(en(caja(2.9, 1.5, 0.1, MADERA, 0.04), 0, 0, 0), en(caja(2.6, 1.22, 0.1, "#" + vidrio.getHexString(), 0.02, { brillo: amb.noche ? 0.35 : 0.8, rug: 0.2 }), 0, 0, 0.03), en(caja(0.08, 1.22, 0.14, MADERA, 0.02), 0, 0, 0.04), en(caja(2.6, 0.08, 0.14, MADERA, 0.02), 0, 0, 0.04));
    g.add(en(v, lado * (W - 0.06), 6.05, z, -lado * Math.PI / 2));
  }
  // Tarima, terraza y baranda del lado abierto.
  g.add(en(caja(12.6, 0.26, 3.4, MADERA, 0.05), 0, 0.13, -F + 1.7), en(caja(W * 2 + 0.6, 0.5, 0.5, MADERA2, 0.06), 0, -0.26, F + 0.15));
  for (let x = -W; x <= W; x += 2.5) if (Math.abs(x) > 2) g.add(en(cil(0.07, 0.08, 0.85, "#fff6e4", 8), x, 0.42, F));
  for (const s of [-1, 1]) g.add(en(caja(W - 2.4, 0.12, 0.18, "#fff6e4", 0.05), s * (W + 2.4) / 2, 0.88, F));
  // Banderines de lado a lado
  const colores = ["#e4572e", SOL, "#2f86c9", "#57b35f", "#d64f7f"];
  for (const [z, cae] of [[-7.4, 0.9], [-1.5, 1.1]]) for (let i = 1; i < 30; i++) {
    const t = i / 30, y = ALTO - 0.35 - Math.sin(t * Math.PI) * cae, b = cono(0.24, 0.42, colores[i % 5], 3, { viento: 0.02 });
    b.scale.z = 0.12;
    b.castShadow = false;
    g.add(en(b, -W + t * W * 2, y, z, 0, 0, Math.PI));
  }
}

// ---------- la escena ----------

export function crearAula(d, { ir, chat, palacios, hora: h = minutosDelDia() / 60 }) {
  const { t, mundos, cursos } = d, r = azar("aula"), scene = new T.Scene(), g = new T.Group();
  const cielo = ponerCielo(scene, h, { niebla: [55, 210] }), { amb } = cielo;
  const activos = mundos.filter((m) => m.activo);
  scene.add(g);
  salon(g, amb);

  // Afuera: la isla del aula y, al fondo, las de las materias.
  scene.add(mar(amb, [[0, 1, 26]], -1.9));
  g.add(en(cil(25.5, 27.5, 1.6, "#e9cf97", 40, { plano: true }), 0, -1.45, 1), en(cil(23.8, 24.6, 0.5, "#7cc26a", 40, { plano: true }), 0, -0.62, 1));
  for (let i = 0; i < 16; i++) { const a = 0.35 + (i / 15) * (Math.PI - 0.7), k = 19.5 + r() * 3; g.add(en(i % 3 ? arbusto(r) : palmera(r), Math.cos(a) * k, -0.4, 1 + Math.sin(a) * k)); }
  activos.forEach((m, i) => {
    const a = 0.3 + ((i + 0.5) / activos.length) * (Math.PI - 0.6), k = 78 + (i % 2) * 16, c = m.color || "#8aa39b";
    scene.add(en(sinNiebla(grupo(en(cono(9, 8, mezclar("#6cb562", c, 0.25), 7, { plano: true }), 0, 1.6, 0), en(cono(5, 6, mezclar("#5aa456", c, 0.35), 6, { plano: true }), 6, 0.6, 2), en(cil(0.7, 1, 6, "#fff6e4", 10), -3, 7.4, 1), en(cil(0.9, 0.9, 1, c, 10, { brillo: 0.6 }), -3, 10.9, 1))), Math.cos(a) * k, -2.4, Math.sin(a) * k, i));
  });

  const choques = [], puntos = [];
  const poner = (o, x, z, ry, w, f) => { g.add(en(o, x, 0, z, ry)); if (w) choques.push({ x, z, w, f }); return o; };
  const usar = (p) => puntos.push({ radio: 2.6, alto: 1.8, ...p });
  const cuenta = (n) => (n ? String(n) : null);

  // Al frente: pizarra, reloj, calendario y corcho
  const pizarra = lienzoTexto(1536, 610, pintarPizarra), calendario = lienzoTexto(512, 620, pintarCalendario), corcho = lienzoTexto(512, 560, pintarCorcho);
  pizarra.pintar(t);
  calendario.pintar(t);
  corcho.pintar(t.propuestas || 0);
  g.add(en(caja(10.7, 4.4, 0.16, MADERA, 0.06), 0, 3.35, -F + 0.09), en(suelto(cartel(10.3, 4.05, pizarra, { luz: 0.5 })), 0, 3.35, -F + 0.185), en(caja(10.2, 0.12, 0.34, MADERA2, 0.04), 0, 1.2, -F + 0.26));
  [["#fff", -3.2], [SOL, -2.7], ["#ffb3a0", -2.3]].forEach(([c, x]) => g.add(en(cil(0.035, 0.035, 0.3, c, 8), x, 1.3, -F + 0.28, 0, 0, Math.PI / 2)));
  g.add(en(caja(0.62, 0.15, 0.24, "#7a4a26", 0.04), 3.1, 1.33, -F + 0.28));
  g.add(en(caja(2.5, 3.0, 0.1, MADERA2, 0.04), -7.6, 3.35, -F + 0.06), en(suelto(cartel(2.3, 2.79, calendario)), -7.6, 3.35, -F + 0.125));
  g.add(en(caja(2.9, 3.16, 0.12, MADERA2, 0.04), 7.8, 3.35, -F + 0.07), en(suelto(cartel(2.68, 2.93, corcho)), 7.8, 3.35, -F + 0.14));
  const horario = suelto(caja(0.055, 0.34, 0.03, TINTA, 0.01)), minutero = suelto(caja(0.04, 0.5, 0.03, "#e4572e", 0.01));
  horario.geometry.translate(0, 0.15, 0);
  minutero.geometry.translate(0, 0.22, 0);
  g.add(en(cil(0.72, 0.72, 0.14, MADERA2, 30), 0, 6.45, -F + 0.09, 0, Math.PI / 2), en(cil(0.62, 0.62, 0.05, "#fffdf6", 30, { brillo: 0.25 }), 0, 6.45, -F + 0.17, 0, Math.PI / 2), en(horario, 0, 6.45, -F + 0.22), en(minutero, 0, 6.45, -F + 0.24));
  for (let i = 0; i < 12; i++) g.add(en(caja(0.035, 0.09, 0.02, TINTA, 0.005), Math.sin(i * 0.5236) * 0.52, 6.45 + Math.cos(i * 0.5236) * 0.52, -F + 0.2, 0, 0, -i * 0.5236));

  const pend = t.agenda.length, ent = t.entregas.length;
  usar({ pos: new T.Vector3(0, 0.26, -F + 0.3), parada: { x: 0, z: -7.6 }, radio: 3.4, alto: 4.6, ancho: 2.2, titulo: "La pizarra", verbo: "Ver el día", dice: `Hoy: ${pend ? son(pend, "cosa en la agenda", "cosas en la agenda") : "agenda libre"}${ent ? ` y ${son(ent, "entrega", "entregas")}` : ""}`,
    rotulo: { texto: "Hoy", alto: 5.85, lejos: 26, cuenta: cuenta(ent) }, al: () => ir("#/hoy") });
  usar({ pos: new T.Vector3(-7.6, 0, -F + 0.3), parada: { x: -7.6, z: -8.2 }, radio: 2.8, alto: 4.4, ancho: 1.2, titulo: "Calendario", verbo: "Abrir", dice: "Clases, entregas y sesiones de estudio", rotulo: { alto: 5.3, lejos: 26 }, al: () => ir("#/calendario") });
  usar({ pos: new T.Vector3(7.8, 0, -F + 0.3), parada: { x: 7.8, z: -8.2 }, radio: 2.8, alto: 4.4, ancho: 1.2, titulo: "Bandeja", verbo: "Revisar", dice: t.propuestas ? `${son(t.propuestas, "nota", "notas")} por aceptar` : "Nada por revisar", rotulo: { alto: 5.35, lejos: 26, cuenta: cuenta(t.propuestas) }, al: () => ir("#/bandeja") });

  // El tutor, junto a la pizarra
  const robot = crearRobot();
  robot.raiz.position.set(-3.6, 0.26, -7.5);
  g.add(robot.raiz);
  choques.push({ x: -3.6, z: -7.5, r: 0.5 });
  usar({ pos: robot.raiz.position, parada: { x: -3.1, z: -6.2 }, radio: 2.3, alto: 2.2, titulo: "Tu tutor", verbo: "Hablar", dice: "Pregúntale por una clase, tu agenda o pídele un plan", rotulo: { alto: 2.65, lejos: 26, clase: "tutor" }, al: chat });
  poner(grupo(en(caja(2.1, 0.12, 0.95, CLARA, 0.04), 0, 0.9, 0), en(caja(1.9, 0.84, 0.08, MADERA, 0.03), 0, 0.45, 0.38), en(caja(0.1, 0.84, 0.85, MADERA, 0.03), -0.95, 0.45, 0), en(caja(0.1, 0.84, 0.85, MADERA, 0.03), 0.95, 0.45, 0),
    en(bola(0.13, "#d8412f"), 0.7, 1.08, 0.1), en(cil(0.014, 0.014, 0.1, "#5b3a22", 5), 0.7, 1.24, 0.1), en(caja(0.5, 0.08, 0.36, "#2f86c9", 0.02), -0.45, 1.0, 0, 0.2), en(caja(0.44, 0.07, 0.32, SOL, 0.02), -0.43, 1.075, 0.01, -0.1)), 3.9, -7.6, 0, 1.1, 0.55).position.y = 0.26;

  // Esquinas: libros, copas y la planta de la racha
  poner(estanteria(cursos, r), -12.2, -F + 0.42, 0, 1.95, 0.45);
  usar({ pos: new T.Vector3(-12.2, 0, -F + 0.5), parada: { x: -12.2, z: -8 }, radio: 2.8, alto: 4.2, ancho: 1.4, titulo: "Biblioteca", verbo: "Ver los cursos", dice: `${son(cursos.length, "curso", "cursos")}: clases, materiales, temas y notas`, rotulo: { alto: 4.75, lejos: 26 }, al: () => ir("#/cursos") });
  const oro = activos.reduce((n, m) => n + m.coronas, 0);
  poner(vitrina(activos), 12.2, -F + 0.42, 0, 1.95, 0.45);
  usar({ pos: new T.Vector3(12.2, 0, -F + 0.5), parada: { x: 12.2, z: -8 }, radio: 2.8, alto: 4.2, ancho: 1.4, titulo: "Vitrina", verbo: "Ver tu avance", dice: `${son(oro, "tema dominado", "temas dominados")}. Una copa por materia: se llena al ganar temas`, rotulo: { alto: 4.75, lejos: 26 }, al: () => ir("#/mapa") });
  const racha = t.estudio.racha_dias;
  poner(planta(racha), 5.95, -9.1, 0, 0.35, 0.35);
  usar({ pos: new T.Vector3(5.95, 0, -9.1), radio: 1.9, alto: 1.5, titulo: "La planta de tu racha", verbo: "Ver la semana", dice: racha ? `${son(racha, "día seguido", "días seguidos")} de estudio la ${racha > 1 ? "tienen" : "tiene"} así` : "Crece con cada día seguido que estudies", rotulo: { texto: "Racha", alto: 1.1 + Math.min(racha, 10) * 0.17, lejos: 9, cuenta: cuenta(racha) }, al: () => ir("#/revision") });

  // El centro: tu puesto y los demas pupitres
  const porHacer = t.repaso?.pendientes || 0;
  poner(escritorio(porHacer, r), 0, 0.2, 0, 1.45, 0.72);
  choques.push({ x: 0.15, z: 1.35, w: 0.3, f: 0.3 });
  usar({ pos: new T.Vector3(0, 0, 0.2), parada: { x: 1.3, z: 1.7 }, radio: 2.5, alto: 1.7, ancho: 1.1, titulo: "Tu escritorio", verbo: "Estudiar", dice: porHacer ? `${son(porHacer, "tarjeta te espera", "tarjetas te esperan")} en la mesa` : "Quices, simulacros y repaso", rotulo: { alto: 2.35, lejos: 26, cuenta: cuenta(porHacer) }, al: () => ir("#/estudio") });
  [[-5.4, -2.6, "#2f86c9"], [5.4, -2.6, "#57b35f"], [-5.4, 1.4, SOL], [5.4, 1.4, "#d64f7f"]].forEach(([x, z, c]) => { poner(pupitre(c), x, z, 0, 0.85, 0.5); choques.push({ x, z: z + 0.95, w: 0.33, f: 0.33 }); });
  g.add(en(cil(2.6, 2.6, 0.03, "#2f7d63", 40), 0, 0.02, 5.4), en(cil(2.2, 2.2, 0.035, "#f3d38a", 40), 0, 0.022, 5.4), en(cil(1.8, 1.8, 0.04, "#2f7d63", 40), 0, 0.024, 5.4));

  // Atras: la casa de los palacios, el computador y el archivo
  poner(maqueta(d.palacios.length), -8.4, 5.9, 0.5);
  choques.push({ x: -8.4, z: 5.9, r: 1.05 });
  usar({ pos: new T.Vector3(-8.4, 0, 5.9), parada: { x: -6.9, z: 5.2 }, radio: 2.6, alto: 2.1, ancho: 0.95, titulo: "Palacios de la memoria", verbo: "Elegir uno", dice: d.palacios.length ? `${son(d.palacios.length, "palacio", "palacios")} para recorrer` : "Conviertes una clase en un recorrido por tu casa", rotulo: { texto: "Palacios", alto: 2.55, lejos: 26 }, al: palacios });
  for (const [x, z, c] of [[-10.6, 7.4, "#e4572e"], [-6.4, 7.9, "#2f86c9"]]) { const p = bola(0.72, c); p.scale.set(1, 0.62, 1); poner(p, x, z).position.y = 0.4; choques.push({ x, z, r: 0.65 }); }
  poner(consola(), 8.2, 5.8, -0.5, 1.0, 0.75);
  usar({ pos: new T.Vector3(8.2, 0, 5.8), parada: { x: 7.4, z: 7.3 }, radio: 2.5, alto: 1.8, titulo: "Computador", verbo: "Abrir Sistema", dice: "Modelos, preferencias, accesos y la base", rotulo: { texto: "Sistema", alto: 2.15, lejos: 26 }, al: () => ir("#/sistema") });
  poner(archivador(), 11.4, 7.6, -0.6, 0.62, 0.55);
  usar({ pos: new T.Vector3(11.4, 0, 7.6), radio: 2.3, alto: 2, titulo: "Archivo del semestre", verbo: "Abrir", dice: "Semestre, materias y horario", rotulo: { texto: "Semestre", alto: 2.65, lejos: 26 }, al: () => ir("#/semestre") });

  // Las puertas: una por materia, repartidas en los dos muros
  const izq = Math.ceil(activos.length / 2), puertas = activos.map((m, i) => {
    const lado = i < izq ? -1 : 1, n = lado < 0 ? izq : activos.length - izq, k = lado < 0 ? i : i - izq;
    const paso = Math.min(4.15, 17.2 / n), z = (k - (n - 1) / 2) * paso - 0.2, p = puerta(m);
    g.add(en(p.g, lado * (W - 0.02), 0, z, -lado * Math.PI / 2));
    const va = m.temas ? Math.round((100 * m.pruebas) / (3 * m.temas)) : 0;
    const pos = new T.Vector3(lado * (W - 0.3), 0, z), pide = m.creias + m.grietas + m.por_ganar;
    usar({ pos, parada: { x: lado * (W - 1.9), z }, radio: 2.5, alto: 3.4, ancho: 1.1, titulo: m.materia, verbo: "Entrar", dice: m.temas ? `${son(m.tramos.length, "isla", "islas")}, ${son(m.temas, "tema", "temas")} · ${va} % ganado${pide ? ` · ${pide} por atender` : ""}` : "Su mundo se dibuja con la primera clase",
      rotulo: { alto: 5.0, lejos: 7, color: m.color, texto: m.materia, sub: `${va} %` }, al: () => ir(`#/mapa/${m.codigo}`) });
    return { ...p, pos };
  });
  if (!activos.length) usar({ pos: new T.Vector3(-W + 0.4, 0, 0), radio: 3, alto: 3, titulo: "Aquí van tus materias", verbo: "Cargar el semestre", dice: "Cada materia que cargues abre una puerta", rotulo: { alto: 3, lejos: 30 }, al: () => ir("#/semestre") });

  // Luz de adentro: lamparas colgantes que se encienden al caer la tarde
  for (const [x, z] of [[-7, -4], [7, -4], [-7, 4.5], [7, 4.5]]) {
    g.add(en(cil(0.02, 0.02, 1.3, "#39453f", 5), x, ALTO - 0.65, z), en(cono(0.55, 0.42, VERDE, 22), x, ALTO - 1.4, z), en(bola(0.19, "#fff0c0", { brillo: 0.3 + amb.lamparas * 2 }, 12), x, ALTO - 1.62, z));
    if (amb.lamparas > 0.05) { const l = new T.PointLight("#ffcf8a", 34 * amb.lamparas, 17, 1.7); l.position.set(x, ALTO - 1.9, z); scene.add(l); }
  }
  const adentro = new T.AmbientLight("#ffe9cc", amb.noche ? 0.55 : 0.32);
  scene.add(adentro);
  fundir(g);

  const motas = polvo();
  scene.add(motas);
  return {
    scene, cielo, choques, puntos, limites: { x0: -W, x1: W, z0: -F, z1: F }, sombra: 16, paso: 5.4, nivelMar: -1.8,
    camara: { dist: 12, pitch: 0.3, yaw: 0, min: 4, max: 19 },
    inicio: d.inicio || { x: 0, z: 4.4, giro: Math.PI },
    suelo: (x, z) => (Math.abs(x) > W - 0.5 || z < -F + 0.45 || z > F - 0.35 ? null : z < -F + 3.4 && Math.abs(x) < 6.3 ? 0.26 : 0),
    tick(dt, yo) {
      const min = minutosDelDia(), seg = new Date().getSeconds() / 60;
      minutero.rotation.z = -((min % 60) + seg) * (Math.PI / 30);
      horario.rotation.z = -(min / 720) * Math.PI * 2;
      robot.animar(dt, { x: yo.x, z: yo.z, cerca: yo.distanceTo(robot.raiz.position) < 4 });
      for (const p of puertas) p.mover(dt, yo.distanceTo(p.pos) < 2.7);
      motas.rotation.y += dt * 0.01;
      motas.position.y = Math.sin(reloj.value * 0.3) * 0.2;
    },
  };
}

function sinNiebla(g) {
  fundir(g);
  g.traverse((o) => { o.castShadow = o.receiveShadow = false; });
  return g;
}

// Polvo en el aire, para que el salon no se vea vacio.
function polvo() {
  const r = azar("polvo"), p = new Float32Array(140 * 3);
  for (let i = 0; i < 140; i++) p.set([(r() - 0.5) * 26, 0.6 + r() * 5.6, (r() - 0.5) * 17], i * 3);
  const g = new T.BufferGeometry();
  g.setAttribute("position", new T.BufferAttribute(p, 3));
  return new T.Points(g, new T.PointsMaterial({ color: "#fff3cf", size: 0.035, transparent: true, opacity: 0.55, depthWrite: false }));
}
