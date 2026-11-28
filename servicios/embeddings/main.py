"""
Microservicio de embeddings.

Un solo modelo para indexar (cli) y para buscar (api). Si cada lado
usara un modelo distinto, los vectores no serian comparables y la
busqueda fallaria en silencio, sin ningun error. Centralizarlo aqui
elimina ese riesgo por diseno.
"""

import os
from contextlib import asynccontextmanager
from typing import Literal

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

MODELO = os.environ.get("MODELO_EMB", "intfloat/multilingual-e5-small")
_modelo = None


@asynccontextmanager
async def lifespan(app: FastAPI):
    global _modelo
    from sentence_transformers import SentenceTransformer

    print(f"Cargando {MODELO} (la primera vez se descarga, ~470 MB)...", flush=True)
    _modelo = SentenceTransformer(MODELO, device="cpu")
    print("Modelo listo.", flush=True)
    yield


app = FastAPI(title="Embeddings", version="1.0", lifespan=lifespan)


class Pedido(BaseModel):
    textos: list[str] = Field(..., min_length=1, max_length=256)
    # Los modelos E5 exigen prefijo: 'query:' al buscar, 'passage:' al
    # indexar. Omitirlo no da error, solo degrada la recuperacion.
    tipo: Literal["query", "passage"] = "passage"


@app.get("/salud")
def salud():
    return {"ok": _modelo is not None, "modelo": MODELO}


@app.post("/embed")
def embed(p: Pedido):
    if _modelo is None:
        raise HTTPException(503, "El modelo todavia esta cargando")
    entradas = [f"{p.tipo}: {t}" for t in p.textos]
    vec = _modelo.encode(entradas, normalize_embeddings=True,
                         batch_size=16, show_progress_bar=False)
    return {
        "modelo": MODELO,
        "dimension": int(vec.shape[1]),
        "vectores": [v.tolist() for v in vec],
    }
