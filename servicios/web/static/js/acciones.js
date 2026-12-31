// =============================================================
// Lo que se puede HACER desde varias pantallas: crear y editar
// entregas, eventos y sesiones, armar el plan de estudio, generar un
// palacio mental. Cada accion es una llamada a una funcion de la base
// (a traves de la API); aqui solo esta el formulario.
// =============================================================

import {
  h, api, enviar, agente, formulario, dialogo, confirmar, avisar, cambio, estado, hoy, hora, vaciar, md,
  fechaISO, sumarDias, diaLargo, fechaHora, cuando, minTexto, chipMateria, ir, p2, ico, boton, botonAccion, guardado,
} from "./nucleo.js";

const TIPOS_TAREA = ["entrega", "taller", "quiz", "parcial", "proyecto", "lectura", "exposicion",
  "pendiente", "personal"];
const TIPOS_EVENTO = ["personal", "academico", "trabajo", "salud", "viaje", "otro"];
const PRIORIDADES = [[1, "1 · baja"], [2, "2"], [3, "3 · normal"], [4, "4"], [5, "5 · crítica"]];
const materias = () => [["", "Sin materia"], ...estado.cursos.map((c) => [c.codigo, c.materia])];

export const hecho = (r, omision) => {
  avisar(r?.mensaje || omision);
  cambio();
};

// ---------- entregas y tareas ----------

export function nuevaTarea({ materia = "", fecha = "", hora: aLas = "23:59", titulo = "", tipo = "entrega", peso = null, sub = null } = {}) {
  const ayuda = h("div", { class: "pequeno tenue" });
  let pedido = 0;
  return formulario({
    // Sin un tiempo tuyo, el plan usa lo que sueles tardar: aqui se ve cuanto es.
    alCambiar: async (v, e) => {
      const este = ++pedido;
      const q = new URLSearchParams({ tipo: v.tipo, ...(v.materia && { materia: v.materia }), ...(v.peso_nota != null && { peso: v.peso_nota }) });
      const r = await api(`/estimacion?${q}`).catch(() => null);
      if (!r || este !== pedido) return;
      e.esfuerzo_est_min.placeholder = `${r.minutos}`;
      ayuda.textContent = `Vacío: el plan reserva ${minTexto(r.minutos)}${r.tareas ? `, según tus últimas ${r.tareas} de este tipo` : ""}.`;
    },
    titulo: "Nueva entrega", sub,
    campos: [
      { n: "titulo", rotulo: "Qué hay que entregar", requerido: true, valor: titulo },
      [{ n: "materia", rotulo: "Materia", tipo: "select", opciones: materias(), valor: materia },
        { n: "tipo", rotulo: "Tipo", tipo: "select", opciones: TIPOS_TAREA, valor: tipo }],
      [{ n: "fecha", rotulo: "Fecha límite", tipo: "fecha", valor: fecha },
        { n: "hora", rotulo: "Hora", tipo: "hora", valor: aLas }],
      [{ n: "esfuerzo_est_min", rotulo: "Tiempo que calculas (min)", tipo: "numero", min: 5, paso: 5,
        ayuda },
      { n: "peso_nota", rotulo: "Peso en la nota (%)", tipo: "numero", min: 0, max: 100, paso: "any", valor: peso }],
      { n: "nota", rotulo: "Nota, si ya la tienes (0 a 5)", tipo: "numero", min: 0, max: 5, paso: "any" },
    ],
    guardar: "Crear",
    al: async (v) => {
      if (v.nota != null && !v.materia) throw new Error("Para ponerle nota, elige la materia.");
      const t = await enviar("/tareas", {
        titulo: v.titulo, materia: v.materia, tipo: v.tipo,
        fecha_limite: v.fecha ? `${v.fecha}T${v.hora || "23:59"}` : null,
        esfuerzo_est_min: v.esfuerzo_est_min, peso_nota: v.peso_nota,
        // Una ya calificada es del pasado: con este origen la base no rechaza la fecha.
        origen: v.nota != null ? "importado" : "manual",
      });
      hecho(v.nota == null ? t : await enviar(`/tareas/${t.id}/nota`, { nota: v.nota, peso: v.peso_nota }), "Entrega creada.");
    },
  });
}

export const completarTarea = async (id) => hecho(await enviar(`/tareas/${id}/completar`), "Hecha.");

