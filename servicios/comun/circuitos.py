"""
Leer circuitos de Logisim (.circ) y pasarlos a texto.

El archivo solo trae componentes y cables con coordenadas. Aqui se sabe donde
queda cada pata de cada componente, se sigue el cable y se escribe lo que el
dibujo dice:

    Entradas: R, S. Salidas: Q, not_Q.
    Q = NOR(R, not_Q)
    not_Q = NOR(Q, S)

leer(ruta) devuelve un texto por circuito del archivo. Si de un componente no
se conocen las patas, se dice con que esta conectado y nada mas: nunca se
inventa una conexion. sueltos() mide que tanto se entendio: los cables que
terminan donde no se conoce ninguna pata.
"""

import re
from collections import Counter, defaultdict
from pathlib import Path
from xml.etree import ElementTree

MAX_LARGO = 150            # una expresion mas larga se parte con un nombre intermedio
MAX_IGUALES = 3            # de una misma forma (64 celdas iguales) se muestran estas
MAX_CONTENIDO = 400        # letras del contenido de una memoria

COMPUERTAS = {"AND Gate": "AND", "OR Gate": "OR", "NAND Gate": "NAND", "NOR Gate": "NOR",
              "XOR Gate": "XOR", "XNOR Gate": "XNOR"}
NOMBRES = {
    "NOT Gate": "NOT", "Buffer": "buffer", "Controlled Buffer": "buffer de tres estados",
    "Controlled Inverter": "inversor de tres estados", "Multiplexer": "multiplexor",
    "Demultiplexer": "demultiplexor", "Decoder": "decodificador", "Priority Encoder": "codificador de prioridad",
    "Register": "registro", "Counter": "contador", "Shift Register": "registro de desplazamiento",
    "D Flip-Flop": "flip-flop D", "T Flip-Flop": "flip-flop T", "J-K Flip-Flop": "flip-flop JK",
    "S-R Flip-Flop": "flip-flop SR", "RAM": "memoria RAM", "ROM": "memoria ROM", "Adder": "sumador",
    "Subtractor": "restador", "Multiplier": "multiplicador", "Divider": "divisor", "Negator": "negador",
    "Comparator": "comparador", "Bit Extender": "extensor de bits", "Constant": "constante",
    "Clock": "reloj", "Button": "boton", "LED": "LED", "Probe": "sonda", "Splitter": "separador de bits",
    "Hex Digit Display": "display hexadecimal", "7-Segment Display": "display de 7 segmentos",
    "Keyboard": "teclado", "TTY": "pantalla de texto", "DotMatrix": "matriz de LED", "Joystick": "joystick",
    "Power": "1 fijo", "Ground": "0 fijo", "Pull Resistor": "resistencia", "Transistor": "transistor",
    "Random": "generador aleatorio", "Bit Selector": "selector de bit", "Shifter": "desplazador",
}
SOLO_DIBUJO = {"Text", "Tunnel", "Pin"}


def _punto(s: str) -> tuple[int, int]:
    x, y = s.strip("() ").split(",")
    return int(x), int(y)


def _atras(cara: str, ax: int, dy: int) -> tuple[int, int]:
    """Un punto a ax por detras de la salida, segun hacia donde mira."""
    return {"west": (ax, dy), "north": (dy, ax), "south": (dy, -ax)}.get(cara, (-ax, dy))


def _girar(cara: str, x: int, y: int) -> tuple[int, int]:
    return {"north": (y, -x), "west": (-x, -y), "south": (-y, x)}.get(cara, (x, y))


class Pieza:
    """Un componente ya con sus patas: [(papel, es_salida, punto)]."""

    def __init__(self, nodo, librerias=()):
        self.tipo = nodo.get("name")
        self.sub = nodo.get("lib") is None or nodo.get("lib") in librerias
        self.loc = _punto(nodo.get("loc"))
        self.a = {x.get("name"): x.get("val") if x.get("val") is not None else (x.text or "") for x in nodo.findall("a")}
        self.cara = self.a.get("facing", "east")
        self.rotulo = " ".join((self.a.get("label") or "").split())
        self.patas: list[tuple[str, bool, tuple[int, int]]] = []
        self.conocida = True

    def num(self, k, omision):
        try:
            return int(self.a.get(k, omision), 0) if isinstance(self.a.get(k), str) else omision
        except ValueError:
            return omision

    def poner(self, papel, sale, d):
        self.patas.append((papel, sale, (self.loc[0] + d[0], self.loc[1] + d[1])))


