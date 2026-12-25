"""
El calendario de Brightspace: de un feed iCal a una lista de entregas.

Si la universidad lo permite, Brightspace da un enlace privado con las
fechas de todos los cursos. Uninorte pone el curso en LOCATION como
NOMBRE_202630_NRC y termina el titulo en "- Vencimiento", pero eso no esta
documentado y puede cambiar: la materia se busca por codigo, NRC o nombre,
y al titulo se le quita el aviso del final solo si es uno conocido. Lo que
no se reconoce se devuelve aparte, para verlo con "cli brightspace --ver".

Sin red ni base de datos: recibe texto y devuelve datos.
"""

import hashlib
import re
import unicodedata
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

TZ = ZoneInfo("America/Bogota")
MESES = ("ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic")

# Lo que Brightspace agrega al nombre de la actividad, en ingles o espanol.
AVISOS = {
    "vence": r"due( date)?|deadline|vence|vencimiento|entrega|plazo|fecha (de )?(vencimiento|entrega|limite)",
    "cierra": r"(availability )?end(s| date)?|closes?|cierra|cierre|fin(aliza)?|termina|disponible hasta"
              r"|(fin(aliza)?|termina|cierre) (de )?(la )?disponibilidad|(la )?disponibilidad (finaliza|termina|cierra)"
              r"|fecha (de )?(fin|final|finalizacion|cierre)",
    "abre": r"available|(availability )?start(s| date)?|opens?|disponible( desde)?|abre|apertura|inici[ao]|comienza"
            r"|inici[ao] (de )?(la )?disponibilidad|(la )?disponibilidad (inicia|comienza|empieza)"
            r"|fecha (de )?(inicio|apertura)",
}
TIPOS = (
    ("parcial", r"parcial|examen|exam|midterm|[1-4]p|ef"),      # "2P | Componente Teorico", "EF": asi los nombran
    ("quiz", r"quiz|quizz?es|quices|cuestionario|test"),
    ("exposicion", r"exposicion|sustentacion|presentacion|presentation"),
    ("proyecto", r"proyecto|project"),
    ("taller", r"taller|laboratorio|lab|workshop"),
    ("lectura", r"lectura|reading"),
    ("entrega", r"entrega|tarea|assignment|homework|actividad|informe|ensayo|foro|trabajo|discussion"),
)
# Sin aviso ni palabra conocida, el enlace dice que es una actividad.
ENLACES = (("quiz", "/quizzing/"), ("entrega", "/dropbox/"), ("entrega", "/discussions/"))


def normalizar(s: str) -> str:
    s = "".join(c for c in unicodedata.normalize("NFKD", (s or "").lower()) if not unicodedata.combining(c))
    return re.sub(r"\s+", " ", s).strip()


# ---------- leer el iCal ----------

def eventos(ics: str) -> list[dict]:
    """Los VEVENT, cada uno con sus propiedades en minuscula: {nombre: (valor, parametros)}."""
    lineas = re.sub(r"\r?\n[ \t]", "", ics).splitlines()        # una linea larga viene partida
    salida, actual, dentro = [], None, 0
    for linea in lineas:
        if linea.upper().startswith("BEGIN:"):
            if linea.upper() == "BEGIN:VEVENT":
                actual, dentro = {}, 0
            elif actual is not None:
                dentro += 1                                     # una alarma dentro del evento
        elif linea.upper().startswith("END:"):
            if linea.upper() == "END:VEVENT" and actual is not None:
                salida.append(actual)
                actual = None
            elif actual is not None:
                dentro -= 1
        elif actual is not None and not dentro:
            m = re.match(r'([\w-]+)((?:;[^=:;]+=(?:"[^"]*"|[^":;]*))*):(.*)$', linea)
            if m:
                parametros = {k.upper(): v.strip('"') for k, v in re.findall(r';([^=]+)=("[^"]*"|[^;]*)', m[2])}
                valor = re.sub(r"\\([nN,;\\])", lambda x: "\n" if x[1] in "nN" else x[1], m[3])
                actual.setdefault(m[1].lower(), (valor.strip(), parametros))
    return salida


