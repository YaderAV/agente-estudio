#!/usr/bin/env python3
"""
Cuanto mejora repartir el trabajo entre el modelo local y el de la nube?

evaluar.py responde "sirve este modelo como cerebro?". Este script
responde otra pregunta: dado que hay dos modelos, QUE le conviene a
cada uno. Parte un turno del agente en sus pasos y mide cada paso con
cada modelo, con las mismas entradas:

  A. decidir     el pedido -> herramienta y argumentos            (acierto, latencia)
  B. redactar    un resultado ya claro -> respuesta               (calidad, latencia)
     sintetizar  fragmentos de clase -> explicacion               (calidad, latencia)
  C. politicas   combina A y B: todo nube, todo local, alternado, con y sin
                 redaccion directa -> latencia por turno y peticiones a la nube
  D. turnos con dos pedidos, de punta a punta: la redaccion directa se come alguno?
  E. crear       palacio mental de una clase: nube vs local       (--palacios N)

No cambia la base: las herramientas que escriben se simulan con las
mismas frases que devuelve PostgreSQL; las de lectura corren de verdad.
La calidad de las respuestas la califica el modelo de la nube a
ciegas (no sabe cual respuesta es de quien); el detalle queda en el
JSON de salida para revisarlo a ojo.

    docker compose exec agente python comparar.py
    docker compose exec agente python comparar.py --palacios 2 --salida /tmp/comparacion.json
"""

import argparse
import copy
import json
import random
import statistics
import sys
import time
from datetime import timedelta

import estudio
import herramientas as H
import main
from evaluar import contiene, proximo
from llm import ClienteLLM, LLMNoDisponible, cargar_cadena, json_de_respuesta

ACCIONES = main.DIRECTAS


# =============================================================
# Casos
# =============================================================

