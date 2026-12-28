// =============================================================
// Lee la imagen mental de una estacion y dice que objetos poner, cuantos
// y con que texto encima: "tres carros con las placas RIP, OSPF y EIGRP"
// son tres coches, cada uno con su placa.
//
// Solo busca palabras: no gasta modelo y sirve igual para un palacio nuevo
// o para una imagen que editaste a mano. Los modelos se construyen en
// servicios/web/tres/modelos.py; para sumar uno, se modela alla y aqui se
// ponen las palabras que lo nombran (sin tildes y en minuscula).
// =============================================================

const PALABRAS = {
  reloj: "reloj(es)?|despertador(es)?", cronometro: "cronometros?|temporizador(es)?", reloj_arena: "reloj(es)? de arena", calendario: "calendarios?|almanaques?|fechas?",
  billete: "billetes?|dinero|efectivo|salarios?|sueldos?|nominas?", moneda: "moneda", monedas: "monedas", alcancia: "alcancias?|huchas?|marranit[oa]s?|cerd(it)?os?", cofre: "cofres?|tesoros?|baul(es)?|cajas? fuertes?",
  cajon: "cajon(es)?|gavetas?|archivador(es)?", bolsa: "bolsas?|sacos?|costal(es)?", tarjeta: "tarjetas?", calculadora: "calculadoras?", sello: "sellos?|estampillas?", grafica: "graficas?|graficos?",
  percha: "perchas?|ganchos?", abrigo: "abrigos?|chaquetas?|camisas?|camisetas?|trajes?|uniformes?|sueter(es)?", cojin: "cojin(es)?|almohadas?", espejo: "espejos?", paraguas: "paraguas|sombrillas?", maleta: "maletas?|mochilas?|morral(es)?|equipajes?",
  persona: "personas?|empleados?|trabajador(es)?|munequit[oa]s?|munec[oa]s?|hombres?|mujer(es)?|nin[oa]s?|senor(es|as?)?|profesor(es|as?)?|estudiantes?|clientes?|invitados?|gemel[oa]s|jef[ea]s?|cajer[oa]s?|carteros?|amig[oa]s?|guardias?|policias?|vecin[oa]s?",
  obrero: "obreros?|albanil(es)?|constructor(es)?|mecanicos?", robot: "robots?|androides?", gato: "gat[oa]s?", perro: "perr[oa]s?", pulpo: "pulpos?", pez: "pez|peces|pescados?", fantasma: "fantasmas?",
  coche: "coches?|carros?|autos?|automovil(es)?|taxis?|vehiculos?", vagon: "vagon(es)?", tren: "tren(es)?|locomotoras?", camion: "camion(es)?|camionetas?", cohete: "cohetes?", barco: "barcos?|botes?|veleros?|navios?", avion: "avion(es)?",
  letrero: "letreros?|cartel(es)?|avisos?|rotulos?|vallas?|pancartas?", pizarra: "pizarras?|tableros?|formulas?|ecuacion(es)?|matriz|matrices|tablas?", hoja: "hojas?|papel(es)?|documentos?|contratos?|facturas?|recibos?|formularios?",
  libro: "libros?|cuadernos?|diccionarios?", sobre: "sobres|cartas?|correos?|mensajes?", lapiz: "lapiz|lapices|boligrafos?|esferos?",
  bloque: "bloques?", ladrillos: "ladrillos?|muros?|pared(es)?", caja_carton: "cajas?|paquetes?", escalon: "escalon(es)?|peldanos?|gradas?", escalera: "escaleras?", martillo: "martillos?|mazos?", tijeras: "tijeras?", pieza: "piezas?|rompecabezas|fichas?",
  lector: "lector(es)?( biometricos?)?( de huellas?)?|huellas?", candado: "candados?|cerraduras?|cerrojos?", llave: "llaves?", escudo: "escudos?|armaduras?",
  laptop: "laptops?|portatil(es)?|computador(es|as?)?|ordenador(es)?", telefono: "telefonos?|celular(es)?", servidor: "servidor(es)?", router: "routers?|enrutador(es)?|switch(es)?|modems?", cable: "cables?", basedatos: "bases? de datos|discos? duros?",
  bateria: "baterias?|pilas?", antena: "antenas?|satelites?", camara: "camaras?",
  pastel: "pastel(es)?|tortas?|tartas?|ponques?", comida: "comidas?|hamburguesas?|pizzas?|platos?|cenas?|almuerzos?", manzana: "manzanas?|frutas?", vaso: "vasos?|jugos?|bebidas?",
  iman: "iman(es)?", fuego: "fuegos?|llamas|hogueras?|incendios?|quemando(se)?|ardiendo", bombilla: "bombill[oa]s?|focos?|lamparas?", vidrio: "vidrios?|cristal(es)?", escuadra: "escuadras?|angulo recto( perfecto)?( de 90 grados)?|90 grados|transportador",
  balanza: "balanzas?|basculas?", lupa: "lupas?", engranaje: "engranajes?|maquinas?|maquinaria|motor(es)?", corona: "coronas?|rey|reyes|reinas?", trofeo: "trofeos?|medallas?|copas?", campana: "campanas?|timbres?", embudo: "embudos?|filtros?|colador(es)?",
  dado: "dados|dado gigante", pelota: "pelotas?|balon(es)?|bolas?", globo: "globos?", termometro: "termometros?", semaforo: "semaforos?", puente: "puentes?", arbol: "arbol(es)?", menos: "(signo|simbolo)s? menos", mas: "(signo|simbolo)s? mas", flecha: "flechas?",
  torre: "torres?|pilas? de", montana: "montanas?|cerros?|volcan(es)?",
};
export const MODELOS = Object.keys(PALABRAS);

