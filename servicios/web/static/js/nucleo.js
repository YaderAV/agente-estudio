// =============================================================
// Nucleo del panel: crear elementos, hablar con la API, fechas en
// hora de Bogota, dialogos y avisos. Sin librerias ni compilacion.
//
// Regla de seguridad: el texto que viene de la base (titulos, lo que
// dijo un profesor, nombres de archivo) entra SIEMPRE como texto,
// nunca como HTML. Por eso no hay un solo innerHTML en el panel.
// =============================================================

// ---------- elementos ----------

// El color de una materia se guarda tal cual en la base y se pinta mezclado con
// gris: cuanto, lo dice --viveza (estilos.css en el panel, juego.css en el aula).
const apagado = (v) => (String(v).startsWith("#") ? `color-mix(in srgb, ${v} var(--viveza, 100%), #7c8088)` : v);

export function h(etiqueta, attrs, ...hijos) {
  const el = document.createElement(etiqueta);
  if (attrs != null && (typeof attrs !== "object" || attrs instanceof Node || Array.isArray(attrs))) {
    hijos.unshift(attrs);
    attrs = null;
  }
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k === "class") el.className = v;
    else if (k === "color") el.style.setProperty("--c", apagado(v));
    else if (k === "style") {
      for (const [p, x] of Object.entries(v)) {
        if (p.startsWith("--")) el.style.setProperty(p, x);
        else el.style[p] = x;
      }
    } else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (k === "value" || k === "checked" || k === "disabled" || k === "selected") el[k] = v;
    else el.setAttribute(k, v === true ? "" : v);
  }
  agregar(el, hijos);
  return el;
}

function agregar(el, hijos) {
  for (const x of hijos) {
    if (x == null || x === false || x === "") continue;
    if (Array.isArray(x)) agregar(el, x);
    else el.append(x instanceof Node ? x : String(x));
  }
}

export function vaciar(el, ...hijos) {
  el.replaceChildren();
  agregar(el, hijos);
  return el;
}

const TRAZOS = {
  hoy: "M3 11l9-8 9 8M5 10v10h5v-6h4v6h5V10",
  calendario: "M4 6h16v15H4zM4 10h16M8 3v4M16 3v4",
  cursos: "M4 5a2 2 0 012-2h13v16H6a2 2 0 00-2 2zM4 19V5M9 8h6",
  estudio: "M12 3l9 5-9 5-9-5 9-5zM3 13l9 5 9-5M3 17l9 5 9-5",
  bandeja: "M4 13l3-8h10l3 8v6H4zM4 13h5l1 3h4l1-3h5",
  sistema: "M4 7h9M17 7h3M4 17h3M11 17h9M15 5v4M9 15v4",
  chat: "M4 5h16v11H10l-6 4z",
  mapa: "M9 4L3 6v14l6-2 6 2 6-2V4l-6 2zM9 4v14M15 6v14",
  corona: "M5 18h14M5.5 14.5L4 7.5l4.5 3L12 5l3.5 5.5 4.5-3-1.5 7z",
  bandera: "M6 21V4M6 5h12l-3 4 3 4H6",
  buscar: "M11 4a7 7 0 100 14 7 7 0 000-14zM20 20l-4-4",
  papel: "M6 3h8l4 4v14H6zM14 3v4h4M9 12h6M9 16h4",
  mas: "M12 5v14M5 12h14",
  menu: "M4 7h16M4 12h16M4 17h16",
  ok: "M5 12l5 5 9-10",
  x: "M6 6l12 12M18 6L6 18",
  izq: "M15 5l-7 7 7 7",
  der: "M9 5l7 7-7 7",
  play: "M7 5l12 7-12 7z",
  alto: "M7 6h10v12H7z",
  salir: "M10 4H5v16h5M14 8l4 4-4 4M18 12H9",
  editar: "M4 20l4-1 11-11-3-3L5 16zM14 6l3 3",
  borrar: "M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13",
  palacio: "M3 9l9-6 9 6M5 9v9M10 9v9M14 9v9M19 9v9M3 21h18",
  reloj: "M12 4a8 8 0 100 16 8 8 0 000-16zM12 8v4l3 2",
  enviar: "M4 12l16-8-6 16-3-7z",
  rayo: "M13 3L5 13h6l-1 8 8-10h-6z",
  microfono: "M12 3a3 3 0 00-3 3v5a3 3 0 006 0V6a3 3 0 00-3-3zM5.5 11a6.5 6.5 0 0013 0M12 17.5V21M9 21h6",
  recargar: "M20 11a8 8 0 10-2.3 5.7M20 4v7h-7",
  ojo: "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 9a3 3 0 100 6 3 3 0 000-6z",
  imprimir: "M7 9V4h10v5M7 17H4V9h16v8h-3M7 14h10v6H7z",
  descargar: "M12 4v11M7 11l5 5 5-5M5 20h14",
  subir: "M12 16V5M7 9l5-5 5 5M5 20h14",
  enlace: "M10 14a4 4 0 005.7 0l3-3a4 4 0 00-5.7-5.7l-1 1M14 10a4 4 0 00-5.7 0l-3 3a4 4 0 005.7 5.7l1-1",
  semestre: "M4 5h16v15H4zM4 10h16M9 10v10M8 3v4M16 3v4",
  voz: "M12 3a3 3 0 00-3 3v6a3 3 0 006 0V6a3 3 0 00-3-3zM5 11a7 7 0 0014 0M12 18v3M9 21h6",
};

