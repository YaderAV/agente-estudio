# Agente secretario académico

Asistente personal estilo Jarvis para la vida universitaria: organiza la agenda,
las entregas y las sesiones de estudio, y recuerda lo que se dijo en cada clase a
partir de las transcripciones. Se configura por semestre con un archivo YAML, así
que cada semestre nuevo (materias, horario, proyectos, ideas) se carga sin tocar
código, y los semestres anteriores quedan archivados y consultables.

Proyecto final de **Bases de Datos (IST7111)**, 6to semestre 2026-30.

> **¿Quieres montarlo en tu computador?** Sigue la **[guía de instalación y uso](GUIA.md)**,
> paso a paso y sin conocimientos previos de Docker. Este README explica cómo está
> hecho por dentro.

## Arquitectura

```
   internet (opcional) ── túnel cifrado ──┐
                                          ▼
                                   ┌──────────────┐  navegador: http://localhost:8010
                                   │     web      │  clave + sesión, sin acceso a la base
                                   │ panel  :8010 │──────────┐
                                   └──────┬───────┘          │
                                          │ chat             │ datos
                                          ▼                  ▼
  ┌──────────────┐   HTTP   ┌──────────────┐   HTTP   ┌──────────────┐
  │   agente     │ ───────► │     api      │ ───────► │  embeddings  │
  │ LLM + tools  │          │   FastAPI    │          │ e5-small CPU │
  │   :8002      │          │    :8000     │          │    :8001     │
  └──────┬───────┘          └─┬──────────┬─┘          └──────▲───────┘
         │ cadena de modelos  │ SQL      │ Cypher            │
         ▼                    ▼          ▼                   │
  ┌──────────────┐    ┌──────────────┐ ┌──────────────┐ ┌────┴─────────┐
  │ nube: Gemini │    │      db      │ │    grafo     │ │     cli      │
  │ Flash-Lite   │    │ Postgres 16  │ │ Neo4j + GDS  │ │ configurar,  │
  ├──────────────┤    │  + pgvector  │ │prerrequisitos│ │ ingestar,    │
  │ local: Ollama│    └──────┬───────┘ └──────┬───────┘ │ extraer,     │
  │ (tu GPU)     │           │                │         │ grafo ...    │
  └──────────────┘    agente_pgdata    agente_grafo     └──────────────┘
```

| Servicio | Qué hace | Imagen |
|---|---|---|
| `db` | PostgreSQL 16 con pgvector. Toda la lógica de negocio vive aquí | `pgvector/pgvector:pg16` |
| `embeddings` | Convierte texto en vectores (multilingual-e5-small, 384 dims) | propia |
| `api` | REST sobre funciones, vistas y procedimientos. Swagger en `/docs` | propia |
| `agente` | El asistente: cadena de modelos + herramientas. Chat en el panel y en `:8002` | propia |
| `web` | **Panel**: carga del semestre, calendario, cursos, palacios mentales, repaso y chat. Pide clave | propia |
| `grafo` | Neo4j + Graph Data Science: dueño de los prerrequisitos entre temas y de sus algoritmos (ruta de aprendizaje, PageRank, Louvain). Lo prepara `grafo-gds`, que baja la librería la primera vez | `neo4j:5.26-community` |
| `adminer` | Ver la base desde el navegador | `adminer:4.8.1` |
| `tunel` *(perfil `internet`)* | Abre el panel a internet sin abrir puertos | `cloudflare/cloudflared` |
| `ollama` *(perfil `local`)* | Modelo de lenguaje en tu GPU: respaldo sin cuota y sin internet | `ollama/ollama` |
| `transcriptor` *(perfil `transcripcion`)* | Transcribe en la GPU las grabaciones que se piden desde el panel y lo que se dicta en *Explícamelo* (faster-whisper `large-v3-turbo`). Solo habla con la API | propia |
| `cli` | Configurar semestres, ingerir, extraer, validar puentes entre materias, cargar y ampliar el grafo (a demanda) | propia |
| `migrar`, `respaldo`, `restaurar` | Mantenimiento de la base (a demanda) | `pgvector/pgvector:pg16` |

## Requisitos del proyecto y dónde se cumplen

| Requisito | Dónde |
|---|---|
| **Docker** | `docker-compose.yml`: 7 servicios permanentes, 3 perfiles opcionales y 4 herramientas |
| **Persistencia (volumen)** | Volumen `agente_pgdata` en `/var/lib/postgresql/data` y `agente_grafo` en `/data` de Neo4j. Demo: `scripts/demo_persistencia.ps1` |
| **Funciones** | `db/init/03_funciones.sql` (agenda, huecos libres, planificador, búsqueda híbrida, resolvers por texto), `04_ingesta.sql`, `08_estudio.sql` (palacios, FSRS-4.5 en PL/pgSQL: `retencion`, `repasar_tarjeta`, `tarjetas_para_repasar`), `09_panel.sql` (`tablero`, `calendario`, sesiones del panel, `uso_llm_por_proposito`), `10_carga_manual.sql` (`guardar_semestre`, `guardar_materia`, `guardar_bloque`, `guardar_clase`... para cargar todo desde el panel) y `11_mapa_temas.sql` (`mapa_de_tema`, `que_repasar_para`) |
| **Procedimientos** | `db/init/05_procedimientos.sql`: `sp_configurar_semestre`, `sp_activar_semestre`, `sp_registrar_materia`, `sp_reemplazar_horario`, `sp_cerrar_semestre`, `sp_mantenimiento` (con `COMMIT` entre pasos) |
| **Triggers** | `db/init/06_triggers.sql`: auditoría con `OLD`/`NEW`, coherencia de estado, cierre y cancelación en cascada de proyectos, sesión completada → tema y esfuerzo, protección de semestres cerrados, normalización; en `08_estudio.sql`: renumerar estaciones, repaso → último contacto con el tema, auditoría de palacios y recorridos; en `12_grafo.sql`: cada cambio de un tema avisa al grafo (`grafo_cola`) |
| **Vistas** | `db/init/02_vistas.sql`: 12 vistas + 1 vista materializada (`mv_carga_semanal`); `08_estudio.sql` (`v_cursos`, `v_palacios`, `v_tarjetas`, `v_dominio_temas`, `v_actividad_estudio`) y `09_panel.sql` (`v_panel_sesiones`, `v_panel_accesos`) y `13_catalogo.sql` (`v_catalogo`: qué hace cada función, procedimiento, vista y trigger, sacado de su `COMMENT ON`) |
| **Microservicios / API** | `servicios/`: api, embeddings, agente, web, cli (+ `comun/llm.py` y `comun/transcripcion.py` compartidos) |
| **NoSQL: grafo** | Neo4j (`grafo`): dueño de las relaciones "para entender A necesitas B", que se consultan con algoritmos de grafos. Ver *Grafo de prerrequisitos* |
| Tipos avanzados | pgvector para la búsqueda semántica (`vector(384)` con índice HNSW) y `jsonb` en auditoría y propuestas |
| Roles y permisos (DCL) | `db/init/07_roles.sh`: `agente_app` (sin DDL, no puede tocar la auditoría) y `agente_lector` (solo lectura) |
| Respaldo y restauración | servicios `respaldo` / `restaurar` (`pg_dump` / `pg_restore`, más los archivos subidos desde el panel) |
| Transacciones | ingesta (transcripción + chunks juntos o nada), extracción por clase, configuración de semestre todo-o-nada, `sp_mantenimiento` con `COMMIT` |
| Índices | B-tree, GIN (texto completo y trigramas), GiST (rangos de tiempo, restricción de exclusión), HNSW (vectores) |
| Pruebas | `scripts/pruebas.sql` (55 bloques con `ASSERT`, todo en `ROLLBACK`), `evaluar.py`, `prueba_llm.py`, `prueba_brightspace.py`, `prueba_niveles.py`, `prueba_documentos.py`, `prueba_laboratorios.py` y `prueba_dictado.py` |

