"""
Cliente de modelos de lenguaje con cadena de proveedores.

El agente dependia de UN proveedor gratuito. Cuando ese proveedor
recorto su cuota, el proyecto entero se quedo sin cerebro. Aqui el
modelo deja de ser un punto unico de falla:

    LLM_CADENA=nube,local

Se prueba cada proveedor en orden. Si uno no puede (sin cuota, caido,
sin red, modelo mal escrito) se pasa al siguiente y el que fallo queda
en pausa el tiempo justo: un 429 "por minuto" son segundos; uno "por
dia" es hasta que el proveedor reinicia la cuota.

Todos hablan el formato OpenAI /chat/completions (Gemini, Ollama,
Groq, OpenRouter, LM Studio...), asi que agregar un proveedor es
agregar variables de entorno, no codigo:

    LLM_<NOMBRE>_URL           base de la API (termina en /v1 o similar)
    LLM_<NOMBRE>_MODELO        id del modelo
    LLM_<NOMBRE>_KEY           clave (vacia para servidores locales)
    LLM_<NOMBRE>_RPM           peticiones por minuto permitidas (0 = sin limite)
    LLM_<NOMBRE>_RPD           presupuesto de peticiones por dia (0 = sin limite)
    LLM_<NOMBRE>_CONTEXTO      ventana de contexto en tokens
    LLM_<NOMBRE>_RAZONAMIENTO  reasoning_effort a enviar ("none" apaga el
                               pensamiento en modelos locales; vacio = no enviar)

Tres optimizaciones para vivir de un free tier:

  * Presupuesto diario (RPD). Se cuenta lo usado desde el ultimo
    reinicio de cuota y, al llegar al tope, el proveedor se salta SIN
    preguntarle: no se quema una peticion (ni dos segundos) en un 429
    que ya se sabia. El contador sale de la base (tabla uso_llm) porque
    el agente y la cli comparten la misma clave.
  * Reserva para el chat. El trabajo por lotes (cli extraer) deja libres
    las ultimas N peticiones del dia: ingerir un semestre no puede dejar
    al asistente mudo hasta manana.
  * Precalentamiento. Cuando un proveedor entra en una pausa larga, el
    siguiente (si es local) se carga en la GPU en segundo plano: la
    primera respuesta tras conmutar no paga los 10-80 s de cargar el modelo.

Rutas por clase de trabajo. No todas las llamadas son iguales: pasar a
una frase un "OK: tarea creada" es mecanico; armar un palacio mental o
explicar lo que dijo el profesor es pensar. Cada llamada puede decir
de que clase es (chat(..., clase="redactar")) y el orden en que se
prueban los proveedores para esa clase se fija aparte:

    LLM_RUTA_REDACTAR=local,nube      lo mecanico, al modelo local
    LLM_RUTA_CREAR=nube,local         lo de pensar, a la nube

Una clase sin ruta usa el orden de LLM_CADENA. Los proveedores de la
cadena que la ruta no nombra quedan al final como respaldo: una ruta
cambia la preferencia, nunca deja una llamada sin quien la atienda.
(Las medidas que justifican cada ruta salen de servicios/agente/comparar.py.)

Carrera. La nube gratuita es rapida casi siempre (0,8 s) y a ratos muy
lenta: en hora pico se midieron llamadas de 8 a 16 s. Con carrera=2.5,
si el primer proveedor no ha respondido en 2,5 s se lanza el segundo EN
PARALELO y se usa lo que llegue primero. El caso normal no cambia; el
peor caso pasa de "lo que tarde la nube" a "2,5 s + lo que tarde el
local". Quien llama puede decir que respuestas del segundo no son de
fiar (confiable=...): entonces se espera al primero y la del segundo
queda de reserva.

Lo comparten el servicio "agente" y la "cli" (ver additional_contexts
en docker-compose.yml): una sola implementacion, un solo comportamiento.
"""

from __future__ import annotations

import json
import os
import re
import threading
import time
from collections import deque
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor
from concurrent.futures import TimeoutError as Vencido
from concurrent.futures import wait
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any, Callable
from zoneinfo import ZoneInfo

import httpx

GEMINI_URL = "https://generativelanguage.googleapis.com/v1beta/openai"