// Los que traen donde escribir (la "etiqueta" del modelo).
export const CON_TEXTO = new Set(["reloj", "cronometro", "calendario", "alcancia", "tarjeta", "calculadora", "sello", "percha", "maleta", "coche", "vagon", "camion", "letrero", "pizarra", "hoja", "sobre",
  "caja_carton", "escalon", "pieza", "candado", "laptop", "telefono", "router", "basedatos", "iman", "escuadra", "trofeo"]);
const PARA_LEER = new Set(["letrero", "pizarra", "hoja"]);          // sin texto no dicen nada
// El modelo ya es un monton: en plural sigue siendo uno.
const YA_ES_VARIOS = new Set(["monedas", "ladrillos", "escalon", "tijeras", "paraguas", "fuego", "torre", "lector", "escuadra", "calendario", "cajon", "engranaje"]);
// Iguales entre si se confunden: cada uno sale de un color.
const COLORES = [[/^roj/, "#e4572e"], [/^azul/, "#2f86c9"], [/^verde/, "#57b35f"], [/^amarill/, "#ffc93c"], [/^negr/, "#20262b"], [/^blanc/, "#fbfaf4"], [/^naranja/, "#f09a2a"], [/^(morad|violet)/, "#7a5bd0"],
  [/^rosad/, "#f28fa8"], [/^gris/, "#8d9a96"], [/^dorad/, "#ffcf4a"], [/^platead/, "#c8d3d6"]];

const NUMEROS = { un: 1, una: 1, dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7, ocho: 8, nueve: 9, diez: 10 };
const TOPE = 6;                                                      // objetos en una estacion

// Sin tildes y del mismo largo, para que las posiciones coincidan con el original.
const plano = (t) => [...t].map((c) => c.normalize("NFD")[0].toLowerCase()).join("");
const TODAS = Object.entries(PALABRAS).map(([m, p]) => [m, new RegExp(`(?<![\\p{L}\\d])(?:${p})(?![\\p{L}\\d])`, "gu")]);

