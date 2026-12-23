# Semilla: 6to semestre anonimizado

Datos reales para llenar una base **vacía** y probar el agente sin tener la
carpeta del semestre: cinco clases transcritas de 6to semestre (2026-30) y la
configuración del semestre, sin datos personales.

| | |
|---|---|
| `semestre.yaml` | semestre, 7 materias, horario, proyecto final y preferencias |
| `6to semestre/<materia>/<corte>/Clases/*.txt` | 5 transcripciones, una por materia (IST7111, GPY1012, IST4012, IST7191, MAT4215) |

## Qué se quitó

- **Nombres de personas** (compañeros, profesores) → `[nombre]`. Se dejan las
  personas públicas que se citan en clase (Tanenbaum, Shannon, Bill Gates...).
- **Llamados a lista** completos → `[llamado a lista omitido]`.
- **Un fragmento personal** (una anécdota de salud) → `[fragmento personal omitido]`.
- En el YAML: **profesores, NRC y salones** son marcadores (`Docente de ...`,
  `9001`, `Aula 1`). Códigos, materias, días y horas son los reales.
- Subtítulos que Whisper inventa en los silencios.
- Se revisó que no hubiera correos, teléfonos, números de documento, enlaces
  privados ni claves; no apareció ninguno.

**Qué no viene:** audios, videos, documentos, notas, código y proyectos
personales. Solo se copian las transcripciones con el formato
`CODIGO_AAAA-MM-DD*.txt` que están en carpetas `Clases`.

## Cargarla

En una instalación nueva (base vacía), después del `docker compose up -d --build`
del README:

```powershell
$env:SEMESTRES_DIR = "./semilla"                                   # solo para esta terminal
docker compose run --rm cli configurar /datos/semestre.yaml       # semestre, materias, horario, proyecto
docker compose run --rm cli ingestar --sin-extraccion             # clases, chunks y embeddings
docker compose run --rm cli extraer                               # opcional: resumen y temas (necesita LLM_API_KEY)
```

En bash, la primera línea es `export SEMESTRES_DIR=./semilla`.

Sin `extraer`, el agente ya puede buscar en las clases y responder sobre el
horario y las tareas. `extraer` agrega el resumen y los temas de cada clase.

> **No la cargues sobre una base que ya tiene el 6to semestre real.** Tiene el
> mismo nombre de semestre: `configurar` reemplazaría profesores y salones por
> los marcadores, y `ingestar` saltaría las clases que ya existen.

## Regenerarla

La genera `scripts/generar_semilla.py` a partir de la carpeta real. Los
nombres concretos a tachar van en `semestres/semilla-privado.yaml`, que no se
sube a git (ver el encabezado del script):

```powershell
python scripts/generar_semilla.py --carpeta "C:\Users\TU_USUARIO\Desktop\6to semestre" `
    --yaml semestres/6to-semestre.yaml --privado semestres/semilla-privado.yaml `
    --solo IST7111_2026-10-22 IST7191_2026-09-23 MAT4215_2026-08-27 GPY1012_2026-10-02 IST4012_2026-09-02
```

Con `--solo` salen únicamente esas clases. Sin él salen todas: no las subas a un repositorio público.

La limpieza es automática y luego se revisó a mano. Antes de publicarla,
léela por encima: se tachan nombres, no temas, y el contenido de las clases
sigue siendo lo que dijeron los profesores.
