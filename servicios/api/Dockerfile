FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

# transcripcion.py y grafo.py viven en servicios/comun y los comparten la API y la cli; niveles.py, por ahora solo la API.
# "comun" es un contexto adicional declarado en docker-compose.yml.
COPY --from=comun transcripcion.py grafo.py niveles.py prueba_niveles.py prueba_dictado.py ./
COPY main.py bd.py panel.py carga.py rutas_grafo.py rutas_guiada.py rutas_laboratorios.py rutas_niveles.py rutas_transcripcion.py rutas_practica.py rutas_programa.py rutas_seguimiento.py ./

RUN useradd --no-create-home --uid 10001 app \
 && mkdir -p /subidos && chown app /subidos
# /subidos: archivos que se suben desde el panel (volumen agente_subidos).
# Al crear el volumen, Docker copia este dueno: la app puede escribir ahi.
USER app

EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
