# =============================================================
# Demo de persistencia para la sustentacion
# =============================================================
# Lo que pidio el profesor: insertar un registro, bajar el contenedor
# de la base, subirlo de nuevo y mostrar que el dato sigue ahi.
#
# Uso (desde la carpeta del proyecto):
#   powershell -ExecutionPolicy Bypass -File scripts\demo_persistencia.ps1
# =============================================================

$ErrorActionPreference = "Stop"
Set-Location (Split-Path $PSScriptRoot -Parent)

function Sql($consulta) {
    docker compose exec -T db psql -U agente_app -d agente -c $consulta
}

function Paso($texto) {
    Write-Host ""
    Write-Host "== $texto" -ForegroundColor Cyan
}

$marca = Get-Date -Format "HH:mm:ss"
$titulo = "Demo persistencia $marca"

Paso "1. Insertar una tarea (via la funcion crear_tarea)"
Sql "select crear_tarea('$titulo', 'IST7111', 'pendiente') ->> 'mensaje' as resultado;"

Paso "2. Verla en la tabla"
Sql "select titulo, estado, creado_en from tareas where titulo = '$titulo';"

Paso "3. ID del contenedor actual de la base"
docker compose ps -q db

Paso "4. Bajar TODO (docker compose down): se borran los contenedores, NO el volumen"
docker compose down

Paso "5. El volumen sigue existiendo"
docker volume inspect agente_pgdata --format "{{.Name}} -> {{.Mountpoint}}"

Paso "6. Subir de nuevo (contenedor nuevo, mismo volumen)"
docker compose up -d db
do {
    Start-Sleep -Seconds 2
    $estado = docker inspect -f "{{.State.Health.Status}}" agente-db
    Write-Host "   db: $estado"
} while ($estado -ne "healthy")
docker compose ps -q db

Paso "7. La tarea sigue ahi"
Sql "select titulo, estado, creado_en from tareas where titulo = '$titulo';"

Paso "8. Y la auditoria registro quien la creo (trigger AFTER INSERT)"
Sql "select fecha, usuario, operacion, registro from v_auditoria where registro = '$titulo';"

Paso "9. Limpieza: la tarea de la demo se cancela (queda en el historial y en la auditoria)"
Sql "select actualizar_tarea(id, p_estado => 'cancelada') ->> 'mensaje' as resultado from tareas where titulo = '$titulo';"

Paso "Levantando el resto de servicios"
docker compose up -d