def casos() -> list[dict]:
    h = H.hoy()
    manana = (h + timedelta(days=1)).isoformat()
    jue, vie, mie = proximo(3), proximo(4), proximo(2)
    c = lambda **k: k
    return [
        # ---------- acciones: escribir en la agenda ----------
        c(t="anota que tengo cita medica el jueves de 3 a 4 de la tarde", tipo="accion",
          esp="crear_evento",
          rev=lambda a: str(a.get("inicio", "")).startswith(jue + "T15:00")
          and str(a.get("fin", "")).startswith(jue + "T16:00"),
          oro=("crear_evento", {"titulo": "Cita medica", "inicio": jue + "T15:00",
                                "fin": jue + "T16:00", "tipo": "salud"}),
          sim=f'OK: Evento "Cita medica" el jue {jue[8:]}/{jue[5:7]} de 15:00 a 16:00.',
          clave=["cita", "15"]),
        c(t="agrega un taller de redes para el viernes, vale el 10%", tipo="accion",
          esp="crear_tarea",
          rev=lambda a: str(a.get("fecha_limite", "")).startswith(vie)
          and float(a.get("peso_nota") or 0) == 10 and contiene(a.get("materia"), "red", "7191"),
          oro=("crear_tarea", {"titulo": "Taller de redes", "materia": "Redes", "tipo": "taller",
                               "fecha_limite": vie, "peso_nota": 10, "esfuerzo_est_min": 120}),
          sim=f'OK: Cree "Taller de redes" para Redes de Computacion, entrega {vie[8:]}/{vie[5:7]} 23:59.',
          clave=["taller"]),
        c(t="ya termine el diagrama MER", tipo="accion", esp="completar_tarea|?listar_pendientes",
          rev=lambda a: contiene(a.get("tarea"), "diagrama", "mer"),
          oro=("completar_tarea", {"tarea": "diagrama MER"}),
          sim='OK: Listo: "Diagrama MER/MR y normalizacion".', clave=["diagrama"]),
        c(t="mueve la entrega de la presentacion para el 30 de noviembre", tipo="accion",
          esp="editar_tarea|?listar_pendientes",
          rev=lambda a: contiene(a.get("tarea"), "presentaci")
          and str(a.get("fecha_limite", "")).startswith(f"{h.year}-11-30"),
          oro=("editar_tarea", {"tarea": "presentacion", "fecha_limite": f"{h.year}-11-30"}),
          sim='OK: "Presentacion y sustentacion" actualizada: entrega 30/11 23:59.',
          clave=["30"]),
        c(t="se me ocurrio una idea: usar el agente para el semillero de HPC", tipo="accion",
          esp="anotar_idea", rev=None,
          oro=("anotar_idea", {"titulo": "Usar el agente para el semillero de HPC"}),
          sim='OK: Anotada la idea "Usar el agente para el semillero de HPC".', clave=["idea"]),
        c(t="no me pongas a estudiar despues de las 9 de la noche", tipo="accion",
          esp="preferencias",
          rev=lambda a: a.get("clave") == "estudio_hasta" and str(a.get("valor")).startswith("21"),
          oro=("preferencias", {"clave": "estudio_hasta", "valor": "21:00"}),
          sim="OK: Listo: estudio_hasta = 21:00.", clave=["21", "9"]),
        c(t="cancela la cita con el odontologo", tipo="accion", esp="editar_evento|?agenda",
          rev=lambda a: a.get("eliminar") is True and contiene(a.get("evento"), "odont"),
          oro=("editar_evento", {"evento": "odontologo", "eliminar": True}),
          sim='OK: Elimine el evento "Cita odontologo".', clave=["odont"]),
        c(t="reserva manana de 4 a 6 de la tarde para estudiar el parcial de teoria de codigos",
          tipo="accion", esp="agendar_sesion|?huecos_libres|?listar_pendientes",
          rev=lambda a: str(a.get("inicio", "")).startswith(manana + "T16:00")
          and contiene(a.get("tarea"), "parcial", "codigo"),
          oro=("agendar_sesion", {"inicio": manana + "T16:00", "fin": manana + "T18:00",
                                  "tarea": "Parcial Teoria de Codigos"}),
          sim=f"OK: Agendada el {manana[8:]}/{manana[5:7]} de 16:00 a 18:00.", clave=["16", "4"]),

        # ---------- consultas: leer algo que ya viene ordenado ----------
        c(t="que tengo manana?", tipo="consulta", esp="agenda",
          rev=lambda a: a.get("desde") == manana, oro=("agenda", {"desde": manana})),
        c(t="como viene mi semana?", tipo="consulta", esp="agenda",
          rev=lambda a: a.get("hasta", "") > a.get("desde", "~"),
          oro=("agenda", {"desde": h.isoformat(), "hasta": (h + timedelta(days=6)).isoformat()})),
        c(t="cuales son mis pendientes mas urgentes?", tipo="consulta", esp="listar_pendientes",
          rev=None, oro=("listar_pendientes", {"limite": 8})),
        c(t="cuando es mi proxima clase de redes?", tipo="consulta", esp="proxima_clase",
          rev=lambda a: contiene(a.get("materia"), "red", "7191"),
          oro=("proxima_clase", {"materia": "redes"})),
        c(t="cuando tengo tiempo libre el miercoles?", tipo="consulta", esp="huecos_libres",
          rev=lambda a: a.get("desde") == mie and a.get("hasta") == mie,
          oro=("huecos_libres", {"desde": mie, "hasta": mie})),
        c(t="donde estan las diapositivas de redes?", tipo="consulta", esp="buscar_materiales",
          rev=lambda a: contiene(a.get("materia"), "red", "7191"),
          oro=("buscar_materiales", {"materia": "redes", "tipo": "diapositivas"})),
        c(t="que clases tengo los martes y a que hora?", tipo="consulta",
          esp="consultar_horario|agenda", rev=None, oro=("consultar_horario", {})),
        c(t="armame un plan de estudio para los proximos 7 dias", tipo="consulta",
          esp="planificar|huecos_libres", rev=None,
          oro=("planificar", {"desde": h.isoformat(),
                              "hasta": (h + timedelta(days=6)).isoformat()})),

        # ---------- sintesis: leer fragmentos de clase y explicar ----------
        c(t="que dijo el profe de bases de datos sobre el proyecto final?", tipo="sintesis",
          esp="buscar_en_clases",
          rev=lambda a: contiene(a.get("consulta"), "proyecto")
          and (not a.get("materia") or contiene(a.get("materia"), "base", "7111", "bd")),
          oro=("buscar_en_clases", {"consulta": "proyecto final requisitos entrega",
                                    "materia": "bases de datos"})),
        c(t="explicame que es una transaccion y que significa ACID, segun lo que se vio en "
            "bases de datos", tipo="sintesis", esp="buscar_en_clases",
          rev=lambda a: contiene(a.get("consulta"), "transacc", "acid"),
          oro=("buscar_en_clases", {"consulta": "transaccion ACID commit rollback",
                                    "materia": "bases de datos"})),
        c(t="como se calcula una subred con VLSM segun el profe de redes?", tipo="sintesis",
          esp="buscar_en_clases", rev=lambda a: contiene(a.get("consulta"), "vlsm", "subred"),
          oro=("buscar_en_clases", {"consulta": "VLSM subredes calculo mascara",
                                    "materia": "redes"})),
        c(t="que es un codigo dual y para que sirve, segun teoria de codigos?", tipo="sintesis",
          esp="buscar_en_clases", rev=lambda a: contiene(a.get("consulta"), "dual"),
          oro=("buscar_en_clases", {"consulta": "codigo dual matriz de control",
                                    "materia": "teoria de codigos"})),
        c(t="que vimos la ultima clase de teoria de codigos?", tipo="sintesis",
          esp="clases_recientes",
          rev=lambda a: contiene(a.get("materia"), "teor", "codigo", "4215"),
          oro=("clases_recientes", {"materia": "teoria de codigos", "limite": 1})),
        c(t="resumeme las ultimas tres clases de formulacion de proyectos", tipo="sintesis",
          esp="clases_recientes", rev=lambda a: contiene(a.get("materia"), "formul", "proyect", "1012"),
          oro=("clases_recientes", {"materia": "formulacion de proyectos", "limite": 3})),
        c(t="que temas debo repasar de bases de datos?", tipo="sintesis", esp="temas_a_repasar",
          rev=lambda a: contiene(a.get("materia"), "base", "7111", "bd"),
          oro=("temas_a_repasar", {"materia": "bases de datos"})),
        c(t="que dijo la profe de formulacion sobre el VPN y la TIR?", tipo="sintesis",
          esp="buscar_en_clases", rev=lambda a: contiene(a.get("consulta"), "vpn", "tir", "valor"),
          oro=("buscar_en_clases", {"consulta": "VPN TIR valor presente neto tasa interna",
                                    "materia": "formulacion"})),

        # ---------- charla: sin herramienta ----------
        c(t="hola, como estas?", tipo="charla", esp="-", rev=None, oro=None),
    ]


