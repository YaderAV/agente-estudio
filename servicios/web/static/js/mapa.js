// =============================================================
// Mapa: cada materia es un mundo, cada unidad un nivel y cada tema un
// paso del camino. Un tema se gana con pruebas (recordarlo, explicarlo,
// aplicarlo) y queda dominado al acertarlo otra vez una semana despues.
//
// Los errores de un clic los muestra app.js (unhandledrejection). Aqui no
// se decide nada: el estado sale de tus respuestas (funciones
// mundos, mapa_de y tema_en_mapa, db/init/24_niveles.sql).
//
// Este es el mapa plano. El mundo 3D (juego/mundo.js) usa los mismos
// datos y las mismas fichas: por eso varias funciones se exportan.
// =============================================================

import {
  h, ico, api, enviar, agente, boton, botonAccion, vacio, seccion, dialogo, formulario, avisar, cambio, vaciar,
  diaCorto, hoy, fechaISO, sumarDias, guardado,
} from "./nucleo.js";
import { generarQuiz, explicame, abrirQuiz, estudiarAhora, hecho } from "./acciones.js";
import { s } from "./grafo.js";

const PRUEBAS = [["recuerda", "Lo recuerdo"], ["explica", "Lo explico"], ["aplica", "Lo aplico"]];
export const son = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;
export const ganadas = (t) => PRUEBAS.filter(([k]) => t[k]).length;
const quieto = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

export const ver = (lienzo, r) => (r.partes[1] ? mundo(lienzo, r) : mundos(lienzo));

// ---------- la portada: un mundo por materia ----------

async function mundos(lienzo) {
  const todos = await api("/mapa");
  const ahora = todos.filter((m) => m.activo), antes = todos.filter((m) => !m.activo);
  vaciar(lienzo,
    h("div", { class: "cabecera" },
      h("div", h("h1", "Mapa"), h("div", { class: "sub" }, "Cada materia es un mundo. Sus temas se ganan con pruebas, no con clics.")),
      h("div", { class: "acciones" }, boton("¿Cómo se gana un tema?", reglas, "", "corona"))),
    ahora.length ? h("div", { class: "rejilla mundos" }, ahora.map(tarjetaMundo))
      : vacio("Aún no hay materias", "Carga tu semestre y cada materia tendrá su mapa.", h("a", { class: "boton primario", href: "#/semestre" }, "Cargar el semestre")),
    antes.length ? seccion("Semestres anteriores", null, h("div", { class: "rejilla mundos" }, antes.map(tarjetaMundo))) : null);
}

function tarjetaMundo(m) {
  const superados = m.tramos.filter((t) => t.superado).length;
  return h("a", { class: "tarjeta mundo clic", color: m.color, href: `#/mapa/${m.codigo}` },
    caminito(m.tramos),
    h("div", { class: "nombre" }, m.materia),
    h("div", { class: "pequeno suave" },
      !m.temas ? (m.tramos.length ? `${son(m.tramos.length, "nivel", "niveles")} por descubrir` : "Se dibuja con la primera clase que cargues")
        : [`${m.coronas} de ${son(m.temas, "tema dominado", "temas dominados")}`, son(m.tramos.length, "nivel", "niveles"),
          superados && son(superados, "superado", "superados")].filter(Boolean).join(" · ")),
    m.creias || m.grietas || m.por_ganar ? h("div", { class: "fila envuelve", style: { gap: "5px" } },
      m.creias ? h("span", { class: "chip aviso" }, `${m.creias} que creías saber`) : null,
      m.grietas ? h("span", { class: "chip alerta" }, son(m.grietas, "corona agrietada", "coronas agrietadas")) : null,
      m.por_ganar ? h("span", { class: "chip acento" }, son(m.por_ganar, "corona por ganar", "coronas por ganar")) : null) : null);
}

// Los niveles en miniatura: el tamano es cuantos temas trae y lo lleno, cuantas pruebas llevas.
function caminito(tramos) {
  const n = tramos.length || 4, paso = 264 / Math.max(1, n - 1);
  const en = (i) => [n === 1 ? 150 : 18 + paso * i, 44 + 19 * Math.sin(i * 1.9 + 0.6)];
  const puntos = Array.from({ length: n }, (_, i) => en(i));
  const trazo = puntos.slice(1).map(([x, y], i) => {
    const [x0, y0] = puntos[i], medio = (x0 + x) / 2;
    return `C${medio} ${y0} ${medio} ${y} ${x} ${y}`;
  }).join("");
  return s("svg", { class: "caminito", viewBox: "0 0 300 88", "aria-hidden": "true" },
    s("path", { d: `M${puntos[0].join(" ")}${trazo}` }),
    tramos.map((t, i) => {
      const [x, y] = puntos[i], r = t.temas ? Math.min(13, 6 + t.temas * 0.55) : 5, vuelta = Math.PI * r;
      return s("g", { class: t.superado ? "superado" : t.temas ? "" : "vacio" },
        s("circle", { cx: x, cy: y, r }),
        // Un circulo de radio r/2 con el trazo de ancho r pinta la porcion ganada.
        t.pruebas ? s("circle", { class: "lleno", cx: x, cy: y, r: r / 2, style: `stroke-width: ${r}`, transform: `rotate(-90 ${x} ${y})`,
          "stroke-dasharray": `${vuelta * t.pruebas / (3 * t.temas)} ${vuelta}` }) : null,
        t.superado ? s("path", { class: "marca", d: `M${x - 4} ${y}l3 3 5-6` }) : null);
    }));
}

