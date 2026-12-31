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
5. [Levantar el sistema](#5-levantar-el-sistema)
6. [Cargar tu semestre, materias y horario](#6-cargar-tu-semestre-materias-y-horario)
7. [Registrar clases y subir materiales](#7-registrar-clases-y-subir-materiales)
8. [Usarlo](#8-usarlo)
9. [Opcional: cargar todo desde una carpeta](#9-opcional-cargar-todo-desde-una-carpeta)
10. [Extras opcionales](#10-extras-opcionales)
11. [El día a día](#11-el-día-a-día)
12. [Cambiar el `.env` después](#12-cambiar-el-env-después)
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
| **Python 3.10+** | solo si quieres transcribir audios por lotes con `transcribir.py` (desde el panel no hace falta) | no |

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
OpenRouter, LM Studio...), o puedes usar solo el modelo local de la sección 10.
Los detalles están comentados en `.env.example`.

Sin ningún modelo el panel funciona igual (horario, calendario, cursos, carga de
datos, repaso); solo el chat con el agente queda limitado a los comandos con `/`.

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
| `NEO4J_PASSWORD` | la clave del grafo de prerrequisitos (Neo4j), **mínimo 8 caracteres** |

`SEMESTRES_DIR` déjalo vacío: solo hace falta si vas a cargar tus clases desde una
carpeta (sección 9).

Consejos para las contraseñas:

- Usa letras, números, `-` y `_`. **Evita `$`, `#`, comillas y espacios**: Docker
  los interpreta de forma especial dentro del `.env`.
- Para generar una al azar en PowerShell:

  ```powershell
  -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object {[char]$_})
  ```

- Las contraseñas de la base se toman **solo la primera vez** que se crea. Si
  después las cambias, sigue la [sección 12](#12-cambiar-el-env-después).
- Guarda una copia del `.env` fuera del proyecto (un gestor de contraseñas, por
  ejemplo). Si se pierde, la sección 12 explica cómo rehacerlo.

Todo lo demás del `.env` puede quedarse como viene.

---

## 5. Levantar el sistema

Con Docker Desktop abierto:

```powershell
docker compose up -d --build
```

La primera vez tarda varios minutos: descarga imágenes, construye los servicios y
baja el modelo de embeddings (~500 MB) y la librería de algoritmos del grafo (~65 MB).
Después arranca en segundos, también sin internet.

Comprueba el estado:

```powershell
docker compose ps
```

Espera a que `db`, `grafo`, `embeddings`, `api`, `agente` y `web` digan **healthy**. Si alguno
se queda en *starting* o *unhealthy*, mira su registro:

```powershell
docker compose logs -f api        # o agente, web, db...   (Ctrl+C para salir)
```

La primera vez, la base ejecuta los scripts de `db/init/` y crea todas las tablas,
funciones, procedimientos, triggers y vistas. Tus datos quedan en **volúmenes** de
Docker (`agente_pgdata` para la base, `agente_subidos` para los archivos que subas):
apagar o reiniciar no los borra.

Abre el panel en **<http://localhost:8010>** y entra con tu `PANEL_PASSWORD`. Como
todavía no hay nada cargado, el panel te lleva directo a la pantalla **Semestre**.

---

## 6. Cargar tu semestre, materias y horario

Todo se hace en la pantalla **Semestre** del panel (menú de la izquierda, en **Ajustes y más**).

1. **Crear el semestre.** Pulsa *Crear semestre*, ponle un nombre (por ejemplo
   `Semestre 2027-1`) y las fechas de inicio y fin. Deja marcada la casilla
   *Dejarlo como semestre activo*: el semestre activo es el que ven el calendario,
   los cursos y el agente.
2. **Agregar las materias.** Pulsa *Nueva materia* por cada una:
   - **Código**: corto y sin espacios (`BDD1001`, `RED2002`). Así la nombras ante
     el agente.
   - **Nombre**, y si quieres profesor, NRC o sección, créditos y color. El color
     se propone solo, distinto para cada materia.
3. **Poner el horario.** En la tarjeta de cada materia pulsa *Horario* y agrega un
   bloque por cada clase fija a la semana (día, hora de inicio y fin, salón,
   modalidad). Si un bloque se cruza con otra materia, el panel te dice con cuál y
   no lo guarda.

Para corregir algo: *Editar* en la materia, o clic sobre un bloque del horario para
cambiarlo o quitarlo. Al final de la pantalla aparece el horario de la semana
completo para revisarlo.

**Semestre nuevo:** pulsa *Nuevo semestre* con la casilla de activar marcada. El
anterior queda archivado (no se borra nada) y aparece en *Otros semestres*, desde
donde se puede volver a activar.

---

## 7. Registrar clases y subir materiales

Cada materia del semestre es un **curso** (menú *Cursos*, o su nombre en
*Materias*, a la izquierda; un clic en ese título esconde o muestra la lista).

### Clases

En el curso → pestaña **Clases** → **Registrar clase**:

- **Fecha** (y hora, si no es la de tu horario ese día).
- **Tema de la clase**, un **resumen** y los **temas vistos** (uno por línea o
  separados por comas). Los temas alimentan el repaso y el mapa de temas del curso.
- **Transcripción o apuntes** (opcional): pega el texto, o sube un archivo `.txt`,
  `.srt` o `.vtt`. Con texto, la clase **se puede buscar** ("¿qué dijo el profe
  sobre…?"), el agente puede citarla y sirve para crear su **palacio mental**.
  Si el archivo trae marcas de tiempo (`.srt`, `.vtt` o la salida de
  `transcribir.py`), la búsqueda dice en qué minuto se habló de cada cosa.
- **Grabación** (opcional): el audio o video de la clase. Queda en la página de la
  clase, y tocando una marca de tiempo de la transcripción se oye desde ahí. Con la
  casilla **Transcribirla con Whisper** marcada, el panel la transcribe solo y el
  texto queda como la transcripción de la clase, con marcas de tiempo (hace falta
  el transcriptor encendido: sección 10, *Transcribir tus grabaciones*).

Al registrar, el panel te lleva a la página de la clase. Desde ahí se puede
**Editar** (dejar vacío el texto conserva la transcripción que ya tiene) o
eliminar. Si la clase tiene grabación, **Transcribir la grabación** la pone en la
cola de Whisper y la página muestra el avance; si no la tiene, **Subir la
grabación** la sube y la transcribe de una vez.

### Materiales

En el curso → pestaña **Materiales**:

- **Subir archivo**: diapositivas, talleres, parciales, lecturas... (hasta 200 MB por
  archivo; se cambia con `MAX_SUBIDA_MB` en el `.env`). El tipo se deduce del nombre
  si no lo eliges: *taller*, *parcial*, *diapositivas*...
- **Agregar enlace**: un video, un libro en línea, una carpeta compartida.

Los archivos subidos se guardan en el volumen `agente_subidos`, dentro de Docker en
tu PC, y entran en los respaldos (sección 11). Los cargados desde el panel tienen un
botón para borrarlos.

### Entregas, pendientes y sus partes

Cada curso tiene la pestaña **Pendientes**:

- Escribe algo en *Anota algo pendiente…* y Enter: queda anotado sin fecha.
  *Entrega con fecha* abre el formulario completo (tipo, fecha, tiempo, peso en la nota).
- Lo grande se divide: **Partes** en una tarea, escribe cada paso y Enter. Se ve el
  avance (*2 de 5 partes*) y cada parte se marca con su círculo.
- Al marcar la **última parte**, el proyecto queda hecho solo; si reabres una parte o
  le agregas otra, el proyecto vuelve a pendientes. Si marcas el proyecto con partes
  abiertas, pregunta y las marca todas. Eso lo hace la base (un trigger), así que
  pasa igual si lo hace el agente.
- Se agrupa en *Vencidas*, *Esta semana*, *Más adelante* y *Sin fecha*; lo hecho
  queda abajo, en *Hechas*.

**Evaluaciones** muestra solo lo que cuenta para la nota (parciales, quices, talleres,
entregas) y cuánto de la nota ya presentaste. Con la fecha y el tiempo que calculas,
el planificador les reserva sesiones de estudio. También se pueden pedir al agente:
"anota el parcial 2 de bases de datos para el 15 de marzo".

---

## 8. Usarlo

| Qué | Dirección |
|---|---|
| **Panel** (lo principal) | <http://localhost:8010> — entra con tu `PANEL_PASSWORD` |
| Chat simple con el agente | <http://localhost:8002> |
| API con documentación interactiva | <http://localhost:8000/docs> |
| Adminer (ver la base) | <http://localhost:8080> — servidor `db`, usuario `agente_lector`, clave `LECTOR_DB_PASSWORD`, base `agente` |
| Neo4j Browser (ver el grafo) | <http://localhost:7474> — usuario `neo4j`, clave `NEO4J_PASSWORD` |

Las direcciones solo funcionan **desde tu propio PC** (por seguridad, nada se abre a
la red).

### El panel

- **Hoy**: arriba, *Estudiar ahora* con la sesión ya armada; debajo, lo que dejaste
  empezado, la agenda, las entregas y cómo va tu semana. En *Elige tu momento del
  día* atas el estudio a algo que ya haces ("después de cenar").
- **Mapa**: cada materia como un camino de niveles, qué tienes ganado y qué sigue.
- **Calendario**: semana, 3 días o mes. Clic en un hueco = evento nuevo; *Planear*
  arma un plan de estudio en tus huecos libres. Antes te pregunta por las sesiones que
  pasaron y no marcaste: lo que no marques, lo vuelve a pedir. Las horas en que puedes
  estudiar se cambian en *Sistema*, en las preferencias.
- **Cursos**: por materia, las clases (con transcripción y resumen), los
  pendientes con sus partes, temas, prerrequisitos (el grafo: qué hay que entender
  antes de cada tema), materiales, evaluaciones y laboratorios para practicar.
- **Estudio**: en *Practicar*, qué paso toca en cada materia, quices y tarjetas; en *Palacios*,
  los palacios mentales por clase.
- **Bandeja**: lo detectado en clase esperando tu visto bueno.
- **Semestre**: el semestre activo, sus materias y el horario.
- **Sistema**: qué modelo responde, consumo, preferencias y sesiones abiertas.

El botón **Hablar con el agente** abre el chat en cualquier pantalla.

**Buscar o ir a…** (o `Ctrl K`, o la tecla `/`) lleva a cualquier parte: escribe una
materia, una sección o una acción ("nueva entrega"). También busca en tus clases y
materiales, o le pasa la pregunta al agente.

Durante un quiz, un repaso o una sesión guiada el menú desaparece para que no
distraiga. **Salir**, arriba a la izquierda, te devuelve a donde estabas.

### El aula 3D

En el menú, en **Ajustes y más**, **Aula 3D** abre otra forma de usar lo mismo, como un videojuego (en el celular está en **Más**). El panel sigue
igual; entras al aula solo cuando quieras.

- **Moverte**: clic en el piso o las teclas W A S D; arrastra para mirar alrededor. En el celular, toca el piso y pellizca
  para acercarte.
- **Usar algo**: clic en el objeto, o la tecla E cuando estés cerca. El escritorio tiene tus tarjetas, la pizarra tu día y
  el robot es el agente.
- **Las puertas** llevan al mundo de cada materia: cada isla es un nivel del mapa.
- **Los palacios** se caminan. En cada lugar hay una caja cerrada: intenta recordar qué dejaste ahí y ábrela. Salen en 3D
  los objetos de tu imagen, con sus cifras y siglas. Si editas la imagen en *Ver y editar*, cambian los objetos; salen mejor
  si nombras cosas concretas (un reloj, tres carros, un candado) y pones entre comillas lo que quieras ver escrito.
- **Ajustes**: tu personaje, el sonido, la hora del día y la calidad (bájala si va lento).
- **Volver al panel**: el botón **Panel** de la barra; en el celular, **Más → Volver al panel**.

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

## 9. Opcional: cargar todo desde una carpeta

Si ya tienes tus clases organizadas en carpetas (muchas transcripciones, PDFs por
corte), puedes cargarlas de una vez en lugar de una por una. Las dos formas
conviven: lo que entra por carpeta se ve y se edita en el panel, y al revés.

### La carpeta

En el `.env`, `SEMESTRES_DIR` es la carpeta que **contiene** la de tu semestre. Se
monta en **solo lectura**: nunca se modifican ni borran tus archivos.

```
C:\Users\TU_USUARIO\Desktop\          ← SEMESTRES_DIR=C:/Users/TU_USUARIO/Desktop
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
    └── Redes\
        └── ...
```

(Usa `/` aunque estés en Windows.) Reglas de los nombres:

- **Transcripciones**: dentro de una carpeta `Clases`, con extensión `.txt`, `.srt` o
  `.vtt` y nombre `CODIGO_AAAA-MM-DD[_HHMM][_ParteN][_descripcion]`. Aquí el
  `CODIGO` debe ser 3 letras + 4 números (como `BDD1001`). Las partes de una misma
  clase se unen solas.
- **Materiales**: PDF, Word, PowerPoint, Excel, código, audio y video se registran
  solos. Una subcarpeta que empiece por `Corte` marca el corte académico.

### El YAML del semestre

En lugar de crear el semestre y las materias a mano, se pueden describir en un
archivo de `semestres/`. Parte de la plantilla, que tiene datos inventados:

```powershell
copy semestres\ejemplo-semestre.yaml semestres\mi-semestre.yaml
notepad semestres\mi-semestre.yaml
docker compose run --rm cli configurar /config/mi-semestre.yaml
```

Las horas van **entre comillas** (`"10:00"`) y los días **sin tilde** (`miercoles`,
`sabado`). Si algo está mal (un cruce de horario, un color inválido), no se guarda
nada a medias: corrige el archivo y vuelve a correr el comando. Repetirlo es seguro.
Tus YAML personales **no se suben a git** (están en `.gitignore`); solo el ejemplo.

### Cargar las clases y los materiales

```powershell
docker compose run --rm cli inspeccionar               # qué encontró, sin guardar nada
docker compose run --rm cli materiales                 # registra PDFs, diapositivas, talleres...
docker compose run --rm cli leer                       # lee lo que dicen (también código y circuitos), para poder buscarlo
docker compose run --rm cli ingestar --sin-extraccion  # trocea las clases: ya se puede buscar
docker compose run --rm cli extraer                    # el modelo resume cada clase y saca temas
docker compose run --rm cli revisar                    # aprueba lo que el modelo detectó
```

- `extraer` gasta cuota del modelo (una petición por clase, más si son largas). Se
  puede cortar con Ctrl+C y retomar. También procesa las clases registradas desde
  el panel que tengan texto pero no resumen.
- `revisar` muestra los parciales y talleres que el modelo "oyó" en clase. **Nada
  entra a tu calendario sin tu aprobación**; también se aprueban en *Bandeja*.

---

## 10. Extras opcionales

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

### Puentes entre materias

Encuentra temas de materias distintas que tratan el mismo concepto (el CRC de
Redes y los códigos detectores de errores de Teoría de Códigos). Corre después de
extraer las clases; gasta algo de cuota del modelo:

```powershell
docker compose run --rm cli puentes
```

Con eso el agente responde "¿con qué se conecta el tema X?" y "¿qué entra en el
parcial?". Detalles en el [README](README.md#mapa-de-temas-y-puentes-entre-materias).

### Grafo de prerrequisitos

Guarda "para entender X necesitas Y" entre los temas de tus materias. Con él, el
agente te dice por dónde empezar un tema, cuáles son los temas clave y en qué orden
preparar un parcial; en el panel, cada curso tiene la pestaña **Prerrequisitos**.

El plan de estudio también lo usa. Cada sesión de un parcial dice qué temas tocan: empieza
por los más flojos, no pone ninguno antes de lo que necesita y avisa qué repasar primero
("Antes repasa: Máscaras de red"). Entran los temas vistos desde el parcial anterior; si el
título dice "final", los de todo el semestre.

```powershell
docker compose run --rm cli grafo cargar                    # crea los nodos y carga grafo/prerrequisitos.json
docker compose run --rm cli grafo extraer --proveedor nube  # los temas que falten, con el modelo
docker compose run --rm cli grafo estado                    # cuántas relaciones hay y de dónde salieron
```

La semilla `grafo/prerrequisitos.json` es la de 6to semestre (2026-30). Los temas nuevos no
la necesitan: la carga automática, o `grafo extraer`, le pide al modelo los prerrequisitos
de cada uno y el sistema descarta los que formarían un ciclo. Puedes corregir a mano desde <http://localhost:8000/docs> (`POST`/`DELETE /grafo/relaciones`).

### El panel en tu celular

Con Tailscale, que es gratis para uso personal, tu celular llega al panel desde cualquier red sin abrirlo a internet:
solo entran los dispositivos de tu cuenta.

1. Instala Tailscale en el PC y en el celular (<https://tailscale.com/download>) y entra en los dos con la misma cuenta.
2. Una sola vez, en PowerShell (si cambiaste `PANEL_PUERTO`, usa ese número):

   ```powershell
   tailscale serve --bg --http=80 http://127.0.0.1:8010
   ```

   Responde con la dirección, algo como `http://tu-pc.tail1234.ts.net`. Queda guardada aunque reinicies.
3. Con Tailscale encendido en el celular, abre esa dirección en el navegador y entra con la clave del panel. En Chrome, el
   menú **⋮ → Agregar a la pantalla principal** la deja como un icono.

El navegador puede decir "No es seguro" porque la dirección empieza por `http`; Tailscale cifra todo el camino. El PC y
Docker tienen que estar encendidos. Para quitarlo: `tailscale serve reset`.

**Para dictar desde el celular** (en *Explícamelo*) la dirección tiene que ser `https`: sin eso el navegador no presta el
micrófono. Se suma a la anterior con otro comando, también una sola vez:

```powershell
tailscale serve --bg --https=443 http://127.0.0.1:8010
```

Si es la primera vez, responde con un enlace para activar los certificados de tu cuenta. Al hacerlo, el nombre de tu PC y
el de tu red de Tailscale quedan en el registro público de certificados; al panel siguen entrando solo tus dispositivos.
Después abre la misma dirección con `https`. Si no quieres activarlo, el micrófono del teclado del celular también sirve,
aunque ese audio lo procesa el fabricante del teclado.

En la barra de abajo están Hoy, Estudio, Mapa y el agente; **Más** tiene la búsqueda, el Calendario, los Cursos, la
Bandeja, el Semestre y Sistema.

### Abrir el panel desde internet (solo para quien tú digas)

Sirve para mostrárselo a alguien, sin abrir puertos ni crear cuentas. Solo entran las personas cuyo correo autorices.
Para tu propio celular es más simple la sección anterior.

1. En el `.env`, escribe los correos autorizados, separados por comas:

   ```
   TUNEL_CORREOS=tu@correo.com, profesor@universidad.edu.co
   ```

   `*@universidad.edu.co` deja entrar a cualquiera con correo de ese dominio.

2. Abre el túnel y busca la dirección:

   ```powershell
   docker compose --profile internet up -d
   docker compose logs tunel | Select-String trycloudflare    # https://algo.trycloudflare.com
   ```

3. Comparte esa dirección. Al abrirla, cada persona escribe su correo, recibe un
   **código de un solo uso** de Cloudflare, y después pone la **clave del panel**
   (`PANEL_PASSWORD`). Quien no esté en la lista no recibe código y no ve nada.

4. Para cerrarlo: `docker compose stop tunel`.

Ten en cuenta:

- **La dirección cambia** cada vez que el túnel arranca (también si reinicias el PC).
  Vuelve a mirarla con el comando del paso 2.
- Para **agregar o quitar a alguien**, cambia `TUNEL_CORREOS` y corre
  `docker compose --profile internet up -d tunel`. Sale una dirección nueva y los
  accesos anteriores dejan de valer.
- Con el PC apagado no hay panel.
- Si quieres una dirección fija, ver la sección *Desde internet, solo tú* del README.

### Transcribir tus grabaciones

**Desde el panel** (con GPU NVIDIA para que sea rápido): enciende el transcriptor
una vez y desde ahí cualquier grabación se transcribe con un botón.

```powershell
docker compose --profile transcripcion up -d
```

Para que arranque siempre con `docker compose up -d`, pon en el `.env`
`COMPOSE_PROFILES=transcripcion` (con el modelo local también:
`COMPOSE_PROFILES=transcripcion,local`).

En la página de una clase con grabación, **Transcribir la grabación** la pone en la
cola. Usa el mismo modelo que `transcribir.py` (Whisper `large-v3-turbo`): la
primera vez lo descarga (~1,6 GB, o lo toma de `HF_CACHE_DIR`). Mientras trabaja,
la página muestra el avance; puedes cerrarla o seguir usando el panel, el trabajo
sigue en el PC. Al terminar, el texto reemplaza la transcripción que tuviera la
clase y ya se puede buscar. En *Sistema → Transcripciones con Whisper* están los
últimos trabajos. El transcriptor también convierte en texto lo que dictas en
*Explícamelo*.

El modelo ocupa la GPU solo mientras trabaja y la suelta tras 10 minutos sin
grabaciones (`WHISPER_SOLTAR_MIN`), así que convive con el modelo local de 4B en
6 GB. Sin GPU: `WHISPER_DISPOSITIVO=cpu` y borra el bloque `deploy` del servicio
`transcriptor` en `docker-compose.yml`. Funciona, pero de 8 a 15 veces más lento.

**Por lotes, fuera de Docker**, con Python y (mejor) una GPU NVIDIA:

```powershell
pip install faster-whisper
python transcribir.py "C:\Users\TU_USUARIO\Desktop\Semestre ejemplo"
```

Busca audios y videos cuyo nombre empiece por `CODIGO_AAAA-MM-DD`
(`BDD1001_2027-02-02.m4a`) y deja el `.txt` al lado, con marcas de tiempo. Ese
`.txt` se sube luego en *Registrar clase*, o se ingiere con la carga por carpeta.
Sin GPU también funciona, pero mucho más lento.

---

## 11. El día a día

```powershell
docker compose up -d            # encender (también arranca solo con Docker Desktop)
docker compose stop             # apagar sin borrar nada
docker compose ps               # ver el estado
```

**Respaldos** (hazlos antes de cambios grandes):

```powershell
docker compose run --rm respaldo                                   # backups\agente_FECHA.dump (+ _archivos.tar.gz)
docker compose run --rm restaurar /backups/agente_20270301_1500.dump
docker compose run --rm cli grafo exportar                         # el grafo: grafo/respaldo_FECHA.json
```

El respaldo guarda la base y, en un `.tar.gz` al lado, los archivos subidos desde
el panel. `restaurar` devuelve los dos si encuentra ambos.

Restaurar **reemplaza todo lo que haya en la base** por lo del respaldo. Si el archivo está
dañado, no cambia nada. Al terminar, ponla al día con esta versión del proyecto:

```powershell
docker compose run --rm migrar
docker compose restart api agente
```

Las relaciones del grafo viven en Neo4j (volumen `agente_grafo`), no en la base: respáldalas con
`grafo exportar` y devuélvelas con `cli grafo cargar --archivo /grafo/respaldo_FECHA.json`.

**Actualizar el proyecto** cuando haya cambios en GitHub:

```powershell
git pull
docker compose up -d --build
docker compose --profile herramientas build cli   # el cli no se reconstruye con lo anterior
docker compose run --rm migrar     # aplica los cambios de la base sin perder datos
```

> **Cuidado:** `docker compose down -v` borra los volúmenes, es decir, **toda tu base
> de datos y los archivos subidos**. Para apagar usa `docker compose stop` o
> `docker compose down` (sin `-v`).

---

## 12. Cambiar el `.env` después

Casi todo el `.env` se lee **cada vez que arranca un contenedor**: lo cambias,
reinicias el servicio y listo (tabla de abajo). La excepción son **las contraseñas
de la base de datos** (`POSTGRES_PASSWORD`, `APP_DB_PASSWORD` y
`LECTOR_DB_PASSWORD`): la base las lee solo la primera vez, al
crearse, y después las guarda dentro de su volumen. Si las cambias solo en el
`.env`, la API ya no puede conectarse.

### Variables que se aplican al reiniciar

| Cambias | Luego corres |
|---|---|
| `PANEL_PASSWORD`, `PANEL_SESION_DIAS`, `PANEL_PUERTO` | `docker compose up -d web` |
| `LLM_*`, `REDACCION_DIRECTA`, `LLM_CARRERA_SEG` | `docker compose up -d agente` |
| `MAX_SUBIDA_MB`, `SEMESTRES_DIR` | `docker compose up -d api` |
| `HF_CACHE_DIR`, `HF_HUB_OFFLINE` | `docker compose up -d embeddings` |
| Puertos, `ENLACE` | `docker compose up -d` |
| `TUNEL_CORREOS` | `docker compose --profile internet up -d tunel` |
| `OLLAMA_*`, `LLM_LOCAL_*` | `docker compose --profile local up -d` |
| `WHISPER_*` | `docker compose --profile transcripcion up -d transcriptor` |

Si dudas, `docker compose up -d` reinicia solo los servicios cuya configuración
cambió. El `cli` lee el `.env` en cada `docker compose run`: no hay que hacer nada.

### Cambiar las contraseñas de PostgreSQL

1. **Respaldo** (solo funciona mientras las claves todavía coinciden):

   ```powershell
   docker compose run --rm respaldo
   ```

2. **Escribe las claves nuevas en el `.env`** (`notepad .env`). Solo letras y
   números; para generarlas, el comando de la [sección 4](#4-crear-tu-archivo-env).

3. **Recrea el contenedor de la base** para que tome los valores nuevos. Los datos
   no se tocan: viven en el volumen.

   ```powershell
   docker compose up -d --wait db
   ```

4. **Aplica las claves de `agente_app` y `agente_lector`** dentro de la base (corre
   el script de roles del proyecto):

   ```powershell
   docker compose exec -T db bash /docker-entrypoint-initdb.d/07_roles.sh
   ```

5. **Aplica la del administrador**, solo si cambiaste `POSTGRES_PASSWORD`. Cópialo
   exacto:

   ```powershell
   docker --% compose exec -T db sh -c "psql -U $POSTGRES_USER -d $POSTGRES_DB -c \"ALTER ROLE $POSTGRES_USER PASSWORD '$POSTGRES_PASSWORD'\""
   ```

   El `--%` hace que PowerShell lo pase sin tocarlo; los `$...` se rellenan
   **dentro** del contenedor con los valores del `.env`, así que no escribes las
   claves en la terminal.

6. **Reinicia el resto** para que use las claves nuevas:

   ```powershell
   docker compose up -d
   ```

7. **Comprueba:**
   - `docker compose ps`: `api` debe decir `healthy` (su chequeo consulta la base
     con `agente_app`; con una clave mala nunca llega a `healthy`).
   - Adminer (http://localhost:8080): entra con `agente_lector` y su clave.
   - `docker compose run --rm respaldo`: si genera el archivo, la clave del
     administrador está bien.

**No hace falta saber la clave anterior.** Dentro del contenedor, PostgreSQL confía
en las conexiones locales; por eso los pasos 4 y 5 funcionan aunque la hayas
perdido. Por lo mismo, probar un login desde dentro del contenedor **no demuestra
nada** (entra con cualquier clave): comprueba siempre con la API o con Adminer.

**Si pierdes el `.env`:** `copy .env.example .env`, rellénalo con claves nuevas y
haz los pasos 3 a 7 (el respaldo del paso 1 ya no funcionará).

No cambies `POSTGRES_USER` ni `POSTGRES_DB` en una base que ya existe: son los
nombres del usuario y de la base, no solo claves.

### Cambiar la contraseña del grafo (Neo4j)

Como PostgreSQL, Neo4j lee `NEO4J_PASSWORD` solo la primera vez. Para cambiarla,
con la anterior a mano:

```powershell
docker compose exec grafo cypher-shell -u neo4j -p ANTERIOR -d system "ALTER CURRENT USER SET PASSWORD FROM 'ANTERIOR' TO 'NUEVA'"
```

Luego pon la nueva en `NEO4J_PASSWORD` y corre `docker compose up -d`. Si la perdiste,
el grafo se puede rehacer, pero **sus relaciones solo viven ahí**: exporta antes si
puedes (`cli grafo exportar`), y después `docker compose stop grafo`,
`docker compose rm -f grafo`, `docker volume rm agente_grafo`, `docker compose up -d`
y `cli grafo cargar` (más `--archivo` con tu respaldo).

> **Nunca uses `docker compose down -v` para "arreglar" una contraseña.** Los
> volúmenes del proyecto tienen nombre fijo: borraría la base, el grafo, los
> archivos subidos y el modelo de embeddings.

---

## 13. Problemas comunes

**`docker: command not found` o "failed to connect to the docker API"**
Docker Desktop no está abierto. Ábrelo y espera a que diga *Engine running*.

**`Falta APP_DB_PASSWORD en .env` (o similar)**
No creaste el `.env` o le falta esa línea. Repite el paso 4.

**El panel dice que no tiene clave o no deja entrar**
`PANEL_PASSWORD` debe tener al menos 12 caracteres. Después de cambiarla:
`docker compose up -d web`.

**Cambié una contraseña de la base en el `.env` (o perdí el `.env`) y ahora la API no conecta**
La base guarda las contraseñas con las que se creó. Aplica las nuevas dentro de la
base con los pasos de la [sección 12](#12-cambiar-el-env-después); no hace falta
saber las anteriores ni borrar nada.

**"No hay un semestre activo" al crear una materia**
Crea el semestre primero (pantalla Semestre), o activa uno de *Otros semestres*.

**Registrar una clase con texto dice que el servicio de embeddings no responde**
El modelo que vectoriza el texto todavía está cargando (pasa en el primer minuto
tras encender) o el contenedor se cayó. Revisa `docker compose ps embeddings`,
espera a que diga *healthy* y vuelve a guardar.

**Subir un archivo falla**
Si pasa de 200 MB, sube `MAX_SUBIDA_MB` en el `.env` y `docker compose up -d api`.
Si el registro de la API (`docker compose logs api`) dice "No puedo escribir en
/subidos", corre el comando que aparece ahí mismo.

**El túnel no arranca y su registro dice "allowed mail rule ... is empty" o "is not a valid email address"**
Falta `TUNEL_CORREOS` en el `.env` o tiene un correo mal escrito. Es a propósito: sin
una lista válida el panel no sale a internet. Corrígelo y vuelve a correr
`docker compose --profile internet up -d tunel`.

**Una persona autorizada no recibe el código de Cloudflare**
Que revise la carpeta de spam y que escriba el correo exactamente como está en
`TUNEL_CORREOS`. El código vence a los 10 minutos.

**El puerto 5432 / 8000 / 8010 ya está en uso**
Otro programa lo ocupa (por ejemplo un PostgreSQL instalado). Cámbialo en el `.env`:
`DB_PUERTO=5433`, `API_PUERTO=8100`, `PANEL_PUERTO=8011`... y
`docker compose up -d`.

**`No encuentro /datos/...` al ingerir (carga por carpeta)**
`SEMESTRES_DIR` debe apuntar a la carpeta que **contiene** la del semestre, y
`carpeta` en el YAML debe ser el nombre exacto (mayúsculas y tildes incluidas).

**`inspeccionar` no ve mis transcripciones (carga por carpeta)**
Revisa que estén dentro de una carpeta `Clases`, que la extensión sea `.txt`, `.srt`
o `.vtt` y que el nombre empiece exactamente por `CODIGO_AAAA-MM-DD`
(por ejemplo `BDD1001_2027-02-02.txt`).

**El agente responde "sin modelo disponible" o error 429**
Se acabó la cuota gratuita del día o la clave es incorrecta. Mira `/estado` en el
chat o `docker compose run --rm cli uso`. Los comandos con `/` siguen funcionando, y
con el modelo local (sección 10) el agente sigue respondiendo.

**El agente dice que el grafo no responde, o la pestaña Prerrequisitos sale vacía**
Mira `docker compose ps grafo`. Si dice *unhealthy* y `docker compose logs grafo`
habla de "authentication", la clave del `.env` no es la del volumen: sección 12. Si
el grafo está vacío, corre `docker compose run --rm cli grafo cargar`.

**Las horas salen corridas**
El proyecto usa la zona horaria de Colombia (`America/Bogota`, UTC−5) en la base y en
los servicios. Si vives en otra zona, el horario se verá desplazado. Para cambiarla
hay que reemplazar `America/Bogota` por la tuya en todos los archivos donde aparece
(`docker-compose.yml`, `db/init/*.sql`, `db/init/07_roles.sh` y
`servicios/agente/herramientas.py`) antes de crear la base.

**Quiero empezar de cero**
`docker compose down -v` (borra la base y los archivos subidos) y
`docker compose up -d --build`. Los archivos de tu carpeta del semestre no se tocan
nunca.

## Carga automática desde Google Drive

Con esto no hay que correr comandos después de clase. En el `.env`:

```
SEMESTRES_DIR=C:/Users/TU_USUARIO/Semestres
DRIVE_SEMESTRES=G:/Mi unidad/Universidad
DRIVE_CARPETAS=7mo Semestre (2027-10)
```

Y una sola vez, en PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\agente_automatico.ps1 -Instalar
```

Cada 20 minutos, si el PC y Docker están encendidos, copia lo nuevo de Drive, registra los
materiales y lee su contenido, transcribe las grabaciones y saca resumen, temas y fechas (las fechas quedan en la
Bandeja). El resumen de una grabación sale en la pasada siguiente a su transcripción.

Dónde dejar una grabación:

- En `Grabaciones/`, dentro de la carpeta del semestre, con la fecha y la hora en el nombre
  (`Grabacion 2027-02-03 10-05.m4a`). La materia sale del horario.
- O en `<Materia>/Corte N/Clases/` como `CODIGO_AAAA-MM-DD.m4a`.

Lo que hizo queda en `registros/automatico.log`. Para quitarla: `-Quitar`.

La copia local es un espejo: lo que borres en Drive se borra también de `SEMESTRES_DIR`.
No guardes ahí nada propio.

## Respaldo diario

En el `.env`, una carpeta de tu Drive: `DRIVE_RESPALDO=G:/Mi unidad/Respaldos/agente`. Una vez al día, en la
primera pasada con Docker encendido, la carga automática respalda la base en `backups/` y deja una copia en esa
carpeta. Conserva los últimos 14 en cada lado; los hechos a mano (`agente_*`) no los toca.

Para sacar uno en cualquier momento: `scripts\windows\respaldar_base.ps1 -Copia "<carpeta>"`.

## Días sin estudio

El planificador evita los festivos de Colombia. Para marcar otros:

```sql
insert into dias_libres values ('2027-03-29', 'Receso');
```

## El programa de cada materia

Pon el PDF del programa en la carpeta de la materia. La carga automática lo reconoce por lo que dice (el nombre da igual),
saca las unidades y sus puntos, y ubica ahí los temas de tus clases. Para no esperar: `docker compose run --rm cli programa`.

En **Cursos → la materia → Temas** ves cuántos puntos se han visto, cuáles faltan y cómo va cada unidad:

- **Quiz de la unidad** pregunta sobre todos sus temas.
- **Puntos**, junto a un tema, corrige qué puntos del programa cubre.
- **Ya lo vimos** marca un punto que se vio en clase y no quedó grabado.
- **Corregir** cambia las unidades. Sin PDF, **Escribir el programa** hace lo mismo desde cero: puedes pegarlo numerado.
  Lo que corriges a mano no se vuelve a leer del archivo.

En **Evaluaciones** aparecen las que anuncia el programa y aún no tienes, con su peso y su semana. **Agregar** las crea;
revisa el día, porque el programa solo dice la semana.

Al agente: "¿qué me falta por ver de redes?", "¿cómo evalúan bases de datos?".

## Parciales viejos

Pon en la carpeta de la materia los parciales, quices o talleres de repaso que consigas (de otros semestres o de otros
grupos). La carga automática los reconoce por el nombre o la carpeta, saca sus ejercicios y les pone tema. Para no
esperar: `docker compose run --rm cli parciales`. Lee seis archivos por vez; si hay más, siguen en la próxima carga.

En **Cursos → Parciales** ves, por corte, qué parte del parcial se lleva cada tema, en cuántos ha salido y cómo lo llevas.

- **Practicar 8** mezcla lo que no has hecho y lo que fallaste. También puedes practicar un corte, un tema o un parcial
  completo, desde **Los archivos**.
- Debajo de cada respuesta dice de qué archivo y punto salió. Si el archivo no traía la solución, avisa que la escribió
  un modelo: puede tener errores.
- Los que necesitan una figura o Packet Tracer salen en la lista, pero se hacen con el archivo delante.
- Si guardas también el solucionario, sus respuestas reemplazan a las del modelo.

Si un archivo quedó mal leído: `docker compose run --rm cli parciales --releer "parte del título"`.

## Laboratorios

En **Cursos → Laboratorios**, pulsa **Buscar laboratorios**. El agente busca en GitHub prácticas sobre los temas de tu
programa, lee qué trae cada una y te propone unas pocas. Tarda unos tres minutos; puedes seguir en otra pantalla.

- Cada propuesta dice qué vas a hacer, para qué temas sirve, qué necesitas instalar y con qué tener cuidado.
- **Guardar** la deja en tu lista, **Ya lo hice** la marca como hecha y **Descartar** evita que vuelva a salir.
- **Buscar más** trae otras, sin repetir las que ya viste.
- Abajo queda la última búsqueda, con las palabras exactas que se enviaron a GitHub.

El agente no descarga ni ejecuta nada. Son páginas de otras personas: mira qué traen antes de correr algo en tu equipo.

## Entregas de Brightspace

Si tu universidad lo tiene activado, Brightspace da un enlace con las fechas de todos tus cursos. Para sacarlo, en el
navegador:

1. En Brightspace abre el **Calendario** y entra a **Configuración** (Settings).
2. Marca **Habilitar fuentes de calendario** (Enable Calendar Feeds) y guarda. Si esa casilla no existe, tu universidad no
   lo tiene activado.
3. Pulsa **Suscribirse** (Subscribe), elige todos los calendarios y copia la dirección completa.
4. Pégala en el `.env`: `BRIGHTSPACE_ICAL=https://...`. Si te toca una por curso, sepáralas con `;`.

Con ese enlace se ven tus entregas sin iniciar sesión: no lo compartas. El agente no lo guarda en la base ni lo escribe en
sus registros.

Antes de usarlo, mira qué trae. Este comando no guarda nada:

```powershell
docker compose run --rm cli brightspace --ver
```

Dice qué entregas reconoció, de qué materia, y qué dejó por fuera. Desde ahí la carga automática lo lee cada hora; para no
esperar, el mismo comando sin `--ver`.

- Lo nuevo llega a la **Bandeja**, con el enlace a la actividad. Nada entra a la agenda sin que lo aceptes.
- Si el profesor mueve una fecha, la tarea se mueve sola y lo dice al abrirla. Si esa fecha la habías puesto tú, te lo pregunta en
  la Bandeja.
- Lo que ya habías anotado, o se oyó en clase, no se repite: se enlaza con la fecha oficial.
- Lo que no reconoció sale al final de la Bandeja, para que lo anotes si te toca.
- Si el enlace deja de servir, la Bandeja lo avisa. Cópialo otra vez.

## El mapa por niveles

En **Mapa** cada materia es un mundo. Sus niveles son las unidades del programa y cada tema es un paso. La tarjeta
**Sigue por aquí** dice qué hacer ahora; también puedes tocar cualquier tema, porque nada está bloqueado.

Un tema se gana con tres pruebas, que son los tres arcos de su círculo:

- **Lo recuerdo**: aciertas una pregunta sin adivinar.
- **Lo explico**: *Explícamelo*. Se lo cuentas a alguien que faltó a clase, escrito o con el botón **Dictar**. Si te falta
  una idea, te pregunta por ella y te dice en qué minuto se explicó. Puedes completar tu texto las veces que quieras. Cada
  idea que te costó queda como una tarjeta en tu repaso.
- **Lo aplico**: resuelves un problema o no caes en una pregunta con trampa.

Si una semana después vuelves a acertar, ganas la **corona**. Se agrieta cuando fallas o pasa mucho tiempo, y se repara
con un acierto. Con todas las coronas de un nivel se abre su **reto final**, que se supera con 80 %.

- **Dictar** necesita el transcriptor encendido (sección 10, *Transcribir tus grabaciones*). Tu voz se convierte en texto en
  tu PC en unos segundos y no se guarda. Revisa el texto antes de enviarlo: a veces cambia un término técnico.
- **Ubicarme**: ocho preguntas para no empezar de cero en lo que ya sabes. Lo que no sepas, déjalo en blanco: no cuenta
  como error. Se puede repetir, y cada ronda pregunta otros temas.
- **Creías saberlo**: lo que fallaste diciendo "seguro". Vuelve a los tres días y a la semana.
- **Temas que se parecen**: si dos son el mismo con distinto nombre, únelos. No se puede deshacer.

### Materias nuevas y temas que van llegando

Pon el programa en la carpeta de la materia (o escríbelo en **Cursos → Temas**) y el mapa aparece completo desde el
primer día, con lo que falta por ver a lápiz. Cada clase que cargues pone sus temas en el nivel que les toca, marcados
como **nuevo** durante una semana. Si hay un parcial en menos de tres semanas, lo que entra en él va primero.

Sin programa, el mapa empieza con un nivel y crece con las clases. Cuando un nivel pasa de 14 temas se parte en dos o
más. Un tema puede cambiar de nivel, pero no pierde lo que ya ganaste; si no te gusta dónde quedó, muévelo desde su
ficha y ahí se queda. Los mapas de semestres anteriores siguen abajo, en la misma pantalla.

## Estudiar ahora: la sesión guiada

En **Hoy** y en **Estudio** hay una tarjeta "Estudiar ahora". Eliges 10, 15, 25 o 45 minutos y ella decide por dónde empezar:

1. **Recuerda**: las tarjetas que hoy están a punto de olvidarse.
2. **Corrige**: un punto flojo, primero algo de lo que estabas seguro y no era.
3. **Resuelve** (desde 25 minutos, si la materia tiene parciales viejos): un problema de parcial, en papel y sin mirar.
4. **Mezcla**: preguntas nuevas de varias materias, alternadas. No ves de qué materia es cada una hasta que respondes.
5. **Explica** (solo con 45 minutos): un tema que ya recuerdas, contado con tus palabras.
6. **Cierra**: una frase tuya. La ves al empezar la próxima sesión y queda en el cierre del día si no escribiste otra cosa.

Los pasos que hoy no tienen nada que ofrecer no aparecen. Puedes saltarte uno, terminar antes o salir y seguir después;
si la dejas quieta 6 horas, se cierra donde ibas. Las pausas largas cuentan como máximo 10 minutos.

Las preguntas nuevas se escriben mientras repasas. Si el modelo no responde, la mezcla usa preguntas que ya viste otro día y te lo dice.

## Practicar con quices y simulacros

En **Estudio → Practicar** está *Por dónde va cada materia*: cinco pasos, con el que toca hoy marcado y un botón para
hacerlo. Los demás también se pueden abrir. El orden sale de lo que has practicado, no de un calendario.

1. **Entiende**: un problema de tus parciales viejos ya resuelto, que se destapa paso a paso. Antes de cada uno, di qué
   harías y por qué. Al final te ofrece uno parecido para hacerlo tú.
2. **Resuelve**: tres problemas de parcial, en papel y sin mirar. Dices qué tan seguro estás, ves la solución y marcas si te
   salió. Si prefieres, la escribes y la corrige el agente.
3. **Mezcla**: ocho ejercicios de varios temas. Cuesta más y se aprende más.
4. **Simula**: 10 preguntas con reloj de una hora. No muestra nada hasta que lo entregas. Toca cuando el parcial está a
   siete días o menos.
5. **Corrige**: solo lo que fallaste otro día, preguntado de otra forma.

Los tres primeros usan tus parciales viejos y no gastan modelo; si una materia no tiene, *Resuelve* y *Mezcla* arman un quiz
nuevo (4 preguntas de opciones y un ejercicio). También hay un botón de quiz en cada clase y en cada tema, y uno de simulacro en
cada parcial pendiente. O se lo pides al agente: "hazme un quiz de redes".

Al responder dices qué tan seguro estás. Lo que fallas o adivinas queda como tarjeta en tu repaso. En los
ejercicios, el tutor señala tu primer error sin darte la solución; cuenta el resultado del primer intento.

Al menos la mitad de las de opciones intentan llevar **trampa**, como en los parciales: una opción cierta, con palabras
de clase, que no responde esa pregunta. La descarta una condición del enunciado, es de un concepto parecido o le falta un
paso. Al responder te explica por qué no era, y en Practicar ves en cuántas caes.

Las preguntas salen de tus clases y materiales, y cada una dice de dónde. Un segundo pase las resuelve sin
ver la respuesta y bota las que no coinciden. Aun así puede colarse un error: si algo no te cuadra,
abre la fuente.

## Ver la agenda en Google Calendar

Clases, sesiones de estudio confirmadas, entregas y eventos salen en un calendario aparte, "Estudio (agente)",
con avisos en el celular aunque el PC esté apagado. La carga automática deja la agenda de los próximos 60 días
en Drive (`agente-calendario.json`) y un script en tu cuenta de Google la pasa al calendario.

En el `.env`, una carpeta de tu Drive: `DRIVE_CALENDARIO=G:/Mi unidad/Universidad`. Luego, una sola vez:

1. Abre <https://script.google.com> y crea un **Proyecto nuevo**.
2. En **Configuración del proyecto** (el engranaje), marca **Mostrar el archivo de manifiesto "appsscript.json" en el editor**.
3. En el editor, reemplaza `Código.gs` por el contenido de `scripts/google/Calendario.gs`, y `appsscript.json`
   por el de `scripts/google/appsscript.json`. Guarda.
4. Elige la función **instalar** y pulsa **Ejecutar**. Google pide permiso y avisa que la aplicación no está
   verificada, porque es tuya y no pasó por su revisión: **Configuración avanzada → Ir al proyecto**.

Pide tres permisos: los calendarios que cree él mismo (no puede tocar los demás), leer Drive (Google no ofrece uno
para un solo archivo ya existente; el script solo busca ese) y programarse cada 15 minutos.

Es de una sola vía: lo que cambies a mano en ese calendario no vuelve al agente. Para parar, ejecuta `desinstalar`.

## Notas y cierre del día

**Notas.** En cada curso → **Evaluaciones**, crea cada parcial, quiz o proyecto con su porcentaje y, cuando salga,
pulsa **Nota**. El panel dice en cuánto vas y cuánto necesitas, en promedio, en lo que falta para pasar y para tu
meta. Lo que no hayas registrado cuenta como "por calificar". La nota para pasar (3,0) y tu meta (4,0) se cambian en
**Sistema → Preferencias**; la meta de una sola materia, con el botón **Meta** de esa pestaña. El cálculo no redondea
la nota final: si tu universidad lo hace, es margen a tu favor. También por el chat: "me saqué 4.2 en el parcial de
redes", "¿cuánto necesito para pasar redes?".

**La nota que esperas.** Al salir de un parcial, escribe en ese mismo botón la que crees que sacaste ("creo que me saqué
3.5 en el parcial de redes"). Cuando salga la de verdad, la revisión de la semana las compara. Con tres evaluaciones te
dice si sueles esperar de más: es la señal de que conviene un simulacro antes del siguiente.

**Cierre.** En **Hoy → Cerrar el día** marcas qué sesiones hiciste (con los minutos de verdad) y cuáles no, y
escribes de memoria qué aprendiste. Lo que faltó se vuelve a repartir en las dos semanas siguientes, y ahí mismo lo
confirmas. Hasta las 4 a. m. se cierra el día anterior.

**Revisión de la semana.** De domingo a martes sale en **Hoy**; el resto de días, en **Hoy → Actividad de estudio →
Revisar la semana**. Muestra cuánto estudiaste, qué cumpliste, qué te falla y como mucho tres sugerencias. Escribes un
solo cambio para la semana que viene y la siguiente revisión te lo recuerda. **Semana a semana** pone lado a lado las
últimas ocho: estudio, días de repaso, sesiones cumplidas y clases cargadas en menos de 24 horas. Ahí se ve si vas
mejorando. Por el chat: "¿cómo me fue esta semana?".

**Tiempos.** Si no escribes cuánto te toma una entrega, el plan usa lo que tardaste en las de ese tipo: por eso importan
los minutos reales del cierre. Necesita al menos tres terminadas; antes usa valores generales (un taller, 2 horas). Si
escribes un tiempo, manda el tuyo.
