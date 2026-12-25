"""
Servicio "transcriptor": transcribe en la GPU las grabaciones que se
piden desde el panel.

Es la version en Docker de transcribir.py, con el mismo modelo y los
mismos ajustes (faster-whisper, large-v3-turbo, filtro VAD), asi que
una clase queda igual la transcribas por donde la transcribas.

No tiene puertos ni credenciales de la base: igual que el agente, solo
habla con la API.

  1. Pregunta a la API cada pocos segundos si hay trabajos en la cola
     (tabla trabajos_transcripcion, db/init/14_transcripcion.sql).
  2. Baja la grabacion desde la API, carga el modelo si no lo tiene y
     transcribe. Mientras tanto avisa el avance cada pocos segundos;
     ese latido es tambien la prueba de que sigue vivo.
  3. Le entrega el texto a la API, que lo trocea, lo vectoriza y lo
     guarda como la transcripcion de la clase.

Tambien pasa a texto lo que se dicta en "Explicamelo": son segundos de
audio que alguien espera, asi que van antes que las clases y no tocan
el disco.

El modelo ocupa ~1,6 GB de VRAM y se suelta tras WHISPER_SOLTAR_MIN
minutos sin trabajo, para dejarle la GPU al modelo de lenguaje local.
"""

import gc
import io
import os
import re
import shutil
import tempfile
import threading
import time
import traceback
from pathlib import Path

import httpx

API = os.environ.get("API_URL", "http://api:8000").rstrip("/")
MODELO = os.environ.get("WHISPER_MODELO", "large-v3-turbo")
DISPOSITIVO = (os.environ.get("WHISPER_DISPOSITIVO", "auto") or "auto").lower()  # auto, cuda, cpu
IDIOMA = os.environ.get("WHISPER_IDIOMA", "es") or None                         # vacio = detectar
SOLTAR_MIN = float(os.environ.get("WHISPER_SOLTAR_MIN", "10") or 10)
SONDEO_SEG = 3          # cada cuanto se pregunta por trabajos nuevos
LATIDO_SEG = 5          # cada cuanto se informa el avance de un trabajo
VIVO = Path("/tmp/vivo")  # el healthcheck mira que se haya tocado hace poco
NOMBRE_MODELO = f"whisper-{MODELO}"

# Cortar los silencios largos (cuando el profesor escribe en el tablero)
# baja el tiempo de proceso 30-50 %. Son los ajustes de transcribir.py.
AJUSTES = dict(language=IDIOMA, vad_filter=True, vad_parameters=dict(min_silence_duration_ms=800), beam_size=5,
               condition_on_previous_text=False)   # evita bucles de repeticion

cliente = httpx.Client(base_url=API, timeout=httpx.Timeout(60, connect=5))


def log(texto: str) -> None:
    print(time.strftime("%H:%M:%S "), texto, flush=True)


def vivo() -> None:
    VIVO.touch()


class Cancelado(Exception):
    """Lo cancelaron desde el panel, o borraron la clase o la grabacion."""


# =============================================================
# El modelo: se carga al primer trabajo y se suelta si no hay mas
# =============================================================

class Modelo:
    def __init__(self):
        self.whisper = None
        self.dispositivo = None
        self.ultimo_uso = time.time()

    def opciones(self) -> list[tuple[str, str]]:
        """(dispositivo, tipo de calculo) a probar, en orden."""
        if DISPOSITIVO == "cpu":
            return [("cpu", "int8")]
        if DISPOSITIVO == "cuda":
            return [("cuda", "int8_float16")]
        import ctranslate2
        gpu = ctranslate2.get_cuda_device_count() > 0
        return ([("cuda", "int8_float16")] if gpu else []) + [("cpu", "int8")]

    def cargar(self):
        """
        int8_float16 en GPU: ~1,6 GB de VRAM. Si la GPU no esta o no
        alcanza, cae a CPU (8 a 15 veces mas lento, pero funciona).
        """
        if self.whisper is not None:
            return self.whisper
        from faster_whisper import WhisperModel
        error = None
        for dispositivo, calculo in self.opciones():
            try:
                log(f"Cargando {MODELO} en {dispositivo} ({calculo})...")
                self.whisper = WhisperModel(MODELO, device=dispositivo, compute_type=calculo)
                self.dispositivo = dispositivo
                log(f"Modelo listo en {dispositivo}.")
                return self.whisper
            except Exception as e:
                error = e
                log(f"No pude cargarlo en {dispositivo}: {e}")
        raise RuntimeError(f"No pude cargar el modelo {MODELO}: {error}")

    def soltar(self) -> None:
        if self.whisper is None:
            return
        self.whisper = None
        gc.collect()
        log(f"Modelo soltado tras {SOLTAR_MIN:g} min sin trabajo (VRAM libre).")


modelo = Modelo()


