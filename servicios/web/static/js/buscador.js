// =============================================================
// Buscar o ir a: un solo cuadro (Ctrl K, o la tecla /) para saltar a una
// seccion, una materia o una accion sin recorrer el menu, y para buscar
// en lo que se dijo en clase o preguntarle al agente.
//
// Lo que se escribe se compara aqui mismo, sin pedir nada a la base. El
// teclado sigue el patron "combobox" de la guia ARIA del W3C: el foco no
// sale del campo y las flechas mueven la opcion marcada.
// =============================================================

import { h, ico, vaciar, insignia, estado, recientes, sinTildes, ir, avisar, haceCuanto } from "./nucleo.js";
import { nuevaTarea, nuevoEvento, nuevaTarjeta, planear } from "./acciones.js";
import { alternarChat, preguntar } from "./chat.js";

const TOPE = 8;
const de = (hash) => () => ir(hash);

// Cada opcion: que dice, su nota, con que otras palabras se encuentra y que hace.
const ACCIONES = [
  ["Repasar tarjetas", "Lo que toca hoy", "estudio", "memoria flashcards", de("#/estudio/repaso")],
  ["Sesión guiada", "Estudiar sin decidir por dónde empezar", "play", "empezar estudiar ahora", de("#/guiada")],
  ["Nueva entrega", "Taller, parcial o tarea con fecha", "mas", "agregar anotar tarea pendiente", () => nuevaTarea()],
  ["Nuevo evento", "En tu calendario", "mas", "agregar cita reunion", () => nuevoEvento()],
  ["Nueva tarjeta", "Una pregunta para tu repaso", "mas", "agregar crear", () => nuevaTarjeta()],
  ["Planear la semana", "Reparte el estudio en tus huecos libres", "rayo", "plan horario", () => planear()],
  ["Cerrar el día", "Qué hiciste y qué aprendiste", "ok", "cierre noche", de("#/cierre")],
  ["Revisar la semana", "Qué funcionó y qué cambiar", "recargar", "revision", de("#/revision")],
  ["Hablar con el agente", "Abre la conversación", "chat", "chat preguntar", () => alternarChat(true)],
].map(([titulo, nota, icono, alias, al]) => ({ grupo: "Acciones", titulo, nota, icono, alias, al }));

const PESTANAS = [["pendientes", "Pendientes"], ["temas", "Temas"], ["prerrequisitos", "Prerrequisitos"],
  ["materiales", "Materiales"], ["evaluaciones", "Evaluaciones", "notas"], ["palacios", "Palacios"]];

function opciones(secciones) {
  const materias = estado.cursos.flatMap((c) => [
    { grupo: "Materias", titulo: c.materia, nota: c.codigo, curso: c, alias: c.profesor, al: de(`#/cursos/${c.codigo}`) },
    { grupo: "Materias", titulo: `${c.materia}: mapa`, nota: c.codigo, curso: c, detalle: true, al: de(`#/mapa/${c.codigo}`) },
    ...PESTANAS.map(([id, texto, alias]) => ({ grupo: "Materias", titulo: `${c.materia}: ${texto.toLowerCase()}`, nota: c.codigo, curso: c, alias, detalle: true,
      al: de(`#/cursos/${c.codigo}/${id}`) }))]);
  return [...secciones.map(([id, titulo, icono, nota]) => ({ grupo: "Ir a", titulo, nota, icono, al: de(`#/${id}`) })), ...materias, ...ACCIONES];
}

// Todas las palabras tienen que aparecer; vale mas si una empieza el titulo.
function puntos(o, palabras) {
  const titulo = sinTildes(o.titulo), todo = `${titulo} ${sinTildes(o.nota)} ${sinTildes(o.alias)}`;
  let n = o.detalle ? -1 : 0;
  for (const p of palabras) {
    if (titulo.startsWith(p)) n += 4;
    else if (titulo.includes(" " + p)) n += 3;
    else if (todo.includes(" " + p)) n += 2;
    else if (p.length > 2 && todo.includes(p)) n += 1;
    else return null;
  }
  return n;
}

