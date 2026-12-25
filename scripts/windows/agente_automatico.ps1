# Una pasada completa: copia lo nuevo de Drive y carga clases y materiales.
#
#   powershell -ExecutionPolicy Bypass -File agente_automatico.ps1             corre una vez
#   powershell -ExecutionPolicy Bypass -File agente_automatico.ps1 -Instalar   la programa cada 20 min
#   powershell -ExecutionPolicy Bypass -File agente_automatico.ps1 -Quitar     la desprograma
#
# Deja lo que hizo en registros\automatico.log.
param([switch]$Instalar, [switch]$Quitar, [int]$Minutos = 20)
$tarea = "Agente de estudio - carga automatica"
$raiz = (Resolve-Path "$PSScriptRoot\..\..").Path

if ($Quitar) {
    Unregister-ScheduledTask -TaskName $tarea -Confirm:$false
    Write-Output "Tarea quitada."; exit 0
}
if ($Instalar) {
    # conhost --headless: sin ventana que aparezca cada vez.
    $accion = New-ScheduledTaskAction -Execute "conhost.exe" -Argument "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    $disparo = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes $Minutos)
    $ajustes = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $tarea -Action $accion -Trigger $disparo -Settings $ajustes -Force | Out-Null
    Write-Output "Programada cada $Minutos minutos: $tarea"; exit 0
}

New-Item -ItemType Directory -Force "$raiz\registros" | Out-Null
$log = "$raiz\registros\automatico.log"
if ((Test-Path $log) -and (Get-Item $log).Length -gt 1MB) { Move-Item -Force $log "$log.1" }
function Write-Registro($texto) { $texto | Out-File -FilePath $log -Append -Encoding utf8 }

Set-Location $raiz
Write-Registro "---- $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
& "$PSScriptRoot\sincronizar_drive.ps1" | Where-Object { $_ -match "No veo|Falta|robocopy fallo" } | ForEach-Object { Write-Registro $_ }

$api = docker ps --filter "name=^agente-api$" --format "{{.Names}}"
if ($api -ne "agente-api") { Write-Registro "El agente esta apagado: no cargo nada."; exit 0 }
[Console]::OutputEncoding = [Text.Encoding]::UTF8

# El respaldo del dia va antes de cargar nada, en la primera pasada con Docker encendido.
$linea = Get-Content .env | Where-Object { $_ -match "^DRIVE_RESPALDO=(.+)$" } | Select-Object -Last 1
if ($linea) {
    $carpeta = ($linea -split "=", 2)[1].Trim().Trim('"')
    & "$PSScriptRoot\respaldar_base.ps1" -Copia $carpeta -UnaVezAlDia | ForEach-Object { Write-Registro $_ }
}

docker compose run --rm -T cli automatico | Where-Object { $_ -notmatch "^\s*Container " } | ForEach-Object { Write-Registro $_ }
$salida = $LASTEXITCODE

# La agenda para Google Calendar: solo si esta configurada, y solo se
# reescribe si cambio (Drive la subiria cada 20 minutos).
$linea = Get-Content .env | Where-Object { $_ -match "^DRIVE_CALENDARIO=(.+)$" } | Select-Object -Last 1
if ($linea) {
    $carpeta = ($linea -split "=", 2)[1].Trim().Trim('"')
    $agenda = docker compose run --rm -T cli calendario | Where-Object { $_ -match '^\{"' } | Select-Object -Last 1
    if (-not (Test-Path -LiteralPath $carpeta)) { Write-Registro "No veo '$carpeta': no publico la agenda." }
    elseif (-not $agenda) { Write-Registro "No pude armar la agenda." }
    else {
        $archivo = Join-Path $carpeta "agente-calendario.json"
        $antes = if (Test-Path -LiteralPath $archivo) { [IO.File]::ReadAllText($archivo) } else { "" }
        if ($antes -cne $agenda) {
            [IO.File]::WriteAllText($archivo, $agenda)      # UTF-8 sin BOM, sobre el mismo archivo
            Write-Registro "Agenda publicada para Google Calendar."
        }
    }
}
exit $salida