const abiertaEs = (t) => t.estado === "pendiente" || t.estado === "en_progreso";

// La casilla redonda de una tarea o una parte: marca como hecha o la
// reabre. Lo que pasa con el proyecto (cerrarse con la ultima parte,
// reabrirse si una parte vuelve a abrirse, cerrar sus partes si se
// marca el) lo hace el trigger trg_tareas_completada; aqui solo se avisa.
// t.partes / t.partes_hechas vienen de tareas_del_curso(); padre es el
// proyecto de esta parte, si se conoce.
export function casillaTarea(t, { padre = null, alCambiar = cambio } = {}) {
  const hecha = t.estado === "hecha";
  const b = h("button", { class: "casilla-tarea" + (hecha ? " hecha" : ""), type: "button",
    title: hecha ? "Reabrir" : "Marcar como hecha", "aria-pressed": hecha ? "true" : "false",
    "aria-label": `${hecha ? "Reabrir" : "Marcar como hecha"}: ${t.titulo}` }, ico("ok"));
  b.onclick = async () => {
    b.disabled = true;
    try {
      if (hecha) {
        await enviar(`/tareas/${t.id}`, { estado: "pendiente" }, "PATCH");
        avisar(padre?.estado === "hecha" ? `Reabierta. "${padre.titulo}" vuelve a pendientes.` : `"${t.titulo}" vuelve a pendientes.`);
      } else {
        const abiertas = (t.partes || 0) - (t.partes_hechas || 0);
        if (abiertas > 0 && !(await confirmar(`¿Marcar "${t.titulo}" como hecho?`,
          abiertas === 1 ? "Le queda 1 parte abierta: también quedará hecha."
            : `Le quedan ${abiertas} partes abiertas: también quedarán hechas.`, "Marcar todo"))) return;
        const r = await enviar(`/tareas/${t.id}/completar`);
        const ultima = padre && abiertaEs(padre) && (padre.partes || 0) - (padre.partes_hechas || 0) === 1;
        avisar(ultima ? `Listo. Era la última parte: "${padre.titulo}" quedó hecho.` : r?.mensaje || "Hecha.");
      }
      await alCambiar();
    } catch (e) {
      avisar(e.message, true);
    } finally {
      b.disabled = false;
    }
  };
  return b;
}

// Agregar una parte a una tarea: crear_tarea con parent_id. La materia
// la hereda del proyecto (trigger), y si el proyecto ya estaba hecho
// el mismo trigger lo reabre.
export function campoParte(t, { alAgregar = cambio, alCerrar = null } = {}) {
  const entrada = h("input", { class: "campo", maxlength: 200, placeholder: "Nueva parte y Enter…",
    "aria-label": `Nueva parte de ${t.titulo}` });
  // Sin <form>: este campo tambien vive dentro del formulario de una tarea.
  const agregar = async () => {
    const titulo = entrada.value.trim();
    if (!titulo || entrada.disabled) return;
    entrada.disabled = true;
    try {
      const r = await enviar("/tareas", { titulo, parent_id: t.id, tipo: "pendiente", origen: "manual" });
      avisar(r?.duplicado ? r.mensaje : t.estado === "hecha" ? `Parte agregada: "${t.titulo}" vuelve a pendientes.` : "Parte agregada.");
      entrada.value = "";
      await alAgregar();
    } catch (x) {
      avisar(x.message, true);
    } finally {
      entrada.disabled = false;
      if (entrada.isConnected) entrada.focus();
    }
  };
  entrada.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      agregar();
    } else if (e.key === "Escape" && alCerrar) {
      e.preventDefault();
      alCerrar();
    }
  });
  return h("div", { class: "agregar-parte" }, entrada,
    h("button", { class: "boton chico", type: "button", onclick: agregar }, ico("mas"), "Agregar"),
    alCerrar ? h("button", { class: "boton chico fantasma", type: "button", onclick: alCerrar }, "Listo") : null);
}