export function ico(nombre) {
  const NS = "http://www.w3.org/2000/svg";
  const s = document.createElementNS(NS, "svg");
  s.setAttribute("class", "ico");
  s.setAttribute("viewBox", "0 0 24 24");
  s.setAttribute("aria-hidden", "true");
  const p = document.createElementNS(NS, "path");
  p.setAttribute("d", TRAZOS[nombre] || TRAZOS.mas);
  s.append(p);
  return s;
}

export const boton = (texto, alClic, clase = "", icono = null) =>
  h("button", { class: "boton " + clase, type: "button", onclick: alClic }, icono && ico(icono), texto);

// Un boton que hace algo en la base: se apaga mientras trabaja y
// muestra el error si falla, para no repetir esto en cada pantalla.
export function botonAccion(texto, accion, clase = "", icono = null) {
  const b = boton(texto, async () => {
    b.disabled = true;
    try {
      await accion();
    } catch (e) {
      avisar(e.message, true);
    } finally {
      b.disabled = false;
    }
  }, clase, icono);
  return b;
}

export const chipMateria = (codigo, color) =>
  codigo ? h("span", { class: "chip materia", color }, codigo) : null;

export const vacio = (titulo, texto, ...extra) =>
  h("div", { class: "vacio" }, h("b", titulo), texto, extra.length ? h("div", { style: { marginTop: "12px" } }, extra) : null);

// Un hueco que no merece una tarjeta entera: una linea, y si hay algo
// que hacer al respecto, el enlace o boton al lado.
export const nada = (texto, accion = null) => h("div", { class: "nada" }, h("span", texto), accion);

export const cargando = (texto = "Cargando…") => h("div", { class: "cargando" }, texto);

// Mientras llega una pantalla completa: bloques con la forma de lo que viene.
export const esqueleto = () => h("div", { class: "esqueleto", role: "status", "aria-label": "Cargando" },
  h("i", { class: "titular" }), h("i", { class: "grande" }), h("div", { class: "dos-col" }, h("i"), h("i")));

// Solo lo que hay: una fila de ceros no dice nada. Sin nada que contar, null.
export function cifras(pares) {
  const hay = pares.filter(([n]) => n);
  return hay.length ? h("div", { class: "cifras" }, hay.map(([n, una, varias]) => h("span", h("b", n), ` ${n === 1 ? una : varias}`))) : null;
}

