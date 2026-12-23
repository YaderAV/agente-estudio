"""
Transcripcion desde el panel: la cola de trabajos para Whisper.

El panel pide transcribir la grabacion de una clase; eso deja un
trabajo en la base (db/init/14_transcripcion.sql). El servicio
"transcriptor" (faster-whisper en la GPU) pregunta aqui por trabajos,
avisa su avance y al final entrega el texto. Esta API lo trocea y lo
vectoriza igual que la carga manual (carga.preparar_texto) y lo guarda
como la transcripcion de la clase en una sola transaccion.

Dos grupos de rutas:
  /clases/{id}/transcribir, /transcripciones/...   las usa el panel
  /transcriptor/...                                 solo el transcriptor;
      el servicio web NO las reenvia (API_PROHIBIDO en servicios/web),
      asi que nadie puede entregar un texto falso desde el navegador.
"""

import time
from typing import Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel, Field

from bd import filas, fn_escalar, pool, una
from carga import insertar_texto, mensaje_indexado, preparar_texto

router = APIRouter()

# Lo ultimo que se supo del transcriptor. Vive en memoria: la API corre
# en un solo proceso y basta con saber si pregunto hace poco.
_transcriptor = {"visto": 0.0, "modelo": None, "dispositivo": None}
VIVO_SEG = 45


def _estado_transcriptor() -> dict:
    hace = time.time() - _transcriptor["visto"]
    return {"activo": hace < VIVO_SEG, "modelo": _transcriptor["modelo"],
            "dispositivo": _transcriptor["dispositivo"],
            "visto_hace_seg": None if not _transcriptor["visto"] else int(hace)}


def _visto(modelo: Optional[str] = None, dispositivo: Optional[str] = None) -> None:
    _transcriptor["visto"] = time.time()
    if modelo:
        _transcriptor["modelo"] = modelo
    if dispositivo:
        _transcriptor["dispositivo"] = dispositivo


# =============================================================
# Lo que usa el panel
# =============================================================

class PedirTranscripcion(BaseModel):
    material_id: Optional[UUID] = Field(None, description="vacio = la grabacion de la clase")


@router.post("/clases/{clase_id}/transcribir", tags=["transcripcion"])
def pedir_transcripcion(clase_id: UUID, p: PedirTranscripcion = PedirTranscripcion()):
    """
    Pone en cola la grabacion de la clase para que Whisper la transcriba.
    Al terminar, el texto reemplaza la transcripcion que tuviera la clase.
    """
    r = fn_escalar("encolar_transcripcion", {"clase_id": "uuid", "material_id": "uuid"},
                   clase_id=clase_id, material_id=p.material_id)
    r["transcriptor"] = _estado_transcriptor()
    return r


@router.get("/clases/{clase_id}/transcribir", tags=["transcripcion"])
def transcripcion_de_clase(clase_id: UUID):
    """El ultimo trabajo de transcripcion de la clase (o null) y si el transcriptor esta encendido."""
    return {"trabajo": una("""select * from v_trabajos_transcripcion where clase_id = %s
                              order by creado_en desc limit 1""", (clase_id,)),
            "transcriptor": _estado_transcriptor()}


@router.get("/transcripciones/trabajos", tags=["transcripcion"])
def trabajos(limite: int = Query(20, ge=1, le=200)):
    """Los trabajos vivos primero (en orden de cola) y despues los terminados mas recientes."""
    return {"trabajos": filas("""
                select * from v_trabajos_transcripcion
                order by puesto nulls last, coalesce(terminado_en, creado_en) desc
                limit %s""", (limite,)),
            "transcriptor": _estado_transcriptor()}


@router.post("/transcripciones/trabajos/{trabajo_id}/cancelar", tags=["transcripcion"])
def cancelar(trabajo_id: UUID):
    return fn_escalar("cancelar_transcripcion", {"id": "uuid"}, id=trabajo_id)


# =============================================================
# Lo que usa el transcriptor (no se reenvia desde el panel)
# =============================================================

class Tomar(BaseModel):
    modelo: Optional[str] = Field(None, max_length=80)
    dispositivo: Optional[str] = Field(None, max_length=20)


