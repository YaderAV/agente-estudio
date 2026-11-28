#!/bin/bash
# =============================================================
# ROLES Y PERMISOS (DCL)
# =============================================================
# Es .sh y no .sql porque las contrasenas vienen del .env y psql
# solo las puede recibir como variables (-v).
#
#   agente_admin   superusuario, duenio de todo (POSTGRES_USER).
#                  Solo lo usan las migraciones y los respaldos.
#   agente_app     lo usan los microservicios. Lee y escribe datos y
#                  ejecuta funciones/procedimientos, pero NO puede
#                  crear, alterar ni borrar tablas, ni tocar la
#                  bitacora de auditoria.
#   agente_lector  solo lectura. Para Adminer, reportes o para
#                  mostrar la base en la sustentacion sin riesgo.
# =============================================================
set -euo pipefail

psql -v ON_ERROR_STOP=1 \
     --username "${POSTGRES_USER}" --dbname "${POSTGRES_DB}" \
     -v db="${POSTGRES_DB}" \
     -v app_pass="${APP_DB_PASSWORD}" \
     -v lector_pass="${LECTOR_DB_PASSWORD}" <<'EOSQL'

-- Crear los roles si no existen (CREATE ROLE no tiene IF NOT EXISTS).
do $$
begin
  if not exists (select from pg_roles where rolname = 'agente_app') then
    create role agente_app login;
  end if;
  if not exists (select from pg_roles where rolname = 'agente_lector') then
    create role agente_lector login;
  end if;
end $$;

alter role agente_app    password :'app_pass';
alter role agente_lector password :'lector_pass';

-- Los roles de la app heredan la zona horaria de la base.
alter role agente_app    set timezone = 'America/Bogota';
alter role agente_lector set timezone = 'America/Bogota';

-- Nadie fuera de estos roles se conecta.
revoke all on database :"db" from public;
grant connect on database :"db" to agente_app, agente_lector;

revoke create on schema public from public;
grant usage on schema public to agente_app, agente_lector;

-- -------- agente_app: DML, sin DDL --------
grant select, insert, update, delete on all tables in schema public to agente_app;
grant usage, select on all sequences in schema public to agente_app;
grant execute on all functions  in schema public to agente_app;
grant execute on all procedures in schema public to agente_app;

-- La bitacora es de solo lectura para la app. La escribe el trigger
-- fn_auditoria, que corre como SECURITY DEFINER.
revoke insert, update, delete, truncate on auditoria from agente_app;

-- Para v_consultas_lentas: sin esto cada rol solo ve sus propias consultas.
grant pg_read_all_stats to agente_app, agente_lector;

-- -------- agente_lector: solo SELECT --------
grant select on all tables in schema public to agente_lector;

-- Lo que se cree despues (migraciones futuras) hereda lo mismo.
alter default privileges in schema public
  grant select, insert, update, delete on tables to agente_app;
alter default privileges in schema public
  grant usage, select on sequences to agente_app;
alter default privileges in schema public
  grant execute on functions to agente_app;
alter default privileges in schema public
  grant select on tables to agente_lector;

EOSQL

echo "Roles agente_app y agente_lector configurados."