// La materia de un vistazo: sus iniciales sobre su color ("Bases de Datos" -> BD).
const SIN_INICIAL = /^(a|al|de|del|e|el|en|la|las|los|para|por|y|i{1,3}|iv|v)$/i;
export function insignia(nombre, color, clase = "") {
  const palabras = String(nombre || "").split(/\s+/).filter((p) => p && !SIN_INICIAL.test(p));
  const letras = palabras.length > 1 ? palabras[0][0] + palabras[1][0] : (palabras[0] || "?").slice(0, 2);
  return h("span", { class: "insignia " + clase, color, "data-color": color, "aria-hidden": "true" }, letras.toUpperCase());
}

export function seccion(titulo, acciones, ...contenido) {
  return h("section", { class: "seccion" },
    h("div", { class: "encabezado" }, h("h2", titulo), acciones && h("div", { class: "acciones" }, acciones)),
    contenido);
}

// ---------- pedidos ----------

function detalle(d) {
  if (!d) return "";
  if (typeof d.detail === "string") return d.detail;
  if (Array.isArray(d.detail)) return d.detail.map((x) => x.msg || "").filter(Boolean).join(". ");
  return d.error || "";
}

async function pedir(base, ruta, { metodo = "GET", cuerpo, params, tolerar = false } = {}) {
  let url = base + ruta;
  if (params) {
    const q = new URLSearchParams();
    for (const [k, v] of Object.entries(params)) if (v != null && v !== "") q.set(k, v);
    const s = q.toString();
    if (s) url += (url.includes("?") ? "&" : "?") + s;
  }
  let r;
  try {
    r = await fetch(url, {
      method: metodo,
      credentials: "same-origin",
      headers: { "X-Panel": "1", ...(cuerpo !== undefined ? { "Content-Type": "application/json" } : {}) },
      body: cuerpo !== undefined ? JSON.stringify(cuerpo) : undefined,
    });
  } catch {
    throw new Error("Sin conexión con el panel. Revisa que el PC esté encendido.");
  }
  if (r.status === 401) {
    location.href = "/login" + (location.pathname === "/aula" ? "?a=aula" : "");
    throw new Error("La sesión venció.");
  }
  const d = (r.headers.get("content-type") || "").includes("json") ? await r.json().catch(() => null) : null;
  if (!r.ok) throw new Error(detalle(d) || `No se pudo (error ${r.status}).`);
  // La base contesta los errores de negocio en prosa: {ok: false, error}.
  if (!tolerar && d && !Array.isArray(d) && d.ok === false) throw new Error(d.error || "No se pudo.");
  return d;
}

// Sube un archivo tal cual (el cuerpo del pedido ES el archivo, sin
// multipart). Los datos que lo acompanan van en la URL.
export async function subirArchivo(ruta, archivo, params = {}) {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v != null && v !== "") q.set(k, v);
  let r;
  try {
    r = await fetch(`/api${ruta}?${q}`, {
      method: "POST", credentials: "same-origin", body: archivo,
      headers: { "X-Panel": "1", "Content-Type": archivo.type || "application/octet-stream" },
    });
  } catch {
    throw new Error("Se cortó la subida. Revisa que el PC esté encendido.");
  }
  if (r.status === 401) {
    location.href = "/login" + (location.pathname === "/aula" ? "?a=aula" : "");
    throw new Error("La sesión venció.");
  }
  const d = await r.json().catch(() => null);
  if (!r.ok) throw new Error(detalle(d) || `No se pudo subir (error ${r.status}).`);
  if (d && d.ok === false) throw new Error(d.error || "No se pudo subir.");
  return d;
}

export const api = (ruta, op) => pedir("/api", ruta, op);
export const agente = (ruta, op) => pedir("/agente", ruta, op);
export const propio = (ruta, op) => pedir("", ruta, op);
export const enviar = (ruta, cuerpo = {}, metodo = "POST") => api(ruta, { metodo, cuerpo });

export const archivoDe = (materialId, descargar = false) =>
  `/api/materiales/${materialId}/archivo${descargar ? "?descargar=true" : ""}`;