function cuantos(antes, palabra, modelo) {
  if (YA_ES_VARIOS.has(modelo)) return 1;
  if (/(fila|monton(es)?|much[oa]s|cientos|miles|llen[oa]|lluvia|pilas?) (de )?$/.test(antes)) return 4;
  const cerca = antes.split(/[.,;:()]/).pop().trim().split(/\s+/).slice(-3);
  for (const p of cerca.reverse()) {
    if (/^\d+$/.test(p) && +p > 0) return Math.min(+p, TOPE);
    if (NUMEROS[p]) return Math.min(NUMEROS[p], TOPE);
  }
  return /s$/.test(palabra) && !/^(lapiz|pez|rey)$/.test(palabra) ? 3 : 1;
}

// Los textos cortos que hay que ver: lo que va entre comillas, siglas, letras, porcentajes y cifras.
function textos(original, ocupado) {
  const out = [], tomado = [...ocupado];
  const buscar = (re, leer, citado = false) => {
    for (const m of original.matchAll(re)) {
      const i = m.index, f = i + m[0].length;
      if (tomado.some(([a, b]) => i < b && f > a)) continue;
      tomado.push([i, f]);
      out.push({ i, f, texto: leer(m), citado });
    }
  };
  buscar(/(?<![\p{L}\d])['"‘’“”«]([^'"‘’“”«»]{1,70})['"‘’“”»](?!\p{L})/gu, (m) => m[1].trim(), true);
  buscar(/\bletras? ([A-Z])\b/g, (m) => m[1]);
  buscar(/\d+([.,]\d+)?\s?%/g, (m) => m[0].replace(/\s/g, ""));
  buscar(/(?<![\p{L}\d])[A-Z]{2}[A-Za-z0-9]{0,5}(?![\p{L}\d])/gu, (m) => m[0]);
  buscar(/\bpor (\d+)\b/g, (m) => `× ${m[1]}`);
  buscar(/(?<![\p{L}\d.,])\d{2,}(?![\p{L}\d])/gu, (m) => m[0]);
  return out.sort((a, b) => a.i - b.i);
}

