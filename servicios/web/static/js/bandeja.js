// =============================================================
// Bandeja: lo que la ingesta detecto en las clases (tareas, fechas,
// eventos) y espera tu visto bueno. Nada entra a la agenda solo:
// aceptar llama a la funcion aceptar_propuestas de la base.
// =============================================================

import {
  h, api, enviar, botonAccion, chipMateria, vacio, seccion, diaCorto, reloj, avisar, cambio,
  estado, guardado, confirmar, formulario, haceCuanto,
} from "./nucleo.js";

async function resolver(ids, aceptar) {
  const r = await enviar(`/propuestas/${aceptar ? "aceptar" : "rechazar"}`, { ids });
  if (aceptar) {
    const res = Array.isArray(r) ? r : [];
    const mal = res.filter((x) => x && x.ok === false);
    avisar(mal.length ? `No se pudo: ${mal[0].error}` : ids.length > 1 ? `${ids.length} aceptadas: ya están en tu agenda.` : "Aceptada: ya está en tu agenda.", mal.length > 0);
  } else avisar(ids.length > 1 ? `${ids.length} descartadas.` : "Descartada.");
  cambio();
}

function fila(p) {
  const color = estado.porCodigo[p.materia]?.color;
  return h("div", { class: "item", style: { alignItems: "flex-start" } },
    h("span", { class: "franja", color }),
    h("div", { class: "crece" },
      h("div", { class: "titulo" }, p.titulo || "(sin título)"),
      h("div", { class: "meta fila envuelve", style: { gap: "6px" } },
        chipMateria(p.materia, color), h("span", { class: "chip" }, p.subtipo || p.tipo),
        p.fecha ? h("span", { class: "chip" + (p.vencida ? " alerta" : " acento") }, (p.vencida ? "ya pasó · " : "para el ") + diaCorto(p.fecha)) : h("span", { class: "chip" }, "sin fecha"),
        p.confianza != null ? h("span", { title: "Qué tan seguro estaba el modelo al detectarlo" }, `${Math.round(p.confianza * 100)}% seguro`) : null),
      p.cita_texto && h("div", { class: "cita pequeno", style: { marginTop: "6px" } }, `“${p.cita_texto}”`),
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

export async function ver(lienzo) {
  const [props, ideas] = await Promise.all([api("/propuestas"), api("/ideas")]);
  const vencidas = props.filter((p) => p.vencida), vigentes = props.filter((p) => !p.vencida);
  const filtro = guardado.leer("bandeja", "vigentes");
  const visibles = filtro === "vencidas" ? vencidas : filtro === "todas" ? props : vigentes;
  const ideasAbiertas = ideas.filter((i) => i.estado === "nueva" || i.estado === "explorando");

  lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", "Bandeja"),
      h("div", { class: "sub" }, "Tareas y fechas que el agente oyó en tus clases. Entran a la agenda solo si las aceptas.")),
    h("div", { class: "acciones" },
      vencidas.length ? botonAccion(`Descartar las ${vencidas.length} que ya pasaron`, async () => {
        if (!(await confirmar(`¿Descartar ${vencidas.length} propuestas con fecha vencida?`,
          "Son de clases viejas: la fecha que mencionó el profesor ya pasó.", "Descartarlas", true))) return;
        await enviar("/propuestas/purgar-vencidas");
        avisar("Bandeja limpia de vencidas.");
        cambio();
      }) : null)));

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

  if (ideasAbiertas.length) {
    lienzo.append(seccion(`Ideas anotadas · ${ideasAbiertas.length}`, null, h("div", { class: "tarjeta" }, h("div", { class: "lista" },
      ideasAbiertas.map((i) => h("div", { class: "item" },
        h("div", { class: "crece" }, h("div", { class: "titulo" }, i.titulo),
          h("div", { class: "meta" }, [i.descripcion, i.materia, haceCuanto(i.creado_en)].filter(Boolean).join(" · "))),
        botonAccion("Volverla tarea", () => convertirIdea(i), "chico")))))));
  }
}
