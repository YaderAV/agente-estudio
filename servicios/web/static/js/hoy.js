// =============================================================
// Hoy: lo que toca, lo que se vence y cuanto se ha estudiado.
// Toda la pantalla sale de UNA consulta: la funcion tablero() de la
// base (db/init/09_panel.sql). Ningun modelo de lenguaje interviene.
// =============================================================

import {
  h, ico, api, tablero, boton, botonAccion, chipMateria, vacio, seccion, hora, diaLargo, cuando,
  minTexto, reloj, diaSemana, fechaHora, avisar,
} from "./nucleo.js";
import {
  nuevaTarea, verTarea, casillaTarea, planear, confirmarPlan, marcarSesion, iniciarSesion,
  terminarSesion, abrirDelCalendario, minutosGuiada, tarjetaGuiada,
} from "./acciones.js";
import { filaNotas } from "./notas.js";
import { huboAlgo } from "./revision.js";

const mayuscula = (s) => s.charAt(0).toUpperCase() + s.slice(1);

function ficha({ numero, rotulo, nota, enlace, llama, barra }) {
  const f = h(enlace ? "a" : "div", { class: "tarjeta ficha" + (enlace ? " clic" : "") + (llama ? " llama" : ""),
    href: enlace, style: enlace ? { color: "inherit", textDecoration: "none" } : null },
  h("div", { class: "numero" }, numero), h("div", { class: "rotulo" }, rotulo),
  barra != null && h("div", { class: "barra", style: { marginTop: "8px" } }, h("i", { style: { width: Math.min(100, barra * 100) + "%" } })),
  nota && h("div", { class: "nota" }, nota));
  return f;
}

function chipFecha(e) {
  const d = e.dias_restantes;
  const clase = d == null ? "" : d < 0 ? " alerta" : d < 2 ? " aviso" : "";
  return h("span", { class: "chip" + clase }, d != null && d < 0 ? "vencida · " + cuando(e.fecha_limite, false) : cuando(e.fecha_limite));
}

// La misma casilla que en Pendientes: marca o reabre, y pregunta antes
// de cerrar un proyecto que aun tiene partes abiertas.
export function filaEntrega(e) {
  const hecha = e.estado === "hecha";
  return h("div", { class: "item" + (hecha ? " hecha" : "") },
    casillaTarea({ ...e, partes: e.subtareas_abiertas || 0, partes_hechas: 0 }),
    h("div", { class: "crece", style: { cursor: "pointer" }, onclick: () => verTarea(e.id).catch((x) => avisar(x.message, true)) },
      h("div", { class: "titulo" }, e.titulo),
      h("div", { class: "meta fila envuelve", style: { gap: "6px" } }, chipMateria(e.codigo, e.color), e.tipo,
        e.proyecto ? `· parte de "${e.proyecto}"` : null,
        e.peso_nota ? `· ${Number(e.peso_nota)}%` : null,
        e.esfuerzo_est_min ? `· ${minTexto(e.esfuerzo_est_min)}` : null,
        e.subtareas_abiertas ? `· ${e.subtareas_abiertas} partes abiertas` : null)),
    hecha ? null : chipFecha(e));
}

function filaAgenda(a, ahora) {
  const enCurso = new Date(a.inicio) <= ahora && ahora < new Date(a.fin);
  const paso = new Date(a.fin) <= ahora;
  const que = { clase: "Clase", evento: "Evento", estudio: "Estudio", entrega: "Entrega" }[a.tipo] || a.tipo;
  let accion = null;
  if (a.tipo === "estudio" && a.estado === "agendada") accion = botonAccion("Empezar", () => iniciarSesion(a.id), "chico", "play");
  if (a.tipo === "estudio" && a.estado === "en_progreso") accion = botonAccion("Terminar", () => terminarSesion(a.id), "chico primario", "alto");
  return h("div", { class: "item" + (enCurso ? " ahora" : ""), style: paso && !enCurso ? { opacity: ".55" } : null },
    h("span", { class: "hora" }, a.tipo === "entrega" ? hora(a.inicio) : `${hora(a.inicio)}–${hora(a.fin)}`),
    h("span", { class: "franja", color: a.tipo === "evento" ? "var(--azul)" : a.color }),
    h("div", { class: "crece", style: { cursor: "pointer" }, onclick: () => abrirDelCalendario(a) },
      h("div", { class: "titulo" }, a.titulo),
      h("div", { class: "meta" }, [que, a.tipo === "clase" && a.detalle ? `salón ${a.detalle}` : a.detalle].filter(Boolean).join(" · "))),
    a.estado === "propuesta" ? h("span", { class: "chip" }, "propuesta") : null,
    a.estado === "completada" ? h("span", { class: "chip ok" }, "hecha") : null,
    accion && h("div", { class: "acciones" }, accion));
}