@router.post("/transcriptor/tomar", tags=["transcriptor"])
def tomar(t: Tomar = Tomar()):
    """El siguiente trabajo de la cola, o null si no hay ninguno."""
    _visto(t.modelo, t.dispositivo)
    return fn_escalar("tomar_transcripcion", {"modelo": "text"}, modelo=t.modelo)


class Avance(BaseModel):
    progreso: Optional[float] = Field(None, ge=0, le=1)
    fase: Optional[str] = Field(None, max_length=200)
    duracion_seg: Optional[int] = Field(None, ge=0)
    dispositivo: Optional[str] = Field(None, max_length=20)


@router.post("/transcriptor/{trabajo_id}/avance", tags=["transcriptor"])
def avance(trabajo_id: UUID, a: Avance):
    """Latido y avance. seguir=false: lo cancelaron o borraron la clase; hay que soltarlo."""
    _visto(dispositivo=a.dispositivo)
    seguir = fn_escalar("avance_transcripcion",
                        {"id": "uuid", "progreso": "real", "fase": "text", "duracion_seg": "int"},
                        id=trabajo_id, progreso=a.progreso, fase=a.fase, duracion_seg=a.duracion_seg)
    return {"seguir": bool(seguir)}


class Resultado(BaseModel):
    texto: str = Field(..., max_length=3_000_000,
                       description="lineas [inicio_s -> fin_s]  texto, como transcribir.py")
    duracion_seg: Optional[int] = Field(None, ge=0)
    modelo: Optional[str] = Field(None, max_length=80)


@router.post("/transcriptor/{trabajo_id}/terminar", tags=["transcriptor"])
def terminar(trabajo_id: UUID, r: Resultado):
    """
    Guarda el texto como la transcripcion de la clase. Trocear y
    vectorizar va ANTES de la transaccion (tarda); despues, cerrar el
    trabajo y reemplazar el texto de la clase pasan juntos o no pasa
    ninguno. Si el servicio de embeddings no responde, contesta 503 sin
    marcar el trabajo como fallido: el transcriptor reintenta y el texto
    no se pierde.
    """
    _visto()
    t = una("""select t.estado, t.sesion_clase_id, sc.fecha, m.nombre as materia, mt.titulo
               from trabajos_transcripcion t
               join sesiones_clase sc on sc.id = t.sesion_clase_id
               join materias m        on m.id = sc.materia_id
               join materiales mt     on mt.id = t.material_id
               where t.id = %s""", (trabajo_id,))
    if not t or t["estado"] != "procesando":
        return {"ok": False, "error": "Ese trabajo ya no sigue: lo cancelaron o borraron la clase."}

    texto = r.texto.strip()
    if not texto:
        fn_escalar("fallo_transcripcion", {"id": "uuid", "error": "text"}, id=trabajo_id,
                   error="Whisper no encontro voz en la grabacion.")
        return {"ok": False, "error": "La grabacion no tiene voz que transcribir."}

    try:
        prep = preparar_texto(texto, t["materia"], t["fecha"])
    except HTTPException as e:
        if e.status_code == 503:
            raise
        fn_escalar("fallo_transcripcion", {"id": "uuid", "error": "text"},
                   id=trabajo_id, error=str(e.detail))
        return {"ok": False, "error": e.detail}

    with pool.connection() as c, c.transaction():
        # Primero se cierra el trabajo: deja la fila bloqueada hasta el
        # commit, asi una cancelacion que llegue ahora espera y ve "lista".
        sigue = c.execute("select completar_transcripcion(%s, %s) as ok",
                          (trabajo_id, r.duracion_seg)).fetchone()["ok"]
        if not sigue:
            return {"ok": False, "error": "Ese trabajo ya no sigue: lo cancelaron mientras terminaba."}
        insertar_texto(c, t["sesion_clase_id"], f"whisper: {t['titulo']}", prep, r.modelo)

    return {"ok": True, "mensaje": "Clase transcrita. " + mensaje_indexado(prep),
            "palabras": len(prep["crudo"].split()), "fragmentos": len(prep["chunks"])}


class Fallo(BaseModel):
    error: str = Field(..., max_length=4000)


@router.post("/transcriptor/{trabajo_id}/fallo", tags=["transcriptor"])
def fallo(trabajo_id: UUID, f: Fallo):
    _visto()
    return {"ok": bool(fn_escalar("fallo_transcripcion", {"id": "uuid", "error": "text"},
                                  id=trabajo_id, error=f.error))}
