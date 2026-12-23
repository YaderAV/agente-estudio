// =============================================================
// Cursos: una pagina por materia con sus clases, temas, materiales,
// pendientes, evaluaciones y palacios; la pagina de una clase (audio, resumen,
// transcripcion) y la busqueda en todo lo que se dijo en clase.
// =============================================================

import {
  h, ico, api, enviar, boton, botonAccion, chipMateria, vacio, seccion, diaCorto, diaLargo,
  cuando, duracion, reloj, tamano, miles, resaltar, archivoDe, avisar, estado, recargarVista,
} from "./nucleo.js";
import { botonPalacio, botonQuiz, estudiarAhora } from "./acciones.js";
import { formClase, formSubirMaterial, formEnlace, eliminarMaterial, formMateria, eliminarClase } from "./carga.js";
import { seguimiento, transcribirClase, formGrabacion } from "./transcripcion.js";

const abrir = (p) => p.catch((e) => avisar(e.message, true));
import { pestanaPendientes, pestanaEvaluaciones } from "./pendientes.js";
import { pestanaPrerrequisitos } from "./grafo.js";

const enlaceTarjeta = { color: "inherit", textDecoration: "none" };

// El dominio llega de la base ya en porcentaje (0 a 100; v_dominio_temas, v_cursos).
const pctDominio = (x) => (x == null ? "—" : Math.round(x) + "%");

function barraDominio(x, ancho = "100%") {
  return h("div", { class: "barra", style: { width: ancho }, title: x == null ? "Sin tarjetas todavía" : `Dominio estimado: ${pctDominio(x)}` },
    h("i", { style: { width: Math.min(100, Number(x) || 0) + "%" } }));
}

// ---------- todos los cursos ----------

export async function lista(lienzo) {
  const cursos = await api("/cursos");
  lienzo.append(h("div", { class: "cabecera" }, h("div", h("h1", "Cursos"),
    h("div", { class: "sub" }, "Cada materia con lo que se ha visto, sus materiales y lo que sigue.")),
  h("div", { class: "acciones" }, h("a", { class: "boton", href: "#/semestre" }, ico("semestre"), "Materias y horario"))));
  if (!cursos.length) {
    lienzo.append(h("div", { class: "tarjeta" }, vacio("Aún no hay cursos",
      "Cada materia del semestre activo es un curso. Créalas en la pantalla Semestre.",
      h("a", { class: "boton primario", href: "#/semestre" }, ico("mas"), "Cargar el semestre"))));
    return;
  }
  lienzo.append(h("div", { class: "rejilla", style: { gridTemplateColumns: "repeat(auto-fill, minmax(300px, 1fr))" } },
    cursos.map((c) => h("a", { class: "tarjeta curso clic", color: c.color, href: `#/cursos/${c.codigo}`, style: enlaceTarjeta },
      h("div", h("div", { class: "nombre" }, c.materia),
        h("div", { class: "pequeno tenue" }, [c.codigo, c.profesor].filter(Boolean).join(" · "))),
      h("div", { class: "cifras" },
        h("span", h("b", c.clases), " clases"), h("span", h("b", c.temas), " temas"),
        h("span", h("b", c.materiales), " materiales"), h("span", h("b", c.clases_con_palacio), " palacios")),
      h("div", h("div", { class: "fila entre pequeno suave", style: { marginBottom: "4px" } },
        h("span", c.tarjetas ? `Dominio · ${c.tarjetas_vistas} de ${c.tarjetas} tarjetas vistas` : "Dominio · sin tarjetas"),
        h("span", pctDominio(c.dominio))), barraDominio(c.dominio)),
      h("div", { class: "pequeno" }, c.proxima_entrega
        ? [h("span", { class: "suave" }, "Sigue: "), c.proxima_entrega, " · ", cuando(c.proxima_entrega_fecha, false)]
        : h("span", { class: "tenue" }, c.clases ? "Sin entregas pendientes" : "Aún sin clases registradas"))))));
}

// ---------- un curso ----------