# Valores por omision de los proveedores con nombre conocido.
PREDETERMINADOS: dict[str, dict[str, Any]] = {
    "nube": {"url": GEMINI_URL, "modelo": "gemini-3.5-flash-lite", "rpm": 15, "rpd": 500,
             "contexto": 1_000_000, "razonamiento": "", "timeout": 120},
    "local": {"url": "http://ollama:11434/v1", "modelo": "qwen3.5:4b", "key": "ollama",
              "rpm": 0, "contexto": 8192, "razonamiento": "none", "timeout": 600},
}

CAMPOS_MENSAJE = {"role", "content", "tool_calls", "tool_call_id", "name"}

# Gemini firma cada llamada a herramienta ("thought_signature") y exige
# que la firma vuelva en el historial. Una llamada que hizo OTRO modelo
# no la trae, y Gemini rechaza el turno entero con un 400. Su API
# define este valor para ese caso: "no valides, esto viene de fuera".
# Sin el, seguir en la nube un turno que empezo el modelo local (o al
# reves, volver a la nube tras una conmutacion) era imposible.
FIRMA_AJENA = {"google": {"thought_signature": "skip_thought_signature_validator"}}


class LLMNoDisponible(RuntimeError):
    """Ningun proveedor de la cadena pudo responder."""


@dataclass
class Proveedor:
    nombre: str
    url: str
    modelo: str
    key: str = ""
    rpm: float = 0
    contexto: int = 1_000_000
    razonamiento: str = ""
    timeout: float = 120
    rpd: int = 0                   # presupuesto diario; 0 = sin limite
    # --- estado en memoria ---
    pausa_hasta: float = 0.0
    motivo: str = ""
    ventana: deque = field(default_factory=deque)
    usadas: int = 0                # exitosas desde el ultimo reinicio de cuota
    dia: str = ""                  # dia (del Pacifico) al que corresponde "usadas"

    def es_local(self) -> bool:
        return self.nombre == "local" or ":11434" in self.url or "localhost" in self.url

    def es_gemini(self) -> bool:
        return "googleapis.com" in self.url

    def espera(self) -> float:
        """Segundos hasta poder usarlo: por pausa o por limite de RPM."""
        ahora = time.time()
        e = max(0.0, self.pausa_hasta - ahora)
        if self.rpm > 0:
            while self.ventana and ahora - self.ventana[0] >= 60:
                self.ventana.popleft()
            if len(self.ventana) >= self.rpm:
                e = max(e, 60 - (ahora - self.ventana[0]) + 0.2)
        return e

    def pausar(self, segundos: float, motivo: str) -> None:
        self.pausa_hasta = max(self.pausa_hasta, time.time() + segundos)
        self.motivo = motivo


def _env(nombre: str, campo: str) -> str:
    return os.environ.get(f"LLM_{nombre.upper()}_{campo}", "").strip()


def cargar_cadena(variable: str = "LLM_CADENA") -> list[Proveedor]:
    """
    Lee la cadena del entorno. Compatibilidad: si no hay LLM_CADENA se
    arma una de un solo proveedor con las variables antiguas
    (LLM_BASE_URL, LLM_MODEL, LLM_API_KEY).
    """
    nombres = [n.strip().lower() for n in
               (os.environ.get(variable) or os.environ.get("LLM_CADENA") or "").split(",")
               if n.strip()]
    if not nombres:
        nombres = ["nube"]

    cadena = []
    for n in nombres:
        pre = PREDETERMINADOS.get(n, {})
        url = _env(n, "URL") or pre.get("url", "")
        modelo = _env(n, "MODELO") or pre.get("modelo", "")
        key = _env(n, "KEY") or pre.get("key", "")
        if n == "nube":      # variables de la version anterior
            url = _env(n, "URL") or os.environ.get("LLM_BASE_URL", "").strip() or url
            modelo = _env(n, "MODELO") or os.environ.get("LLM_MODEL", "").strip() or modelo
            key = _env(n, "KEY") or os.environ.get("LLM_API_KEY", "").strip()
        if not url or not modelo:
            print(f"[llm] proveedor '{n}' sin URL o modelo: se ignora "
                  f"(faltan LLM_{n.upper()}_URL / LLM_{n.upper()}_MODELO)", flush=True)
            continue
        raz = os.environ.get(f"LLM_{n.upper()}_RAZONAMIENTO")
        cadena.append(Proveedor(
            nombre=n, url=url.rstrip("/"), modelo=modelo, key=key,
            rpm=float(_env(n, "RPM") or pre.get("rpm", 0)),
            contexto=int(_env(n, "CONTEXTO") or pre.get("contexto", 32_000)),
            razonamiento=(raz.strip() if raz is not None else pre.get("razonamiento", "")),
            timeout=float(_env(n, "TIMEOUT") or pre.get("timeout", 120)),
            rpd=int(_env(n, "RPD") or pre.get("rpd", 0)),
        ))
    return cadena