def _campo(ev: dict, nombre: str) -> str:
    return ev.get(nombre, ("", {}))[0]


def _fecha(ev: dict) -> datetime | None:
    """DTSTART en hora local. Un evento de todo el dia vence al terminar el dia."""
    valor, parametros = ev.get("dtstart", ("", {}))
    m = re.fullmatch(r"(\d{8})(?:T(\d{2})(\d{2})\d{0,2}(Z?))?", valor)
    if not m:
        return None
    try:
        dia = datetime.strptime(m[1], "%Y%m%d")
        if m[2] is None:
            return dia.replace(hour=23, minute=59, tzinfo=TZ)
        zona = timezone.utc if m[4] else TZ
        if not m[4] and parametros.get("TZID"):
            try:
                zona = ZoneInfo(parametros["TZID"])
            except (KeyError, ValueError, OSError):
                pass                                            # "SA Pacific Standard Time": es la de aqui
        return dia.replace(hour=int(m[2]), minute=int(m[3]), tzinfo=zona).astimezone(TZ)
    except ValueError:
        return None


# ---------- reconocer la entrega ----------

def _aviso(texto: str) -> str | None:
    t = normalizar(texto).strip(" .()")
    return next((k for k, patron in AVISOS.items() if re.fullmatch(patron, t)), None)


def titulo_y_aviso(titulo: str) -> tuple[str, str | None]:
    """"Taller 2 - Due" -> ("Taller 2", "vence"). Solo quita un aviso que conoce."""
    titulo = re.sub(r"\s+", " ", titulo or "").strip()
    titulo = re.sub(r"\s*-?\s*Requires Respondus LockDown Browser", "", titulo, flags=re.I)
    m = re.match(r"^(.+?)(?:\s+[-–—|]\s*|:\s+|\s+\()([^-–—|:()]{2,45})\)?$", titulo)
    if m and (a := _aviso(m[2])):
        return m[1].strip(), a
    m = re.match(r"^([^-–—|:()]{2,45}):\s+(.+)$", titulo)       # "Vence: Taller 2"
    if m and (a := _aviso(m[1])):
        return m[2].strip(), a
    return titulo, None


def _tipo(titulo: str, url: str) -> str | None:
    t = normalizar(titulo)
    return (next((k for k, patron in TIPOS if re.search(rf"\b(?:{patron})\b", t)), None)
            or next((k for k, parte in ENLACES if parte in url), None))


def _palabras(s: str) -> tuple[list[str], set[str]]:
    """Las palabras que dicen algo y, aparte, el numero romano del curso."""
    todas = re.findall(r"[a-z]+", normalizar(s))
    return [p for p in todas if len(p) >= 4], {p for p in todas if p in ("i", "ii", "iii", "iv")}


def _por_nombre(curso: str, materias: list[dict]) -> str | None:
    """La materia que mas palabras comparte: "CALCULO AVANZ" es Calculo Avanzado, no Calculo."""
    dichas, romano = _palabras(curso)
    puntajes = []
    for m in materias:
        suyas, su_romano = _palabras(m["nombre"])
        comunes = sum(any(a.startswith(b) or b.startswith(a) for b in dichas) for a in suyas)
        if suyas and comunes / len(suyas) >= 0.6 and not (romano and su_romano and romano != su_romano):
            puntajes.append((comunes, m["codigo"]))
    puntajes.sort(reverse=True)
    if not puntajes or (len(puntajes) > 1 and puntajes[0][0] == puntajes[1][0]):
        return None                                             # ninguna, o no se sabe cual
    return puntajes[0][1]


