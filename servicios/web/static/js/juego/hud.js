// =============================================================
// Lo que va encima del mundo: quien eres, que toca hacer, donde estas y
// que puedes usar. Solo muestra; quien decide es juego.js.
// =============================================================

import { h, ico, vaciar, dialogo, boton, cuando, guardado } from "../nucleo.js";
import { ASPECTO, OPCIONES } from "./piezas.js";
import { suena, ponerSonido } from "./sonido.js";

const son = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;
const $ = (id) => document.getElementById(id);

// ---------- tu nivel ----------
// No se guarda en ninguna parte: sale de lo que ya ganaste en los mapas.

const RANGOS = [[25, "Selva"], [18, "Bosque"], [12, "Árbol"], [7, "Arbolito"], [3, "Brote"], [1, "Semilla"]];
const hasta = (n) => 20 * n * (n - 1);        // puntos para llegar al nivel n: 0, 40, 120, 240, 400…

export function miNivel(mundos) {
  const c = { pruebas: 0, coronas: 0, islas: 0 };
  for (const m of mundos) {
    c.pruebas += m.pruebas;
    c.coronas += m.coronas;
    c.islas += m.tramos.filter((t) => t.superado).length;
  }
  const puntos = 10 * c.pruebas + 30 * c.coronas + 100 * c.islas;
  let n = 1;
  while (hasta(n + 1) <= puntos) n++;
  return { ...c, puntos, nivel: n, rango: RANGOS.find(([k]) => n >= k)[1], falta: hasta(n + 1) - puntos, va: (puntos - hasta(n)) / (hasta(n + 1) - hasta(n)) };
}

export const aspecto = () => ({ ...ASPECTO, ...guardado.leer("aspecto", {}) });

export function pintarJugador(mundos, racha, alVestir) {
  const n = miNivel(mundos), a = aspecto();
  vaciar($("jugador"),
    h("span", { class: "cara", style: { "--piel": a.piel, "--pelo": a.pelo, "--ropa": a.ropa }, "aria-hidden": "true" }, h("i"), h("b")),
    h("span", { class: "crece" }, h("strong", `Nivel ${n.nivel}`), h("span", { class: "rango" }, n.rango),
      h("span", { class: "barra", "aria-hidden": "true" }, h("i", { style: { width: `${Math.round(100 * n.va)}%` } }))),
    racha ? h("span", { class: "racha", title: `${son(racha, "día", "días")} de racha` }, ico("rayo"), racha) : null);
  $("jugador").onclick = async () => {
    const fila = (que, cuantos, vale) => h("div", { class: "item" }, h("div", { class: "crece" }, h("div", { class: "titulo" }, que), h("div", { class: "meta" }, `${vale} puntos cada una`)), h("b", cuantos));
    const ya = await dialogo({ titulo: `Nivel ${n.nivel}: ${n.rango}`, sub: `${n.puntos} puntos. Te faltan ${n.falta} para el siguiente.`,
      cuerpo: h("div", { class: "lista" }, fila("Pruebas ganadas", n.pruebas, 10), fila("Temas dominados", n.coronas, 30), fila("Islas superadas", n.islas, 100),
        h("p", { class: "pequeno suave", style: { marginTop: "10px" } }, "Sale de tus respuestas en los quices, no de cuánto camines. Si un tema dominado se marchita, sus puntos vuelven al repasarlo.")),
      acciones: [{ texto: "Cerrar" }, { texto: "Cambiar mi personaje", clase: "primario", valor: true }] });
    if (ya) alVestir();
  };
}

// ---------- misiones ----------

export function misionesDelAula(t, mundos) {
  const out = [], e = t.entregas.find((x) => x.estado !== "hecha" && x.dias_restantes != null && x.dias_restantes <= 10);
  if (t.sesion_en_curso?.guiada) out.push(["play", "Sigue tu sesión guiada", "Quedó a la mitad", "#/guiada"]);
  else if (t.sesion_en_curso) out.push(["reloj", `Estudiando: ${t.sesion_en_curso.titulo}`, "Toca para terminar la sesión", "#/hoy"]);
  if (e) out.push(["bandera", e.titulo, `${e.dias_restantes < 0 ? "Venció" : "Se entrega"} ${cuando(e.fecha_limite, false)}`, "#/hoy"]);
  if (t.repaso?.pendientes) out.push(["estudio", `Repasa ${son(t.repaso.pendientes, "tarjeta", "tarjetas")}`, "Están en tu escritorio", "#/estudio/repaso"]);
  const pide = mundos.filter((m) => m.activo && m.creias + m.grietas + m.por_ganar).sort((a, b) => b.creias + b.grietas - a.creias - a.grietas)[0];
  if (pide) out.push(["corona", `Cuida ${pide.materia}`, [pide.grietas && son(pide.grietas, "tema marchito", "temas marchitos"), pide.creias && `${pide.creias} que creías saber`, pide.por_ganar && son(pide.por_ganar, "corona por ganar", "coronas por ganar")].filter(Boolean).join(" · "), `#/mapa/${pide.codigo}`]);
  if (t.propuestas) out.push(["bandeja", `Revisa ${son(t.propuestas, "nota", "notas")} en la bandeja`, "Entregas y fechas por aceptar", "#/bandeja"]);
  const nuevo = mundos.filter((m) => m.activo && m.temas).sort((a, b) => a.pruebas / a.temas - b.pruebas / b.temas)[0];
  if (nuevo && out.length < 3) out.push(["mapa", `Explora ${nuevo.materia}`, nuevo.pruebas ? "Es donde menos has avanzado" : "Todavía no has ganado nada ahí", `#/mapa/${nuevo.codigo}`]);
  if (!t.sesion_en_curso) out.splice(1, 0, ["play", "Estudiar ahora", "Una sesión armada con lo que te toca", "#/guiada"]);
  return out.slice(0, 3);
}

