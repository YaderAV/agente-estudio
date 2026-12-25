// =============================================================
// Revision semanal: que paso, que funciono y UN cambio para la semana
// siguiente, que vuelve a salir en la proxima revision. Los datos y las
// sugerencias son revision_semanal(), en la base: no hay modelo.
// =============================================================

import {
  h, api, enviar, botonAccion, chipMateria, vacio, seccion, diaLargo, diaCorto, cuando, minTexto, avisar,
  cambio, sumarDias, diaSemana, DIAS, DIAS3, ir, hoy,
} from "./nucleo.js";
import { planear, verTarea } from "./acciones.js";
import { nota } from "./notas.js";

const tarjeta = (...x) => h("div", { class: "tarjeta" }, ...x);
const lista = (filas) => tarjeta(h("div", { class: "lista" }, filas));
const ficha = (numero, rotulo, nota) => h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, numero),
  h("div", { class: "rotulo" }, rotulo), nota ? h("div", { class: "nota" }, nota) : null);
const fila = (titulo, meta, extra) => h("div", { class: "item" }, h("div", { class: "crece" },
  h("div", { class: "titulo" }, titulo), meta ? h("div", { class: "meta fila envuelve", style: { gap: "6px" } }, meta) : null), extra);

export const huboAlgo = (r) => r.minutos || r.tarjetas || r.practica.total || r.sesiones.total || r.hechas.length || r.aprendido.length;

// Una barra por dia, con su cifra: el alto es relativo al mejor dia.
function semana(dias) {
  const tope = Math.max(30, ...dias.map((d) => d.min));
  return h("div", { class: "semana-barras" }, dias.map((d) => h("div", { title: `${DIAS[diaSemana(d.dia)]}: ${minTexto(d.min)}, ${d.tarjetas} tarjetas, ${d.preguntas} preguntas` },
    h("span", { class: "pequeno tenue" }, d.min ? minTexto(d.min) : d.tarjetas ? `${d.tarjetas} tarj.` : d.preguntas ? `${d.preguntas} preg.` : ""),
    h("i", { style: { height: `${Math.max(3, (d.min / tope) * 70)}px` }, class: d.min || d.tarjetas || d.preguntas ? "" : "nada" }),
    h("span", { class: "pequeno suave" }, DIAS3[diaSemana(d.dia)]))));
}

function comparacion(r) {
  if (!r.minutos_antes) return null;
  const d = r.minutos - r.minutos_antes;
  return Math.abs(d) < 10 ? "igual que la anterior" : `${minTexto(Math.abs(d))} ${d > 0 ? "más" : "menos"} que la anterior`;
}

// Las ultimas semanas, una debajo de otra. Con una sola no hay que comparar.
function semanaASemana(semanas) {
  if (semanas.length < 2) return null;
  const de = (a, b) => (b ? `${a} de ${b}` : "—");
  const num = (x, tag = "td") => h(tag, { class: "num" }, x);
  return seccion("Semana a semana", null, tarjeta(h("div", { class: "tabla-desliza" }, h("table", { class: "datos" },
    h("thead", h("tr", h("th", "Semana"), ["Estudio", "Repaso", "Sesiones", "A tiempo"].map((x) => num(x, "th")))),
    h("tbody", semanas.map((s) => h("tr", h("td", h("a", { href: `#/revision/${s.semana}` }, diaCorto(s.semana).slice(4))),
      num(s.minutos ? minTexto(s.minutos) : "—"), num(s.dias_repaso ? `${s.dias_repaso} día${s.dias_repaso > 1 ? "s" : ""}` : "—"),
      num(de(s.hechas, s.sesiones)), num(de(s.a_tiempo, s.clases)))))))),
  h("p", { class: "pequeno suave" }, "Repaso: días con tarjetas o quices. Sesiones: las que cumpliste. A tiempo: clases cargadas en menos de 24 horas."));
}

const loEsperado = ({ evaluaciones, mensaje }) => (evaluaciones.length ? seccion("Lo que esperabas y lo que sacaste", null,
  lista(evaluaciones.map((e) => fila(e.titulo, [e.codigo ? chipMateria(e.codigo) : null, `esperabas ${nota(e.esperada)}, sacaste ${nota(e.nota)}`]))),
  mensaje ? h("p", { class: "pequeno suave" }, mensaje) : null) : null);

