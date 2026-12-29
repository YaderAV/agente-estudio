"""
Leer el contenido de los materiales: PDF, PowerPoint, Word, Excel, texto,
codigo, circuitos de Logisim y diagramas de draw.io.

leer(ruta) devuelve paginas numeradas, para poder citar "pagina 7" o
"diapositiva 12"; en el codigo el numero es la linea. Lo que solo es imagen
(diapositivas exportadas como foto, parciales escaneados) pasa por OCR con
Tesseract, en este mismo equipo: ningun archivo sale del PC.
"""

import io
import json
import os
import re
import struct
import subprocess
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from xml.etree import ElementTree

import circuitos
import codigo
from transcripcion import PALABRAS_CHUNK, trocear_largo

VERSION = 1                # subirla obliga a releer todo
VERSION_CODIGO = 2         # solo el codigo: conserva la sangria y dice la linea
CODIGO = {"sql", "py", "s", "asm", "vhd", "vhdl", "c", "java", "m"}
LEGIBLES = {"pdf", "pptx", "ppt", "docx", "xlsx", "md", "txt", "ipynb", "circ", "drawio"} | CODIGO
MAX_TEXTO_PLANO = 400_000  # un .txt mas grande es un volcado de datos, no apuntes
MAX_FILAS_HOJA = 400
MIN_LETRAS = 40            # con menos, la pagina es una imagen y va a OCR
HILOS_OCR = int(os.environ.get("HILOS_OCR", "4"))


# ---------- OCR ----------

def ocr(imagen) -> str:
    """Texto de una imagen PIL, o '' si lo reconocido parece ruido."""
    b = io.BytesIO()
    imagen.convert("L").save(b, "PNG")
    r = subprocess.run(["tesseract", "stdin", "stdout", "-l", "spa+eng", "--psm", "3"],
                       input=b.getvalue(), capture_output=True, timeout=120,
                       env={**os.environ, "OMP_THREAD_LIMIT": "1"})
    if r.returncode:
        raise RuntimeError("tesseract: " + r.stderr.decode("utf-8", "replace")[:200])
    texto = r.stdout.decode("utf-8", "replace")
    fichas = texto.split()
    palabras = [f for f in fichas if re.search(r"[^\W\d_]{3,}", f)]
    return texto if len(palabras) >= 3 and len(palabras) >= len(fichas) * 0.25 else ""


def _ocr_paginas(paginas: dict[int, str], imagenes) -> int:
    """Completa las paginas con el OCR de (numero, imagen). Devuelve cuantas."""
    hechas = set()
    with ThreadPoolExecutor(HILOS_OCR) as ex:
        lote = []

        def vaciar():
            for n, f in lote:
                t = f.result().strip()
                if t:
                    paginas[n] = (paginas.get(n, "") + "\n" + t).strip()
                    hechas.add(n)
            lote.clear()

        for n, img in imagenes:           # por lotes: no todas las imagenes en memoria
            lote.append((n, ex.submit(ocr, img)))
            if len(lote) >= HILOS_OCR * 2:
                vaciar()
        vaciar()
    return len(hechas)


# ---------- por formato: cada uno devuelve ({numero: texto}, paginas con OCR) ----------

def _pdf(ruta: Path):
    import pypdfium2
    doc = pypdfium2.PdfDocument(ruta)
    try:
        paginas = {i: p.get_textpage().get_text_bounded() for i, p in enumerate(doc, 1)}
        vacias = [i for i, t in paginas.items() if len(t.strip()) < MIN_LETRAS]

        def imagenes():
            for i in vacias:
                pag = doc[i - 1]
                # Unos 2.000 px de ancho: suficiente para letra pequena.
                escala = min(4.0, 2000 / max(1, pag.get_width()))
                yield i, pag.render(scale=escala).to_pil()
        return paginas, _ocr_paginas(paginas, imagenes())
    finally:
        doc.close()


