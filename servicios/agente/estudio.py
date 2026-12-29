"""
Generacion de material de estudio: palacios mentales.

Un palacio mental (metodo de loci) pone cada idea de una clase en un
lugar de un recorrido que el estudiante ya conoce, con una imagen
exagerada que la codifica. Aqui se arma el de una clase:

  1. Lo MECANICO no usa modelo: la API junta los datos de la clase, sus
     temas, el recorrido que le toca y el texto. Si el modelo que va a
     responder tiene la ventana chica (uno local), pgvector elige los
     fragmentos mas cercanos a cada tema en vez de mandar las dos horas.
  2. Lo de PENSAR va al modelo de la ruta "crear": elegir las ideas que
     valen para el examen e inventar una imagen para cada una.
  3. Lo que devuelve no se cree sin revisar: se valida aqui y la base
     lo guarda todo o nada (funcion guardar_palacio), con una tarjeta
     de repaso por estacion.
"""

import re
import threading
import time
import uuid
from contextlib import nullcontext
from typing import Any, Callable

import herramientas as H
from llm import ClienteLLM, LLMNoDisponible, json_de_respuesta

TOKENS_POR_PALABRA = 1.6        # espanol, tokenizadores de Gemini y Qwen
TOKENS_INSTRUCCIONES = 900
TOKENS_RESPUESTA = 2600
ESTACIONES_MIN, ESTACIONES_MAX = 5, 8

PROMPT_PALACIO = """Eres un entrenador de memoria experto en el metodo de loci (palacio de la memoria).
Vas a convertir una clase universitaria en un palacio mental para que el estudiante la recuerde en el examen.

CLASE
Materia: {materia} ({codigo}). Fecha: {fecha}. Tema central: {tema}.
Resumen: {resumen}
Temas vistos:
{temas}

RECORRIDO (lugares que el estudiante conoce de memoria, en el orden en que los camina):
{lugares}

MATERIAL DE LA CLASE ({modo}; viene de reconocimiento de voz y tiene errores):
<<<
{texto}
>>>

TAREA
1. Elige las {n_min} a {n_max} ideas de esta clase que mas probablemente pregunten en un examen:
   definiciones, formulas, pasos de un procedimiento, comparaciones, comandos. Una idea por
   estacion, en el orden en que conviene aprenderlas.
2. Pon cada idea en un lugar del recorrido, EN ORDEN: la estacion 1 en el lugar 1, la 2 en el 2...
3. Inventa para cada una la imagen mental que la codifica.

Como es una buena imagen:
- Ocurre EN ese lugar y le pasa algo al lugar (se rompe, se inunda, habla, se incendia).
- Es concreta, exagerada, absurda y con movimiento; algo que se ve, se oye o se huele.
  En segunda persona: "abres la nevera y...".
- Codifica el contenido de verdad: cada elemento de la escena representa una parte de la idea.
  Si son 3 pasos, hay 3 cosas en la escena; si es una sigla, usa sus letras; si el nombre suena
  a otra palabra, usa el juego de palabras.
- Dos o tres frases como maximo.

Responde SOLO con un objeto JSON con esta forma exacta:
{{
  "titulo": "nombre corto del palacio",
  "hilo": "una o dos frases que cuentan el recorrido completo como una sola historia",
  "estaciones": [
    {{
      "lugar": "el lugar del recorrido, tal cual",
      "concepto": "la idea, en pocas palabras",
      "explicacion": "lo que hay que saber, preciso y sin adornos: la definicion, la formula o los pasos (1 a 3 frases)",
      "imagen": "la escena",
      "tema": "a cual de los temas vistos pertenece (su nombre tal cual)",
      "pregunta": "pregunta de examen sobre esta idea",
      "respuesta": "respuesta corta y exacta"
    }}
  ]
}}

Reglas:
- Usa solo contenido que este en el material. Si ves un error evidente de transcripcion,
  corrigelo con el termino tecnico correcto.
- "explicacion" y "respuesta" deben entenderse sin leer la imagen: son el contenido real.
- Todo en espanol.
"""


class PalacioInvalido(ValueError):
    pass


def _t(v: Any, tope: int) -> str:
    if v is None or isinstance(v, (dict, list)):
        return ""
    return re.sub(r"\s+", " ", str(v)).strip()[:tope]