def cargar_rutas() -> dict[str, list[str]]:
    """LLM_RUTA_<CLASE>=proveedor,proveedor  ->  {"clase": ["proveedor", ...]}"""
    rutas = {}
    for k, v in os.environ.items():
        if k.startswith("LLM_RUTA_") and v.strip():
            rutas[k[len("LLM_RUTA_"):].lower()] = [n.strip().lower() for n in v.split(",")
                                                   if n.strip()]
    return rutas


def _dia_de_cuota() -> str:
    return datetime.now(ZoneInfo("America/Los_Angeles")).date().isoformat()


def _segundos_hasta_reinicio_diario() -> float:
    """Gemini reinicia la cuota diaria a medianoche del Pacifico."""
    ahora = datetime.now(ZoneInfo("America/Los_Angeles"))
    manana = (ahora + timedelta(days=1)).replace(hour=0, minute=2, second=0, microsecond=0)
    return (manana - ahora).total_seconds()


def _clasificar_429(r: httpx.Response) -> tuple[float, str]:
    """Cuanto pausar y por que. Distingue cuota por minuto de cuota por dia."""
    texto = r.text[:4000]
    if re.search(r"PerDay|per day|daily|RPD|TPD", texto, re.I):
        if "googleapis" in str(r.request.url):
            return _segundos_hasta_reinicio_diario(), "cuota diaria agotada"
        return 3600, "cuota diaria agotada"
    m = re.search(r'"retryDelay"\s*:\s*"(\d+(?:\.\d+)?)s"', texto)
    if m:
        return float(m.group(1)) + 1, "limite por minuto"
    cab = r.headers.get("retry-after", "")
    if cab.replace(".", "", 1).isdigit():
        return float(cab) + 1, "limite por minuto"
    return 30, "limite por minuto"


def _mensaje_error(r: httpx.Response) -> str:
    try:
        d = r.json()
        if isinstance(d, list) and d:
            d = d[0]
        e = d.get("error", d)
        if isinstance(e, dict):
            return str(e.get("message") or e)[:240]
        return str(e)[:240]
    except Exception:
        return r.text[:240]


