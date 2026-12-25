"""
Prueba del dictado de "Explicamelo", del audio que manda el panel al
texto que recibe, con un transcriptor de mentira. No usa la base ni la
GPU, y no toca la cola de verdad:

    docker compose run --rm --entrypoint python api prueba_dictado.py
"""

import threading
import time
from uuid import uuid4

from fastapi import FastAPI
from fastapi.testclient import TestClient

import rutas_transcripcion as rt

AUDIO = bytes(range(256)) * 8          # bytes que no son texto, como los de una grabacion
CLASE = {"id": str(uuid4()), "titulo": "Una clase"}
cola = []                              # las clases que esperan, en vez de las de la base
rt.fn_escalar = lambda fn, *_, **__: cola.pop(0) if fn == "tomar_transcripcion" and cola else None
rt.una = lambda *_: {"t": "LEFT JOIN y RIGHT JOIN, GROUP BY."}

app = FastAPI()
app.include_router(rt.router)


def main():
    with TestClient(app) as c:
        preparar = lambda: c.post("/dictados/preparar").json()
        tomar = lambda **k: c.post("/transcriptor/tomar", json={"modelo": "whisper", **k}).json()
        dictar = lambda audio=AUDIO, **k: c.post("/dictados", content=audio, params=k, headers={"Content-Type": "audio/webm"})
        entregar = lambda n, **k: c.post(f"/transcriptor/dictados/{n}/listo", json=k).json()
        leer = lambda n: c.get(f"/dictados/{n}")

        # Quien escucha: nadie, uno sin actualizar, o uno que sabe de dictados
        assert preparar() == {"activo": False, "dicta": False}
        assert tomar() is None and preparar() == {"activo": True, "dicta": False}
        viejo = dictar().json()["id"]
        assert tomar() is None, "un transcriptor sin actualizar no recibe dictados"
        assert tomar(dicta=True)["dictado"]["id"] == viejo and preparar()["dicta"]
        entregar(viejo, texto="x"), leer(viejo)

        # Mientras hablas se carga el modelo; con el cargado, la respuesta aguarda tu audio
        t = time.time()
        assert tomar(dicta=True) == {"pronto": True} and time.time() - t < 1
        llega = {}
        espera = threading.Thread(target=lambda: llega.update(tomar(dicta=True, cargado=True), en=time.time()))
        espera.start()
        time.sleep(0.5)
        cola.append(CLASE)                                  # una clase en cola no se le adelanta
        t = time.time()
        n = dictar(pregunta=str(uuid4())).json()["id"]
        espera.join(6)
        assert llega["dictado"] == {"id": n, "pistas": "LEFT JOIN y RIGHT JOIN, GROUP BY."}
        assert llega["en"] - t < 1, "el transcriptor se entera apenas llega el audio"
        assert c.get(f"/transcriptor/dictados/{n}/audio").content == AUDIO

        # El panel espera el texto; al recibirlo no queda nada en memoria
        lee = threading.Thread(target=lambda: llega.update(leer(n).json()))
        lee.start()
        time.sleep(0.3)
        assert "estado" not in llega
        assert entregar(n, texto="  Conserva la izquierda. ") == {"ok": True}
        lee.join(3)
        assert (llega["estado"], llega["texto"]) == ("listo", "Conserva la izquierda.")
        assert leer(n).status_code == 404 and not rt._dictados
        assert tomar(dicta=True) == CLASE, "despues del dictado sigue la clase"

        # Lo que sale mal se explica
        for resultado, dice in (({"texto": " "}, "No oí"), ({"error": "La GPU se quedó sin memoria"}, "sin memoria")):
            n = dictar().json()["id"]
            assert tomar(dicta=True)["dictado"]["id"] == n
            entregar(n, **resultado)
            r = leer(n).json()
            assert r["estado"] == "error" and dice in r["error"] and r["texto"] is None, r
        assert not dictar(b"corto").json()["ok"]
        rt.MAX_DICTADO = 1000
        assert dictar().status_code == 413
        rt.MAX_DICTADO = 10_000

        # Convertido pero sin reclamar: suelta el audio enseguida y a los minutos se olvida
        n = dictar().json()["id"]
        tomar(dicta=True), entregar(n, texto="hola")
        assert rt._dictados[n]["audio"] is None and c.get(f"/transcriptor/dictados/{n}/audio").status_code == 404
        rt._dictados[n]["en"] -= rt.OLVIDAR_SEG + 1
        tomar(dicta=True)
        assert not rt._dictados and not entregar(n, texto="tarde")["ok"]
    print("El dictado va y vuelve completo, y no deja nada guardado.")


if __name__ == "__main__":
    main()