// Avisa a la pantalla abierta que algo cambio en la base (lo hizo un
// boton o el agente desde el chat) para que se vuelva a pintar.
export const cambio = () => window.dispatchEvent(new Event("panel:cambio"));
// Vuelve a cargar la pantalla actual desde cero (aunque sea "fija").
export const recargarVista = () => window.dispatchEvent(new Event("panel:recargar"));
// Cambiaron las materias o el semestre: se relee la lista de cursos
// (el menu lateral la muestra) y se avisa como cualquier otro cambio.
export async function cursosCambiaron() {
  await cargarCursos().catch(() => {});
  window.dispatchEvent(new Event("panel:cursos"));
  cambio();
}

// ---------- fechas (siempre hora de Bogota, UTC-5, sin horario de verano) ----------

const DESFASE = -5 * 3600e3;
export const DIAS = ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"];
export const DIAS3 = ["dom", "lun", "mar", "mié", "jue", "vie", "sáb"];
export const MESES = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
  "septiembre", "octubre", "noviembre", "diciembre"];
const MESES3 = MESES.map((m) => m.slice(0, 3));
export const p2 = (n) => String(n).padStart(2, "0");

const soloFecha = (x) => typeof x === "string" && x.length === 10;
// Un instante corrido 5 horas: sus campos UTC son la hora de Bogota.
const local = (x) => new Date((x instanceof Date ? x : new Date(x)).getTime() + DESFASE);
// Una fecha de calendario (sin hora), anclada al mediodia para no saltar de dia.
const deDia = (iso) => {
  const [a, m, d] = iso.slice(0, 10).split("-").map(Number);
  return new Date(Date.UTC(a, m - 1, d, 12));
};

export function fechaISO(x = new Date()) {
  if (soloFecha(x)) return x;
  const l = local(x);
  return `${l.getUTCFullYear()}-${p2(l.getUTCMonth() + 1)}-${p2(l.getUTCDate())}`;
}
export const hoy = () => fechaISO();
export function hora(x = new Date()) {
  const l = local(x);
  return `${p2(l.getUTCHours())}:${p2(l.getUTCMinutes())}`;
}
export function minutosDelDia(x = new Date()) {
  const l = local(x);
  return l.getUTCHours() * 60 + l.getUTCMinutes();
}
export function sumarDias(iso, n) {
  const d = deDia(iso);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}
export const diaSemana = (iso) => deDia(iso).getUTCDay();
export const lunesDe = (iso) => sumarDias(iso, -((diaSemana(iso) + 6) % 7));
export const diasEntre = (a, b) => Math.round((deDia(b) - deDia(a)) / 864e5);
export const numeroDia = (iso) => Number(iso.slice(8, 10));
export const mesDe = (iso) => MESES[Number(iso.slice(5, 7)) - 1];

export function diaLargo(x) {
  const iso = fechaISO(x);
  return `${DIAS[diaSemana(iso)]} ${numeroDia(iso)} de ${mesDe(iso)}`;
}
export function diaCorto(x) {
  const iso = fechaISO(x);
  return `${DIAS3[diaSemana(iso)]} ${numeroDia(iso)} ${MESES3[Number(iso.slice(5, 7)) - 1]}`;
}
export const fechaHora = (x) => `${diaCorto(x)} · ${hora(x)}`;

// "hoy 14:00", "mañana", "en 3 días", "hace 2 días", "vie 27 nov"
export function cuando(x, conHora = true) {
  if (!x) return "sin fecha";
  const d = diasEntre(hoy(), fechaISO(x));
  const hh = conHora && !soloFecha(x) ? " " + hora(x) : "";
  if (d === 0) return "hoy" + hh;
  if (d === 1) return "mañana" + hh;
  if (d === -1) return "ayer";
  if (d < 0) return `hace ${-d} días`;
  if (d < 7) return `${DIAS[diaSemana(fechaISO(x))]}${hh}`;
  return diaCorto(x);
}

export function haceCuanto(x) {
  const s = (Date.now() - new Date(x).getTime()) / 1000;
  if (s < 90) return "hace un momento";
  if (s < 3600) return `hace ${Math.round(s / 60)} min`;
  if (s < 86400) return `hace ${Math.round(s / 3600)} h`;
  return `hace ${Math.round(s / 86400)} d`;
}

