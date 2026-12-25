// =============================================================
// Sistema: que modelo esta haciendo que, preferencias, quien tiene
// sesion abierta en el panel, y el estado de la base de datos.
// =============================================================

import {
  h, api, agente, propio, enviar, botonAccion, seccion, vacio, fechaHora, haceCuanto, miles,
  tamano, avisar, confirmar, dialogo, cambio, porciento, diaCorto,
} from "./nucleo.js";
import { listaTrabajos } from "./transcripcion.js";

const tabla = (cabeceras, filas) => h("div", { class: "tabla-desliza" }, h("table", { class: "datos" },
  h("thead", h("tr", cabeceras.map((c) => (typeof c === "string" ? h("th", c) : h("th", { class: "num" }, c[0]))))),
  h("tbody", filas.map((f) => h("tr", f.map((v, i) => h("td", { class: typeof cabeceras[i] === "string" ? "" : "num" }, v)))))));

const seg = (ms) => (ms == null ? "—" : (ms / 1000).toFixed(1).replace(".", ",") + " s");

const CLASES = {
  decidir: "Entender el pedido y elegir la acción",
  redactar: "Redactar la respuesta con datos ya claros",
  sintetizar: "Responder leyendo lo dicho en clase",
  crear: "Crear palacios mentales",
};
const PROPOSITOS = { chat: "chat (antes de las rutas)", palacio: "crear palacio", extraccion: "extraer tareas y temas de una clase",
  evaluacion: "pruebas de medición", puentes: "puentes entre materias" };

function modelos(salud, porProposito, porDia) {
  if (!salud) return vacio("El agente no responde", "Revisa que el contenedor esté arriba: docker compose ps");
  return [
    h("div", { class: "rejilla" }, salud.modelos.map((m) => h("div", { class: "tarjeta" },
      h("div", { class: "fila entre" }, h("b", m.proveedor === "nube" ? "En la nube" : m.proveedor === "local" ? "En este PC" : m.proveedor),
        h("span", { class: "chip " + (m.disponible ? "ok" : "alerta") }, m.disponible ? "disponible" : "en pausa")),
      h("div", { class: "mono pequeno", style: { margin: "4px 0" } }, m.modelo),
      h("div", { class: "pequeno suave" }, m.presupuesto_diario
        ? `${m.usadas_hoy} de ${m.presupuesto_diario} peticiones de hoy`
        : `${m.usadas_hoy} peticiones hoy · sin tope`),
      m.presupuesto_diario ? h("div", { class: "barra", style: { marginTop: "6px" } }, h("i", { style: { width: Math.min(100, (m.usadas_hoy / m.presupuesto_diario) * 100) + "%" } })) : null,
      !m.disponible && m.motivo ? h("div", { class: "pequeno", style: { color: "var(--alerta)", marginTop: "6px" } }, m.motivo) : null))),
    !salud.llm_configurado ? h("p", { class: "chip alerta" }, "No hay ningún modelo configurado (LLM_CADENA en .env): solo funcionan los comandos con /") : null,
    h("h3", { style: { margin: "18px 0 6px" } }, "Quién hace qué"),
    h("p", { class: "suave pequeno" }, "Cada paso de una conversación va al modelo que mejor lo hace; si ese no puede, sigue con el siguiente."),
    tabla(["Clase de trabajo", "Ruta"], Object.entries(salud.rutas || {}).map(([c, ruta]) =>
      [h("div", h("b", c), h("div", { class: "pequeno suave" }, CLASES[c] || "")), h("span", { class: "mono" }, ruta.join("  →  "))])),
    h("div", { class: "fila envuelve pequeno suave", style: { gap: "6px", marginTop: "10px" } },
      h("span", { class: "chip " + (salud.redaccion_directa ? "ok" : "") }, salud.redaccion_directa ? "Confirmaciones sin modelo: sí" : "Confirmaciones sin modelo: no"),
      h("span", { class: "chip " + (salud.carrera_seg ? "ok" : "") }, salud.carrera_seg ? `Carrera: el segundo modelo arranca a los ${salud.carrera_seg} s` : "Sin carrera entre modelos")),
    h("h3", { style: { margin: "18px 0 6px" } }, "Uso por tipo de trabajo · 7 días"),
    porProposito.length ? tabla(["Trabajo", "Modelo", ["Llamadas"], ["Falló"], ["Mediana"], ["Lento (p90)"], ["Tokens"]],
      porProposito.map((u) => [PROPOSITOS[u.proposito] || u.proposito, h("span", { class: "mono pequeno" }, `${u.proveedor} · ${u.modelo}`),
        miles(u.peticiones), u.peticiones - u.exitosas || "", seg(u.ms_mediana), seg(u.ms_p90), miles(Number(u.tokens_entrada) + Number(u.tokens_salida))]))
      : h("p", { class: "suave" }, "Sin llamadas a modelos en los últimos 7 días."),
    h("h3", { style: { margin: "18px 0 6px" } }, "Uso por día"),
    tabla(["Día", "Modelo", ["Llamadas"], ["Sin cuota"], ["Errores"], ["Promedio"], ["Tokens"]],
      porDia.map((u) => [diaCorto(u.dia), h("span", { class: "mono pequeno" }, `${u.proveedor} · ${u.modelo}`), miles(u.peticiones),
        u.sin_cuota || "", u.errores || "", seg(u.ms_promedio), miles(Number(u.tokens_entrada) + Number(u.tokens_salida))])),
  ];
}

