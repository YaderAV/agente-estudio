// =============================================================
// Bandeja: lo que se detecto en las clases (tareas, fechas, eventos) y
// lo que llega del calendario de Brightspace, en espera de tu visto
// bueno. Nada entra a la agenda solo: aceptar llama a la funcion
// aceptar_propuestas de la base.
// =============================================================

import {
  h, api, enviar, boton, botonAccion, chipMateria, vacio, seccion, diaCorto, reloj, avisar, cambio,
  estado, guardado, confirmar, formulario, haceCuanto, fechaISO, hora, md,
} from "./nucleo.js";
import { nuevaTarea } from "./acciones.js";

async function resolver(ids, aceptar) {
  const r = await enviar(`/propuestas/${aceptar ? "aceptar" : "rechazar"}`, { ids });
  if (aceptar) {
    const res = Array.isArray(r) ? r : [];
    const mal = res.filter((x) => x && x.ok === false);
    avisar(mal.length ? `No se pudo: ${mal[0].error}` : ids.length > 1 ? `${ids.length} aceptadas: ya están en tu agenda.` : "Aceptada: ya está en tu agenda.", mal.length > 0);
  } else avisar(ids.length > 1 ? `${ids.length} descartadas.` : "Descartada.");
  cambio();
}

const deBrightspace = (p) => p.payload?.origen === "brightspace";

// "vie 12 mar, 10:00": la hora solo cuando se sabe (23:59 es "ese dia").
function conHora(p) {
  const hhmm = /T(\d\d:\d\d)/.exec(p.payload?.fecha_limite || "")?.[1];
  return diaCorto(p.fecha) + (hhmm && hhmm !== "23:59" ? `, ${hhmm}` : "");
}

function fila(p) {
  const color = estado.porCodigo[p.materia]?.color, oficial = deBrightspace(p);
  return h("div", { class: "item", style: { alignItems: "flex-start" } },
    h("span", { class: "franja", color }),
    h("div", { class: "crece" },
      h("div", { class: "titulo" }, p.titulo || "(sin título)"),
      h("div", { class: "meta fila envuelve", style: { gap: "6px" } },
        chipMateria(p.materia, color), h("span", { class: "chip" }, p.subtipo || p.tipo),
        p.fecha ? h("span", { class: "chip" + (p.vencida ? " alerta" : " acento") }, (p.vencida ? "ya pasó · " : "para el ") + conHora(p)) : h("span", { class: "chip" }, "sin fecha"),
        oficial ? h("span", { class: "chip ok", title: "La fecha es la del calendario del curso" }, "Brightspace")
          : p.confianza != null ? h("span", { title: "Qué tan seguro estaba el modelo al detectarlo" }, `${Math.round(p.confianza * 100)}% seguro`) : null),
      p.cita_texto && (p.payload?.cambia ? h("div", { class: "pequeno", style: { marginTop: "6px" } }, p.cita_texto)
        : h("div", { class: "cita pequeno", style: { marginTop: "6px" } }, `“${p.cita_texto}”`)),
      oficial && p.payload.descripcion ? h("div", { class: "pequeno detalle" }, md(p.payload.descripcion)) : null,
      h("div", { class: "pequeno tenue", style: { marginTop: "3px" } },
        [p.clase_origen ? `dicho en la clase del ${diaCorto(p.clase_origen)}` : null,
          p.inicio_seg != null ? `minuto ${reloj(p.inicio_seg)}` : null].filter(Boolean).join(" · "))),
    h("div", { class: "acciones" },
      botonAccion("Descartar", () => resolver([p.id], false), "chico fantasma"),
      botonAccion("Aceptar", () => resolver([p.id], true), "chico primario", "ok")));
}

async function convertirIdea(i) {
  await formulario({
    titulo: "Convertir la idea en tarea", sub: i.titulo,
    campos: [{ n: "fecha", rotulo: "Fecha límite (opcional)", tipo: "fecha" }],
    guardar: "Convertir",
    al: async (v) => {
      avisar((await enviar(`/ideas/${i.id}/convertir`, { fecha_limite: v.fecha })).mensaje || "Convertida en tarea.");
      cambio();
    },
  });
}