export function reglas() {
  const fila = (t, titulo, texto) => h("div", { class: "item" }, h("div", { class: "disco chico" }, anillo(t), centro(t, "")),
    h("div", { class: "crece" }, h("div", { class: "titulo" }, titulo), h("div", { class: "meta" }, texto)));
  return dialogo({
    titulo: "Cómo se gana un tema",
    cuerpo: h("div",
      h("div", { class: "lista", color: "var(--acento)" },
        fila({ recuerda: true }, "Lo recuerdo", "Aciertas una pregunta sin adivinar."),
        fila({ recuerda: true, explica: true }, "Lo explico", "Lo cuentas con tus palabras y no se queda por fuera ninguna idea de la clase."),
        fila({ recuerda: true, explica: true, aplica: true }, "Lo aplico", "Resuelves un problema, o no caes en una pregunta con trampa."),
        fila({ recuerda: true, explica: true, aplica: true, corona: "si" }, "Dominado", "Lo vuelves a acertar una semana después o más."),
        fila({ recuerda: true, explica: true, aplica: true, corona: "grieta" }, "Se agrietó", "Lo fallaste, o pasó demasiado tiempo. Un acierto lo repara.")),
      h("p", { class: "suave", style: { marginTop: "12px" } },
        "Cuando dominas todos los temas de un nivel se abre su reto final: casos nuevos que los mezclan. Con 80 % lo superas."),
      h("p", { class: "suave" }, "Nada está bloqueado. El camino sale de tus clases y de qué tema necesita a cuál, pero puedes entrar por donde quieras.")),
  });
}

// ---------- un tema: anillo con un arco por prueba ----------

const R = 30, VUELTA = 2 * Math.PI * R, ARCO = VUELTA * 0.3;

// gano: las pruebas que no tenia la ultima vez que abrio el mapa (se dibujan en vivo).
function anillo(t, gano = 0) {
  return s("svg", { class: "anillo", viewBox: "0 0 72 72", "aria-hidden": "true" }, PRUEBAS.map(([k], i) =>
    s("circle", { class: "arco" + (t[k] ? " ya" : i === 0 && t.por ? " quiza" : "") + (gano & (1 << i) ? " gano" : ""),
      cx: 36, cy: 36, r: R, "stroke-dasharray": `${ARCO} ${VUELTA}`, transform: `rotate(${-84 + 120 * i} 36 36)` })));
}

const centro = (t, texto) => h("span", { class: "centro" + (t.corona === "si" ? " corona" : t.corona ? " corona grieta" : "") }, t.corona ? ico("corona") : texto);

export const listoParaCorona = (t) => ganadas(t) === 3 && !t.corona && t.vuelve <= hoy();
export function comoVa(t) {
  const n = ganadas(t);
  return t.corona === "si" ? "dominado" : t.corona ? "se agrietó: un acierto lo repara" : listoParaCorona(t) ? "listo para ganar la corona"
    : n === 3 ? `la corona se gana desde el ${diaCorto(t.vuelve)}` : n ? `${n} de 3 pruebas`
      : t.por ? `quizá ya lo sabes, porque acertaste ${t.por}` : t.falta ? "sin empezar; antes te conviene otro tema" : "sin empezar";
}

function nodo(t, numero, m, cambios) {
  const n = ganadas(t), lista = listoParaCorona(t), dice = comoVa(t);
  const sigue = m.sigue.has(t.id), nuevo = m.nuevos.has(t.id);
  return h("button", { type: "button", id: `tema-${t.id}`, title: `${t.tema}: ${dice}`, "aria-label": `${numero} ${t.tema}: ${dice}`,
    class: "nodo" + (n || t.por ? " pisado" : "") + (sigue ? " sigue" : "") + (lista ? " lista" : "") + (t.falta && !n ? " lejos" : "") + (t.fallo && !n ? " fallo" : ""),
    onclick: () => verTema(t.id, m),
    ...Object.fromEntries(["mouseenter", "focus"].map((e) => ["on" + e, () => mirar(t, m, true)])),
    ...Object.fromEntries(["mouseleave", "blur"].map((e) => ["on" + e, () => mirar(t, m, false)])) },
  h("span", { class: "disco" + (cambios?.corona.has(t.id) ? " corono" : "") }, anillo(t, cambios?.pruebas.get(t.id)), centro(t, numero),
    t.examen ? h("span", { class: "sello", title: `Entra en ${m.examen.titulo}` }, ico("calendario")) : null),
  h("span", { class: "rotulo-nodo" }, t.tema),
  nuevo ? h("span", { class: "chip acento" }, "nuevo") : null,
  sigue ? h("span", { class: "globo", "aria-hidden": "true" }, "Sigue aquí") : null);
}