const PESTANAS = [["clases", "Clases"], ["pendientes", "Pendientes"], ["temas", "Temas"],
  ["prerrequisitos", "Prerrequisitos"], ["materiales", "Materiales"], ["evaluaciones", "Evaluaciones"],
  ["palacios", "Palacios"]];

function porCorte(filas, pintar) {
  const grupos = new Map();
  for (const f of filas) {
    const k = f.corte || "Sin corte";
    if (!grupos.has(k)) grupos.set(k, []);
    grupos.get(k).push(f);
  }
  return [...grupos].map(([corte, fs]) => [h("div", { class: "corte-titulo" }, `${corte} · ${fs.length}`), pintar(fs)]);
}

async function pestanaClases(c) {
  const clases = await api(`/cursos/${c.codigo}/clases`);
  const barra = h("div", { class: "fila entre envuelve", style: { marginBottom: "4px" } },
    h("span", { class: "suave" }, clases.length ? `${clases.length} clases registradas` : ""),
    boton("Registrar clase", () => abrir(formClase({ codigo: c.codigo })), "primario", "mas"));
  if (!clases.length) return [barra, vacio("Sin clases registradas",
    "Registra cada clase con su tema, un resumen y los temas vistos. Si pegas la transcripción o tus apuntes, se puede buscar en ella y crear su palacio mental.")];
  return [barra, porCorte(clases, (fs) => fs.map((k) => h("div", { class: "clase-item" },
    h("div", { class: "fecha" }, diaCorto(k.fecha)),
    h("div", h("a", { href: `#/clase/${k.id}`, style: { fontWeight: 650, color: "var(--texto)" } }, k.tema_principal || "Clase sin título"),
      k.resumen && h("div", { class: "resumen" }, k.resumen),
      h("div", { class: "temas-chips" }, (k.temas || []).slice(0, 6).map((t) => h("span", { class: "chip" }, t)),
        (k.temas || []).length > 6 ? h("span", { class: "chip" }, `+${k.temas.length - 6}`) : null)),
    h("div", { class: "acciones fila", style: { gap: "6px" } },
      k.duracion_seg ? h("span", { class: "pequeno tenue" }, duracion(k.duracion_seg)) : null,
      k.palacio_id
        ? h("a", { class: "boton chico", href: `#/palacio/${k.palacio_id}` }, ico("palacio"), `Palacio · ${k.estaciones}`)
        : (k.palabras ? botonPalacio(k.id) : null))))).flat()];
}

async function pestanaTemas(c) {
  const [temas, puentes] = await Promise.all([api(`/cursos/${c.codigo}/temas`), api("/puentes")]);
  if (!temas.length) return vacio("Sin temas", "Los temas salen de las clases ingeridas.");
  const mios = puentes.filter((p) => p.materia_a === c.codigo || p.materia_b === c.codigo);
  return [
    h("p", { class: "suave" }, "El dominio de un tema es qué tan probable es que hoy recuerdes sus tarjetas (repaso espaciado). Sube al repasar y baja con los días."),
    h("div", { class: "tabla-desliza" }, h("table", { class: "datos" },
      h("thead", h("tr", h("th", "Tema"), h("th", { class: "num" }, "Clases"), h("th", "Visto"), h("th", { class: "num" }, "Tarjetas"), h("th", { style: { width: "130px" } }, "Dominio"), h("th"))),
      h("tbody", temas.map((t) => h("tr",
        h("td", h("div", { style: { fontWeight: 600 } }, t.tema), t.descripcion && h("div", { class: "pequeno suave" }, t.descripcion)),
        h("td", { class: "num" }, t.clases),
        h("td", { class: "pequeno suave", style: { whiteSpace: "nowrap" } }, t.ultima_clase ? diaCorto(t.ultima_clase) : "—"),
        h("td", { class: "num" }, t.tarjetas ? `${t.vistas}/${t.tarjetas}` : "—"),
        h("td", t.tarjetas ? [barraDominio(t.dominio), h("div", { class: "pequeno tenue" }, pctDominio(t.dominio))] : h("span", { class: "tenue pequeno" }, "sin tarjetas")),
        h("td", { style: { whiteSpace: "nowrap" } }, botonQuiz({ tema: t.tema_id }, "Quiz", "chico fantasma"),
          botonAccion("Estudiar", () => estudiarAhora({ tema_id: t.tema_id }), "chico fantasma", "play"))))))),
    mios.length ? seccion("Puentes con otras materias", null,
      h("p", { class: "suave pequeno" }, "Temas de materias distintas que tratan la misma idea: estudiar uno refuerza el otro."),
      h("div", { class: "lista" }, mios.map((p) => {
        const [aqui, alla, otra] = p.materia_a === c.codigo ? [p.tema_a, p.tema_b, p.materia_b] : [p.tema_b, p.tema_a, p.materia_a];
        return h("div", { class: "item" }, h("div", { class: "crece" },
          h("div", { class: "titulo" }, aqui, h("span", { class: "tenue" }, "  ↔  "), alla, " ", chipMateria(otra, estado.porCodigo[otra]?.color)),
          h("div", { class: "meta" }, p.explicacion)));
      }))) : null,
  ];
}

