# Auditoría del agente secretario (2026-11-15)

Respaldo previo a cualquier cambio: `backups/agente_20261115_212734.dump` (base) y
`backups/codigo_antes_auditoria_20261115.zip` (código).

## 1. Por qué estaba estancado

No era la calidad del modelo, era la cuota. El `.env` usaba `gemini-3.5-flash`, cuyo
free tier quedó en unas 20 peticiones al día (cifra de terceros, coherente con lo
observado: 16 de 68 clases extraídas y un 502 al quinto mensaje del chat). Un turno
del agente gasta 2 o 3 peticiones.

### Opciones evaluadas

| Opción | Resultado | Decisión |
|---|---|---|
| Gemini Flash (el que había) | ~20 peticiones/día | descartado |
| **Gemini 3.5 Flash-Lite** (free tier, ~15/min y 500/día) | 18/18 en `evaluar.py`, 0,8 s | **principal** |
| Gemma 4 31B por la API de Gemini | 6/10, 43 s, errores 500 | descartado |
| **Ollama `qwen3.5:4b`** en el portátil (RTX 3050 6 GB, 100 % GPU) | 16/18, 2,0 s | **respaldo** |
| Ollama `qwen3.5:9b` en el portátil (no cabe: 45 % CPU) | 16/18, 7,4 s | para el PC de 12 GB; falta medirlo allí |
| Groq free | su página lista 8.000 tokens/min: el prompt del agente pesa ~3.300 y una clase ~18.000 | queda como `extra`, sin probar (no hay clave) |
| OpenRouter free | 50 peticiones/día | sin probar |
| GitHub Models | retirado el 30-jul-2026 | no existe |
| Pago por uso | centavos al mes para esta carga, pide tarjeta | mismo código si algún día lo quieres |

**Elegido:** cadena `nube,local` con conmutación automática. Para un estudiante: costo
cero, funciona en el portátil sin depender del otro PC, y sobrevive a que un proveedor
vuelva a recortar su free tier. El PC de 12 GB es un acelerador opcional (README,
"Tres formas de montarlo"), no un requisito.

Los límites del free tier son lecturas de terceros de oct-nov 2026: revísalos en AI Studio.

## 2. Errores encontrados y corregidos

Verificados en la base real dentro de transacciones revertidas, salvo donde dice "por lectura".

| # | Gravedad | Hallazgo | Arreglo |
|---|---|---|---|
| 1 | Crítico | `POST /plan` fallaba siempre: `planificar` creaba una tabla temporal y `agente_app` no tiene permiso TEMP | Reescrito con multirangos, sin DDL |
| 2 | Crítico | `sp_cerrar_semestre` dejaba como **hecho** un proyecto sin terminar (las subtareas canceladas "cerraban" al padre) | Trigger `fn_tareas_completada` |
| 3 | Crítico | "Parcial 2" se descartaba como duplicado de "Parcial 1" (similitud 0,67) | `numeros_en()` + cercanía de fechas |
| 4 | Crítico | Postgres, API, agente y Adminer publicados en `0.0.0.0` y la API sin contraseña | Puertos en `127.0.0.1` |
| 5 | Alto | La pata de texto de la búsqueda híbrida devolvía 0 filas con preguntas naturales (AND entre términos) y su `LIMIT` no tenía `ORDER BY` | OR + orden por `ts_rank_cd` |
| 6 | Alto | Una fecha basura del extractor tumbaba `v_propuestas` entera (cast directo; por lectura) | `fecha_segura()` + validación en la cli |
| 7 | Alto | El agente solo podía crear: no editar, mover ni cancelar; `agenda` no devolvía ids | Herramientas y funciones nuevas, resolvers por texto |
| 8 | Alto | Replanificar después de confirmar duplicaba sesiones (por lectura) | Se descuenta lo ya agendado |
| 9 | Alto | Una fecha sin hora quedaba a medianoche, no al final del día (por lectura) | `a_timestamp_local()` en la API |
| 10 | Alto | La extracción no se podía retomar sin recalcular embeddings | Comando `cli extraer` |
| 11 | Alto | Ante un 429 se esperaba a ciegas 17 s y se fallaba | `llm.py`: distingue cuota por minuto y por día |
| 12 | Medio | El chat insertaba nombres de herramientas y errores como HTML; no pintaba títulos ni separadores; perdía la conversación al recargar | `chat.html` |
| 13 | Medio | Plan de hasta 15 h en un día, sin pausas, y perdía los huecos de hoy ya empezados | Preferencias: tope diario, descansos, horario |
| 14 | Medio | "BD" no resolvía a Bases de Datos pese al comentario; contenedores como root; errores de conexión devolvían 400; tarea inexistente devolvía 200 | Corregidos |
| 15 | Medio | Recargar el YAML duplicaba ideas y eventos; un nombre de archivo con fecha inválida tumbaba la ingesta (por lectura) | Corregidos |