// Al senalar un tema se encienden los que hay que saber antes.
function mirar(t, m, si) {
  document.getElementById(`tema-${t.id}`)?.closest(".nivel").classList.toggle("mirando", si);
  for (const id of [t.id, ...t.necesita]) document.getElementById(`tema-${id}`)?.classList.toggle("base", si);
}

function nodoReto(n, m) {
  const { en, mejor, abre } = n.reto;
  const faltan = n.temas.filter((t) => t.corona !== "si");
  const dice = en ? `Superado con ${mejor} %` : abre ? "¡Abierto!" : `Faltan ${faltan.length}`;
  return h("button", { type: "button", class: "nodo reto" + (en ? " superado pisado" : abre ? " abierto" : "") + (m.siguiente?.nivel_id === n.id && m.siguiente.tipo === "reto" ? " sigue" : ""),
    title: `Reto final de ${n.nombre}`, onclick: () => abrirReto(n) },
  h("span", { class: "disco" }, s("svg", { class: "anillo", viewBox: "0 0 72 72", "aria-hidden": "true" }, s("path", { d: "M36 5l27 15.5v31L36 67 9 51.5v-31z" })),
    h("span", { class: "centro" }, ico(en ? "ok" : "bandera"))),
  h("span", { class: "rotulo-nodo" }, h("b", "Reto final"), h("br"), dice));
}

export async function abrirReto(n) {
  const { en, mejor, abre, quiz_id } = n.reto, faltan = n.temas.filter((t) => t.corona !== "si");
  const ya = await dialogo({
    titulo: `Reto final: ${n.nombre}`,
    sub: en ? `Lo superaste el ${diaCorto(en)}. Tu mejor nota: ${mejor} %.` : "Casos nuevos que mezclan los temas del nivel. Se supera con 80 %.",
    cuerpo: !en && !abre ? h("div", h("p", `Se abre cuando domines ${n.temas.length === 1 ? "su tema" : `sus ${n.temas.length} temas`}. ${faltan.length === 1 ? "Falta" : "Faltan"}:`),
      h("div", { class: "temas-chips" }, faltan.map((t) => h("span", { class: "chip" }, t.tema)))) : null,
    acciones: [{ texto: "Cerrar" }, (en || abre) && { texto: quiz_id ? "Seguir donde ibas" : en ? "Hacer otro" : "Empezar", clase: "primario", valor: true }],
  });
  if (ya) await (quiz_id ? abrirQuiz(quiz_id) : generarQuiz({ tipo: "reto", nivel: n.id }));
}

// ---------- el mundo de una materia ----------

// Los datos de un mundo, con lo que el mapa agrega: que sigue, que es nuevo y que cambio.
export async function cargar(codigo) {
  const m = await api(`/mapa/${codigo}`), temas = m.niveles.flatMap((n) => n.temas), q = m.siguiente;
  m.sigue = new Set(!q ? [] : q.tipo === "tema" ? [q.tema_id] : ["grieta", "corona"].includes(q.tipo) ? q.temas : []);
  // Nuevo es lo de la ultima semana; recien cargada la materia lo seria todo, y entonces no dice nada.
  const nuevos = temas.filter((t) => fechaISO(t.creado_en) > sumarDias(hoy(), -7));
  m.nuevos = new Set(nuevos.length <= temas.length / 2 ? nuevos.map((t) => t.id) : []);
  m.cambios = desdeLaUltima(m, temas);
  nombrar(m);
  return m;
}

