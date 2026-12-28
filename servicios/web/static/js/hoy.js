// =============================================================
// Hoy: una sola cosa grande (estudiar), lo que quedo empezado, y despues
// lo que toca, lo que se vence y como va la semana. Casi todo sale de UNA
// consulta: la funcion tablero() de la base (db/init/09_panel.sql). Ningun
// modelo de lenguaje interviene.
// =============================================================

import {
  h, ico, api, tablero, boton, botonAccion, chipMateria, vacio, nada, seccion, hora, diaLargo, cuando,
  minTexto, reloj, diaSemana, fechaHora, avisar, insignia, estado, recientes, guardado, formulario, vaciar,
  lunesDe, sumarDias, haceCuanto, DIAS3,
} from "./nucleo.js";
import {
  nuevaTarea, verTarea, casillaTarea, planear, confirmarPlan, marcarSesion, iniciarSesion,
  terminarSesion, abrirDelCalendario, minutosGuiada, tarjetaGuiada,
} from "./acciones.js";
import { filaNotas } from "./notas.js";
import { huboAlgo } from "./revision.js";

const mayuscula = (s) => s.charAt(0).toUpperCase() + s.slice(1);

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
      h("div", { class: "meta fila envuelve", style: { gap: "6px" } }, chipMateria(e.codigo, e.color),
        [e.tipo, e.proyecto && `parte de "${e.proyecto}"`, e.peso_nota && `${Number(e.peso_nota)}%`, e.esfuerzo_est_min && minTexto(e.esfuerzo_est_min),
          e.subtareas_abiertas && `${e.subtareas_abiertas} partes abiertas`].filter(Boolean).join(" · "))),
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

const queHubo = (d) => [d.min && minTexto(d.min), d.tarjetas && `${d.tarjetas} tarjetas`, d.preguntas && `${d.preguntas} preguntas`].filter(Boolean).join(", ");

function calor(actividad) {
  const nivel = (d) => (!d.min && !d.tarjetas && !d.preguntas ? "" : d.min >= 120 ? "n4" : d.min >= 60 ? "n3"
    : d.min >= 25 || d.tarjetas + d.preguntas >= 20 ? "n2" : "n1");
  const huecos = actividad.length ? (diaSemana(actividad[0].dia) + 6) % 7 : 0;   // la semana empieza en lunes
  return h("div", { class: "calor", role: "img", "aria-label": "Minutos de estudio por día en las últimas 12 semanas" },
    Array.from({ length: huecos }, () => h("i", { style: { visibility: "hidden" } })),
    actividad.map((d) => h("i", { class: nivel(d), title: `${diaLargo(d.dia)}: ${queHubo(d) || "sin estudio"}` })));
}

// El momento de estudiar, atado a algo que ya se hace todos los dias. Un
// plan "despues de X" ayuda a arrancar mas que un recordatorio (las fuentes,
// en docs/interfaz.md). Se guarda en este navegador.
function momento() {
  const linea = h("p", { class: "momento" });
  const editar = () => formulario({
    titulo: "¿Cuándo vas a estudiar?",
    sub: "Átalo a algo que ya haces todos los días. Así no depende de que te acuerdes.",
    campos: [
      { n: "cuando", rotulo: "Justo después de…", valor: guardado.leer("momento")?.cuando, requerido: true, marcador: "cenar" },
      { n: "donde", rotulo: "Dónde (opcional)", valor: guardado.leer("momento")?.donde, marcador: "en el escritorio" }],
    extra: guardado.leer("momento") ? [{ texto: "Quitar", clase: "fantasma", al: async () => { guardado.poner("momento", null); pintar(); } }] : [],
    al: async (v) => { guardado.poner("momento", v); pintar(); },
  });
  const pintar = () => {
    const m = guardado.leer("momento");
    vaciar(linea, ico("reloj"), m ? h("span", "Tu momento: después de ", h("b", m.cuando), m.donde ? `, ${m.donde}` : "", ".") : h("span", "¿Ahora no puedes?"),
      h("button", { class: "enlace", type: "button", onclick: editar }, m ? "Cambiar" : "Elige tu momento del día"));
  };
  pintar();
  return linea;
}

