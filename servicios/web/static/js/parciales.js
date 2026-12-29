// =============================================================
// Parciales de un curso: que temas salen mas en los viejos, como va cada
// uno, y practicar con esos mismos ejercicios. El banco lo llena la carga
// automatica con los parciales de la carpeta (db/init/26_banco_parciales.sql).
// =============================================================

import { h, ico, api, enviar, boton, botonAccion, vacio, seccion, archivoDe } from "./nucleo.js";
import { abrirQuiz, estudiarAhora } from "./acciones.js";
import { barraDominio, bloque, pctDominio } from "./programa.js";

const TEMAS = 8;                       // los demas, detras de un boton
const cuantos = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;

const practicar = (c, pedido, texto, clase = "", icono = "rayo") => botonAccion(texto, async () => {
  const r = await enviar("/practica/banco", { materia: c.codigo, ...pedido });
  if (!r.ok) throw new Error(r.error);
  abrirQuiz(r.id);
}, clase, icono);

export async function pestanaParciales(c) {
  const b = await api(`/practica/banco?materia=${encodeURIComponent(c.codigo)}`);
  const porLeer = b.por_leer ? ` ${b.por_leer === 1 ? "Queda un archivo" : `Quedan ${b.por_leer} archivos`} por leer: entran solos en las próximas cargas.` : "";
  const fallidos = b.fallidos.length ? h("p", { class: "pequeno suave" }, `No se pudo leer ${b.fallidos.map((t) => `“${t}”`).join(", ")}. Suele pasar con fotos o escaneos borrosos.`) : null;
  if (!b.ejercicios) {
    return [vacio("Sin parciales viejos", porLeer.trim()
      || "Pon en la carpeta de la materia los parciales, quices o talleres de repaso que consigas. La carga automática saca sus ejercicios, y aquí ves qué temas salen más y practicas con ellos."), fallidos];
  }
  return [
    h("div", { class: "tarjeta" },
      h("div", { class: "fila entre envuelve" },
        h("div", h("b", cuantos(b.ejercicios, "ejercicio", "ejercicios")), ` de ${cuantos(b.archivos.length, "parcial o repaso", "parciales y repasos")}`,
          h("div", { class: "pequeno suave" }, b.hechos ? `Has hecho ${b.hechos}; ${cuantos(b.sabe, "te salió bien", "te salieron bien")} la última vez.` : "Aún no has practicado con ellos.")),
        b.practicables ? practicar(c, {}, "Practicar 8", c.tarjetas_por_repasar ? "" : "primario") : null),
      h("p", { class: "pequeno suave", style: { margin: "10px 0 0" } },
        "Practicar escoge los que no has hecho y los que fallaste, con más peso a los temas que más salen y peor llevas.", porLeer)),
    b.cortes.map((k) => corte(c, k)),
    seccion("Los archivos", null, b.archivos.map((a) => archivo(c, a)), fallidos),
  ];
}

function corte(c, k) {
  const filas = k.temas.map((t) => fila(c, k, t));
  const cuerpo = h("tbody", filas.slice(0, TEMAS));
  const de = [k.examenes && cuantos(k.examenes, "parcial", "parciales"), k.repasos && cuantos(k.repasos, "repaso", "repasos")].filter(Boolean).join(" y ");
  const mas = filas.length > TEMAS ? boton(`Ver los otros ${filas.length - TEMAS}`, () => {
    cuerpo.append(...filas.slice(TEMAS));
    mas.remove();
  }, "chico fantasma") : null;
  return bloque(`parciales:${c.codigo}:${k.corte}`, true,
    [h("span", { class: "crece" }, k.corte || "Sin corte"), h("span", { class: "pequeno suave" }, de)],
    k.temas.length ? h("div", { class: "tabla-desliza" }, h("table", { class: "datos" },
      h("thead", h("tr", h("th", "Tema"), h("th", { style: { width: "130px" } }, "Parte del parcial"), h("th", "Ha salido en"),
        h("th", { style: { width: "130px" } }, "Tu dominio"), h("th"))), cuerpo))
      : h("p", { class: "suave" }, "Sus ejercicios aún no tienen tema: se buscan solos cuando haya clases cargadas."),
    h("div", { class: "fila envuelve", style: { marginTop: "10px" } },
      k.practicables ? practicar(c, { corte: k.corte }, "Practicar este corte", "chico") : null, mas));
}

function fila(c, k, t) {
  const veces = [k.examenes && `${t.examenes} de ${cuantos(k.examenes, "parcial", "parciales")}`,
    t.repasos && `${t.repasos} de ${cuantos(k.repasos, "repaso", "repasos")}`].filter(Boolean);
  return h("tr",
    h("td", { style: { fontWeight: 600 } }, t.tema),
    h("td", barraParte(t.peso, c.color), h("div", { class: "pequeno tenue" }, t.peso < 0.01 ? "menos del 1%" : `${Math.round(100 * t.peso)}%`)),
    h("td", { class: "pequeno" }, veces.map((v) => h("div", { style: { whiteSpace: "nowrap" } }, v))),
    h("td", t.dominio == null ? h("span", { class: "tenue pequeno" }, "sin tarjetas") : [barraDominio(t.dominio), h("div", { class: "pequeno tenue" }, pctDominio(t.dominio))]),
    h("td", { style: { whiteSpace: "nowrap" } },
      t.practicables ? practicar(c, { tema: t.id }, "Practicar", "chico fantasma") : null,
      botonAccion("Estudiar", () => estudiarAhora({ tema_id: t.id }), "chico fantasma", "play")));
}

const barraParte = (x, color) => h("div", { class: "barra", color }, h("i", { style: { width: `${Math.min(100, 100 * x)}%` } }));

function archivo(c, a) {
  const listos = a.ejercicios.filter((e) => e.practicable).length;
  return bloque(`parcial:${a.id}`, false,
    [h("span", { class: "crece" }, a.titulo), h("span", { class: "pequeno suave" }, `${a.clase === "examen" ? "Parcial" : "Repaso"} · ${cuantos(a.ejercicios.length, "ejercicio", "ejercicios")}`)],
    h("div", { class: "lista" }, a.ejercicios.map((e) => h("div", { class: "item" },
      h("span", { class: "chip" + (e.sabe ? " ok" : "") }, e.sabe ? "✓" : e.numero || "·"),
      h("div", { class: "crece" }, h("div", e.concepto), h("div", { class: "meta" },
        [e.tema || "sin tema", e.en_archivo ? "se hace con el archivo delante" : e.duda ? `no se practica: ${e.duda}` : null].filter(Boolean).join(" · "))),
      e.pagina ? h("a", { class: "pequeno", href: `${archivoDe(a.id)}#page=${e.pagina}`, target: "_blank", rel: "noopener" }, `pág. ${e.pagina}`) : null))),
    h("div", { class: "fila envuelve", style: { marginTop: "10px" } },
      listos ? practicar(c, { material: a.id }, listos === a.ejercicios.length ? "Hacerlo completo" : `Hacer los ${listos} que se pueden aquí`, "chico") : null,
      h("a", { class: "boton chico fantasma", href: archivoDe(a.id), target: "_blank", rel: "noopener" }, ico("archivo"), "Ver el archivo")));
}