const UNIDAD = { pptx: "diapositiva", ppt: "diapositiva", xlsx: "hoja" };
const VISIBLES = new Set(["pdf", "m4a", "mp3", "wav", "ogg", "mp4", "webm", "txt", "md", "png", "jpg", "jpeg", "gif", "webp", "sql", "py", "csv", "c", "java"]);

// Solo se enlazan direcciones web: un "javascript:" guardado como enlace no se abre nunca.
const esWeb = (u) => /^https?:\/\//i.test(u || "");
const dominio = (u) => {
  try {
    return new URL(u).hostname;
  } catch {
    return "";
  }
};

export const enlaceArchivo = (m) => h("a", { class: "archivo",
  href: m.url_externa ? (esWeb(m.url_externa) ? m.url_externa : "#") : archivoDe(m.id, !VISIBLES.has((m.extension || "").toLowerCase())),
  target: "_blank", rel: "noopener noreferrer" },
h("span", { class: "ext" }, m.url_externa ? "web" : (m.extension || "?").slice(0, 4)),
h("span", { class: "crece" }, h("div", { class: "corta" }, m.titulo), h("div", { class: "pequeno tenue" },
  [m.tipo, m.url_externa ? dominio(m.url_externa) : tamano(m.tamano_bytes)].filter(Boolean).join(" · "))),
ico(m.url_externa ? "enlace" : "descargar"));

// Los cargados desde el panel se pueden quitar desde aqui; los de la carpeta, no.
const filaMaterial = (m) => (m.manual
  ? h("div", { class: "fila", style: { gap: "2px" } }, h("div", { class: "crece" }, enlaceArchivo(m)),
    botonAccion("", () => eliminarMaterial(m), "chico fantasma peligro", "borrar"))
  : enlaceArchivo(m));

async function pestanaMateriales(c) {
  const mats = await api(`/cursos/${c.codigo}/materiales`);
  const acciones = h("div", { class: "fila", style: { gap: "6px" } },
    boton("Agregar enlace", () => abrir(formEnlace(c.codigo)), "", "enlace"),
    boton("Subir archivo", () => abrir(formSubirMaterial(c.codigo)), "primario", "subir"));
  if (!mats.length) return [h("div", { class: "fila", style: { justifyContent: "flex-end" } }, acciones),
    vacio("Sin materiales", "Sube diapositivas, talleres, parciales o lecturas de esta materia, o agrega enlaces.")];
  const tipos = [...new Set(mats.map((m) => m.tipo))].sort();
  let tipo = "", texto = "";
  const cuerpo = h("div");
  const pintar = () => {
    const q = texto.toLowerCase();
    const fs = mats.filter((m) => (!tipo || m.tipo === tipo) && (!q || m.titulo.toLowerCase().includes(q)));
    cuerpo.replaceChildren(...(fs.length ? porCorte(fs, (g) => h("div", { class: "rejilla", style: { gap: "2px 14px" } }, g.map(filaMaterial))).flat()
      : [vacio("Nada con ese filtro", "Prueba con otra palabra o quita el tipo.")]));
  };
  const chips = h("div", { class: "fila envuelve", style: { gap: "6px" } },
    [["", `Todos · ${mats.length}`], ...tipos.map((t) => [t, `${t} · ${mats.filter((m) => m.tipo === t).length}`])].map(([v, t]) => {
      const b = h("button", { class: "boton chico" + (v === tipo ? " primario" : ""), type: "button", onclick: () => {
        tipo = v;
        for (const x of chips.children) x.classList.toggle("primario", x === b);
        pintar();
      } }, t);
      return b;
    }));
  pintar();
  return [h("div", { class: "fila envuelve", style: { marginBottom: "6px" } },
    h("input", { class: "campo", type: "search", placeholder: "Filtrar por nombre…", style: { maxWidth: "280px" },
      oninput: (e) => { texto = e.target.value; pintar(); } }), chips, h("div", { class: "crece" }), acciones), cuerpo];
}

