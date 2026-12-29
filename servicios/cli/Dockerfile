FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app
# OCR para diapositivas exportadas como imagen y parciales escaneados.
RUN apt-get update \
 && apt-get install -y --no-install-recommends tesseract-ocr tesseract-ocr-spa \
 && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install -r requirements.txt

# servicios/comun: llm.py (lo comparten el agente y la cli),
# transcripcion.py (lo comparten la cli y la API), documentos.py (con codigo.py
# y circuitos.py) y brightspace.py.
COPY --from=comun llm.py transcripcion.py grafo.py documentos.py codigo.py circuitos.py brightspace.py prueba_brightspace.py prueba_documentos.py ./
COPY agente_cli.py ./

RUN useradd --no-create-home --uid 10001 app
USER app

ENTRYPOINT ["python", "agente_cli.py"]
CMD ["--help"]