async function mundo(lienzo, r) {
  const m = await cargar(r.partes[1]), { cambios } = m;
  const temas = m.niveles.flatMap((n) => n.temas), q = m.siguiente;

  vaciar(lienzo,
    h("div", { class: "migas" }, h("a", { href: "#/mapa" }, "Mapa"), " / ", m.codigo),
    h("div", { class: "cabecera" },
      h("div", h("h1", m.materia), h("div", { class: "sub" }, temas.length
        ? `${m.coronas} de ${son(m.temas, "tema dominado", "temas dominados")} · ${m.pruebas} de ${3 * m.temas} pruebas`
        : "Todavía no hay temas: aparecen con las clases que cargues.")),
      h("div", { class: "acciones" },
        q?.tipo === "ubicar" ? null : m.ubicacion ? boton("Seguir la ubicación", () => abrirQuiz(m.ubicacion), "", "mapa")
          : m.sin_mirar >= 6 ? botonAccion("Ubicarme", () => generarQuiz({ tipo: "ubicacion", materia: m.codigo }), "", "mapa") : null,
        boton("Cómo se gana", reglas, "fantasma", "corona"),
        !document.body.dataset.modo ? null : h("a", { class: "boton primario", href: `#/mapa/${m.codigo}` }, ico("play"), "Caminarlo"),
        m.activo ? h("a", { class: "boton fantasma", href: `#/cursos/${m.codigo}` }, "Ir al curso") : null)),
    cambios?.dice.length ? h("div", { class: "novedades", color: m.color, role: "status" }, ico(cambios.bueno ? "corona" : "mapa"), h("span", h("b", "Desde tu última visita: "), cambios.dice.join(" · "))) : null,
    h("div", { class: "arriba", color: m.color }, paso(m), q?.tipo === "creias" ? null : creias(m)),
    m.niveles.length > 1 ? tira(m) : null,
    h("div", { class: "niveles", color: m.color }, m.niveles.map((n) => nivel(n, m, cambios))),
    !m.niveles.length ? vacio("Este mundo está por dibujar", m.programa ? "" : "Con el programa de la materia salen sus niveles desde el primer día. Sin él, los temas van llegando con cada clase y el mapa crece solo.",
      h("a", { class: "boton", href: `#/cursos/${m.codigo}/temas` }, "Ir a los temas")) : null,
    m.parecidos ? h("div", { class: "tarjeta fila envuelve", style: { marginTop: "18px" } },
      h("div", { class: "crece" }, h("b", son(m.parecidos, "pareja de temas se parece mucho", "parejas de temas se parecen mucho")),
        h("div", { class: "pequeno suave" }, "Si son el mismo tema con dos nombres, únelos: se ganan una sola vez.")),
      botonAccion("Revisarlas", () => verParecidos(m))) : null);

  const senderos = [...lienzo.querySelectorAll(".sendero")];
  const ojo = new ResizeObserver((x) => x.forEach((e) => tender(e.target)));
  return {
    montado: () => {
      for (const x of senderos) {
        tender(x);
        ojo.observe(x);
      }
      const busca = r.q.get("tema") && document.getElementById(`tema-${r.q.get("tema")}`);
      busca?.scrollIntoView({ block: "center" });
      busca?.focus();
    },
    salir: () => ojo.disconnect(),
  };
}

function nivel(n, m, cambios) {
  const total = n.temas.length;
  const sinVer = n.temas.filter((t) => !t.recuerda && !t.por && !t.fallo).length;
  const vistos = n.por_ver.filter((p) => p.visto), faltan = n.por_ver.filter((p) => !p.visto);
  const puntos = (titulo, lista) => (lista.length ? h("div", { class: "por-ver" }, h("span", { class: "pequeno tenue" }, titulo),
    lista.map((p) => h("span", { class: "chip" }, p.nombre))) : null);
  return h("section", { class: "tarjeta nivel" + (total ? "" : " lapiz") + (n.reto.en ? " superado" : ""), id: `nivel-${n.id}` },
    h("div", { class: "nivel-cab" },
      h("span", { class: "nivel-num", style: { "--va": `${total ? (100 * n.pruebas) / (3 * total) : 0}%` } }, h("b", n.numero)),
      h("div", { class: "crece" }, h("h2", n.nombre, h("button", { type: "button", class: "lapicito", title: "Cambiar el nombre", "aria-label": `Cambiar el nombre de ${n.nombre}`, onclick: () => renombrar(n) }, ico("editar"))),
        h("div", { class: "pequeno suave" }, [n.unidad && `Unidad ${n.unidad}${n.partes > 1 ? `, parte ${n.parte} de ${n.partes}` : ""}`,
          total ? `${n.coronas} de ${total} ${total === 1 ? "dominado" : "dominados"}` : null].filter(Boolean).join(" · "))),
      total ? h("div", { class: "acciones" },
        botonAccion(sinVer >= 3 ? "Ubicarme aquí" : "Quiz del nivel", () => generarQuiz({ tipo: sinVer >= 3 ? "ubicacion" : "quiz", nivel: n.id }), "chico", "rayo")) : null),
    total ? sendero(n, m, cambios) : null,
    puntos("Se vio, pero no quedó en ninguna clase grabada:", vistos),
    puntos(m.terminado ? "No quedó en ninguna clase:" : total ? "Por ver:" : "Por ver en clase:", faltan),
    !total && !n.por_ver.length ? h("p", { class: "pequeno tenue", style: { margin: "10px 0 0" } }, m.terminado ? "No quedó en ninguna clase." : "Aún no se ve en clase.") : null);
}

const tira = (m) => h("div", { class: "tira", color: m.color, "aria-label": "Niveles" }, m.niveles.map((n) =>
  h("button", { type: "button", title: `${n.numero}. ${n.nombre}`, class: "tramo" + (n.reto.en ? " superado" : n.temas.length ? "" : " lapiz"),
    onclick: () => document.getElementById(`nivel-${n.id}`).scrollIntoView({ behavior: quieto() ? "auto" : "smooth", block: "start" }) },
  h("span", { class: "barra" }, h("i", { style: { width: `${n.temas.length ? (100 * n.pruebas) / (3 * n.temas.length) : 0}%` } })), h("span", { class: "corta" }, `${n.numero}. ${n.nombre}`))));

