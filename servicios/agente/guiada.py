"""
Lo que una sesion guiada (db/init/25_sesion_guiada.sql) necesita que alguien
escriba: la mezcla de materias y, en las largas, "Explicamelo".

Se prepara en segundo plano mientras el estudiante repasa tarjetas. Las
materias van juntas en una sola llamada, y en otra se revisan: son dos y no
seis, que con la cuota gratis importa. Si no hay modelo, la mezcla sale de
preguntas que ya vio otro dia.
"""

import re
import time

import herramientas as H
import practica
from estudio import TOKENS_POR_PALABRA, encolar
from llm import ClienteLLM, LLMNoDisponible
from practica import PROMPT, QuizInvalido

ENCARGO = """Es una practica que alterna varias materias. Haz al menos UNA pregunta de opcion multiple por cada tema de TEMAS,
con el material de su materia, y reparte las que sobren entre los temas de aplicar:
- donde dice (recordar): sobre su idea central, la que hace falta para seguir con lo que viene despues. Quien
  entendio el tema la acierta aunque no recuerde la clase.
- donde dice (aplicar): un caso nuevo y concreto en el que haya que usarlo. Que pasa, cuanto da, que decidir o cual
  es el error. Nada de "que es" ni "para que sirve".
Cada pregunta es de UNA materia y no anuncia de cual: reconocer de que se trata es parte del ejercicio. En "tema" va
solo el nombre, sin la materia ni lo que esta entre parentesis.
{problema}"""
PROBLEMA = "La abierta es de {materia}: un ejercicio que se resuelva en unos cinco minutos.\n"


def _clave(t: str) -> str:
    return re.sub(r"\W+", " ", str(t).lower()).strip()


def _repartir(preguntas: list[dict], temas: list[dict], n: int, problema: bool) -> list[dict]:
    """
    A cada pregunta, su tema y su materia. Una por tema, con trampa si la hay,
    y hasta n con las que sobren de los temas de aplicar: dos seguidas sobre la
    misma idea central no dicen mas que una.
    """
    por_nombre = {_clave(t["tema"]): t for t in temas}
    suyas, abiertas = [], []
    for q in preguntas:
        c = _clave(q["tema"])
        t = por_nombre.get(c) or next((t for k, t in por_nombre.items() if c and (k in c or c in k)), None)
        if t:
            (suyas if q["tipo"] == "opcion" else abiertas).append({**q, "tema_id": t["id"], "materia": t["codigo"]})
    suyas.sort(key=lambda q: not q["trampa"])
    primeras = list({q["tema_id"]: q for q in reversed(suyas)}.values())
    aplicar = {t["id"] for t in temas if t["falta"] == "aplica"}
    resto = [q for q in suyas if not any(q is p for p in primeras) and (q["tema_id"] in aplicar or len(primeras) < 3)]
    return (primeras + resto)[:n] + (abiertas[:1] if problema else [])