const PREFS = [
  ["estudio_desde", "Estudio desde", "time"], ["estudio_hasta", "Estudio hasta", "time"],
  ["bloque_min", "Bloque mínimo (min)", "number"], ["bloque_max", "Bloque máximo (min)", "number"],
  ["descanso_min", "Descanso entre bloques (min)", "number"], ["max_min_dia", "Tope de estudio al día (min)", "number"],
  ["tarjetas_nuevas_dia", "Tarjetas nuevas por día", "number"],
  ["nota_minima", "Nota para pasar (0 a 5)", "text"], ["nota_meta", "Tu meta de nota (0 a 5)", "text"],
];

function preferencias(p) {
  const campos = {};
  const form = h("div", { class: "rejilla", style: { gridTemplateColumns: "repeat(auto-fill, minmax(200px, 1fr))", gap: "4px 14px" } },
    PREFS.map(([k, rotulo, tipo]) => {
      campos[k] = h("input", { class: "campo", type: tipo, value: p[k] ?? "" });
      return h("div", h("label", { class: "rotulo" }, rotulo), campos[k]);
    }));
  return h("div", { class: "tarjeta" },
    h("p", { class: "suave pequeno" }, "Con esto trabaja el planificador (cuándo y cuánto te agenda) el repaso (cuántas tarjetas nuevas por día) y el cálculo de tus notas."),
    form,
    h("div", { style: { marginTop: "14px" } }, botonAccion("Guardar preferencias", async () => {
      let n = 0;
      for (const [k] of PREFS) {
        const v = campos[k].value.trim();
        if (v && String(p[k]) !== v) {
          await enviar(`/preferencias/${k}`, { valor: v }, "PUT");
          n++;
        }
      }
      avisar(n ? "Preferencias guardadas." : "No cambiaste nada.");
      if (n) cambio();
    }, "primario")));
}

