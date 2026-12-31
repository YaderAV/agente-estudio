// =============================================================
// Cierre del dia: un minuto para decir que se hizo, que no y que quedo
// de hoy. Lo que falto vuelve al planificador y sale aqui mismo para
// confirmarlo. Los datos son cierre_dia() y cerrar_dia().
// =============================================================

import {
  h, api, enviar, botonAccion, chipMateria, vacio, seccion, hora, diaLargo, cuando,
  minTexto, avisar, vaciar, cambio,
} from "./nucleo.js";
import { confirmarPlan, filaSesion, marcasDe } from "./acciones.js";
import { ponerNota, nota } from "./notas.js";

const cuantos = (n, que) => `${n} ${que}${n === 1 ? "" : "s"}`;
const lista = (filas) => h("div", { class: "tarjeta" }, h("div", { class: "lista" }, filas));

// Fila con una accion que se resuelve ahi mismo, sin perder lo escrito.
function filaPendiente(t, meta, texto, accion) {
  const fila = h("div", { class: "item" }, h("div", { class: "crece" }, h("div", { class: "titulo" }, t.titulo),
    h("div", { class: "meta fila", style: { gap: "6px" } }, t.codigo ? chipMateria(t.codigo) : null, meta)),
  botonAccion(texto, async () => { if (await accion()) fila.remove(); }, "chico"));
  return fila;
}

function resultado(r) {
  const plan = r.plan || [];
  const confirmar = botonAccion("Confirmar el plan", async () => {
    await confirmarPlan(r.desde, r.hasta);
    confirmar.replaceWith(h("span", { class: "chip ok" }, "confirmado"));
  }, "primario", "ok");
  const marcadas = [r.hechas && `${r.hechas} hecha${r.hechas > 1 ? "s" : ""}`, r.omitidas && `${r.omitidas} sin hacer`].filter(Boolean).join(" y ");
  return h("div",
    h("div", { class: "tarjeta" }, h("b", "Día cerrado."), marcadas ? ` Sesiones: ${marcadas}.` : "", " Descansa."),
    plan.length ? seccion("Así queda lo que falta", confirmar, lista(plan.map((p) => h("div", { class: "item" },
      h("div", { class: "crece" }, h("div", { class: "titulo" }, p.tarea),
        h("div", { class: "meta" }, [p.materia, `${diaLargo(p.inicio)}, ${hora(p.inicio)}–${hora(p.fin)}`].filter(Boolean).join(" · "))))))) : null,
    r.sin_espacio?.length ? h("p", { class: "chip aviso", style: { marginTop: "10px", whiteSpace: "normal" } }, "No cabe todo: " + r.sin_espacio.join("; ")) : null,
    h("p", { style: { marginTop: "14px" } }, h("a", { class: "boton", href: "#/hoy" }, "Volver a Hoy")));
}

export async function ver(lienzo) {
  const d = await api("/cierre");
  const marcas = new Map();
  const cuerpo = h("div");
  const texto = h("textarea", { class: "campo", rows: 3, maxlength: 2000, id: "cierre-texto",
    placeholder: "De memoria, sin mirar: lo que entendí hoy es… Lo que me costó fue…" });
  texto.value = d.texto || "";

  const n = d.hecho;
  const logros = [n.minutos && `${minTexto(n.minutos)} de estudio`, n.tarjetas && cuantos(n.tarjetas, "tarjeta"),
    n.preguntas && cuantos(n.preguntas, "pregunta"), ...n.tareas].filter(Boolean);
  const manana = [
    ...d.agenda_manana.map((a) => h("div", { class: "item" }, h("span", { class: "hora" }, hora(a.inicio)),
      h("span", { class: "franja", color: a.color || "var(--azul)" }),
      h("div", { class: "crece" }, h("div", { class: "titulo" }, a.titulo), h("div", { class: "meta" },
        { clase: "Clase", evento: "Evento", estudio: "Estudio", entrega: "Entrega" }[a.tipo])),
      a.estado === "propuesta" ? h("span", { class: "chip" }, "propuesta") : null)),
    ...d.entregas.map((e) => h("div", { class: "item" }, h("div", { class: "crece" }, h("div", { class: "titulo" }, e.titulo),
      h("div", { class: "meta" }, [e.codigo, "se entrega " + cuando(e.fecha_limite, false)].filter(Boolean).join(" · "))))),
  ];

  const cerrar = botonAccion("Cerrar el día", async () => {
    const sesiones = marcasDe(marcas);
    if (!sesiones) return;
    const r = await enviar("/cierre", { texto: texto.value, sesiones });
    vaciar(cuerpo, resultado(r));
    cambio();
    window.scrollTo(0, 0);
    document.getElementById("vista").scrollTop = 0;      // en el aula 3D se desplaza la ventana, no la pagina
  }, "primario", "ok");

  vaciar(cuerpo,
    h("div", { class: "tarjeta" }, h("b", "Hoy: "), logros.length ? logros.join(" · ") : "nada registrado todavía. También cuenta descansar."),
    d.sesiones.length ? seccion("¿Qué pasó con estas sesiones?", null, lista(d.sesiones.map((s) => filaSesion(s, marcas))),
      h("p", { class: "pequeno tenue" }, "Lo que no hiciste, o hiciste a medias, se vuelve a repartir. Lo que no marques queda para después.")) : null,
    d.vencidas.length ? seccion("Se venció y sigue abierto", null, lista(d.vencidas.map((t) =>
      filaPendiente(t, "vencía " + cuando(t.fecha_limite, false), "Ya la hice", async () => {
        avisar((await enviar(`/tareas/${t.id}/completar`)).mensaje);
        if (Number(t.peso_nota)) await ponerNota(t);      // recien presentado es cuando mejor se calcula
        return true;
      })))) : null,
    d.sin_nota.length ? seccion("¿Ya salió la nota?", null, lista(d.sin_nota.map((t) =>
      filaPendiente(t, `${Number(t.peso_nota)}%${t.nota_esperada == null ? "" : ` · esperas ${nota(t.nota_esperada)}`}`,
        "Poner nota", () => ponerNota(t))))) : null,
    seccion("Qué aprendiste y qué te costó", null, h("div", { class: "tarjeta" },
      h("label", { class: "pequeno suave", for: "cierre-texto" }, "Una o dos frases. Recordarlo sin mirar ya es repasar."), texto)),
    seccion("Mañana y lo que viene", null, manana.length || d.por_repasar
      ? lista([...manana, d.por_repasar ? h("div", { class: "item" }, h("div", { class: "crece titulo" }, `${cuantos(d.por_repasar, "tarjeta")} por repasar`)) : null].filter(Boolean))
      : h("div", { class: "tarjeta" }, vacio("Día libre", "Sin clases, entregas ni estudio agendado."))),
    h("div", { style: { marginTop: "18px" } }, cerrar));

  lienzo.append(h("div", { class: "cabecera" }, h("div", h("h1", "Cierre del día"),
    h("div", { class: "sub" }, `${diaLargo(d.fecha)}${d.cerrado_en ? ` · ya lo cerraste a las ${hora(d.cerrado_en)}` : " · toma un minuto"}`))), cuerpo);
  return { fijo: true };                    // un repintado borraria lo escrito
}
