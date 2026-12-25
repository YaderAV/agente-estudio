// =============================================================
// Estudio: palacios mentales y repaso espaciado.
//
// Un palacio es una clase convertida en un recorrido: cada idea se
// deja como una imagen en un lugar que ya conoces (metodo de loci).
// Cada estacion trae una tarjeta, y la base decide cuando toca volver
// a verla (funcion repasar_tarjeta, algoritmo FSRS, en PL/pgSQL).
// =============================================================

import {
  h, ico, api, enviar, boton, botonAccion, chipMateria, vacio, seccion, diaCorto, cuando, porciento,
  avisar, confirmar, formulario, cambio, ir, estado, haceCuanto, recargarVista,
} from "./nucleo.js";
import { botonPalacio, generarPalacio, nuevaTarjeta, estudiarAhora, minutosGuiada, tarjetaGuiada } from "./acciones.js";
import { tarjetaPalacio } from "./cursos.js";
import { portada as portadaPractica } from "./practica.js";

const escribiendo = (e) => /^(input|textarea|select)$/i.test(e.target.tagName) || document.querySelector("dialog[open]");

// ---------- recorridos ----------

function editarRecorrido(r = null) {
  return formulario({
    titulo: r ? `Recorrido: ${r.nombre}` : "Nuevo recorrido",
    sub: "Un camino por un sitio que conozcas de memoria (tu casa, el trayecto a la universidad), siempre en el mismo orden.",
    campos: [
      { n: "nombre", rotulo: "Nombre", valor: r?.nombre, requerido: true, marcador: "Mi casa" },
      { n: "lugares", rotulo: "Lugares, uno por línea y en el orden en que los recorres", tipo: "area", filas: 11,
        valor: r?.lugares.join("\n"), requerido: true, ayuda: "Mínimo 4; lo ideal son 15 o más. Cada clase arranca más adelante en el recorrido para no repetir lugares." },
      { n: "descripcion", rotulo: "Nota (opcional)", valor: r?.descripcion },
      { n: "predeterminado", rotulo: "Usarlo en las materias que no tengan uno propio", tipo: "casilla", valor: r?.predeterminado },
    ],
    al: async (v) => {
      const cuerpo = { nombre: v.nombre, descripcion: v.descripcion, predeterminado: v.predeterminado || null,
        lugares: (v.lugares || "").split("\n").map((x) => x.trim()).filter(Boolean) };
      const res = r ? await enviar(`/recorridos/${r.id}`, cuerpo, "PUT") : await enviar("/recorridos", cuerpo);
      avisar(res.mensaje || "Recorrido guardado.");
      cambio();
    },
  });
}

async function borrarRecorrido(r) {
  if (!(await confirmar(`¿Eliminar el recorrido "${r.nombre}"?`,
    r.palacios ? `Los ${r.palacios} palacios que lo usan conservan sus lugares.` : null, "Eliminar", true))) return;
  avisar((await api(`/recorridos/${r.id}`, { metodo: "DELETE" })).mensaje);
  cambio();
}

// ---------- portada de estudio ----------