## Arranque

Requisitos: Docker Desktop. La versión detallada, con cada paso explicado, está en
[GUIA.md](GUIA.md).

```powershell
copy .env.example .env      # y rellenar contraseñas, LLM_API_KEY y PANEL_PASSWORD
docker compose up -d --build
docker compose ps           # esperar a que db, api y agente digan "healthy"
```

La primera vez, Postgres ejecuta los scripts de `db/init/` en orden y crea todo el
esquema. Eso pasa **solo cuando el volumen está vacío**; si después cambias un
`.sql`, aplícalo con `docker compose run --rm migrar`.

Abrir:

- **Panel: http://localhost:8010** (la clave es `PANEL_PASSWORD` en `.env`)
- Chat simple con el agente: http://localhost:8002
- API y documentación interactiva: http://localhost:8000/docs
- Adminer: http://localhost:8080 (servidor `db`, usuario `agente_lector`)
- Neo4j Browser: http://localhost:7474 (usuario `neo4j`, clave `NEO4J_PASSWORD`)

Los puertos se publican solo en `127.0.0.1`. La API no pide contraseña, así que
abrirlos a la red (`ENLACE=0.0.0.0`) solo tiene sentido en una red de confianza.

## El cerebro: una cadena de modelos

El agente no depende de un proveedor. `LLM_CADENA=nube,local` significa: usa el
de la nube; si se queda sin cuota, no hay internet o falla, sigue con el local.
Cada proveedor que falla queda en pausa el tiempo justo (segundos si es un límite
por minuto, hasta el reinicio si es la cuota diaria) y vuelve solo.

Medido con `evaluar.py` (18 preguntas reales, con el prompt y las herramientas del
agente; hoy = 2026-11-15):

| Modelo | Dónde corre | Aciertos | Latencia mediana | Costo / límite |
|---|---|---|---|---|
| `gemini-3.5-flash-lite` | nube (free tier) | 18/18 | 0,8 s | gratis: 15 pet/min, 500/día |
| `qwen3.5:4b` | Ollama, RTX 3050 de 6 GB (100 % GPU) | 16/18 | 2,0 s | sin límite, sin internet |
| `qwen3.5:9b` | Ollama, **mismo portátil de 6 GB** (55 % GPU, 45 % CPU) | 16/18 | 7,4 s | no cabe en 6 GB: se desborda a la RAM. Sin medir aún en el PC de 12 GB |
| `gemini-3.5-flash` | nube (free tier) | — | — | 20 peticiones/día: no alcanza para un agente |
| `gemma-4-31b-it` | nube (API de Gemini) | 6/10 | 43 s | errores 500 frecuentes |

Dos cosas que estos números dejan claras: un modelo local **no es lento si cabe
entero en la VRAM** (el de 4B responde en 2 s en una GPU de 6 GB), y un modelo
más grande que no cabe es peor que uno chico que sí. Antes de adoptar un modelo
en otra máquina, mídelo ahí:

```powershell
docker compose exec agente python evaluar.py --proveedor local --modelo qwen3.5:9b
```

### Qué modelo hace qué

El agente hace cuatro clases de trabajo, y cada una puede ir a un proveedor
distinto (`LLM_RUTA_DECIDIR`, `_REDACTAR`, `_SINTETIZAR`, `_CREAR`). La idea de
partida era "lo mecánico al local, lo que exige pensar a la nube". Se midió
(16 nov 2026; nube = Flash-Lite, local = qwen3.5:4b en la RTX 3050):

| Trabajo | Nube | Local | Veredicto |
|---|---|---|---|
| **Decidir** qué herramienta llamar (25 casos) | 24/25 · 4,3 s | 22/25 · 1,9 s | nube: el local se equivoca *al escribir* (día de la semana, `crear_tarea` en vez de `completar_tarea`) |
| **Confirmar** una acción hecha (8) | 8/8 · 5,9 s | 8/8 · 1,5 s | **ningún modelo**: la confirmación se arma con la respuesta de la base (0 s) |
| **Redactar** una consulta (8) | 7/8 | 4/8 | nube: el local inventa años y cambia nombres de archivo |
| **Sintetizar** varias clases (8) | 6/8 | 2/8 | nube: el local mezcla conceptos y añade cosas que no se dijeron |
| **Crear** un palacio mental | 9 estaciones · 6,7 s | 5 estaciones · 26 s | nube; el local sirve de respaldo (cuando la nube dio 503, lo hizo él) |

Siete políticas sobre el mismo conjunto, por turno completo:

| Política | Decide bien | Responde bien | s/turno |
|---|---|---|---|
| todo nube | 24/25 | 21/24 | 8,4 |
| todo local | 22/25 | 14/24 | 5,0 |
| redactar en local | 24/25 | 18/24 | 7,9 |
| decidir + redactar en local | 22/25 | 18/24 | 4,6 |
| **nube + confirmación directa** *(por defecto)* | **24/25** | **21/24** | 7,0 |
| directa + consultas en local | 24/25 | 18/24 | 7,3 |
| local + directa, síntesis en nube | 22/25 | 18/24 | 3,1 |

Conclusión: **alternar por "mecánico / pensar" no compensa con un modelo de 4B**.
Lo "mecánico" (elegir herramienta, rellenar argumentos) es justo donde un error
cuesta más, porque escribe en tu agenda. En pedidos dobles ("agenda X y dime Y")
la nube completó 3/3 y el local 1/3. Lo que sí mejora sin perder calidad:

1. **Confirmación directa** (`REDACCION_DIRECTA=1`): las acciones (agendar, mover,
   completar) se confirman con lo que devolvió la base, sin segunda llamada.
   Una acción baja de 8,7 s a 2,2 s y cada turno usa ~16 % menos cuota.
2. **Carrera** (`LLM_CARRERA_SEG=2.5`): si la nube no contesta en 2,5 s (en horas
   pico su p90 es 8 s), se lanza también el local y gana el primero que conteste
   bien. Corta la cola larga sin pagar los errores del local en el caso normal.
3. **Respaldo**: si la nube falla (cuota, 503, sin internet) todo sigue en el local.
4. Los comandos (`/hoy`, `/pendientes`, ...) y el panel no usan modelo: leen la base.

