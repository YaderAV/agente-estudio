#!/usr/bin/env python3
"""
Genera la SEMILLA publica del agente a partir de la carpeta real de un semestre.

Que copia (y nada mas):
  - las transcripciones de clase: CODIGO_AAAA-MM-DD*.txt dentro de carpetas
    "Clases", solo de materias que esten en el YAML;
  - una version limpia del YAML del semestre.

Todo lo demas de la carpeta se queda fuera: proyectos personales, codigo,
.env, notas, audios, videos, documentos, carpetas de herramientas.

Que limpia en las transcripciones:
  - nombres de personas            -> [nombre]
  - llamados a lista               -> [llamado a lista omitido]
  - tramos marcados a mano         -> [fragmento personal omitido]
  - correos, telefonos, enlaces con ruta, numeros de documento, claves
  - alucinaciones conocidas de Whisper (subtitulos inventados en silencios)

Que limpia en el YAML: profesores, NRC y salones. Se conservan codigos,
nombres de materia, horario, proyectos y preferencias.

Los nombres concretos a tachar (companeros, apellidos poco comunes) NO van
en este archivo: van en un YAML privado que git ignora, por ejemplo
semestres/semilla-privado.yaml:

    nombres: [Fulano, Mengano]          # se suman a las listas genericas
    proteger: ["Juan Valdez"]           # frases que NO se tachan
    omitir:                             # tramos a quitar a mano
      - { archivo: GPY1012_2026-08-12, desde_seg: 625, hasta_seg: 738,
          motivo: "anecdota de salud" }

Uso, desde la raiz del repo:

    python scripts/generar_semilla.py --carpeta "C:/Users/yo/Desktop/6to semestre" \\
        --yaml semestres/6to-semestre.yaml --privado semestres/semilla-privado.yaml

Escribe en semilla/ (o --salida). Es reproducible: borra y rehace solo lo
que el mismo script genero antes.
"""

import argparse
import re
import shutil
import sys
from collections import Counter
from pathlib import Path

import yaml

MARCA = ".generado-por-generar_semilla"
RE_ARCHIVO = re.compile(r"^(?P<codigo>[A-Za-z]{3}\d{4})_\d{4}-\d{2}-\d{2}")
RE_LINEA = re.compile(r"^\[(\d+(?:\.\d+)?)s\s*->\s*(\d+(?:\.\d+)?)s\]\s*(.*)$")

# ------------------------------------------------------------------
# Listas genericas (no personales). Se excluyen a proposito los nombres
# que tambien son palabras comunes (Rosa, Luz, Paz, Cruz, Mesa, Torres,
# Flores, Rios...): con mayuscula al inicio de frase darian falsos
# positivos. Si en un semestre aparecen como nombres, van a la lista
# privada.
# ------------------------------------------------------------------
NOMBRES_PILA = set("""
Adriana Alberto Alejandra Alejandro Alexander Alexandra Alfredo Alicia Alvaro Álvaro
Ana Andrea Andrés Andres Ángel Angel Angela Ángela Angie Antonio Arturo Beatriz
Brayan Bryan Camila Camilo Carla Carlos Carmen Carolina Catalina
Cristian Christian Cristina Daniel Daniela Danna Dani Danny David Diana Diego
Eduardo Elena Eli Eliana Elkin Enrique Esteban Estefanía Estefania Fabián Fabian
Felipe Fernanda Fernando Francisco Gabriel Gabriela Germán German Gustavo Hernán
Hernan Héctor Hector Hugo Isabel Isabella Iván Ivan Jaime Javier Jefferson
Jennifer Jessica Jesús Jhon Jhonatan Johana Jonathan Jorge José Jose Joseph
Josué Juan Juana Julián Julian Juliana Julio Julia Karen Karina Katherine Kevin
Laura Leidy Leonardo Liliana Lina Lisa Lorena Lucas Lucía Lucia Luis Luisa
Manuel Marcela Marcos Margarita María Maria Mariana Mari Mario Marta Martha
Martín Martin Mateo Mauricio Melissa Miguel Mónica Monica Natalia Nelson Nicolás
Nicolas Nicole Óscar Oscar Pablo Paola Patricia Paula Pedro Rafael Ramiro Raúl
Raul Ricardo Rocío Rocio Rodrigo Rubén Ruben Salomé Samuel Sandra Santiago Sara
Sebastián Sebastian Sergio Silvia Simón Sofía Sofia Stefany Tatiana Tomás
Valentina Valeria Valerie Valery Vanessa Verónica Veronica Vicente Víctor Victor
Viviana Wilmar Wilson Ximena Yeison Yesid Yuliana Claudio Montserrat Jener
""".split())