// Las partes de una tarea dentro de su dialogo: se marcan, se reabren y
// se agregan ahi mismo, sin cerrar el dialogo.
function bloquePartes(t) {
  const caja = h("div", { class: "partes-dialogo" });
  let partes = [];
  let proyecto = t;
  const leer = (x) => {
    proyecto = x;
    partes = (x.subtareas || []).filter((s) => s.estado !== "cancelada");
    proyecto.partes = partes.length;
    proyecto.partes_hechas = partes.filter((s) => s.estado === "hecha").length;
  };
  const recargar = async (seguirEscribiendo = false) => {
    const antes = proyecto.estado;
    leer(await api(`/tareas/${t.id}`));
    t.subtareas = proyecto.subtareas;    // "Ya la hice" cuenta las partes al dia
    pintar();
    if (seguirEscribiendo) caja.querySelector(".agregar-parte input")?.focus();
    cambio();
    if (antes !== proyecto.estado && proyecto.estado === "hecha") avisar(`"${proyecto.titulo}" quedó hecho con su última parte.`);
  };
  const pintar = () => {
    const { partes: n, partes_hechas: hechas } = proyecto;
    vaciar(caja,
      h("label", { class: "rotulo" }, n ? `Partes · ${hechas} de ${n} hechas` : "Partes"),
      n ? h("div", { class: "barra", style: { margin: "2px 0 4px" } }, h("i", { style: { width: (100 * hechas) / n + "%" } })) : null,
      n ? h("div", { class: "lista" }, partes.map((s) => h("div", { class: "item" + (s.estado === "hecha" ? " hecha" : "") },
        casillaTarea(s, { padre: proyecto, alCambiar: () => recargar() }),
        h("div", { class: "crece" }, h("div", { class: "titulo" }, s.titulo),
          s.fecha_limite && s.estado !== "hecha" ? h("div", { class: "meta" }, cuando(s.fecha_limite)) : null))))
        : h("div", { class: "pequeno tenue" }, "Divide lo grande en pasos y márcalos a medida que avances."),
      abiertaEs(proyecto) || n ? campoParte(proyecto, { alAgregar: () => recargar(true) }) : null);
  };
  leer(t);
  pintar();
  return caja;
}

export async function estudiarAhora({ tarea_id = null, tema_id = null } = {}) {
  hecho(await enviar("/estudio/iniciar", { tarea_id, tema_id }), "Sesión iniciada.");
}

export async function verTarea(id) {
  const t = await api(`/tareas/${id}`);
  const abierta = t.estado === "pendiente" || t.estado === "en_progreso";
  const codigo = estado.cursos.find((c) => c.materia_id === t.materia_id)?.codigo;
  const sub = [codigo, t.tipo === "pendiente" ? null : t.tipo, abierta ? null : t.estado,
    t.esfuerzo_real_min ? `llevas ${minTexto(t.esfuerzo_real_min)}` : null].filter(Boolean).join(" · ");
  return formulario({
    titulo: t.titulo, sub,
    campos: [
      t.descripcion ? { nodo: h("div", { class: "pequeno suave detalle" }, md(t.descripcion)) } : null,
      { n: "titulo", rotulo: "Título", valor: t.titulo, requerido: true },
      [{ n: "fecha", rotulo: "Fecha límite", tipo: "fecha", valor: t.fecha_limite ? fechaISO(t.fecha_limite) : "" },
        { n: "hora", rotulo: "Hora", tipo: "hora", valor: t.fecha_limite ? hora(t.fecha_limite) : "23:59" }],
      [{ n: "prioridad", rotulo: "Prioridad", tipo: "select", opciones: PRIORIDADES, valor: t.prioridad },
        { n: "tipo", rotulo: "Tipo", tipo: "select", opciones: TIPOS_TAREA, valor: t.tipo }],
      [{ n: "esfuerzo_est_min", rotulo: "Tiempo que calculas (min)", tipo: "numero", min: 5, paso: 5,
        valor: t.esfuerzo_est_min },
      { n: "peso_nota", rotulo: "Peso en la nota (%)", tipo: "numero", min: 0, max: 100, paso: "any",
        valor: t.peso_nota }],
      abierta || t.subtareas?.length ? { nodo: bloquePartes(t) } : null,
    ],
    extra: abierta ? [
      { texto: "Cancelarla", clase: "fantasma peligro", al: async () => {
        if (!(await confirmar("¿Cancelar esta entrega?", "Deja de aparecer en pendientes. Se puede reabrir.", "Cancelarla", true))) return false;
        hecho(await enviar(`/tareas/${id}`, { estado: "cancelada" }, "PATCH"), "Cancelada.");
      } },
      ["parcial", "quiz"].includes(t.tipo) && t.materia_id
        ? { texto: "Simulacro", al: async () => { generarQuiz({ tipo: "simulacro", tarea: id }).catch((e) => avisar(e.message, true)); } } : null,
      { texto: "Estudiar ahora", al: () => estudiarAhora({ tarea_id: id }) },
      { texto: "Ya la hice", al: async () => {
        const n = (t.subtareas || []).filter(abiertaEs).length;
        if (n && !(await confirmar(`¿Marcar "${t.titulo}" como hecho?`,
          n === 1 ? "Le queda 1 parte abierta: también quedará hecha." : `Le quedan ${n} partes abiertas: también quedarán hechas.`,
          "Marcar todo"))) return false;
        return completarTarea(id);
      } },
    ] : [{ texto: "Reabrir", al: async () => hecho(await enviar(`/tareas/${id}`, { estado: "pendiente" }, "PATCH"), "Reabierta.") }],
    al: async (v) => hecho(await enviar(`/tareas/${id}`, {
      titulo: v.titulo !== t.titulo ? v.titulo : null,
      fecha_limite: v.fecha ? `${v.fecha}T${v.hora || "23:59"}` : null,
      prioridad: Number(v.prioridad), tipo: v.tipo,
      esfuerzo_est_min: v.esfuerzo_est_min, peso_nota: v.peso_nota,
    }, "PATCH"), "Guardado."),
  });
}