export async function inicio(lienzo) {
  const [res, practica, palacios, recorridos, temas, recientes, guiada] = await Promise.all([
    api("/tarjetas/resumen"), api("/practica"), api("/palacios"), api("/recorridos"),
    api("/temas/repasar", { params: { limite: 6 } }), api("/clases", { params: { limite: 14 } }),
    api("/guiada", { params: { minutos: minutosGuiada() } }).catch(() => null)]);
  const conPalacio = new Set(palacios.map((p) => p.sesion_clase_id));
  const sin = recientes.filter((k) => k.palabras && !conPalacio.has(k.id)).slice(0, 6);
  const nuevasHoy = Math.min(res.nuevas_disponibles, Math.max(res.cupo_nuevas - res.nuevas_hoy, 0));

  lienzo.append(
    h("div", { class: "cabecera" },
      h("div", h("h1", "Estudio"), h("div", { class: "sub" }, "Palacios mentales de tus clases y repaso espaciado de lo que vas memorizando.")),
      h("div", { class: "acciones" }, boton("Tarjeta", () => nuevaTarjeta(), "", "mas"),
        h("a", { class: "boton", href: "#/estudio/repaso" }, ico("estudio"), res.pendientes ? `Repasar ${res.pendientes}` : "Repasar"))));
  if (guiada) lienzo.append(tarjetaGuiada(guiada) || "");
  lienzo.append(
    h("div", { class: "rejilla fichas" },
      h("a", { class: "tarjeta ficha clic" + (res.pendientes ? " llama" : ""), href: "#/estudio/repaso", style: { color: "inherit", textDecoration: "none" } },
        h("div", { class: "numero" }, res.pendientes), h("div", { class: "rotulo" }, "para repasar hoy"),
        h("div", { class: "nota" }, `${res.por_repasar} repasos · ${nuevasHoy} nuevas`)),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, porciento(res.retencion)), h("div", { class: "rotulo" }, "recuerdo estimado"),
        h("div", { class: "nota" }, "de las tarjetas que ya viste")),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, `${res.vistas}/${res.total}`), h("div", { class: "rotulo" }, "tarjetas vistas"),
        h("div", { class: "nota" }, `${res.nuevas_hoy} de ${res.cupo_nuevas} nuevas hoy`)),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, palacios.length), h("div", { class: "rotulo" }, "palacios"),
        h("div", { class: "nota" }, `${res.repasos_hoy} repasos hechos hoy`))));

  lienzo.append(portadaPractica(practica));

  if (!palacios.length) {
    lienzo.append(h("div", { class: "tarjeta", style: { marginTop: "18px" } }, h("h3", "Cómo funciona"),
      h("ol", { style: { margin: "8px 0 0", paddingLeft: "20px", lineHeight: 1.7 } },
        h("li", h("b", "Crea el palacio de una clase. "), "El agente lee la transcripción y deja cada idea importante como una imagen exagerada en un lugar de tu recorrido."),
        h("li", h("b", "Recórrelo. "), "Camina mentalmente por los lugares y mira qué dejaste en cada uno. Ajusta las imágenes a tu gusto: las tuyas se recuerdan mejor."),
        h("li", h("b", "Repasa cuando el panel te avise. "), "Cada estación tiene una tarjeta; según cómo te vaya, la base calcula cuándo volver a preguntártela."))));
  }

  lienzo.append(seccion(`Palacios · ${palacios.length}`, null, palacios.length
    ? h("div", { class: "rejilla" }, palacios.map(tarjetaPalacio))
    : vacio("Todavía no hay palacios", "Empieza por una de las clases de abajo.")));

  if (sin.length) {
    lienzo.append(seccion("Clases recientes sin palacio", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" },
      sin.map((k) => h("div", { class: "item" },
        h("span", { class: "franja", color: estado.porCodigo[k.codigo]?.color }),
        h("div", { class: "crece" }, h("a", { class: "titulo", href: `#/clase/${k.id}`, style: { color: "var(--texto)" } }, k.tema_principal || "Clase"),
          h("div", { class: "meta" }, `${k.materia} · ${diaCorto(k.fecha)}`)),
        botonPalacio(k.id)))))));
  }

  lienzo.append(seccion("Recorridos", boton("Nuevo recorrido", () => editarRecorrido(), "chico", "mas"),
    h("div", { class: "rejilla" }, recorridos.map((r) => h("div", { class: "tarjeta" },
      h("div", { class: "fila entre" }, h("b", r.nombre),
        h("span", { class: "fila", style: { gap: "2px" } },
          boton("", () => editarRecorrido(r), "chico fantasma", "editar"),
          botonAccion("", () => borrarRecorrido(r), "chico fantasma", "borrar"))),
      h("div", { class: "fila envuelve", style: { gap: "5px", margin: "4px 0 8px" } },
        r.predeterminado ? h("span", { class: "chip acento" }, "predeterminado") : null,
        h("span", { class: "chip" }, `${r.lugares.length} lugares`),
        r.palacios ? h("span", { class: "chip" }, `${r.palacios} palacios`) : null,
        (r.materias || []).map((m) => chipMateria(m, estado.porCodigo[m]?.color))),
      h("div", { class: "pequeno suave" }, r.lugares.slice(0, 6).join(" → ") + (r.lugares.length > 6 ? " → …" : "")))))));

  if (temas.length) {
    lienzo.append(seccion("Temas que llevan más tiempo sin tocar", null, h("div", { class: "tarjeta" }, h("div", { class: "lista" },
      temas.map((t) => h("div", { class: "item" },
        h("span", { class: "franja", color: estado.porCodigo[t.codigo]?.color }),
        h("div", { class: "crece" }, h("div", { class: "titulo" }, t.tema),
          h("div", { class: "meta" }, `${t.materia} · ${Math.round(t.dias_sin_contacto)} días sin verlo`)),
        botonAccion("Estudiar ahora", () => estudiarAhora({ tema_id: t.id }), "chico", "play")))))));
  }
}