async function pestanaPalacios(c) {
  const [palacios, recorridos, clases] = await Promise.all([
    api("/palacios", { params: { materia: c.codigo } }), api("/recorridos"), api(`/cursos/${c.codigo}/clases`)]);
  const sin = clases.filter((k) => !k.palacio_id && k.palabras);
  const selector = h("select", { class: "campo", style: { maxWidth: "260px" }, onchange: async (e) => {
    try {
      await enviar(`/cursos/${c.codigo}/recorrido`, { recorrido_id: e.target.value || null }, "PUT");
      avisar("Recorrido del curso actualizado.");
    } catch (x) {
      avisar(x.message, true);
    }
  } }, h("option", { value: "" }, "El predeterminado"),
  recorridos.map((r) => h("option", { value: r.id, selected: r.id === c.recorrido_id }, `${r.nombre} · ${r.lugares.length} lugares`)));
  return [
    h("div", { class: "tarjeta fila envuelve", style: { marginBottom: "14px" } },
      h("div", { class: "crece" }, h("b", "Recorrido de este curso"),
        h("div", { class: "pequeno suave" }, "Los lugares por donde caminas al recordar. Usar un recorrido distinto por materia evita que las imágenes se mezclen.")),
      selector, h("a", { class: "boton chico fantasma", href: "#/estudio" }, "Editar recorridos")),
    palacios.length ? h("div", { class: "rejilla" }, palacios.map(tarjetaPalacio))
      : vacio("Aún no hay palacios de este curso", "Un palacio convierte una clase en un recorrido de imágenes para memorizarla, con sus tarjetas de repaso."),
    sin.length ? seccion(`Clases sin palacio · ${sin.length}`, null, h("div", { class: "lista" }, sin.slice(0, 12).map((k) => h("div", { class: "item" },
      h("span", { class: "hora" }, diaCorto(k.fecha)),
      h("div", { class: "crece" }, h("a", { class: "titulo", href: `#/clase/${k.id}`, style: { color: "var(--texto)" } }, k.tema_principal || "Clase")),
      botonPalacio(k.id))))) : null,
  ];
}

export const tarjetaPalacio = (p) => h("a", { class: "tarjeta curso clic", color: p.color, href: `#/palacio/${p.id}`, style: enlaceTarjeta },
  h("div", h("div", { class: "nombre" }, p.titulo),
    h("div", { class: "pequeno tenue" }, [p.codigo, p.fecha_clase ? `clase del ${diaCorto(p.fecha_clase)}` : "hecho a mano"].join(" · "))),
  p.hilo && h("div", { class: "pequeno suave", style: { display: "-webkit-box", WebkitLineClamp: 2, WebkitBoxOrient: "vertical", overflow: "hidden" } }, p.hilo),
  h("div", { class: "cifras" }, h("span", h("b", p.estaciones), " estaciones"),
    h("span", h("b", `${p.tarjetas_vistas}/${p.tarjetas}`), " tarjetas vistas"), h("span", p.recorrido)));

