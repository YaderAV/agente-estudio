-- =============================================================
-- GRAFO DE PRERREQUISITOS: cola de sincronizacion con Neo4j
-- =============================================================
-- PostgreSQL es el dueno de los temas; el grafo (servicio "grafo",
-- Neo4j) es el dueno de las relaciones "para entender A necesitas B"
-- (REQUIERE), que no estan en ninguna tabla. En el grafo hay un nodo
-- por tema, con el MISMO id.
--
-- Para que esos nodos no queden desactualizados, cada cambio en temas
-- deja una fila aqui (patron "outbox"). Antes de cada consulta al
-- grafo, la API procesa la cola dentro de una transaccion: crea o
-- renombra nodos, y borra el nodo (con sus relaciones) de un tema que
-- ya no existe. Si Neo4j no responde, la transaccion se deshace y la
-- cola queda para la proxima vez: nunca se pierde un cambio.
-- =============================================================

create table if not exists grafo_cola (
  id         bigserial primary key,
  tema_id    uuid not null,
  operacion  text not null,
  creado_en  timestamptz not null default now(),
  constraint grafo_cola_operacion_valida check (operacion in ('INSERT','UPDATE','DELETE'))
);


create or replace function fn_grafo_cola() returns trigger
language plpgsql as $$
begin
  insert into grafo_cola (tema_id, operacion)
  values (case when tg_op = 'DELETE' then old.id else new.id end, tg_op);
  return null;   -- AFTER: el valor de retorno se ignora
end $$;

-- Solo lo que el grafo guarda del tema: su nombre y su materia.
create or replace trigger trg_temas_grafo
  after insert or delete or update of nombre, materia_id on temas
  for each row execute function fn_grafo_cola();