class ClienteLLM:
    """
    chat() devuelve la respuesta con formato OpenAI, mas "_proveedor".
    El mensaje del asistente viene marcado con "_prov": si el turno
    sigue en otro proveedor (conmutacion a mitad de un bucle de
    herramientas) se le quitan los campos propios del anterior, que el
    nuevo rechazaria.
    """

    def __init__(self, cadena: list[Proveedor] | None = None, servicio: str = "agente",
                 registrar: Callable[[dict], None] | None = None,
                 uso_del_dia: Callable[[], dict[str, int]] | None = None,
                 reserva: int = 0, rutas: dict[str, list[str]] | None = None,
                 carrera: float = 0):
        """
        uso_del_dia: devuelve {proveedor: peticiones exitosas desde el
          reinicio de cuota}, contando TODOS los servicios (sale de la base).
        reserva: peticiones del presupuesto diario que este cliente no toca.
        rutas: {clase de trabajo: [proveedores en orden]}; por omision, LLM_RUTA_*.
        carrera: segundos de ventaja del primer proveedor antes de lanzar el
          segundo en paralelo (0 = sin carrera). Se puede fijar por llamada.
        """
        self.cadena = cadena if cadena is not None else cargar_cadena()
        self.rutas = rutas if rutas is not None else cargar_rutas()
        self.carrera = carrera
        self.servicio = servicio
        self.registrar = registrar
        self.uso_del_dia = uso_del_dia
        self.reserva = reserva
        self._sincronizado = 0.0
        self._calentando: set[str] = set()
        self._candado = threading.Lock()
        self._http = httpx.Client()

    # ---------- presupuesto diario ----------

    def _sincronizar(self, forzar: bool = False) -> None:
        """Trae de la base lo usado hoy; como mucho una vez por minuto."""
        hoy = _dia_de_cuota()
        for p in self.cadena:
            if p.dia != hoy:                 # paso la medianoche del Pacifico
                p.dia, p.usadas = hoy, 0
        if not self.uso_del_dia or (not forzar and time.time() - self._sincronizado < 60):
            return
        self._sincronizado = time.time()
        try:
            usado = self.uso_del_dia() or {}
        except Exception:
            return                           # sin base, se sigue con el contador local
        for p in self.cadena:
            p.usadas = max(p.usadas, int(usado.get(p.nombre, 0)))

    def _sin_presupuesto(self, p: Proveedor) -> str | None:
        if not p.rpd:
            return None
        if p.usadas >= p.rpd:
            return f"presupuesto diario agotado ({p.usadas} de {p.rpd})"
        if p.usadas >= p.rpd - self.reserva:
            return (f"quedan {p.rpd - p.usadas} de {p.rpd} peticiones de hoy, "
                    f"reservadas para el chat")
        return None

    # ---------- precalentamiento ----------

    def precalentar(self, p: Proveedor | None = None) -> None:
        """Carga en memoria el primer proveedor local, en segundo plano."""
        p = p or next((x for x in self.cadena if x.es_local()), None)
        if p is None or p.nombre in self._calentando:
            return
        self._calentando.add(p.nombre)

        def tarea():
            try:
                self._http.post(f"{p.url}/chat/completions",
                                headers={"Authorization": f"Bearer {p.key}"} if p.key else {},
                                json={"model": p.modelo, "max_tokens": 1,
                                      "messages": [{"role": "user", "content": "hola"}],
                                      **({"reasoning_effort": p.razonamiento}
                                         if p.razonamiento else {})},
                                timeout=p.timeout)
            except Exception:
                pass
            finally:
                self._calentando.discard(p.nombre)

        threading.Thread(target=tarea, daemon=True).start()

    def _al_pausar(self, p: Proveedor, segundos: float) -> None:
        """Si la pausa es larga y el siguiente de la cadena es local, se va cargando."""
        if segundos < 60:
            return
        try:
            siguiente = self.cadena[self.cadena.index(p) + 1]
        except (ValueError, IndexError):
            return
        if siguiente.es_local():
            self.precalentar(siguiente)

    # ---------- rutas ----------

    def orden(self, clase: str | None = None) -> list[Proveedor]:
        """Proveedores en el orden en que se prueban para una clase de trabajo."""
        nombres = self.rutas.get((clase or "").lower())
        if not nombres:
            return list(self.cadena)
        por_nombre = {p.nombre: p for p in self.cadena}
        primero = [por_nombre[n] for n in nombres if n in por_nombre]
        return primero + [p for p in self.cadena if p not in primero]

    def rutas_efectivas(self, clases: list[str]) -> dict[str, list[str]]:
        return {c: [p.nombre for p in self.orden(c)] for c in clases}

    def usa_local_primero(self) -> bool:
        """Alguna ruta (o la cadena) arranca por un modelo local? Conviene tenerlo cargado."""
        ordenes = [self.orden(c) for c in self.rutas] + [list(self.cadena)]
        return any(o and o[0].es_local() for o in ordenes)

    # ---------- estado ----------

    def configurado(self) -> bool:
        return bool(self.cadena)

    def estado(self) -> list[dict]:
        self._sincronizar()
        with self._candado:
            out = []
            for p in self.cadena:
                tope = self._sin_presupuesto(p)
                out.append({"proveedor": p.nombre, "modelo": p.modelo,
                            "disponible": p.espera() <= 0 and not tope,
                            "espera_seg": round(p.espera()),
                            "motivo": tope or (p.motivo if p.espera() > 0 else ""),
                            "usadas_hoy": p.usadas, "presupuesto_diario": p.rpd})
            return out

    def contexto_disponible(self, clase: str | None = None) -> int:
        """Ventana del primer proveedor que hoy puede responder (para esa clase de trabajo)."""
        self._sincronizar()
        orden = self.orden(clase)
        with self._candado:
            for p in orden:
                if p.espera() <= 0 and not self._sin_presupuesto(p):
                    return p.contexto
        return orden[0].contexto if orden else 0

    def contexto_minimo(self) -> int:
        """La ventana mas chica de la cadena: lo que cabe ahi, cabe en cualquiera."""
        return min((p.contexto for p in self.cadena), default=0)

    # ---------- llamada ----------

    def chat(self, mensajes: list[dict], tools: list | None = None, json_mode: bool = False,
             temperatura: float = 0.2, proposito: str = "chat", max_tokens: int | None = None,
             tokens_aprox: int = 0, paciencia: float = 20, clase: str | None = None,
             carrera: float | None = None,
             confiable: Callable[[dict], bool] | None = None, piensa: str | None = None) -> dict:
        """
        piensa: "low", "medium" o "high" para que el modelo de la nube
          razone antes de responder. Mejor y mas lento; el local lo ignora.
        tokens_aprox: tamano estimado del pedido; se saltan los
          proveedores cuya ventana de contexto no alcanza.
        paciencia: segundos que vale la pena esperar a que un proveedor
          en pausa vuelva. Corto para el chat, largo para lotes.
        clase: clase de trabajo (decidir, redactar, sintetizar, crear...);
          fija el orden de los proveedores segun LLM_RUTA_<CLASE>.
        carrera: ver arriba. None = lo que diga el cliente.
        confiable: en una carrera, si la respuesta del SEGUNDO proveedor
          se puede usar sin esperar al primero.
        """
        if not self.cadena:
            raise LLMNoDisponible("No hay ningun modelo configurado. Revisa LLM_CADENA en .env.")

        candidatos = [p for p in self.orden(clase) if p.contexto >= tokens_aprox * 1.15]
        if not candidatos:
            raise LLMNoDisponible(
                f"El pedido (~{tokens_aprox} tokens) no cabe en la ventana de ningun modelo.")

        pedido = (list(mensajes), tools, json_mode, temperatura, proposito, max_tokens, piensa, paciencia)
        ventaja = self.carrera if carrera is None else carrera
        if ventaja and ventaja > 0 and len(candidatos) > 1:
            return self._carrera(candidatos, ventaja, confiable, pedido)
        return self._en_orden(candidatos, *pedido)

    def _carrera(self, candidatos: list[Proveedor], ventaja: float,
                 confiable: Callable[[dict], bool] | None, pedido: tuple) -> dict:
        primero, resto = candidatos[:1], candidatos[1:]
        paciencia = pedido[-1]
        hilos = ThreadPoolExecutor(max_workers=2)
        try:
            f1 = hilos.submit(self._en_orden, primero, *pedido)
            try:
                return f1.result(timeout=ventaja)          # lo normal: llego a tiempo
            except Vencido:
                pass
            except LLMNoDisponible:                        # no puede: conmutacion de siempre
                return self._en_orden(resto, *pedido)

            f2 = hilos.submit(self._en_orden, resto, *pedido)
            pendientes, reserva, fallos = {f1, f2}, None, []
            limite = time.time() + max(paciencia, 30)
            while pendientes and time.time() < limite:
                hechos, pendientes = wait(pendientes, timeout=max(limite - time.time(), 0.1),
                                          return_when=FIRST_COMPLETED)
                for f in hechos:
                    try:
                        r = f.result()
                    except LLMNoDisponible as e:
                        fallos.append(e)
                        continue
                    if f is f1:
                        return r
                    r["_proveedor"]["carrera"] = True      # gano el segundo
                    if confiable is None or confiable(r):
                        return r
                    reserva = r                            # no es de fiar: se espera al primero
            if reserva is not None:
                return reserva
            if fallos:
                raise fallos[0]
            raise LLMNoDisponible("Ningun modelo respondio a tiempo.")
        finally:
            hilos.shutdown(wait=False)      # el que pierde termina solo, en segundo plano

    def _en_orden(self, candidatos: list[Proveedor], mensajes: list[dict], tools, json_mode,
                  temperatura, proposito, max_tokens, piensa, paciencia) -> dict:
        """Prueba los candidatos en orden hasta que uno responda."""
        limite = time.time() + paciencia
        descartados: dict[str, str] = {}
        self._sincronizar()

        while True:
            for p in candidatos:
                if p.nombre in descartados:
                    continue
                with self._candado:
                    tope = self._sin_presupuesto(p)
                    if tope:                 # se salta sin gastar una peticion en el 429
                        descartados[p.nombre] = tope
                        self._al_pausar(p, 3600)
                        continue
                    if p.espera() > 0:
                        continue
                    p.ventana.append(time.time())
                resp, error, fatal = self._intentar(p, mensajes, tools, json_mode,
                                                    temperatura, proposito, max_tokens, piensa)
                if resp is not None:
                    return resp
                if fatal:
                    descartados[p.nombre] = error

            vivos = [p for p in candidatos if p.nombre not in descartados]
            if not vivos:
                break
            with self._candado:
                espera = min(p.espera() for p in vivos)
            if time.time() + espera > limite:
                break
            time.sleep(max(espera, 0.5))

        partes = []
        for p in candidatos:
            if p.nombre in descartados:
                partes.append(f"{p.nombre} ({p.modelo}): {descartados[p.nombre]}")
            elif p.espera() > 0:
                partes.append(f"{p.nombre} ({p.modelo}): {p.motivo}, "
                              f"vuelve en {_duracion(p.espera())}")
        raise LLMNoDisponible("Ningun modelo pudo responder. " + " | ".join(partes))

    # ---------- internos ----------

    def _salientes(self, p: Proveedor, mensajes: list[dict]) -> list[dict]:
        out = []
        for m in mensajes:
            origen = m.get("_prov")
            m2 = {k: v for k, v in m.items() if k != "_prov"}
            if m2.get("role") == "assistant" and origen != p.nombre:
                m2 = {k: v for k, v in m2.items() if k in CAMPOS_MENSAJE}
                if m2.get("tool_calls"):
                    m2["tool_calls"] = [
                        {"id": tc.get("id"), "type": "function",
                         "function": {"name": tc["function"]["name"],
                                      "arguments": _args_texto(tc["function"].get("arguments"))},
                         **({"extra_content": FIRMA_AJENA} if p.es_gemini() else {})}
                        for tc in m2["tool_calls"]]
                if m2.get("content") is None:
                    m2["content"] = ""
            out.append(m2)
        return out

    def _intentar(self, p: Proveedor, mensajes, tools, json_mode, temperatura,
                  proposito, max_tokens, piensa=None) -> tuple[dict | None, str, bool]:
        """Devuelve (respuesta, error, fatal). fatal = no reintentar en esta llamada."""
        cuerpo: dict[str, Any] = {"model": p.modelo, "messages": self._salientes(p, mensajes),
                                  "temperature": temperatura}
        if tools:
            cuerpo["tools"] = tools
        if json_mode:
            cuerpo["response_format"] = {"type": "json_object"}
        piensa = piensa if p.es_gemini() else None
        if piensa or p.razonamiento:
            cuerpo["reasoning_effort"] = piensa or p.razonamiento
        if max_tokens:                                 # lo que piensa gasta de este mismo tope
            cuerpo["max_tokens"] = max_tokens + (8000 if piensa else 0)
        cabeceras = {"Authorization": f"Bearer {p.key}"} if p.key else {}

        for intento in (1, 2):
            t0 = time.time()
            try:
                r = self._http.post(f"{p.url}/chat/completions", headers=cabeceras,
                                    json=cuerpo, timeout=p.timeout)
            except httpx.TimeoutException:
                self._anotar(p, proposito, 0, t0, error="timeout")
                p.pausar(60, "no respondio a tiempo")
                return None, "no respondio a tiempo", True
            except httpx.HTTPError as e:
                self._anotar(p, proposito, 0, t0, error=f"{type(e).__name__}: {e}")
                p.pausar(45, "sin conexion")
                return None, "sin conexion con el servidor del modelo", True
            ms = int((time.time() - t0) * 1000)

            if r.status_code == 200:
                try:
                    data = r.json()
                    msg = data["choices"][0]["message"]
                except Exception:
                    self._anotar(p, proposito, 200, t0, error="respuesta sin choices")
                    return None, "respuesta vacia o mal formada", True
                if isinstance(msg.get("content"), str):
                    msg["content"] = re.sub(r"<think>.*?</think>\s*", "", msg["content"],
                                            flags=re.S)
                msg["_prov"] = p.nombre
                p.usadas += 1
                uso = data.get("usage") or {}
                self._anotar(p, proposito, 200, t0, uso.get("prompt_tokens"),
                             uso.get("completion_tokens"))
                p.motivo = ""
                data["_proveedor"] = {"nombre": p.nombre, "modelo": p.modelo, "ms": ms,
                                      "tokens_entrada": uso.get("prompt_tokens"),
                                      "tokens_salida": uso.get("completion_tokens")}
                return data, "", False

            error = _mensaje_error(r)
            self._anotar(p, proposito, r.status_code, t0, error=error)

            if r.status_code == 429:
                segundos, motivo = _clasificar_429(r)
                p.pausar(segundos, motivo)
                self._al_pausar(p, segundos)
                return None, motivo, False          # reintentable cuando pase la pausa
            if r.status_code >= 500:
                if intento == 1:                    # los 503 de sobrecarga suelen ser fugaces
                    time.sleep(2)
                    continue
                p.pausar(30, f"error {r.status_code} del proveedor")
                return None, f"error {r.status_code}: {error}", True
            # Gemini responde 400 (no 401) cuando la clave no es valida.
            if r.status_code in (401, 403) or re.search(r"api[ _-]?key", error, re.I):
                p.pausar(600, "clave rechazada")
                self._al_pausar(p, 600)
                return None, f"clave rechazada ({r.status_code}). Revisa LLM_{p.nombre.upper()}_KEY", True
            if r.status_code == 404:
                p.pausar(600, "modelo no encontrado")
                pista = (f" Descargalo: docker compose exec ollama ollama pull {p.modelo}"
                         if "11434" in p.url else "")
                return None, f'el modelo "{p.modelo}" no existe en ese servidor.{pista}', True
            return None, f"pedido rechazado ({r.status_code}): {error}", True
        return None, "error del proveedor", True

    def _anotar(self, p: Proveedor, proposito: str, estado: int, t0: float,
                t_in: int | None = None, t_out: int | None = None, error: str | None = None):
        if not self.registrar:
            return
        try:
            self.registrar({"servicio": self.servicio, "proposito": proposito,
                            "proveedor": p.nombre, "modelo": p.modelo, "estado": estado,
                            "tokens_entrada": t_in, "tokens_salida": t_out,
                            "duracion_ms": int((time.time() - t0) * 1000), "error": error})
        except Exception:
            pass        # la bitacora nunca debe tumbar una respuesta