// Lo que quedo empezado: quices sin terminar y lo ultimo que se abrio aqui.
function sigue(practica) {
  const quices = (practica?.quices || []).filter((q) => !q.terminado_en).slice(0, 2).map((q) => ({ ruta: `#/quiz/${q.id}`, titulo: q.titulo,
    nota: q.respondidas ? `Van ${q.respondidas} de ${q.preguntas} preguntas` : `${q.preguntas} preguntas, sin empezar`,
    materia: estado.porCodigo[q.codigo] }));
  const vistos = recientes.leer().filter((x) => x.tipo !== "materia").map((x) => ({ ruta: x.ruta, titulo: x.titulo,
    nota: `${mayuscula(x.tipo)} · la abriste ${haceCuanto(x.en)}`.replace("Palacio · la", "Palacio · lo"), color: x.color, icono: x.tipo === "palacio" ? "palacio" : "cursos" }));
  const todo = [...quices, ...vistos].slice(0, 3);
  if (!todo.length) return null;
  return seccion("Continúa donde ibas", null, h("div", { class: "rejilla sigue" }, todo.map((x) =>
    h("a", { class: "tarjeta clic fila", href: x.ruta },
      x.materia ? insignia(x.materia.materia, x.materia.color) : h("span", { class: "insignia", color: x.color }, ico(x.icono || "rayo")),
      h("div", { class: "crece" }, h("div", { class: "titulo corta" }, x.titulo), h("div", { class: "pequeno suave corta" }, x.nota)),
      ico("der")))));
}

// Los siete dias de esta semana. Un dia sin estudio queda vacio y ya: no hay
// cuenta que se pierda ni que vuelva a cero.
function semana(e, fecha, falta) {
  const lunes = lunesDe(fecha), porDia = Object.fromEntries(e.actividad.map((d) => [d.dia, d]));
  const dias = Array.from({ length: 7 }, (_, i) => {
    const iso = sumarDias(lunes, i), d = porDia[iso];
    return { iso, hubo: Boolean(d && (d.min || d.tarjetas || d.preguntas)), d };
  });
  const n = dias.filter((d) => d.hubo).length;
  return seccion("Tu semana", falta ? null : h("a", { class: "boton chico fantasma", href: "#/revision" }, "Revisar la semana"), h("div", { class: "tarjeta" },
    h("ol", { class: "siete" }, dias.map(({ iso, hubo, d }) => h("li", { class: [hubo && "hubo", iso === fecha && "hoy", iso > fecha && "falta"].filter(Boolean).join(" "),
      title: `${diaLargo(iso)}${hubo ? `: ${queHubo(d)}` : ""}` }, h("i", hubo ? ico("ok") : null), h("span", DIAS3[diaSemana(iso)])))),
    h("p", { class: "suave", style: { margin: "12px 0 0" } }, !n ? "Todavía no hay estudio esta semana." : [
      `${n} ${n === 1 ? "día" : "días"} con estudio`, e.min_semana ? minTexto(e.min_semana) : null, e.tarjetas_semana ? `${e.tarjetas_semana} tarjetas` : null,
      e.preguntas_semana ? `${e.preguntas_semana} preguntas` : null].filter(Boolean).join(" · ")),
    h("details", { class: "mas-detalle" }, h("summary", "Últimas 12 semanas"), calor(e.actividad),
      h("p", { class: "pequeno suave", style: { margin: "8px 0 0" } }, "Cada cuadro es un día; más oscuro, más minutos.")),
    falta ? h("a", { class: "aviso-linea", href: "#/revision" }, ico("recargar"), h("span", { class: "crece" }, "Falta tu revisión de la semana: diez minutos"), ico("der")) : null));
}

