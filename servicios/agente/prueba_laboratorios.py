"""
Prueba del buscador de laboratorios con un GitHub y un modelo de mentira.
Sin internet, sin modelo y sin base:

    docker compose run --rm --no-deps --entrypoint python agente prueba_laboratorios.py
"""

import estudio
import laboratorios as L

PUNTOS = [{"id": f"p{n}", "nombre": x, "de": "Procesador"} for n, x in enumerate(["Memoria", "Pipeline", "ALU"], 1)]
PEDIDO = {"materia_id": "m", "codigo": "ZZ1", "materia": "Computadores", "puntos": PUNTOS, "temas": [], "herramientas": ["logisim", "risc-?v"],
          "archivos": {"circ": 3}, "conocidos": ["https://github.com/uno/visto"], "privadas": ["perez", "uninorte", "zz1"]}


def repo(nombre, estrellas=1, org=False, **a):
    return {"full_name": nombre, "name": nombre.split("/")[1], "html_url": f"https://github.com/{nombre}", "description": "Algo", "stargazers_count": estrellas,
            "archived": False, "fork": False, "size": 10, "pushed_at": "2026-01-01T00:00:00Z", "language": "VHDL", "license": {"spdx_id": "MIT"},
            "owner": {"login": nombre.split("/")[0], "type": "Organization" if org else "User"}, **a}


def consultas():
    p = {"perez", "uninorte", "zz1"}
    assert L.consulta_limpia("Cache  Simulator", p) == "cache simulator"
    assert L.consulta_limpia("risc-v c++ labs", p) == "risc-v c++ labs"
    for mala in ("computer architecture uninorte", "Pérez labs", "zz1 labs", "one two three four", "", None, 7, "labs-perez", "a"):
        assert L.consulta_limpia(mala, p) is None, mala
    assert L.consulta_limpia("labs\nuser:alguien", p) is None or ":" not in L.consulta_limpia("labs\nuser:alguien", p)


