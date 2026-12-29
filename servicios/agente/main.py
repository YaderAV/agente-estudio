"""
Servicio "agente": el asistente estilo Jarvis.

- Bucle de herramientas sobre una CADENA de modelos (ver llm.py): si
  el primero se queda sin cuota o no responde, sigue con el siguiente.
- Cada llamada al modelo dice de que CLASE de trabajo es (decidir,
  redactar, sintetizar) y cada clase tiene su ruta: lo mecanico puede ir
  al modelo local y lo de pensar a la nube. Y lo mas mecanico de todo,
  confirmar una accion que ya salio bien, no usa modelo.
- Comandos con "/" (/hoy, /semana, /pendientes...): responden directo
  desde la base, sin gastar ni una llamada al modelo. El asistente
  sigue siendo util aunque no haya ningun LLM disponible.
- Canal: HTTP (POST /chat). Lo usan el panel web (chat lateral) y la
  pagina simple de http://localhost:8002.
- No toca la base: todo pasa por la API.
"""

import json
import os
import time
from contextlib import asynccontextmanager
from datetime import datetime, timedelta
from pathlib import Path
from typing import Literal
from zoneinfo import ZoneInfo

from fastapi import FastAPI
from fastapi.responses import HTMLResponse, JSONResponse
from pydantic import BaseModel, Field

import estudio
import guiada
import herramientas as H
import laboratorios
import practica
from llm import ClienteLLM, LLMNoDisponible

TZ = ZoneInfo("America/Bogota")

MAX_VUELTAS = 6
MAX_HISTORIAL_CHARS = 1500      # por mensaje guardado

llm = ClienteLLM(servicio="agente", registrar=H.registrar_uso, uso_del_dia=H.uso_del_dia)
H.llm = llm

# Si el primer modelo de la ruta no responde en estos segundos, el
# siguiente arranca en paralelo y gana el que llegue antes (ver llm.py).
# 0 = sin carrera. Solo para decidir y redactar: al sintetizar o crear
# vale la pena esperar al modelo bueno.
CARRERA_SEG = float(os.environ.get("LLM_CARRERA_SEG", "2.5") or 0)
CON_CARRERA = {"decidir", "redactar"}


# =============================================================
# Clases de trabajo dentro de un turno
# =============================================================
#   decidir     entender el pedido y elegir herramienta y argumentos.
#   redactar    pasar a una respuesta un resultado que ya es claro: una
#               confirmacion, una lista. Mecanico.
#   sintetizar  responder leyendo fragmentos de clase o cruzando datos:
#               aqui un modelo flojo inventa o se queda corto.
#   crear       material de estudio (palacios). Ver estudio.py.
# Cada una sigue su ruta LLM_RUTA_<CLASE>; sin ruta, el orden de LLM_CADENA.
CLASES = ["decidir", "redactar", "sintetizar", "crear"]

# Herramientas cuyo resultado hay que LEER y entender para responder.
SINTESIS = {"buscar_en_clases", "clases_recientes", "mapa_de_tema", "que_repasar_para",
            "ruta_de_aprendizaje", "temas_clave", "orden_de_estudio",
            "temas_a_repasar", "ver_palacio", "resumen_semestre"}

# Acciones: la base ya devuelve una frase ("Cree X para el viernes").
# Si todo lo que se hizo en el turno fueron acciones y salieron bien,
# esa frase ES la respuesta: pedirle al modelo que la reescriba cuesta
# una peticion y un segundo, y no agrega nada.
DIRECTAS = {"crear_tarea", "completar_tarea", "editar_tarea", "crear_evento", "editar_evento",
            "agendar_sesion", "marcar_sesion", "anotar_idea", "confirmar_plan", "preferencias",
            "crear_palacio", "crear_quiz", "poner_nota"}
REDACCION_DIRECTA = os.environ.get("REDACCION_DIRECTA", "1").strip().lower() not in (
    "0", "no", "false", "")

# Las frases de la base van sin tildes (el SQL es ASCII). Al usuario se
# le devuelven escritas bien.
_TILDES = [("Cree ", "Creé "), ("Elimine ", "Eliminé "), ("no cree ", "no creé "),
           ("quedo igual", "quedó igual"), ("ya existia", "ya existía"), ("Sesion ", "Sesión "),
           ("ningun cambio", "ningún cambio"), (" dia", " día"), ("maximo", "máximo")]


