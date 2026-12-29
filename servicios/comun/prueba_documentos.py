"""
Prueba del lector de codigo, circuitos y diagramas, con archivos inventados.
No usa la base ni la red:

    docker compose run --rm --entrypoint python cli prueba_documentos.py
"""

import tempfile
from pathlib import Path

import circuitos
import codigo
import documentos


def pieza(nombre, x, y, lib="1", **a):
    return (f'<comp {f"lib=%s" % chr(34) + lib + chr(34) if lib else ""} loc="({x},{y})" name="{nombre}">'
            + "".join(f'<a name="{k}" val="{v}"/>' for k, v in a.items()) + "</comp>")


def cable(*puntos):
    return "".join(f'<wire from="({a[0]},{a[1]})" to="({b[0]},{b[1]})"/>' for a, b in zip(puntos, puntos[1:]))


def entra(rotulo, x, y, **a):
    return pieza("Pin", x, y, "0", label=rotulo, **a)


def sale(rotulo, x, y, **a):
    return pieza("Pin", x, y, "0", label=rotulo, output="true", facing="west", **a)


def circ(*partes, libs=""):
    cuerpo = "".join(f'<circuit name="{n}">{c}</circuit>' for n, c in partes)
    return f'<project source="2.7.1"><lib desc="#Gates" name="1"/>{libs}<main name="{partes[0][0]}"/>{cuerpo}</project>'


LATCH = (entra("R", 100, 70) + entra("S", 100, 150) + sale("Q", 230, 80) + sale("not_Q", 230, 140)
         + pieza("NOR Gate", 200, 80, size=30, inputs=2) + pieza("NOR Gate", 200, 140, size=30, inputs=2)
         + cable((100, 70), (160, 70)) + cable((200, 80), (210, 80), (230, 80)) + cable((100, 150), (160, 150))
         + cable((200, 140), (210, 140), (230, 140)) + cable((210, 80), (210, 100), (140, 100), (140, 130), (160, 130))
         + cable((210, 140), (210, 120), (150, 120), (150, 90), (160, 90)))


def escribir(d: Path, nombre: str, texto: str) -> Path:
    r = d / nombre
    r.write_text(texto, encoding="utf-8")
    return r


def los_circuitos(d: Path):
    r = escribir(d, "latch.circ", circ(("Latch", LATCH)))
    t = circuitos.leer(r)[0]
    assert "Entradas: R, S. Salidas: Q, not_Q." in t and "Q = NOR(R, not_Q)" in t and "not_Q = NOR(Q, S)" in t, t
    assert circuitos.abrir(r)[0]["Latch"].sueltos()[0] == 0, "todas las puntas llegan a una pata"

    # Compuertas una dentro de otra, una entrada negada y un tunel en lugar de cable.
    t = circuitos.leer(escribir(d, "y.circ", circ(("Y", entra("A", 0, 10) + entra("B", 0, 30)
        + pieza("AND Gate", 60, 20, size=30, inputs=2, negate1="true") + cable((0, 10), (30, 10)) + cable((0, 30), (20, 30))
        + pieza("Tunnel", 60, 20, "0", label="") + pieza("NOT Gate", 90, 20) + pieza("Tunnel", 90, 20, "0", label="F")
        + pieza("Tunnel", 200, 200, "0", label="F") + sale("X", 200, 200)))))[0]
    assert "X = NOT(AND(A, NOT(B)))" in t or "F = NOT(AND(A, NOT(B)))" in t, t

    # Un bus que se reparte, y un multiplexor que elige con uno de sus bits.
    t = circuitos.leer(escribir(d, "mux.circ", circ(("Mux", entra("D", 0, 0, width=4) + pieza("Splitter", 0, 0, "0", incoming=4, fanout=4)
        + pieza("Multiplexer", 100, -30, "2", enable="false") + cable((20, -40), (70, -40)) + cable((20, -30), (60, -30), (60, -20), (70, -20))
        + cable((20, -10), (80, -10)) + sale("Z", 100, -30)))))[0]
    assert "Z = multiplexor(0=D[0], 1=D[1], selector=D[3])" in t, t

    # Un circuito dentro de otro, y otro que esta en un archivo aparte.
    uso = entra("P", 170, 80) + entra("T", 170, 90) + pieza("Latch", 200, 80, lib="{}") + sale("Sal", 200, 80)
    dentro = circuitos.leer(escribir(d, "uso.circ", circ(("Uso", uso.replace('lib="{}"', "")), ("Latch", LATCH))))
    fuera = circuitos.leer(escribir(d, "fuera.circ", circ(("Uso", uso.replace("{}", "9")), libs='<lib desc="file#latch.circ" name="9"/>')))
    assert len(dentro) == 2 and len(fuera) == 1
    for t in (dentro[0], fuera[0]):
        assert "Sal = Latch(R=P, S=T)" in t or "Q: Sal = Latch(R=P, S=T)" in t, t
    # Una libreria que se llama a si misma o que pide otra carpeta no cuelga ni se abre.
    escribir(d, "eco.circ", circ(("Eco", LATCH), libs='<lib desc="file#eco.circ" name="9"/><lib desc="file#../../latch2.circ" name="8"/>'))
    assert circuitos.leer(d / "eco.circ")

    # Sesenta y cuatro celdas iguales no son sesenta y cuatro renglones.
    muchas = "".join(entra(f"A{i}", 0, 100 * i) + pieza("NOT Gate", 30, 100 * i) + sale(f"B{i}", 30, 100 * i) for i in range(64))
    t = circuitos.leer(escribir(d, "64.circ", circ(("Muchas", muchas))))[0]
    assert t.count(" = NOT(") == 3 and "y 61 mas con la misma forma" in t, t