export function minTexto(min) {
  min = Math.round(min || 0);
  if (min < 60) return `${min} min`;
  return `${Math.floor(min / 60)} h` + (min % 60 ? ` ${p2(min % 60)}` : "");
}
export const duracion = (seg) => minTexto((seg || 0) / 60);
export function reloj(seg) {
  seg = Math.max(0, Math.floor(seg || 0));
  const hh = Math.floor(seg / 3600), mm = Math.floor((seg % 3600) / 60), ss = seg % 60;
  return hh ? `${hh}:${p2(mm)}:${p2(ss)}` : `${mm}:${p2(ss)}`;
}
export function tamano(bytes) {
  if (bytes == null) return "";
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1048576) return `${Math.round(bytes / 1024)} KB`;
  if (bytes < 1073741824) return `${(bytes / 1048576).toFixed(1).replace(".", ",")} MB`;
  return `${(bytes / 1073741824).toFixed(2).replace(".", ",")} GB`;
}
export const miles = (n) => Number(n || 0).toLocaleString("es-CO");
export const porciento = (x) => (x == null ? "—" : Math.round(x * 100) + "%");

// ---------- avisos y dialogos ----------

// fijo: se queda hasta que quien lo pidio lo quite.
export function avisar(texto, mal = false, fijo = false) {
  const a = h("div", { class: "aviso" + (mal ? " mal" : ""), role: mal ? "alert" : "status" }, texto);
  document.getElementById("avisos").append(a);
  if (!fijo) setTimeout(() => a.remove(), mal ? 7000 : 3800);
  return a;
}

// acciones: [{texto, clase, valor}] cierra devolviendo valor; con "al"
// (async) se queda abierto si lanza un error o devuelve false.
export function dialogo({ titulo, sub, cuerpo, acciones = [{ texto: "Cerrar" }] }) {
  return new Promise((resolver) => {
    const d = h("dialog");
    let resultado = null;
    const cerrar = (v) => {
      resultado = v;
      d.close();
    };
    const pie = h("div", { class: "pie" }, acciones.filter(Boolean).map((a) => {
      const b = boton(a.texto, async () => {
        if (!a.al) return cerrar(a.valor ?? null);
        b.disabled = true;
        try {
          const v = await a.al();
          if (v !== false) cerrar(v ?? true);
        } catch (e) {
          avisar(e.message, true);
        } finally {
          b.disabled = false;
        }
      }, a.clase || "");
      return b;
    }));
    d.append(h("div", { class: "cuerpo" }, titulo && h("h2", titulo), sub && h("p", { class: "suave" }, sub),
      typeof cuerpo === "function" ? cuerpo(cerrar) : cuerpo), pie);
    d.addEventListener("close", () => {
      d.remove();
      resolver(resultado);
    });
    d.addEventListener("click", (e) => {
      if (e.target === d) d.close();          // clic fuera del cuadro
    });
    document.body.append(d);
    d.showModal();
  });
}

export const confirmar = (titulo, sub, si = "Sí", peligro = false) =>
  dialogo({ titulo, sub, acciones: [{ texto: "Cancelar" },
    { texto: si, clase: peligro ? "peligro" : "primario", valor: true }] });