def _parrafos(nodo) -> list[str]:
    """Parrafos de un XML de Office, con sus formulas (m:t) incluidas."""
    out = []

    def dentro(n, acc):
        for h in n:
            nombre = h.tag.rsplit("}", 1)[-1] if isinstance(h.tag, str) else ""
            if nombre == "Fallback":          # copia de lo que ya trae Choice
                continue
            if nombre == "p" and "math" not in h.tag:
                propio = []
                dentro(h, propio)
                t = "".join(propio).strip()
                if t:
                    out.append(t)
                continue
            if nombre == "t":
                acc.append(h.text or "")
            elif nombre in ("tab", "br"):
                acc.append(" ")
            dentro(h, acc)
    dentro(nodo, [])
    return out


def _pptx(ruta: Path):
    from PIL import Image
    from pptx import Presentation
    paginas, sin_texto = {}, []
    for i, d in enumerate(Presentation(ruta).slides, 1):
        partes = _parrafos(d._element)
        if len("".join(partes)) < MIN_LETRAS:
            sin_texto.append((i, d))
        if d.has_notes_slide:
            nota = (d.notes_slide.notes_text_frame.text
                    if d.notes_slide.notes_text_frame is not None else "").strip()
            if nota:
                partes.append("Notas: " + nota)
        paginas[i] = "\n".join(partes)

    def imagenes():
        for i, d in sin_texto:
            for rel in d.part.rels.values():
                if rel.is_external or not rel.reltype.endswith("/image"):
                    continue
                try:
                    img = Image.open(io.BytesIO(rel.target_part.blob))
                    if img.width >= 300 and img.height >= 100:
                        img.load()
                        yield i, img
                except Exception:              # EMF, WMF y otros que PIL no abre
                    continue
    return paginas, _ocr_paginas(paginas, imagenes())


def _registros(b: bytes, ini: int, fin: int):
    """Registros [MS-PPT] de un tramo: (tipo, instancia, es_contenedor, desde, hasta)."""
    while ini + 8 <= fin:
        vi, tipo, largo = struct.unpack_from("<HHI", b, ini)
        a, z = ini + 8, min(ini + 8 + largo, fin)
        yield tipo, vi >> 4, (vi & 0xF) == 0xF, a, z
        ini = z


def _textos_ppt(b: bytes, ini: int, fin: int) -> list[str]:
    out = []
    for tipo, _, cont, a, z in _registros(b, ini, fin):
        if tipo == 0x0FA0:
            out.append(b[a:z].decode("utf-16-le", "replace"))
        elif tipo == 0x0FA8:
            out.append(b[a:z].decode("cp1252", "replace"))
        elif cont:
            out.extend(_textos_ppt(b, a, z))
    return out


def _ppt(ruta: Path):
    """PowerPoint 97-2003: el texto sale directo del formato binario."""
    import olefile
    with olefile.OleFileIO(ruta) as ole:
        b = ole.openstream("PowerPoint Document").read()
        actual = ole.openstream("Current User").read()
    # Cada guardado agrega una edicion; la mas nueva manda sobre las viejas.
    donde: dict[int, int] = {}
    documento, edicion = None, struct.unpack_from("<I", actual, 16)[0]
    vistas = set()
    while edicion and edicion not in vistas:
        vistas.add(edicion)
        _, tipo, _ = struct.unpack_from("<HHI", b, edicion)
        if tipo != 0x0FF5:
            break
        # UserEditAtom: lastSlideId, version, offsetLastEdit, offsetPersistDirectory, docPersistId
        _, _, previa, directorio, doc_ref = struct.unpack_from("<IIIII", b, edicion + 8)
        documento = documento if documento is not None else doc_ref
        _, _, largo = struct.unpack_from("<HHI", b, directorio)
        p, fin = directorio + 8, directorio + 8 + largo
        while p < fin:
            v = struct.unpack_from("<I", b, p)[0]
            primero, cuantos = v & 0xFFFFF, v >> 20
            for k in range(cuantos):
                donde.setdefault(primero + k, struct.unpack_from("<I", b, p + 4 + 4 * k)[0])
            p += 4 + 4 * cuantos
        edicion = previa

    def cuerpo(ref):
        ini = donde[ref]
        return ini + 8, ini + 8 + struct.unpack_from("<I", b, ini + 4)[0]

    paginas: dict[int, str] = {}
    n = 0
    for tipo, inst, _, a, z in _registros(b, *cuerpo(documento)):
        if tipo != 0x0FF0 or inst != 0:        # solo la lista de diapositivas
            continue
        for t, _, _, x, y in _registros(b, a, z):
            if t == 0x03F3:                    # SlidePersistAtom: empieza otra
                n += 1
                ref = struct.unpack_from("<I", b, x)[0]
                paginas[n] = "\n".join(_textos_ppt(b, *cuerpo(ref))) if ref in donde else ""
            elif t in (0x0FA0, 0x0FA8) and n:
                txt = b[x:y].decode("utf-16-le" if t == 0x0FA0 else "cp1252", "replace")
                if txt not in paginas[n]:
                    paginas[n] = txt + "\n" + paginas[n]
    return paginas, 0