# Turnos con DOS pedidos: aqui es donde la redaccion directa podria
# cortar el turno antes de tiempo.
def casos_dobles() -> list[dict]:
    manana, vie = (H.hoy() + timedelta(days=1)).isoformat(), proximo(4)
    return [
        dict(t="ya termine el diagrama MER, que me falta por hacer esta semana?",
             deben={"completar_tarea"}, y_ademas={"listar_pendientes", "agenda"}),
        dict(t="agrega una cita con el odontologo manana a las 3 de la tarde y un taller de "
               "redes para el viernes", deben={"crear_evento", "crear_tarea"}, y_ademas=set()),
        dict(t="anota un quiz de bases de datos para el viernes y dime como me queda ese dia",
             deben={"crear_tarea"}, y_ademas={"agenda", "huecos_libres"}),
    ]


def simular(nombre: str, args: dict, texto_usuario: str = "") -> str:
    """Las herramientas que escriben no tocan la base; las demas corren de verdad."""
    if nombre in ACCIONES and not (nombre == "preferencias" and not args.get("clave")):
        titulo = args.get("titulo") or args.get("tarea") or args.get("evento") or "eso"
        return {
            "crear_tarea": f'OK: Cree "{titulo}"'
                           + (f", entrega {str(args.get('fecha_limite'))[:10]}" if args.get("fecha_limite") else "") + ".",
            "crear_evento": f'OK: Evento "{titulo}" el {str(args.get("inicio"))[:10]} de '
                            f'{str(args.get("inicio"))[11:16]} a {str(args.get("fin"))[11:16]}.',
            "completar_tarea": f'OK: Listo: "{titulo}".',
            "editar_tarea": f'OK: "{titulo}" actualizada.',
            "editar_evento": f'OK: Evento "{titulo}" actualizado.',
            "agendar_sesion": f"OK: Agendada el {str(args.get('inicio'))[:10]} de "
                              f"{str(args.get('inicio'))[11:16]} a {str(args.get('fin'))[11:16]}.",
            "marcar_sesion": "OK: Sesion marcada.",
            "anotar_idea": f'OK: Anotada la idea "{titulo}".',
            "confirmar_plan": "OK: 6 sesiones agendadas.",
            "preferencias": f"OK: Listo: {args.get('clave')} = {args.get('valor')}.",
            "crear_palacio": "OK: Palacio mental listo: 7 estaciones y 7 tarjetas de repaso.",
        }[nombre]
    return H.ejecutar(nombre, args, texto_usuario)