function sendero(n, m, cambios) {
  return h("div", { class: "sendero" }, s("svg", { class: "camino", "aria-hidden": "true" }),
    n.temas.map((t, i) => nodo(t, `${n.numero}.${i + 1}`, m, cambios)), nodoReto(n, m));
}

// Reparte los temas en filas que van y vuelven, y dibuja el camino que los une.
function tender(caja) {
  const ancho = caja.clientWidth, nodos = [...caja.querySelectorAll(".nodo")];
  if (!ancho || Number(caja.dataset.ancho) === ancho) return;
  caja.dataset.ancho = ancho;
  const cols = Math.max(2, Math.min(8, Math.floor(ancho / (ancho < 480 ? 98 : 126))));
  caja.style.gridTemplateColumns = `repeat(${cols}, minmax(0, 1fr))`;
  nodos.forEach((x, i) => {
    const fila = Math.floor(i / cols), k = fila % 2 ? cols - 1 - (i % cols) : i % cols;
    x.style.gridRow = fila + 1;
    x.style.gridColumn = k + 1;
    x.classList.toggle("baja", k % 2 === 1);
  });
  const puntos = nodos.map((x) => {
    const d = x.firstElementChild;
    return [x.offsetLeft + d.offsetLeft + d.offsetWidth / 2, x.offsetTop + d.offsetTop + d.offsetHeight / 2];
  });
  caja.querySelector(".camino").replaceChildren(...puntos.slice(1).map(([x, y], i) => {
    const [x0, y0] = puntos[i], fila = Math.floor(i / cols), medio = (x0 + x) / 2;
    // Al cambiar de fila el camino da la vuelta por fuera, para no pasar sobre el nombre.
    const fuera = x0 + ((fila % 2 ? -1 : 1) * (ancho / cols / 2 + 2)) / 0.75;
    return s("path", { class: nodos[i].classList.contains("pisado") && nodos[i + 1].classList.contains("pisado") ? "ya" : null,
      d: Math.floor((i + 1) / cols) !== fila ? `M${x0} ${y0}C${fuera} ${y0} ${fuera} ${y} ${x} ${y}` : `M${x0} ${y0}C${medio} ${y0} ${medio} ${y} ${x} ${y}` });
  }));
}

// ---------- que hacer ahora ----------

export function paso(m) {
  const q = m.siguiente;
  if (!q) {
    return m.temas ? tarjetaPaso("corona", "Todo dominado", "Vuelve cuando se agriete una corona o llegue un tema nuevo.")
      : m.niveles.length ? tarjetaPaso("mapa", "El camino está dibujado a lápiz",
        "Los niveles salen del programa. Cada clase que cargues pone sus temas en el nivel que les toca, y desde ahí los puedes ir ganando.") : null;
  }
  const tema = q.tema && `“${q.tema}”`;
  return {
    creias: () => tarjetaPaso("ojo", q.n === 1 ? "Una pregunta que creías saber" : `${q.n} preguntas que creías saber`,
      "Las fallaste estando seguro. Volver a ellas unos días después es lo que más corrige.", ["Responderlas", () => responderCreias(m)],
      botonAccion("Ver la lista", () => verCreias(m))),
    grieta: () => tarjetaPaso("corona", q.n === 1 ? `Se agrietó ${tema}` : `Se agrietaron ${q.n} coronas`,
      q.n === 1 ? "Un acierto la repara." : `Una pregunta de cada tema las repara: ${tema} y ${son(q.n - 1, "tema más", "temas más")}.`, ["Reparar", () => repasar(q.temas)]),
    corona: () => tarjetaPaso("corona", q.n === 1 ? `Gana la corona de ${tema}` : `${q.n} coronas por ganar`,
      "Ya pasó una semana desde que lo probaste. Acertar otra vez, ahora que cuesta, es lo que lo fija.", ["Ganar", () => repasar(q.temas)]),
    reto: () => tarjetaPaso("bandera", `Reto final de ${q.nombre}`, "Dominas todos sus temas. Casos nuevos que los mezclan: con 80 % superas el nivel.",
      [q.quiz_id ? "Seguir donde ibas" : "Empezar el reto", () => (q.quiz_id ? abrirQuiz(q.quiz_id) : generarQuiz({ tipo: "reto", nivel: q.nivel_id }))]),
    ubicar: () => tarjetaPaso("mapa", "¿Qué sabes ya?", "Ocho preguntas, una por tema. Lo que aciertes queda ganado y el camino empieza donde de verdad vas. Lo que no sepas, déjalo en blanco.",
      m.ubicacion ? ["Seguir la ubicación", () => abrirQuiz(m.ubicacion)] : ["Ubicarme", () => generarQuiz({ tipo: "ubicacion", materia: m.codigo })]),
    tema: () => tarjetaPaso("play", q.tema,
      [q.examen && `Entra en ${m.examen.titulo}, ${m.examen.dias === 0 ? "que es hoy" : m.examen.dias === 1 ? "que es mañana" : `en ${m.examen.dias} días`}.`,
        q.para && `Es la base de “${q.para}”.`,
        { recuerda: "Empieza con un quiz corto.", aplica: "Ya lo recuerdas: falta aplicarlo.", explica: "Falta explicarlo con tus palabras." }[q.falta]].filter(Boolean).join(" "),
      q.falta === "explica" ? ["Explicarlo", () => explicame(q.tema_id)] : ["Quiz corto", () => generarQuiz({ tema: q.tema_id })],
      boton("Ver el tema", () => verTema(q.tema_id, m))),
    espera: () => tarjetaPaso("reloj", "Por hoy ya está", `${q.n === 1 ? "Hay una corona que se gana" : `Hay ${q.n} coronas que se ganan`} desde el ${diaCorto(q.dia)}: volver con unos días de por medio es parte de la prueba.`),
  }[q.tipo]?.();
}

