// =============================================================
// Pendientes y evaluaciones de un curso.
//
// Los datos salen de la funcion tareas_del_curso() de la base
// (db/init/09_panel.sql): el arbol de proyectos y partes ya llega
// ordenado (WITH RECURSIVE), con su nivel, cuantas partes tiene cada
// tarea y en que grupo va (vencida, semana, despues, sin_fecha, hecha).
// Crear, marcar y reabrir llaman a crear_tarea, completar_tarea y
// actualizar_tarea. Que un proyecto se cierre con su ultima parte, o
// se reabra cuando una parte vuelve a abrirse, lo hace el trigger
// trg_tareas_completada, no este archivo.
// =============================================================

import { h, ico, api, enviar, boton, vacio, vaciar, cuando, minTexto, avisar, cambio } from "./nucleo.js";
import { nuevaTarea, verTarea, casillaTarea, campoParte } from "./acciones.js";
import { filaEntrega } from "./hoy.js";

const abierta = (t) => t.estado === "pendiente" || t.estado === "en_progreso";
const GRUPOS = [["vencida", "Vencidas"], ["semana", "Esta semana"], ["despues", "Más adelante"], ["sin_fecha", "Sin fecha"]];
const CALIFICABLES = new Set(["parcial", "quiz", "taller", "proyecto", "entrega", "exposicion"]);
const pct = (x) => Number(x || 0).toLocaleString("es-CO", { maximumFractionDigits: 1 });

// Cada cambio en la base repinta la pantalla. Esto sobrevive al
// repintado: que tareas tienen abierto el campo de "nueva parte", en
// cual se estaba escribiendo y si la lista de hechas estaba abierta.
const agregando = new Set();
let enfocar = null;
const hechasAbiertas = new Set();

// Enfoca un campo cuando ya esta en la pagina (el repintado lo inserta
// dentro de una transicion, unos cuadros despues).
function alMontar(el, fn) {
  let n = 0;
  const intentar = () => (el.isConnected ? fn() : ++n < 120 && requestAnimationFrame(intentar));
  requestAnimationFrame(intentar);
}

function chipFecha(t) {
  if (!t.fecha_limite || !abierta(t)) return null;
  const d = Number(t.dias_restantes);
  return h("span", { class: "chip" + (d < 0 ? " alerta" : d < 2 ? " aviso" : "") },
    d < 0 ? "vencida · " + cuando(t.fecha_limite, false) : cuando(t.fecha_limite));
}

const progreso = (t) => h("span", { class: "progreso" },
  h("span", { class: "barra" }, h("i", { style: { width: (100 * t.partes_hechas) / t.partes + "%" } })),
  `${t.partes_hechas} de ${t.partes} partes`);

// Un nodo del arbol: la tarea, y debajo sus partes (que a su vez pueden
// tener partes). Se pinta a si mismo cuando se abre o cierra el campo de
// nueva parte, sin repintar toda la pantalla.
function nodo(t, hijosDe, padre = null) {
  const el = h("div");
  const hijos = hijosDe.get(t.id) || [];
  const raiz = t.nivel === 0;

  const abrirCampo = () => {
    agregando.add(t.id);
    enfocar = t.id;
    pintar();
  };
  const cerrarCampo = () => {
    agregando.delete(t.id);
    pintar();
  };

  function pintar() {
    const meta = [raiz && t.tipo !== "pendiente" ? t.tipo : null,   // "pendiente" es el tipo generico
      t.peso_nota ? `${pct(t.peso_nota)}% de la nota` : null,
      t.esfuerzo_est_min ? minTexto(t.esfuerzo_est_min) : null,
      t.esfuerzo_real_min ? `llevas ${minTexto(t.esfuerzo_real_min)}` : null,
      t.estado === "en_progreso" ? "en curso" : null].filter(Boolean).join(" · ");
    // Una tarea hecha de primer nivel va resumida (su avance); las partes
    // se ven en la tarea abierta, para marcar y desmarcar.
    const verPartes = hijos.length && (abierta(t) || !raiz);
    const conCampo = abierta(t) && agregando.has(t.id);
    let campo = null;
    if (conCampo) {
      campo = campoParte(t, { alAgregar: () => { enfocar = t.id; cambio(); }, alCerrar: cerrarCampo });
      if (enfocar === t.id) {
        enfocar = null;
        alMontar(campo, () => campo.querySelector("input").focus());
      }
    }
    el.className = "nodo" + (t.estado === "hecha" ? " hecha" : "") + (raiz ? "" : " parte");
    vaciar(el,
      h("div", { class: "fila-tarea" },
        casillaTarea(t, { padre }),
        h("div", { class: "crece", style: { cursor: "pointer" }, onclick: () => verTarea(t.id).catch((e) => avisar(e.message, true)) },
          h("div", { class: "titulo" }, t.titulo),
          meta || t.partes ? h("div", { class: "meta fila envuelve" }, meta ? h("span", meta) : null, t.partes ? progreso(t) : null) : null),
        chipFecha(t),
        raiz && abierta(t) && !hijos.length && !conCampo
          ? h("button", { class: "boton chico fantasma", type: "button", title: "Dividir en partes", onclick: abrirCampo }, ico("mas"), "Partes")
          : null),
      verPartes || conCampo ? h("div", { class: "partes" },
        verPartes ? hijos.map((x) => nodo(x, hijosDe, t)) : null,
        campo || (abierta(t) && raiz ? h("button", { class: "boton chico fantasma agregar", type: "button", onclick: abrirCampo },
          ico("mas"), "Agregar parte") : null)) : null);
  }
  pintar();
  return el;
}