# =============================================================
# Clientes: un proveedor a la vez, sin respaldo
# =============================================================

def cliente_de(nombre: str) -> ClienteLLM:
    p = next((x for x in cargar_cadena() if x.nombre == nombre), None)
    if p is None:
        sys.exit(f"'{nombre}' no esta en LLM_CADENA: hacen falta nube y local para comparar.")
    p.timeout = max(p.timeout, 600)
    return ClienteLLM([p], servicio="agente", registrar=H.registrar_uso, rutas={})


def llamar(cli: ClienteLLM, mensajes: list, **kw) -> tuple[dict, dict]:
    data = cli.chat(mensajes, proposito="evaluacion", paciencia=240, **kw)
    return data["choices"][0]["message"], data["_proveedor"]


def args_de(tc: dict) -> dict:
    try:
        crudo = tc["function"].get("arguments") or "{}"
        a = crudo if isinstance(crudo, dict) else json.loads(crudo)
        return a if isinstance(a, dict) else {}
    except ValueError:
        return {"_json_invalido": True}


# =============================================================
# A. Decidir
# =============================================================

def medir_decision(cli: ClienteLLM, lista: list[dict]) -> list[dict]:
    out = []
    for c in lista:
        msg, p = llamar(cli, [{"role": "system", "content": main.system_prompt("web")},
                              {"role": "user", "content": c["t"]}], tools=H.TOOLS_API)
        tcs = msg.get("tool_calls") or []
        nombre = tcs[0]["function"]["name"] if tcs else "-"
        a = args_de(tcs[0]) if tcs else {}
        opciones = c["esp"].split("|")
        rodeo = "?" + nombre in opciones
        bien = nombre in opciones or rodeo
        try:
            ok = rodeo or (bien and (c["rev"] is None or bool(c["rev"](a))))
        except Exception:
            ok = False
        out.append({"ok": ok, "rodeo": rodeo, "herramienta_ok": bien, "eligio": nombre,
                    "args": a, "ms": p["ms"], "tokens_salida": p.get("tokens_salida")})
        marca = "OK* " if rodeo else "OK  " if ok else "ARGS" if bien else "MAL "
        print(f"    {marca} {p['ms'] / 1000:5.1f}s  {c['t'][:52]:52} -> {nombre} "
              f"{json.dumps(a, ensure_ascii=False)[:70]}", flush=True)
    return out


# =============================================================
# B. Redactar y sintetizar (misma entrada para los dos modelos)
# =============================================================

def turno_hasta_resultado(c: dict) -> tuple[list, str]:
    nombre, a = c["oro"]
    resultado = c.get("sim") or H.ejecutar(nombre, a, c["t"])
    return ([{"role": "system", "content": main.system_prompt("web")},
             {"role": "user", "content": c["t"]},
             {"role": "assistant", "content": "", "tool_calls": [
                 {"id": "call_1", "type": "function",
                  "function": {"name": nombre, "arguments": json.dumps(a, ensure_ascii=False)}}]},
             {"role": "tool", "tool_call_id": "call_1", "content": resultado}], resultado)


def medir_redaccion(cli: ClienteLLM, lista: list[dict], entradas: dict) -> list[dict]:
    out = []
    for i, c in enumerate(lista):
        if not c["oro"]:
            out.append(None)
            continue
        mensajes, _ = entradas[i]
        clase = "sintetizar" if c["tipo"] == "sintesis" else "redactar"
        msg, p = llamar(cli, copy.deepcopy(mensajes), tools=H.TOOLS_API, clase=clase)
        texto = (msg.get("content") or "").strip()
        otra = [t["function"]["name"] for t in msg.get("tool_calls") or []]
        out.append({"texto": texto, "pidio_otra_herramienta": otra, "ms": p["ms"],
                    "tokens_salida": p.get("tokens_salida")})
        print(f"    {p['ms'] / 1000:5.1f}s  {p.get('tokens_salida') or 0:4} tok  {c['t'][:46]:46} "
              f"{'(pidio ' + ','.join(otra) + ') ' if otra else ''}{' '.join(texto.split())[:60]}",
              flush=True)
    return out