function buscarEn(todas, texto) {
  const palabras = sinTildes(texto).split(/\s+/).filter(Boolean);
  if (!palabras.length) {
    const vistos = recientes.leer().slice(0, 4).map((x) => ({ grupo: "Lo último que abriste", titulo: x.titulo,
      nota: `${x.tipo} · ${haceCuanto(x.en)}`, icono: "reloj", al: de(x.ruta) }));
    return [...vistos, ...ACCIONES.slice(0, 5)];
  }
  const halladas = todas.map((o) => [puntos(o, palabras), o]).filter(([n]) => n != null)
    .sort((a, b) => b[0] - a[0]).slice(0, TOPE).map(([, o]) => o);
  // Juntas por grupo, en el orden en que salio el primero de cada uno.
  const grupos = [...new Set(halladas.map((o) => o.grupo))];
  const corto = texto.length > 60 ? texto.slice(0, 60) + "…" : texto;
  return [...grupos.flatMap((g) => halladas.filter((o) => o.grupo === g)),
    { grupo: "Con lo que escribiste", titulo: `Buscar “${corto}” en tus clases y materiales`, icono: "buscar", al: de("#/buscar?q=" + encodeURIComponent(texto)) },
    { grupo: "Con lo que escribiste", titulo: `Preguntarle al agente: “${corto}”`, icono: "chat", al: () => preguntar(texto) }];
}

// secciones: [id, nombre, icono, nota]
export function abrirBuscador(secciones) {
  if (document.querySelector("dialog[open]")) return;
  const todas = opciones(secciones);
  let salen = [], marcada = 0;
  const campo = h("input", { type: "text", role: "combobox", "aria-expanded": "true", "aria-controls": "buscador-lista", "aria-autocomplete": "list",
    "aria-label": "Buscar o ir a", placeholder: "Una materia, una sección o algo que se dijo en clase", autocomplete: "off", spellcheck: "false", maxlength: 200 });
  const lista = h("div", { id: "buscador-lista", role: "listbox", "aria-label": "Resultados" });
  const d = h("dialog", { class: "buscar-todo", "aria-label": "Buscar o ir a" },
    h("div", { class: "buscar-campo" }, ico("buscar"), campo, h("button", { class: "boton chico fantasma", type: "button", onclick: () => d.close() }, "Cerrar")), lista);

  const marcar = (i) => {
    marcada = (i + salen.length) % salen.length;
    for (const [k, el] of lista.querySelectorAll("[role=option]").entries()) {
      el.setAttribute("aria-selected", String(k === marcada));
      if (k === marcada) el.scrollIntoView({ block: "nearest" });
    }
    campo.setAttribute("aria-activedescendant", `op-${marcada}`);
  };
  const elegir = (o) => {
    if (!o) return;
    d.close();
    Promise.resolve(o.al()).catch((e) => avisar(e.message, true));
  };
  const pintar = () => {
    salen = buscarEn(todas, campo.value.trim());
    let grupo = null;
    vaciar(lista, salen.map((o, i) => {
      const cabeza = o.grupo === grupo ? null : h("div", { class: "grupo", role: "presentation" }, grupo = o.grupo);
      return [cabeza, h("div", { class: "opcion-ir", role: "option", id: `op-${i}`, "aria-selected": "false",
        onclick: () => elegir(o), onpointermove: () => { if (marcada !== i) marcar(i); } },
      o.curso ? insignia(o.curso.materia, o.curso.color, "chica") : ico(o.icono),
      h("span", { class: "crece corta" }, o.titulo), o.nota ? h("span", { class: "pequeno suave corta" }, o.nota) : null)];
    }));
    marcar(0);
  };
  campo.addEventListener("input", pintar);
  campo.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      marcar(marcada + (e.key === "ArrowDown" ? 1 : -1));
    } else if (e.key === "Enter" && !e.isComposing) {
      e.preventDefault();
      elegir(salen[marcada]);
    }
  });
  d.addEventListener("click", (e) => { if (e.target === d) d.close(); });      // clic fuera del cuadro
  d.addEventListener("close", () => d.remove());
  pintar();
  document.body.append(d);
  d.showModal();
  campo.focus();
}