const arbol = (raices, hijosDe) => h("div", { class: "tarjeta" }, h("div", { class: "arbol" }, raices.map((t) => nodo(t, hijosDe))));

// Anotar algo rapido: una tarea de tipo "pendiente", sin fecha.
function agregarRapido(c) {
  const entrada = h("input", { class: "campo", maxlength: 200, "aria-label": `Nuevo pendiente de ${c.materia}`,
    placeholder: "Anota algo pendiente de este curso y presiona Enter…" });
  if (enfocar === "rapido") {
    enfocar = null;
    alMontar(entrada, () => entrada.focus());
  }
  return h("form", { class: "agregar-rapido", onsubmit: async (e) => {
    e.preventDefault();
    const titulo = entrada.value.trim();
    if (!titulo) return;
    entrada.disabled = true;
    try {
      const r = await enviar("/tareas", { titulo, materia: c.codigo, tipo: "pendiente", origen: "manual" });
      avisar(r?.duplicado ? r.mensaje : "Anotado. Ábrelo para ponerle fecha o dividirlo en partes.");
      enfocar = "rapido";
      cambio();
    } catch (x) {
      avisar(x.message, true);
      entrada.disabled = false;
    }
  } }, entrada, h("button", { class: "boton", type: "submit" }, ico("mas"), "Anotar"));
}