// ---------- repaso de tarjetas ----------

// Dentro de otra pantalla (r.seguir, guiada.js) va sin cabecera, y al
// terminar la llama a ella.
export async function repaso(lienzo, r) {
  const params = { materia: r.q.get("materia"), palacio: r.q.get("palacio"), limite: r.limite || 40 };
  const cola = await api("/tarjetas/cola", { params });
  const total = cola.length;
  const notas = { 1: 0, 2: 0, 3: 0, 4: 0 };
  const inicio = Date.now();
  let hechas = 0, mostrada = false, desde = Date.now(), ocupado = false;
  const caja = h("div", { class: "repaso" });

  if (!r.seguir) lienzo.append(h("div", { class: "cabecera" },
    h("div", h("h1", "Repaso"), h("div", { class: "sub" }, params.palacio ? "Tarjetas de un palacio" : params.materia ? `Solo ${params.materia}` : "Lo que toca hoy, de todas las materias")),
    h("div", { class: "acciones" }, h("a", { class: "boton fantasma", href: "#/estudio" }, ico("x"), "Salir"))));
  lienzo.append(caja);

  async function calificar(nota) {
    if (ocupado || !mostrada || !cola.length) return;
    ocupado = true;
    const t = cola[0];
    try {
      const res = await enviar(`/tarjetas/${t.id}/repasar`, { calificacion: nota, duracion_ms: Math.min(Date.now() - desde, 600000) });
      notas[nota]++;
      cola.shift();
      if (nota === 1) cola.push(t);        // "otra vez": vuelve al final de esta misma ronda
      else hechas++;
      avisar(res.mensaje);
    } catch (e) {
      avisar(e.message, true);
    }
    ocupado = false;
    mostrada = false;
    desde = Date.now();
    pintar();
  }

  function editar(t) {
    formulario({ titulo: "Editar tarjeta", campos: [
      { n: "frente", rotulo: "Pregunta", tipo: "area", filas: 2, valor: t.frente, requerido: true },
      { n: "reverso", rotulo: "Respuesta", tipo: "area", filas: 3, valor: t.reverso, requerido: true }],
    extra: [{ texto: "Suspender", clase: "fantasma peligro", al: async () => {
      await enviar(`/tarjetas/${t.id}`, { suspendida: true }, "PATCH");
      cola.shift();
      avisar("Tarjeta suspendida: no vuelve a salir.");
      pintar();
    } }],
    al: async (v) => {
      await enviar(`/tarjetas/${t.id}`, v, "PATCH");
      Object.assign(t, v);
      pintar();
    } });
  }

  function pintar() {
    if (!cola.length && r.seguir) return r.seguir();
    if (!cola.length) {
      const min = Math.max(1, Math.round((Date.now() - inicio) / 60000));
      caja.replaceChildren(h("div", { class: "naipe", style: { textAlign: "center", justifyItems: "center" } },
        total
          ? [h("div", { class: "pregunta" }, "Repaso terminado"),
            h("p", { class: "suave" }, `${hechas} tarjetas en ${min} min · ${notas[1]} para repetir, ${notas[2]} difíciles, ${notas[3]} bien, ${notas[4]} fáciles.`),
            h("p", { class: "pequeno tenue" }, "La base ya programó cuándo vuelve cada una.")]
          : [h("div", { class: "pregunta" }, "Nada para repasar ahora"),
            h("p", { class: "suave" }, "No hay repasos vencidos ni tarjetas nuevas dentro del cupo de hoy. Crea el palacio de otra clase o vuelve mañana.")],
        h("div", { class: "fila" }, h("a", { class: "boton primario", href: "#/estudio" }, "Volver a Estudio"),
          total ? boton("Otra ronda", recargarVista) : null)));
      if (total) cambio();
      return;
    }
    const t = cola[0];
    caja.replaceChildren(
      h("div", { class: "fila entre pequeno suave", style: { marginBottom: "8px" } },
        h("span", `${hechas} de ${total}` + (cola.length > total - hechas ? ` · ${cola.length - (total - hechas)} para repetir` : "")),
        h("span", t.reps ? `vista ${t.reps} ${t.reps === 1 ? "vez" : "veces"}` : "nueva")),
      h("div", { class: "barra", style: { marginBottom: "12px" } }, h("i", { style: { width: (total ? hechas / total : 0) * 100 + "%" } })),
      h("div", { class: "naipe", color: t.color || "var(--acento)" },
        h("div", { class: "fila envuelve", style: { gap: "6px" } }, chipMateria(t.codigo, t.color),
          t.tema ? h("span", { class: "chip" }, t.tema) : null,
          h("span", { class: "crece" }), boton("", () => editar(t), "chico fantasma", "editar")),
        t.lugar ? h("div", { class: "pequeno", style: { textTransform: "uppercase", letterSpacing: ".07em", fontWeight: 700, color: "var(--suave)" } }, "Lugar: " + t.lugar) : null,
        h("div", { class: "pregunta" }, t.frente),
        mostrada ? [
          h("div", { class: "respuesta", style: { whiteSpace: "pre-line" } }, t.reverso),
          t.imagen ? h("div", { class: "estacion" }, h("div", { class: "imagen" }, t.imagen)) : null,
          t.explicacion && t.explicacion !== t.reverso ? h("div", { class: "suave pequeno" }, t.explicacion) : null,
        ] : null),
      mostrada
        ? h("div", { class: "notas" },
          [[1, "Otra vez", "no la sabía"], [2, "Difícil", "con esfuerzo"], [3, "Bien", "la recordé"], [4, "Fácil", "al instante"]].map(([n, t1, t2]) =>
            h("button", { class: `boton n${n}`, type: "button", onclick: () => calificar(n) }, h("span", t1), h("small", t2, h("span", { class: "con-teclado" }, ` · ${n}`)))))
        : h("button", { class: "boton primario", type: "button", style: { width: "100%", marginTop: "14px", padding: "12px" },
          onclick: () => { mostrada = true; pintar(); } }, "Mostrar respuesta", h("small", { class: "con-teclado", style: { opacity: ".7", fontWeight: 400 } }, " · espacio")));
  }

  const tecla = (e) => {
    if (escribiendo(e) || !cola.length) return;
    if (!mostrada && (e.key === " " || e.key === "Enter")) {
      e.preventDefault();
      mostrada = true;
      pintar();
    } else if (mostrada && "1234".includes(e.key)) calificar(Number(e.key));
  };
  document.addEventListener("keydown", tecla);
  pintar();
  return { fijo: true, salir: () => document.removeEventListener("keydown", tecla) };
}