def validar(d: Any, lugares: list[str]) -> dict:
    """
    Deja solo las estaciones completas y les asigna los lugares del
    recorrido EN ORDEN, diga lo que diga el modelo: un modelo chico se
    salta lugares o los repite, y el metodo depende de que el camino
    sea siempre el mismo.
    """
    if not isinstance(d, dict) or not isinstance(d.get("estaciones"), list):
        raise PalacioInvalido("la respuesta no trae la lista de estaciones")
    estaciones = []
    for e in d["estaciones"]:
        if not isinstance(e, dict):
            continue
        concepto, imagen = _t(e.get("concepto"), 200), _t(e.get("imagen"), 900)
        if not concepto or len(imagen) < 25:
            continue
        estaciones.append({
            "concepto": concepto, "imagen": imagen,
            "explicacion": _t(e.get("explicacion"), 900),
            "tema": _t(e.get("tema"), 120),
            "pregunta": _t(e.get("pregunta"), 400),
            "respuesta": _t(e.get("respuesta"), 700)})
        if len(estaciones) == min(len(lugares), ESTACIONES_MAX + 1):
            break
    if len(estaciones) < 4:
        raise PalacioInvalido(f"solo {len(estaciones)} estaciones completas (minimo 4)")
    for e, lugar in zip(estaciones, lugares):
        e["lugar"] = lugar
    return {"titulo": _t(d.get("titulo"), 160), "hilo": _t(d.get("hilo"), 600),
            "estaciones": estaciones}


def _pedir(llm: ClienteLLM, clase_id: str, max_palabras: int) -> tuple[dict, dict, dict]:
    """Una pasada: material -> modelo -> validacion. Devuelve (palacio, material, info)."""
    mat = H._get(f"/clases/{clase_id}/material", max_palabras=max_palabras or None)
    if not isinstance(mat, dict) or "clase" not in mat:
        raise PalacioInvalido((H._es_error(mat) or "no pude leer la clase").removeprefix("ERROR: "))
    if mat["palabras"] < 150:
        raise PalacioInvalido("la clase casi no tiene transcripcion: no hay de donde sacar ideas")
    if not mat.get("recorrido"):
        raise PalacioInvalido("no hay ningun recorrido definido: crea uno en Estudio > Recorridos")

    c, lugares = mat["clase"], mat["recorrido"]["lugares"][:ESTACIONES_MAX + 1]
    prompt = PROMPT_PALACIO.format(
        materia=c["materia"], codigo=c["codigo"], fecha=c["fecha"],
        tema=c.get("tema_principal") or "(sin extraer)",
        resumen=c.get("resumen") or "(sin resumen)",
        temas="\n".join(f"- {t['nombre']}: {t.get('descripcion') or ''}"
                        for t in mat["temas"]) or "- (sin temas extraidos)",
        lugares="\n".join(f"{i}. {l}" for i, l in enumerate(lugares, 1)),
        modo="transcripcion completa" if mat["modo"] == "completa"
        else "los fragmentos mas relevantes de la transcripcion",
        texto=mat["texto"], n_min=ESTACIONES_MIN, n_max=min(ESTACIONES_MAX, len(lugares)))
    tokens = int(mat["palabras"] * TOKENS_POR_PALABRA) + TOKENS_INSTRUCCIONES + TOKENS_RESPUESTA

    ultimo = None
    for _ in (1, 2):                       # un reintento si el JSON llega roto o corto
        data = llm.chat([{"role": "user", "content": prompt}], json_mode=True, temperatura=0.7,
                        clase="crear", proposito="palacio", tokens_aprox=tokens,
                        max_tokens=TOKENS_RESPUESTA, paciencia=45)
        try:
            return validar(json_de_respuesta(data), lugares), mat, data["_proveedor"]
        except ValueError as e:            # JSONDecodeError y PalacioInvalido
            ultimo = e
    raise PalacioInvalido(f"el modelo no devolvio un palacio utilizable ({ultimo})")


