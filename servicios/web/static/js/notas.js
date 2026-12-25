// =============================================================
// Notas: como vas en cada materia y cuanto necesitas en lo que falta.
// Las cuentas y la frase las hace la base (notas_de(), en
// db/init/19_notas_y_cierre.sql); aqui solo se muestran.
// =============================================================

import { h, enviar, boton, formulario, avisar, cambio } from "./nucleo.js";

export const nota = (x) => (x == null ? "—" : Number(x).toFixed(2).replace(".", ","));
const pct = (x) => Number(x || 0).toLocaleString("es-CO", { maximumFractionDigits: 1 });

const ESTADOS = {
  perdida: ["alerta", "no alcanza"], riesgo: ["alerta", "en riesgo"], pesos: ["aviso", "revisa los porcentajes"],
  meta_lejos: ["aviso", "meta fuera de alcance"], bajo_meta: ["aviso", "bajo tu meta"], bien: ["ok", "vas bien"],
  asegurada: ["ok", "ya pasaste"], aprobada: ["ok", "aprobada"], sin_notas: ["", "sin notas"],
};
const chipEstado = (n) => h("span", { class: "chip " + ESTADOS[n.estado][0] }, ESTADOS[n.estado][1]);

const num = (x) => (x == null || x === "" ? null : Number(x));

// t: {id, titulo, nota, nota_esperada, peso_nota}. Devuelve true si se guardo.
export const ponerNota = (t) => formulario({
  titulo: t.titulo,
  sub: t.nota == null ? "De 0 a 5. Si todavía no sale, escribe la que crees que sacaste y luego las comparas."
    : "La nota que sacaste, de 0 a 5. Déjala vacía para borrarla.",
  campos: [
    t.nota == null ? { n: "esperada", rotulo: "La que esperas", tipo: "numero", min: 0, max: 5, paso: "any", valor: t.nota_esperada } : null,
    [{ n: "nota", rotulo: "Nota", tipo: "numero", min: 0, max: 5, paso: "any", valor: t.nota },
      { n: "peso", rotulo: "Peso en la nota final (%)", tipo: "numero", min: 0, max: 100, paso: "any", valor: t.peso_nota }]],
  al: async ({ esperada = null, ...v }) => {
    let r = null;                           // la esperada va primero: con la nota puesta ya no se acepta
    if (t.nota == null && esperada !== num(t.nota_esperada)) r = await enviar(`/tareas/${t.id}/nota-esperada`, { nota: esperada });
    if (v.nota !== num(t.nota) || v.peso !== num(t.peso_nota)) r = await enviar(`/tareas/${t.id}/nota`, v);
    if (r) avisar(r.mensaje);
    cambio();
    return true;
  },
});

export const botonNota = (t) => boton(t.nota != null ? nota(t.nota) : t.nota_esperada != null ? `Espero ${nota(t.nota_esperada)}` : "Nota",
  () => ponerNota(t).catch((e) => avisar(e.message, true)), "chico" + (t.nota == null ? " fantasma" : ""));

const editarMeta = (n) => formulario({
  titulo: "Tu meta en " + n.materia, sub: "La nota final a la que apuntas. Vacía: usa la meta general de Sistema → Preferencias.",
  campos: [{ n: "meta", rotulo: "Meta (0 a 5)", tipo: "numero", min: 0, max: 5, paso: "any", valor: n.meta_propia ? n.meta : null }],
  al: async (v) => {
    avisar((await enviar(`/notas/${encodeURIComponent(n.codigo)}/meta`, v, "PUT")).mensaje);
    cambio();
    return true;
  },
});

// La tarjeta de arriba en Evaluaciones.
export function tarjetaNotas(n) {
  const falta = Math.max(0, n.registrado - n.evaluado), sin = Math.max(0, 100 - n.registrado);
  const tramo = (clase, x) => h("i", { class: clase, style: { width: Math.min(100, x) + "%" } });
  const dato = (numero, rotulo) => h("div", h("div", { style: { fontSize: "24px", fontWeight: 650 } }, numero), h("div", { class: "pequeno suave" }, rotulo));
  const calculable = n.actual != null && n.estado !== "pesos" && Number(n.resto) > 0;
  const alcanza = (x) => (Number(x) > 5 ? "no alcanza" : nota(x));
  return h("div", { class: "tarjeta", style: { marginBottom: "14px" } },
    h("div", { class: "fila entre envuelve" }, h("div", { class: "fila" }, h("b", "La nota de este curso"), chipEstado(n)),
      boton(`Meta: ${nota(n.meta)}`, () => editarMeta(n).catch((e) => avisar(e.message, true)), "chico fantasma")),
    n.actual != null ? h("div", { class: "fila envuelve", style: { gap: "28px", margin: "12px 0 4px" } },
      dato(nota(n.actual), Number(n.resto) > 0 ? "vas en" : "nota final"),
      calculable && dato(alcanza(n.para_minima), `necesitas para pasar (${nota(n.minima)})`),
      calculable && dato(alcanza(n.para_meta), `necesitas para tu meta (${nota(n.meta)})`)) : null,
    h("p", { class: "suave", style: { margin: "8px 0" } }, n.estado === "sin_notas"
      ? "Pon la nota y el porcentaje de cada evaluación, y te digo cuánto necesitas en lo que falta." : n.mensaje),
    n.notas_sin_peso ? h("p", { class: "pequeno", style: { color: "var(--aviso)" } },
      n.notas_sin_peso === 1 ? "Hay 1 nota sin porcentaje: todavía no cuenta." : `Hay ${n.notas_sin_peso} notas sin porcentaje: todavía no cuentan.`) : null,
    h("div", { class: "barra-nota", role: "img",
      "aria-label": `Calificado ${pct(n.evaluado)}%, por calificar ${pct(falta)}%, sin registrar ${pct(sin)}%` },
    tramo("presentado", n.evaluado), tramo("por-presentar", Math.min(falta, 100 - n.evaluado))),
    h("div", { class: "fila envuelve pequeno suave", style: { gap: "16px" } },
      h("span", h("i", { class: "muestra presentado" }), `Calificado · ${pct(n.evaluado)}%`),
      h("span", h("i", { class: "muestra por-presentar" }), `Por calificar · ${pct(falta)}%`),
      sin ? h("span", h("i", { class: "muestra" }), `Sin registrar · ${pct(sin)}%`) : null));
}

// En Hoy: solo las materias que ya tienen algo que contar.
export const filaNotas = (n) => h("a", { class: "item", href: `#/cursos/${n.codigo}/evaluaciones`, style: { color: "inherit", textDecoration: "none" } },
  h("span", { class: "franja", color: n.color }),
  h("div", { class: "crece" }, h("div", { class: "titulo" }, n.materia), h("div", { class: "meta" }, n.mensaje)),
  chipEstado(n));
