// =============================================================
// Transcripcion desde el panel: pedirle a Whisper que transcriba la
// grabacion de una clase y seguir su avance.
//
// El pedido deja un trabajo en la cola de la base; el servicio
// "transcriptor" (faster-whisper en la GPU del PC) lo toma, avisa su
// avance y al terminar la API guarda el texto como la transcripcion de
// la clase (servicios/api/rutas_transcripcion.py).
// =============================================================

import {
  h, ico, api, enviar, boton, botonAccion, subirArchivo, formulario, confirmar, avisar, cambio,
  recargarVista, diaCorto, haceCuanto, minTexto, miles, tamano, chipMateria,
} from "./nucleo.js";

const COMANDO = "docker compose --profile transcripcion up -d";
const enCurso = (t) => t && (t.estado === "pendiente" || t.estado === "procesando");
const esVideo = (f) => (f.type || "").startsWith("video/") || /\.(mp4|mkv|webm|mov)$/i.test(f.name);

// Pide la transcripcion y avisa. materialId vacio = la grabacion de la clase.
export async function pedirTranscripcion(claseId, materialId = null) {
  const r = await enviar(`/clases/${claseId}/transcribir`, materialId ? { material_id: materialId } : {});
  avisar(r.transcriptor?.activo ? r.mensaje
    : `${r.mensaje} El transcriptor está apagado: empieza cuando lo enciendas.`);
  cambio();
  return r;
}

// Confirma antes de reemplazar un texto que ya existe.
export async function transcribirClase(clase, materialId = null) {
  if (clase.palabras && !(await confirmar("¿Transcribir la grabación?",
    `Cuando Whisper termine, su texto reemplaza el que tiene la clase ahora (${miles(clase.palabras)} palabras). Mientras tanto no cambia nada.`,
    "Transcribir"))) return null;
  return pedirTranscripcion(clase.id, materialId);
}

// La clase no tiene grabacion: subirla y transcribirla de una vez.
export function formGrabacion(clase) {
  return formulario({
    titulo: "Subir la grabación",
    sub: `${clase.materia} · ${diaCorto(clase.fecha)}. Queda en la página de la clase para oírla.`,
    campos: [
      { n: "archivo", rotulo: "Audio o video de la clase", tipo: "archivo", acepta: "audio/*,video/*", requerido: true },
      { n: "transcribir", rotulo: "Transcribirla con Whisper (en este PC)", tipo: "casilla", valor: true },
    ],
    guardar: "Subir",
    al: async (v) => {
      avisar("Subiendo la grabación…");
      // La pagina de la clase reconoce su audio por el nombre: CODIGO_FECHA...
      const m = await subirArchivo("/materiales/subir", v.archivo, { nombre: v.archivo.name,
        titulo: `${clase.codigo}_${clase.fecha}_grabacion`, materia: clase.codigo,
        tipo: esVideo(v.archivo) ? "video" : "audio" });
      if (v.transcribir) await pedirTranscripcion(clase.id, m.id);
      else avisar(m.mensaje);
      return m;
    },
  });
}

// ---------- seguimiento en la pagina de una clase ----------

function restante(t) {
  if (t.estado !== "procesando" || !(t.progreso >= 0.05) || !t.segundos) return null;
  const min = (t.segundos * (1 - t.progreso)) / t.progreso / 60;
  return min < 1 ? "menos de un minuto" : `~${minTexto(Math.round(min))}`;
}

function avisoTranscriptor(t, transcriptor) {
  if (transcriptor?.activo) return null;
  return h("div", { class: "pequeno", style: { marginTop: "8px", color: "var(--aviso)" } },
    t.estado === "pendiente"
      ? ["El transcriptor está apagado. Enciéndelo en el PC con ", h("code", COMANDO), " y el trabajo empieza solo."]
      : "El transcriptor dejó de responder. Si se reinicia, retoma este trabajo donde iba la cola.");
}