export function pintarMisiones(contenido) {
  const caja = $("misiones");
  if (!Array.isArray(contenido)) return vaciar(caja, contenido);
  vaciar(caja, contenido.length ? h("h2", "Misiones") : null, contenido.map(([icono, titulo, sub, href]) =>
    h("a", { class: "mision", href }, h("span", { class: "sello-mision" }, ico(icono)), h("span", { class: "crece" }, h("b", titulo), h("small", sub)), ico("der"))));
}

// ---------- que hay cerca ----------

export function pintarCercano(p, usar) {
  const b = $("cercano");
  b.classList.toggle("ve", !!p);
  if (!p) return;
  vaciar(b, h("kbd", { class: "con-teclado" }, "E"), h("span", { class: "crece" }, h("b", p.titulo), p.dice ? h("small", p.dice) : null), h("span", { class: "verbo" }, p.verbo || "Abrir"));
  b.onclick = () => usar(p);
}

let quitarLugar;
export function anunciar(titulo, sub, color) {
  const l = $("lugar");
  clearTimeout(quitarLugar);
  l.classList.remove("ve");
  void l.offsetWidth;                         // reinicia la animacion
  vaciar(l, h("b", titulo), sub ? h("span", sub) : null);
  l.style.setProperty("--c", color || "var(--sol)");
  l.classList.add("ve");
  quitarLugar = setTimeout(() => l.classList.remove("ve"), 3600);
}

export function ayudaInicial() {
  if (guardado.leer("ayuda")) return;
  const dedo = matchMedia("(pointer: coarse)").matches;
  const fila = (t, x) => h("div", h("span", { class: "teclas" }, t.map((k) => h("kbd", k))), x);
  const caja = $("ayuda");
  vaciar(caja, h("b", "Cómo moverte"), dedo ? [h("p", "Toca el piso para caminar y toca un objeto para usarlo."), h("p", "Arrastra para mirar alrededor y pellizca para acercarte.")]
    : [fila(["Clic"], "caminar o usar algo"), fila(["W", "A", "S", "D"], "caminar"), fila(["E"], "usar lo que tengas cerca"), fila(["Shift"], "correr"), h("div", h("span", { class: "teclas" }, "Arrastra"), "mirar alrededor")],
  h("p", { class: "pequeno suave" }, "La barra de abajo abre cualquier pantalla sin caminar."),
  boton("Entendido", () => { guardado.poner("ayuda", true); caja.classList.remove("ve"); }, "primario chico"));
  caja.classList.add("ve");
}

// ---------- minimapa ----------