// Formulario generico. campos: {n, rotulo, tipo, valor, opciones, requerido,
// ayuda, filas, min, max, paso, acepta}; un arreglo de dos campos va en una fila.
// tipos: texto, area, fecha, hora, numero, select, casilla, color, archivo.
// Un campo "archivo" devuelve el File elegido (o null).
export function formulario({ titulo, sub, campos, guardar = "Guardar", al, extra = [], alCambiar }) {
  const entradas = {};
  function campo(c) {
    if (Array.isArray(c)) return h("div", { class: "dos" }, c.map(campo));
    if (c.nodo) return c.nodo;              // un bloque informativo entre los campos
    let e;
    if (c.tipo === "area") e = h("textarea", { class: "campo", rows: c.filas || 3 });
    else if (c.tipo === "select") {
      e = h("select", { class: "campo" }, c.opciones.map((o) => {
        const [v, t] = Array.isArray(o) ? o : [o, o];
        return h("option", { value: v ?? "" }, t);
      }));
    } else if (c.tipo === "casilla") {
      e = h("input", { type: "checkbox", checked: !!c.valor });
      entradas[c.n] = e;
      return h("label", { class: "fila", style: { margin: "12px 0 4px", cursor: "pointer" } }, e, c.rotulo);
    } else if (c.tipo === "archivo") {
      e = h("input", { class: "campo", type: "file", accept: c.acepta });
      if (c.alElegir) e.addEventListener("change", () => c.alElegir(e.files[0] || null, entradas));
    } else {
      e = h("input", { class: "campo", type: { fecha: "date", hora: "time", numero: "number", color: "color" }[c.tipo] || "text" });
      for (const k of ["min", "max", "paso"]) if (c[k] != null) e.setAttribute(k === "paso" ? "step" : k, c[k]);
      if (c.tipo === "color") e.style.padding = "4px";
    }
    if (c.valor != null && c.tipo !== "archivo") e.value = c.valor;
    if (c.requerido) e.required = true;
    if (c.marcador) e.placeholder = c.marcador;
    entradas[c.n] = e;
    return h("div", h("label", { class: "rotulo" }, c.rotulo), e, c.ayuda && h("div", { class: "pequeno tenue" }, c.ayuda));
  }
  const form = h("form", { onsubmit: (e) => e.preventDefault() }, campos.filter(Boolean).map(campo));
  const valores = () => {
    const v = {};
    for (const [n, e] of Object.entries(entradas)) {
      if (e.type === "checkbox") v[n] = e.checked;
      else if (e.type === "file") v[n] = e.files[0] || null;
      else if (e.type === "number") v[n] = e.value === "" ? null : Number(e.value);
      else v[n] = e.value.trim() === "" ? null : e.value.trim();
    }
    return v;
  };
  if (alCambiar) {
    form.addEventListener("change", () => alCambiar(valores(), entradas));
    alCambiar(valores(), entradas);
  }
  const p = dialogo({ titulo, sub, cuerpo: form, acciones: [...extra, { texto: "Cancelar" }, {
    texto: guardar, clase: "primario",
    al: async () => {
      if (!form.reportValidity()) return false;
      const v = valores();
      return al ? ((await al(v)) ?? v) : v;
    },
  }] });
  setTimeout(() => form.querySelector("input:not([type=checkbox]), textarea, select")?.focus(), 30);
  return p;
}

// ---------- texto con formato (lo que escribe el agente) ----------

const EN_LINEA = /(\*\*[^*\n]+\*\*|`[^`\n]+`|\*[^*\s][^*\n]*\*|\[[^\]\n]+\]\((?:https?:\/\/[^\s)]+|#\/[^\s)]*)\))/g;

function enLinea(texto) {
  const out = [];
  let i = 0;
  for (const m of texto.matchAll(EN_LINEA)) {
    if (m.index > i) out.push(texto.slice(i, m.index));
    const t = m[0];
    if (t.startsWith("**")) out.push(h("strong", t.slice(2, -2)));
    else if (t.startsWith("`")) out.push(h("code", t.slice(1, -1)));
    else if (t.startsWith("[")) {
      const [, rotulo, url] = t.match(/^\[([^\]]+)\]\((.+)\)$/);
      out.push(h("a", { href: url, ...(url.startsWith("#") ? {} : { target: "_blank", rel: "noopener noreferrer" }) }, rotulo));
    } else out.push(h("em", t.slice(1, -1)));
    i = m.index + t.length;
  }
  if (i < texto.length) out.push(texto.slice(i));
  return out;
}

