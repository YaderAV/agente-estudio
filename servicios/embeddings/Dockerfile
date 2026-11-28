FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    HF_HOME=/modelos \
    PIP_NO_CACHE_DIR=1

WORKDIR /app

# Torch solo-CPU: la imagen pesa ~1 GB en vez de ~5 GB con CUDA.
# multilingual-e5-small es chico y en CPU embebe cientos de chunks
# por minuto, suficiente para un semestre.
RUN pip install torch==2.5.1 --index-url https://download.pytorch.org/whl/cpu
COPY requirements.txt .
RUN pip install -r requirements.txt

COPY main.py .

EXPOSE 8001
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8001"]