APELLIDOS = set("""
Acosta Agudelo Aguilar Aguirre Alvarado Álvarez Alvarez Amaya Arango Arias Ariza
Ávila Avila Barraza Barrios Bermúdez Bernal Bolaño Bustamante Cabrera Camacho
Cárdenas Cardenas Castañeda Castro Cepeda Charris Chávez Chavez Contreras Correa
Cortés Díaz Diaz Domínguez Dominguez Duarte Escobar Espinosa Estrada
Fernández Fernandez Figueroa Gaitán García Garcia Gaviria Gómez Gomez González
Gonzalez Gutiérrez Gutierrez Guevara Guzmán Guzman Henao Hernández Hernandez
Herrera Hurtado Jaramillo Jiménez Jimenez Londoño López Lopez Lozano Maldonado
Márquez Marquez Martínez Martinez Medina Mejía Mejia Mendoza Miranda Molina
Montoya Morales Moreno Muñoz Munoz Navarro Núñez Nunez Ortega Ortiz Osorio
Ospina Pacheco Padilla Parra Patiño Pérez Perez Pineda Polanco Quintero
Quiroz Ramírez Ramirez Restrepo Rodríguez Rodriguez Rojas Romero
Ruiz Salazar Salcedo Sánchez Sanchez Sandoval Silva Solano Suárez Suarez Tovar
Trujillo Uribe Vargas Vásquez Vasquez Velasco Velásquez Vergara
Zapata
""".split())

# Personas publicas y lugares que se citan en clase: no se tachan.
PROTEGER = [
    "Bill Gates", "Steve Jobs", "Steve Wozniak", "Andrew Tanenbaum", "Andrew S. Tanenbaum",
    "Linus Torvalds", "Robert Metcalfe", "Bob Metcalfe", "Claude Shannon", "Richard Hamming",
    "Alan Turing", "Edgar Codd", "Edgar F. Codd", "Tim Berners-Lee", "Vint Cerf",
    "John von Neumann", "Von Neumann", "Dennis Ritchie", "Ken Thompson", "Mark Zuckerberg",
    "Elon Musk", "Jeff Bezos", "Carlos Slim", "Isaac Newton", "Albert Einstein",
    "Gabriel García Márquez", "García Márquez", "Simón Bolívar", "Juan Valdez",
    "San Juan", "Santa Marta", "Santa María", "San José", "San Andrés", "Santa Fe",
    "San Francisco", "San Pablo", "Sao Paulo", "Santiago de Chile", "Santiago de Cali",
    "Puerto Colombia", "Reed-Solomon", "Reed Solomon",
]

# Whisper a veces escribe nombres en minuscula ("negocie con diego"). Esos
# tambien se tachan, salvo los que en minuscula son palabras comunes.
COMUNES_MINUSCULA = set("""
moreno romero cortés cortes rojas parra correa arias espinosa hurtado lozano
barrios fuentes reina gallego amador cuesta peña cesta anillos gamba reza
julio marcos lisa ángel angel rocío rocio margarita simón carmen miranda
vila camilo jose saúl saul
""".split())  # vila = "VLAN", jose = "hops", camilo = "n-esimo": errores de Whisper

# Despues de un nombre de pila, estas palabras con mayuscula NO son apellidos.
NO_APELLIDO = set("""
Corte Parcial Packet Tracer Cisco Excel Windows Linux Internet Universidad Profe
Profesor Profesora Ok Listo Bueno Bien Gracias Entonces Exacto Claro Perfecto
""".split())

ALUCINACIONES = re.compile(
    r"subt[ií]tulos (realizados|en espa[ñn]ol|por la comunidad)|Iglesia de Jesucristo"
    r"|Amara\.org|suscr[ií]bete al canal|dale like", re.I)

REGLAS = [  # (nombre en el reporte, patron, reemplazo)
    ("correo", re.compile(r"[\w.+-]+@[\w-]+\.[\w.-]+"), "[correo]"),
    ("enlace", re.compile(r"https?://\S+|www\.\S+/\S+"), "[enlace]"),
    # celular colombiano; sin punto alrededor para no confundirlo con 3.318.300.200 pesos
    ("telefono", re.compile(r"(?<![\d.])(?:\+?57[\s-]?)?3\d{2}[\s-]?\d{3}[\s-]?\d{4}(?![\d.])"), "[teléfono]"),
    # 8 a 10 digitos seguidos que no son un codigo binario/ternario de clase
    ("documento", re.compile(r"(?<![\d.])(?![012]+(?![\d.]))[1-9]\d{7,9}(?![\d.])"), "[número]"),
    ("clave", re.compile(r"AKIA[0-9A-Z]{12,}|AIza[\w-]{20,}|sk-[\w-]{16,}|gh[pousr]_\w{20,}"
                         r"|xox[abp]-[\w-]+|-----BEGIN [A-Z ]+-----"), "[clave omitida]"),
]