const tarjetaPaso = (icono, titulo, texto, accion, otro) => h("div", { class: "tarjeta paso" },
  h("span", { class: "sello-paso" }, ico(icono)),
  h("div", { class: "crece" }, h("div", { class: "pequeno tenue" }, "Sigue por aquí"), h("h2", titulo), h("p", { class: "suave" }, texto),
    accion ? h("div", { class: "fila envuelve" }, botonAccion(accion[0], accion[1], "primario"), otro) : null));

// Preguntas ya vistas de esos temas. Si ninguno tiene, un quiz nuevo del primero.
async function repasar(temas) {
  const r = await enviar("/mapa/repaso", { temas: temas.slice(0, 20), titulo: "Coronas" });
  return r.id ? abrirQuiz(r.id) : generarQuiz({ tema: temas[0] });
}

const responderCreias = async (m) => abrirQuiz((await enviar(`/mapa/${m.codigo}/creias`)).id);

export function creias(m) {
  const { hoy: n, espera, proxima } = m.creias;
  if (!n && !espera) return null;
  return h("div", { class: "tarjeta paso lateral" }, h("div", { class: "crece" }, h("h3", "Creías saberlo"),
    h("p", { class: "suave pequeno" }, n ? `${n} para hoy${espera ? ` y ${espera} en espera` : ""}.` : `${son(espera, "pregunta vuelve", "preguntas vuelven")} desde el ${diaCorto(proxima)}.`),
    botonAccion("Ver la lista", () => verCreias(m), "chico")));
}

async function verCreias(m) {
  const lista = await api(`/mapa/${m.codigo}/creias`), n = lista.filter((x) => x.hoy).length;
  const ya = await dialogo({
    titulo: "Creías saberlo", sub: "Las fallaste diciendo “seguro”. Vuelven a los tres días y luego a la semana; con dos aciertos salen de aquí.",
    cuerpo: h("div", { class: "lista" }, lista.map((x) => h("div", { class: "item" },
      h("div", { class: "crece" }, h("div", { class: "titulo" }, x.concepto),
        h("div", { class: "meta" }, [x.tema, `la fallaste el ${diaCorto(x.fallo)}`, x.van ? "ya la acertaste una vez" : null].filter(Boolean).join(" · "))),
      h("span", { class: "chip" + (x.hoy ? " aviso" : "") }, x.hoy ? "hoy" : diaCorto(x.vuelve))))),
    acciones: [{ texto: "Cerrar" }, n && { texto: n === 1 ? "Responder la de hoy" : `Responder las ${n} de hoy`, clase: "primario", valor: true }],
  });
  if (ya) await responderCreias(m);
}

// ---------- la ficha de un tema ----------