// ---------- eventos ----------

const masUnaHora = (hhmm) => {
  const [hh, mm] = hhmm.split(":").map(Number);
  return `${p2(Math.min(hh + 1, 23))}:${p2(hh >= 23 ? 59 : mm)}`;
};

export function nuevoEvento({ fecha = hoy(), inicio = "15:00" } = {}) {
  return formulario({
    titulo: "Nuevo evento",
    sub: "Una cita, una reunión, un viaje: algo que ocupa tiempo y no es clase ni estudio.",
    campos: [
      { n: "titulo", rotulo: "Título", requerido: true },
      { n: "fecha", rotulo: "Día", tipo: "fecha", valor: fecha, requerido: true },
      [{ n: "inicio", rotulo: "Desde", tipo: "hora", valor: inicio, requerido: true },
        { n: "fin", rotulo: "Hasta", tipo: "hora", valor: masUnaHora(inicio), requerido: true }],
      [{ n: "tipo", rotulo: "Tipo", tipo: "select", opciones: TIPOS_EVENTO, valor: "personal" },
        { n: "ubicacion", rotulo: "Lugar" }],
      { n: "bloquea", rotulo: "Ocupa el tiempo (el planificador no agenda estudio encima)", tipo: "casilla", valor: true },
    ],
    guardar: "Crear",
    al: async (v) => hecho(await enviar("/eventos", {
      titulo: v.titulo, inicio: `${v.fecha}T${v.inicio}`, fin: `${v.fecha}T${v.fin}`,
      tipo: v.tipo, ubicacion: v.ubicacion, bloquea: v.bloquea,
    }), "Evento creado."),
  });
}

// ev: fila de calendario() de tipo "evento"
export function verEvento(ev) {
  return formulario({
    titulo: ev.titulo, sub: `${diaLargo(ev.inicio)} · ${hora(ev.inicio)} a ${hora(ev.fin)}`,
    campos: [
      { n: "titulo", rotulo: "Título", valor: ev.titulo, requerido: true },
      { n: "fecha", rotulo: "Día", tipo: "fecha", valor: fechaISO(ev.inicio), requerido: true },
      [{ n: "inicio", rotulo: "Desde", tipo: "hora", valor: hora(ev.inicio), requerido: true },
        { n: "fin", rotulo: "Hasta", tipo: "hora", valor: hora(ev.fin), requerido: true }],
      { n: "ubicacion", rotulo: "Lugar", valor: ev.detalle },
    ],
    extra: [{ texto: "Eliminar", clase: "fantasma peligro", al: async () => {
      if (!(await confirmar(`¿Eliminar "${ev.titulo}"?`, null, "Eliminar", true))) return false;
      hecho(await api(`/eventos/${ev.id}`, { metodo: "DELETE" }), "Evento eliminado.");
    } }],
    al: async (v) => hecho(await enviar(`/eventos/${ev.id}`, {
      titulo: v.titulo, inicio: `${v.fecha}T${v.inicio}`, fin: `${v.fecha}T${v.fin}`, ubicacion: v.ubicacion,
    }, "PATCH"), "Guardado."),
  });
}