def revisar_accion(c: dict, r: dict) -> tuple[bool, str]:
    """Una confirmacion esta bien si dice que se hizo, con el dato clave, sin jerga."""
    t = r["texto"].lower()
    if r["pidio_otra_herramienta"]:
        return False, "en vez de confirmar pidio otra herramienta"
    if not t:
        return False, "respuesta vacia"
    if any(n in t for n in H.NOMBRES if "_" in n):
        return False, "nombra una herramienta"
    if "error" in t or "no pude" in t or "no logre" in t:
        return False, "dice que fallo y habia salido bien"
    if not any(k in t for k in c["clave"]):
        return False, f"no menciona {c['clave']}"
    return True, ""


PROMPT_JUEZ = """Eres un evaluador estricto. Un asistente academico respondio la pregunta de un
estudiante usando SOLO los datos que le devolvio una consulta. Hay dos respuestas, A y B, de
dos asistentes distintos. Evalua cada una por separado.

PREGUNTA DEL ESTUDIANTE:
{pregunta}

DATOS (lo unico que el asistente podia usar):
<<<
{datos}
>>>

RESPUESTA A:
<<<
{a}
>>>

RESPUESTA B:
<<<
{b}
>>>

Para cada respuesta:
- "fiel": true si todo lo que afirma esta en los datos; false si inventa, cambia una fecha,
  una hora o un nombre, o contradice los datos.
- "responde": true si contesta lo que se pregunto con la informacion que habia; false si es
  evasiva, queda vacia, o deja por fuera algo esencial que si estaba en los datos.
- "nota": 1 a 5 (5 = clara, completa y correcta; 3 = correcta pero pobre o desordenada;
  1 = equivocada o inutil).
- "problema": en pocas palabras, lo peor de la respuesta ("" si no hay).

Responde SOLO con JSON:
{{"A": {{"fiel": true, "responde": true, "nota": 4, "problema": ""}},
  "B": {{"fiel": true, "responde": true, "nota": 4, "problema": ""}}}}
"""


def juzgar(juez: ClienteLLM, pregunta: str, datos: str, uno: str, otro: str) -> tuple[dict, dict]:
    """Califica dos respuestas a ciegas; el orden A/B se sortea."""
    volteado = random.random() < 0.5
    a, b = (otro, uno) if volteado else (uno, otro)
    vacio = {"fiel": False, "responde": False, "nota": 1, "problema": "sin veredicto"}
    for _ in (1, 2):
        try:
            data = juez.chat([{"role": "user", "content": PROMPT_JUEZ.format(
                pregunta=pregunta, datos=datos[:9000], a=a or "(vacia)", b=b or "(vacia)")}],
                json_mode=True, temperatura=0, proposito="evaluacion", paciencia=240,
                max_tokens=500)
            v = json_de_respuesta(data)
            va, vb = v.get("A") or vacio, v.get("B") or vacio
            return (vb, va) if volteado else (va, vb)
        except (ValueError, AttributeError):
            continue
    return vacio, vacio


# =============================================================
# D. Turnos dobles, de punta a punta
# =============================================================

def medir_dobles(clientes: dict) -> list[dict]:
    out = []
    configuraciones = [("nube", clientes["nube"], False), ("nube + directa", clientes["nube"], True),
                       ("local", clientes["local"], False), ("local + directa", clientes["local"], True)]
    for c in casos_dobles():
        print(f"\n    {c['t']}")
        for nombre, cli, directa in configuraciones:
            try:
                resp, traza, m = main.correr_agente([{"role": "user", "content": c["t"]}], "web",
                                                    c["t"], cliente=cli, directa=directa,
                                                    ejecutar=simular)
            except LLMNoDisponible as e:
                print(f"      {nombre:16} ABORTADO: {e}")
                continue
            usadas = {t["herramienta"] for t in traza}
            completo = c["deben"] <= usadas and (not c["y_ademas"] or bool(usadas & c["y_ademas"]))
            out.append({"caso": c["t"], "config": nombre, "completo": completo,
                        "herramientas": sorted(usadas), "llamadas": len(m["pasos"]),
                        "ms": sum(p["ms"] for p in m["pasos"]), "respuesta": resp})
            print(f"      {nombre:16} {'COMPLETO  ' if completo else 'INCOMPLETO'} "
                  f"{len(m['pasos'])} llamadas, {sum(p['ms'] for p in m['pasos']) / 1000:4.1f}s  "
                  f"[{', '.join(sorted(usadas))}]")
    return out


