# Por qué el panel es como es

Cada decisión de navegación y de aspecto, con la fuente de donde sale. Sirve para no deshacer algo sin querer y para
decidir igual la próxima vez. La mayoría de las fuentes se leyeron completas; las marcadas con **(resumen)** solo se
pudieron leer en su resumen o en el resultado de búsqueda, porque el sitio no dejó abrir el texto.

## Reglas para una pantalla nueva

1. **Un solo botón negro** (`primario`) por pantalla: lo que se espera que hagas ahí. Lo demás, `boton` o `fantasma`.
2. **Nada de filas de ceros.** `cifras()` calla lo que está en cero y `nada(texto, accion)` dice en una línea que no hay nada y qué se puede hacer.
3. **La materia se reconoce por su `insignia()`** (iniciales sobre su color), no por franjas de color en las tarjetas.
4. **Dónde estás** se marca con dos señales como mínimo (fondo y negrita) y con `aria-current`.
5. **Tres tamaños de letra**: 28 el título, 18 las secciones, 16 el texto (14 lo secundario).
6. **Contraste**: 4,5:1 en todo texto, 3:1 en bordes de campos. **Blancos**: 24 px como mínimo; 44 los botones en el celular.
7. **Paleta sobria**: blanco, grises y negro. El azul pizarra (`--acento`) es para enlaces, avance y lo seleccionado; verde, rojo y
   ocre apagados, solo para avisar de un estado. Sin naranja: al usuario lo marea. El único otro color es el de cada materia,
   que `h()` pinta mezclado con gris (`--viveza`); en la base queda el que tú elegiste.
8. **Sin puntos, medallas, cuentas que se pierden ni avisos con culpa.**
9. **Un efecto tiene que decir algo**: dónde estás, qué se puede tocar, qué cambió o cómo te fue. Dura de 100 a 400 ms, pasa una
   sola vez, sale rápido y frena al final. Va en `publico/efectos.css` o `js/efectos.js` (el aula no los carga) y no aparece si el
   sistema pide menos movimiento. En modo estudio, solo la respuesta y el avance.

## Navegación