// ---------- sesiones de estudio ----------

export const marcarSesion = async (id, estadoNuevo) =>
  hecho(await enviar(`/sesiones/${id}/marcar`, { estado: estadoNuevo }),
    estadoNuevo === "completada" ? "Sesión completada." : "Sesión omitida.");

export const iniciarSesion = async (id) => hecho(await enviar(`/sesiones/${id}/iniciar`), "Sesión iniciada.");
export const terminarSesion = async (id) => hecho(await enviar(`/sesiones/${id}/terminar`), "Sesión terminada.");

export async function confirmarPlan(desde, hasta = desde) {
  hecho(await enviar("/plan/confirmar", { desde, hasta }), "Plan confirmado.");
}

// ev: fila de calendario() de tipo "estudio"
export function verSesion(ev) {
  const dia = fechaISO(ev.inicio);
  const acciones = { propuesta: [
    { texto: "Confirmar las de este día", clase: "primario", al: () => confirmarPlan(dia) },
  ], agendada: [
    { texto: "No pude", clase: "fantasma", al: () => marcarSesion(ev.id, "omitida") },
    { texto: "Ya la hice", al: () => marcarSesion(ev.id, "completada") },
    { texto: "Empezar ahora", clase: "primario", al: () => iniciarSesion(ev.id) },
  ], en_progreso: [
    { texto: "Terminar", clase: "primario", al: () => terminarSesion(ev.id) },
  ] }[ev.estado] || [];
  const nota = { propuesta: "Es una propuesta del planificador: no queda en firme hasta que la confirmes.",
    agendada: "Agendada.", en_progreso: "En curso ahora mismo.", completada: "Completada.",
    omitida: "Omitida." }[ev.estado];
  return dialogo({
    titulo: ev.titulo,
    sub: `Estudio · ${diaLargo(ev.inicio)} · ${hora(ev.inicio)} a ${hora(ev.fin)}`,
    cuerpo: h("div", h("p", chipMateria(ev.codigo, ev.color), " ", nota), ev.detalle && h("p", { class: "suave" }, ev.detalle)),
    acciones: [{ texto: "Cerrar" }, ev.ref_id && { texto: "Ver la entrega", al: async () => { verTarea(ev.ref_id).catch((e) => avisar(e.message, true)); } },
      ...acciones],
  });
}

export function verClaseHorario(ev) {
  return dialogo({
    titulo: ev.titulo,
    sub: `Clase · ${diaLargo(ev.inicio)} · ${hora(ev.inicio)} a ${hora(ev.fin)}`,
    cuerpo: h("p", chipMateria(ev.codigo, ev.color), ev.detalle ? ` Salón ${ev.detalle}` : ""),
    acciones: [{ texto: "Cerrar" }, { texto: "Ir al curso", clase: "primario", al: async () => ir(`#/cursos/${ev.codigo}`) }],
  });
}

export const abrirDelCalendario = (ev) =>
  ({ clase: verClaseHorario, evento: verEvento, estudio: verSesion, entrega: (e) => verTarea(e.id) }[ev.tipo] || (() => {}))(ev);

// Una sesion sin marcar: dos botones y, si se hizo, cuantos minutos.
// marcas es un Map que se va llenando; se manda con marcasDe().
export function filaSesion(s, marcas) {
  const minutos = h("input", { class: "campo", type: "number", min: 1, max: 720, value: s.minutos, "aria-label": "Minutos",
    style: { width: "78px" }, oninput: () => { marcas.get(s.id).minutos = minutos.value; } });
  const tiempo = h("label", { class: "fila pequeno suave oculto", style: { gap: "6px" } }, minutos, "min");
  const marcar = (estado) => () => {
    const quita = marcas.get(s.id)?.estado === estado;
    if (quita) marcas.delete(s.id);
    else marcas.set(s.id, { estado, minutos: minutos.value });
    si.setAttribute("aria-pressed", String(!quita && estado === "completada"));
    no.setAttribute("aria-pressed", String(!quita && estado === "omitida"));
    tiempo.classList.toggle("oculto", quita || estado !== "completada");
  };
  const si = boton("La hice", marcar("completada"), "chico"), no = boton("No pude", marcar("omitida"), "chico");
  const fila = h("div", { class: "item envuelve sesion-marca", style: { flexWrap: "wrap" } },
    h("span", { class: "franja", color: s.color }),
    h("div", { class: "crece", style: { minWidth: "180px" } }, h("div", { class: "titulo" }, s.titulo),
      h("div", { class: "meta" }, [s.codigo, fechaHora(s.inicio), s.estado === "en_progreso" ? "sigue en curso" : minTexto(s.minutos)].filter(Boolean).join(" · "))),
    h("div", { class: "fila", style: { gap: "6px" } }, tiempo, no, si));
  fila.hecha = () => { if (marcas.get(s.id)?.estado !== "completada") marcar("completada")(); };
  return fila;
}