export async function ver(lienzo) {
  const tocaRevision = [0, 1, 2].includes(new Date().getDay());       // domingo, lunes o martes
  const [t, notas, rev, guiada, practica] = await Promise.all([tablero(), api("/notas").catch(() => []),
    tocaRevision ? api("/revision").catch(() => null) : null,
    api("/guiada", { params: { minutos: minutosGuiada() } }).catch(() => null), api("/practica").catch(() => null)]);
  const ahora = new Date(), esNoche = ahora.getHours() >= 18 || ahora.getHours() < 4;
  const { semestre: s, repaso: r, estudio: e } = t;
  let tic = null;

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", mayuscula(diaLargo(t.fecha))),
      h("div", { class: "sub" }, !s ? "Sin semestre activo" : s.semana > s.semanas ? "El semestre ya terminó" : `Semana ${s.semana} de ${s.semanas} · quedan ${s.dias_restantes} días de semestre`)),
    h("div", { class: "acciones" },
      esNoche ? h("a", { class: "boton", href: "#/cierre" }, ico("ok"), "Cerrar el día") : null,
      boton("Entrega", () => nuevaTarea(), "", "mas"))));

  // Recien instalado: antes de estudiar hay que cargar las materias.
  if (!t.cursos.length) {
    lienzo.append(h("div", { class: "tarjeta" }, vacio("Aún no hay materias",
      "Carga tu semestre, tus materias y tu horario para que aparezcan aquí tus clases y entregas.",
      h("a", { class: "boton primario", href: "#/semestre" }, ico("semestre"), "Cargar el semestre"))));
  }

  // Lo primero y lo mas grande: estudiar. O la sesion que ya esta corriendo.
  if (t.sesion_en_curso && !t.sesion_en_curso.guiada) {
    const se = t.sesion_en_curso;
    const crono = h("div", { class: "cronometro" }, "0:00");
    const pintar = () => { crono.textContent = reloj((Date.now() - new Date(se.inicio).getTime()) / 1000); };
    pintar();
    tic = setInterval(pintar, 1000);
    lienzo.append(h("section", { class: "guiada" },
      h("p", { class: "detalle" }, "Estudiando ahora"), h("h2", se.titulo), crono,
      se.fin_previsto && h("p", { class: "detalle" }, `Previsto hasta las ${hora(se.fin_previsto)}`),
      h("div", { class: "mandos" }, botonAccion("Terminar", () => terminarSesion(se.id), "primario grande", "alto"))));
  } else {
    const pie = h("div", { class: "pie" }, r.pendientes ? h("a", { href: "#/estudio/repaso" }, `Solo repasar ${r.pendientes === 1 ? "la tarjeta" : `las ${r.pendientes} tarjetas`} de hoy`) : null, momento());
    lienzo.append((guiada && tarjetaGuiada(guiada, undefined, pie)) || "");
  }
  lienzo.append(sigue(practica) || "");

  // Agenda y entregas
  const hayPropuestas = t.agenda.some((a) => a.estado === "propuesta");
  const pc = t.proxima_clase;
  const agenda = seccion("Agenda de hoy",
    [hayPropuestas && botonAccion("Confirmar el plan de hoy", () => confirmarPlan(t.fecha), "chico"),
      botonAccion("Planear", () => planear(), "chico fantasma", "rayo"),
      h("a", { class: "boton chico fantasma", href: "#/calendario" }, "Ver la semana")],
    h("div", { class: "tarjeta" }, t.agenda.length
      ? h("div", { class: "lista" }, t.agenda.map((a) => filaAgenda(a, ahora)))
      : nada("Hoy no hay clases, eventos ni sesiones de estudio."),
    pc ? h("a", { class: "aviso-linea", href: `#/cursos/${pc.codigo}` }, ico("reloj"),
      h("span", { class: "crece" }, `Próxima clase: ${pc.materia}, ${cuando(pc.inicio)}${pc.salon ? ` · salón ${pc.salon}` : ""}`), ico("der")) : null));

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
      : nada("No tienes entregas pendientes.", h("button", { class: "enlace", type: "button", onclick: () => nuevaTarea() }, "Anotar una")),
    t.propuestas ? h("a", { class: "aviso-linea", href: "#/bandeja" }, ico("bandeja"),
      h("span", { class: "crece" }, `${t.propuestas} por aceptar en la bandeja`), ico("der")) : null));

  const conNotas = notas.filter((n) => n.estado !== "sin_notas");
  const porRepasar = t.cursos.filter((c) => c.tarjetas_por_repasar);
  lienzo.append(h("div", { class: "dos-col" },
    h("div", agenda, sinMarcar, entregas),
    h("div", semana(e, t.fecha, rev && !rev.hecha_en && huboAlgo(rev)),
      conNotas.length ? seccion("Cómo vas", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" }, conNotas.map(filaNotas)))) : null,
      porRepasar.length ? seccion("Repasar por materia", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" }, porRepasar.map((c) =>
        h("a", { class: "item", href: `#/estudio/repaso?materia=${c.codigo}` }, insignia(c.materia, c.color, "chica"),
          h("span", { class: "crece titulo corta" }, c.materia), h("span", { class: "pequeno suave" }, c.tarjetas_por_repasar === 1 ? "1 tarjeta" : `${c.tarjetas_por_repasar} tarjetas`), ico("der")))))) : null)));

  return { salir: () => clearInterval(tic) };
}