def generar_mezcla(llm: ClienteLLM, paso: dict) -> list[dict]:
    """Un quiz por materia, en el orden del paso, listos para guardar."""
    contexto = practica._esperar_al_grande(llm, 60)
    local = contexto < 16_000
    pedidas = paso["materias"]
    problema = bool(paso.get("problema")) and not local
    n = sum(len(m["temas"][:1] if local else m["temas"]) for m in pedidas)
    pide = n + (1 if local else 3)                    # de mas: la revision bota algunas
    salida = 2200 if local else 900 + 450 * pide + 550 * problema * 2
    caben = int((contexto / 1.15 - salida - 1500) / TOKENS_POR_PALABRA * 0.75)

    materias, temas, fragmentos, numerados, ya, viejos = {}, [], [], [], [], []
    for m in pedidas:
        suyos = m["temas"][:1] if local else m["temas"]
        try:
            mat = practica._material(temas=[t["id"] for t in suyos], max_palabras=max(500, min(2500, caben // len(pedidas))))
        except QuizInvalido:                          # sin clases ni materiales leidos sobre eso
            continue
        materias[m["codigo"]] = {"nombre": mat["materia"], "materia_id": mat["materia_id"]}
        temas += [{**t, "codigo": m["codigo"], "materia": mat["materia"]} for t in suyos]
        fragmentos += mat["fragmentos"]
        numerados += [{**f, "fuente": f"{mat['materia']}: {f['fuente']}"} for f in mat["fragmentos"]]
        ya += mat["ya_preguntado"][:8]
        if not local:
            viejos += [f"<<< {mat['materia']}: {p['titulo']}\n{p['texto']}\n>>>" for p in mat["parciales"][:2]]
    if not temas:
        raise QuizInvalido("casi no hay clases ni materiales leidos sobre esos temas")

    # El problema, de la primera materia que ya va por aplicar.
    del_problema = next((t["materia"] for t in temas if t["falta"] == "aplica"), temas[0]["materia"])
    nombres = [m["nombre"] for m in materias.values()]
    partes = lambda titulo, xs: f"\n{titulo}:\n" + "\n".join(xs) + "\n" if xs else ""

    def pedir(de: list[dict], cuantas: int, abiertas: int) -> list[dict]:
        d, prov = practica._json(llm, PROMPT.format(
            materia=", ".join(nombres[:-1]) + " y " + nombres[-1] if len(nombres) > 1 else nombres[0],
            titulo="una practica que alterna materias", n_op=cuantas, n_ab=abiertas, flojos="",
            temas="".join(f"\n- {t['tema']} | {t['materia']} ({'aplicar' if t['falta'] == 'aplica' else 'recordar'})" for t in de),
            encargo=ENCARGO.format(problema=PROBLEMA.format(materia=del_problema) if abiertas else ""),
            fragmentos=practica._numerar(numerados),
            parciales=partes("PARCIALES ANTERIORES (imita su estilo y dificultad; no copies sus preguntas)", viejos),
            ya=partes("YA SE PREGUNTO (no lo repitas)", [f"- {x}" for x in ya])), "quiz", salida, 0.6)
        nuevas = practica.validar(d, fragmentos)
        return [{**q, "modelo": prov["modelo"]} for q in practica.revisar(llm, " y ".join(nombres), nuevas)] if nuevas else []

    buenas, faltan, ultimo = [], temas, None
    for _ in (1, 2):
        try:
            buenas += pedir(faltan, pide if faltan is temas else len(faltan) + 1, int(problema and not buenas) * 2)
        except LLMNoDisponible:
            if not buenas:
                raise
            break
        except ValueError as e:                       # JSON roto
            ultimo = e
        con = {q["tema_id"] for q in _repartir(buenas, temas, 99, False)}
        faltan = [t for t in temas if t["id"] not in con]
        if len(faltan) <= len(temas) // 3 or local and con:
            break
    elegidas = _repartir(buenas, temas, n, problema)
    if len(elegidas) < 2:
        raise QuizInvalido("no salieron preguntas confiables" + (f" ({ultimo})" if ultimo else ""))
    return [{"materia_id": m["materia_id"], "titulo": f"Mezcla: {m['nombre']}", "modelo": suyas[0]["modelo"], "preguntas": suyas}
            for codigo, m in materias.items() if (suyas := [q for q in elegidas if q["materia"] == codigo])]


def preparar(llm: ClienteLLM, sesion: str) -> dict:
    """Escribe lo que le falte a la sesion, un paso tras otro."""
    t0 = time.time()
    s = H._get(f"/guiada/{sesion}")
    if "pasos" not in s:
        raise QuizInvalido("esa sesion ya no esta")
    ruta, hechos = f"/interno/guiada/{sesion}/pasos", []
    for p in s["pasos"]:
        if p["hecho"] or p.get("listo", True):
            continue
        try:
            quices = generar_mezcla(llm, p) if p["tipo"] == "mezcla" else [practica.generar_explicacion(llm, p["tema_id"])["id"]]
            r = H._post(ruta, {"tipo": p["tipo"], "quices": quices})
            if not r.get("ok"):
                raise QuizInvalido(H._es_error(r) or str(r))
            hechos.append(p["tipo"])
        except (LLMNoDisponible, ValueError) as e:
            print(f"guiada: {p['tipo']}: {str(e)[:300]}", flush=True)
            if p["tipo"] == "mezcla":
                H._post(f"/guiada/{sesion}/reserva")
            else:                                     # sin preguntas: el paso se salta
                H._post(ruta, {"tipo": p["tipo"], "quices": []})
    return {"ok": True, "hechos": hechos, "segundos": round(time.time() - t0, 1)}


def lanzar(llm: ClienteLLM, sesion: str) -> dict:
    return encolar(f"guiada:{sesion}", lambda: preparar(llm, sesion))