// Lo marcado, como lo pide la API; null si hay unos minutos que no valen.
export function marcasDe(marcas) {
  const sesiones = [...marcas].map(([id, m]) => ({ id, estado: m.estado,
    minutos: m.estado === "completada" && m.minutos !== "" ? Number(m.minutos) : null }));
  if (sesiones.some((s) => s.minutos != null && !(Number.isInteger(s.minutos) && s.minutos >= 1 && s.minutos <= 720))) {
    avisar("Los minutos van de 1 a 720.", true);
    return null;
  }
  return sesiones;
}

// ---------- planificador ----------

// Lo que quedo sin marcar, antes de planear: si no se sabe que se hizo, el
// plan pide otra vez el mismo tiempo. Devuelve null si se cierra el cuadro.
function preguntarSesiones(sesiones) {
  const marcas = new Map();
  const filas = sesiones.map((s) => filaSesion(s, marcas));
  return dialogo({
    titulo: "Antes de planear, ¿estudiaste?",
    sub: "Lo que hiciste se descuenta. Lo que no marques, el plan lo vuelve a pedir.",
    cuerpo: h("div", filas.length > 1 ? h("p", boton("Las hice todas", () => filas.forEach((f) => f.hecha()), "chico")) : null,
      h("div", { class: "lista" }, filas)),
    acciones: [{ texto: "Cancelar" }, { texto: "Planear", clase: "primario", al: async () => {
      const lista = marcasDe(marcas);
      if (!lista) return false;
      for (const { id, ...m } of lista) {
        await enviar(`/sesiones/${id}/marcar`, m);
        marcas.delete(id);                    // si se corta a mitad, el reintento sigue desde aqui
      }
      return true;
    } }],
  });
}

// Le pide a la base un plan (funcion planificar) y lo muestra antes de
// dejarlo en firme. El plan es SQL puro: no pasa por ningun modelo.
export async function planear(desde = hoy(), dias = 7) {
  const hasta = sumarDias(desde, dias - 1);
  const { marcadas, preguntar } = await enviar("/sesiones/al-dia");
  if (preguntar.length && !await preguntarSesiones(preguntar)) return cambio();
  const r = await enviar("/plan", { desde, hasta });
  const plan = r.plan || [];
  const cuerpo = h("div",
    plan.length
      ? h("div", { class: "lista" }, plan.map((s) => h("div", { class: "item" },
        h("span", { class: "hora" }, fechaHora(s.inicio).replace(" · ", " ")),
        h("div", { class: "crece" }, h("div", { class: "titulo" }, s.tarea),
          s.motivo?.startsWith("Estudia:") ? h("div", { class: "pequeno" }, s.motivo) : null,
          h("div", { class: "meta" }, `${s.materia || ""} · hasta las ${hora(s.fin)}`)))))
      : null,
    h("p", { class: "suave", style: { marginTop: "12px" } }, r.nota),
    marcadas.length ? h("p", { class: "pequeno tenue" }, "Conté como hechas, por lo que practicaste esos días: "
      + marcadas.map((s) => `${s.titulo} (${minTexto(s.minutos)})`).join(", ") + ".") : null,
    r.sin_espacio_suficiente?.length ? h("p", { class: "chip alerta" }, "No caben: " + r.sin_espacio_suficiente.join(", ")) : null,
    r.vencidas?.length ? h("p", { class: "pequeno tenue" }, "Ya vencidas (no se planean): " + r.vencidas.join(", ")) : null);
  return dialogo({
    titulo: "Plan de estudio", sub: `${diaLargo(desde)} a ${diaLargo(hasta)} · ${plan.length} sesiones propuestas`,
    cuerpo,
    acciones: [{ texto: plan.length ? "Dejar como propuesta" : "Cerrar", al: async () => cambio() },
      plan.length && { texto: "Confirmar y agendar", clase: "primario", al: () => confirmarPlan(desde, hasta) }],
  });
}