// Lo que trae el calendario y no se supo de que materia es, o no parece
// una entrega: se ve para que nada se quede por fuera sin saberlo.
function sinReconocer(resto) {
  return h("details", { class: "hechas" }, h("summary", `Brightspace: ${resto.length} sin reconocer`),
    h("p", { class: "suave pequeno" }, "Vienen en el calendario, pero no supe de qué materia son o si hay que entregar algo. Si alguna te toca, anótala."),
    h("div", { class: "tarjeta" }, h("div", { class: "lista" }, resto.map((x) => h("div", { class: "item" },
      h("div", { class: "crece" }, h("div", { class: "titulo" }, x.titulo),
        h("div", { class: "meta" }, [x.fecha && diaCorto(fechaISO(x.fecha)), x.curso, x.motivo].filter(Boolean).join(" · "))),
      boton("Anotarla", () => nuevaTarea({ titulo: x.titulo, ...(x.fecha && { fecha: fechaISO(x.fecha), hora: hora(x.fecha) }) }), "chico"))))));
}

export async function ver(lienzo) {
  const [props, ideas, bs] = await Promise.all([api("/propuestas"), api("/ideas"), api("/brightspace").catch(() => ({}))]);
  const vencidas = props.filter((p) => p.vencida), vigentes = props.filter((p) => !p.vencida);
  const filtro = guardado.leer("bandeja", "vigentes");
  const visibles = filtro === "vencidas" ? vencidas : filtro === "todas" ? props : vigentes;
  const ideasAbiertas = ideas.filter((i) => i.estado === "nueva" || i.estado === "explorando");
  const oficiales = vigentes.filter((p) => deBrightspace(p) && !p.payload.cambia);

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", "Bandeja"),
      h("div", { class: "sub" }, bs.conectado ? "Lo que se oyó en tus clases y lo que llega de Brightspace. Entra a la agenda solo si lo aceptas."
        : "Tareas y fechas que el agente oyó en tus clases. Entran a la agenda solo si las aceptas.")),
    h("div", { class: "acciones" },
      oficiales.length > 1 ? botonAccion(`Aceptar las ${oficiales.length} de Brightspace`, () => resolver(oficiales.map((p) => p.id), true), "primario", "ok") : null,
      vencidas.length ? botonAccion(`Descartar las ${vencidas.length} que ya pasaron`, async () => {
        if (!(await confirmar(`¿Descartar ${vencidas.length} propuestas con fecha vencida?`,
          "Son de clases viejas: la fecha que mencionó el profesor ya pasó.", "Descartarlas", true))) return;
        await enviar("/propuestas/purgar-vencidas");
        avisar("Bandeja limpia de vencidas.");
        cambio();
      }) : null)));

  if (bs.error) {
    lienzo.append(h("div", { class: "tarjeta aviso-bs" }, h("b", "No se pudo leer Brightspace: "), `${bs.error}. `,
      h("span", { class: "suave" }, bs.bien_en ? `Lo último que hay aquí es de ${haceCuanto(bs.bien_en)}.` : "Todavía no se ha leído ninguna vez.")));
  }

  lienzo.append(h("div", { class: "pestanas" },
    [["vigentes", `Vigentes · ${vigentes.length}`], ["vencidas", `Ya pasaron · ${vencidas.length}`], ["todas", `Todas · ${props.length}`]].map(([k, t]) =>
      h("a", { class: k === filtro ? "activo" : "", href: "#/bandeja", onclick: (e) => {
        e.preventDefault();
        guardado.poner("bandeja", k);
        cambio();
      } }, t))));

  if (!visibles.length) {
    lienzo.append(vacio(filtro === "vigentes" ? "Nada por revisar" : "Nada aquí",
      "Cuando se ingiere una clase, lo que el profesor pidió (talleres, parciales, lecturas) llega a esta bandeja con la cita de lo que dijo."));
  } else {
    const porMateria = new Map();
    for (const p of visibles) {
      if (!porMateria.has(p.materia)) porMateria.set(p.materia, []);
      porMateria.get(p.materia).push(p);
    }
    for (const [codigo, ps] of porMateria) {
      lienzo.append(seccion(`${estado.porCodigo[codigo]?.materia || codigo || "Sin materia"} · ${ps.length}`, null,
        h("div", { class: "tarjeta" }, h("div", { class: "lista" }, ps.map(fila)))));
    }
  }

  if (bs.resto?.length) lienzo.append(sinReconocer(bs.resto));

  if (ideasAbiertas.length) {
    lienzo.append(seccion(`Ideas anotadas · ${ideasAbiertas.length}`, null, h("div", { class: "tarjeta" }, h("div", { class: "lista" },
      ideasAbiertas.map((i) => h("div", { class: "item" },
        h("div", { class: "crece" }, h("div", { class: "titulo" }, i.titulo),
          h("div", { class: "meta" }, [i.descripcion, i.materia, haceCuanto(i.creado_en)].filter(Boolean).join(" · "))),
        botonAccion("Volverla tarea", () => convertirIdea(i), "chico")))))));
  }
}