// Markdown sencillo -> nodos. Lo que no reconoce queda como texto.
export function md(texto) {
  const frag = document.createDocumentFragment();
  let lista = null, parrafo = null, codigo = null;
  const cerrar = () => {
    lista = null;
    parrafo = null;
  };
  for (const linea of String(texto || "").split("\n")) {
    if (linea.trim().startsWith("```")) {
      if (codigo) codigo = null;
      else {
        cerrar();
        codigo = h("pre");
        frag.append(codigo);
      }
      continue;
    }
    if (codigo) {
      codigo.append(linea + "\n");
      continue;
    }
    const l = linea.trim();
    let m;
    if (!l) cerrar();
    else if ((m = l.match(/^#{1,4}\s+(.*)$/))) {
      cerrar();
      frag.append(h("h4", enLinea(m[1])));
    } else if ((m = l.match(/^(?:[-*•]|(\d+)[.)])\s+(.*)$/))) {
      const tipo = m[1] ? "ol" : "ul";
      if (!lista || lista.localName !== tipo) {
        parrafo = null;
        lista = h(tipo);
        frag.append(lista);
      }
      lista.append(h("li", enLinea(m[2])));
    } else {
      lista = null;
      if (!parrafo) {
        parrafo = h("p");
        frag.append(parrafo);
      } else parrafo.append(h("br"));
      parrafo.append(...enLinea(l));
    }
  }
  return frag;
}

// Resalta las apariciones de una busqueda dentro de un texto.
export function resaltar(texto, consulta) {
  const palabras = (consulta || "").trim().split(/\s+/).filter((p) => p.length > 2)
    .map((p) => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  if (!palabras.length) return [texto];
  const out = [];
  let i = 0;
  for (const m of texto.matchAll(new RegExp(palabras.join("|"), "gi"))) {
    if (m.index > i) out.push(texto.slice(i, m.index));
    out.push(h("mark", m[0]));
    i = m.index + m[0].length;
  }
  if (i < texto.length) out.push(texto.slice(i));
  return out;
}

// Para comparar lo que se escribe a mano: sin tildes ni mayusculas.
export const sinTildes = (s) => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();

// ---------- rutas ----------

export function rutaActual() {
  const [camino, consulta = ""] = location.hash.replace(/^#\/?/, "").split("?");
  return { partes: camino.split("/").filter(Boolean).map(decodeURIComponent), q: new URLSearchParams(consulta) };
}
export const ir = (hash) => {
  if (location.hash === hash) cambio();
  else location.hash = hash;
};

// ---------- lo que comparten las pantallas ----------

export const estado = { cursos: [], porCodigo: {} };

export async function cargarCursos() {
  estado.cursos = await api("/cursos");
  estado.porCodigo = Object.fromEntries(estado.cursos.map((c) => [c.codigo, c]));
  return estado.cursos;
}
export const colorDe = (codigo) => estado.porCodigo[codigo]?.color;

// El tablero (funcion tablero() de la base) lo piden a la vez la
// pantalla Hoy y los contadores del menu: se comparte por unos segundos.
let _tablero = null, _tableroEn = 0;
export function tablero() {
  if (!_tablero || Date.now() - _tableroEn > 4000) {
    _tableroEn = Date.now();
    _tablero = api("/tablero");
    _tablero.catch(() => { _tablero = null; });
  }
  return _tablero;
}
window.addEventListener("panel:cambio", () => { _tablero = null; });

export const guardado = {
  leer(k, omision = null) {
    try {
      const v = localStorage.getItem("panel." + k);
      return v == null ? omision : JSON.parse(v);
    } catch {
      return omision;
    }
  },
  poner(k, v) {
    try {
      localStorage.setItem("panel." + k, JSON.stringify(v));
    } catch { /* modo privado: no pasa nada */ }
  },
};

// Lo ultimo que se abrio en este navegador (clases, palacios y materias),
// para volver sin buscarlo: lo usan Hoy y el buscador. Se borra al salir.
const RECIENTES = 8;
export const recientes = {
  leer: () => {
    const l = guardado.leer("recientes", []);
    return Array.isArray(l) ? l : [];
  },
  anotar: (ruta, titulo, tipo, color = null) => guardado.poner("recientes",
    [{ ruta, titulo, tipo, color, en: Date.now() }, ...recientes.leer().filter((x) => x.ruta !== ruta)].slice(0, RECIENTES)),
  quitar: (ruta) => guardado.poner("recientes", recientes.leer().filter((x) => x.ruta !== ruta)),
  borrar: () => guardado.poner("recientes", []),
};
