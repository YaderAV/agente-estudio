#!/usr/bin/env python3
"""
Prueba de la conmutacion entre proveedores de llm.py, sin internet y
sin gastar cuota: levanta dos servidores falsos en este mismo proceso
y los hace fallar de las formas que fallan los de verdad.

    docker compose exec agente python prueba_llm.py
"""

import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from llm import ClienteLLM, LLMNoDisponible, Proveedor, json_de_respuesta

OK = {"choices": [{"message": {"role": "assistant", "content": "hola"}}],
      "usage": {"prompt_tokens": 10, "completion_tokens": 2}}
CUOTA_DIA = [{"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": "Quota exceeded",
                        "details": [{"violations": [{"quotaId":
                                     "GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}]
CUOTA_MIN = [{"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": "Quota exceeded",
                        "details": [{"violations": [{"quotaId":
                                     "GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]},
                                    {"retryDelay": "2s"}]}}]


class Falso:
    """Servidor /chat/completions que responde lo que diga su guion."""

    def __init__(self, puerto: int):
        self.guion: list[tuple[int, object]] = []
        self.recibidos: list[dict] = []
        self.demora = 0.0                     # segundos antes de contestar
        yo = self

        class Manejador(BaseHTTPRequestHandler):
            def do_POST(self):
                cuerpo = json.loads(self.rfile.read(int(self.headers["content-length"])))
                yo.recibidos.append(cuerpo)
                estado, datos = yo.guion.pop(0) if yo.guion else (200, OK)
                time.sleep(yo.demora)
                salida = json.dumps(datos).encode()
                self.send_response(estado)
                self.send_header("content-type", "application/json")
                self.send_header("content-length", str(len(salida)))
                self.end_headers()
                self.wfile.write(salida)

            def log_message(self, *a):
                pass

        self.servidor = ThreadingHTTPServer(("127.0.0.1", puerto), Manejador)
        threading.Thread(target=self.servidor.serve_forever, daemon=True).start()


def cadena(*puertos, contextos=None):
    return [Proveedor(nombre=f"p{i}", url=f"http://127.0.0.1:{p}", modelo=f"modelo-{i}",
                      contexto=(contextos or {}).get(i, 100_000), timeout=5)
            for i, p in enumerate(puertos, 1)]


a, b = Falso(9101), Falso(9102)
MSJ = [{"role": "user", "content": "hola"}]
fallos = 0


def caso(nombre, cond, detalle=""):
    global fallos
    fallos += not cond
    print(f"  {'OK ' if cond else 'MAL'} {nombre}{'  -> ' + str(detalle) if not cond else ''}")


print("\nConmutacion entre proveedores")

# 1. Cuota diaria agotada en el primero: responde el segundo y el primero queda en pausa larga.
a.guion = [(429, CUOTA_DIA)]
c = ClienteLLM(cadena(9101, 9102), servicio="prueba")
r = c.chat(MSJ)
caso("cuota DIARIA agotada en el 1o -> responde el 2o", r["_proveedor"]["nombre"] == "p2", r)
e = c.estado()[0]
caso("  el 1o queda en pausa por horas, con el motivo", e["espera_seg"] > 600
     and "diaria" in e["motivo"], e)
antes = len(a.recibidos)
c.chat(MSJ)
caso("  y no se le vuelve a preguntar mientras dure la pausa", len(a.recibidos) == antes)

# 2. Limite por minuto y no hay otro proveedor: espera lo que pide el servidor y reintenta.
a.guion = [(429, CUOTA_MIN)]
c = ClienteLLM(cadena(9101), servicio="prueba")
t0 = time.time()
r = c.chat(MSJ, paciencia=15)
caso("limite POR MINUTO sin alternativa -> espera y reintenta solo",
     r["_proveedor"]["nombre"] == "p1" and 2 <= time.time() - t0 < 10, time.time() - t0)

# 3. El primero esta apagado (conexion rechazada).
c = ClienteLLM(cadena(9199, 9102), servicio="prueba")
r = c.chat(MSJ)
caso("el 1o no responde (apagado) -> responde el 2o", r["_proveedor"]["nombre"] == "p2")

# 4. Error 500 pasajero: se reintenta una vez en el mismo proveedor.
a.guion = [(503, {"error": {"message": "overloaded"}})]
c = ClienteLLM(cadena(9101), servicio="prueba")
r = c.chat(MSJ)
caso("503 pasajero -> reintento en el mismo proveedor", r["_proveedor"]["nombre"] == "p1")

# 5. Clave invalida en el primero.
a.guion = [(401, {"error": {"message": "API key not valid"}})]
c = ClienteLLM(cadena(9101, 9102), servicio="prueba")
r = c.chat(MSJ)
caso("clave rechazada en el 1o -> responde el 2o", r["_proveedor"]["nombre"] == "p2")

# 5b. Gemini devuelve 400, no 401, cuando la clave no es valida: tambien debe pausarlo.
a.guion = [(400, [{"error": {"code": 400, "status": "INVALID_ARGUMENT",
                             "message": "API key not valid. Please pass a valid API key."}}])]
c = ClienteLLM(cadena(9101, 9102), servicio="prueba")
r = c.chat(MSJ)
e = c.estado()[0]
caso("clave invalida al estilo Gemini (400) -> responde el 2o y el 1o queda en pausa",
     r["_proveedor"]["nombre"] == "p2" and not e["disponible"] and "clave" in e["motivo"], e)

# 6. Todos fallan: error legible, no una traza.
a.guion = [(401, {"error": {"message": "API key not valid"}})]
c = ClienteLLM(cadena(9101, 9199), servicio="prueba")
try:
    c.chat(MSJ, paciencia=2)
    caso("todos fallan -> LLMNoDisponible", False, "no lanzo excepcion")
except LLMNoDisponible as e:
    caso("todos fallan -> error que explica que paso con cada uno",
         "p1" in str(e) and "p2" in str(e) and "clave" in str(e), e)

# 7. Un pedido grande se salta al modelo de ventana chica.
c = ClienteLLM(cadena(9101, 9102, contextos={1: 8_000, 2: 1_000_000}), servicio="prueba")
r = c.chat(MSJ, tokens_aprox=20_000)
caso("pedido de 20k tokens -> se salta el modelo de 8k de contexto",
     r["_proveedor"]["nombre"] == "p2")

# 8. Al cambiar de proveedor a mitad de turno, no viajan campos propios del anterior.
b.recibidos.clear()
historial = MSJ + [{"role": "assistant", "content": None, "_prov": "p1",
                    "extra_content": {"google": {"thought_signature": "abc"}},
                    "tool_calls": [{"id": "x1", "type": "function", "extra_content": {"g": 1},
                                    "function": {"name": "agenda", "arguments": {"desde": "hoy"}}}]},
                   {"role": "tool", "tool_call_id": "x1", "content": "nada"}]
a.guion = [(429, CUOTA_DIA)]
c = ClienteLLM(cadena(9101, 9102), servicio="prueba")
c.chat(historial)
enviado = json.dumps(b.recibidos[-1])
caso("cambio de proveedor a mitad de turno -> mensajes saneados",
     "_prov" not in enviado and "extra_content" not in enviado
     and isinstance(b.recibidos[-1]["messages"][1]["tool_calls"][0]["function"]["arguments"], str),
     enviado[:300])

# 9. La bitacora de uso recibe cada intento, tambien los fallidos.
bitacora = []
a.guion = [(429, CUOTA_DIA)]
c = ClienteLLM(cadena(9101, 9102), servicio="prueba", registrar=bitacora.append)
c.chat(MSJ)
caso("la bitacora registra el 429 y el 200", [x["estado"] for x in bitacora] == [429, 200],
     bitacora)

# 10. Presupuesto diario: al llegar al tope, el proveedor se salta SIN preguntarle.
a.recibidos.clear()
c = ClienteLLM(cadena(9101, 9102), servicio="prueba", uso_del_dia=lambda: {"p1": 500})
c.cadena[0].rpd = 500
r = c.chat(MSJ)
caso("presupuesto diario agotado (500 de 500) -> va directo al 2o, sin gastar una peticion",
     r["_proveedor"]["nombre"] == "p2" and len(a.recibidos) == 0, len(a.recibidos))
e = c.estado()[0]
caso("  y el estado lo explica", not e["disponible"] and "500 de 500" in e["motivo"], e)

# 11. Reserva para el chat: el trabajo por lotes deja libres las ultimas peticiones del dia.
a.recibidos.clear()
lote = ClienteLLM(cadena(9101, 9102), servicio="cli", uso_del_dia=lambda: {"p1": 420},
                  reserva=100)
lote.cadena[0].rpd = 500
chat = ClienteLLM(cadena(9101, 9102), servicio="agente", uso_del_dia=lambda: {"p1": 420})
chat.cadena[0].rpd = 500
caso("con 420 de 500 usadas y reserva de 100: el lote ya no usa la nube",
     lote.chat(MSJ)["_proveedor"]["nombre"] == "p2")
caso("  pero el chat si", chat.chat(MSJ)["_proveedor"]["nombre"] == "p1")

# 12. El contador local sube con cada respuesta, aunque la base no conteste.
def base_caida():
    raise RuntimeError("sin base")
c = ClienteLLM(cadena(9101), servicio="prueba", uso_del_dia=base_caida)
c.cadena[0].rpd = 3
for _ in range(3):
    c.chat(MSJ)
try:
    c.chat(MSJ, paciencia=1)
    caso("contador local: la 4a peticion de un presupuesto de 3 no sale", False)
except LLMNoDisponible as e:
    caso("contador local: la 4a peticion de un presupuesto de 3 no sale", "3 de 3" in str(e), e)

print("\nRutas por clase de trabajo y carrera")

# 13. LLM_RUTA_<CLASE>: cada clase de trabajo sigue su propio orden.
c = ClienteLLM(cadena(9101, 9102), servicio="prueba", rutas={"redactar": ["p2", "p1"]})
caso("ruta 'redactar' = p2,p1 -> responde el 2o",
     c.chat(MSJ, clase="redactar")["_proveedor"]["nombre"] == "p2")
caso("  y una clase sin ruta sigue la cadena",
     c.chat(MSJ, clase="decidir")["_proveedor"]["nombre"] == "p1")

# 14. Carrera: el primero contesta a tiempo -> al segundo ni se le pregunta.
antes = len(b.recibidos)
c = ClienteLLM(cadena(9101, 9102), servicio="prueba", carrera=1.0)
r = c.chat(MSJ)
caso("carrera, el 1o llega a tiempo -> el 2o no gasta nada",
     r["_proveedor"]["nombre"] == "p1" and len(b.recibidos) == antes)

# 15. Carrera: el primero se demora -> se lanza el segundo y gana.
a.demora = 3.0
t0 = time.time()
r = c.chat(MSJ)
caso("carrera, el 1o se demora 3 s -> gana el 2o antes de 2 s",
     r["_proveedor"]["nombre"] == "p2" and r["_proveedor"].get("carrera") and time.time() - t0 < 2,
     (r["_proveedor"], round(time.time() - t0, 1)))

# 16. Carrera: si la respuesta del segundo no es de fiar, se espera al primero.
t0 = time.time()
r = c.chat(MSJ, confiable=lambda r: False)
caso("carrera con respuesta no confiable del 2o -> se espera al 1o",
     r["_proveedor"]["nombre"] == "p1" and time.time() - t0 >= 2.5, r["_proveedor"])
a.demora = 0.0
time.sleep(3.5)                       # que termine la peticion lenta que quedo colgando

# 17. Gemini exige una "firma de pensamiento" en las llamadas a herramientas
# que el mismo hizo. Las que hizo OTRO modelo llevan la firma comodin.
gem = Proveedor(nombre="nube", url="http://127.0.0.1:9101/googleapis.com", modelo="gemini", timeout=5)
c = ClienteLLM([gem], servicio="prueba")
historia = [{"role": "user", "content": "agenda algo"},
            {"role": "assistant", "content": None, "_prov": "local",
             "tool_calls": [{"id": "x1", "type": "function",
                             "function": {"name": "agenda", "arguments": {"dias": 1}}}]},
            {"role": "tool", "tool_call_id": "x1", "content": "[]"}]
c.chat(historia)
tc = a.recibidos[-1]["messages"][1]["tool_calls"][0]
caso("tool_call de otro modelo hacia Gemini -> lleva la firma comodin y argumentos en texto",
     tc.get("extra_content", {}).get("google", {}).get("thought_signature") == "skip_thought_signature_validator"
     and isinstance(tc["function"]["arguments"], str), tc)
caso("  y el campo interno _prov no viaja", "_prov" not in a.recibidos[-1]["messages"][1])


print("\nJSON con formulas")
leer = lambda s: json_de_respuesta({"choices": [{"message": {"content": s}}]})["a"]
caso("una barra donde van dos no tumba la lectura", leer(r'{"a":"\alpha al 50\%"}') == r"\alpha al 50\%")
caso("\\frac, \\beta y \\times no se vuelven caracteres raros",
     leer(r'{"a":"\frac{1}{2} \times \beta"}') == r"\frac{1}{2} \times \beta", repr(leer(r'{"a":"\frac{1}{2} \times \beta"}')))
bien = "uno\nnunca\tese\nu = 01 \\frac{a}{b} \"sí\" \\n"
caso("lo que venia bien escrito no cambia", all(leer(json.dumps({"a": bien}, ensure_ascii=x)) == bien for x in (True, False)))

print(f"\n{'Todo bien.' if not fallos else str(fallos) + ' casos fallaron.'}\n")
sys.exit(1 if fallos else 0)
