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
docker compose run --rm -T cli automatico | Where-Object { $_ -notmatch "^\s*Container " } | ForEach-Object { Write-Registro $_ }
exit $LASTEXITCODE