Con un modelo local más grande (PC de 12 GB) vale la pena repetir la medición
antes de mover rutas al local. El panel (Sistema) muestra en vivo cuántas
peticiones, con qué latencia y con qué modelo se hizo cada clase de trabajo
(función `uso_llm_por_proposito`).

### Tres formas de montarlo

**A. Solo el portátil (por defecto).** Nube primero, modelo local de respaldo.

```powershell
docker compose --profile local up -d     # baja qwen3.5:4b (3,4 GB) la primera vez
```

**B. El PC de 12 GB de VRAM como servidor del modelo.** En ese PC solo corre Ollama;
el portátil sigue teniendo la base y todo lo demás.

```powershell
# En el PC de 12 GB (.env):  LLM_LOCAL_MODELO=qwen3.5:9b  OLLAMA_CONTEXTO=16384  OLLAMA_ENLACE=0.0.0.0
docker compose --profile local up -d ollama ollama-modelo
docker compose exec ollama ollama ps      # debe decir "100% GPU"

# En el portátil (.env):     LLM_LOCAL_URL=http://IP-DEL-PC:11434/v1   LLM_LOCAL_MODELO=qwen3.5:9b
#                            LLM_CADENA_LOTE=local,nube                 OLLAMA_CONTEXTO=16384
docker compose up -d agente
```

Con `LLM_CADENA_LOTE=local,nube` la extracción de clases (el trabajo pesado) corre
en ese PC y no gasta la cuota del chat. Ollama no tiene contraseña: úsalo así solo
en la red de tu casa o por una VPN tipo Tailscale.

**C. Todo en el PC de 12 GB.** Clonar el proyecto ahí, restaurar un respaldo
(`docker compose run --rm restaurar /backups/...`) y levantar con el perfil `local`.
Tiene sentido si ese PC puede quedarse encendido: el panel y el agente quedan
disponibles todo el día.

Cualquier otro proveedor compatible con OpenAI (Groq, OpenRouter, LM Studio) entra
como `extra`; ver `.env.example`. El consumo queda registrado en la base:

```powershell
docker compose run --rm cli uso          # peticiones, rebotes por cuota y latencia por día
```

## Cargar el semestre desde el panel

La forma normal de cargar los datos es a mano, desde el panel, sin archivos de
configuración ni carpetas:

| Dónde | Qué se carga |
|---|---|
| **Semestre** | el semestre (nombre, fechas, activo o archivado), sus materias y el horario de cada una, bloque por bloque |
| **Cursos → Clases** | una clase: fecha, tema, resumen, temas vistos, y opcionalmente la transcripción o los apuntes (pegados o como `.txt`/`.srt`/`.vtt`) y la grabación |
| **Cursos → Materiales** | archivos (diapositivas, talleres, parciales) y enlaces |

Cada formulario llama una función de `db/init/10_carga_manual.sql` a través de la
API (`servicios/api/carga.py`), y esas funciones reutilizan los mismos
procedimientos que la carga por YAML (`sp_configurar_semestre`,
`sp_activar_semestre`, `sp_registrar_materia`, `registrar_sesion_clase`,
`registrar_tema`). El horario sin cruces lo sigue garantizando la restricción de
exclusión `bloque_sin_solape`; la función solo busca antes con qué choca para
decirlo en una frase. El texto de una clase se trocea y vectoriza con el mismo
código que la ingesta por carpeta (`servicios/comun/transcripcion.py` y el servicio
de embeddings), y la clase y su transcripción entran en una sola transacción.

Los archivos subidos viven en el volumen `agente_subidos`; en la base queda la ruta
(`@subidos/...`). Los materiales de la carpeta del semestre no se pueden borrar desde
el panel (volverían con `cli materiales`); los subidos y los enlaces, sí.

### Transcribir la grabación desde el panel

```powershell
docker compose --profile transcripcion up -d     # o COMPOSE_PROFILES=transcripcion en .env
```

En la página de una clase, **Transcribir la grabación** (o la casilla del mismo
nombre al registrarla) deja un trabajo en la tabla `trabajos_transcripcion`
(`db/init/14_transcripcion.sql`). El servicio `transcriptor` pregunta por trabajos a
la API cada 3 segundos, baja la grabación, la transcribe con el mismo modelo y los
mismos ajustes de `transcribir.py` y le entrega el texto a la API, que lo trocea, lo
vectoriza y lo guarda con `registrar_transcripcion`, igual que un texto pegado a
mano: cerrar el trabajo y reemplazar el texto de la clase van en una sola
transacción. La página de la clase muestra la fase y el avance mientras tanto.

La cola vive en la base y no en la memoria del servicio. El transcriptor manda un
latido cada 5 segundos con su avance; si deja de hacerlo (se cayó o se reinició),
`tomar_transcripcion` le da el trabajo al siguiente que pregunte, y tras tres caídas
con la misma grabación lo marca como error en vez de reintentar para siempre. La
toma usa `FOR UPDATE SKIP LOCKED`, así que el portátil y el PC de 12 GB pueden
compartir la cola sin transcribir dos veces lo mismo. Las rutas `/transcriptor/...`
de la API no se reenvían desde el panel: nadie puede entregar un texto falso desde
el navegador. Whisper ocupa ~1,6 GB de VRAM mientras trabaja y la suelta tras
`WHISPER_SOLTAR_MIN` minutos sin trabajo, para dejarle la GPU al modelo local.

El mismo servicio pasa a texto lo que se dicta en *Explícamelo*. Ese audio no llega a la base
ni al disco: la API lo tiene en memoria lo que tarda en convertirse, unos segundos, y lo olvida
al entregar el texto. Va antes que las grabaciones en cola y solo espera a la que ya esté en
curso. Whisper recibe como pistas los nombres de los temas de ese nivel, para que escriba
`LEFT JOIN` y no "left viewing"; nunca las ideas con las que se va a corregir.

La carga por YAML y carpeta de las dos secciones siguientes sigue disponible para
cargar muchas clases de una vez. Las dos conviven: lo que entra por un lado se ve y
se edita por el otro.

## Configurar un semestre por YAML

Cada semestre es un YAML en `semestres/`. La plantilla, con datos inventados, es
`semestres/ejemplo-semestre.yaml`: cópiala con otro nombre y pon tus materias. Los
YAML de esa carpeta están en `.gitignore` (salvo el ejemplo), así que tu horario no
se sube a git.

```powershell
docker compose run --rm cli configurar /config/mi-semestre.yaml
```

Esto llama a los procedimientos almacenados dentro de una transacción: si algo
falla (dos clases que se cruzan, un color inválido), no queda nada a medias y el
error dice exactamente qué corregir. Volver a correrlo actualiza en lugar de
duplicar.

**Semestre nuevo:** copiar el YAML, cambiar los datos, poner `activo: true` y
correr `configurar`. El anterior queda inactivo y sigue en la base. Para cerrarlo
formalmente (cancela lo pendiente): `POST /semestres/{nombre}/cerrar`.

## Ingerir la carpeta del semestre

`SEMESTRES_DIR` (en `.env`, opcional) es la carpeta que contiene `6to semestre`,
`7mo semestre`... Se monta en solo lectura: la ingesta nunca modifica tus archivos.