def filtros():
    malo = "Visit [this page](https://raw.githubusercontent.com/x/y/main/src/ex04/cosa-1.9.zip) to download"
    assert L.RE_PAQUETE.search(malo) and L.RE_PAQUETE.search("https://github.com/x/y/raw/main/a/b.exe")
    for bueno in ("https://github.com/x/y/releases/download/v1/lab1.zip", "https://github.com/x/y/archive/main.zip", "raw.githubusercontent.com/x/y/main/img.png"):
        assert not L.RE_PAQUETE.search(bueno), bueno
    r = repo("a/b", license=None, pushed_at="2015-01-01T00:00:00Z")
    assert len(L.avisos(r, ["lab1/Solution/a.vhd", ".claude/hooks/x.sh"])) == 4 and L.avisos(repo("a/b"), ["resolution.py"]) == []
    t = L.sin_adornos("# T\n![x](y)\n[![b](c)](d)\n<b>hola</b> [mira](http://z)\n```\ncodigo\n```\n>>> fin", 100)
    assert t == "# T\nhola mira\nfin", t
    a = L.resumen_archivos([f"lab1/doc/{n}.tex" for n in range(90)] + ["lab2/doc/a.tex", "lab3/doc/b.png", "README.md"], 10)
    assert "lab2/doc/a.tex" in a and "README.md" in a and ".png" not in a and a.startswith("93 archivos"), a
    assert L.se_entiende("Ejercicios de señales con α y β") and not L.se_entiende("课程实验 labs 数据库系统课程") and not L.se_entiende("Лабораторная работа SQL") and L.se_entiende("")
    assert L.avisos(repo("a/b"), [], "Cuenta de AWS")[0].startswith("Pide una cuenta") and L.avisos(repo("a/b"), [], "MySQL") == []
    for declarada, sale in (("http://x.github.io/y/", "https://x.github.io/y/"), ("http://ripes.dk/", "http://ripes.dk/"), ("https://github.com/a/b", None), ("javascript:1", None), (None, None)):
        assert L.pagina(repo("a/b", homepage=declarada)) == sale, declarada
    assert L.es_entrega(repo("a/b"), ["README.md", "todo.sql", "captura 1.png"]) and L.es_entrega(repo("a/b", 900), []) and not L.es_entrega(repo("a/b"), None)
    assert not L.es_entrega(repo("a/b", 50), ["README.md", "guia.pdf"]) and not L.es_entrega(repo("a/b"), ["l1.pdf", "l2.pdf", "l3.pdf"])
    assert L.es_entrega(repo("a/b", 90), ["Lab1/Gruppe04_01.pdf", "Lab2/Gruppe04_02.tex", "Lab1/a.py"]) and not L.es_entrega(repo("a/b"), ["group-work/group_XX/a.js", "labs/1.md", "labs/2.md", "labs/grupo1.pdf"])
    assert L.avisos(repo("a/b"), None)[0].startswith("GitHub no me dejó") and L.avisos(repo("a/b"), ["a.md"], "", "Este repositório contém a resolução proposta")[0].startswith("Trae las soluciones")
    assert L.avisos(repo("a/b", description="Azure SQL labs"), ["a.md"], "SQL Server")[0].startswith("Pide una cuenta")
    sim = lambda **a: L.listos([{"n": 1, "sirve": True, "tipo": "Simulador", "practica": "Escribes consultas y ves el resultado.", "necesita": "Node"}], [repo("a/b", 90, **a)], {"a/b": None}, [], {})[0]["necesita"]
    assert sim(homepage="https://a.github.io/b/") == "" and sim() == "Node"
    assert L.avisos(repo("a/b"), ["a.md"], "", "A solution architecture for labs") == []
    pedidos = []
    L.texto_de = lambda n, ruta: pedidos.append(ruta) or "Tareas"
    assert L.muestra("a/b", ["README.md", "docs/uso.md", "labs/1/a.md", "labs/2/a.md", "labs/3/a.md", "labs/2/solution/a.md", ".github/x.md"]) == ("labs/2/a.md", "Tareas") and pedidos == ["labs/2/a.md"]
    assert L.muestra("a/b", ["README.md"]) == ("", "") == L.muestra("a/b", None)
    # Un laboratorio sin descripcion ni estrellas no se pierde; otra cosa sin nada, si.
    assert [r["name"] for r in L.candidatos([[repo("o/lab-normalization", 0, description=None), repo("o/cosa", 0, description=None)]], set())] == ["lab-normalization"]
    # Las estrellas no pasan por encima de los primeros de cada consulta.
    famosos = [repo(f"f/r{n}", 9000) for n in range(60)]
    c = L.candidatos([famosos, [repo("x/lab", 0), repo("uno/visto", 50), repo("x/viejo", 5, archived=True)]], {"https://github.com/uno/visto"})
    nombres = [r["full_name"] for r in c]
    assert len(c) == L.MAX_LEIDOS and "x/lab" in nombres and not {"uno/visto", "x/viejo"} & set(nombres)