def _materia(ev: dict, materias: list[dict]) -> str | None:
    lugar, categorias, titulo, detalle = (normalizar(re.sub(r"https?://\S+", " ", _campo(ev, c)))
                                          for c in ("location", "categories", "summary", "description"))
    curso, todo = f"{lugar} | {categorias}", f"{lugar} | {categorias} | {titulo} | {detalle}"
    for m in materias:
        partes = re.fullmatch(r"([a-z]+)(\d+)", normalizar(m["codigo"]))
        if partes and re.search(rf"(?<![a-z0-9]){partes[1]}[\W_]*{partes[2]}(?!\d)", todo):
            return m["codigo"]
    for m in materias:                                          # suelto, un NRC se confunde con un ano
        nrc = re.escape(normalizar(m.get("nrc") or ""))
        if nrc and (re.search(rf"(?<!\d){nrc}(?!\d)", curso) or re.search(rf"\bnrc\W*{nrc}(?!\d)", todo)):
            return m["codigo"]
    if codigo := _por_nombre(curso, materias):
        return codigo
    for m in sorted(materias, key=lambda x: -len(x["nombre"])):
        nombre = normalizar(m["nombre"])
        if len(nombre) >= 6 and re.search(rf"\b{re.escape(nombre)}\b", f"{titulo} | {detalle}"):
            return m["codigo"]
    return None


def entregas(ics: str, materias: list[dict]) -> tuple[list[dict], list[dict]]:
    """
    materias: [{codigo, nrc, nombre}] del semestre activo.
    Devuelve (entregas, resto). Una entrega: {uid, materia, titulo, tipo, fecha, url}.
    El resto trae el motivo: sin materia, solo abre, no parece una entrega...
    """
    leidos, resto = [], []
    for ev in eventos(ics):
        original, fecha = _campo(ev, "summary"), _fecha(ev)
        titulo, aviso = titulo_y_aviso(original)
        enlaces = re.findall(r"https://[^\s<>\"']+", _campo(ev, "url") + " " + _campo(ev, "description"))
        url = next((u for u in enlaces if "/d2l/" in u), enlaces[0] if enlaces else "").rstrip(").,;")
        url = "" if "token=" in url else url.replace("(", "%28").replace(")", "%29")   # uno con clave no se guarda
        materia, tipo = _materia(ev, materias), _tipo(titulo, url)
        motivo = ("sin fecha" if not fecha or not titulo
                  else "cancelado" if _campo(ev, "status").upper() == "CANCELLED"
                  else "materia desconocida" if not materia
                  else "solo dice cuándo abre" if aviso == "abre"
                  else "no parece una entrega" if not aviso and not tipo else None)
        if motivo:
            resto.append({"titulo": original, "motivo": motivo, "fecha": fecha,
                          "curso": _campo(ev, "location") or _campo(ev, "description").split("\n")[0][:80]})
            continue
        if aviso and (fecha.hour, fecha.minute) == (0, 0):
            fecha -= timedelta(minutes=1)                       # las 12 de la noche del 10 es el 9
        leidos.append({"uid": _campo(ev, "uid"), "materia": materia, "titulo": titulo[:160], "tipo": tipo or "entrega",
                       "fecha": fecha, "url": url or None, "aviso": aviso, "original": original})

    # Un quiz trae cuando vence y cuando cierra: vale lo primero.
    vencen = {(e["materia"], normalizar(e["titulo"])) for e in leidos if e["aviso"] == "vence"}
    salida, vistos = [], set()
    for e in sorted(leidos, key=lambda e: e["fecha"]):
        clave = (e["materia"], normalizar(e["titulo"]))
        if e["aviso"] == "cierra" and clave in vencen:
            resto.append({"titulo": e["original"], "motivo": "ya está su vencimiento", "fecha": e["fecha"], "curso": e["materia"]})
            continue
        if (*clave, e["fecha"]) in vistos:
            continue
        vistos.add((*clave, e["fecha"]))
        salida.append(e)
    # Varias con el mismo nombre ("Quiz" cada semana): la fecha las distingue.
    cuantas: dict[tuple, int] = {}
    for e in salida:
        k = (e["materia"], normalizar(e["titulo"]))
        cuantas[k] = cuantas.get(k, 0) + 1
    for e in salida:
        if cuantas[(e["materia"], normalizar(e["titulo"]))] > 1:
            e["titulo"] += f" ({e['fecha'].day} {MESES[e['fecha'].month - 1]})"
        e["uid"] = e["uid"] or hashlib.sha1(f"{e['materia']}|{e['titulo']}|{e['fecha']}".encode()).hexdigest()
        del e["aviso"], e["original"]
    return salida, resto
