# Guía de instalación y uso

Esta guía es para montar el **agente secretario académico** en tu propio computador,
desde cero, aunque nunca hayas usado Docker. Al terminar tendrás:

- un **panel web** con tu horario, calendario, entregas, cursos y repaso,
- un **asistente** al que le hablas en español ("agrega un taller de redes para el
  viernes", "¿qué dijo el profe sobre el parcial?"),
- y la base de datos guardada en tu PC, que sobrevive a reinicios.

Todo corre en tu computador dentro de Docker. Lo único que sale a internet es la
consulta al modelo de lenguaje (Gemini, gratis), y eso también se puede evitar con
un modelo local.

Para saber cómo está hecho por dentro (esquema, triggers, decisiones de diseño),
mira el [README](README.md).

---

## Índice

1. [Qué necesitas](#1-qué-necesitas)
2. [Descargar el proyecto](#2-descargar-el-proyecto)
3. [Conseguir la clave gratis del modelo](#3-conseguir-la-clave-gratis-del-modelo)
4. [Crear tu archivo `.env`](#4-crear-tu-archivo-env)
5. [Organizar la carpeta de tu semestre](#5-organizar-la-carpeta-de-tu-semestre)
6. [Describir tu semestre en un YAML](#6-describir-tu-semestre-en-un-yaml)
7. [Levantar el sistema](#7-levantar-el-sistema)
8. [Cargar tu semestre](#8-cargar-tu-semestre)
9. [Cargar tus clases y materiales](#9-cargar-tus-clases-y-materiales)
10. [Usarlo](#10-usarlo)
11. [Extras opcionales](#11-extras-opcionales)
12. [El día a día](#12-el-día-a-día)
13. [Problemas comunes](#13-problemas-comunes)

---

## 1. Qué necesitas

| Qué | Para qué | ¿Obligatorio? |
|---|---|---|
| **Docker Desktop** ([descargar](https://www.docker.com/products/docker-desktop/)) | corre la base de datos y los servicios | sí |
| **Git** ([descargar](https://git-scm.com/downloads)) | descargar el proyecto (también sirve el botón *Download ZIP* de GitHub) | recomendado |
| Una **cuenta de Google** | clave gratis de Gemini, el "cerebro" del agente | sí, salvo que uses solo el modelo local |
| ~10 GB libres en disco | imágenes de Docker y el modelo de embeddings | sí |
| 8 GB de RAM (16 GB mejor) | todos los servicios a la vez | sí |
| GPU **NVIDIA** con 6 GB o más | modelo local de respaldo (sin cuota y sin internet) | no |
| **Python 3.10+** | solo si quieres transcribir audios de clase en tu PC | no |
| Telegram | hablar con el agente desde el celular | no |

En **Windows**, Docker Desktop usa WSL2: el instalador te lo pide la primera vez.
Después de instalarlo, ábrelo y espera a que diga *Engine running*. Para comprobarlo,
abre una terminal (PowerShell) y escribe:

```powershell
docker --version
docker compose version
```

Si las dos responden con un número de versión, listo.

> Los comandos de esta guía están escritos para **PowerShell** (Windows). En macOS o
> Linux son los mismos salvo donde se indica (`copy` → `cp`, rutas con `/`).

---

## 2. Descargar el proyecto

```powershell
git clone https://github.com/YaderAV/agente-estudio.git
cd agente-estudio
```

Todos los comandos que siguen se corren **desde esa carpeta**.

---

## 3. Conseguir la clave gratis del modelo

El agente usa **Gemini Flash-Lite** por defecto: es gratis, rápido y basta para
uso personal (unas 500 peticiones al día; cada mensaje al agente gasta 1 a 3).

1. Entra a <https://aistudio.google.com/apikey> con tu cuenta de Google.
2. Pulsa **Create API key** y copia la clave.
3. Guárdala para el paso siguiente. **No la compartas ni la subas a GitHub.**

¿Prefieres no usar Google? Cualquier API compatible con OpenAI sirve (Groq,
OpenRouter, LM Studio...), o puedes usar solo el modelo local de la sección 11.
Los detalles están comentados en `.env.example`.

---

## 4. Crear tu archivo `.env`

El `.env` guarda tus contraseñas y claves. Está en `.gitignore`: **nunca se sube a
git**. Créalo a partir de la plantilla:

```powershell
copy .env.example .env        # macOS / Linux:  cp .env.example .env
notepad .env                  # o ábrelo con tu editor
```

Cambia como mínimo estas líneas:

| Variable | Qué poner |
|---|---|
| `POSTGRES_PASSWORD` | una contraseña inventada (dueña de la base) |
| `APP_DB_PASSWORD` | otra contraseña distinta (la usan los servicios) |
| `LECTOR_DB_PASSWORD` | otra más (usuario de solo lectura, para Adminer) |
| `LLM_API_KEY` | la clave de Gemini del paso 3 |
| `PANEL_PASSWORD` | la clave para entrar al panel web, **mínimo 12 caracteres** |
| `NEO4J_PASSWORD` | solo si vas a usar el grafo; mínimo 8 caracteres |
| `SEMESTRES_DIR` | la carpeta que **contiene** la carpeta de tu semestre (paso 5) |

Consejos para las contraseñas:

- Usa letras, números, `-` y `_`. **Evita `$`, `#`, comillas y espacios**: Docker
  los interpreta de forma especial dentro del `.env`.
- Para generar una al azar en PowerShell:

  ```powershell
  -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object {[char]$_})
  ```

- Elige bien `POSTGRES_PASSWORD` desde el principio: la base la toma **solo la
  primera vez** que se crea (ver [Problemas comunes](#13-problemas-comunes)).

Todo lo demás del `.env` puede quedarse como viene.

---

## 5. Organizar la carpeta de tu semestre

El agente lee tus apuntes, diapositivas y transcripciones de clase desde una carpeta
de tu PC. La monta en **solo lectura**: nunca modifica ni borra tus archivos.

La estructura esperada:

```
C:\Users\TU_USUARIO\Desktop\          ← esto va en SEMESTRES_DIR
└── Semestre ejemplo\                  ← "carpeta" del semestre en el YAML
    ├── Bases de datos\                ← "carpeta" de una materia en el YAML
    │   ├── Clases\                    ← las transcripciones van en una carpeta "Clases"
    │   │   ├── BDD1001_2027-02-02.txt
    │   │   ├── BDD1001_2027-02-04_parte1.txt
    │   │   └── BDD1001_2027-02-04_parte2_normalizacion.txt
    │   ├── Corte 1\
    │   │   ├── Diapositivas tema 1.pdf
    │   │   └── Taller 1.docx
    │   └── Parcial 1.pdf
    ├── Redes\
    │   └── ...
    └── Otra cosa sin materia\         ← se indexa igual, como material suelto
```

En el `.env` quedaría:

```
SEMESTRES_DIR=C:/Users/TU_USUARIO/Desktop
```

(Usa `/` aunque estés en Windows.) Si dejas `SEMESTRES_DIR` vacío, se usa la carpeta
`datos/` dentro del proyecto: también vale crear ahí `datos/Semestre ejemplo/...`.

### Reglas de los nombres

**Transcripciones de clase** (lo que permite preguntar "¿qué dijo el profe...?"):

- Deben estar dentro de una carpeta llamada `Clases` (en cualquier nivel).
- Extensión `.txt`, `.srt` o `.vtt`.
- Nombre: `CODIGO_AAAA-MM-DD[_HHMM][_ParteN][_descripcion]`
  - `CODIGO` = 3 letras + 4 números, el mismo `codigo` de la materia en el YAML.
  - Las partes de una misma clase (`_parte1`, `_parte2`) se unen solas.

**Materiales**: PDF, Word, PowerPoint, Excel, código, audio y video se registran
solos. El tipo se deduce del nombre: si dice *diapositiva* → diapositivas; *parcial*,
*examen* o *quiz* → evaluación; *taller* o *lab* → taller. Una carpeta que empiece por
`Corte` (por ejemplo `Corte 1`) marca el corte académico.

**¿No tienes transcripciones?** El sistema funciona igual: horario, entregas,
calendario, planificador y chat no las necesitan. Solo no podrás buscar en lo que
se dijo en clase. Para transcribir tus grabaciones, ver la sección 11.

---

## 6. Describir tu semestre en un YAML

Tus materias, horario y proyectos se escriben en un archivo de la carpeta
`semestres/`. Parte de la plantilla, que tiene datos inventados:

```powershell
copy semestres\ejemplo-semestre.yaml semestres\mi-semestre.yaml
notepad semestres\mi-semestre.yaml
```

Lo que tienes que cambiar:

```yaml
semestre:
  nombre: "Semestre 2027-1"         # cualquier nombre, único
  carpeta: "Semestre ejemplo"       # nombre EXACTO de la carpeta del paso 5
  fecha_inicio: 2027-01-25
  fecha_fin: 2027-05-28
  activo: true

materias:
  - codigo: BDD1001                 # 3 letras + 4 números
    nrc: "1001"                     # cualquier identificador único de la sección
    nombre: Bases de Datos
    profesor: Ana Perez
    color: "#F5A46B"                # color en el panel, formato #RRGGBB
    carpeta: Bases de datos         # nombre EXACTO de la subcarpeta de la materia
    horario:
      - { dia: martes, inicio: "10:00", fin: "12:00", salon: A-101 }
```

Reglas que suelen dar problemas:

- **Las horas van entre comillas**: `"10:00"`, no `10:00`.
- Los días van **sin tilde**: `lunes`, `martes`, `miercoles`, `jueves`, `viernes`,
  `sabado`, `domingo`.
- `modalidad` puede ser `presencial` (por defecto), `virtual` o `hibrida`.
- Si dos clases se cruzan, la carga se rechaza y el error dice cuáles.
- `proyectos`, `ideas`, `eventos` y `preferencias` son opcionales.

Tus YAML personales **no se suben a git** (están en `.gitignore`); solo el ejemplo.

---

## 7. Levantar el sistema

Con Docker Desktop abierto:

```powershell
docker compose up -d --build
```

La primera vez tarda varios minutos: descarga imágenes, construye los servicios y
baja el modelo de embeddings (~500 MB). Después arranca en segundos.

Comprueba el estado:

```powershell
docker compose ps
```

Espera a que `db`, `embeddings`, `api`, `agente` y `web` digan **healthy**. Si alguno
se queda en *starting* o *unhealthy*, mira su registro:

```powershell
docker compose logs -f api        # o agente, web, db...   (Ctrl+C para salir)
```

La primera vez, la base ejecuta los scripts de `db/init/` y crea todas las tablas,
funciones, procedimientos, triggers y vistas. Tus datos quedan en un **volumen** de
Docker (`agente_pgdata`): apagar o reiniciar no los borra.

---

## 8. Cargar tu semestre

```powershell
docker compose run --rm cli configurar /config/mi-semestre.yaml
```

(`/config` es la carpeta `semestres/` vista desde dentro de Docker.)

Verás cada materia y al final tu horario. Si algo está mal (un cruce de horario, un
color inválido), **no se guarda nada a medias**: corrige el YAML y vuelve a correr el
mismo comando. Repetirlo es seguro: actualiza en vez de duplicar.

---

## 9. Cargar tus clases y materiales

```powershell
docker compose run --rm cli inspeccionar               # qué encontró, sin guardar nada
docker compose run --rm cli materiales                 # registra PDFs, diapositivas, talleres...
docker compose run --rm cli ingestar --sin-extraccion  # trocea las clases: ya se puede buscar
docker compose run --rm cli extraer                    # el modelo resume cada clase y saca temas
docker compose run --rm cli revisar                    # aprueba lo que el modelo detectó
```

- `inspeccionar` es el primer paso siempre: si dice que no encuentra la carpeta,
  revisa `SEMESTRES_DIR` en el `.env` y `carpeta` en tu YAML.
- `extraer` gasta cuota del modelo (una petición por clase, más si son largas). Se
  puede cortar con Ctrl+C y retomar: solo procesa lo que falta.
- `revisar` muestra los parciales, talleres y entregas que el modelo "oyó" en clase.
  **Nada entra a tu calendario sin tu aprobación**. También se aprueban desde el
  panel, en *Bandeja*.

Para probar la búsqueda:

```powershell
docker compose run --rm cli buscar "qué es la normalización" --materia BDD1001
docker compose run --rm cli estado
```

Cada vez que agregues clases nuevas a la carpeta, vuelve a correr `ingestar` (sin
`--sin-extraccion` hace las dos cosas de una vez).

---

## 10. Usarlo

| Qué | Dirección |
|---|---|
| **Panel** (lo principal) | <http://localhost:8010> — entra con tu `PANEL_PASSWORD` |
| Chat simple con el agente | <http://localhost:8002> |
| API con documentación interactiva | <http://localhost:8000/docs> |
| Adminer (ver la base) | <http://localhost:8080> — servidor `db`, usuario `agente_lector`, clave `LECTOR_DB_PASSWORD`, base `agente` |

Las direcciones solo funcionan **desde tu propio PC** (por seguridad, nada se abre a
la red).

### El panel

- **Hoy**: agenda del día, entregas cercanas, sesiones de estudio y racha.
- **Calendario**: semana, 3 días o mes. Clic en un hueco = evento nuevo; *Planear*
  arma un plan de estudio en tus huecos libres.
- **Cursos**: por materia, las clases (con transcripción y resumen), temas,
  materiales y evaluaciones.
- **Estudio**: palacios mentales por clase y repaso espaciado (tarjetas).
- **Bandeja**: lo detectado en clase esperando tu visto bueno.
- **Sistema**: qué modelo responde, consumo, preferencias y sesiones abiertas.

El botón **Hablar con el agente** abre el chat en cualquier pantalla.

### Hablarle al agente

Frases libres, como a una persona:

> agrega un taller de redes para el viernes, vale el 10 % ·
> mueve ese taller para el sábado ·
> ya terminé el taller, me tomó 90 minutos ·
> ármame un plan de estudio para la semana ·
> ¿qué dijo el profe de bases de datos sobre el proyecto final? ·
> no me pongas a estudiar después de las 9

Y comandos que responden al instante **sin gastar cuota** (funcionan aunque no haya
modelo disponible):

| Comando | Qué hace |
|---|---|
| `/hoy`, `/manana`, `/semana` | agenda, entregas cercanas y vencidas |
| `/pendientes [materia]` | tareas por urgencia |
| `/horario` | horario de clases |
| `/plan` | propone un plan de estudio para 7 días |
| `/propuestas` | lo detectado en clases por aprobar |
| `/estado` | qué modelo está respondiendo y cuánto se ha usado hoy |

---

## 11. Extras opcionales

### Modelo local (requiere GPU NVIDIA)

Un modelo que corre en tu tarjeta gráfica: sirve de respaldo cuando se acaba la
cuota de Gemini o no hay internet.

```powershell
docker compose --profile local up -d
```

La primera vez descarga el modelo (`qwen3.5:4b`, 3,4 GB). Elige el tamaño según tu
VRAM en el `.env` (`LLM_LOCAL_MODELO`): con 6 GB, `qwen3.5:4b`; con 12 GB,
`qwen3.5:9b` y `OLLAMA_CONTEXTO=16384`. El modelo debe caber entero en la VRAM; si no
cabe, es mucho más lento. Para comprobarlo:

```powershell
docker compose exec ollama ollama ps        # debe decir "100% GPU"
```

Sin GPU NVIDIA este perfil no arranca; usa solo la nube (`LLM_CADENA=nube`).

Para **usar solo el modelo local** (sin clave de Google), pon en el `.env`
`LLM_CADENA=local`, deja `LLM_API_KEY` vacío y levanta siempre con
`docker compose --profile local up -d`. Ten en cuenta que un modelo pequeño se
equivoca más que la nube al decidir acciones y al resumir clases (las mediciones
están en el README).

### Telegram

1. Crea un bot hablando con **@BotFather** en Telegram y copia el token.
2. Escríbele a **@userinfobot** para saber tu *chat id*.
3. En el `.env`: `TELEGRAM_BOT_TOKEN=...` y `TELEGRAM_CHAT_ID=...`
4. `docker compose up -d agente`

El bot solo te responde a ti (a ese chat id). Con `RESUMEN_DIARIO_HORA=06:30` te
manda cada mañana el parte del día. El PC tiene que estar encendido.

### Grafo de conocimiento (Neo4j)

Muestra cómo se conectan temas, clases, evaluaciones y materias:

```powershell
docker compose --profile grafo up -d
docker compose run --rm cli grafo           # lo construye desde la base
```

Abre <http://localhost:7474> (usuario `neo4j`, clave `NEO4J_PASSWORD`). En el
[README](README.md#grafo-de-conocimiento-neo4j) hay consultas de ejemplo.

### Abrir el panel desde el celular (fuera de casa)

```powershell
docker compose --profile internet up -d
docker compose logs tunel          # busca la dirección https://algo.trycloudflare.com
docker compose stop tunel          # para cerrarlo
```

Solo sale el panel (con su clave). La dirección cambia en cada arranque. Si quieres
una fija, ver la sección *Desde internet, solo tú* del README.

### Transcribir tus grabaciones

Fuera de Docker, con Python y (mejor) una GPU NVIDIA:

```powershell
pip install faster-whisper
python transcribir.py "C:\Users\TU_USUARIO\Desktop\Semestre ejemplo"
```

Busca audios y videos con el formato de nombre de la sección 5
(`BDD1001_2027-02-02.m4a`) y deja el `.txt` al lado. Pon las grabaciones dentro de
la carpeta `Clases` de cada materia para que luego `ingestar` encuentre los `.txt`.
Sin GPU también funciona, pero mucho más lento.

---

## 12. El día a día

```powershell
docker compose up -d            # encender (también arranca solo con Docker Desktop)
docker compose stop             # apagar sin borrar nada
docker compose ps               # ver el estado
```

**Respaldos** (hazlos antes de cambios grandes):

```powershell
docker compose run --rm respaldo                                   # crea backups\agente_FECHA.dump
docker compose run --rm restaurar /backups/agente_20270301_1500.dump
```

**Actualizar el proyecto** cuando haya cambios en GitHub:

```powershell
git pull
docker compose up -d --build
docker compose run --rm migrar     # aplica los cambios de la base sin perder datos
```

**Semestre nuevo**: crea otro YAML (por ejemplo `semestres/semestre-2027-2.yaml`) con
`activo: true`, organiza su carpeta y corre `configurar` con ese archivo. El anterior
queda archivado y consultable.

> **Cuidado:** `docker compose down -v` borra los volúmenes, es decir, **toda tu base
> de datos**. Para apagar usa `docker compose stop` o `docker compose down` (sin `-v`).

---

## 13. Problemas comunes

**`docker: command not found` o "failed to connect to the docker API"**
Docker Desktop no está abierto. Ábrelo y espera a que diga *Engine running*.

**`Falta APP_DB_PASSWORD en .env` (o similar)**
No creaste el `.env` o le falta esa línea. Repite el paso 4.

**El panel dice que no tiene clave o no deja entrar**
`PANEL_PASSWORD` debe tener al menos 12 caracteres. Después de cambiarla:
`docker compose up -d web`.

**Cambié `POSTGRES_PASSWORD` en el `.env` y ahora `db` no deja conectar**
La base guarda la contraseña con la que se creó. Vuelve a poner la anterior. Si
estás empezando y no tienes datos que conservar, puedes recrearla desde cero:
`docker compose down -v` y `docker compose up -d --build` (**borra todo**). Las
contraseñas de `APP_DB_PASSWORD` y `LECTOR_DB_PASSWORD` sí se pueden cambiar
después: `docker compose run --rm migrar` y `docker compose up -d`.

**`No encuentro /datos/...` al ingerir**
`SEMESTRES_DIR` debe apuntar a la carpeta que **contiene** la del semestre, y
`carpeta` en el YAML debe ser el nombre exacto (mayúsculas y tildes incluidas). En
Windows, la unidad debe estar compartida con Docker (Docker Desktop → Settings →
Resources → File sharing, si aparece esa opción).

**`inspeccionar` no ve mis transcripciones**
Revisa que estén dentro de una carpeta `Clases`, que la extensión sea `.txt`, `.srt`
o `.vtt` y que el nombre empiece exactamente por `CODIGO_AAAA-MM-DD`
(por ejemplo `BDD1001_2027-02-02.txt`).

**El agente responde "sin modelo disponible" o error 429**
Se acabó la cuota gratuita del día o la clave es incorrecta. Mira `/estado` en el
chat o `docker compose run --rm cli uso`. Los comandos con `/` siguen funcionando, y
con el modelo local (sección 11) el agente sigue respondiendo.

**El puerto 5432 / 8000 / 8010 ya está en uso**
Otro programa lo ocupa (por ejemplo un PostgreSQL instalado). Cámbialo en el `.env`:
`DB_PUERTO=5433`, `API_PUERTO=8100`, `PANEL_PUERTO=8011`... y
`docker compose up -d`.

**Las horas salen corridas**
El proyecto usa la zona horaria de Colombia (`America/Bogota`, UTC−5) en la base y en
los servicios. Si vives en otra zona, el horario se verá desplazado. Para cambiarla
hay que reemplazar `America/Bogota` por la tuya en todos los archivos donde aparece
(`docker-compose.yml`, `db/init/*.sql`, `db/init/07_roles.sh` y
`servicios/agente/herramientas.py`) antes de crear la base.

**Quiero empezar de cero**
`docker compose down -v` (borra la base) y `docker compose up -d --build`. Tus
archivos de la carpeta del semestre no se tocan nunca.