## 3. Lo nuevo

- **Cadena de modelos** (`servicios/comun/llm.py`), comandos sin LLM (`/hoy`, `/pendientes`...),
  bitácora de consumo (`uso_llm`, `v_uso_llm`, `cli uso`) y `evaluar.py` para medir modelos.
- **Las 68 clases quedaron extraídas** (antes 16): 233 temas enlazados a sus clases (`sesion_temas`).
- **Grafo de conocimiento en Neo4j** (perfil `grafo`): 733 nodos, 1.159 relaciones, 11 puentes
  entre materias validados por el LLM.
- Tablas nuevas: `sesion_temas`, `tema_puentes`, `preferencias`, `uso_llm`. **Tu diagrama
  MER/MR debe incluirlas.**
- Suite `scripts/pruebas.sql` ampliada de 13 a 23 bloques y `prueba_llm.py` (12 casos de conmutación).
- El agente tolera nombres de herramienta casi correctos (`confirm_plan`) y no puede confirmar
  planes ni resolver propuestas sin aprobación explícita: se rechaza en código, no solo en el prompt.

## 4. Cómo quedó verificado

Todo esto se corrió al final, con el código tal como queda:

| Prueba | Resultado |
|---|---|
| `scripts/pruebas.sql` (como `agente_app`, en `ROLLBACK`) | 23 bloques, todos pasan |
| `prueba_llm.py` (conmutación con servidores falsos) | 12 de 12 casos |
| Conmutación real: clave de nube inválida | respondió `qwen3.5:4b` local en 6,4 s |
| `evaluar.py` | Flash-Lite 18/18 · `qwen3.5:4b` 16/18 · `qwen3.5:9b` 16/18 |
| Extracción por ventanas con el modelo local | una clase de 7.505 palabras en 2 ventanas, 34 s |
| `scripts/demo_persistencia.ps1` | completa: el dato sobrevive a `docker compose down` |
| Chat: crear, mover, completar, cancelar, plan, grafo, preferencias | una llamada al modelo por acción, 1–4 s |

En la demo, `docker compose down` imprime `Network agente_default Resource is still in use`
si Neo4j u Ollama están arriba (son perfiles aparte). No es un error.

## 5. Pendiente (no hecho o no verificado)

1. **No hay repositorio git.** Haz `git init` y un primer commit: hoy no hay forma de ver qué cambió.
2. **`.env` conserva `SUPABASE_SERVICE_ROLE_KEY` del proyecto legado.** Es una clave de
   administrador: revócala en Supabase y borra la línea. No la toqué.
3. El modelo para el PC de 12 GB no está medido en ese PC. Corre `evaluar.py` allí antes de
   decidir entre `qwen3.5:9b` y otro (por ejemplo `gemma4:12b`, que no probé).
4. Telegram no está configurado: el bot y el resumen diario no se probaron de punta a punta (el canal de Telegram se retiró del proyecto el 2026-11-27)
   (el contenido del resumen sí, es el de `/hoy`).
5. Hay 61 propuestas en la bandeja, muchas con fecha pasada: `cli revisar --descartar-vencidas`.
   Flash-Lite propone algunas flojas; para eso existe la bandeja.
6. La calidad de los resúmenes y temas extraídos la revisé por muestreo, no clase por clase.
7. La búsqueda de texto no ignora tildes en la consulta ("normalizacion"); la pata vectorial lo compensa.
8. Las tablas `tarjetas` y `repasos` siguen sin uso: impleméntalas o quítalas antes de sustentar.
9. La API no tiene autenticación (mitigado con `127.0.0.1`); el servicio `embeddings` sigue como root.
10. La tarea "Migrar a Docker con volumen persistente" figura vencida desde el 14/11; no la marqué por ti.
11. La auditoría conserva el rastro de mis pruebas (un taller y una cita creados y borrados).
    Los datos de prueba sí los borré: la base quedó con tus tareas, sesiones y conversaciones de antes.