def _confiable(data: dict) -> bool:
    """
    En una carrera, se puede usar lo que decidio el segundo modelo sin
    esperar al primero? Si el que respondio es el local y quiere
    ESCRIBIR en la agenda, no: midiendolo, el modelo local acierta
    todas las consultas pero se equivoca en 3 de cada 8 acciones (pone
    el jueves en viernes, anota una idea donde habia que cerrar una
    tarea). Leer de mas no hace dano; escribir mal, si.
    """
    quien = next((p for p in llm.cadena if p.nombre == data["_proveedor"]["nombre"]), None)
    if quien is None or not quien.es_local():
        return True
    llamadas = data["choices"][0]["message"].get("tool_calls") or []
    return not any(tc["function"]["name"] in DIRECTAS | H.REQUIEREN_APROBACION for tc in llamadas)


def _es_directa(resultados: list[tuple[str, str]], texto_usuario: str) -> bool:
    # Una pregunta en el mensaje ("ya termine el taller, que sigue?")
    # pide algo mas que la confirmacion: ahi si responde el modelo.
    return (bool(resultados) and "?" not in texto_usuario
            and all(n in DIRECTAS and r.startswith("OK") for n, r in resultados))


def _texto_directo(resultados: list[tuple[str, str]]) -> str:
    frases = [r.removeprefix("OK: ").removeprefix("OK").strip() or "Listo." for _, r in resultados]
    texto = "\n".join(dict.fromkeys(frases))
    for a, b in _TILDES:
        texto = texto.replace(a, b)
    return texto


# =============================================================
# Prompt
# =============================================================

DIAS_LARGO = ["lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"]
MESES = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
         "septiembre", "octubre", "noviembre", "diciembre"]

REGLAS = """Eres el secretario academico personal de un estudiante universitario: llevas su
agenda, sus entregas y sus sesiones de estudio, y recuerdas lo que se dijo en clase.

Reglas:
- Agenda, pendientes y contenido de clase salen SOLO de las herramientas. No inventes.
- Fechas para herramientas: YYYY-MM-DD, o YYYY-MM-DDTHH:MM si llevan hora (24h, hora local).
  Toma las fechas del calendario de abajo; no las calcules de memoria.
- Para completar, editar o cancelar una tarea o un evento NO hace falta listar antes: pasa
  el titulo como lo dijo el usuario (o el id entre corchetes). Si es ambiguo, la herramienta
  te devuelve las opciones.
- Nunca digas que creaste, moviste, cancelaste o cambiaste algo si no llamaste la herramienta
  que lo hace en este mismo turno.
- Antes de proponer un horario llama huecos_libres. Para armar un plan de estudio, planificar.
- planificar solo PROPONE. Muestra el plan y pregunta. confirmar_plan y resolver_propuestas
  unicamente cuando el usuario lo aprueba en su mensaje.
- Si una herramienta responde ERROR, corrige y reintenta una vez. Si sigue fallando,
  explicale al usuario que paso, sin tecnicismos.
- Contenido de clase: usa buscar_en_clases y cita materia y fecha, o el archivo y la pagina
  si salio de un material. Si no aparece, dilo.
- Si no entiende un tema o pregunta por donde empezar: ruta_de_aprendizaje. Para preparar
  un parcial en orden: orden_de_estudio. Para saber que dominar primero: temas_clave.
- Si pide memorizar una clase o un palacio mental: crear_palacio. Para repasarlo
  conversando, ver_palacio y preguntale estacion por estacion.
- Si pide que le preguntes, un quiz, practicar o un simulacro: crear_quiz.
- Si quiere ponerse a estudiar y no dice que materia ni tema, responde con este enlace tal cual,
  [Estudiar ahora](#/guiada), y que ahi la sesion se arma sola segun lo que le toca.
- Si pide la solucion de un ejercicio que esta estudiando, primero pidele su intento; al
  corregir, senala el primer error y deja que lo arregle.
- Cuando tengas lo necesario, responde. No sigas llamando herramientas.
- Al usuario hablale de lo que puede pedirte, no de tus herramientas: nunca escribas sus
  nombres (planificar, confirmar_plan...) en la respuesta.
- Responde en espanol, concreto, horas en formato 24h. Si falta un dato clave, pregunta
  en una linea."""