function seguridad(s) {
  const cerrar = (id) => async () => {
    await propio("/auth/revocar", { metodo: "POST", cuerpo: id ? { id } : {} });
    avisar(id ? "Sesión cerrada en ese dispositivo." : "Cerré todas las demás sesiones.");
    cambio();
  };
  const dispositivo = (ua) => {
    if (!ua) return "desconocido";
    const so = /Android/.test(ua) ? "Android" : /iPhone|iPad/.test(ua) ? "iOS" : /Windows/.test(ua) ? "Windows" : /Mac OS/.test(ua) ? "macOS" : /Linux/.test(ua) ? "Linux" : "";
    const nav = /Edg\//.test(ua) ? "Edge" : /Chrome\//.test(ua) ? "Chrome" : /Firefox\//.test(ua) ? "Firefox" : /Safari\//.test(ua) ? "Safari" : ua.slice(0, 24);
    return [nav, so].filter(Boolean).join(" · ");
  };
  const fallidos = s.intentos.filter((i) => !i.exito).length;
  return [
    h("p", { class: "suave pequeno" }, {
      https: "Estás entrando por una conexión cifrada (https). Solo quien tenga la clave puede abrir el panel; la clave no se guarda en la base, y de cada sesión solo se guarda una huella.",
      tailscale: "Estás entrando por Tailscale: solo tus dispositivos llegan hasta aquí y la conexión va cifrada, aunque el navegador diga que no es segura porque la dirección empieza por http.",
      local: "Estás entrando desde este mismo PC (http local). Desde internet el túnel cifra la conexión.",
    }[s.via]),
    h("h3", { style: { margin: "10px 0 6px" } }, `Dispositivos con sesión abierta · ${s.sesiones.length}`),
    tabla(["Dispositivo", "Dirección", "Último uso", "Vence", ""], s.sesiones.map((x) => [
      h("span", dispositivo(x.dispositivo), x.actual ? h("span", { class: "chip ok", style: { marginLeft: "6px" } }, "este") : null),
      h("span", { class: "mono pequeno" }, x.ip || "—"), haceCuanto(x.ultimo_uso), diaCorto(x.expira_en),
      x.actual ? "" : botonAccion("Cerrar", cerrar(x.id), "chico peligro")])),
    s.sesiones.length > 1 ? h("div", { style: { marginTop: "8px" } }, botonAccion("Cerrar todas las demás", cerrar(null), "chico")) : null,
    h("h3", { style: { margin: "18px 0 6px" } }, "Últimos intentos de entrada"),
    h("p", { class: "suave pequeno" }, fallidos
      ? `${fallidos} fallidos entre los últimos ${s.intentos.length}. Tras 5 fallos desde una misma dirección, esa dirección queda bloqueada 15 minutos.`
      : "Sin intentos fallidos recientes. Tras 5 fallos desde una misma dirección, esa dirección queda bloqueada 15 minutos."),
    tabla(["Cuándo", "Dirección", "Dispositivo", "Resultado"], s.intentos.map((i) => [fechaHora(i.fecha),
      h("span", { class: "mono pequeno" }, i.ip || "—"), dispositivo(i.dispositivo),
      h("span", { class: "chip " + (i.exito ? "ok" : "alerta") }, i.exito ? "entró" : "clave incorrecta")])),
  ];
}

function brightspace(b) {
  if (!b.conectado) {
    return h("p", { class: "suave" }, "Sin conectar. Con el enlace de tu calendario en ", h("span", { class: "mono" }, "BRIGHTSPACE_ICAL"),
      " (archivo .env), las entregas llegan solas a la bandeja. Los pasos están en GUIA.md.");
  }
  return h("div", { class: "fila envuelve", style: { gap: "6px 12px" } },
    h("span", { class: "chip " + (b.error ? "alerta" : "ok") }, b.error ? "no se pudo leer" : "al día"),
    b.error ? h("span", b.error) : h("span", `${b.entregas} actividades${b.resto.length ? `, ${b.resto.length} sin reconocer` : ""}`),
    h("span", { class: "pequeno suave" }, `Leído ${haceCuanto(b.leido_en)}${b.error && b.bien_en ? `; la última vez que funcionó, ${haceCuanto(b.bien_en)}` : ""}`));
}

