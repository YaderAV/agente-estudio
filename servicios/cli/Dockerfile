FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

# servicios/comun: llm.py (lo comparten el agente y la cli) y
# transcripcion.py (lo comparten la cli y la API).
COPY --from=comun llm.py transcripcion.py ./
COPY agente_cli.py grafo.py ./

RUN useradd --no-create-home --uid 10001 app
USER app

ENTRYPOINT ["python", "agente_cli.py"]
CMD ["--help"]