export async function verTema(id, m) {
  const t = await api(`/mapa/temas/${id}`);
  const corona = t.agrietada ? "grieta" : t.corona ? "si" : null, nivelSuyo = m.niveles.find((n) => n.id === t.nivel_id);
  const chips = (titulo, lista) => (lista.length ? h("div", { class: "vecinos" }, h("div", { class: "pequeno tenue" }, titulo),
    h("div", { class: "temas-chips" }, lista)) : null);
  const vecino = (x, cerrar) => h("button", { type: "button", class: "chip" + (x.sabido ? " ok" : ""),
    title: x.sabido ? "Ya lo recuerdas" : x.probable ? "Quizá ya lo sabes" : null,
    onclick: () => { cerrar(); verTema(x.id, m); } },
  x.sabido ? "✓ " : "", x.codigo ? `${x.codigo}: ` : "", x.tema);

  return dialogo({
    titulo: t.tema, sub: t.descripcion,
    cuerpo: (cerrar) => {
      const lanzar = (texto, fn, clase = "chico") => boton(texto, () => { cerrar(); return fn(); }, clase);
      const quiz = () => lanzar(t.quiz ? "Seguir el quiz" : "Quiz corto", () => (t.quiz ? abrirQuiz(t.quiz) : generarQuiz({ tema: t.id })), t.recuerda ? "chico" : "chico primario");
      const fila = (ya, titulo, texto, accion) => h("div", { class: "item prueba" + (ya ? " ya" : "") },
        h("span", { class: "marca" }, ya ? "✓" : ""), h("div", { class: "crece" }, h("div", { class: "titulo" }, titulo), h("div", { class: "meta" }, texto)), accion);
      return h("div",
        h("div", { class: "fila ficha-tema", color: m.color }, h("div", { class: "disco" }, anillo(t), centro({ corona }, `${ganadas(t)}/3`)),
          h("div", { class: "crece lista" },
            fila(t.recuerda, "Lo recuerdo", t.recuerda ? `Desde el ${diaCorto(t.recuerda)}` : "Acierta una pregunta sin adivinar.", t.recuerda ? null : quiz()),
            fila(t.explica, "Lo explico", t.explica ? `Desde el ${diaCorto(t.explica)}` : "Cuéntaselo a alguien que faltó a clase.",
              t.explica ? null : lanzar(t.explicacion ? "Seguir" : "Explicarlo", () => (t.explicacion ? abrirQuiz(t.explicacion) : explicame(t.id)), t.recuerda ? "chico primario" : "chico")),
            fila(t.aplica, "Lo aplico", t.aplica ? `Desde el ${diaCorto(t.aplica)}` : "Resuelve un problema o esquiva una trampa.", t.aplica || !t.recuerda ? null : quiz()),
            fila(corona === "si", "Dominado",
              corona === "si" ? `Dura hasta el ${diaCorto(t.vence)}. Cada acierto la alarga.`
                : corona ? (t.fallo ? "Se agrietó: fallaste la última vez." : "Se agrietó: pasó mucho desde la última vez.")
                  : !t.vuelve ? "Con las tres pruebas, acierta otra vez una semana después."
                    : t.vuelve <= hoy() ? "Ya pasó una semana: acierta otra vez y es tuyo." : `Desde el ${diaCorto(t.vuelve)}, acierta otra vez y es tuyo.`,
              corona === "grieta" || (t.vuelve && t.vuelve <= hoy()) ? lanzar(corona ? "Reparar" : "Ganar", () => repasar([t.id]), "chico primario") : null))),
        t.por ? h("p", { class: "pequeno suave", style: { marginTop: "10px" } }, `Quizá ya lo sabes: acertaste “${t.por}”, que lo necesita. Compruébalo.`) : null,
        chips("Antes necesitas", t.necesita.map((x) => vecino(x, cerrar))),
        chips("Te abre el paso a", t.abre.map((x) => vecino(x, cerrar))),
        chips("Lo viste en", t.clases.map((c) => h("a", { class: "chip", href: `#/clase/${c.id}`, onclick: () => cerrar() }, `${diaCorto(c.fecha)}${c.titulo ? ` · ${c.titulo}` : ""}`))),
        t.respuestas.length ? h("details", { class: "vecinos" }, h("summary", { class: "pequeno tenue" }, "Tus últimas respuestas"),
          h("div", { class: "lista" }, t.respuestas.map((x) => h("div", { class: "item" }, h("span", { class: "chip " + (x.acierto ? "ok" : "alerta") }, x.acierto ? "bien" : "mal"),
            h("div", { class: "crece pequeno" }, x.concepto), h("span", { class: "pequeno tenue" }, diaCorto(x.en)))))) : null,
        nivelSuyo && m.niveles.length > 1 ? h("div", { class: "vecinos pequeno tenue" }, `Está en el nivel ${nivelSuyo.numero}, ${nivelSuyo.nombre}. `,
          boton("Cambiarlo", () => { cerrar(); mover(t, m); }, "chico fantasma")) : null);
    },
    acciones: [{ texto: "Estudiar ahora", al: () => estudiarAhora({ tema_id: t.id }) }, { texto: "Cerrar" }],
  });
}

const mover = (t, m) => formulario({
  titulo: "Cambiar de nivel", sub: `“${t.tema}” se queda donde lo pongas, con las pruebas que lleva.`,
  campos: [{ n: "nivel", rotulo: "Nivel", tipo: "select", valor: t.nivel_id, opciones: m.niveles.map((n) => [n.id, `${n.numero}. ${n.nombre}`]) }],
  al: async (v) => hecho(await enviar(`/temas/${t.id}/nivel`, { nivel: v.nivel }, "PUT")),
});

const renombrar = (n) => formulario({
  titulo: `Nombre del nivel ${n.numero}`, sub: n.unidad ? "Vacío, vuelve al del programa." : null,
  campos: [{ n: "nombre", rotulo: "Nombre", valor: n.nombre }],
  al: async (v) => hecho(await enviar(`/niveles/${n.id}`, { nombre: v.nombre || "" }, "PUT")),
});