// Tarjeta con el estado del ultimo trabajo de la clase. Mientras haya
// uno en curso pregunta cada pocos segundos. alTerminar(trabajo) se
// llama cuando pasa a "lista" estando la pagina abierta.
export function seguimiento(clase, inicial, { alTerminar, alPedir } = {}) {
  const caja = h("div");
  let timer = null;
  let activo = true;
  let anterior = inicial?.trabajo || null;

  const programar = () => {
    clearTimeout(timer);
    if (activo && enCurso(anterior)) timer = setTimeout(consultar, document.hidden ? 15000 : 3000);
  };

  async function consultar() {
    if (!activo) return;
    try {
      pintar(await api(`/clases/${clase.id}/transcribir`));
    } catch { /* el siguiente intento lo dira */ }
    programar();
  }

  function pintar(d) {
    const t = d?.trabajo;
    const venia = enCurso(anterior);
    anterior = t;
    if (!t || t.estado === "cancelada" || (t.estado === "lista" && !venia)) return caja.replaceChildren();
    if (t.estado === "lista") {
      caja.replaceChildren(h("div", { class: "tarjeta", style: { marginBottom: "12px" } },
        h("div", { class: "fila", style: { gap: "8px" } }, h("span", { class: "chip ok" }, ico("ok"), "Transcrita"),
          h("span", { class: "crece" }, "Whisper terminó: el texto ya está indexado y se puede buscar."),
          boton("Ver el texto", recargarVista, "chico", "recargar"))));
      alTerminar?.(t);
      return;
    }
    if (t.estado === "error") {
      caja.replaceChildren(h("div", { class: "tarjeta", style: { marginBottom: "12px", borderColor: "var(--alerta)" } },
        h("div", { class: "fila envuelve", style: { gap: "8px" } },
          h("span", { class: "chip alerta" }, "No se pudo transcribir"),
          h("span", { class: "pequeno tenue crece" }, t.terminado_en ? haceCuanto(t.terminado_en) : ""),
          botonAccion("Reintentar", async () => {
            await pedirTranscripcion(clase.id, t.material_id);
            await consultar();
            alPedir?.();
          }, "chico", "recargar")),
        h("p", { class: "pequeno", style: { marginTop: "8px" } }, t.error || "Error desconocido.")));
      return;
    }
    const pct = Math.round((t.progreso || 0) * 100);
    const quedan = restante(t);
    caja.replaceChildren(h("div", { class: "tarjeta", style: { marginBottom: "12px" } },
      h("div", { class: "fila envuelve", style: { gap: "8px" } },
        h("span", { class: "chip " + (t.estado === "procesando" ? "acento" : "aviso") }, ico("voz"),
          t.estado === "procesando" ? "Transcribiendo" : "En cola"),
        h("span", { class: "crece pequeno" }, t.estado === "procesando"
          ? (t.fase || "Trabajando…")
          : t.puesto > 1 ? `Hay ${t.puesto - 1} ${t.puesto === 2 ? "grabación" : "grabaciones"} antes que esta.` : "Es la siguiente."),
        botonAccion("Cancelar", async () => {
          avisar((await enviar(`/transcripciones/trabajos/${t.id}/cancelar`)).mensaje);
          await consultar();
        }, "chico fantasma peligro", "x")),
      t.estado === "procesando" ? h("div", { class: "fila", style: { gap: "10px", marginTop: "10px" } },
        h("div", { class: "barra crece", title: `${pct}%` }, h("i", { style: { width: pct + "%", transition: "width .6s" } })),
        h("span", { class: "pequeno mono" }, `${pct}%`)) : null,
      h("div", { class: "pequeno tenue", style: { marginTop: "6px" } }, [
        `${t.grabacion}.${t.extension || ""}`, t.tamano_bytes ? tamano(t.tamano_bytes) : null,
        t.duracion_seg ? `${minTexto(Math.round(t.duracion_seg / 60))} de audio` : null,
        quedan ? `quedan ${quedan}` : null].filter(Boolean).join(" · ")),
      avisoTranscriptor(t, d.transcriptor)));
  }

  pintar(inicial);
  programar();
  return {
    nodo: caja,
    // Despues de pedir una transcripcion desde la pagina: empezar a seguirla.
    revisar: consultar,
    parar: () => {
      activo = false;
      clearTimeout(timer);
    },
  };
}

// ---------- lista de trabajos (pantalla Sistema) ----------

const ESTADOS = {
  pendiente: ["aviso", "en cola"], procesando: ["acento", "transcribiendo"], lista: ["ok", "lista"],
  error: ["alerta", "error"], cancelada: ["", "cancelada"],
};

export function listaTrabajos(datos) {
  const { trabajos = [], transcriptor } = datos || {};
  const estadoServicio = transcriptor?.activo
    ? `Transcriptor encendido · ${transcriptor.modelo || "whisper"}${transcriptor.dispositivo ? ` en ${transcriptor.dispositivo === "cuda" ? "la GPU" : "CPU"}` : ""}.`
    : "Transcriptor apagado.";
  return [
    h("p", { class: "suave pequeno" }, estadoServicio, " ",
      transcriptor?.activo ? "En la página de cada clase, «Transcribir la grabación» la pone en la cola."
        : ["Para transcribir grabaciones desde el panel, enciéndelo en el PC: ", h("code", COMANDO), "."]),
    trabajos.length
      ? h("div", { class: "lista" }, trabajos.map((t) => {
        const [clase, texto] = ESTADOS[t.estado] || ["", t.estado];
        return h("a", { class: "item", href: `#/clase/${t.clase_id}`, style: { color: "inherit", textDecoration: "none" } },
          chipMateria(t.codigo, t.color),
          h("div", { class: "crece" },
            h("div", { class: "titulo" }, t.tema_principal || `Clase del ${diaCorto(t.fecha)}`),
            h("div", { class: "meta" }, [diaCorto(t.fecha), t.grabacion,
              t.duracion_seg ? `${minTexto(Math.round(t.duracion_seg / 60))} de audio` : null,
              t.estado === "procesando" ? `${Math.round((t.progreso || 0) * 100)}% · ${t.fase || ""}` : null,
              t.estado === "lista" && t.segundos
                ? `tardó ${t.segundos < 60 ? `${t.segundos} s` : minTexto(Math.round(t.segundos / 60))}` : null,
              t.estado === "error" ? t.error : null].filter(Boolean).join(" · "))),
          h("span", { class: "chip " + clase }, texto));
      }))
      : h("p", { class: "pequeno tenue" }, "Todavía no se ha transcrito nada desde el panel."),
  ];
}
