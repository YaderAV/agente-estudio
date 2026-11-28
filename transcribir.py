#!/usr/bin/env python3
"""
Transcribe las grabaciones de clase con faster-whisper en tu GPU.

Corre en tu PC (no en Docker): la GPU se aprovecha directo y es un
trabajo por lotes. Deja cada .txt al lado de su audio, con el mismo
nombre, y despues el servicio "cli" lo ingiere:

    python transcribir.py "C:\\Users\\TU_USUARIO\\Desktop\\Mi semestre"
    docker compose run --rm cli ingestar

Nombra los audios como CODIGO_YYYY-MM-DD[_ParteN][_descripcion].ext:
    IST7111_2026-11-03.m4a
    IST7111_2026-09-17_parte2_backup-restauracion.mp4

Requisitos: pip install faster-whisper
"""

import argparse
import re
import sys
from pathlib import Path

AUDIO_EXT = {".m4a", ".mp3", ".wav", ".ogg", ".opus", ".mp4", ".mkv", ".webm"}
PATRON = re.compile(r"^[A-Za-z]{3}\d{4}_\d{4}-\d{2}-\d{2}")


def cargar_modelo(nombre: str):
    """
    large-v3-turbo en int8_float16 pesa ~1.6 GB en VRAM. Si la GPU no
    esta disponible cae a CPU, que es 8-15 veces mas lento pero funciona.
    """
    from faster_whisper import WhisperModel
    try:
        print(f"Cargando {nombre} en GPU...")
        return WhisperModel(nombre, device="cuda", compute_type="int8_float16")
    except Exception as e:
        print(f"GPU no disponible ({e}). Usando CPU.")
        return WhisperModel(nombre, device="cpu", compute_type="int8")


def transcribir(modelo, ruta: Path) -> tuple[str, float]:
    """
    El filtro VAD recorta los silencios largos (cuando el profesor
    escribe en el tablero) y baja el tiempo de proceso 30-50 %.
    Formato de salida: [inicio_s -> fin_s]  texto, uno por linea.
    """
    segmentos, info = modelo.transcribe(
        str(ruta),
        language="es",
        vad_filter=True,
        vad_parameters=dict(min_silence_duration_ms=800),
        beam_size=5,
        condition_on_previous_text=False,  # evita bucles de repeticion
    )
    lineas = []
    for s in segmentos:
        lineas.append(f"[{s.start:.2f}s -> {s.end:.2f}s]  {s.text.strip()}")
        if len(lineas) % 50 == 0:
            print(f"  ... minuto {int(s.start // 60)}", end="\r", flush=True)
    return "\n".join(lineas), info.duration


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("carpeta", type=Path, help="Se busca recursivamente")
    ap.add_argument("--modelo", default="large-v3-turbo")
    ap.add_argument("--forzar", action="store_true", help="Rehacer aunque exista el .txt")
    args = ap.parse_args()

    audios = sorted(p for p in args.carpeta.rglob("*")
                    if p.suffix.lower() in AUDIO_EXT and PATRON.match(p.stem))
    pendientes = [p for p in audios if args.forzar or not p.with_suffix(".txt").exists()]
    print(f"{len(audios)} grabaciones, {len(pendientes)} sin transcribir")
    if not pendientes:
        return

    modelo = cargar_modelo(args.modelo)
    for i, ruta in enumerate(pendientes, 1):
        print(f"[{i}/{len(pendientes)}] {ruta.name}")
        try:
            texto, duracion = transcribir(modelo, ruta)
            ruta.with_suffix(".txt").write_text(texto, encoding="utf-8")
            print(f"  {len(texto.split())} palabras, {duracion / 60:.0f} min de audio")
        except Exception as e:
            print(f"  ERROR: {e}", file=sys.stderr)

    print("\nListo. Ahora: docker compose run --rm cli ingestar")


if __name__ == "__main__":
    main()