```powershell
docker compose run --rm cli inspeccionar                 # qué encontró, sin tocar nada
docker compose run --rm cli materiales                   # registra diapositivas, parciales, talleres...
docker compose run --rm cli leer                         # lee su contenido (OCR local si son imagen; también código y circuitos)
docker compose run --rm cli ingestar --sin-extraccion    # chunks y embeddings: ya se puede buscar
docker compose run --rm cli programa                     # lee el programa de cada materia y ubica ahí los temas
docker compose run --rm cli parciales                    # pasa al banco los parciales viejos y dice qué temas salen más
docker compose run --rm cli extraer                      # resumen, temas y compromisos con el LLM
docker compose run --rm cli revisar                      # aprobar lo que el LLM detectó (parciales, talleres)
docker compose run --rm cli brightspace --ver            # qué trae el calendario de Brightspace, sin guardar nada
docker compose run --rm cli buscar "qué es la persistencia" --materia IST7111
docker compose run --rm cli estado
```

`ingestar` sin `--sin-extraccion` hace las dos cosas de una vez. Separarlas sirve
cuando la cuota es poca: `extraer` solo procesa lo que falta, se puede cortar y
retomar, y si el modelo disponible tiene una ventana de contexto pequeña (los
locales) parte cada clase en ventanas y fusiona los resultados.

Convención de nombres de las transcripciones, dentro de una carpeta `Clases`:
`CODIGO_YYYY-MM-DD[_ParteN][_descripcion].txt`. Las partes de una misma clase se
unen solas. Para transcribir por lotes una carpeta de audios con la GPU, fuera de
Docker (una sola grabación se transcribe más fácil desde el panel):

```powershell
pip install faster-whisper
python transcribir.py "C:\Users\TU_USUARIO\Desktop\Mi semestre"
```

### Semilla: datos reales sin datos personales

[`semilla/`](semilla/LEEME.md) trae 5 clases transcritas de 6to semestre, una por materia, y su
configuración, anonimizadas (nombres, llamados a lista, profesores, salones), para
llenar una base vacía sin tener la carpeta original:

```powershell
$env:SEMESTRES_DIR = "./semilla"
docker compose run --rm cli configurar /datos/semestre.yaml
docker compose run --rm cli ingestar --sin-extraccion
```

La genera `scripts/generar_semilla.py`; los nombres a tachar van en un YAML privado
fuera de git. Detalles en [semilla/LEEME.md](semilla/LEEME.md).

## Panel web

**http://localhost:8010**, con la clave `PANEL_PASSWORD` de `.env` (cámbiala por la
tuya y `docker compose up -d web`).

| Pantalla | Qué muestra |
|---|---|
| **Hoy** | la sesión de estudio ya armada, lo que quedó empezado, agenda del día, entregas, "¿estudiaste?" para las sesiones que pasaron, los días de la semana con estudio, cómo vas en cada materia y mapa de calor. *Cerrar el día*: qué hiciste, qué no (se vuelve a repartir) y qué aprendiste |
| **Mapa** | cada materia como un camino de niveles y temas, qué has demostrado de cada uno y qué conviene hacer ahora |
| **Calendario** | semana, 3 días o mes: clases, eventos, entregas y sesiones de estudio (propuestas y confirmadas). Clic en un hueco = evento nuevo; *Planear* arma el plan |
| **Cursos** | un curso por materia: clases (audio + transcripción sincronizada + resumen), pendientes con sus partes (árbol de `tareas_del_curso`, `WITH RECURSIVE`), temas según el programa (qué se ha visto, qué falta y cómo va cada unidad) y puentes entre materias, materiales, evaluaciones con su peso, su nota y cuánto necesitas en lo que falta, y palacios |
| **Estudio** | quices y práctica por materia, palacios mentales por clase (recorrido guiado, "ponerme a prueba", imprimir), recorridos propios y repaso espaciado FSRS |
| **Bandeja** | lo que el agente oyó en clase (talleres, parciales) y lo que llega de Brightspace, esperando tu visto bueno |
| **Semestre** | crear y editar el semestre, sus materias y el horario; activar un semestre archivado |
| **Sistema** | modelos, uso por clase de trabajo, preferencias, sesiones abiertas, mantenimiento y auditoría |

El chat con el agente va en un panel lateral en todas las pantallas; cuando el
agente cambia algo, la pantalla se actualiza. *Buscar o ir a…* (`Ctrl K` o `/`) salta a
cualquier sección, materia o acción, y con un quiz o un repaso a medias el menú se
esconde (modo estudio). Las razones de este diseño y sus fuentes están en
[docs/interfaz.md](docs/interfaz.md).

### Aula 3D, una entrada aparte

**http://localhost:8010/aula** (o *Aula 3D* en *Ajustes y más*) es otra forma de llegar a lo mismo: un salón que se camina, un
mundo de islas por materia (los niveles del mapa) y los palacios mentales para recorrerlos. Lee los mismos datos y abre las
mismas pantallas en una ventana. El panel no depende de ella ni carga nada suyo.

El código está en `servicios/web/static/js/aula.js` y `js/juego/`; las pantallas que comparten las dos entradas, en
`js/vistas.js`. Usa three.js (MIT) en un solo archivo, `js/lib/tres.js`; cómo se arma está en `servicios/web/tres/entrada.js`.