def system_prompt(canal: str = "web") -> str:
    """
    Lo estable va primero y la hora al final: los servidores (Ollama,
    Gemini) reutilizan el prefijo identico entre llamadas, y con la
    hora arriba ese prefijo cambiaba cada minuto. El unico canal es la
    web; el parametro queda por quien lo llama (evaluar.py, comparar.py).
    """
    n = datetime.now(TZ)
    estilo = "Canal: web. Puedes usar markdown sencillo (negritas y listas)."
    return (f"{REGLAS}\n{estilo}\n\n"
            f"Materias del semestre activo: {H.materias_activas()}\n\n"
            f"Calendario: {H.calendario_corto()}\n"
            f"Ahora: {DIAS_LARGO[n.weekday()]} {n.day} de {MESES[n.month - 1]} de {n.year}, "
            f"{n:%H:%M} (Bogota).")


# =============================================================
# Comandos sin LLM
# =============================================================

AYUDA = """Comandos directos (no gastan cuota del modelo):
/hoy · /manana · /semana — agenda
/pendientes — tareas por urgencia
/horario — horario de clases
/plan — propone un plan de estudio para 7 dias
/propuestas — lo detectado en clases por aprobar
/estado — que modelo esta respondiendo y cuanta cuota se ha usado
Todo lo demas, escribelo como le hablarias a un asistente."""


def comando(texto: str) -> str | None:
    """Devuelve la respuesta si el texto es un comando; None si no."""
    partes = texto.strip().split()
    c = partes[0].lower() if partes else ""
    h = H.hoy()
    if c in ("/ayuda", "/help"):
        return AYUDA
    if c == "/hoy":
        return H.resumen_diario(h)
    if c in ("/manana", "/mañana"):
        return H.resumen_diario(h + timedelta(days=1))
    if c == "/semana":
        return H.ejecutar("agenda", {"desde": h.isoformat(),
                                     "hasta": (h + timedelta(days=6)).isoformat()})
    if c == "/pendientes":
        return H.ejecutar("listar_pendientes", {"materia": " ".join(partes[1:]) or None})
    if c == "/horario":
        return H.ejecutar("consultar_horario", {})
    if c == "/plan":
        plan = H.ejecutar("planificar", {"desde": h.isoformat(),
                                         "hasta": (h + timedelta(days=6)).isoformat()})
        # La ultima linea del resultado es una instruccion para el modelo.
        return plan.replace("Pregunta al usuario si lo confirma antes de llamar confirmar_plan.",
                            'Para agendarlo, escribe: "confirma el plan".')
    if c == "/propuestas":
        return H.ejecutar("propuestas_pendientes", {})
    if c == "/estado":
        return estado_texto()
    if c.startswith("/"):
        return f"No conozco el comando {c}.\n\n{AYUDA}"
    return None


def estado_texto() -> str:
    out = ["Modelos (en orden de preferencia):"]
    for e in llm.estado():
        marca = "disponible" if e["disponible"] else f"en pausa: {e['motivo']}"
        cupo = (f" · {e['usadas_hoy']} de {e['presupuesto_diario']} peticiones de hoy"
                if e["presupuesto_diario"] else "")
        out.append(f"- {e['proveedor']}: {e['modelo']} — {marca}{cupo}")
    if not llm.configurado():
        out.append("- ninguno configurado: revisa LLM_CADENA en .env")
    try:
        uso = [u for u in H._get("/llm/uso", dias=1)]
        if uso:
            out.append("Uso de hoy:")
            out += [f"- {u['proveedor']} ({u['modelo']}): {u['exitosas']} respuestas, "
                    f"{u['sin_cuota']} rebotes por cuota, {u['errores']} errores, "
                    f"{int(u['tokens_entrada']) + int(u['tokens_salida'])} tokens"
                    for u in uso]
    except Exception:
        pass
    return "\n".join(out)


# =============================================================
# Agente
# =============================================================