export async function ver(lienzo, r0) {
  const pedida = /^\d{4}-\d{2}-\d{2}$/.test(r0.partes[1] || "") ? r0.partes[1] : null;
  const r = await api("/revision" + (pedida ? `?semana=${pedida}` : ""));
  const { sesiones: s, practica: p } = r;

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", "Revisión de la semana"),
      h("div", { class: "sub" }, `${diaLargo(r.desde)} a ${diaLargo(r.hasta)}${r.en_curso ? " · todavía no termina" : ""}${r.hecha_en ? " · revisada" : ""}`)),
    h("div", { class: "acciones" },
      h("a", { class: "boton fantasma", href: `#/revision/${sumarDias(r.desde, -7)}` }, "Semana anterior"),
      sumarDias(r.desde, 7) <= hoy() ? h("a", { class: "boton fantasma", href: `#/revision/${sumarDias(r.desde, 7)}` }, "Siguiente") : null)));

  if (r.ajuste_anterior) {
    lienzo.append(tarjeta(h("div", { class: "pequeno suave" }, "Lo que ibas a cambiar esta semana"),
      h("div", { style: { fontWeight: 600 } }, r.ajuste_anterior), h("div", { class: "pequeno tenue" }, "¿Lo hiciste? ¿Sirvió?")));
  }

  if (huboAlgo(r)) {
    lienzo.append(h("div", { class: "rejilla fichas", style: { marginTop: "14px" } },
      ficha(minTexto(r.minutos), "de estudio", comparacion(r)),
      ficha(`${r.dias_estudio} de 7`, "días con estudio", r.tarjetas ? `${r.tarjetas} tarjetas repasadas` : null),
      s.total ? ficha(`${s.hechas} de ${s.total}`, "sesiones cumplidas", s.sin_marcar ? `${s.sin_marcar} sin marcar` : null) : null,
      p.total ? ficha(`${p.aciertos} de ${p.total}`, "preguntas bien", p.trampas ? `caíste en ${p.caidas} de ${p.trampas} trampas` : null) : null),
    seccion("Día por día", null, tarjeta(semana(r.dias))));
  } else {
    lienzo.append(tarjeta(vacio("Semana sin registro", "No hay estudio, quices ni cierres. Si fue descanso, también cuenta.")));
  }

  if (r.sugerencias.length) {
    lienzo.append(seccion("Lo que más ayudaría", null, lista(r.sugerencias.map((x) =>
      fila(x.texto, null, h("a", { class: "boton chico", href: x.enlace }, "Ir"))))));
  }
  if (r.aprendido.length) {
    lienzo.append(seccion("Lo que escribiste al cerrar cada día", null, lista(r.aprendido.map((x) => fila(x.texto, diaLargo(x.fecha))))));
  }
  if (r.hechas.length || r.tiempos.length) {
    lienzo.append(seccion("Lo que terminaste y cuánto tardó", null,
      r.hechas.length ? lista(r.hechas.map((t) => fila(t.titulo, [t.codigo ? chipMateria(t.codigo) : null,
        t.real ? `calculado ${minTexto(t.estimado)}, tardaste ${minTexto(t.real)}` : "sin tiempo registrado"]))) : null,
      r.tiempos.length ? h("p", { class: "pequeno suave" }, "Con tu historial, el planificador reserva: "
        + r.tiempos.map((t) => `${t.tipo}, ${minTexto(t.minutos)} (de entrada serían ${minTexto(t.base)})`).join("; ") + ".") : null));
  }
  if (r.sin_cargar.length) {
    lienzo.append(seccion(`Clases sin cargar (${r.sin_cargar.length} de ${r.clases})`, null,
      lista(r.sin_cargar.map((c) => fila(c.materia, diaLargo(c.fecha))))));
  }

  for (const s of [semanaASemana(r.semanas), loEsperado(r.esperadas)]) if (s) lienzo.append(s);

  const ajuste = h("input", { class: "campo", id: "ajuste", maxlength: 300, value: r.ajuste || "",
    placeholder: "Ej.: estudiar redes apenas llegue, antes de abrir el celular" });
  const guardar = async () => {
    avisar((await enviar("/revision", { semana: r.desde, ajuste: ajuste.value })).mensaje);
    cambio();
  };
  lienzo.append(...[
    seccion("Un cambio para la próxima semana", null, tarjeta(
      h("label", { class: "pequeno suave", for: "ajuste" }, "Uno solo y concreto: qué, cuándo y dónde. Te lo recuerdo en la próxima revisión."), ajuste)),
    r.proxima.entregas.length ? seccion("Lo que viene", null, lista(r.proxima.entregas.map((e) =>
      h("div", { class: "item", style: { cursor: "pointer" }, onclick: () => verTarea(e.id).catch((x) => avisar(x.message, true)) },
        h("div", { class: "crece" }, h("div", { class: "titulo" }, e.titulo), h("div", { class: "meta" },
          [e.codigo, e.peso_nota && `${Number(e.peso_nota)}%`].filter(Boolean).join(" · "))),
        h("span", { class: "chip" }, cuando(e.fecha_limite, false)))))) : null,
    h("div", { class: "fila envuelve", style: { marginTop: "18px", gap: "8px" } },
      botonAccion("Guardar la revisión", async () => { await guardar(); ir("#/hoy"); }, "primario", "ok"),
      sumarDias(r.proxima.hasta, 0) >= hoy() ? botonAccion(`Guardar y planear desde el ${diaCorto(r.proxima.desde)}`, async () => {
        await guardar();
        await planear(r.proxima.desde, 7);
      }, "", "rayo") : null)].filter(Boolean));
  return { fijo: true };                    // un repintado borraria lo escrito
}