def _args_texto(a: Any) -> str:
    if isinstance(a, str):
        return a or "{}"
    return json.dumps(a or {}, ensure_ascii=False)


def _duracion(seg: float) -> str:
    seg = int(seg)
    if seg < 90:
        return f"{seg} s"
    if seg < 5400:
        return f"{seg // 60} min"
    return f"{seg // 3600} h {seg % 3600 // 60} min"


# Una formula copiada tal cual ("\alpha", "50\%") trae una barra donde JSON pide dos. Unas dan error, y otras no:
# \frac o \times se leerian como un salto de pagina y un tabulador, y la formula quedaria danada sin avisar.
_ESCAPES = re.compile(r"""\\(?:["\\/]|u[0-9a-fA-F]{4}|
    (?!(?:theta|times|text\w*|tau|tan|to|neq|nabla|rho|right\w*|rangle)(?![a-zA-Z]))[nrt])|\\""", re.X)


def _json_tolerante(s: str) -> dict:
    return json.loads(_ESCAPES.sub(lambda m: m[0] if len(m[0]) > 1 else r"\\", s))


def json_de_respuesta(data: dict) -> dict:
    """Extrae el objeto JSON de una respuesta en modo JSON, tolerando cercas de markdown."""
    crudo = (data["choices"][0]["message"].get("content") or "").strip()
    crudo = re.sub(r"^```(?:json)?\s*|\s*```$", "", crudo).strip()
    try:
        return _json_tolerante(crudo)
    except json.JSONDecodeError:
        # Algunos modelos locales escriben texto antes o despues del objeto.
        i, j = crudo.find("{"), crudo.rfind("}")
        if i >= 0 and j > i:
            return _json_tolerante(crudo[i:j + 1])
        raise