# =============================================================
# Un trabajo
# =============================================================

class Trabajo:
    def __init__(self, datos: dict):
        self.datos = datos
        self.id = datos["id"]
        self.progreso = 0.0
        self.fase = "Empezando"
        self.duracion = None
        self.cancelado = threading.Event()
        self.fin = threading.Event()

    def informar(self, **cambios) -> None:
        """Manda el estado actual. Si la API dice que ya no sigue, marca la cancelacion."""
        for k, v in cambios.items():
            setattr(self, k, v)
        vivo()
        try:
            r = cliente.post(f"/transcriptor/{self.id}/avance", json={
                "progreso": round(self.progreso, 4), "fase": self.fase,
                "duracion_seg": self.duracion, "dispositivo": modelo.dispositivo})
            if r.status_code == 200 and r.json().get("seguir") is False:
                self.cancelado.set()
        except (httpx.HTTPError, ValueError):
            pass          # la API se esta reiniciando: el proximo latido lo dira

    def latir(self) -> None:
        while not self.fin.wait(LATIDO_SEG):
            self.informar()

    def revisar(self) -> None:
        if self.cancelado.is_set():
            raise Cancelado()


def nombre_local(datos: dict) -> str:
    ext = re.sub(r"[^A-Za-z0-9]", "", datos.get("extension") or "")[:5]
    return f"grabacion.{ext or 'audio'}"


def descargar(t: Trabajo, carpeta: Path) -> Path:
    """La grabacion, desde la API (que comprueba la ruta). No se monta ningun volumen."""
    destino = carpeta / nombre_local(t.datos)
    with cliente.stream("GET", f"/materiales/{t.datos['material_id']}/archivo",
                        timeout=httpx.Timeout(600, connect=5)) as r:
        if r.status_code != 200:
            r.read()
            try:
                detalle = r.json().get("detail") or r.json().get("error")
            except ValueError:
                detalle = None
            raise RuntimeError(detalle or f"No pude bajar la grabacion (error {r.status_code}).")
        total = int(r.headers.get("content-length") or t.datos.get("tamano") or 0)
        bajado = 0
        with destino.open("wb") as f:
            for trozo in r.iter_bytes(1 << 20):
                f.write(trozo)
                bajado += len(trozo)
                if total:
                    t.fase = f"Preparando la grabacion ({bajado * 100 // total} %)"
                t.revisar()
    return destino


def transcribir(t: Trabajo, ruta: Path) -> tuple[str, int]:
    """Salida: [inicio_s -> fin_s]  texto, una por linea."""
    whisper = modelo.cargar()
    t.informar(fase="Escuchando la grabacion (quitando silencios)")
    segmentos, info = whisper.transcribe(str(ruta), **AJUSTES)
    total = info.duration or 0
    t.duracion = int(total) or None
    minutos = max(1, round(total / 60))
    t.informar(fase=f"Transcribiendo: minuto 0 de {minutos}")
    lineas = []
    for s in segmentos:
        t.revisar()
        texto = s.text.strip()
        if texto:
            lineas.append(f"[{s.start:.2f}s -> {s.end:.2f}s]  {texto}")
        if total:
            t.progreso = min(s.end / total, 0.99)
        t.fase = f"Transcribiendo: minuto {min(int(s.end // 60), minutos)} de {minutos}"
    return "\n".join(lineas), int(total)


def entregar(t: Trabajo, texto: str, duracion: int) -> None:
    """
    El texto a la API. Si el servicio de embeddings no responde (503) o
    la API se esta reiniciando, se reintenta varios minutos: una clase de
    hora y media ya transcrita no se tira por eso.
    """
    t.informar(fase="Guardando el texto e indexandolo para la busqueda", progreso=0.99)
    for intento in range(1, 11):
        t.revisar()
        try:
            r = cliente.post(f"/transcriptor/{t.id}/terminar",
                             json={"texto": texto, "duracion_seg": duracion, "modelo": NOMBRE_MODELO},
                             timeout=httpx.Timeout(900, connect=5))
            if r.status_code == 200:
                d = r.json()
                log(d.get("mensaje") if d.get("ok") else f"La API no lo guardo: {d.get('error')}")
                return
            if r.status_code not in (502, 503, 504):
                raise RuntimeError(f"La API rechazo el texto (error {r.status_code}): {r.text[:300]}")
            motivo = r.json().get("detail", r.text[:200])
        except httpx.HTTPError as e:
            motivo = str(e) or type(e).__name__
        log(f"No pude entregar el texto (intento {intento}/10): {motivo}")
        t.informar(fase="Esperando al servicio de embeddings para indexar el texto")
        time.sleep(30)
    raise RuntimeError("La API no recibio el texto despues de 10 intentos. "
                       "Revisa: docker compose ps embeddings api")


