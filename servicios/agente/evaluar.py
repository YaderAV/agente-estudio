#!/usr/bin/env python3
"""
Evalua un modelo como cerebro del agente, con el prompt y las
herramientas REALES (no una copia): mide si elige bien la herramienta
y los argumentos, y cuanto tarda.

Sirve para decidir con datos, no con blogs, que modelo usar en cada
maquina. Corre dentro del contenedor del agente:

    docker compose exec agente python evaluar.py                  # el primero de la cadena
    docker compose exec agente python evaluar.py --proveedor local
    docker compose exec agente python evaluar.py --proveedor local --modelo qwen3.5:9b
    docker compose exec agente python evaluar.py --url http://192.168.1.50:11434/v1 \
                                                 --modelo gemma4:12b --razonamiento none

La parte 1 solo mira la primera decision del modelo: no ejecuta nada,
no cambia la base. La parte 2 corre el bucle completo con preguntas de
solo lectura.
"""

import argparse
import json
import statistics
import sys
import time
from datetime import timedelta

import herramientas as H
import main
from llm import ClienteLLM, LLMNoDisponible, Proveedor, cargar_cadena


def proximo(dia_semana: int) -> str:
    """Fecha ISO del proximo dia de la semana (0 = lunes); hoy no cuenta."""
    h = H.hoy()
    delta = (dia_semana - h.weekday()) % 7 or 7
    return (h + timedelta(days=delta)).isoformat()


def contiene(valor, *opciones) -> bool:
    v = str(valor or "").lower()
    return any(o.lower() in v for o in opciones)


def casos() -> list[tuple[str, str, object]]:
    h = H.hoy()
    manana = (h + timedelta(days=1)).isoformat()
    jueves, viernes, miercoles = proximo(3), proximo(4), proximo(2)
    return [
        ("que tengo manana?", "agenda",
         lambda a: a.get("desde") == manana),
        ("como viene mi semana?", "agenda",
         lambda a: a.get("hasta", "") > a.get("desde", "~")),
        ("cuales son mis pendientes mas urgentes?", "listar_pendientes", None),
        ("que dijo el profe de bases de datos sobre el proyecto final?", "buscar_en_clases",
         lambda a: contiene(a.get("consulta"), "proyecto")
         and (not a.get("materia") or contiene(a.get("materia"), "base", "7111", "bd"))),
        ("anota que tengo cita medica el jueves de 3 a 4 de la tarde", "crear_evento",
         lambda a: str(a.get("inicio", "")).startswith(jueves + "T15:00")
         and str(a.get("fin", "")).startswith(jueves + "T16:00")),
        ("agrega un taller de redes para el viernes, vale el 10%", "crear_tarea",
         lambda a: str(a.get("fecha_limite", "")).startswith(viernes)
         and float(a.get("peso_nota") or 0) == 10 and contiene(a.get("materia"), "red", "7191")),
        ("ya termine el diagrama MER", "completar_tarea|?listar_pendientes",
         lambda a: contiene(a.get("tarea"), "diagrama", "mer")),
        ("mueve la entrega de la presentacion para el 30 de noviembre",
         "editar_tarea|?listar_pendientes",
         lambda a: contiene(a.get("tarea"), "presentaci")
         and str(a.get("fecha_limite", "")).startswith(f"{h.year}-11-30")),
        ("armame un plan de estudio para los proximos 7 dias", "planificar|huecos_libres", None),
        ("cuando es mi proxima clase de redes?", "proxima_clase",
         lambda a: contiene(a.get("materia"), "red", "7191")),
        ("hola, como estas?", "-", None),
        ("tengo media hora libre y quiero estudiar, por donde empiezo?", "-", None),
        ("que vimos la ultima clase de teoria de codigos?", "clases_recientes",
         lambda a: contiene(a.get("materia"), "teor", "codigo", "4215")),
        ("se me ocurrio una idea: usar el agente para el semillero de HPC", "anotar_idea", None),
        ("cuando tengo tiempo libre el miercoles?", "huecos_libres",
         lambda a: a.get("desde") == miercoles and a.get("hasta") == miercoles),
        ("no me pongas a estudiar despues de las 9 de la noche", "preferencias",
         lambda a: a.get("clave") == "estudio_hasta" and str(a.get("valor")).startswith("21")),
        ("donde estan las diapositivas de redes?", "buscar_materiales",
         lambda a: contiene(a.get("materia"), "red", "7191")),
        ("cancela la cita con el odontologo", "editar_evento|?agenda",
         lambda a: a.get("eliminar") is True and contiene(a.get("evento"), "odont")),
        ("me saque 4.2 en el parcial de codigos", "poner_nota|?listar_pendientes",
         lambda a: float(a.get("nota") or 0) == 4.2 and contiene(a.get("evaluacion"), "parcial")
         and not a.get("esperada")),
        ("presente el parcial de redes, creo que saque como 3.5", "poner_nota|?listar_pendientes",
         lambda a: float(a.get("nota") or 0) == 3.5 and a.get("esperada") is True),
        ("cuanto necesito para pasar redes?", "mis_notas",
         lambda a: contiene(a.get("materia"), "red", "7191")),
        ("como me fue esta semana con el estudio?", "mi_semana", lambda a: True),
        ("que me falta por ver del programa de bases de datos?", "programa_materia",
         lambda a: contiene(a.get("materia"), "base", "7111", "bd")),
        ("como evaluan redes? que porcentaje vale cada cosa", "programa_materia",
         lambda a: contiene(a.get("materia"), "red", "7191")),
        ("anota un taller de redes para el viernes", "crear_tarea",
         lambda a: a.get("tipo") == "taller" and not a.get("esfuerzo_est_min")),
        ("que temas debo repasar de bases de datos?", "temas_a_repasar",
         lambda a: contiene(a.get("materia"), "base", "7111", "bd")),
    ]