| Decisión | Por qué | Fuente |
|---|---|---|
| Menú siempre a la vista en el escritorio | Con el menú escondido se usó en el 27 % de los casos, contra 48-50 % a la vista, y las tareas tardaron al menos 39 % más (179 personas, 6 sitios) | [NN/g, menú hamburguesa](https://www.nngroup.com/articles/hamburger-menus/) |
| Grupos *Estudiar* y *Organizar*; Semestre, Sistema y Aula en *Ajustes y más* | Menos opciones a la vez y lo cercano se lee como un grupo; lo menos usado, abajo | [Ley de Hick](https://lawsofux.com/hicks-law/), [proximidad](https://lawsofux.com/law-of-proximity/), [menús verticales](https://www.nngroup.com/articles/vertical-nav/) |
| Cinco lugares en la barra del celular (eran seis) | De 3 a 5 destinos | [Android](https://developer.android.com/develop/ui/compose/components/navigation-bar), [NN/g móvil](https://www.nngroup.com/articles/mobile-navigation-patterns/) |
| *Buscar o ir a…* (Ctrl K o `/`): secciones, materias, acciones, clases y agente | Reconocer es más fácil que recordar, y es un atajo para quien ya conoce el panel | [10 heurísticas](https://www.nngroup.com/articles/ten-usability-heuristics/), [patrón combobox](https://www.w3.org/WAI/ARIA/apg/patterns/combobox/) |
| Estudio partido en *Practicar* y *Palacios* | Pestañas en una sola fila, de una o dos palabras; lo secundario, a un paso | [Pestañas](https://www.nngroup.com/articles/tabs-used-right/), [mostrar por partes](https://www.nngroup.com/articles/progressive-disclosure/) |
| *Materias* se pliega y queda como la dejaste; de entrada, abierta | Lo que se usa a diario, a la vista; quien ya no lo necesita, lo esconde. Plegada, la marca pasa a *Cursos* | [Mostrar por partes](https://www.nngroup.com/articles/progressive-disclosure/) |
| Dentro de una materia se marca la materia, no también *Cursos* | El menú dice dónde estás, una sola vez | [Diseño de menús](https://www.nngroup.com/articles/menu-design/) |

## Atención

| Decisión | Por qué | Fuente |
|---|---|---|
| En Hoy, *Estudiar ahora* es lo único grande y oscuro | Lo distinto se ve y se recuerda; máximo dos elementos grandes por pantalla | [Von Restorff](https://lawsofux.com/von-restorff-effect/), [jerarquía visual](https://www.nngroup.com/articles/visual-hierarchy-ux-definition/) |
| La sesión ya viene armada; solo se elige el tiempo, desde 10 minutos | Una conducta pasa cuando coinciden motivación, facilidad y señal: lo más barato es hacerla fácil | [Modelo de Fogg](https://behaviormodel.org/), [exceso de opciones](https://lawsofux.com/choice-overload/) |
| **Modo estudio**: con un quiz, un repaso o una sesión a medias desaparece el menú | Con interrupciones se termina más rápido, pero con más estrés, frustración y esfuerzo (48 personas) | [Mark, Gudith y Klocke, 2008](https://ics.uci.edu/~gmark/chi08-mark.pdf) |
| *Continúa donde ibas* | Lo que quedó a medias se recuerda más, y cerca de la meta se acelera | [Zeigarnik](https://lawsofux.com/zeigarnik-effect/), [gradiente de meta](https://lawsofux.com/goal-gradient-effect/) |
| Un esqueleto de la pantalla si la carga pasa de 0,45 s | Hasta 1 s no se corta el hilo; después hay que mostrar que algo pasa | [Tiempos de respuesta](https://www.nngroup.com/articles/response-times-3-important-limits/), [esqueletos](https://www.nngroup.com/articles/skeleton-screens/) |

## Volver todos los días

| Decisión | Por qué | Fuente |
|---|---|---|
| *Elige tu momento del día*: «después de cenar, en el escritorio» | Los planes «si pasa X, hago Y» ayudan a cumplir (d = 0,65; 94 pruebas). Atarlo a algo que ya haces crea más hábito que un recordatorio | [Gollwitzer y Sheeran, 2006](https://kops.uni-konstanz.de/entities/publication/2e749bfb-8533-437c-8203-7e788c910c5f) **(resumen)**, [Stawarz, Cox y Blandford, 2015](https://discovery.ucl.ac.uk/id/eprint/1468224/) **(resumen)** |
| Se quitó la racha; quedan los siete días de la semana | Una racha puede volverse obligación, y los premios pueden restar motivación propia | [Smashing Magazine](https://smashingmagazine.com/2026/02/designing-streak-system-ux-psychology/) (opinión profesional), [autodeterminación](https://selfdeterminationtheory.org/theory/) |
| Lo primero es recordar y mezclar, no releer | Practicar de memoria y espaciar son las técnicas de mayor utilidad; subrayar y releer, de las menores | [Dunlosky, 2013](https://www.aft.org/ae/fall2013/dunlosky) (leído en parte) |
| Sin premios al azar, urgencia falsa ni insistencia | Retienen a la persona, no la ayudan a estudiar | [Hooked](https://www.nirandfar.com/how-to-manufacture-desire/) (leído como lo que no se debe copiar), [patrones engañosos](https://www.deceptive.design/types) |

## Estudiar ingeniería

En ingeniería lo que se evalúa es resolver problemas, así que *Estudio* está ordenado como un ciclo por materia: **entiende,
resuelve, mezcla, simula y corrige**. Qué paso toca lo decide `ruta_de_estudio()` (`db/init/27_ciclo_estudio.sql`) con lo que ya
practicaste. Los límites de esa función (un tercio de los temas practicados para pasar a resolver, la mitad para pasar a mezclar,
siete días para el simulacro) son criterio propio: las fuentes dan el orden, no los números.

| Decisión | Por qué | Fuente |
|---|---|---|
| Con un tema nuevo, primero un problema resuelto | A quien empieza le rinde más estudiar la solución que resolver, pero solo si se explica cada paso. A quien ya sabe le rinde más resolver | [MIT Open Learning](https://openlearning.mit.edu/mit-faculty/research-based-learning-findings/worked-and-faded-examples), [Scheiger y Cartarius, 2023](https://arxiv.org/pdf/2307.06315) |
| El ejemplo se destapa paso a paso y pregunta qué harías | Las preguntas que piden explicar tienen evidencia fuerte; alternar ejemplos resueltos con problemas, moderada | [Guía del IES, 2007](https://ies.ed.gov/ncee/wwc/PracticeGuide/1) |
| Al terminar el ejemplo, uno parecido sin mirar | Leer soluciones sin hacer nada casi no enseña | [Guía del IES, 2007](https://ies.ed.gov/ncee/wwc/PracticeGuide/1), Felder **(resumen)** |
| *Mezcla* de varios temas, y se avisa que cuesta más | En física universitaria (350 estudiantes, 8 semanas) mejoró las pruebas sorpresa en 50 % y 125 % (medianas), aunque los estudiantes creían aprender menos. En los parciales del curso no hubo una ventaja clara | [Samani y Pan, 2021](https://escholarship.org/uc/item/9cz788jm) |
| Después de cada problema se ve la solución completa | Recordar espaciado ayudó en cálculo y no en física, donde los comentarios eran más pobres | [Universidad de Louisville](https://par.nsf.gov/servlets/purl/10472512) |
| *Lo hice en papel* | El parcial se hace a mano, y escribir una fórmula en el teclado cansa más que resolverla | Criterio propio |
| *Corrige* solo ofrece errores de otros días | Espaciar la práctica es de lo que más sirve | [Dunlosky, 2013](https://www.aft.org/ae/fall2013/dunlosky) (leído en parte) |
| No hay cuestionario para reflexionar después del parcial | La evidencia es mixta: ayudó en un curso de programación y en otros no | [Davis](https://peer.asee.org/37120.pdf) |

## Movimiento

| Decisión | Por qué | Fuente |
|---|---|---|
| Ningún efecto dura más de 400 ms; lo frecuente, de 150 a 200 | De 100 a 500 ms; mientras más se repite, más corto y discreto | [Duración](https://www.nngroup.com/articles/animation-duration/) |
| La marca del menú viaja, el camino se traza y el visto se dibuja | El movimiento sirve para mostrar un cambio de estado o de lugar, no para adornar | [Para qué animar](https://www.nngroup.com/articles/animation-purpose-ux/), [microinteracciones](https://www.nngroup.com/articles/microinteractions/) |
| Las cifras suben y las barras se llenan solo al llegar | Al repintar la misma pantalla distraerían | [Duración](https://www.nngroup.com/articles/animation-duration/) |
| Se apaga con *menos movimiento* y nada se repite solo | A algunas personas el movimiento las marea | [WCAG 2.3.3](https://www.w3.org/WAI/WCAG22/Understanding/animation-from-interactions.html), [WCAG 2.2.2](https://www.w3.org/WAI/WCAG22/Understanding/pause-stop-hide.html) |

## Aspecto

| Decisión | Por qué | Fuente |
|---|---|---|
| Menos adornos y disposición conocida | Lo sencillo y familiar gusta más, y se decide en 50 milisegundos (119 páginas) | [Tuch y otros, 2012](https://research.google/pubs/the-role-of-visual-complexity-and-prototypicality-regarding-first-impression-of-websites-working-towards-understanding-aesthetic-judgments/) **(resumen)** |
| Grises más oscuros y campos con borde visible | El gris claro de antes no llegaba al mínimo | [WCAG: texto](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html), [WCAG: bordes](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html) |
| Dos colores principales y pocos acentos | Demasiados colores compiten entre sí y ninguno destaca | [Jerarquía visual](https://www.nngroup.com/articles/visual-hierarchy-ux-definition/) |
| Listas para lo parecido, tarjetas para lo distinto | Las tarjetas ocupan más y se comparan peor | [Tarjetas](https://www.nngroup.com/articles/cards-component/) |
| Vacíos de una línea, con qué hacer | Un vacío debe decir qué pasa y cuál es el paso siguiente | [Estados vacíos](https://www.nngroup.com/articles/empty-state-interface-design/) |
| Letra Atkinson, la misma del aula | Está hecha para distinguir letras parecidas; ya estaba en el proyecto | — |

## Dónde se guarda

El momento de estudio y lo último que abriste quedan en el navegador (`panel.momento`, `panel.recientes`), no en la
base: cada dispositivo tiene los suyos. *Salir* borra lo último que abriste.