def correr_agente(mensajes: list, canal: str, texto_usuario: str, cliente: ClienteLLM | None = None,
                  directa: bool | None = None, ejecutar=None) -> tuple[str, list, dict]:
    """
    Devuelve la respuesta final, la traza de herramientas y que modelos
    trabajaron. cliente, directa y ejecutar existen para medir
    (comparar.py): otro juego de rutas, con o sin redaccion directa, y
    herramientas simuladas para no tocar la base.
    """
    cliente = cliente or llm
    directa = REDACCION_DIRECTA if directa is None else directa
    ejecutar = ejecutar or H.ejecutar
    traza: list[dict] = []
    vistas: dict[str, str] = {}
    usadas: set[str] = set()
    pasos: list[dict] = []
    ultimo_resultado = ""

    def quien(sin_modelo: bool = False) -> dict:
        modelos = list(dict.fromkeys(p["modelo"] for p in pasos))
        return {"nombre": pasos[-1]["proveedor"] if pasos else "", "pasos": pasos,
                "modelo": " → ".join(modelos) + (" + directo" if sin_modelo else ""),
                "directa": sin_modelo}

    for _ in range(MAX_VUELTAS):
        clase = ("decidir" if not usadas else
                 "sintetizar" if usadas & SINTESIS else "redactar")
        t0 = time.time()
        data = cliente.chat([{"role": "system", "content": system_prompt(canal)}, *mensajes],
                            tools=H.TOOLS_API, clase=clase, proposito=clase,
                            carrera=CARRERA_SEG if clase in CON_CARRERA else 0,
                            confiable=_confiable)
        p = data["_proveedor"]
        pasos.append({"clase": clase, "proveedor": p["nombre"], "modelo": p["modelo"],
                      "ms": int((time.time() - t0) * 1000), "ms_modelo": p["ms"],
                      "tokens_salida": p.get("tokens_salida"), "carrera": bool(p.get("carrera"))})
        msg = data["choices"][0]["message"]
        mensajes.append(msg)

        llamadas = msg.get("tool_calls") or []
        if not llamadas:
            texto = (msg.get("content") or "").strip()
            # Un modelo pequeno a veces devuelve vacio tras usar una
            # herramienta: mejor el dato crudo que un "Listo." sin nada.
            return texto or ultimo_resultado or "Listo.", traza, quien()

        de_esta_vuelta: list[tuple[str, str]] = []
        for tc in llamadas:
            nombre = tc["function"]["name"]
            crudo = tc["function"].get("arguments") or "{}"
            try:
                args = crudo if isinstance(crudo, dict) else json.loads(crudo)
                if not isinstance(args, dict):
                    raise ValueError
            except ValueError:
                args, resultado = {}, "ERROR: los argumentos no eran un objeto JSON valido."
            else:
                firma = nombre + json.dumps(args, sort_keys=True, ensure_ascii=False)
                if firma in vistas:
                    # Corta los bucles: misma herramienta, mismos argumentos.
                    resultado = ("Ya hiciste exactamente esta llamada en este turno y el "
                                 "resultado fue:\n" + vistas[firma] +
                                 "\nNo la repitas: responde al usuario con eso.")
                else:
                    resultado = ejecutar(nombre, args, texto_usuario)
                    vistas[firma] = resultado
            traza.append({"herramienta": nombre, "args": args,
                          "ok": not resultado.startswith("ERROR")})
            usadas.add(nombre)
            de_esta_vuelta.append((nombre, resultado))
            ultimo_resultado = resultado
            mensajes.append({"role": "tool", "tool_call_id": tc.get("id") or nombre,
                             "content": resultado})

        if directa and _es_directa(de_esta_vuelta, texto_usuario):
            return _texto_directo(de_esta_vuelta), traza, quien(sin_modelo=True)

    return (ultimo_resultado or "No logre terminar. Intenta pedirmelo de otra forma, o usa "
            "/ayuda para ver los comandos directos."), traza, quien()


def procesar(chat_id: str, texto: str, canal: str) -> tuple[str, list, dict]:
    directo = comando(texto)
    if directo is not None:
        respuesta, traza, modelo = directo, [], {"nombre": "sin modelo", "modelo": "comando",
                                                 "ms": 0, "pasos": []}
    else:
        previos = [{"role": m["role"], "content": str(m["content"])[:MAX_HISTORIAL_CHARS]}
                   for m in H.historial(chat_id)]
        t0 = time.time()
        respuesta, traza, modelo = correr_agente(
            [*previos, {"role": "user", "content": texto}], canal, texto)
        modelo = {**modelo, "ms": int((time.time() - t0) * 1000)}
    try:
        H.guardar_turno(chat_id, texto, respuesta)
    except Exception as e:
        print(f"no pude guardar el turno: {e}", flush=True)
    return respuesta, traza, modelo