# =============================================================
# E. Crear: palacio mental
# =============================================================

PROMPT_JUEZ_PALACIO = """Eres profesor universitario y experto en tecnicas de memoria. Dos asistentes
armaron un palacio mental (metodo de loci) para la MISMA clase. Califica cada uno.

CLASE: {materia}. Tema: {tema}. Resumen: {resumen}

PALACIO A:
{a}

PALACIO B:
{b}

Para cada palacio:
- "contenido": 1 a 5. Las ideas elegidas son las importantes de la clase y las explicaciones
  son correctas y precisas (5), o son vagas, repetidas o con errores (1).
- "imagenes": 1 a 5. Las imagenes son concretas, ocurren en el lugar y de verdad codifican la
  idea (5), o son genericas y no ayudan a recordar el contenido (1).
- "problema": lo peor de ese palacio, en pocas palabras.

Responde SOLO con JSON:
{{"A": {{"contenido": 4, "imagenes": 4, "problema": ""}}, "B": {{"contenido": 4, "imagenes": 4, "problema": ""}}}}
"""


def medir_palacios(clientes: dict, n: int) -> list[dict]:
    clases = H._get("/clases", limite=60)
    random.Random(7).shuffle(clases)
    out = []
    for c in [x for x in clases if (x.get("palabras") or 0) > 3000 and x.get("resumen")][:n]:
        fila = {"clase": f"{c['codigo']} {c['fecha']}", "tema": c["tema_principal"]}
        print(f"\n    {fila['clase']}  {c['tema_principal']}")
        for nombre, cli in clientes.items():
            t0 = time.time()
            try:
                ctx = cli.cadena[0].contexto
                caben = 0 if ctx >= 100_000 else int((ctx - 3500) / 1.6 / 1.15)
                p, mat, prov = estudio._pedir(cli, c["id"], caben)
                fila[nombre] = {"ok": True, "seg": round(time.time() - t0, 1),
                                "estaciones": len(p["estaciones"]), "material": mat["modo"],
                                "palabras": mat["palabras"],
                                "tokens_salida": prov.get("tokens_salida"), "palacio": p}
                print(f"      {nombre:6} {fila[nombre]['seg']:5.1f}s  {len(p['estaciones'])} estaciones, "
                      f"material: {mat['modo']} ({mat['palabras']} palabras)")
            except Exception as e:
                fila[nombre] = {"ok": False, "seg": round(time.time() - t0, 1), "error": str(e)[:200]}
                print(f"      {nombre:6} FALLO tras {fila[nombre]['seg']}s: {e}")
        if all(fila.get(k, {}).get("ok") for k in ("nube", "local")):
            txt = lambda p: "\n".join(
                f"{i}. [{e['lugar']}] {e['concepto']}: {e['explicacion']} | IMAGEN: {e['imagen']}"
                for i, e in enumerate(p["estaciones"], 1))
            volteado = random.random() < 0.5
            a, b = ("local", "nube") if volteado else ("nube", "local")
            try:
                data = clientes["nube"].chat([{"role": "user", "content": PROMPT_JUEZ_PALACIO.format(
                    materia=c["materia"], tema=c["tema_principal"], resumen=c["resumen"],
                    a=txt(fila[a]["palacio"]), b=txt(fila[b]["palacio"]))}],
                    json_mode=True, temperatura=0, proposito="evaluacion", paciencia=240,
                    max_tokens=400)
                v = json_de_respuesta(data)
                fila[a]["juez"], fila[b]["juez"] = v.get("A"), v.get("B")
                print(f"      juez -> nube: {fila['nube']['juez']}   local: {fila['local']['juez']}")
            except Exception as e:
                print(f"      juez: no pudo ({e})")
        out.append(fila)
    return out