def generar_palacio(llm: ClienteLLM, clase_id: str) -> dict:
    """
    Genera y guarda el palacio de una clase. Devuelve lo que responde
    guardar_palacio() mas con que modelo y con cuanto material se hizo.
    """
    t0 = time.time()

    def caben(contexto: int) -> int:
        """Palabras de material que entran en una ventana. 0 = la clase entera."""
        if contexto >= 100_000:
            return 0
        return max(600, int((contexto - TOKENS_INSTRUCCIONES - TOKENS_RESPUESTA)
                            / TOKENS_POR_PALABRA / 1.15))

    try:
        palacio, mat, prov = _pedir(llm, clase_id, caben(llm.contexto_disponible("crear")))
    except LLMNoDisponible:
        # El modelo grande se cayo a mitad y la clase entera no cabe en
        # el siguiente: se reintenta con lo que cabe en el mas chico.
        palacio, mat, prov = _pedir(llm, clase_id, caben(llm.contexto_minimo()) or 2600)

    r = H._post("/palacios", {"sesion_clase_id": clase_id, "titulo": palacio["titulo"],
                              "hilo": palacio["hilo"], "modelo": prov["modelo"],
                              "origen": "agente", "estaciones": palacio["estaciones"]})
    if not isinstance(r, dict) or not r.get("ok"):
        raise PalacioInvalido((H._es_error(r) or str(r)).removeprefix("ERROR: "))
    return {**r, "modelo": prov["modelo"], "proveedor": prov["nombre"],
            "material": mat["modo"], "palabras": mat["palabras"],
            "segundos": round(time.time() - t0, 1),
            "clase": {"codigo": mat["clase"]["codigo"], "fecha": mat["clase"]["fecha"]}}


# =============================================================
# Trabajos en segundo plano (los lanza el panel)
# =============================================================
# Generar un palacio tarda de 5 s (nube) a 1 min (local). El panel no
# espera con la conexion abierta: pide el trabajo, recibe un id y
# pregunta cada tanto. Uno a la vez: hay una sola GPU y un limite de
# peticiones por minuto. El que pasa casi todo el rato esperando a otro
# sitio (laboratorios.py) toma el TURNO solo cuando llama al modelo.

_trabajos: dict[str, dict] = {}
TURNO = threading.Lock()
MAX_TRABAJOS = 200


def lanzar(llm: ClienteLLM, clase_id: str) -> dict:
    return encolar(f"palacio:{clase_id}", lambda: generar_palacio(llm, clase_id), clase_id)


def anotar_paso(clave: str, texto: str) -> None:
    """En que va un trabajo largo; el panel lo muestra."""
    for t in _trabajos.values():
        if t["clave"] == clave and t["estado"] == "generando":
            t["paso"] = texto


def encolar(clave: str, trabajo: Callable[[], dict], clase_id: str | None = None, turno: bool = True) -> dict:
    for t in _trabajos.values():           # ya esta en cola o corriendo
        if t["clave"] == clave and t["estado"] in ("en_cola", "generando"):
            return t
    if len(_trabajos) >= MAX_TRABAJOS:     # se olvidan los terminados mas viejos
        for k in [k for k, t in _trabajos.items() if t["estado"] in ("listo", "error")][:50]:
            _trabajos.pop(k, None)
    t = {"id": uuid.uuid4().hex[:12], "clave": clave, "clase_id": clase_id, "estado": "en_cola",
         "creado": time.time(), "resultado": None, "error": None}
    _trabajos[t["id"]] = t

    def correr():
        with TURNO if turno else nullcontext():
            t["estado"] = "generando"
            try:
                t["resultado"] = trabajo()
                t["estado"] = "listo"
            except LLMNoDisponible as e:
                t["estado"], t["error"] = "error", f"Ningun modelo disponible ahora. {e}"
            except Exception as e:
                t["estado"], t["error"] = "error", str(e)[:400]
            t["termino"] = time.time()

    threading.Thread(target=correr, daemon=True).start()
    return t


def trabajo(tid: str) -> dict | None:
    return _trabajos.get(tid)


def trabajos_activos() -> list[dict]:
    return [t for t in _trabajos.values() if t["estado"] in ("en_cola", "generando")]


# =============================================================
# Lo que usa el agente en el chat
# =============================================================

def fmt_palacio(p: dict) -> str:
    """Un palacio como texto, para que el agente lo recorra con el usuario."""
    out = [f"Palacio: {p['titulo']} ({p['codigo']}, clase del {p.get('fecha_clase') or 's/f'}), "
           f"recorrido {p.get('recorrido') or '?'}."]
    if p.get("hilo"):
        out.append(f"Hilo: {p['hilo']}")
    for e in p.get("estaciones") or []:
        out.append(f"{e['orden']}. {e['lugar']} -> {e['concepto']}\n"
                   f"   imagen: {H._recorta(e['imagen'], 260)}\n"
                   f"   que es: {H._recorta(e.get('explicacion') or '', 260)}")
    return "\n".join(out)
