FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

# llm.py vive en servicios/comun y lo comparten el agente y la cli.
# "comun" es un contexto adicional declarado en docker-compose.yml.
COPY --from=comun llm.py prueba_llm.py ./
COPY main.py herramientas.py estudio.py practica.py guiada.py laboratorios.py prueba_laboratorios.py evaluar.py comparar.py chat.html ./

# No correr como root dentro del contenedor.
RUN useradd --no-create-home --uid 10001 app
USER app

EXPOSE 8002
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8002"]