// ---------- un palacio ----------

function editarEstacion(e) {
  return formulario({
    titulo: `Estación ${e.orden}`, sub: "Cambia la imagen por una que a ti te resulte imposible de olvidar.",
    campos: [
      { n: "lugar", rotulo: "Lugar", valor: e.lugar, requerido: true },
      { n: "concepto", rotulo: "Idea que se guarda aquí", valor: e.concepto, requerido: true },
      { n: "imagen", rotulo: "Imagen (lo que ves en ese lugar)", tipo: "area", filas: 4, valor: e.imagen, requerido: true },
      { n: "explicacion", rotulo: "Qué significa", tipo: "area", filas: 3, valor: e.explicacion },
    ],
    al: async (v) => {
      avisar((await enviar(`/palacios/estaciones/${e.id}`, v, "PATCH")).mensaje);
      cambio();
    },
  });
}

function paseo(p, caja) {
  let i = 0, visto = false;
  const n = p.estaciones.length;
  function pintar() {
    if (i >= n) {
      caja.replaceChildren(h("div", { class: "tarjeta", color: p.color, style: { textAlign: "center", justifyItems: "center" } },
        h("div", { class: "lugar-grande" }, "Recorrido completo"),
        h("p", { class: "suave" }, "Ahora comprueba cuánto quedó: repasa las tarjetas de este palacio."),
        h("div", { class: "fila" }, boton("Otra vuelta", () => { i = 0; visto = false; pintar(); }),
          h("a", { class: "boton primario", href: `#/estudio/repaso?palacio=${p.id}` }, ico("estudio"), "Repasar tarjetas"))));
      return;
    }
    const e = p.estaciones[i];
    caja.replaceChildren(
      h("div", { class: "progreso" }, p.estaciones.map((_, k) => h("i", { class: k <= i ? "ya" : "" }))),
      h("div", { class: "tarjeta", color: p.color },
        h("div", { class: "pequeno suave" }, `Estación ${i + 1} de ${n}`),
        h("div", { class: "lugar-grande" }, e.lugar),
        visto ? [
          h("div", { class: "estacion" }, h("div", { class: "concepto" }, e.concepto), h("div", { class: "imagen" }, e.imagen),
            e.explicacion ? h("div", { class: "explicacion" }, e.explicacion) : null),
        ] : h("p", { class: "suave" }, "Párate mentalmente aquí. ¿Qué imagen dejaste en este lugar y qué idea guarda?")),
      h("div", { class: "fila entre", style: { marginTop: "14px" } },
        boton("Anterior", () => { if (i > 0) { i--; visto = true; pintar(); } }, i ? "" : "oculto", "izq"),
        h("span", { class: "crece" }),
        visto ? boton(i === n - 1 ? "Terminar" : "Siguiente", () => { i++; visto = false; pintar(); }, "primario")
          : boton("Ver qué hay aquí", () => { visto = true; pintar(); }, "primario", "ojo")));
  }
  const tecla = (ev) => {
    if (escribiendo(ev)) return;
    if (ev.key === "ArrowRight" || ev.key === " " || ev.key === "Enter") {
      ev.preventDefault();
      if (i >= n) return;
      if (visto) { i++; visto = false; } else visto = true;
      pintar();
    } else if (ev.key === "ArrowLeft" && i > 0) {
      i = Math.min(i, n) - 1;
      visto = true;
      pintar();
    }
  };
  document.addEventListener("keydown", tecla);
  pintar();
  return () => document.removeEventListener("keydown", tecla);
}