function base(semestre, ingesta, tablas, cache) {
  const total = tablas.reduce((s, t) => s + Number(t.bytes_total), 0);
  return [
    h("div", { class: "rejilla fichas" },
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, tamano(total)), h("div", { class: "rotulo" }, "en PostgreSQL"),
        h("div", { class: "nota" }, `${tablas.length} tablas`)),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, miles(ingesta.reduce((s, i) => s + Number(i.sesiones), 0))), h("div", { class: "rotulo" }, "clases ingeridas"),
        h("div", { class: "nota" }, `${miles(ingesta.reduce((s, i) => s + Number(i.palabras || 0), 0))} palabras`)),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, miles(ingesta.reduce((s, i) => s + Number(i.chunks || 0), 0))), h("div", { class: "rotulo" }, "fragmentos con vector"),
        h("div", { class: "nota" }, "búsqueda por significado (pgvector)")),
      h("div", { class: "tarjeta ficha" }, h("div", { class: "numero" }, porciento(cache?.tasa_de_acierto)), h("div", { class: "rotulo" }, "consultas servidas de caché"),
        h("div", { class: "nota" }, cache ? `${cache.aciertos} de ${cache.consultas} búsquedas` : ""))),
    semestre ? h("p", { class: "suave", style: { marginTop: "12px" } }, `Semestre activo: ${semestre.nombre} · ${diaCorto(semestre.fecha_inicio)} a ${diaCorto(semestre.fecha_fin)}`) : null,
    h("h3", { style: { margin: "14px 0 6px" } }, "Clases por materia"),
    tabla(["Materia", ["Clases"], ["Transcritas"], ["Pendientes"], ["Palabras"], ["Fragmentos"]],
      ingesta.map((i) => [`${i.codigo} · ${i.materia}`, i.sesiones, i.transcritas, i.pendientes || "", miles(i.palabras), miles(i.chunks)])),
    h("h3", { style: { margin: "18px 0 6px" } }, "Tablas más grandes"),
    tabla(["Tabla", ["Filas"], ["Datos"], ["Índices"], ["Total"]],
      tablas.slice(0, 10).map((t) => [h("span", { class: "mono pequeno" }, t.tabla), miles(t.filas_aprox), tamano(Number(t.bytes_tabla)), tamano(Number(t.bytes_indices)), tamano(Number(t.bytes_total))])),
    h("div", { style: { marginTop: "14px" } }, botonAccion("Correr mantenimiento", async () => {
      if (!(await confirmar("¿Correr el mantenimiento ahora?", "Refresca las vistas materializadas, limpia cachés y sesiones vencidas y actualiza estadísticas (procedimiento sp_mantenimiento). Tarda unos segundos."))) return;
      const r = await enviar("/mantenimiento");
      await dialogo({ titulo: "Mantenimiento terminado", cuerpo: h("div", { class: "lista" }, (r.mensajes || []).map((m) => h("div", { class: "item pequeno" }, m))) });
      cambio();
    })),
  ];
}

export async function ver(lienzo) {
  const suave = (p, omision) => p.catch(() => omision);
  const [salud, porProposito, porDia, prefs, seguro, semestre, ingesta, tablas, cache, auditoria, transcripciones, bs] = await Promise.all([
    suave(agente("/salud"), null), suave(api("/llm/uso/proposito", { params: { dias: 7 } }), []),
    suave(api("/llm/uso", { params: { dias: 7 } }), []), api("/preferencias"), propio("/auth/seguridad"),
    suave(api("/semestres/activo"), null), api("/ingesta"), api("/rendimiento/tablas"),
    suave(api("/rendimiento/cache"), null), api("/auditoria", { params: { limite: 25 } }),
    suave(api("/transcripciones/trabajos", { params: { limite: 10 } }), null), suave(api("/brightspace"), {})]);

  lienzo.append(
    h("div", { class: "cabecera" }, h("div", h("h1", "Sistema"),
      h("div", { class: "sub" }, "Todo corre en este PC, en Docker: la base, la API, el agente y este panel."))),
    seccion("Modelos de lenguaje", null, h("div", { class: "tarjeta" }, modelos(salud, porProposito, porDia))),
    seccion("Preferencias", null, preferencias(prefs)),
    seccion("Acceso al panel", null, h("div", { class: "tarjeta" }, seguridad(seguro))),
    seccion("Entregas de Brightspace", null, h("div", { class: "tarjeta" }, brightspace(bs))),
    seccion("Base de datos", null, h("div", { class: "tarjeta" }, base(semestre, ingesta, tablas, cache))),
    seccion("Transcripciones con Whisper", null, h("div", { class: "tarjeta" }, listaTrabajos(transcripciones))),
    seccion("Bitácora de cambios", null, h("div", { class: "tarjeta" },
      h("p", { class: "suave pequeno" }, "Cada cambio en las tablas importantes lo anota un trigger. La aplicación puede leer la bitácora, no modificarla."),
      tabla(["Cuándo", "Tabla", "Operación", "Rol", "Registro"], auditoria.map((a) => [fechaHora(a.fecha),
        h("span", { class: "mono pequeno" }, a.tabla),
        h("span", { class: "chip " + ({ INSERT: "ok", DELETE: "alerta", UPDATE: "aviso" }[a.operacion] || "") }, a.operacion),
        a.usuario, h("span", { class: "pequeno suave" }, a.registro || (a.registro_id || "").slice(0, 8))])))));
}