function calor(actividad) {
  const nivel = (d) => (!d.min && !d.tarjetas && !d.preguntas ? "" : d.min >= 120 ? "n4" : d.min >= 60 ? "n3"
    : d.min >= 25 || d.tarjetas + d.preguntas >= 20 ? "n2" : "n1");
  const que = (d) => [minTexto(d.min), d.tarjetas && `${d.tarjetas} tarjetas`, d.preguntas && `${d.preguntas} preguntas`].filter(Boolean).join(", ");
  const huecos = actividad.length ? (diaSemana(actividad[0].dia) + 6) % 7 : 0;   // la semana empieza en lunes
  return h("div", { class: "calor", role: "img", "aria-label": "Minutos de estudio por día en las últimas 12 semanas" },
    Array.from({ length: huecos }, () => h("i", { style: { visibility: "hidden" } })),
    actividad.map((d) => h("i", { class: nivel(d), title: `${diaLargo(d.dia)}: ${que(d)}` })));
}

export async function ver(lienzo) {
  const tocaRevision = [0, 1, 2].includes(new Date().getDay());       // domingo, lunes o martes
  const [t, notas, rev, guiada] = await Promise.all([tablero(), api("/notas").catch(() => []),
    tocaRevision ? api("/revision").catch(() => null) : null,
    api("/guiada", { params: { minutos: minutosGuiada() } }).catch(() => null)]);
  const ahora = new Date();
  const { semestre: s, repaso: r, estudio: e } = t;
  let tic = null;

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", mayuscula(diaLargo(t.fecha))),
      h("div", { class: "sub" }, !s ? "Sin semestre activo" : s.semana > s.semanas ? "El semestre ya terminó" : `Semana ${s.semana} de ${s.semanas} · quedan ${s.dias_restantes} días de semestre`)),
    h("div", { class: "acciones" },
      h("a", { class: "boton" + (ahora.getHours() >= 18 || ahora.getHours() < 4 ? " primario" : ""), href: "#/cierre" }, ico("ok"), "Cerrar el día"),
      botonAccion("Planear la semana", () => planear(), "", "rayo"),
      boton("Entrega", () => nuevaTarea(), "primario", "mas"))));

  // Sesion de estudio corriendo ahora
  if (t.sesion_en_curso && !t.sesion_en_curso.guiada) {
    const se = t.sesion_en_curso;
    const crono = h("div", { class: "cronometro" }, "0:00");
    const pintar = () => { crono.textContent = reloj((Date.now() - new Date(se.inicio).getTime()) / 1000); };
    pintar();
    tic = setInterval(pintar, 1000);
    lienzo.append(h("div", { class: "tarjeta fila envuelve", style: { borderTop: "5px solid var(--c)", marginBottom: "14px" }, color: se.color || "var(--acento)" },
      h("div", { class: "crece" }, h("div", { class: "suave pequeno" }, "Estudiando ahora"),
        h("div", { style: { fontWeight: 650, fontSize: "17px" } }, se.titulo),
        se.fin_previsto && h("div", { class: "pequeno tenue" }, `previsto hasta las ${hora(se.fin_previsto)}`)),
      crono, botonAccion("Terminar", () => terminarSesion(se.id), "primario", "alto")));
  } else if (guiada) lienzo.append(tarjetaGuiada(guiada) || "");

  if (rev && !rev.hecha_en && huboAlgo(rev)) {
    lienzo.append(h("a", { class: "tarjeta clic fila", href: "#/revision", style: { color: "inherit", textDecoration: "none", marginBottom: "14px" } },
      h("div", { class: "crece" }, h("b", "Revisa tu semana"), h("div", { class: "pequeno suave" }, "Diez minutos: qué funcionó y un cambio para la que viene.")),
      h("span", { class: "chip" }, "pendiente")));
  }

  const pc = t.proxima_clase;
  lienzo.append(h("div", { class: "rejilla fichas" },
    ficha({ numero: r.pendientes, rotulo: "tarjetas para repasar", enlace: "#/estudio/repaso", llama: r.pendientes > 0,
      nota: r.total ? `${r.por_repasar} repasos · ${Math.min(r.nuevas_disponibles, Math.max(r.cupo_nuevas - r.nuevas_hoy, 0))} nuevas` : "aún no hay tarjetas: crea un palacio" }),
    ficha({ numero: minTexto(e.min_hoy), rotulo: "estudiado hoy", barra: e.meta_min_dia ? e.min_hoy / e.meta_min_dia : 0,
      nota: `${minTexto(e.min_semana)} esta semana` }),
    ficha({ numero: e.racha_dias, rotulo: e.racha_dias === 1 ? "día de racha" : "días de racha",
      nota: `${e.tarjetas_semana} tarjetas${e.preguntas_semana ? ` y ${e.preguntas_semana} preguntas` : ""} esta semana` }),
    pc ? ficha({ numero: hora(pc.inicio), rotulo: pc.materia, enlace: `#/cursos/${pc.codigo}`,
      nota: `${cuando(pc.inicio, false)}${pc.salon ? ` · salón ${pc.salon}` : ""}` }) : null,
    ficha({ numero: t.propuestas, rotulo: "por revisar en la bandeja", enlace: "#/bandeja",
      nota: "entregas y fechas por aceptar" })));

  // Agenda y entregas
  const hayPropuestas = t.agenda.some((a) => a.estado === "propuesta");
  const agenda = seccion("Agenda de hoy",
    [hayPropuestas && botonAccion("Confirmar el plan de hoy", () => confirmarPlan(t.fecha), "chico"),
      h("a", { class: "boton chico fantasma", href: "#/calendario" }, "Ver la semana")],
    t.agenda.length
      ? h("div", { class: "tarjeta" }, h("div", { class: "lista" }, t.agenda.map((a) => filaAgenda(a, ahora))))
      : h("div", { class: "tarjeta" }, vacio("Día libre", "No hay clases, eventos ni sesiones de estudio para hoy.")));

  const sinMarcar = t.sesiones_sin_marcar?.length
    ? seccion("¿Estudiaste?", null, h("div", { class: "tarjeta" },
      h("p", { class: "suave pequeno" }, "Sesiones que ya pasaron. Marcarlas ajusta cuánto te falta de cada entrega."),
      h("div", { class: "lista" }, t.sesiones_sin_marcar.map((x) => h("div", { class: "item" },
        h("div", { class: "crece" }, h("div", { class: "titulo" }, x.titulo), h("div", { class: "meta" }, fechaHora(x.inicio))),
        h("div", { class: "acciones" },
          botonAccion("No pude", () => marcarSesion(x.id, "omitida"), "chico fantasma"),
          botonAccion("Sí", () => marcarSesion(x.id, "completada"), "chico", "ok")))))))
    : null;

  const entregas = seccion("Entregas",
    h("a", { class: "boton chico fantasma", href: "#/calendario/mes" }, "Ver el mes"),
    h("div", { class: "tarjeta" }, t.entregas.length
      ? h("div", { class: "lista" }, t.entregas.map(filaEntrega))
      : vacio("Nada pendiente", "Cuando anotes una entrega, o aceptes una de la bandeja, aparece aquí.")));

  lienzo.append(h("div", { class: "dos-col" }, h("div", agenda, sinMarcar), entregas));

  const conNotas = notas.filter((n) => n.estado !== "sin_notas");
  if (conNotas.length) lienzo.append(seccion("Cómo vas", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" }, conNotas.map(filaNotas)))));

  // Cursos
  lienzo.append(seccion("Cursos", h("a", { class: "boton chico fantasma", href: "#/cursos" }, "Ver todos"),
    t.cursos.length ? null : h("div", { class: "tarjeta" }, vacio("Aún no hay materias",
      "Carga tu semestre, tus materias y tu horario para que aparezcan aquí tus clases y entregas.",
      h("a", { class: "boton primario", href: "#/semestre" }, ico("semestre"), "Cargar el semestre"))),
    h("div", { class: "rejilla" }, t.cursos.map((c) => h("a", { class: "tarjeta curso clic", color: c.color, href: `#/cursos/${c.codigo}`,
      style: { color: "inherit", textDecoration: "none" } },
    h("div", h("div", { class: "nombre" }, c.materia), h("div", { class: "pequeno tenue" }, c.codigo)),
    h("div", { class: "cifras" },
      h("span", h("b", c.clases), " clases"),
      h("span", h("b", c.clases_con_palacio), " palacios"),
      c.tarjetas_por_repasar ? h("span", h("b", c.tarjetas_por_repasar), " por repasar") : null),
    c.proxima_entrega
      ? h("div", { class: "pequeno" }, h("span", { class: "suave" }, "Sigue: "), c.proxima_entrega, " · ", cuando(c.proxima_entrega_fecha, false))
      : h("div", { class: "pequeno tenue" }, "Sin entregas pendientes"))))));

  // Actividad
  lienzo.append(seccion("Actividad de estudio", h("a", { class: "boton chico fantasma", href: "#/revision" }, "Revisar la semana"),
    h("div", { class: "tarjeta" }, calor(e.actividad),
      h("div", { class: "leyenda" }, h("span", "Últimas 12 semanas · cada cuadro es un día; más oscuro, más minutos de estudio.")))));

  return { salir: () => clearInterval(tic) };
}