PALABRA_MAY = r"[A-ZÁÉÍÓÚÑ][a-záéíóúñü]+"
RE_RACHA = re.compile(rf"(?<![\w\[]){PALABRA_MAY}(?:\s+(?:de\s+(?:la\s+|los\s+)?|del\s+)?{PALABRA_MAY})*")
PERMITIDAS_LISTA = {"de", "del", "la", "los", "el", "y", "está", "esta", "no", "vino",
                    "aquí", "aqui", "acá", "aca", "presente", "estuvo", "vi", "lo"}
RE_RESPUESTA_LISTA = re.compile(r"\W*(presente|aqu[ií]|ac[aá]|no est[aá]|no vino|estuvo|"
                                r"falt[oó]|no lo vi)\W*", re.I)


class Limpiador:
    def __init__(self, extra_nombres, extra_proteger):
        self.pila = NOMBRES_PILA | {n for n in extra_nombres if " " not in n}
        self.todos = self.pila | APELLIDOS
        frases = sorted(set(PROTEGER) | set(extra_proteger), key=len, reverse=True)
        self.re_proteger = re.compile("|".join(re.escape(f) for f in frases)) if frases else None
        minus = sorted({n.lower() for n in self.todos} - COMUNES_MINUSCULA, key=len, reverse=True)
        self.re_minuscula = re.compile(r"(?<![\w\[])(?:" + "|".join(map(re.escape, minus)) + r")(?![\w\]])")
        self.conteo = Counter()

    # ---- nombres -------------------------------------------------
    def _racha(self, m):
        palabras = re.split(r"(\s+)", m.group(0))   # conserva los espacios
        salida, i, tachado = [], 0, False
        while i < len(palabras):
            w = palabras[i]
            if w.isspace() or w in ("de", "del", "la", "los"):
                salida.append(w)
                i += 1
                continue
            if w in self.pila:
                # nombre de pila + hasta 3 palabras con mayuscula = una persona
                salida.append("[nombre]")
                tachado = True
                i += 1
                tomadas = 0
                while i + 1 < len(palabras) and tomadas < 3:
                    sep, sig = palabras[i], palabras[i + 1]
                    if not sep.isspace() or not re.fullmatch(PALABRA_MAY, sig) or sig in NO_APELLIDO:
                        break
                    i += 2
                    tomadas += 1
                continue
            if w in self.todos:
                salida.append("[nombre]")
                tachado = True
            else:
                salida.append(w)
            i += 1
        if tachado:
            self.conteo["nombres"] += 1
        texto = "".join(salida)
        return re.sub(r"\[nombre\](?:\s+(?:de\s+|del\s+)?\[nombre\])+", "[nombre]", texto)

    def nombres(self, texto):
        guardadas = []
        if self.re_proteger:
            def guardar(m):
                guardadas.append(m.group(0))
                return f"\x00{len(guardadas) - 1}\x00"
            texto = self.re_proteger.sub(guardar, texto)
        texto = RE_RACHA.sub(self._racha, texto)
        texto, n = self.re_minuscula.subn("[nombre]", texto)
        self.conteo["nombres"] += n
        return re.sub(r"\x00(\d+)\x00", lambda m: guardadas[int(m.group(1))], texto)

    def personas_en(self, texto):
        """Cuantas personas distintas nombra una linea (para llamados a lista)."""
        if self.re_proteger:
            texto = self.re_proteger.sub(" ", texto)
        personas = set()
        for m in RE_RACHA.finditer(texto):
            ws = [w for w in m.group(0).split() if w not in ("de", "del", "la", "los")]
            if ws and (ws[0] in self.pila or any(w in self.todos for w in ws)):
                personas.add(" ".join(ws))
        return len(personas)

    # ---- llamados a lista ----------------------------------------
    def es_linea_lista(self, texto):
        if RE_RESPUESTA_LISTA.fullmatch(texto):
            return True
        ws = re.sub(r"[¿?¡!.,;:]", " ", texto).split()
        if 0 < len(ws) <= 6 and any(w in self.todos for w in ws) and all(
                w[0].isupper() or w.lower() in PERMITIDAS_LISTA for w in ws):
            return True
        return self.personas_en(texto) >= 3       # lista dicha de corrido en una linea

    # ---- texto suelto --------------------------------------------
    def reglas(self, texto):
        for nombre, rx, rep in REGLAS:
            texto, n = rx.subn(rep, texto)
            if n:
                self.conteo[nombre] += n
        return texto