export async function palacio(lienzo, r) {
  const p = await api(`/palacios/${r.partes[1]}`);
  const enPaseo = r.partes[2] === "paseo";
  const pendientes = p.estaciones.filter((e) => e.tarjeta_id && (!e.reps || new Date(e.due) <= new Date())).length;

  lienzo.append(
    h("div", { class: "migas" }, h("a", { href: "#/estudio" }, "Estudio"), " / ",
      h("a", { href: `#/cursos/${p.codigo}/palacios` }, p.materia), " / Palacio"),
    h("div", { class: "cinta", color: p.color }),
    h("div", { class: "cabecera" },
      h("div", h("h1", p.titulo), h("div", { class: "sub" }, [
        p.fecha_clase ? `Clase del ${diaCorto(p.fecha_clase)}` : "Hecho a mano", `recorrido “${p.recorrido}”`,
        `${p.estaciones.length} estaciones`, p.modelo ? `generado con ${p.modelo}` : null,
        p.actualizado_en !== p.creado_en ? `editado ${haceCuanto(p.actualizado_en)}` : null].filter(Boolean).join(" · "))),
      h("div", { class: "acciones" },
        enPaseo ? h("a", { class: "boton", href: `#/palacio/${p.id}` }, ico("x"), "Salir del recorrido")
          : h("a", { class: "boton primario", href: `#/palacio/${p.id}/paseo` }, ico("play"), "Recorrer"),
        h("a", { class: "boton", href: `#/estudio/repaso?palacio=${p.id}` }, ico("estudio"), pendientes ? `Repasar ${pendientes}` : "Repasar"),
        p.sesion_clase_id ? h("a", { class: "boton fantasma", href: `#/clase/${p.sesion_clase_id}` }, "Ver la clase") : null)));

  if (enPaseo) {
    const caja = h("div", { class: "paseo" });
    lienzo.append(caja);
    return { fijo: true, salir: paseo(p, caja) };
  }

  let tapado = false;
  const ocultables = [];
  const alternar = boton("Ponerme a prueba", () => {
    tapado = !tapado;
    alternar.lastChild.textContent = tapado ? "Mostrar todo" : "Ponerme a prueba";
    for (const x of ocultables) x.classList.toggle("tapado", tapado);
  }, "chico", "ojo");

  if (p.hilo) lienzo.append(h("div", { class: "tarjeta", style: { marginBottom: "18px" } },
    h("div", { class: "pequeno suave", style: { fontWeight: 650, textTransform: "uppercase", letterSpacing: ".06em" } }, "El hilo"),
    h("p", { style: { margin: "6px 0 0", fontSize: "16px" } }, p.hilo)));

  lienzo.append(
    h("div", { class: "fila envuelve acciones", style: { marginBottom: "14px" } }, alternar,
      boton("Imprimir", () => window.print(), "chico fantasma", "imprimir"),
      p.sesion_clase_id ? botonAccion("Volver a generar", async () => {
        if (await confirmar("¿Generar de nuevo este palacio?", "Se reemplaza por uno nuevo. Las tarjetas que ya repasaste conservan su avance.", "Generar de nuevo", true)) {
          await generarPalacio(p.sesion_clase_id);
        }
      }, "chico fantasma", "recargar") : null,
      botonAccion("Eliminar", async () => {
        if (await confirmar(`¿Eliminar el palacio "${p.titulo}"?`, "También se borran sus tarjetas de repaso.", "Eliminar", true)) {
          avisar((await api(`/palacios/${p.id}`, { metodo: "DELETE" })).mensaje);
          ir("#/estudio");
        }
      }, "chico fantasma peligro", "borrar")),
    h("div", { class: "recorrido", color: p.color }, p.estaciones.map((e) => {
      const concepto = h("div", { class: "concepto" }, e.concepto);
      const imagen = h("div", { class: "imagen" }, e.imagen);
      const explicacion = e.explicacion ? h("div", { class: "explicacion" }, e.explicacion) : null;
      for (const x of [concepto, imagen, explicacion]) {
        if (!x) continue;
        ocultables.push(x);
        x.addEventListener("click", () => x.classList.remove("tapado"));
      }
      return h("div", { class: "estacion tarjeta" },
        h("div", { class: "numero" }, e.orden),
        h("div", { class: "lugar" }, e.lugar), concepto, imagen, explicacion,
        h("div", { class: "pie" },
          e.tema ? h("span", { class: "chip" }, e.tema) : null,
          e.tarjeta_id ? h("span", { class: "chip" + (e.reps ? (e.retencion >= 0.85 ? " ok" : e.retencion >= 0.6 ? " aviso" : " alerta") : "") },
            e.reps ? `recuerdo ${porciento(e.retencion)} · vuelve ${cuando(e.due, false)}` : "tarjeta nueva") : null,
          h("span", { class: "crece" }),
          boton("Editar", () => editarEstacion(e), "chico fantasma", "editar"),
          botonAccion("", async () => {
            if (await confirmar(`¿Quitar la estación ${e.orden}?`, `“${e.concepto}” y su tarjeta se eliminan; las siguientes se renumeran.`, "Quitar", true)) {
              await api(`/palacios/estaciones/${e.id}`, { metodo: "DELETE" });
              cambio();
            }
          }, "chico fantasma", "borrar")));
    })));
}