def _patas(p: Pieza, circuitos: dict) -> None:
    """Donde queda cada pata, segun el codigo de Logisim 2.7."""
    t, c = p.tipo, p.cara
    if p.sub:
        for papel, sale, d in circuitos[t].contorno() if t in circuitos else []:
            p.poner(papel, sale, _girar(c, *d))
        p.conocida = t in circuitos
    elif t in COMPUERTAS:
        n, lado = p.num("inputs", 5), p.num("size", 50)
        eje = lado + (10 if t in ("XOR Gate", "XNOR Gate") else 0) + (10 if t in ("NAND Gate", "NOR Gate", "XNOR Gate") else 0)
        if n <= 3:
            ini, paso, par = (-5, 10, 10) if lado < 40 else (-10, 20, 20) if lado < 60 or n <= 2 else (-15, 30, 30)
        else:
            ini, paso, par = (-5, 20, 0) if n == 4 and lado >= 60 else (-5, 10, 10)
        p.poner("", True, (0, 0))
        for i in range(n):
            dy = ini * (n - 1) + paso * i if n % 2 else ini * n + paso * i + (par if i >= n / 2 else 0)
            negada = p.a.get(f"negate{i}") == "true"
            p.poner("!" if negada else "", False, _atras(c, eje + (10 if negada else 0), dy))
    elif t in ("NOT Gate", "Buffer"):
        p.poner("", True, (0, 0))
        p.poner("", False, _atras(c, p.num("size", 30) if t == "NOT Gate" else 20, 0))
    elif t in ("Controlled Buffer", "Controlled Inverter"):
        p.poner("", True, (0, 0))
        p.poner("", False, _atras(c, 20 if t == "Controlled Buffer" else 30, 0))
        izquierda = (c in ("south", "west")) == (p.a.get("control") == "left")
        p.poner("control", False, _atras(c, 10, 10 if izquierda else -10))
    elif t in ("Multiplexer", "Demultiplexer"):
        mux = t == "Multiplexer"
        n, s = 1 << p.num("select", 1), -1 if p.a.get("selloc") == "tr" else 1
        m = -1 if not mux else 1                    # el demultiplexor mira al reves
        medio, fondo, alto = n // 2 * 10, 30 if n == 2 else 40, 20 if n == 2 else n // 2 * 10
        p.poner("", mux, (0, 0))
        for i in range(n):
            p.poner(str(i), not mux, _atras(c, m * fondo, -medio + i * (20 if n == 2 else 10)))
        lado = s * alto if c in ("east", "west") else -s * alto
        p.poner("selector", False, _atras(c, m * 20, lado))
        if p.a.get("enable", "true") == "true":
            p.poner("habilita", False, _atras(c, m * 20 - 10 * m, lado))
    elif t == "Decoder":
        n, arriba = 1 << p.num("select", 1), p.a.get("selloc") == "tr"
        vertical = c in ("north", "south")
        p.poner("selector", False, (0, 0))
        for i in range(n):
            if n == 2:
                k = (-30 + 20 * i if arriba else 10 + 20 * i) if vertical else (10 + 20 * i if arriba else -30 + 20 * i)
            else:
                k = (-10 * n if arriba else 0) + 10 * i if vertical else (0 if arriba else -10 * n) + 10 * i
            p.poner(str(i), True, _atras(c, -10 if n == 2 else -20, k))
        if p.a.get("enable", "true") == "true":
            p.poner("habilita", False, _atras(c, 10, 0))
    elif t in ("Adder", "Subtractor", "Multiplier", "Divider"):
        p.poner("", True, (0, 0))
        p.poner("", False, (-40, -10))
        p.poner("", False, (-40, 10))
        p.poner("acarreo de entrada", False, (-20, -20))
        p.poner("acarreo", True, (-20, 20))
    elif t == "Comparator":
        for papel, dy in (("mayor", -10), ("igual", 0), ("menor", 10)):
            p.poner(papel, True, (0, dy))
        p.poner("", False, (-40, -10))
        p.poner("", False, (-40, 10))
    elif t in ("Bit Extender", "Negator"):
        p.poner("", True, (0, 0))
        p.poner("", False, (-40, 0))
        if p.a.get("type") == "input":
            p.poner("signo", False, (-20, -20))
    elif t in ("Register", "Counter"):
        p.poner("", True, (0, 0))
        for papel, d in (("dato", (-30, 0)), ("habilita", (-30, 10)), ("reloj", (-20, 20)), ("borrar", (-10, 20))):
            p.poner(papel, False, d)
        if t == "Counter":
            p.poner("cargar", False, (-30, -10))
            p.poner("llego al tope", True, (0, 10))
    elif t.endswith("Flip-Flop"):
        p.poner("", True, (0, 0))
        p.poner("negada", True, (0, 20))
        dos = {"J-K Flip-Flop": "JK", "S-R Flip-Flop": "SR"}.get(t)
        for papel, dy in ((dos[0], 0), (dos[1], 20), ("reloj", 10)) if dos else ((t[0], 20), ("reloj", 0)):
            p.poner(papel, False, (-40, dy))
        for papel, dx in (("borrar", -10), ("habilita", -20), ("poner en 1", -30)):
            p.poner(papel, False, (dx, 30))
    elif t in ("RAM", "ROM"):
        p.poner("", True, (0, 0))
        p.poner("direccion", False, (-140, 0))
        p.poner("seleccion", False, (-90, 40))
        if t == "RAM":
            for papel, d in (("leer", (-50, 40)), ("borrar", (-30, 40)), ("reloj", (-70, 40))):
                p.poner(papel, False, d)
            if p.a.get("bus") == "separate":
                p.poner("escribir", False, (-110, 40))
                p.poner("dato", False, (-140, 20))
    elif t == "Splitter":
        n, ap = p.num("fanout", 2), p.a.get("appear", "left")
        j = 0 if ap in ("center", "legacy") else 1 if ap == "right" else -1
        p.poner("bus", None, (0, 0))
        for i in range(n):
            if c in ("north", "south"):
                m = 1 if c == "north" else -1
                x0 = 10 * ((n + 1) // 2 - 1) if j == 0 else -10 if m * j < 0 else 10 * n
                p.poner(str(i), None, (x0 - 10 * i, -m * 20))
            else:
                m = -1 if c == "west" else 1
                y0 = -10 * (n // 2) if j == 0 else 10 if m * j > 0 else -10 * n
                p.poner(str(i), None, (m * 20, y0 + 10 * i))
    elif t == "Keyboard":
        p.poner("", True, (140, 10))
        p.poner("hay tecla", True, (130, 10))
        for papel, d in (("reloj", (0, 0)), ("leer", (10, 10)), ("borrar", (20, 10))):
            p.poner(papel, False, d)
    elif t == "TTY":
        for papel, d in (("dato", (0, -10)), ("reloj", (0, 0)), ("escribir", (10, 10)), ("borrar", (20, 10))):
            p.poner(papel, False, d)
    elif t in ("Clock", "Button", "Constant", "Power", "Ground"):
        p.poner("", True, (0, 0))
    elif t in ("LED", "Probe", "Hex Digit Display"):
        p.poner("", False, (0, 0))
        if t == "Hex Digit Display":
            p.poner("punto", False, (10, 0))
    elif t == "Pin":
        p.poner("", p.a.get("output") != "true", (0, 0))
    elif t == "Tunnel":
        p.poner("", None, (0, 0))
    else:
        p.conocida = t == "Text"


class Circuito:
    def __init__(self, nodo, librerias=()):
        self.nombre = nodo.get("name")
        self.cables = [(_punto(w.get("from")), _punto(w.get("to"))) for w in nodo.findall("wire")]
        self.piezas = [Pieza(c, librerias) for c in nodo.findall("comp") if c.get("loc")]
        self.dibujo = nodo.find("appear")
        self._contorno = None

    # ---------- como se ve por fuera, cuando se usa dentro de otro ----------

    def contorno(self) -> list[tuple[str, bool, tuple[int, int]]]:
        if self._contorno is None:
            self._contorno = self._dibujado() or self._por_omision()
        return self._contorno

    def _pines(self):
        return [p for p in self.piezas if p.tipo == "Pin"]

    def _papel(self, p):
        return p.rotulo or f"{'salida' if p.a.get('output') == 'true' else 'entrada'} {self._pines().index(p) + 1}"

    def _dibujado(self):
        if self.dibujo is None:
            return None

        def centro(n):
            return (int(n.get("x")) + int(n.get("width", 0)) // 2, int(n.get("y")) + int(n.get("height", 0)) // 2)
        ancla, puertos = self.dibujo.find("circ-anchor"), self.dibujo.findall("circ-port")
        if ancla is None or not puertos:
            return None
        ax, ay = centro(ancla)
        por_lugar = {p.loc: p for p in self._pines()}
        out = []
        for q in puertos:
            p = por_lugar.get(_punto(q.get("pin")))
            if p:
                x, y = centro(q)
                out.append((self._papel(p), p.a.get("output") == "true", (x - ax, y - ay)))
        return out

    def _por_omision(self):
        borde = defaultdict(list)                  # el lado opuesto a donde mira cada pin
        for p in self._pines():
            borde[{"east": "west", "west": "east", "north": "south", "south": "north"}[p.cara]].append(p)
        for lado, l in borde.items():
            l.sort(key=lambda p: p.loc if lado in ("north", "south") else p.loc[::-1])
        n = {k: len(borde[k]) for k in ("north", "south", "east", "west")}
        vert, horz = max(n["north"], n["south"]), max(n["east"], n["west"])

        def largo(este, otros):
            return 30 if este < 3 else 10 * este + (10 if otros else 0)

        def corre(k, opuesto, otros):
            mayor = max(n[k], n[opuesto])
            base = (10 if otros else 15) if mayor <= 1 else 10 if mayor == 2 else (10 if otros else 5)
            return base + 10 * ((mayor - n[k]) // 2)
        ancho, alto = largo(vert, horz), largo(horz, vert)
        ini = {"north": (corre("north", "south", horz), 0), "south": (corre("south", "north", horz), alto),
               "east": (ancho, corre("east", "west", vert)), "west": (0, corre("west", "east", vert))}
        ax, ay = next((ini[k] for k in ("east", "north", "west", "south") if n[k]), (0, 0))
        return [(self._papel(p), p.a.get("output") == "true",
                 (ini[k][0] - ax + (10 * i if k in ("north", "south") else 0), ini[k][1] - ay + (0 if k in ("north", "south") else 10 * i)))
                for k in ini for i, p in enumerate(borde[k])]

    # ---------- seguir los cables ----------

    def conectar(self, circuitos: dict) -> None:
        for p in self.piezas:
            p.patas = []
            _patas(p, circuitos)
        padre: dict = {}

        def raiz(x):
            padre.setdefault(x, x)
            while padre[x] != x:
                padre[x] = padre[padre[x]]
                x = padre[x]
            return x

        def unir(a, b):
            padre[raiz(a)] = raiz(b)
        filas, columnas = defaultdict(list), defaultdict(list)
        for a, b in self.cables:
            unir(a, b)
            (filas[a[1]] if a[1] == b[1] else columnas[a[0]]).append((a, b))
        puntos = {x for w in self.cables for x in w} | {q for p in self.piezas for _, _, q in p.patas}
        for x, y in puntos:                        # una pata o un cable a mitad de otro cable
            for a, b in filas.get(y, ()):
                if min(a[0], b[0]) < x < max(a[0], b[0]):
                    unir((x, y), a)
            for a, b in columnas.get(x, ()):
                if min(a[1], b[1]) < y < max(a[1], b[1]):
                    unir((x, y), a)
        for p in self.piezas:
            if p.tipo == "Tunnel" and p.rotulo:
                unir(p.loc, ("tunel", p.rotulo))
        self.red = raiz
        self.tocan = Counter(raiz(q) for p in self.piezas for _, _, q in p.patas)

    def sueltos(self) -> tuple[int, int]:
        """(puntas de cable sin una pata conocida, puntas de cable)."""
        grado = Counter(x for w in self.cables for x in w)
        patas = {q for p in self.piezas for _, _, q in p.patas}
        puntas = [x for x, g in grado.items() if g == 1]
        filas = [(a, b) for a, b in self.cables]
        medio = set()
        for x in puntas:
            if x not in patas and any(
                    (a[1] == b[1] == x[1] and min(a[0], b[0]) < x[0] < max(a[0], b[0]))
                    or (a[0] == b[0] == x[0] and min(a[1], b[1]) < x[1] < max(a[1], b[1])) for a, b in filas):
                medio.add(x)
        return sum(1 for x in puntas if x not in patas and x not in medio), len(puntas)

    # ---------- escribirlo ----------

    def texto(self) -> str:
        nombre: dict = {}                          # red -> como se llama
        manda: dict = {}                           # red -> (pieza, papel) que la produce
        usos = Counter()

        def llamar(red, n):
            if n and red not in nombre:
                nombre[red] = n
        pines = self._pines()
        for p in sorted(pines, key=lambda p: p.a.get("output") == "true"):
            llamar(self.red(p.loc), p.rotulo)
        for p in self.piezas:
            if p.tipo == "Tunnel":
                llamar(self.red(p.loc), p.rotulo)
        fijos = {"Clock": "reloj", "Power": "1", "Ground": "0"}
        for p in self.piezas:
            if p.tipo in fijos:
                llamar(self.red(p.loc), p.rotulo or fijos[p.tipo])
            elif p.tipo == "Constant":
                llamar(self.red(p.loc), p.a.get("value", "0x1"))
            elif p.tipo == "Button":
                llamar(self.red(p.loc), p.rotulo or "boton")
        for i, p in enumerate(pines, 1):
            llamar(self.red(p.loc), self._papel(p))
        for p in self.piezas:
            if p.tipo in SOLO_DIBUJO or p.tipo in fijos or p.tipo in ("Constant", "Button"):
                continue
            for papel, sale, q in p.patas:
                r = self.red(q)
                if sale:
                    manda.setdefault(r, (p, papel))
                elif sale is False:
                    usos[r] += 1

        # Lo que sale de un registro rotulado R0 se llama R0.
        rotulos = Counter(p.rotulo for p in self.piezas if p.tipo not in SOLO_DIBUJO)
        for p in self.piezas:
            sale = next((self.red(q) for papel, s, q in p.patas if s and not papel), None)
            if p.rotulo and rotulos[p.rotulo] == 1 and p.rotulo not in nombre.values() and manda.get(sale, (None,))[0] is p:
                llamar(sale, p.rotulo)

        intermedios = 0

        def nuevo():
            nonlocal intermedios
            intermedios += 1
            return f"n{intermedios}"

        separadores = [p for p in self.piezas if p.tipo == "Splitter"]
        uniones = []
        for _ in range(4):                         # un separador puede colgar de otro
            for p in separadores:
                bus = self.red(p.patas[0][2])
                partes = self._bits(p)
                if bus not in nombre and bus in manda and any(self.red(q) not in nombre and self.tocan[self.red(q)] > 1 for _, q in partes):
                    nombre[bus] = nuevo()
                if bus in nombre and not (bus not in manda and any(self.red(q) in manda for _, q in partes)):
                    for bits, q in partes:
                        if bits and self.red(q) not in manda and self.tocan[self.red(q)] > 1:
                            llamar(self.red(q), f"{nombre[bus]}[{bits}]")
        for p in separadores:
            bus = self.red(p.patas[0][2])
            partes = [(b, self.red(q)) for b, q in self._bits(p) if b and self.tocan[self.red(q)] > 1]
            if partes and any(nombre.get(r) != f"{nombre.get(bus)}[{b}]" for b, r in partes) and self.tocan[bus] > 1:
                if bus not in nombre:
                    nombre[bus] = nuevo()
                uniones.append((bus, partes))
                usos.update(r for _, r in partes)

        def simple(p):                             # se puede escribir dentro de otra expresion
            return p.tipo in COMPUERTAS or p.tipo == "NOT Gate"
        for p in self.piezas:                      # lo que hay que nombrar para poder decirlo
            salen = [self.red(q) for _, sale, q in p.patas if sale and self.tocan[self.red(q)] > 1]
            if p.tipo not in SOLO_DIBUJO and not (simple(p) and len(salen) == 1 and usos[salen[0]] == 1):
                for r in salen:
                    if r not in nombre:
                        nombre[r] = nuevo()
        lineas = []

        def valor(r, hondo=0):
            if r in nombre:
                return nombre[r]
            if r not in manda:
                return None
            e = expresion(manda[r][0], hondo + 1)
            if hondo >= 5 or len(e) > MAX_LARGO:
                nombre[r] = nuevo()
                lineas.append(f"{nombre[r]} = {e}")
                return nombre[r]
            return e

        def expresion(p, hondo=0):
            dentro = []
            for papel, sale, q in p.patas:
                if sale is not False or self.tocan[self.red(q)] < 2:
                    continue
                v = valor(self.red(q), hondo)
                if v is not None:
                    dentro.append(f"NOT({v})" if papel == "!" else f"{papel}={v}" if papel else v)
            que = p.tipo if p.sub else COMPUERTAS.get(p.tipo) or NOMBRES.get(p.tipo, p.tipo)
            if p.rotulo and p.tipo not in COMPUERTAS and p.tipo != "NOT Gate" and p.rotulo not in nombre.values():
                que += f" «{p.rotulo}»"
            return f"{que}({', '.join(dentro)})"

        for p in sorted(self.piezas, key=lambda p: p.loc[::-1]):
            if p.tipo in SOLO_DIBUJO | {"Splitter", "Clock", "Constant", "Button", "Power", "Ground", "Probe"} or not p.conocida:
                continue
            salen = [(papel, self.red(q)) for papel, sale, q in p.patas if sale and self.tocan[self.red(q)] > 1]
            if len(salen) == 1 and salen[0][1] not in nombre:
                continue                           # va dentro de la expresion que la usa
            entran = expresion(p)
            if not salen and entran.endswith("()"):
                continue
            izq = ", ".join(f"{papel}: {nombre[r]}" if papel else nombre[r] for papel, r in salen)
            lineas.append(f"{izq} = {entran}" if izq else entran)
        for bus, partes in uniones:
            v = [(b, valor(r)) for b, r in partes]
            v = [(b, x) for b, x in v if x and x != f"{nombre[bus]}[{b}]"]
            if v:
                lineas.append(f"{nombre[bus]} reune " + ", ".join(f"bit {b}={x}" if ":" not in b else f"bits {b}={x}" for b, x in v))
        # Una salida cuyo cable ya tenia el nombre de una entrada o de otro tunel.
        for p in pines:
            otro = nombre.get(self.red(p.loc))
            if p.a.get("output") == "true" and p.rotulo and otro != p.rotulo:
                lineas.append(f"{p.rotulo} = {otro}")

        def ancho(p):
            w = p.num("width", 1)
            return f"{self._papel(p)} ({w} bits)" if w > 1 else self._papel(p)
        entradas = [ancho(p) for p in pines if p.a.get("output") != "true"]
        salidas = [ancho(p) for p in pines if p.a.get("output") == "true"]
        cuantos = Counter((p.tipo if p.sub else COMPUERTAS.get(p.tipo) or NOMBRES.get(p.tipo, p.tipo))
                          for p in self.piezas if p.tipo not in SOLO_DIBUJO)
        notas = [" ".join((p.a.get("text") or "").split()) for p in sorted(self.piezas, key=lambda p: p.loc[::-1]) if p.tipo == "Text"]
        out = [f"Circuito {self.nombre}"]
        if entradas or salidas:
            out.append(" ".join(f"{t}: {', '.join(l)}." for t, l in (("Entradas", entradas), ("Salidas", salidas)) if l))
        if cuantos:
            out.append("Componentes: " + ", ".join(f"{n} {k}" for k, n in cuantos.most_common()) + ".")
        if any(notas):
            out.append("Notas del dibujo: " + ". ".join(dict.fromkeys(n for n in notas if n)))
        out += _sin_repetir(lineas)
        for p in self.piezas:
            dato = " ".join((p.a.get("contents") or "").split())
            if p.tipo in ("RAM", "ROM") and len(dato.split()) > 3:
                out.append(f"Contenido de la {NOMBRES[p.tipo]}{f' «{p.rotulo}»' if p.rotulo else ''} ({dato.partition(':')[0]}):"
                           f"{dato.partition(':')[2][:MAX_CONTENIDO]}{'…' if len(dato) > MAX_CONTENIDO else ''}")
        return "\n".join(out) if len(out) > 1 else ""

    def _bits(self, p: Pieza) -> list[tuple[str, tuple[int, int]]]:
        """De cada punta de un separador, que bits lleva ("3" o "7:4")."""
        n, total = p.num("fanout", 2), p.num("incoming", 2)
        # Sin decirlo, Logisim reparte los bits lo mas parejo posible.
        donde, cada, sobran = [], total // n, total % n
        if n >= total:
            donde = list(range(total))
        else:
            for i in range(n):
                donde += [i] * (cada + (1 if i < sobran else 0))
        for b in range(total):
            v = p.a.get(f"bit{b}")
            if v is not None:
                donde[b] = int(v) if v.isdigit() else None
        out = []
        for i in range(n):
            bits = [b for b in range(total) if donde[b] == i]
            seguidos = bits and bits == list(range(bits[0], bits[-1] + 1))
            out.append(("" if not bits else str(bits[0]) if len(bits) == 1 else f"{bits[-1]}:{bits[0]}" if seguidos
                        else ",".join(map(str, bits)), p.patas[i + 1][2]))
        return out


def _sin_repetir(lineas: list[str]) -> list[str]:
    """64 celdas iguales se cuentan; no se escriben 64 veces."""
    out, vistas, donde = [], Counter(), {}
    for l in lineas:
        izq, _, der = l.partition(" = ")
        forma = re.sub(r"\d+", "#", (der or izq))
        vistas[forma] += 1
        if vistas[forma] <= MAX_IGUALES:
            donde[forma] = len(out)
            out.append(l)
    for forma, i in donde.items():
        if vistas[forma] > MAX_IGUALES:
            out[i] += f"  (y {vistas[forma] - MAX_IGUALES} mas con la misma forma)"
    return out


def abrir(ruta: Path, vistos: frozenset = frozenset()) -> tuple[dict[str, Circuito], str]:
    """Los circuitos del archivo, ya conectados, y el nombre del principal."""
    raiz = ElementTree.parse(ruta).getroot()
    # Un circuito guardado en otro archivo y usado como libreria: solo se busca
    # en la misma carpeta, diga lo que diga la ruta.
    ajenos, librerias = {}, set()
    for l in raiz.findall("lib"):
        otra = ruta.parent / re.split(r"[\\/]", l.get("desc", ""))[-1].removeprefix("file#")
        if l.get("desc", "").startswith("file#"):
            librerias.add(l.get("name"))
            if otra.is_file() and otra.name not in vistos | {ruta.name}:
                ajenos |= abrir(otra, vistos | {ruta.name})[0]
    circuitos = {n.get("name"): Circuito(n, librerias) for n in raiz.findall("circuit")}
    for c in circuitos.values():
        c.conectar({**ajenos, **circuitos})
    principal = raiz.find("main")
    return circuitos, principal.get("name") if principal is not None else ""


def leer(ruta: Path) -> list[str]:
    circuitos, principal = abrir(ruta)
    textos = [(n, c.texto()) for n, c in circuitos.items()]
    textos = [(n, t) for n, t in textos if t]
    if not textos:
        return []
    varios = f"Archivo de Logisim con {len(textos)} circuitos; el principal es {principal}.\n" if len(textos) > 1 else ""
    return [(varios if i == 0 else "") + t for i, (_, t) in enumerate(textos)]