export async function curso(lienzo, r) {
  const codigo = r.partes[1];
  const pestana = PESTANAS.some(([k]) => k === r.partes[2]) ? r.partes[2] : "clases";
  const c = await api(`/cursos/${encodeURIComponent(codigo)}`);
  const contenido = await { clases: pestanaClases, pendientes: pestanaPendientes, temas: pestanaTemas,
    materiales: pestanaMateriales, evaluaciones: pestanaEvaluaciones, palacios: pestanaPalacios,
    prerrequisitos: pestanaPrerrequisitos }[pestana](c);

  lienzo.append(
    h("div", { class: "migas" }, h("a", { href: "#/cursos" }, "Cursos"), " / ", c.codigo),
    h("div", { class: "cinta", color: c.color }),
    h("div", { class: "cabecera" },
      h("div", h("h1", c.materia),
        h("div", { class: "sub" }, [c.profesor, c.creditos ? `${c.creditos} créditos` : null].filter(Boolean).join(" · ")),
        h("div", { class: "fila envuelve", style: { gap: "6px", marginTop: "8px" } },
          c.horario.map((x) => h("span", { class: "chip" }, `${x.dia.slice(0, 3)} ${x.hora_inicio.slice(0, 5)}–${x.hora_fin.slice(0, 5)}${x.salon ? " · " + x.salon : ""}`)),
          c.proxima_clase ? h("span", { class: "chip acento" }, `Próxima clase: ${cuando(c.proxima_clase.inicio)}`) : null)),
      h("div", { class: "acciones" },
        botonAccion("Editar materia", async () => {
          const m = (await api("/materias")).find((x) => x.codigo === c.codigo);
          if (m) abrir(formMateria(m));
        }, "fantasma", "editar"),
        c.tarjetas_por_repasar ? h("a", { class: "boton primario", href: `#/estudio/repaso?materia=${c.codigo}` }, ico("estudio"), `Repasar ${c.tarjetas_por_repasar}`) : null)),
    h("div", { class: "rejilla fichas" },
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, c.clases), h("div", { class: "rotulo" }, "clases"),
        h("div", { class: "nota" }, c.ultima_clase ? `última: ${diaCorto(c.ultima_clase)}` : "")),
      h("a", { class: "tarjeta ficha clic", href: `#/cursos/${c.codigo}/pendientes`, style: enlaceTarjeta },
        h("div", { class: "numero" }, c.tareas_abiertas), h("div", { class: "rotulo" }, "pendientes"),
        h("div", { class: "nota" }, c.proxima_entrega ? `${c.proxima_entrega} · ${cuando(c.proxima_entrega_fecha, false)}` : "nada próximo")),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, `${c.clases_con_palacio}/${c.clases}`), h("div", { class: "rotulo" }, "clases con palacio"),
        h("div", { class: "nota" }, `${c.tarjetas} tarjetas`)),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, pctDominio(c.dominio)), h("div", { class: "rotulo" }, "dominio"),
        h("div", { class: "nota" }, `${Number(c.horas_estudiadas || 0).toLocaleString("es-CO")} h estudiadas`))),
    h("div", { class: "pestanas" }, PESTANAS.map(([k, t]) =>
      h("a", { class: k === pestana ? "activo" : "", href: `#/cursos/${c.codigo}/${k}` }, t))),
    h("div", contenido));
}

// ---------- una clase ----------