def el_codigo(d: Path):
    py = escribir(d, "a.py", "import os\n\n\n\nCLAVE_SECRETA = 'abc123'\nURL = 'postgres://yo:hola@db/x'\n\n\ndef uno(x):\n    if x:\n        return 1\n    return 2\n\n\n"
                             "# Suma dos.\ndef dos():\n    token = os.getenv('API_TOKEN', 'zzz')\n    return token\n" + "\n\ndef largo():\n" + "    x = 1\n" * 200)
    t, paginas, _ = documentos.fragmentos(py)
    todo = "\n".join(x["texto"] for x in t)
    assert paginas == 1 and "        return 1" in todo, "la sangria se conserva"
    assert not any(s in todo for s in ("abc123", "hola", "zzz")) and todo.count("(tapado)") == 3, todo[:400]
    crudo = py.read_text(encoding="utf-8").split("\n")
    for x in t:
        assert x["texto"].split("\n")[0] == codigo.tapar(crudo[x["pagina"] - 1]), "la linea citada es la del archivo"
        assert x["texto"].split("\n")[-1] == codigo.tapar(crudo[x["pagina_fin"] - 1])
        assert len(x["texto"]) <= codigo.LETRAS + 20
    assert any(x["texto"].startswith("# Suma dos.") or "# Suma dos.\ndef dos" in x["texto"] for x in t), "el comentario va con su funcion"

    assert documentos.fragmentos(escribir(d, "admin.py", "from django.contrib import admin\n\n# Register your models here.\n"))[0] == []
    assert documentos.fragmentos(escribir(d, "vacio.py", ""))[0] == []

    s = documentos.fragmentos(escribir(d, "foto.s", "_start:\n    movia r6, 1\n    br Fin\nFin:\n    br Fin\n    .data\nFOTO:\n" + "    .word 0x21a8\n" * 70000))[0]
    assert len(s) == 1 and s[0]["texto"].count(".word") == 2 and "69998 renglones de datos" in s[0]["texto"], s

    vhd = ("-- megafunction wizard: %ALTPLL%\n" + "-- Copyright (C) 2018. All rights reserved.\n" * 6
           + "ENTITY pll IS\n PORT (\n  a : IN STD_LOGIC;\n  c : OUT STD_LOGIC\n );\nEND pll;\nARCHITECTURE SYN OF pll IS\nBEGIN\nEND SYN;\n")
    t = documentos.fragmentos(escribir(d, "pll.vhd", vhd))[0]
    assert len(t) == 1 and "ENTITY pll" in t[0]["texto"] and "ARCHITECTURE" not in t[0]["texto"] and "Copyright" not in t[0]["texto"], t
    assert documentos.version("py") != documentos.version("pdf"), "mejorar el codigo no obliga a releer los PDF"


def el_diagrama(d: Path):
    def celda(i, padre="1", **a):
        return f'<mxCell id="{i}" parent="{padre}" ' + " ".join(f'{k}="{v}"' for k, v in a.items()) + "/>"
    x = ('<mxfile><diagram name="MER"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>'
         + celda("t1", vertex="1", value="&lt;b&gt;Libro&lt;/b&gt;") + celda("f1", "t1", vertex="1") + celda("c1", "f1", vertex="1", value="isbn")
         + celda("t2", vertex="1", value="Autor")
         + celda("e", edge="1", source="f1", target="t2", style="startArrow=ERmandOne;endArrow=ERzeroToMany;") + "</root></mxGraphModel></diagram></mxfile>")
    t = documentos.fragmentos(escribir(d, "mer.drawio", x))[0][0]["texto"]
    assert "Libro: isbn" in t and "Libro (1) -- Autor (0..N)" in t, t


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        for f in (los_circuitos, el_codigo, el_diagrama):
            sub = Path(tmp) / f.__name__
            sub.mkdir()
            f(sub)
    print("prueba_documentos: ok")
