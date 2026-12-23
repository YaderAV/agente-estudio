FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    HF_HOME=/modelos

WORKDIR /app
# Lo pesado primero, en su propia capa: cambiar las otras dependencias
# no vuelve a bajar las librerias de CUDA.
COPY requirements-cuda.txt .
RUN pip install -r requirements-cuda.txt
COPY requirements.txt .
RUN pip install -r requirements.txt

# Donde quedaron cuBLAS y cuDNN (paquetes nvidia-* de pip). Sin esto
# CTranslate2 no los encuentra y la transcripcion en GPU se cae.
ENV LD_LIBRARY_PATH=/usr/local/lib/python3.12/site-packages/nvidia/cublas/lib:/usr/local/lib/python3.12/site-packages/nvidia/cudnn/lib

COPY main.py .

CMD ["python", "main.py"]