def _docx(ruta: Path):
    from PIL import Image
    with zipfile.ZipFile(ruta) as z:
        paginas = {1: "\n".join(_parrafos(ElementTree.fromstring(z.read("word/document.xml"))))}

        def imagenes():
            # En un enunciado, las tablas y los diagramas suelen ir como foto.
            for n in sorted(z.namelist()):
                if n.startswith("word/media/"):
                    try:
                        img = Image.open(io.BytesIO(z.read(n)))
                        if img.width >= 300 and img.height >= 100:
                            img.load()
                            yield 1, img
                    except Exception:
                        continue
        return paginas, _ocr_paginas(paginas, imagenes())


def _xlsx(ruta: Path):
    import openpyxl
    libro = openpyxl.load_workbook(ruta, read_only=True, data_only=True)
    paginas = {}
    try:
        for i, hoja in enumerate(libro.worksheets, 1):
            filas = []
            for f in hoja.iter_rows(values_only=True, max_row=MAX_FILAS_HOJA):
                celdas = [f"{c:g}" if isinstance(c, float) else str(c).strip()
                          for c in f if c not in (None, "")]
                if celdas:
                    filas.append(" | ".join(celdas))
            paginas[i] = "\n".join([f"Hoja {hoja.title}", *filas]) if filas else ""
    finally:
        libro.close()
    return paginas, 0