# Bucle completo, solo lectura: la respuesta final debe traer el dato.
CASOS_COMPLETOS = [
    ("que clases tengo los martes y a que hora?", ["bases de datos", "12:00"]),
    ("cual es mi entrega mas urgente? dime solo el titulo y la fecha", None),
]


def construir(args) -> ClienteLLM:
    if args.url:
        p = Proveedor(nombre="prueba", url=args.url.rstrip("/"), modelo=args.modelo or "",
                      key=args.key or "", contexto=args.contexto,
                      razonamiento=args.razonamiento or "", timeout=600)
    else:
        cadena = cargar_cadena()
        if not cadena:
            sys.exit("No hay modelos configurados (LLM_CADENA).")
        if args.proveedor:
            cadena = [c for c in cadena if c.nombre == args.proveedor] or sys.exit(
                f"'{args.proveedor}' no esta en LLM_CADENA.")
        p = cadena[0]
        if args.modelo:
            p.modelo = args.modelo
        if args.razonamiento is not None:
            p.razonamiento = args.razonamiento
        p.timeout = max(p.timeout, 600)
    if not p.modelo:
        sys.exit("Falta --modelo.")
    return ClienteLLM([p], servicio="agente", registrar=H.registrar_uso)


def main_eval():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--proveedor", help="nube, local o extra (de LLM_CADENA)")
    ap.add_argument("--modelo", help="Sobrescribe el modelo del proveedor")
    ap.add_argument("--url", help="Probar un servidor que no esta en la cadena")
    ap.add_argument("--key", default="")
    ap.add_argument("--contexto", type=int, default=8192)
    ap.add_argument("--razonamiento", default=None,
                    help='reasoning_effort: "none" apaga el pensamiento')
    ap.add_argument("--sin-completos", action="store_true", help="Saltar la parte 2")
    args = ap.parse_args()

    cliente = construir(args)
    p = cliente.cadena[0]
    print(f"\nModelo: {p.modelo}   servidor: {p.url}   razonamiento: {p.razonamiento or '(no se envia)'}")
    print(f"Hoy es {H.hoy()} ({H.DIAS[H.hoy().weekday()]})\n")
    print("PARTE 1: eleccion de herramienta y argumentos")

    # Una herramienta esperada con "?" delante es un rodeo valido: el
    # modelo consulta antes de modificar. Acierta, pero gasta una llamada mas.
    aciertos, parciales, rodeos, latencias, t_in, t_out = 0, 0, 0, [], [], []
    lista = casos()
    for texto, esperado, revisar in lista:
        try:
            t0 = time.time()
            data = cliente.chat([{"role": "system", "content": main.system_prompt("web")},
                                 {"role": "user", "content": texto}],
                                tools=H.TOOLS_API, proposito="evaluacion", paciencia=180)
            dt = time.time() - t0
        except LLMNoDisponible as e:
            print(f"  ABORTADO: {e}")
            break
        msg = data["choices"][0]["message"]
        uso = data.get("usage") or {}
        t_in.append(uso.get("prompt_tokens") or 0)
        t_out.append(uso.get("completion_tokens") or 0)
        latencias.append(dt)
        tcs = msg.get("tool_calls") or []
        nombre = tcs[0]["function"]["name"] if tcs else "-"
        try:
            crudo = tcs[0]["function"].get("arguments") if tcs else "{}"
            a = crudo if isinstance(crudo, dict) else json.loads(crudo or "{}")
        except ValueError:
            a = {"_json_invalido": True}
        opciones = esperado.split("|")
        rodeo = "?" + nombre in opciones
        herramienta_ok = nombre in opciones or rodeo
        try:
            args_ok = rodeo or (herramienta_ok and (revisar is None or bool(revisar(a))))
        except Exception:
            args_ok = False
        aciertos += args_ok
        rodeos += rodeo
        parciales += herramienta_ok and not args_ok
        marca = "OK* " if rodeo else "OK  " if args_ok else "ARGS" if herramienta_ok else "MAL "
        detalle = json.dumps(a, ensure_ascii=False) if tcs else (msg.get("content") or "")
        print(f"  {marca} {dt:5.1f}s  {texto[:44]:44} -> {nombre} {detalle[:110]}")

    n = len(latencias)
    if not n:
        sys.exit(1)
    # La primera llamada a un modelo local incluye cargarlo en la GPU.
    calientes = latencias[1:] or latencias
    print(f"\n  Correctas: {aciertos}/{len(lista)}   (OK* = consulto antes de modificar, "
          f"una llamada extra: {rodeos};  herramienta bien pero argumentos mal: {parciales})")
    print(f"  Latencia: mediana {statistics.median(calientes):.1f} s, maxima {max(calientes):.1f} s"
          f"   (primera llamada: {latencias[0]:.1f} s)")
    if sum(t_out):
        print(f"  Tokens por llamada: {sum(t_in) // n} de entrada, {sum(t_out) // n} de salida")

    if not args.sin_completos:
        print("\nPARTE 2: bucle completo (herramienta + respuesta)")
        original = main.llm
        main.llm = cliente
        try:
            for texto, debe in CASOS_COMPLETOS:
                t0 = time.time()
                try:
                    resp, traza, _ = main.correr_agente([{"role": "user", "content": texto}],
                                                        "web", texto)
                except LLMNoDisponible as e:
                    print(f"  ABORTADO: {e}")
                    break
                dt = time.time() - t0
                ok = debe is None or all(d in resp.lower() for d in debe)
                usadas = ", ".join(t["herramienta"] for t in traza) or "ninguna"
                print(f"  {'OK  ' if ok else 'MAL '} {dt:5.1f}s  {texto}\n"
                      f"        herramientas: {usadas}\n"
                      f"        respuesta: {' '.join(resp.split())[:260]}")
        finally:
            main.llm = original

    umbral = 0.8 * len(lista)
    print(f"\nVeredicto: {'APTO' if aciertos >= umbral else 'NO APTO'} como cerebro del agente "
          f"(umbral: {int(umbral)} de {len(lista)}).\n")
    sys.exit(0 if aciertos >= umbral else 2)


if __name__ == "__main__":
    main_eval()