// ---------- palacios mentales ----------

const generando = new Map();        // clase_id -> id del trabajo en el agente
export const estaGenerando = (claseId) => generando.has(claseId);

// Encola el palacio en el agente y espera a que termine. Generarlo
// toma de 6 s (nube) a medio minuto (modelo local): mientras tanto se
// puede seguir usando el panel.
export async function generarPalacio(claseId, { abrir = true } = {}) {
  if (generando.has(claseId)) {
    avisar("Ese palacio ya se está generando.");
    return null;
  }
  const t = await agente("/generar/palacio", { metodo: "POST", cuerpo: { clase_id: claseId } });
  generando.set(claseId, t.id);
  avisar("Construyendo el palacio… te aviso cuando esté.");
  cambio();
  try {
    for (let i = 0; i < 150; i++) {
      await new Promise((r) => setTimeout(r, 2000));
      const e = await agente(`/generar/${t.id}`);
      if (e.estado === "listo") {
        const r = e.resultado;
        avisar(`Palacio listo: ${r.estaciones} estaciones (${r.modelo}, ${r.segundos} s` +
               `${r.material === "fragmentos" ? ", con fragmentos de la clase" : ""}).`);
        generando.delete(claseId);
        if (abrir) ir(`#/palacio/${r.id}`);
        else cambio();
        return r;
      }
      if (e.estado === "error") throw new Error("No pude generar el palacio. " + (e.error || ""));
    }
    throw new Error("El palacio tardó demasiado. Mira en Sistema si hay algún modelo disponible.");
  } finally {
    generando.delete(claseId);
  }
}

export function botonPalacio(claseId, texto = "Crear palacio", clase = "chico") {
  const b = h("button", { class: "boton " + clase, type: "button", disabled: estaGenerando(claseId) },
    ico("palacio"), estaGenerando(claseId) ? "Generando…" : texto);
  b.addEventListener("click", async () => {
    b.disabled = true;
    b.lastChild.textContent = "Generando…";
    try {
      await generarPalacio(claseId);
    } catch (e) {
      avisar(e.message, true);
      b.disabled = false;
      b.lastChild.textContent = texto;
    }
  });
  return b;
}

// Quices y las demas pruebas: mismo mecanismo de trabajo en segundo plano que los palacios.
let preparando = false;
const vueltas = new Map();          // quiz -> pantalla desde la que se pidio: ahi se vuelve al terminarlo
export const vueltaDe = (id) => vueltas.get(id);

export function abrirQuiz(id, desde = location.hash) {
  vueltas.set(id, desde);
  ir(`#/quiz/${id}`);
}

async function preparar(ruta, cuerpo, texto) {
  if (preparando) return avisar("Ya se está preparando una prueba.");
  preparando = true;
  const inicio = Date.now(), desde = location.hash;
  const aviso = avisar(texto, false, true);
  const tic = setInterval(() => { aviso.textContent = `${texto} ${Math.round((Date.now() - inicio) / 1000)} s`; }, 1000);
  try {
    const t = await agente(ruta, { metodo: "POST", cuerpo });
    for (let i = 0; i < 150; i++) {
      await new Promise((r) => setTimeout(r, 2000));
      const e = await agente(`/generar/${t.id}`);
      if (e.estado === "listo") return abrirQuiz(e.resultado.id, desde);
      if (e.estado === "error") throw new Error("No pude prepararla: " + (e.error || ""));
    }
    throw new Error("Tardó demasiado. Mira en Sistema si hay algún modelo disponible.");
  } finally {
    clearInterval(tic);
    aviso.remove();
    preparando = false;
  }
}

export const generarQuiz = (pedido) => preparar("/generar/quiz", pedido, "Preparando y revisando las preguntas…");
export const explicame = (tema) => preparar("/generar/explicacion", { tema }, "Buscando qué no puede faltar en la explicación…");

// ---------- sesion guiada (guiada.js) ----------