En los palacios, cada estación guarda en una caja los objetos de su imagen. `js/juego/imagen.js` lee el texto ("tres carros con
las placas RIP, OSPF y EIGRP") y decide cuáles, cuántos y qué llevan escrito, sin gastar modelo de lenguaje. Los 93 objetos se
modelan en Blender por script y se exportan a `static/modelos/*.glb`; para cambiar uno o agregar otro (Blender 5.2):

```powershell
& "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" -b --factory-startup -P servicios/web/tres/modelos.py
```

Las letras Fredoka y Atkinson Hyperlegible (OFL) van en `publico/fuentes/`. Necesita WebGL 2; si el equipo no lo tiene, lo
dice y ofrece el panel.

### Desde internet, solo tú

El panel es lo único que sale. La API, el agente, la base y Adminer siguen solo
en `127.0.0.1`. Para llegar al panel desde internet hay **dos puertas**:

1. **Cloudflare Access**, antes de tocar el PC: solo pasan los correos de
   `TUNEL_CORREOS` (en `.env`, separados por comas; `*@dominio` admite un dominio
   entero). Cada persona escribe su correo y recibe un código de un solo uso.
   Si `TUNEL_CORREOS` está vacío o mal escrito, el túnel no arranca: el panel nunca
   queda abierto a cualquiera por un olvido.
2. **La clave del panel** (`PANEL_PASSWORD`, mínimo 12 caracteres) + sesión
   guardada en la base como hash; 5 intentos fallidos por IP cada 15 min; cookie
   `HttpOnly`, `Secure`, `SameSite=Strict`; cabecera obligatoria y comprobación de
   origen contra CSRF; CSP sin scripts en línea; el contenedor no tiene la clave de
   la base ni la del modelo, corre sin privilegios y con el disco en solo lectura.
   Desde Sistema → Seguridad se ven y se cierran las sesiones abiertas.

```powershell
# en .env:  TUNEL_CORREOS=tu@correo.com, otra.persona@correo.com
docker compose --profile internet up -d     # túnel rápido protegido de Cloudflare, sin cuenta ni dominio
docker compose logs tunel                   # ahí sale https://<algo>.trycloudflare.com
docker compose stop tunel                   # cierra la puerta
```

Para agregar o quitar a alguien: cambiar `TUNEL_CORREOS` y
`docker compose --profile internet up -d tunel` (el túnel se recrea con la lista
nueva y **otra dirección**; las sesiones de Access anteriores dejan de valer).

La dirección del túnel rápido cambia en cada arranque (también al reiniciar el PC),
y Cloudflare lo limita a 200 peticiones simultáneas: sobra para uso personal. Para
una dirección fija:
**Cloudflare Tunnel** con cuenta gratuita y un dominio (`CLOUDFLARE_TUNNEL_TOKEN`,
`--profile internet-fijo`; se puede sumar Cloudflare Access para pedir además un
código por correo).

Para tu propio celular es más simple **Tailscale**: `tailscale serve --bg --http=80
http://127.0.0.1:8010` deja el panel visible solo para los dispositivos de tu cuenta, con
dirección fija y sin exponer nada a internet. Los pasos están en GUIA.md.

**Todo corre en el PC.** La base, el agente y el panel viven en Docker en tu
computador: con el PC apagado no hay panel ni agente, aunque el modelo de la nube
siga existiendo. La nube solo garantiza que el *modelo* responde sin tu GPU; con
el PC encendido, si no hay modelo local el agente usa la nube, y si no hay
internet, el local.

## Hablar con el agente

Desde el panel (botón *Hablar con el agente*) o el chat simple en
**http://localhost:8002**. Entiende frases libres:

> agrega un taller de redes para el viernes, vale el 10 % · mueve ese taller para el
> sábado · ya terminé el taller, me tomó 90 minutos · pasa la cita del odontólogo
> para las 5 · ármame un plan de estudio para la semana · ¿qué dijo el profe de BD
> sobre el proyecto final? · no me pongas a estudiar después de las 9

Y comandos que responden directo desde la base, **sin gastar cuota del modelo**
(funcionan aunque no haya ningún LLM disponible):

| Comando | Qué hace |
|---|---|
| `/hoy`, `/manana`, `/semana` | agenda, entregas cercanas y vencidas |
| `/pendientes [materia]` | tareas por urgencia |
| `/horario` | horario de clases |
| `/plan` | propone un plan de estudio para 7 días |
| `/propuestas` | lo detectado en clases por aprobar |
| `/estado` | qué modelo está respondiendo y cuánto se ha usado hoy |

Por HTTP:

```powershell
curl -X POST http://localhost:8002/chat -H "content-type: application/json" `
     -d '{\"texto\": \"qué tengo esta semana?\"}'
```

## Programa de la materia

Los temas salen de las clases; el programa dice cuáles faltan. `cli programa` (y cada carga
automática) busca en la carpeta de la materia el archivo que parece el programa, por su
contenido y no por su nombre, y un modelo saca las unidades, sus puntos y cómo se evalúa. Lo
que el documento no dice se bota. Después cada tema se enlaza con los puntos que cubre:
*Diseño y Normalización* cubre las cuatro formas normales.

Con eso el panel muestra cuántos puntos se han visto, cuáles faltan y el dominio de cada unidad;
hay quiz por unidad, y las evaluaciones que anuncia el programa se agregan con un clic. Las
clases nuevas reciben la lista de puntos, para que un tema se llame igual que en el programa.
Todo se corrige en el panel, y lo corregido a mano no se vuelve a leer del archivo.

```sql
select jsonb_pretty(programa_de(resolver_materia('bases de datos')));
```

## Código y circuitos

`cli leer` (y cada carga automática) también lee Python, SQL, ensamblador, VHDL, C, Java, Octave, cuadernos de Jupyter,
circuitos de Logisim y diagramas de draw.io. Todo en este equipo, sin modelo.

- **Código**: se parte por función, entidad o rutina, con su sangría, y se cita la línea. Antes de guardarlo se tapan las
  claves escritas en el archivo, los miles de renglones de datos quedan en uno, lo que generó Quartus se reduce a su entidad
  y las plantillas vacías se descartan.
- **Circuitos**: un `.circ` solo trae componentes y cables con coordenadas. `circuitos.py` sabe dónde queda cada pata, sigue
  el cable y escribe las ecuaciones (`Q = NOR(R, not_Q)`), los registros, los multiplexores y qué los controla. Entra a los
  subcircuitos y a los guardados en otro archivo de la misma carpeta. En 42 circuitos de Logisim 2.7 quedó sin explicar el
  1,3 % de las puntas de cable. No simula: dice cómo está conectado, no si está bien.
- **Diagramas**: las tablas con sus campos y las relaciones con su cardinalidad.

Sale en el buscador y en lo que responde el agente. Los quices todavía no lo usan.

## Banco de parciales

Los parciales, quices y talleres de repaso que haya en la carpeta de una materia se leen una vez
(`cli parciales` y cada carga automática, seis archivos por pasada) y quedan como ejercicios sueltos,
cada uno con su tema. En **Cursos → Parciales** se ve qué temas salen más y se practica con ellos.

- El modelo copia y la validación bota lo que no esté en el documento. Los apuntes de clase se
  descartan aunque traigan preguntas.
- Un ejercicio que sale en dos parciales es uno con dos fuentes. Para unirlos no basta con que se
  parezcan: mismos números, mismas negaciones y ninguna palabra de más ("la máscara de Argentina" y
  "la de Colombia" son dos). Un parcial escaneado dos veces cuenta una.
- Si el archivo o su solucionario traen la respuesta, se usa esa. Si no, la escribe el modelo con lo
  que se dijo en clase y la vuelve a resolver aparte, con las opciones en otro orden. Si no coinciden,
  el ejercicio queda con su duda y no se practica. Al corregir se dice de quién es la solución.
- Lo que necesita una figura o un simulador cuenta para saber qué sale, pero no se practica.
- Practicar no llama a ningún modelo: `quiz_de_banco` escoge entre lo que no has hecho o fallaste hace
  días, con más peso a lo que más sale y peor dominas.
- Lo que pesa cada tema (`temas.peso_parcial`) le da más tiempo en el plan de estudio y, con un
  parcial a menos de tres semanas, lo pone de primero en la sesión guiada. Sin parciales viejos, todo
  sigue igual.
- Un parcial puede llegar antes que la primera clase: a sus ejercicios se les busca tema cuando los hay.

Se usa para priorizar porque se midió: escondiendo cada uno de los ocho parciales de una materia y
prediciéndolo con los demás, cinco temas cubrieron en promedio el 68 % del parcial. Repasar todo por
igual cubre el 21 %, y guiarse por lo que más se vio en clase, el 32 %.

```sql
select tema_id, corte, peso, examenes, de from temas_de_parciales(resolver_materia('bases de datos')) order by corte, peso desc;
select quiz_de_banco(resolver_materia('bases de datos'), p_n => 5);
```

## Laboratorios

En **Cursos → Laboratorios**, un botón busca en GitHub laboratorios con enunciado, ejercicios,
simuladores y guías sobre los puntos del programa. Lo que encuentra queda como propuesta y el
estudiante lo guarda o lo descarta; lo descartado no vuelve a salir. Son tres peticiones al modelo por
búsqueda, y solo cuando se pide (`servicios/agente/laboratorios.py`).

- A GitHub solo llegan consultas de una a tres palabras técnicas, sin cuenta. El código bota las que
  traigan el nombre del profesor, el código de la materia, el NRC o la universidad, y la pestaña
  muestra las que se enviaron.
- No se descarga ni se ejecuta código. Se leen el README, la lista de archivos y un enunciado de
  adentro: hay repositorios con el README en inglés y el resto en otro idioma, o con pura teoría.
- Los que no usan el alfabeto latino se descartan.
- Se descarta el repositorio cuyo README enlaza un paquete o un ejecutable guardado dentro del mismo
  repositorio: así se reparten copias con virus. No es un antivirus, solo evita ese caso.
- El modelo escoge por número. La dirección, la licencia y la fecha salen de GitHub.
- Las estrellas no deciden: los laboratorios oficiales de Altera tienen siete.
- Los avisos (trae soluciones, pide una cuenta que puede cobrar, no tiene licencia, lleva años sin
  cambios, trae automatizaciones para el editor) los pone el código.
- Dos búsquedas iguales no traen lo mismo, porque el modelo escribe otras consultas. *Buscar más* suma, y
  la pestaña dice qué puntos del programa siguen sin nada. Para temas como normalización, GitHub tiene
  sobre todo entregas de estudiantes.
- Sin cuenta, GitHub deja 60 consultas de archivos por hora: unas cuatro búsquedas. Si se acaban, la
  propuesta avisa que solo se leyó su README.

## Mapa por niveles

Cada materia es un mundo: sus unidades son niveles y sus temas, pasos de un camino que sale de
las clases y de los prerrequisitos del grafo. Un tema no se marca como sabido, se gana:

| Prueba | Cómo se gana |
|---|---|
| Lo recuerdo | una pregunta acertada sin adivinar, o su tarjeta otro día |
| Lo explico | *Explícamelo*: lo cuentas con tus palabras y no falta ninguna idea de la clase |
| Lo aplico | un problema, o una pregunta con trampa que no habías visto |
| Dominado | las tres, y volver a acertar una semana después o más |

En *Explícamelo* el modelo tiene que citar dónde dijiste cada idea y qué le faltó; si la cita no está en tu
texto, no cuenta. Cada idea que faltó o hubo que corregir deja su propia tarjeta (`tarjetas_de_huecos`):
la pregunta por delante y, detrás, la idea y la clase donde se explicó.

La corona dura más cuanto más repartidos en el tiempo estén los aciertos. Si vence o fallas, se
agrieta; un acierto la repara. Con todos los temas de un nivel dominados se abre su reto final,
casos nuevos que los mezclan, y se supera con 80 %. Nada está bloqueado: el mapa dice qué
conviene ahora y se puede entrar por donde quieras.

El estado no se guarda: `estado_temas` lo calcula de las respuestas y los repasos. Lo único propio
es en qué nivel va cada tema, y lo decide `servicios/comun/niveles.py` al abrir el mapa:

- Con programa, la materia tiene todos sus niveles desde el primer día, con lo que falta por ver.
  Cada clase pone sus temas en su unidad; uno que no está en el programa va con los que más se
  relaciona.
- Sin programa hay un nivel que crece. Si el programa llega después, los temas pasan a sus
  unidades con lo que ya tenían ganado.
- Un nivel que pasa de 14 temas se parte por afinidad y el modelo le pone nombre a cada parte.
  Lo que no se mueve: un nivel superado y un tema que cambiaste a mano.

La **prueba de ubicación** son ocho preguntas sobre los temas que más dicen del resto: acertar uno
avanzado deja como probables los que necesita. **Creías saberlo** junta lo que fallaste diciendo
"seguro", y lo vuelve a preguntar a los tres días y a la semana.

```sql
select jsonb_pretty(mapa_de(resolver_materia('bases de datos')) - 'niveles');
```

## Entregas de Brightspace

Con el enlace iCal del calendario en `BRIGHTSPACE_ICAL`, la carga automática lee cada hora las fechas de todos los
cursos. Lo nuevo va a la bandeja, como lo que se oye en clase. Un cambio de fecha mueve la tarea que salió de ahí; si la
fecha la puso el estudiante, se propone. El identificador de cada evento (`UID`) evita repetir, y lo que ya estaba
anotado se enlaza en vez de duplicarse (`entrega_parecida`).

D2L no documenta cómo escribe los títulos ni dónde pone el curso. El lector (`servicios/comun/brightspace.py`) busca la
materia por código, NRC o nombre, aunque venga abreviado, y muestra lo que no reconoce. El enlace lleva una clave: no
sale de `.env`.

## Mapa de temas y puentes entre materias

Los **puentes** son temas de materias distintas que tratan el mismo concepto. Salen
en dos pasos: pgvector y el diccionario de texto completo proponen pares de temas
que comparten términos técnicos poco comunes, y el LLM decide cuáles son reales y
explica por qué (tabla `tema_puentes`; los descartados también se guardan para no
volver a preguntar). Ejemplo real de este semestre: *CRC* en Redes ↔ *Códigos
detectores y correctores de errores* en Teoría de Códigos.

```powershell
docker compose run --rm cli puentes                  # vectoriza temas nuevos y valida candidatos
docker compose run --rm cli puentes --solo-vectores  # sin gastar cuota del modelo
```

El agente los usa con dos herramientas, que son funciones de
`db/init/11_mapa_temas.sql`:

```sql
-- ¿Con qué se conecta un tema? Clases donde se vio, temas de esas mismas
-- clases y puentes a otras materias.
select jsonb_pretty(mapa_de_tema('CRC'));

-- ¿Qué entra en el parcial? Temas de su materia vistos en las 5 semanas
-- anteriores a la entrega, con sus clases, y los materiales de la materia.
select jsonb_pretty(que_repasar_para('Parcial Teoria de Codigos'));
```

## Grafo de prerrequisitos (Neo4j)

"Para entender Reed-Solomon necesitas el anillo de polinomios, que necesita anillos
y cuerpos finitos, que necesitan las estructuras de Zn..." Esa cadena es lo que
guarda el grafo.

```
(:Tema {id, nombre, materia})-[:REQUIERE {por_que, fuente, modelo}]->(:Tema)
```

**Reparto entre los dos motores.** PostgreSQL es el dueño de los temas; el grafo,
de las relaciones `REQUIERE`. Cada tema tiene un nodo con el mismo id. Cuando un tema
se crea, se renombra o se borra, un trigger deja una fila en `grafo_cola`
(`12_grafo.sql`) y la API la aplica al grafo antes de cada consulta, dentro de una
transacción: si Neo4j no responde, la cola espera y no se pierde ningún cambio. Al
borrar un tema se borran su nodo y sus relaciones. En el otro sentido, cada cambio de
relaciones refresca `tema_requiere`, una copia que nadie edita: con ella el planificador,
que corre en SQL, ordena el estudio aunque Neo4j esté apagado.

**Por qué un grafo.** Las preguntas son recorridos de profundidad variable y
algoritmos de grafos, que SQL no trae:

| Pregunta | Cómo la responde | Lo usan |
|---|---|---|
| ¿Qué necesito entender antes de X, y en qué orden? | camino `REQUIERE*` de cualquier largo, ordenado por profundidad | agente (`ruta_de_aprendizaje`), panel |
| ¿Qué temas sostienen a más temas? | PageRank (Graph Data Science) | agente (`temas_clave`), panel |
| ¿Qué temas conviene estudiar juntos? | Louvain dentro de cada materia | panel (colores y *Bloques de estudio*) |
| ¿En qué orden preparo el parcial? | temas que entran (SQL) + sus prerrequisitos (grafo) | agente (`orden_de_estudio`), planificador (con la copia) |

Cada respuesta cruza los dos motores: el orden sale del grafo y "hace cuántos días no
tocas este tema" sale de PostgreSQL (`temas.ultimo_contacto`). En el panel, cada curso
tiene la pestaña **Prerrequisitos** con el grafo dibujado; al tocar un tema se
resalta todo lo que hay que entender antes.

**De dónde salen las relaciones.** La semilla `grafo/prerrequisitos.json` trae 312,
revisadas tema por tema, 4 de ellas entre materias (el CRC de Redes requiere el anillo
de polinomios de Teoría de Códigos; el protocolo PS2 requiere los códigos de paridad).
Los de los temas nuevos los propone un modelo en cada carga automática, o con
`grafo extraer`: recibe el tema y la lista de temas del curso y elige los prerrequisitos. Lo que propone se
valida antes de guardarse: el tema debe existir y la relación no puede cerrar un
ciclo. Cada relación guarda quién la propuso (`semilla`, `nube`, `local`, `manual`).

```powershell
docker compose run --rm cli grafo cargar                       # nodos desde PostgreSQL + semilla
docker compose run --rm cli grafo extraer --proveedor nube     # pendientes con Gemini (o local)
docker compose run --rm cli grafo estado                       # cuántas relaciones y de dónde
docker compose run --rm cli grafo exportar                     # respaldo en grafo/respaldo_FECHA.json
```

API: `GET /grafo/ruta`, `/grafo/clave`, `/grafo/bloques`, `/grafo/orden`, `/grafo/mapa`,
`/grafo/resumen`, y `POST`/`DELETE /grafo/relaciones` para corregir a mano (rechaza
ciclos). Para mostrar en Neo4j Browser:

```cypher
// Todo lo que hay que saber antes de Reed-Solomon
MATCH p = (:Tema {nombre: 'Codigos de Reed-Solomon'})-[:REQUIERE*]->(:Tema) RETURN p

// Las relaciones entre materias
MATCH (a:Tema)-[q:REQUIERE]->(b:Tema) WHERE a.materia <> b.materia RETURN a, q, b
```

## Demo de persistencia (sustentación)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\demo_persistencia.ps1
```

Inserta una tarea, hace `docker compose down` (borra los contenedores), muestra
que el volumen sigue existiendo, levanta un contenedor nuevo y consulta la tarea.
También muestra la fila que dejó el trigger de auditoría.

> `docker compose down -v` sí borra los volúmenes y con ellos todos los datos.

## Pruebas

```powershell
# Base de datos: procedimientos, funciones, triggers, vistas y permisos (no deja nada: ROLLBACK)
Get-Content scripts\pruebas.sql | docker compose exec -T db psql -U agente_app -d agente

# Conmutación entre proveedores de LLM (servidores falsos, sin internet ni cuota)
docker compose exec agente python prueba_llm.py

# Lector del calendario de Brightspace (sin internet)
docker compose run --rm --entrypoint python cli prueba_brightspace.py

# Reparto de los temas en niveles: un semestre inventado, clase por clase (ROLLBACK)
docker compose run --rm --entrypoint python api prueba_niveles.py

# Lector de código, circuitos de Logisim y diagramas, con archivos inventados (sin base ni internet)
docker compose run --rm --entrypoint python cli prueba_documentos.py

# Buscador de laboratorios, con un GitHub y un modelo de mentira (sin internet ni base)
docker compose run --rm --no-deps --entrypoint python agente prueba_laboratorios.py

# Dictado: del audio del panel al texto, con un transcriptor de mentira (sin GPU ni base)
docker compose run --rm --entrypoint python api prueba_dictado.py

# Calidad de un modelo como cerebro del agente
docker compose exec agente python evaluar.py --proveedor nube
```

## Respaldo y restauración

```powershell
docker compose run --rm respaldo                                   # crea backups\agente_FECHA.dump
docker compose run --rm restaurar /backups/agente_20261107_1500.dump
docker compose run --rm cli grafo exportar                         # el grafo: grafo/respaldo_FECHA.json
docker compose run --rm cli grafo cargar --archivo /grafo/respaldo_FECHA.json
```

Si hay archivos subidos desde el panel, `respaldo` deja al lado
`agente_FECHA_archivos.tar.gz` con el volumen `agente_subidos`, y `restaurar` lo
devuelve cuando lo encuentra junto al `.dump`.

`restaurar` reemplaza la base entera en una sola transacción: si algo falla, queda como
estaba. Si el respaldo es de una versión anterior, corre después `migrar`.

## Estructura

```
agente/
├── docker-compose.yml
├── .env.example
├── GUIA.md                  → instalación y uso paso a paso
├── AUDITORIA.md             → hallazgos de la auditoría y qué se corrigió
├── db/init/                 → se ejecutan en orden al crear el volumen
│   ├── 01_esquema.sql       → tablas, restricciones, índices
│   ├── 02_vistas.sql        → vistas y vista materializada
│   ├── 03_funciones.sql     → herramientas del agente y resolvers
│   ├── 04_ingesta.sql       → funciones de ingesta, temas y puentes
│   ├── 05_procedimientos.sql
│   ├── 06_triggers.sql
│   ├── 07_roles.sh          → roles y permisos
│   ├── 08_estudio.sql       → recorridos, palacios mentales y repaso FSRS
│   ├── 09_panel.sql         → tablero, calendario, sesiones del panel
│   ├── 10_carga_manual.sql  → semestre, materias, horario, clases y materiales a mano
│   ├── 11_mapa_temas.sql    → mapa de un tema y qué entra en una evaluación
│   ├── 12_grafo.sql         → cola de cambios de temas hacia el grafo
│   ├── 13_catalogo.sql      → COMMENT ON de cada objeto + v_catalogo (generado)
│   ├── 14_transcripcion.sql → cola de transcripciones que se piden desde el panel
│   ├── 15_planificador.sql  → planificador: reparto hasta la víspera, festivos y temas por sesión
│   ├── 16_contenido_materiales.sql → lo que dicen los materiales, por página, y su búsqueda
│   ├── 17_practica.sql      → quices, simulacros, conceptos flojos y calibración
│   ├── 18_calendario_google.sql → la agenda que se publica en un calendario aparte de Google
│   ├── 19_notas_y_cierre.sql → cuánto necesitas en cada materia, la nota que esperas y el cierre del día
│   ├── 20_revision_semanal.sql → la semana en datos, las últimas ocho lado a lado, sugerencias y el cambio para la siguiente
│   ├── 21_programa.sql      → el programa de cada materia, lo visto y lo que falta
│   ├── 22_brightspace.sql   → entregas del calendario de Brightspace: qué es nuevo y qué cambió de fecha
│   ├── 24_niveles.sql       → el mapa: pruebas de cada tema, coronas, niveles, ubicación y temas repetidos
│   ├── 25_sesion_guiada.sql → la sesión guiada: qué toca hoy, sus pasos, la reserva sin modelo y el cierre
│   ├── 26_banco_parciales.sql → los ejercicios de parciales viejos, qué temas salen más y practicar con ellos
│   ├── 27_ciclo_estudio.sql → qué paso toca en cada materia, los ejemplos resueltos y los problemas hechos en papel
│   └── 28_laboratorios.sql  → repositorios para practicar los puntos del programa: propuestos, guardados y hechos
├── servicios/
│   ├── api/                 → FastAPI (carga.py: carga manual; rutas_grafo.py: el grafo;
│   │                          rutas_transcripcion.py: la cola de Whisper; rutas_practica.py: quices;
│   │                          rutas_programa.py: el programa de cada materia; rutas_niveles.py: el mapa;
│   │                          rutas_laboratorios.py: repositorios para practicar)
│   ├── agente/              → cadena de modelos + herramientas + laboratorios.py + evaluar.py
│   ├── comun/               → llm.py (cliente con conmutación), transcripcion.py, grafo.py (Neo4j), niveles.py, brightspace.py,
│   │                          documentos.py, codigo.py y circuitos.py (los lectores de archivos)
│   ├── web/                 → panel (pasarela FastAPI + HTML/JS sin compilar)
│   ├── embeddings/          → sentence-transformers (CPU)
│   ├── transcriptor/        → faster-whisper en la GPU, para lo que se pide desde el panel
│   └── cli/                 → configurar / ingestar / extraer / programa / parciales / brightspace / revisar / puentes / grafo
├── docs/                    → proyecto_final.tex/.pdf (documento de 5 páginas), anexo_diccionario
│                              (diccionario completo), Diagrama_ER.png (Workbench), diagrama_arquitectura.png
├── grafo/                   → prerrequisitos.json: la semilla del grafo
├── semestres/               → un YAML por semestre (en git solo ejemplo-semestre.yaml)
├── semilla/                 → 6to semestre anonimizado para llenar una base vacía
├── scripts/                 → demo_persistencia.ps1, pruebas.sql, demo_sustentacion.sql, demo_inserciones.sql y generadores
└── transcribir.py           → audio → texto con la GPU (fuera de Docker)
```

## Próximos pasos

- **Una página con el chatbot integrado.** El canal por Telegram se retiró; el chat
  vivirá en el panel web.

## Decisiones de diseño

**La lógica vive en la base.** Validaciones, choques de horario, planificación,
auditoría y cierres en cascada están en funciones, procedimientos y triggers. Da
igual si el cambio llega por el agente, la API, Adminer o `psql`: las reglas se
cumplen igual.

**El agente no escribe SQL.** Solo llama herramientas, que son endpoints de la
API, que son funciones de la base. Da seguridad y permite cambiar el esquema sin
reeducar al modelo.

**El modelo es reemplazable y puede faltar.** Una cadena de proveedores con
conmutación automática, comandos que no usan LLM y una bitácora de consumo
(`uso_llm`). El proyecto estuvo detenido por depender de un solo free tier; ahora
quedarse sin cuota degrada el servicio, no lo tumba.

**Pedirle menos al modelo.** El modelo nombra las cosas como el usuario ("el
taller de redes") y la base resuelve el id (`resolver_tarea`, `resolver_evento`):
cada acción cuesta una llamada al LLM, no dos. Los resultados vuelven como texto
compacto en vez de JSON, las fechas son locales y el prompt trae un calendario
para que no tenga que calcular qué día cae el jueves. Eso es lo que permite que
un modelo de 4B sirva de respaldo.

**El planificador es determinista.** `planificar()` en PL/pgSQL reparte las
tareas en los huecos libres con multirangos, respetando un tope diario y pausas. En un
examen reparte además los temas: primero los flojos, ninguno antes de lo que necesita, y
avisa qué prerrequisito de fuera del examen conviene repasar (`temas_del_examen`, `repasar_antes`).
Cada plan sigue donde quedó el anterior: `sesion_estudio_temas` guarda qué le tocó a cada sesión.
Un parcial no empieza antes de que pase el anterior de la materia, el teórico y el práctico
cuentan como un solo examen (`mismo_examen`) y la víspera queda para el repaso general. Una sesión
que ya pasó se marca sola si ese día practicaste esa materia; por las demás, pregunta.
Los LLM son malos empaquetando tareas con restricciones: solapan bloques y olvidan
entregas.

**Los errores son frases.** Cuando `agendar_sesion` falla dice "choca con clase
de Teoría de Códigos el 03/09 de 12:00 a 14:00 en 35G1". El modelo lo lee y
reintenta solo.

**Nada de las transcripciones entra directo al calendario.** Las tareas
detectadas pasan por `propuestas`, con la cita literal del profesor y el
fragmento de origen. Los temas sí entran directo: un tema mal extraído cuesta
poco, un parcial fantasma en la agenda cuesta mucho. Lo que devuelve el LLM se
valida antes de tocar la base, y la base tolera lo que se escape (`fecha_segura`).

**Lo que cambia el calendario en bloque exige aprobación, y no solo en el
prompt.** `confirmar_plan` y `resolver_propuestas` se rechazan en código si el
último mensaje del usuario no lo aprueba.

**Un solo modelo de embeddings, en un solo lugar.** El microservicio
`embeddings` lo usan tanto la ingesta como la búsqueda. Si cada lado usara un
modelo distinto, los vectores no serían comparables y la búsqueda fallaría sin
dar ningún error.

**Recorridos fijos en SQL, recorridos variables en el grafo.** ¿En qué clases se
vio un tema? ¿Qué entra en el parcial? Son dos o tres saltos por llaves foráneas:
funciones SQL (`mapa_de_tema`, `que_repasar_para`). ¿Qué hay que entender antes de
un tema? Es una cadena de largo desconocido, y sobre ella se corren PageRank y
Louvain: eso va en Neo4j.

**Dos motores, cada uno dueño de lo suyo.** PostgreSQL guarda los temas y todas las
reglas; Neo4j, las relaciones de prerrequisito. Cada uno tiene del otro solo una copia
que nadie edita: los nodos llevan id, nombre y materia (los pone al día `grafo_cola`), y
`tema_requiere` dice qué tema necesita cuál. Si el grafo se cae, el resto del sistema
sigue, el plan de estudio también, y solo las preguntas de prerrequisitos responden 503.

**Un semestre es una fila, no una base nueva.** Archivar es apagar un flag. El
historial de todos los semestres queda consultable en el mismo lugar.