def leer_segmentos(texto):
    """(inicio, fin, texto) por linea; las lineas sin tiempo (cabeceras) van con None."""
    segs = []
    for linea in texto.splitlines():
        m = RE_LINEA.match(linea.strip())
        if m:
            segs.append((float(m.group(1)), float(m.group(2)), m.group(3).strip()))
        elif linea.strip():
            segs.append((None, None, linea.strip()))
    return segs


def fmt(seg):
    ini, fin, t = seg
    return t if ini is None else f"[{ini:.2f}s -> {fin:.2f}s]  {t}"


def limpiar_transcripcion(texto, lim: Limpiador, omitir):
    segs = leer_segmentos(texto)

    # 1. Tramos marcados a mano (por segundos).
    salida, dentro = [], None
    for s in segs:
        tramo = next((o for o in omitir if s[0] is not None
                      and o["desde_seg"] <= s[0] < o["hasta_seg"]), None)
        if tramo:
            if dentro is not tramo:
                salida.append([s[0], s[1], "[fragmento personal omitido]"])
                lim.conteo["tramos_omitidos"] += 1
                dentro = tramo
            else:
                salida[-1][1] = s[1]
            continue
        dentro = None
        salida.append(list(s))
    segs = [tuple(s) for s in salida]

    # 2. Alucinaciones de Whisper.
    antes = len(segs)
    segs = [s for s in segs if not ALUCINACIONES.search(s[2])]
    lim.conteo["alucinaciones"] += antes - len(segs)

    # 3. Llamados a lista: 3+ lineas de lista separadas por huecos de hasta
    #    3 lineas forman un bloque; una linea con 3+ personas basta sola.
    marcas = [s[0] is not None and lim.es_linea_lista(s[2]) for s in segs]
    fuertes = [s[0] is not None and lim.personas_en(s[2]) >= 3 for s in segs]
    tachar = [False] * len(segs)
    i = 0
    while i < len(segs):
        if not marcas[i]:
            i += 1
            continue
        grupo, j = [i], i + 1
        while j < len(segs) and j - grupo[-1] <= 4:
            if marcas[j]:
                grupo.append(j)
            j += 1
        if len(grupo) >= 3 or any(fuertes[k] for k in grupo):
            for k in range(grupo[0], grupo[-1] + 1):
                tachar[k] = True
        i = grupo[-1] + 1
    salida = []
    for s, t in zip(segs, tachar):
        if t:
            if salida and salida[-1][2] == "[llamado a lista omitido]":
                salida[-1][1] = s[1]
            else:
                salida.append([s[0], s[1], "[llamado a lista omitido]"])
                lim.conteo["llamados_a_lista"] += 1
        else:
            salida.append(list(s))

    # 4. Nombres y datos sueltos en lo que queda.
    lineas = []
    for ini, fin, t in salida:
        if not t.startswith("[") or ini is None:
            t = lim.nombres(lim.reglas(t))
        if t.strip():
            lineas.append(fmt((ini, fin, t)))
    return "\n".join(lineas) + "\n"


def limpiar_yaml(cfg):
    salones, nuevo = {}, {}
    s = dict(cfg["semestre"])
    nuevo["semestre"] = s
    materias = []
    for i, m in enumerate(cfg.get("materias") or [], 1):
        mm = {"codigo": m["codigo"], "nrc": str(9000 + i), "nombre": m["nombre"],
              "profesor": f"Docente de {m['nombre']}", "color": m.get("color")}
        if m.get("carpeta"):
            mm["carpeta"] = m["carpeta"]
        horario = []
        for b in m.get("horario") or []:
            bb = {"dia": b["dia"], "inicio": str(b["inicio"]), "fin": str(b["fin"])}
            if b.get("salon"):
                bb["salon"] = salones.setdefault(b["salon"], f"Aula {len(salones) + 1}")
            if b.get("modalidad"):
                bb["modalidad"] = b["modalidad"]
            horario.append(bb)
        if horario:
            mm["horario"] = horario
        materias.append(mm)
    nuevo["materias"] = materias
    nuevo["proyectos"] = cfg.get("proyectos") or []
    nuevo["ideas"] = []
    nuevo["eventos"] = []
    nuevo["preferencias"] = cfg.get("preferencias") or {}
    return nuevo