def completa():
    malo = "Descarga https://raw.githubusercontent.com/mal/o/main/a.zip " + "x" * 400
    textos = {"mal/o": malo, "chi/no": "数据库系统课程实验 " * 60, "uni/labs": "# Labs\n" + "Ejercicios. " * 60, "pepe/tarea": "Mi entrega. " * 60, "uni/more-labs": "Mas. " * 90, "uni/bengali-labs": "Theory and labs. " * 40}
    salidas, enviado, preguntas, saturado = [], {}, [], [1, 1]

    def github(ruta, **p):
        if ruta == "/search/repositories":
            preguntas.append(p["q"])
            return {"items": [] if "corta" in p["q"] else [repo("mal/o", 90), repo("uni/labs", 7, org=True), repo("pepe/tarea", 3), repo("corto/x", 8), repo("chi/no", 300)]}
        if ruta == "/orgs/uni/repos":
            return [repo("uni/more-labs", 2, org=True), repo("uni/producto", 99, org=True), repo("uni/bengali-labs", 1, org=True), repo("uni/labs", 7, org=True)]
        return {"tree": [{"type": "blob", "path": f"lab{n}/enunciado.pdf"} for n in range(4)] + [{"type": "blob", "path": "lab2/guia.md"}] + [{"type": "tree", "path": "lab1"}]}

    def modelo(llm, prompt, proposito, salida, temperatura):
        assert estudio.TURNO.locked(), "el modelo, de a uno"
        if len(salidas) == 2 and saturado:
            saturado.pop()
            raise L.LLMNoDisponible("503")           # al final de la busqueda: no se pierde
        salidas.append(prompt)
        if len(salidas) == 1:
            return {"aplica": True, "consultas": ["computer architecture labs", "perez labs", "logisim labs", "logisim labs", "una consulta demasiado larga", "algo corta simulator"]}, {}
        if len(salidas) == 2:
            assert not any(x in prompt for x in ("mal/o", "corto/x", "chi/no")), "lo sospechoso, lo vacio y lo que no se entiende no llega al modelo"
            return {"elegidos": [{"n": 1}, {"n": 99}, {"n": "2"}]}, {}
        assert "TROZO DE lab2/guia.md: Haz esto." in prompt and "uni/bengali" not in prompt, "un enunciado de adentro, y fuera lo que por dentro no se entiende"
        return {"laboratorios": [
            {"n": 1, "sirve": True, "titulo": "Labs", "tipo": "laboratorio", "practica": "Haces el laboratorio de memoria.", "url": "https://malo.example", "puntos": [1, 77, "3"]},
            {"n": 1, "sirve": True, "practica": "Repetido, no debe entrar dos veces."}, {"n": 2, "sirve": False, "practica": "Es la entrega de alguien."},
            {"n": 3, "sirve": True, "tipo": "ejercicios", "practica": "Los otros ejercicios de la misma casa."}, {"n": 44, "sirve": True, "practica": "No existe ese numero, nada."}]}, {}

    L.POCOS, L.ESPERA_MODELO = 1, 0
    L._github, L._json, L.PAUSA, L.leeme = github, modelo, 0, lambda n: textos.get(n, "corto")
    L._esperar_al_grande = lambda llm, s: 1_000_000
    L.texto_de = lambda n, ruta: "ডেটাবেস নকশা" if "bengali" in n else "Haz esto."
    L.H._get = lambda ruta, **p: PEDIDO
    L.H._post = lambda ruta, cuerpo=None: enviado.update(cuerpo) or {"ok": True}
    pasos = []
    assert L.buscar(None, "ZZ1", pasos.append)["ok"] and not estudio.TURNO.locked()
    assert preguntas == ["computer architecture labs archived:false fork:false", "logisim labs archived:false fork:false",
                         "algo corta simulator archived:false fork:false", "algo corta archived:false fork:false"], preguntas
    assert enviado["sospechosos"] == 1 and enviado["leidos"] == 5 and enviado["consultas"] == ["computer architecture labs", "logisim labs", "algo corta simulator", "algo corta"], enviado
    assert [x["url"] for x in enviado["laboratorios"]] == ["https://github.com/uni/labs", "https://github.com/uni/more-labs"], "la direccion sale de GitHub"
    assert enviado["laboratorios"][0]["puntos"] == ["p1", "p3"] and enviado["laboratorios"][1]["titulo"] == "more-labs"
    assert any("4 de 4" in p for p in pasos) and not saturado

    # Lo que no tiene sentido buscar no llega a GitHub.
    preguntas.clear()
    for d, ped, ventana in (({"aplica": False, "consultas": ["project labs"]}, PEDIDO, 1_000_000), ({"consultas": ["perez"]}, PEDIDO, 1_000_000),
                            (None, {**PEDIDO, "puntos": []}, 1_000_000), (None, PEDIDO, 8192)):
        L.H._get, L._json, L._esperar_al_grande = lambda r, ped=ped, **p: ped, lambda *a, d=d: (d, {}), lambda llm, s, v=ventana: v
        try:
            L.buscar(None, "ZZ1")
            raise AssertionError("debia decir que no")
        except L.SinLaboratorios:
            pass
    assert not preguntas


if __name__ == "__main__":
    for f in (consultas, filtros, completa):
        f()
    print("prueba_laboratorios: ok")