// ---------- temas repetidos ----------

async function verParecidos(m) {
  const lista = await api(`/mapa/${m.codigo}/parecidos`);
  let i = 0, hubo = false;
  while (i < lista.length) {
    const p = lista[i];
    const lado = (k) => h("div", { class: "tarjeta" }, h("b", p[`tema_${k}`]), p[`sobre_${k}`] ? h("p", { class: "pequeno suave" }, p[`sobre_${k}`]) : null,
      h("div", { class: "pequeno tenue" }, p[`clases_${k}`] ? `en ${son(p[`clases_${k}`], "clase", "clases")}` : "en ninguna clase"));
    const que = await dialogo({
      titulo: "¿Son el mismo tema?", sub: `${i + 1} de ${lista.length}. Al unirlos queda un solo tema con las clases, tarjetas y respuestas de los dos. No se puede deshacer.`,
      cuerpo: h("div", { class: "dos parejas" }, lado("a"), lado("b"), p.necesita ? h("p", { class: "pequeno suave" }, "En tu grafo, uno figura como prerrequisito del otro.") : null),
      acciones: [{ texto: "Dejar para después" }, { texto: "Son distintos", valor: "distintos" }, { texto: "Son el mismo", clase: "primario", valor: "unir" }],
    });
    if (!que) break;
    if (que === "distintos") await enviar("/mapa/parecidos/distintos", { a: p.a, b: p.b });
    else {
      const v = await formulario({ titulo: "¿Con cuál nombre se queda?", campos: [{ n: "queda", rotulo: "Nombre", tipo: "select", opciones: [[p.a, p.tema_a], [p.b, p.tema_b]] }], guardar: "Unirlos" });
      if (!v) continue;
      const sobra = v.queda === p.a ? p.b : p.a;
      try {
        avisar((await enviar("/mapa/parecidos/unir", { a: v.queda, b: sobra })).mensaje);
      } catch (e) {
        avisar(e.message, true);
        break;
      }
      // El que sobro ya no existe: sus otras parejas tampoco.
      for (let k = lista.length - 1; k > i; k--) if ([lista[k].a, lista[k].b].includes(sobra)) lista.splice(k, 1);
    }
    hubo = true;
    i++;
  }
  if (hubo) cambio();
}

// ---------- lo que cambio y los nombres ----------

// Compara con la ultima vez que se abrio este mapa en este navegador.
function desdeLaUltima(m, temas) {
  const clave = `mapa.${m.codigo}`, antes = guardado.leer(clave), ahora = {};
  const c = { pruebas: new Map(), corona: new Set(), dice: [], bueno: false };
  let logros = 0, grietas = 0, nuevos = 0, movidos = 0;
  for (const n of m.niveles) {
    for (const t of n.temas) {
      const va = PRUEBAS.reduce((x, [k], i) => x | (t[k] ? 1 << i : 0), 0) | (t.corona === "si" ? 8 : 0);
      ahora[t.id] = [va, n.id];
      const vieja = antes?.[t.id];
      if (!antes) continue;
      if (!vieja) nuevos++;
      const gano = va & ~(vieja?.[0] || 0);
      if (gano & 7) c.pruebas.set(t.id, gano & 7);
      logros += [1, 2, 4].filter((b) => gano & b).length;
      if (gano & 8) c.corona.add(t.id);
      if (vieja?.[0] & 8 && t.corona === "grieta") grietas++;
      if (vieja && vieja[1] !== n.id) movidos++;
    }
  }
  guardado.poner(clave, ahora);
  if (!antes || !temas.length) return null;
  c.bueno = logros + c.corona.size > 0;
  c.dice = [logros && son(logros, "prueba ganada", "pruebas ganadas"), c.corona.size && son(c.corona.size, "tema dominado", "temas dominados"),
    grietas && son(grietas, "corona agrietada", "coronas agrietadas"), nuevos && son(nuevos, "tema nuevo", "temas nuevos"),
    movidos && `${son(movidos, "tema pasó", "temas pasaron")} a otro nivel, con sus pruebas`].filter(Boolean);
  return c;
}

// A los niveles sin nombre propio se lo pone el modelo, una vez y sin que lo pidas.
const nombrando = new Set();

async function nombrar(m) {
  const sin = m.niveles.filter((n) => n.sin_nombre).map((n) => n.id).join();
  if (!sin || nombrando.has(sin)) return;
  nombrando.add(sin);
  try {
    const t = await agente("/generar/niveles", { metodo: "POST", cuerpo: { materia: m.codigo } });
    for (let i = 0; i < 40; i++) {
      await new Promise((r) => setTimeout(r, 3000));
      const e = await agente(`/generar/${t.id}`);
      if (e.estado === "listo") return cambio();
      if (e.estado === "error") return;
    }
  } catch { /* se quedan con el nombre provisional */ }
}