// [{ modelo, copias: [{ texto, color, tam }] }], en el orden en que se nombran.
// Lo que ya es el lugar ("subes las escaleras") no se repite como objeto.
export function queHay(imagen, concepto = "", lugar = "") {
  const t = plano(imagen), sitio = plano(lugar), citas = [...imagen.matchAll(/(?<![\p{L}\d])['"‘’“”«][^'"‘’“”«»]{1,70}['"‘’“”»](?!\p{L})/gu)].map((m) => [m.index, m.index + m[0].length]);
  // Cada palabra que nombra un modelo. Si dos se pisan gana la mas larga ("reloj de arena").
  let vistas = [];
  for (const [modelo, re] of TODAS) for (const m of t.matchAll(re)) vistas.push({ modelo, i: m.index, f: m.index + m[0].length, palabra: m[0] });
  vistas = vistas.filter((a) => !sitio.includes(a.palabra) && !citas.some(([i, f]) => a.i >= i && a.f <= f) && !vistas.some((b) => b !== a && a.i < b.f && b.i < a.f && b.f - b.i > a.f - a.i)).sort((a, b) => a.i - b.i);

  const clases = new Map();
  for (const v of vistas) {
    const antes = t.slice(Math.max(0, v.i - 40), v.i), otro = /\b(otr[oa]|segund[oa])( \p{L}+)? $/u.test(antes), despues = t.slice(v.f, v.f + 34);
    const tam = /^( \p{L}+)? (mas )?(gigantes?|enormes?|larguisim[oa]s?|grandes?)\b/u.test(despues) ? 1.25 : /^( \p{L}+)? (mas )?pequen[oa]s?\b/u.test(despues) || /it[oa]s?$/.test(v.palabra) && v.modelo === "persona" ? 0.72 : 1;
    let c = clases.get(v.modelo);
    if (!c) {
      const n = cuantos(antes, v.palabra, v.modelo);
      clases.set(v.modelo, (c = { modelo: v.modelo, menciones: [v], copias: Array.from({ length: n }, () => ({ tam })) }));
    } else {
      c.menciones.push(v);
      if (otro && c.copias.length < 3 && c.menciones.length > c.copias.length) c.copias.push({ tam });
    }
  }
  let hay = [...clases.values()];

  // Cada texto va al objeto que se nombro justo antes; si no tiene donde escribirse, al siguiente.
  const sueltos = [], esperan = [], libre = (c) => CON_TEXTO.has(c.modelo) && c.copias.some((x) => !x.texto);
  for (const e of textos(imagen, vistas.map((v) => [v.i, v.f]))) {
    const orden = vistas.map((v) => clases.get(v.modelo)), antes = orden.filter((_, k) => vistas[k].i < e.i).reverse(), luego = orden.filter((_, k) => vistas[k].i >= e.i);
    const c = (e.citado && antes.find((x) => PARA_LEER.has(x.modelo) && libre(x))) || (antes[0] && libre(antes[0]) && antes[0]) || antes.find(libre);
    if (!c) { esperan.push([e, luego]); continue; }
    // "uno simple y otro con BPN": el texto es del segundo.
    const k = (t.slice(c.menciones.at(-1).f, e.i).match(/\botr[oa]\b/g) || []).length;
    (c.copias.slice(k).find((x) => !x.texto) || c.copias.find((x) => !x.texto)).texto = e.texto;
  }
  for (const [e, luego] of esperan) {
    const c = luego.find(libre);
    if (c) c.copias.find((x) => !x.texto).texto = e.texto;
    else sueltos.push(e.texto);
  }

  // Tres clases de objetos como mucho: primero lo que lleva texto, despues lo primero que se nombra.
  const vale = (c) => (c.copias.some((x) => x.texto) ? 2 : 0) + (PARA_LEER.has(c.modelo) && !c.copias[0].texto ? -1 : 0);
  if (hay.length > 3) {
    const quedan = new Set([...hay].sort((a, b) => vale(b) - vale(a)).slice(0, 3));
    hay = hay.filter((c) => quedan.has(c));
  }
  if (sueltos.length && !hay.some((c) => PARA_LEER.has(c.modelo))) hay.push({ modelo: "letrero", menciones: [], copias: [{ texto: sueltos.slice(0, 2).join("  ·  "), tam: 1 }] });
  if (!hay.length) hay.push({ modelo: "letrero", menciones: [], copias: [{ tam: 1 }] });

  const baja = /de(l)? (mas grande|mayor|mas alto) al? (mas pequen|menor|mas bajo)/.test(t), sube = /de(l)? (mas pequen[oa]|menor) al? (mas grande|mayor)|cada tamano|cada altura|cada vez mas (grande|alt)/.test(t);
  for (const c of hay) if (sube && c.modelo === "persona" && c.copias.length === 1) c.copias.push({ tam: 1 }, { tam: 1 });

  // Que quepan: uno de cada clase y el resto, por orden.
  let cupo = TOPE - hay.length;
  for (const c of hay) {
    const n = Math.min(c.copias.length, 1 + cupo);
    cupo -= n - 1;
    c.copias.length = n;
  }

  return hay.map((c) => {
    const n = c.copias.length, fin = c.menciones[0]?.f ?? 0, sigue = vistas.find((v) => v.i >= fin && v.modelo !== c.modelo)?.i ?? t.length;
    const colores = [...t.slice(fin, sigue).matchAll(/\p{L}+/gu)].map((m) => COLORES.find(([re]) => re.test(m[0]))?.[1]).filter(Boolean);
    c.copias.forEach((x, k) => {
      if (colores.length) x.color = colores[k % colores.length];
      if (n > 1 && (baja || sube)) x.tam = 1.15 - 0.55 * ((baja ? k : n - 1 - k) / (n - 1));
      if (c.modelo === "bombilla" && /apagad/.test(t) && k % 2) x.modelo = "bombilla_apagada";
      if (PARA_LEER.has(c.modelo) && !x.texto) x.texto = concepto;
    });
    return { modelo: c.modelo, copias: c.copias };
  });
}

export const flota = (imagen) => /flota|vuela|volando|levita/.test(plano(imagen));
