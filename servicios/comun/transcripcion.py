"""
Leer y trocear transcripciones de clase.

Lo comparten la cli (ingesta desde la carpeta del semestre) y la API
(carga manual desde el panel), para que una clase quede partida igual
sin importar por donde entro. Si cada lado troceara distinto, la
busqueda devolveria fragmentos de tamanos dispares segun el origen.

Formatos que entiende (se detectan solos):
  segundos   [0.00s -> 28.00s]  texto      (salida de transcribir.py)
  srt / vtt  subtitulos con 00:00:01,000 --> 00:00:04,000
  corchetes  [12:34] texto  o  [1:02:03] texto
  plano      texto corrido (notas, apuntes): se parte por oraciones

Un segmento es (inicio_seg, fin_seg, texto). Sin tiempos, inicio_seg
queda en None y solo se pierde poder citar el minuto exacto.
"""

import re

PALABRAS_CHUNK = 220       # objetivo por chunk
PALABRAS_MAX = 300         # tope: e5-small acepta 512 tokens (~350 palabras)
PALABRAS_SOLAPE = 60       # continuidad entre chunks vecinos

RE_SEGUNDOS = re.compile(r"^\[(\d+(?:\.\d+)?)s\s*->\s*(\d+(?:\.\d+)?)s\]\s*(.*)$")
RE_CORCHETE = re.compile(r"^\[(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?\]\s*(.*)$")
RE_FLECHA = re.compile(r"(\d{1,2}):(\d{2}):(\d{2})[.,](\d{1,3})\s*-->\s*"
                       r"(\d{1,2}):(\d{2}):(\d{2})[.,](\d{1,3})")


def _seg(h, m, s=0):
    return int(h) * 3600 + int(m) * 60 + int(s or 0)


def detectar_formato(texto: str) -> str:
    cabeza = texto.splitlines()[:40]
    if sum(1 for l in cabeza if RE_SEGUNDOS.match(l)) >= 3:
        return "segundos"           # [0.00s -> 28.00s] (salida de transcribir.py)
    if cabeza and cabeza[0].lstrip().upper().startswith("WEBVTT"):
        return "vtt"
    if RE_FLECHA.search("\n".join(cabeza)):
        return "srt"
    if sum(1 for l in cabeza if RE_CORCHETE.match(l)) >= 3:
        return "corchetes"
    return "plano"


def parsear_contenido(texto: str):
    fmt = detectar_formato(texto)

    if fmt == "segundos":
        segs = []
        for linea in texto.splitlines():
            m = RE_SEGUNDOS.match(linea.strip())
            if m and m.group(3).strip():
                segs.append((int(float(m.group(1))), int(float(m.group(2))),
                             m.group(3).strip()))
        return segs

    if fmt == "corchetes":
        segs = []
        for linea in texto.splitlines():
            m = RE_CORCHETE.match(linea)
            if not m:
                continue
            a, b, c, cuerpo = m.groups()
            ini = _seg(a, b, c) if c else _seg(0, a, b)
            if cuerpo.strip():
                segs.append([ini, None, cuerpo.strip()])
        for i in range(len(segs) - 1):
            segs[i][1] = segs[i + 1][0]
        if segs:
            segs[-1][1] = segs[-1][0] + 10
        return [tuple(s) for s in segs]

    if fmt in ("srt", "vtt"):
        segs = []
        for bloque in re.split(r"\n\s*\n", texto):
            m = RE_FLECHA.search(bloque)
            if not m:
                continue
            cuerpo = "\n".join(
                l for l in bloque.splitlines()
                if not RE_FLECHA.search(l) and not l.strip().isdigit()
                and l.strip().upper() != "WEBVTT").strip()
            if cuerpo:
                segs.append((_seg(*m.groups()[0:3]), _seg(*m.groups()[4:7]), cuerpo))
        return segs

    oraciones = re.split(r"(?<=[.!?])\s+", texto.replace("\n", " "))
    return [(None, None, o.strip()) for o in oraciones if o.strip()]


def trocear_largo(seg, maximo):
    """Parte un segmento que por si solo excede el tope."""
    palabras = seg[2].split()
    if len(palabras) <= maximo:
        return [seg]
    n, partes = len(palabras), []
    dur = (seg[1] - seg[0]) if (seg[0] is not None and seg[1] is not None) else None
    for i in range(0, n, maximo):
        trozo = " ".join(palabras[i:i + maximo])
        if seg[0] is None:
            partes.append((None, None, trozo))
        else:
            ini = seg[0] + (dur * i / n if dur else 0)
            fin = seg[0] + (dur * min(i + maximo, n) / n if dur else 0)
            partes.append((int(ini), int(fin), trozo))
    return partes


def _solape(segs):
    out, tot = [], 0
    for s in reversed(segs):
        n = len(s[2].split())
        if tot + n > PALABRAS_SOLAPE:
            break
        out.insert(0, s)
        tot += n
    return out


def _armar(segs):
    return {"texto": " ".join(s[2] for s in segs),
            "inicio_seg": segs[0][0], "fin_seg": segs[-1][1]}


def chunkear(segmentos):
    planos = [p for s in segmentos for p in trocear_largo(s, PALABRAS_CHUNK)]
    chunks, actual, palabras = [], [], 0
    for seg in planos:
        n = len(seg[2].split())
        # Cierra ANTES de pasarse del tope del modelo, no despues.
        if actual and palabras + n > PALABRAS_MAX:
            chunks.append(_armar(actual))
            actual = _solape(actual)
            palabras = sum(len(s[2].split()) for s in actual)
        actual.append(seg)
        palabras += n
        if palabras >= PALABRAS_CHUNK:
            chunks.append(_armar(actual))
            actual = _solape(actual)
            palabras = sum(len(s[2].split()) for s in actual)
    # El ultimo pedazo entra si aporta algo; si es el unico, entra siempre
    # (unas notas cortas de clase tambien deben poder buscarse).
    if actual and (not chunks or sum(len(s[2].split()) for s in actual) > 30):
        chunks.append(_armar(actual))
    return chunks


def unir_partes(textos: list[str]) -> tuple[str, list]:
    """
    Une las partes de una misma clase. Los tiempos de cada parte
    arrancan en cero, asi que se desplazan por la duracion acumulada.
    Devuelve el texto crudo (las partes separadas por una linea en
    blanco) y los segmentos ya desplazados.
    """
    todos, crudo, offset = [], [], 0
    for t in textos:
        crudo.append(t)
        segs = parsear_contenido(t)
        if not segs:
            continue
        if segs[0][0] is None:
            todos.extend(segs)
            continue
        todos.extend([(s[0] + offset, (s[1] + offset) if s[1] is not None else None, s[2])
                      for s in segs])
        offset += max((s[1] or s[0]) for s in segs) + 5
    return "\n\n".join(crudo), todos


def duracion(segmentos) -> int | None:
    """Segundos que cubre la clase, si los segmentos traen tiempos."""
    if not segmentos or segmentos[0][0] is None:
        return None
    return int(max((s[1] or s[0] or 0) for s in segmentos)) or None