def explicar(e: Exception) -> str:
    """El error como se muestra en el panel."""
    texto = str(e) or type(e).__name__
    bajo = texto.lower()
    if "out of memory" in bajo:
        return ("La GPU se quedó sin memoria (quizá el modelo local de Ollama está cargado). "
                "Vuelve a intentarlo en unos minutos, o usa WHISPER_DISPOSITIVO=cpu en .env.")
    if "invalid data" in bajo or "could not open" in bajo or "no audio" in bajo:
        return f"No pude leer el audio de la grabación: {texto}"
    return texto


def procesar(datos: dict) -> None:
    t = Trabajo(datos)
    log(f"Trabajo {t.id[:8]}: {datos['titulo']} ({datos['codigo']}, {datos['fecha']}), "
        f"intento {datos.get('intento', 1)}")
    latido = threading.Thread(target=t.latir, daemon=True)
    latido.start()
    carpeta = Path(tempfile.mkdtemp(prefix="trabajo-"))
    inicio = time.time()
    try:
        t.informar(fase="Preparando la grabacion")
        ruta = descargar(t, carpeta)
        t.revisar()
        if modelo.whisper is None:
            t.informar(fase="Cargando el modelo de voz (la primera vez se descarga, ~1,6 GB)")
        texto, duracion = transcribir(t, ruta)
        t.revisar()
        log(f"  {len(texto.split())} palabras de {duracion / 60:.0f} min de audio "
            f"en {(time.time() - inicio) / 60:.1f} min ({modelo.dispositivo})")
        entregar(t, texto, duracion)
    except Cancelado:
        log("  Cancelado desde el panel (o borraron la clase).")
    except Exception as e:
        traceback.print_exc()
        try:
            cliente.post(f"/transcriptor/{t.id}/fallo", json={"error": explicar(e)})
        except httpx.HTTPError:
            pass
    finally:
        t.fin.set()
        shutil.rmtree(carpeta, ignore_errors=True)
        modelo.ultimo_uso = time.time()


# =============================================================
# Un dictado
# =============================================================

def dictar(d: dict) -> None:
    """Tu voz a texto. Las pistas son nombres de temas, para que escriba bien los terminos."""
    inicio = time.time()
    try:
        r = cliente.get(f"/transcriptor/dictados/{d['id']}/audio")
        if r.status_code != 200:
            raise RuntimeError("El dictado se perdió antes de convertirlo. Vuelve a intentarlo.")
        segmentos, info = modelo.cargar().transcribe(io.BytesIO(r.content), hotwords=d.get("pistas"), **AJUSTES)
        cuerpo = {"texto": " ".join(s.text.strip() for s in segmentos)}
        log(f"Dictado: {len(cuerpo['texto'].split())} palabras de {info.duration:.0f} s de audio en {time.time() - inicio:.1f} s")
    except Exception as e:
        traceback.print_exc()
        cuerpo = {"error": explicar(e)[:1000]}
    modelo.ultimo_uso = time.time()
    try:
        cliente.post(f"/transcriptor/dictados/{d['id']}/listo", json=cuerpo)
    except httpx.HTTPError as e:
        log(f"No pude entregar el dictado: {e}")


# =============================================================
# Bucle principal
# =============================================================

def main() -> None:
    log(f"Transcriptor listo: {MODELO}, dispositivo {DISPOSITIVO}, idioma {IDIOMA or 'auto'}. "
        f"Preguntando a {API} por trabajos.")
    vivo()
    ultimo_error = None
    while True:
        try:
            r = cliente.post("/transcriptor/tomar",
                             json={"modelo": NOMBRE_MODELO, "dispositivo": modelo.dispositivo,
                                   "dicta": True, "cargado": modelo.whisper is not None})
            datos = r.json() if r.status_code == 200 else None
            if r.status_code != 200 or (datos is not None and not {"id", "dictado", "pronto"} & set(datos)):
                raise RuntimeError(f"la API respondio {r.status_code}: {r.text[:300]}")
            if datos and "pronto" in datos:         # estan hablando: que lo encuentre cargado
                modelo.cargar()
                modelo.ultimo_uso = time.time()
            ultimo_error = None
        except (httpx.HTTPError, ValueError, RuntimeError) as e:
            if str(e) != ultimo_error:   # el mismo error no se repite en el log cada 5 s
                log(f"No pude preguntar por trabajos: {e}")
                ultimo_error = str(e)
            vivo()
            time.sleep(5)
            continue
        vivo()
        if datos:
            if "dictado" in datos:
                dictar(datos["dictado"])
            elif "id" in datos:
                procesar(datos)
            continue
        if modelo.whisper is not None and time.time() - modelo.ultimo_uso > SOLTAR_MIN * 60:
            modelo.soltar()
        time.sleep(SONDEO_SEG)


if __name__ == "__main__":
    main()
