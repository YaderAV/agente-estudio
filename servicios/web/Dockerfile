FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY main.py ./
COPY static ./static

RUN useradd --no-create-home --uid 10001 app
USER app

EXPOSE 8010
# Sin --proxy-headers a proposito: la direccion real y el https que
# manda el tunel los lee main.py, y solo se los cree a la red interna.
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8010", "--no-server-header"]