def _plano(ruta: Path):
    if ruta.stat().st_size > MAX_TEXTO_PLANO:
        return {}, 0
    b = ruta.read_bytes()
    if b[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return {1: b.decode("utf-16", "replace")}, 0
    try:
        return {1: b.decode("utf-8-sig")}, 0
    except UnicodeDecodeError:
        return {1: b.decode("cp1252", "replace")}, 0


def _ipynb(ruta: Path):
    celdas = json.loads(ruta.read_text(encoding="utf-8")).get("cells", [])
    return {i: codigo.limpiar("".join(c.get("source", []))) for i, c in enumerate(celdas, 1)}, 0


def _codigo(ruta: Path):
    return {b[0][0]: "\n".join(l for _, l in b) for b in codigo.bloques(ruta)}, 0


LECTORES = {"pdf": _pdf, "pptx": _pptx, "ppt": _ppt, "docx": _docx, "xlsx": _xlsx,
            "ipynb": _ipynb, "md": _plano, "txt": _plano,
            "circ": lambda ruta: (dict(enumerate(circuitos.leer(ruta), 1)), 0),
            "drawio": lambda ruta: (codigo.diagrama(ruta), 0),
            **{ext: _codigo for ext in CODIGO}}
SIN_PAGINAS = {"docx", "md", "txt"}
CON_SANGRIA = CODIGO | {"ipynb", "circ", "drawio"}


def version(ext: str) -> int:
    return VERSION_CODIGO if ext.lower() in CON_SANGRIA else VERSION


# La fuente Symbol de PowerPoint guarda sus signos en U+F0xx: sin esto, el
# algebra relacional y la teoria de codigos salen llenas de cuadros.
SYMBOL = {0xF000 + ord(c): g for c, g in zip(
    "abcdefghiklmnopqrstuwxyzDFGLPQSWXY", "αβχδεφγηικλμνοπθρστυωξψζΔΦΓΛΠΘΣΩΞΨ")}
SYMBOL |= {0xF000 + k: g for k, g in {
    0x22: "∀", 0x24: "∃", 0x2D: "−", 0xA3: "≤", 0xA5: "∞", 0xAB: "↔", 0xAC: "←", 0xAE: "→",
    0xB1: "±", 0xB3: "≥", 0xB4: "×", 0xB7: "•", 0xB9: "≠", 0xBA: "≡", 0xBB: "≈", 0xC4: "⊗",
    0xC5: "⊕", 0xC6: "∅", 0xC7: "∩", 0xC8: "∪", 0xC9: "⊃", 0xCA: "⊇", 0xCC: "⊂", 0xCD: "⊆",
    0xCE: "∈", 0xCF: "∉", 0xD5: "∏", 0xD6: "√", 0xD8: "¬", 0xD9: "∧", 0xDA: "∨", 0xDB: "⇔",
    0xDE: "⇒", 0xE5: "∑"}.items()}


def _limpiar(t: str) -> str:
    t = re.sub("[\ue000-\uf8ff]", " ", t.translate(SYMBOL))
    t = re.sub(r"[\x00-\x08\x0e-\x1f\ufffe\uffff]", " ", t.replace("\r", "\n").replace("\x0b", "\n"))
    t = re.sub(r"[ \t\u00a0]+", " ", t)
    return re.sub(r"\s*\n\s*", "\n", t).strip()


def leer(ruta: Path) -> tuple[list[tuple[int | None, str]], int]:
    """([(pagina o None, texto)], cuantas paginas salieron por OCR)."""
    ext = ruta.suffix.lower().lstrip(".")
    paginas, con_ocr = LECTORES[ext](ruta)
    if ext in CON_SANGRIA:
        return [(n, t) for n, t in sorted(paginas.items()) if t.strip()], con_ocr
    return ([(None if ext in SIN_PAGINAS else n, t)
             for n, t in ((n, _limpiar(t)) for n, t in sorted(paginas.items())) if t], con_ocr)


def fragmentos(ruta: Path) -> tuple[list[dict], int, int]:
    """(fragmentos para buscar, paginas, cuantas con OCR) de un archivo."""
    ext = ruta.suffix.lower().lstrip(".")
    if ext in CODIGO:
        partes = codigo.bloques(ruta)
        return codigo.trocear(partes), int(bool(partes)), 0
    paginas, con_ocr = leer(ruta)
    if ext in CON_SANGRIA:                         # celdas, circuitos u hojas: una parte cada una
        return codigo.trocear([[(n, l) for l in t.split("\n")] for n, t in paginas]), len(paginas), 0
    return trocear(paginas), len(paginas), con_ocr


def trocear(paginas: list[tuple[int | None, str]]) -> list[dict]:
    """
    Fragmentos con la pagina donde empieza y donde termina cada uno. Las
    diapositivas cortas se juntan con las siguientes; las paginas largas
    se parten. Conserva los saltos de linea: en SQL y ejercicios importan.
    """
    trozos, actual, n_pal = [], [], 0

    def cerrar():
        nonlocal actual, n_pal
        if actual:
            trozos.append({"pagina": actual[0][0], "pagina_fin": actual[-1][0],
                           "texto": "\n".join(t for _, t in actual)})
        actual, n_pal = [], 0

    for pag, texto in paginas:
        for linea in texto.split("\n"):
            for _, _, parte in trocear_largo((None, None, linea), PALABRAS_CHUNK):
                k = len(parte.split())
                if n_pal and n_pal + k > PALABRAS_CHUNK:
                    cerrar()
                actual.append((pag, parte))
                n_pal += k
        if n_pal >= PALABRAS_CHUNK // 3:       # la pagina ya da para un fragmento propio
            cerrar()
    cerrar()
    return [t for t in trozos if re.search(r"[^\W\d_]{3,}", t["texto"])]