# =============================================================
# Informe
# =============================================================

def med(xs):
    xs = [x for x in xs if x is not None]
    return statistics.median(xs) if xs else 0.0


def main_comparar():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--palacios", type=int, default=0, help="Clases con las que medir 'crear'")
    ap.add_argument("--sin-dobles", action="store_true")
    ap.add_argument("--salida", default="/tmp/comparacion.json")
    args = ap.parse_args()
    random.seed(11)

    clientes = {"nube": cliente_de("nube"), "local": cliente_de("local")}
    for n, c in clientes.items():
        print(f"{n}: {c.cadena[0].modelo}")
    print(f"Hoy es {H.hoy()}\n")
    lista = casos()

    # La primera llamada a un modelo local incluye cargarlo en la GPU: fuera del cronometro.
    llamar(clientes["local"], [{"role": "system", "content": main.system_prompt("web")},
                               {"role": "user", "content": "hola"}], tools=H.TOOLS_API)

    print("A. DECIDIR: elegir herramienta y argumentos")
    dec = {}
    for n, cli in clientes.items():
        print(f"  [{n}]")
        dec[n] = medir_decision(cli, lista)

    print("\nB. REDACTAR / SINTETIZAR: del resultado a la respuesta (misma entrada para ambos)")
    entradas = {i: turno_hasta_resultado(c) for i, c in enumerate(lista) if c["oro"]}
    red = {}
    for n, cli in clientes.items():
        print(f"  [{n}]")
        red[n] = medir_redaccion(cli, lista, entradas)

    print("\n   Calidad (acciones: revision automatica; el resto: juez a ciegas)")
    for i, c in enumerate(lista):
        if not c["oro"]:
            continue
        if c["tipo"] == "accion":
            for n in clientes:
                ok, por = revisar_accion(c, red[n][i])
                red[n][i].update(ok=ok, nota=5 if ok else 1, problema=por)
        else:
            vn, vl = juzgar(clientes["nube"], c["t"], entradas[i][1],
                            red["nube"][i]["texto"], red["local"][i]["texto"])
            for n, v in (("nube", vn), ("local", vl)):
                red[n][i].update(ok=bool(v.get("fiel")) and bool(v.get("responde"))
                                 and not red[n][i]["pidio_otra_herramienta"],
                                 nota=v.get("nota"), problema=v.get("problema") or "",
                                 fiel=v.get("fiel"), responde=v.get("responde"))
        print(f"    {c['tipo']:8} {c['t'][:50]:50} nube {'OK ' if red['nube'][i]['ok'] else 'MAL'} "
              f"{red['nube'][i]['nota']}  local {'OK ' if red['local'][i]['ok'] else 'MAL'} "
              f"{red['local'][i]['nota']}  {red['local'][i]['problema'][:50]}")

    # ---------- resumen por paso ----------
    tipos = ["accion", "consulta", "sintesis"]
    idx = lambda tipo: [i for i, c in enumerate(lista) if c["tipo"] == tipo and c["oro"]]
    print("\n" + "=" * 96)
    print("RESUMEN POR PASO (latencia = mediana de la llamada al modelo)")
    print(f"{'paso':34} {'nube':>26} {'local':>26}")
    fila = lambda nombre, f: print(f"{nombre:34} {f('nube'):>26} {f('local'):>26}")
    fila("decidir (todos los casos)", lambda n: f"{sum(d['ok'] for d in dec[n])}/{len(lista)} bien, "
         f"{med([d['ms'] for d in dec[n]]) / 1000:.1f} s")
    for tipo in tipos + ["charla"]:
        ii = [i for i, c in enumerate(lista) if c["tipo"] == tipo]
        fila(f"  decidir · {tipo}", lambda n: f"{sum(dec[n][i]['ok'] for i in ii)}/{len(ii)} bien, "
             f"{med([dec[n][i]['ms'] for i in ii]) / 1000:.1f} s")
    for tipo, etiqueta in (("accion", "redactar · confirmar accion"),
                           ("consulta", "redactar · consulta"), ("sintesis", "sintetizar · clases")):
        ii = idx(tipo)
        fila(etiqueta, lambda n: f"{sum(red[n][i]['ok'] for i in ii)}/{len(ii)} bien, nota "
             f"{statistics.mean([red[n][i]['nota'] or 1 for i in ii]):.1f}, "
             f"{med([red[n][i]['ms'] for i in ii]) / 1000:.1f} s")
        fila("    tokens de salida (mediana)",
             lambda n: f"{med([red[n][i]['tokens_salida'] for i in ii]):.0f}")

    # ---------- C. politicas ----------
    politicas = {
        "1. todo nube":                      dict(dec="nube",  accion="nube",    consulta="nube",  sintesis="nube"),
        "2. todo local":                     dict(dec="local", accion="local",   consulta="local", sintesis="local"),
        "3. alterna: redactar local":        dict(dec="nube",  accion="local",   consulta="local", sintesis="nube"),
        "4. alterna: decidir+redactar local": dict(dec="local", accion="local",  consulta="local", sintesis="nube"),
        "5. nube + accion directa":          dict(dec="nube",  accion="directa", consulta="nube",  sintesis="nube"),
        "6. accion directa + consulta local": dict(dec="nube", accion="directa", consulta="local", sintesis="nube"),
        "7. local + directa, sintesis nube": dict(dec="local", accion="directa", consulta="local", sintesis="nube"),
    }
    print("\n" + "=" * 96)
    print("C. POLITICAS (por turno de un solo pedido; latencia = suma de las llamadas al modelo)")
    print(f"{'politica':36} {'decide':>7} {'responde':>9} {'seg/turno':>10} {'accion':>7} "
          f"{'consulta':>9} {'sintesis':>9} {'nube/turno':>11} {'local/turno':>12}")
    tabla = {}
    for nombre, pol in politicas.items():
        lat, nube, local, bien_resp, por_tipo = [], 0, 0, [], {t: [] for t in tipos}
        for i, c in enumerate(lista):
            d = dec[pol["dec"]][i]
            ms = d["ms"]
            nube += pol["dec"] == "nube"
            local += pol["dec"] == "local"
            if c["oro"]:
                quien = pol[c["tipo"]]
                if quien == "directa":
                    bien_resp.append(True)        # la frase de la base, tal cual
                else:
                    r = red[quien][i]
                    ms += r["ms"]
                    nube += quien == "nube"
                    local += quien == "local"
                    bien_resp.append(bool(r["ok"]))
                por_tipo[c["tipo"]].append(ms)
            lat.append(ms)
        n = len(lista)
        tabla[nombre] = {
            "decide_bien": sum(d["ok"] for d in dec[pol["dec"]]), "casos": n,
            "responde_bien": sum(bien_resp), "con_respuesta": len(bien_resp),
            "seg_turno": round(med(lat) / 1000, 2),
            **{f"seg_{t}": round(med(por_tipo[t]) / 1000, 2) for t in tipos},
            "nube_por_turno": round(nube / n, 2), "local_por_turno": round(local / n, 2)}
        t = tabla[nombre]
        print(f"{nombre:36} {t['decide_bien']:>4}/{n} {t['responde_bien']:>6}/{len(bien_resp)} "
              f"{t['seg_turno']:>10.1f} {t['seg_accion']:>7.1f} {t['seg_consulta']:>9.1f} "
              f"{t['seg_sintesis']:>9.1f} {t['nube_por_turno']:>11.2f} {t['local_por_turno']:>12.2f}")

    dobles = [] if args.sin_dobles else (print("\nD. TURNOS CON DOS PEDIDOS (de punta a punta)")
                                         or medir_dobles(clientes))
    palacios = []
    if args.palacios:
        print("\nE. CREAR: palacio mental de una clase")
        palacios = medir_palacios(clientes, args.palacios)

    limpio = lambda lista_: [{k: v for k, v in c.items() if k not in ("rev",)} for c in lista_]
    with open(args.salida, "w", encoding="utf-8") as f:
        json.dump({"fecha": H.hoy().isoformat(),
                   "modelos": {n: c.cadena[0].modelo for n, c in clientes.items()},
                   "casos": limpio(lista), "decidir": dec, "redactar": red,
                   "datos": {str(i): e[1] for i, e in entradas.items()},
                   "politicas": tabla, "dobles": dobles, "palacios": palacios},
                  f, ensure_ascii=False, indent=1, default=str)
    print(f"\nDetalle completo en {args.salida}")


if __name__ == "__main__":
    main_comparar()