export async function pestanaPendientes(c) {
  const filas = await api(`/cursos/${c.codigo}/tareas`);
  const hijosDe = new Map();
  for (const t of filas) {
    if (t.nivel === 0) continue;
    if (!hijosDe.has(t.parent_id)) hijosDe.set(t.parent_id, []);
    hijosDe.get(t.parent_id).push(t);
  }
  const raices = filas.filter((t) => t.nivel === 0);
  const abiertas = raices.filter(abierta);
  const hechas = raices.filter((t) => t.estado === "hecha")
    .sort((a, b) => String(b.completada_en).localeCompare(String(a.completada_en)));

  // Cifras del encabezado: todo lo abierto (proyectos y partes).
  const todoAbierto = filas.filter(abierta);
  const vencidas = todoAbierto.filter((t) => t.grupo === "vencida").length;
  const semana = todoAbierto.filter((t) => t.grupo === "semana").length;
  // El tiempo que falta: el de las tareas sin partes abiertas (si un
  // proyecto tiene partes, cuenta el tiempo de las partes, no dos veces).
  const minutos = todoAbierto.filter((t) => t.partes === t.partes_hechas)
    .reduce((s, t) => s + (t.esfuerzo_est_min || 0), 0);

  const resumen = h("div", { class: "fila envuelve", style: { gap: "6px" } },
    h("span", { class: "chip" }, `${todoAbierto.length} por hacer`),
    vencidas ? h("span", { class: "chip alerta" }, `${vencidas} vencida${vencidas === 1 ? "" : "s"}`) : null,
    semana ? h("span", { class: "chip aviso" }, `${semana} esta semana`) : null,
    minutos ? h("span", { class: "chip" }, `≈ ${minTexto(minutos)} de trabajo`) : null);

  const grupos = GRUPOS.map(([g, titulo]) => {
    const xs = abiertas.filter((t) => t.grupo === g);
    return xs.length ? [h("div", { class: "corte-titulo" }, `${titulo} · ${xs.length}`), arbol(xs, hijosDe)] : null;
  }).filter(Boolean).flat();

  const historial = hechas.length ? h("details", { class: "hechas", open: hechasAbiertas.has(c.codigo),
    ontoggle: (e) => (e.target.open ? hechasAbiertas.add(c.codigo) : hechasAbiertas.delete(c.codigo)) },
  h("summary", `Hechas · ${hechas.length}`), arbol(hechas, hijosDe)) : null;

  return [
    h("div", { class: "fila entre envuelve", style: { marginBottom: "10px" } }, resumen,
      boton("Entrega con fecha", () => nuevaTarea({ materia: c.codigo }), "primario", "mas")),
    agregarRapido(c),
    grupos.length ? grupos : h("div", { class: "tarjeta", style: { marginTop: "14px" } },
      vacio(raices.length ? "Nada pendiente en este curso" : "Aún no hay pendientes",
        "Anota lo que tengas que hacer: un taller, leer un capítulo, preparar una exposición. Lo grande divídelo en partes y márcalas a medida que avances: el proyecto se cierra solo con la última.")),
    historial,
  ];
}

// ---------- evaluaciones: lo que cuenta para la nota ----------

export async function pestanaEvaluaciones(c) {
  const filas = (await api(`/cursos/${c.codigo}/tareas`))
    .filter((t) => t.nivel === 0 && (CALIFICABLES.has(t.tipo) || t.peso_nota));
  const abiertas = filas.filter(abierta), hechas = filas.filter((t) => t.estado === "hecha");
  const peso = (xs) => xs.reduce((s, t) => s + Number(t.peso_nota || 0), 0);
  const total = peso(filas), presentado = peso(hechas);
  const fila = (t) => filaEntrega({ ...t, codigo: null, subtareas_abiertas: t.partes - t.partes_hechas });

  const nota = total ? h("div", { class: "tarjeta", style: { marginBottom: "14px" } },
    h("div", { class: "fila entre" }, h("b", "La nota de este curso"), h("span", { class: "pequeno suave" }, `${pct(total)}% registrado`)),
    h("div", { class: "barra-nota", role: "img",
      "aria-label": `Presentado ${pct(presentado)}%, por presentar ${pct(total - presentado)}%, sin registrar ${pct(Math.max(0, 100 - total))}%` },
    h("i", { class: "presentado", style: { width: Math.min(presentado, 100) + "%" } }),
    h("i", { class: "por-presentar", style: { width: Math.max(0, Math.min(total, 100) - presentado) + "%" } })),
    h("div", { class: "fila envuelve pequeno suave", style: { gap: "16px" } },
      h("span", h("i", { class: "muestra presentado" }), `Presentado · ${pct(presentado)}%`),
      h("span", h("i", { class: "muestra por-presentar" }), `Por presentar · ${pct(total - presentado)}%`),
      total < 100 ? h("span", h("i", { class: "muestra" }), `Sin registrar · ${pct(100 - total)}%`) : null)) : null;

  return [
    h("div", { class: "fila entre envuelve", style: { marginBottom: "8px" } },
      h("span", { class: "suave" }, `${abiertas.length} por presentar · ${hechas.length} presentadas`),
      boton("Evaluación", () => nuevaTarea({ materia: c.codigo }), "primario", "mas")),
    nota,
    filas.length ? h("div", { class: "tarjeta" }, h("div", { class: "lista" }, [...abiertas, ...hechas].map(fila)))
      : vacio("Sin evaluaciones", "Parciales, quices, talleres y entregas de esta materia, con su peso en la nota. Lo demás que tengas que hacer va en Pendientes."),
  ];
}