SIN_MODELO = ("Ahora mismo no tengo ningun modelo de lenguaje disponible, asi que no puedo "
              "entender frases libres. Los comandos directos siguen funcionando: /hoy, /semana, "
              "/pendientes, /horario, /plan, /propuestas, /estado.\n\nDetalle: ")


@asynccontextmanager
async def lifespan(app: FastAPI):
    for e in llm.estado():
        print(f"Modelo {e['proveedor']}: {e['modelo']}", flush=True)
    if not llm.configurado():
        print("Sin modelos configurados: solo funcionan los comandos con /.", flush=True)
    for clase, ruta in llm.rutas_efectivas(CLASES).items():
        print(f"Ruta {clase}: {' -> '.join(ruta)}", flush=True)
    print(f"Redaccion directa de acciones: {'si' if REDACCION_DIRECTA else 'no'}", flush=True)
    print(f"Carrera entre modelos: {f'a los {CARRERA_SEG:g} s' if CARRERA_SEG else 'no'}", flush=True)
    if os.environ.get("LLM_PRECALENTAR", "").strip() in ("1", "true", "si"):
        llm.precalentar()            # deja el modelo local cargado desde el arranque
    yield


app = FastAPI(title="Agente secretario", version="3.0", lifespan=lifespan)


class Mensaje(BaseModel):
    texto: str = Field(..., min_length=1, max_length=4000)
    chat_id: str = Field("web", max_length=64)


@app.get("/salud")
def salud():
    return {"ok": True, "modelos": llm.estado(),
            "llm_configurado": llm.configurado(), "rutas": llm.rutas_efectivas(CLASES),
            "redaccion_directa": REDACCION_DIRECTA, "carrera_seg": CARRERA_SEG}


@app.post("/calentar")
def calentar():
    """
    El panel lo llama al abrirse: si alguna ruta empieza por el modelo
    local, lo va cargando en la GPU mientras lees la pantalla. Asi la
    primera pregunta no paga los ~10 s de carga, y el modelo no ocupa
    la VRAM cuando no estas usando el agente (se descarga solo).
    """
    if llm.usa_local_primero():
        llm.precalentar()
        return {"ok": True, "calentando": True}
    return {"ok": True, "calentando": False}


# =============================================================
# Generar material de estudio (lo lanza el panel)
# =============================================================

PATRON_ID = r"^[0-9a-f-]{36}$"


class PedidoPalacio(BaseModel):
    clase_id: str = Field(..., pattern=PATRON_ID)


def _publico(t: dict) -> dict:
    return {k: t.get(k) for k in ("id", "clave", "clase_id", "estado", "paso", "resultado", "error")}


@app.post("/generar/palacio")
def generar_palacio(p: PedidoPalacio):
    """Encola el palacio mental de una clase y devuelve el trabajo para consultarlo."""
    if not llm.configurado():
        return JSONResponse(status_code=503, content={
            "detail": "No hay ningun modelo configurado (LLM_CADENA en .env)."})
    return _publico(estudio.lanzar(llm, p.clase_id))


class PedidoQuiz(BaseModel):
    tipo: Literal["quiz", "flojos", "simulacro", "ubicacion", "reto"] = "quiz"
    clase: str | None = Field(None, pattern=PATRON_ID)
    tarea: str | None = Field(None, pattern=PATRON_ID)
    tema: str | None = Field(None, pattern=PATRON_ID)
    punto: str | None = Field(None, pattern=PATRON_ID)       # del programa: un punto o una unidad
    nivel: str | None = Field(None, pattern=PATRON_ID)       # del mapa
    materia: str | None = Field(None, max_length=80)


@app.post("/generar/quiz")
def generar_quiz(p: PedidoQuiz):
    """Encola un quiz, simulacro, reto o prueba de ubicacion de una clase, una tarea, un tema, un nivel o una materia."""
    if not llm.configurado():
        return JSONResponse(status_code=503, content={
            "detail": "No hay ningun modelo configurado (LLM_CADENA en .env)."})
    if not (p.clase or p.tarea or p.tema or p.punto or p.nivel or p.materia):
        return JSONResponse(status_code=400, content={"detail": "Di de que es el quiz."})
    return _publico(practica.lanzar(llm, **p.model_dump()))