class _Dumper(yaml.SafeDumper):
    """Horas siempre entre comillas ("09:00"), como pide la configuracion."""


_Dumper.add_representer(str, lambda d, s: d.represent_scalar(
    "tag:yaml.org,2002:str", s, style="'" if re.fullmatch(r"\d{1,2}:\d{2}", s) else None))


CABECERA_YAML = """\
# =============================================================
# SEMILLA: semestre de ejemplo con datos reales anonimizados
# =============================================================
# Generado por scripts/generar_semilla.py a partir de la configuracion
# real del semestre. Profesores, NRC y salones son marcadores; codigos,
# materias, horario y proyectos son los reales.
#
# Cargar (ver semilla/LEEME.md):
#   docker compose run --rm cli configurar /datos/semestre.yaml
# =============================================================

"""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--carpeta", required=True, type=Path, help="carpeta real del semestre")
    ap.add_argument("--yaml", required=True, type=Path, help="YAML real del semestre")
    ap.add_argument("--privado", type=Path, help="YAML privado con nombres y tramos a omitir")
    ap.add_argument("--salida", type=Path, default=Path("semilla"))
    ap.add_argument("--solo", nargs="+", metavar="CLASE",
                    help="Solo estas transcripciones (nombre sin .txt). Es lo que se publica.")
    args = ap.parse_args()

    cfg = yaml.safe_load(args.yaml.read_text(encoding="utf-8"))
    priv = yaml.safe_load(args.privado.read_text(encoding="utf-8")) if args.privado else {}
    priv = priv or {}

    # Los nombres de los profesores del YAML real se tachan siempre.
    profes = {p for m in cfg.get("materias") or [] if m.get("profesor")
              for p in m["profesor"].split() if len(p) >= 3}
    lim = Limpiador(set(priv.get("nombres") or []) | profes, priv.get("proteger") or [])
    omitir = priv.get("omitir") or []

    codigos = {m["codigo"].upper() for m in cfg.get("materias") or []}
    nombre_carpeta = cfg["semestre"].get("carpeta") or args.carpeta.name
    destino = args.salida / nombre_carpeta
    if destino.exists():
        if not (destino / MARCA).exists():
            sys.exit(f"{destino} existe y no lo genero este script: no lo toco.")
        shutil.rmtree(destino)
    destino.mkdir(parents=True)
    (destino / MARCA).write_text("Carpeta generada; se borra y rehace en cada corrida.\n", encoding="utf-8")

    archivos = sorted(
        p for p in args.carpeta.rglob("*.txt")
        if any(x.lower() == "clases" for x in p.relative_to(args.carpeta).parts)
        and (m := RE_ARCHIVO.match(p.stem)) and m.group("codigo").upper() in codigos
        and (not args.solo or p.stem in args.solo)
        and not any(x.startswith(".") or x in ("node_modules", ".venv", "venv")
                    for x in p.relative_to(args.carpeta).parts))
    usados = set()
    print(f"{len(archivos)} transcripciones de {', '.join(sorted(codigos))}\n")
    for p in archivos:
        antes = Counter(lim.conteo)
        tramos = [o for o in omitir if o["archivo"] == p.stem]
        usados.update(o["archivo"] for o in tramos)
        limpio = limpiar_transcripcion(p.read_text(encoding="utf-8", errors="replace"), lim, tramos)
        rel = p.relative_to(args.carpeta)
        (destino / rel).parent.mkdir(parents=True, exist_ok=True)
        (destino / rel).write_text(limpio, encoding="utf-8", newline="\n")
        dif = {k: v - antes.get(k, 0) for k, v in lim.conteo.items() if v - antes.get(k, 0)}
        print(f"  {p.stem:60} {' '.join(f'{k}={v}' for k, v in sorted(dif.items()))}")

    for o in omitir:
        if o["archivo"] not in usados:
            print(f"\nAVISO: el tramo a omitir de {o['archivo']} no coincide con ningun archivo")

    (args.salida / "semestre.yaml").write_text(
        CABECERA_YAML + yaml.dump(limpiar_yaml(cfg), Dumper=_Dumper, sort_keys=False,
                                  allow_unicode=True),
        encoding="utf-8", newline="\n")

    print("\nTotal:", ", ".join(f"{k}={v}" for k, v in sorted(lim.conteo.items())))
    if lim.conteo.get("clave"):
        print("ATENCION: se encontraron cadenas con forma de clave de API. Revisa y rota esas claves.")
    print(f"Semilla escrita en {args.salida}/")


if __name__ == "__main__":
    main()