export async function clase(lienzo, r) {
  const id = r.partes[1];
  const [c, parrafos, trabajo] = await Promise.all([api(`/clases/${id}`), api(`/clases/${id}/transcripcion`),
    api(`/clases/${id}/transcribir`).catch(() => null)]);
  const saltoInicial = Number(r.q.get("t")) || 0;
  const grab = c.grabaciones.find((g) => ["m4a", "mp3", "wav", "ogg", "mp4", "webm"].includes((g.extension || "").toLowerCase()));
  const audio = grab ? h("audio", { controls: true, preload: "none", src: archivoDe(grab.id) }) : null;

  // Transcribir con Whisper: cualquier grabacion sirve (tambien .mkv, .mov, .opus).
  const grabacion = grab || c.grabaciones[0];
  const whisper = seguimiento(c, trabajo, {
    // Al terminar se muestra el texto nuevo, salvo que el audio este sonando.
    alTerminar: () => (audio && !audio.paused
      ? avisar("Whisper terminó. Recarga la página para ver la transcripción.")
      : recargarVista()),
  });
  const transcribir = async () => {
    if (await transcribirClase(c, grabacion.id)) whisper.revisar();
  };
  const subirGrabacion = async () => {
    if (await formGrabacion(c).catch((e) => avisar(e.message, true))) recargarVista();
  };

  const saltar = (seg) => {
    if (!audio) return avisar("Esta clase no tiene la grabación en la carpeta del semestre.");
    audio.currentTime = seg;
    audio.play().catch(() => {});
  };

  // Transcripcion con filtro y seguimiento del audio
  const nodos = parrafos.map((p) => {
    const texto = h("div", p.texto);
    const n = h("div", { class: "parrafo" },
      p.inicio_seg != null ? h("button", { class: "t", type: "button", title: "Oír desde aquí", onclick: () => saltar(p.inicio_seg) }, reloj(p.inicio_seg)) : h("span"),
      texto);
    return { p, n, texto };
  });
  const cuenta = h("span", { class: "pequeno tenue" });
  const filtrar = (q) => {
    const palabras = q.toLowerCase().split(/\s+/).filter((x) => x.length > 2);
    let visibles = 0;
    for (const x of nodos) {
      const bajo = x.p.texto.toLowerCase();
      const ok = !palabras.length || palabras.every((w) => bajo.includes(w));
      x.n.classList.toggle("oculto", !ok);
      if (ok) {
        visibles++;
        x.texto.replaceChildren(...resaltar(x.p.texto, palabras.length ? q : ""));
      }
    }
    cuenta.textContent = palabras.length ? `${visibles} de ${nodos.length} párrafos` : `${miles(c.palabras)} palabras`;
  };
  filtrar("");
  let sonando = null;
  audio?.addEventListener("timeupdate", () => {
    const t = audio.currentTime;
    let i = -1;
    for (let k = 0; k < nodos.length; k++) if (nodos[k].p.inicio_seg != null && nodos[k].p.inicio_seg <= t) i = k;
    if (nodos[i] !== sonando) {
      sonando?.n.classList.remove("sonando");
      sonando = nodos[i] || null;
      sonando?.n.classList.add("sonando");
    }
  });

  lienzo.append(
    h("div", { class: "migas" }, h("a", { href: "#/cursos" }, "Cursos"), " / ",
      h("a", { href: `#/cursos/${c.codigo}` }, c.materia), " / ", diaCorto(c.fecha)),
    h("div", { class: "cinta", color: c.color }),
    h("div", { class: "cabecera" },
      h("div", h("h1", c.tema_principal || "Clase"),
        h("div", { class: "sub" }, [diaLargo(c.fecha), c.corte, c.duracion_seg ? duracion(c.duracion_seg) : null].filter(Boolean).join(" · "))),
      h("div", { class: "acciones" },
        c.anterior ? h("a", { class: "boton chico", href: `#/clase/${c.anterior.id}`, title: "Clase anterior" }, ico("izq"), diaCorto(c.anterior.fecha)) : null,
        c.siguiente ? h("a", { class: "boton chico", href: `#/clase/${c.siguiente.id}`, title: "Clase siguiente" }, diaCorto(c.siguiente.fecha), ico("der")) : null,
        boton("Editar", () => abrir(formClase({ clase: c })), "chico fantasma", "editar"),
        botonAccion("", () => eliminarClase(c), "chico fantasma peligro", "borrar"),
        c.palacio_id
          ? h("a", { class: "boton primario", href: `#/palacio/${c.palacio_id}` }, ico("palacio"), "Ver el palacio")
          : (c.palabras ? botonPalacio(c.id, "Crear palacio mental") : null),
        c.palabras ? botonQuiz({ clase: c.id }, "Hazme un quiz", "primario") : null)),
    h("div", { class: "dos-col" },
      h("div",
        h("div", { class: "tarjeta" }, h("h3", "Resumen"), h("p", { style: { marginTop: "8px" } }, c.resumen || "Esta clase aún no tiene resumen."),
          c.temas.length ? h("div", { class: "temas-chips" }, c.temas.map((t) => h("span", { class: "chip", title: t.descripcion || "" }, t.nombre))) : null),
        audio ? h("div", { class: "tarjeta", style: { marginTop: "14px" } }, h("h3", "Grabación"), audio,
          h("div", { class: "pequeno tenue" }, `${grab.titulo}.${grab.extension} · ${tamano(grab.tamano_bytes)} · toca una marca de tiempo para oír desde ahí`)) : null),
      h("div", { class: "tarjeta" }, h("h3", "Lo que se pidió en esta clase"),
        c.compromisos.length ? h("div", { class: "lista", style: { marginTop: "6px" } }, c.compromisos.map((k) => h("div", { class: "item", style: { alignItems: "flex-start" } },
          h("div", { class: "crece" },
            h("div", { class: "titulo" }, k.titulo, " ", h("span", { class: "chip" + (k.estado === "aceptada" ? " ok" : k.estado === "rechazada" ? "" : " aviso") }, k.estado === "pendiente" ? "en la bandeja" : k.estado)),
            h("div", { class: "meta" }, [k.tipo, k.fecha ? `para el ${diaCorto(k.fecha)}` : null].filter(Boolean).join(" · ")),
            k.cita_texto && h("div", { class: "cita pequeno", style: { marginTop: "5px" } }, `“${k.cita_texto}”`)),
          k.inicio_seg != null ? h("button", { class: "boton chico fantasma", type: "button", onclick: () => saltar(k.inicio_seg) }, ico("play"), reloj(k.inicio_seg)) : null)))
          : h("p", { class: "suave", style: { marginTop: "8px" } }, "No se detectaron tareas ni fechas en esta clase."))),
    seccion("Transcripción",
      [cuenta, h("input", { class: "campo", type: "search", placeholder: "Buscar en esta clase…", style: { width: "220px", minHeight: "34px", padding: "5px 10px" },
        oninput: (e) => filtrar(e.target.value) }),
      nodos.length ? (grabacion ? botonAccion("Transcribir la grabación", transcribir, "chico fantasma", "voz")
        : botonAccion("Subir grabación", subirGrabacion, "chico fantasma", "subir")) : null],
      whisper.nodo,
      nodos.length ? h("div", { class: "tarjeta" }, nodos.map((x) => x.n))
        : vacio("Sin transcripción", grabacion
          ? "Transcribe la grabación con Whisper, o pega la transcripción o tus apuntes con Editar. Con texto, la clase se puede buscar y sirve para crear su palacio mental."
          : "Sube la grabación para transcribirla con Whisper, o pega la transcripción o tus apuntes con Editar. Con texto, la clase se puede buscar y sirve para crear su palacio mental.",
        grabacion ? botonAccion("Transcribir la grabación", transcribir, "primario", "voz")
          : botonAccion("Subir la grabación", subirGrabacion, "primario", "subir"),
        " ", boton("Agregar texto", () => abrir(formClase({ clase: c })), "", "editar"))));

  return {
    fijo: true,                      // un repintado cortaria el audio
    salir: () => {
      audio?.pause();
      whisper.parar();
    },
    montado: () => {
      if (!saltoInicial) return;
      const destino = [...nodos].reverse().find((x) => x.p.inicio_seg != null && x.p.inicio_seg <= saltoInicial);
      destino?.n.classList.add("sonando");
      destino?.n.scrollIntoView({ block: "center" });
      if (audio) audio.currentTime = saltoInicial;
    },
  };
}