class PedidoExplicacion(BaseModel):
    tema: str = Field(..., pattern=PATRON_ID)


@app.post("/generar/explicacion")
def generar_explicacion(p: PedidoExplicacion):
    """Encola "Explicamelo" de un tema: que ideas debe traer la explicacion, sacadas de la clase."""
    if not llm.configurado():
        return JSONResponse(status_code=503, content={
            "detail": "No hay ningun modelo configurado (LLM_CADENA en .env)."})
    return _publico(practica.lanzar_explicacion(llm, p.tema))


class PedidoGuiada(BaseModel):
    sesion: str = Field(..., pattern=PATRON_ID)


@app.post("/generar/guiada")
def preparar_guiada(p: PedidoGuiada):
    """Encola las preguntas de una sesion guiada: se escriben mientras el estudiante hace lo primero."""
    if not llm.configurado():
        return JSONResponse(status_code=503, content={
            "detail": "No hay ningun modelo configurado (LLM_CADENA en .env)."})
    return _publico(guiada.lanzar(llm, p.sesion))


class PedidoNombres(BaseModel):
    materia: str = Field(..., min_length=2, max_length=20)


@app.post("/generar/niveles")
def nombrar_niveles(p: PedidoNombres):
    """Encola los nombres de los niveles del mapa que aun no tienen uno propio."""
    if not llm.configurado():
        return JSONResponse(status_code=503, content={
            "detail": "No hay ningun modelo configurado (LLM_CADENA en .env)."})
    return _publico(practica.lanzar_nombres(llm, p.materia))


class PedidoLaboratorios(BaseModel):
    materia: str = Field(..., min_length=2, max_length=20)


@app.post("/generar/laboratorios")
def buscar_laboratorios(p: PedidoLaboratorios):
    """Encola la busqueda de repositorios para practicar una materia. Tarda unos tres minutos: GitHub limita las busquedas."""
    if not llm.configurado():
        return JSONResponse(status_code=503, content={
            "detail": "No hay ningun modelo configurado (LLM_CADENA en .env)."})
    return _publico(laboratorios.lanzar(llm, p.materia))


class PedidoCorreccion(BaseModel):
    pregunta: str = Field(..., pattern=PATRON_ID)
    texto: str = Field(..., min_length=1, max_length=6000)
    confianza: int = Field(..., ge=1, le=3)


@app.post("/generar/correccion")
def corregir(p: PedidoCorreccion):
    """Corrige un intento de una pregunta abierta: senala el primer error, sin la solucion."""
    try:
        return practica.corregir(llm, p.pregunta, p.texto.strip(), p.confianza)
    except LLMNoDisponible as e:
        return JSONResponse(status_code=503, content={"detail": SIN_MODELO + str(e)})


@app.get("/generar")
def trabajos_en_curso():
    return [_publico(t) for t in estudio.trabajos_activos()]


@app.get("/generar/{trabajo_id}")
def ver_trabajo(trabajo_id: str):
    t = estudio.trabajo(trabajo_id)
    if not t:
        return JSONResponse(status_code=404, content={"detail": "No existe ese trabajo."})
    return _publico(t)


PAGINA_CHAT = (Path(__file__).parent / "chat.html").read_text(encoding="utf-8")


@app.get("/", response_class=HTMLResponse, include_in_schema=False)
def pagina_chat():
    """Interfaz de chat en el navegador: http://localhost:8002"""
    return PAGINA_CHAT


@app.get("/historial")
def ver_historial(chat_id: str = "web", limite: int = 30):
    """Ultimos mensajes de una conversacion (para repintar el chat al recargar)."""
    return H.historial(chat_id, min(limite, 100))


@app.post("/chat")
def chat(m: Mensaje):
    try:
        respuesta, traza, modelo = procesar(m.chat_id, m.texto.strip(), "web")
    except LLMNoDisponible as e:
        return JSONResponse(status_code=503, content={"detail": SIN_MODELO + str(e)})
    except Exception as e:
        return JSONResponse(status_code=502, content={"detail": str(e)[:500]})
    return {"respuesta": respuesta, "herramientas": traza, "modelo": modelo}