export function minimapa(islas, alViajar) {
  const c = $("minimapa");
  c.classList.toggle("ve", !!islas);
  if (!islas) return null;
  const x = c.getContext("2d"), W = (c.width = 440), H = (c.height = 250), M = 26;
  const x0 = Math.min(...islas.map((i) => i.x - i.r)), x1 = Math.max(...islas.map((i) => i.x + i.r)), z0 = Math.min(...islas.map((i) => i.z - i.r)), z1 = Math.max(...islas.map((i) => i.z + i.r));
  const k = Math.min((W - 2 * M) / (x1 - x0), (H - 2 * M) / (z1 - z0)), en = (a, b) => [W / 2 + (a - (x0 + x1) / 2) * k, H / 2 + (b - (z0 + z1) / 2) * k];
  c.onclick = (e) => {
    const q = c.getBoundingClientRect(), px = ((e.clientX - q.left) / q.width) * W, py = ((e.clientY - q.top) / q.height) * H;
    const cerca = islas.map((i) => { const [a, b] = en(i.x, i.z); return [Math.hypot(a - px, b - py), i]; }).sort((a, b) => a[0] - b[0])[0];
    if (cerca[0] < 60) alViajar(cerca[1]);
  };
  const texto = getComputedStyle(document.documentElement);
  return (pos, giro) => {
    x.clearRect(0, 0, W, H);
    x.lineCap = "round";
    x.strokeStyle = "rgba(255,255,255,.55)";
    x.lineWidth = 5;
    x.setLineDash([1, 10]);
    x.beginPath();
    islas.forEach((i, n) => x[n ? "lineTo" : "moveTo"](...en(i.x, i.z)));
    x.stroke();
    x.setLineDash([]);
    for (const i of islas) {
      const [a, b] = en(i.x, i.z), r = Math.max(11, i.r * k);
      x.beginPath();
      x.arc(a, b, r, 0, 7);
      x.fillStyle = i.temas ? "#f1dca6" : "rgba(241,220,166,.4)";
      x.fill();
      if (i.va) { x.beginPath(); x.moveTo(a, b); x.arc(a, b, r, -1.5708, -1.5708 + i.va * 6.2832); x.fillStyle = i.color; x.fill(); }
      x.lineWidth = i.superada ? 5 : 2;
      x.strokeStyle = i.superada ? "#ffc93c" : "rgba(23,48,43,.55)";
      x.beginPath();
      x.arc(a, b, r, 0, 7);
      x.stroke();
      x.fillStyle = "#17302b";
      x.font = `700 ${Math.min(24, r * 1.1)}px Fredoka, sans-serif`;
      x.textAlign = "center";
      x.textBaseline = "middle";
      x.fillText(i.numero, a, b + 1);
      if (i.sigue) { x.fillStyle = "#e4572e"; x.beginPath(); x.arc(a + r * 0.75, b - r * 0.75, 7, 0, 7); x.fill(); x.lineWidth = 2.5; x.strokeStyle = "#fff"; x.stroke(); }
    }
    const [a, b] = en(pos.x, pos.z);
    x.save();
    x.translate(a, b);
    x.rotate(Math.PI - giro);
    x.fillStyle = texto.getPropertyValue("--sol") || "#ffc93c";
    x.strokeStyle = "#17302b";
    x.lineWidth = 4;
    x.lineJoin = "round";
    x.beginPath();
    x.moveTo(0, -15);
    x.lineTo(10, 11);
    x.lineTo(0, 5);
    x.lineTo(-10, 11);
    x.closePath();
    x.stroke();
    x.fill();
    x.restore();
  };
}

// ---------- tu personaje ----------

export function vestidor(alCambiar, alCerrar) {
  const caja = $("vestidor"), a = aspecto();
  const poner = (k, v) => { a[k] = v; guardado.poner("aspecto", a); alCambiar(a); pintar(); };
  const colores = (k, rotulo) => h("div", h("div", { class: "rotulo" }, rotulo), h("div", { class: "muestras" }, OPCIONES[k].map((c, i) =>
    h("button", { type: "button", class: a[k] === c ? "si" : "", style: { background: c }, "aria-label": `${rotulo} ${i + 1}`, "aria-pressed": String(a[k] === c), onclick: () => poner(k, c) }))));
  const formas = (k, rotulo) => h("div", h("div", { class: "rotulo" }, rotulo), h("div", { class: "fila envuelve", style: { gap: "6px" } }, OPCIONES[k].map(([v, t]) =>
    h("button", { type: "button", class: "boton chico" + (a[k] === v ? " primario" : ""), "aria-pressed": String(a[k] === v), onclick: () => poner(k, v) }, t))));
  function pintar() {
    vaciar(caja, h("h2", "Tu personaje"), colores("piel", "Piel"), formas("peinado", "Peinado"), colores("pelo", "Color del pelo"), colores("ropa", "Camiseta"), colores("morral", "Morral"), formas("extra", "Accesorio"),
      boton("Listo", () => { caja.classList.remove("ve"); alCerrar(); }, "primario"));
  }
  pintar();
  caja.classList.add("ve");
}

// ---------- ajustes ----------

export function ajustes({ calidad, alCalidad, alLuz, alVestir, alPanel, alSalir }) {
  const elegir = (rotulo, valor, opciones, al, nota) => {
    const s = h("select", { class: "campo", onchange: () => al(s.value) }, opciones.map(([v, t]) => h("option", { value: v }, t)));
    s.value = valor;
    return h("div", h("label", { class: "rotulo" }, rotulo, s), nota ? h("div", { class: "pequeno tenue" }, nota) : null);
  };
  return dialogo({
    titulo: "Ajustes del aula",
    cuerpo: (cerrar) => h("div",
      elegir("Calidad gráfica", guardado.leer("calidad", "auto"), [["auto", "Automática"], ["alta", "Alta"], ["media", "Media"], ["baja", "Baja, para ahorrar batería"]], (v) => { guardado.poner("calidad", v); alCalidad(v); }, `Ahora mismo: ${calidad()}.`),
      elegir("Luz del aula", guardado.leer("luz", "hora"), [["hora", "Según la hora"], ["10", "Siempre de día"], ["17.5", "Siempre de tarde"], ["21", "Siempre de noche"]], (v) => { guardado.poner("luz", v); alLuz(); }),
      elegir("Sonido", suena() ? "si" : "no", [["si", "Encendido"], ["no", "Apagado"]], (v) => ponerSonido(v === "si")),
      h("div", { class: "fila envuelve", style: { margin: "16px 0 6px" } },
        boton("Cambiar mi personaje", () => { cerrar(); alVestir(); }),
        boton("Volver al panel", alPanel),
        boton("Cerrar sesión", alSalir, "fantasma", "salir"))),
  });
}