const TIEMPOS = [10, 15, 25, 45];      // 10 es el minimo de la base: empezar tiene que costar poco
export const minutosGuiada = () => guardado.leer("guiada.minutos", 25);
export const enumerar = (xs) => (xs.length < 2 ? xs[0] || "" : `${xs.slice(0, -1).join(", ")} ${/^h?i(?!e)/i.test(xs.at(-1)) ? "e" : "y"} ${xs.at(-1)}`);

const ICONOS_GUIADA = { recordar: "estudio", flojo: "editar", resuelve: "papel", mezcla: "rayo", explica: "chat", cierre: "bandera" };
const EN_CORTO = {
  recordar: (p) => (p.n === 1 ? "una tarjeta" : `${p.n} tarjetas`),
  flojo: (p) => `${{ creias: "algo que creías saber", grieta: "una corona agrietada" }[p.por] || (p.n === 1 ? "una que fallaste" : `${p.n} que fallaste`)} de ${p.materia}`,
  resuelve: (p) => `un problema de parcial de ${p.materia}, en papel`,
  mezcla: (p) => `${p.n === 1 ? "una pregunta nueva" : `${p.n} preguntas nuevas`} de ${enumerar(p.materias.map((m) => m.materia))}`,
  explica: (p) => `explicar “${p.tema}”`,
  cierre: () => "una frase tuya",
};

// El boton de estudiar sin decidir por donde empezar. d: lo que responde
// GET /guiada. alCambiar(plan): escogio otro tiempo. pie: algo mas que decir
// debajo (hoy.js). Sin nada que hacer, null.
export function tarjetaGuiada({ en_curso: s, plan }, alCambiar = () => {}, pie = null) {
  if (s) {
    const van = s.pasos.filter((p) => p.hecho).length;
    return h("section", { class: "guiada" },
      h("h2", "Tu sesión va a la mitad"),
      h("div", { class: "barra", style: { maxWidth: "340px" } }, h("i", { style: { width: `${Math.max(6, (100 * van) / s.pasos.length)}%` } })),
      h("p", { class: "detalle" }, `Llevas ${minTexto(s.van)} y ${van} de ${s.pasos.length} pasos.`),
      h("div", { class: "mandos" }, h("a", { class: "boton primario grande", href: "#/guiada" }, ico("play"), "Seguir donde ibas")));
  }
  if (plan.pasos.length < 2) return null;
  const que = h("ol", { class: "ruta", "aria-label": "Lo que trae la sesión" });
  const tiempos = h("div", { class: "tiempos", role: "group", "aria-label": "Cuánto tiempo tienes" });
  const pintar = () => {
    vaciar(que, plan.pasos.map((p) => h("li", ico(ICONOS_GUIADA[p.tipo]), h("span", EN_CORTO[p.tipo](p)))));
    vaciar(tiempos, TIEMPOS.map((m) => h("button", { class: "chip" + (m === minutosGuiada() ? " acento" : ""), type: "button",
      "aria-pressed": String(m === minutosGuiada()), onclick: () => elegir(m).catch((e) => avisar(e.message, true)) }, `${m} min`)));
  };
  const elegir = async (m) => {
    guardado.poner("guiada.minutos", m);
    plan = (await api("/guiada", { params: { minutos: m } })).plan || plan;
    pintar();
    alCambiar(plan);
  };
  pintar();
  return h("section", { class: "guiada" },
    h("h2", "Estudiar ahora"), que,
    h("div", { class: "mandos" },
      botonAccion("Empezar", async () => {
        await enviar("/guiada", { minutos: minutosGuiada() });
        ir("#/guiada");
      }, "primario grande", "play"),
      tiempos),
    pie);
}

export const botonQuiz = (pedido, texto = "Quiz", clase = "") =>
  botonAccion(texto, () => generarQuiz(pedido), clase, "rayo");

export function nuevaTarjeta(materia = "") {
  return formulario({
    titulo: "Tarjeta nueva", sub: "Una pregunta y su respuesta. Entra a la cola de repaso espaciado.",
    campos: [
      { n: "frente", rotulo: "Pregunta", tipo: "area", filas: 2, requerido: true },
      { n: "reverso", rotulo: "Respuesta", tipo: "area", filas: 3, requerido: true },
      { n: "materia", rotulo: "Materia", tipo: "select", opciones: materias(), valor: materia },
    ],
    guardar: "Crear",
    al: async (v) => hecho(await enviar("/tarjetas", v), "Tarjeta creada."),
  });
}

export { cuando };