// ---------- buscar ----------

export async function buscar(lienzo, r) {
  const q = (r.q.get("q") || "").trim();
  const materia = r.q.get("materia") || "";
  const campo = h("input", { class: "campo", type: "search", value: q, placeholder: "¿Qué dijo el profe sobre…?", style: { maxWidth: "420px" } });
  const selector = h("select", { class: "campo", style: { maxWidth: "220px" } }, h("option", { value: "" }, "Todas las materias"),
    estado.cursos.map((c) => h("option", { value: c.codigo, selected: c.codigo === materia }, c.materia)));
  const lanzar = (e) => {
    e?.preventDefault();
    if (campo.value.trim()) location.hash = `#/buscar?q=${encodeURIComponent(campo.value.trim())}${selector.value ? "&materia=" + selector.value : ""}`;
  };
  selector.addEventListener("change", lanzar);
  lienzo.append(h("div", { class: "cabecera" }, h("div", h("h1", "Buscar en clases y materiales"),
    h("div", { class: "sub" }, "Busca por significado y por palabras en las clases transcritas y en tus diapositivas, talleres y parciales."))),
  h("form", { class: "fila envuelve", onsubmit: lanzar }, campo, selector, h("button", { class: "boton primario", type: "submit" }, ico("buscar"), "Buscar")));
  if (!q) {
    lienzo.append(vacio("Escribe qué buscas", "Por ejemplo: “normalización tercera forma”, “fecha del parcial”, “cómo se calcula el VPN”."));
    return { montado: () => campo.focus() };
  }
  const [res, dentro, mats] = await Promise.all([
    api("/buscar", { params: { q, materia, limite: 12 } }),
    api("/buscar/materiales", { params: { q, materia, limite: 10 } }).catch(() => []),
    api("/materiales", { params: { q, materia, limite: 8 } }).catch(() => [])]);
  lienzo.append(seccion(`En clase · ${res.length}`, null, res.length
    ? h("div", { class: "lista" }, res.map((x) => h("a", { class: "item", href: `#/clase/${x.sesion_clase_id}?t=${x.inicio_seg || 0}`,
      style: { alignItems: "flex-start", color: "inherit", textDecoration: "none" } },
    h("span", { class: "franja", color: estado.porCodigo[x.codigo]?.color }),
    h("div", { class: "crece" },
      h("div", { class: "meta fila envuelve", style: { gap: "6px" } }, chipMateria(x.codigo, estado.porCodigo[x.codigo]?.color),
        diaLargo(x.fecha), x.inicio_seg != null ? `· minuto ${reloj(x.inicio_seg)}` : null),
      h("div", { style: { marginTop: "4px" } }, resaltar(x.texto.length > 420 ? x.texto.slice(0, 420) + "…" : x.texto, q))))))
    : vacio("No apareció en ninguna clase", "Prueba con otras palabras, o pregúntale al agente.")));
  if (dentro.length) lienzo.append(seccion(`En tus materiales · ${dentro.length}`, null,
    h("div", { class: "lista" }, dentro.map((x) => h("a", { class: "item", target: "_blank", rel: "noopener noreferrer",
      // En un PDF, el navegador abre directo en la página.
      href: archivoDe(x.material_id, !VISIBLES.has(x.extension)) + (x.extension === "pdf" && x.pagina ? `#page=${x.pagina}` : ""),
      style: { alignItems: "flex-start", color: "inherit", textDecoration: "none" } },
    h("span", { class: "franja", color: estado.porCodigo[x.codigo]?.color }),
    h("div", { class: "crece" },
      h("div", { class: "meta fila envuelve", style: { gap: "6px" } },
        x.codigo ? chipMateria(x.codigo, estado.porCodigo[x.codigo]?.color) : null, x.titulo,
        x.pagina != null ? `· ${UNIDAD[x.extension] || "página"} ${x.pagina}` : null),
      h("div", { style: { marginTop: "4px" } }, resaltar(x.texto.length > 420 ? x.texto.slice(0, 420) + "…" : x.texto, q))))))));
  if (mats.length) lienzo.append(seccion(`Archivos con ese nombre · ${mats.length}`, null, h("div", { class: "rejilla", style: { gap: "2px 14px" } }, mats.map(enlaceArchivo))));
}
