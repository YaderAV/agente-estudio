# Respaldo diario de la base, con copia en otra carpeta (por ejemplo, Drive).
#
#   powershell -ExecutionPolicy Bypass -File respaldar_base.ps1 -Copia "G:\Mi unidad\Respaldos\agente"
#
# Solo toca archivos "diario_*": los respaldos hechos a mano no se borran.
param([string]$Copia, [int]$Conservar = 14)
$raiz = (Resolve-Path "$PSScriptRoot\..\..").Path
$local = "$raiz\backups"
Set-Location $raiz

function Limit-Respaldos($carpeta) {
    Get-ChildItem -LiteralPath $carpeta -Filter "diario_*.dump" | Sort-Object Name -Descending |
        Select-Object -Skip $Conservar | ForEach-Object {
            $tar = $_.FullName -replace '\.dump$', '_archivos.tar.gz'
            Remove-Item -LiteralPath $_.FullName
            if (Test-Path -LiteralPath $tar) { Remove-Item -LiteralPath $tar }
        }
}

$corriendo = docker ps --filter "name=^agente-db$" --format "{{.Names}}"
if ($corriendo -ne "agente-db") { Write-Output "agente: la base esta apagada, no hay respaldo nuevo."; exit 1 }

$inicio = Get-Date
$env:RESPALDO_PREFIJO = "diario"
docker compose run --rm -T respaldo | Out-Null
$codigo = $LASTEXITCODE
$env:RESPALDO_PREFIJO = $null
$nuevo = Get-ChildItem -LiteralPath $local -Filter "diario_*.dump" | Sort-Object Name | Select-Object -Last 1
if ($codigo -ne 0 -or -not $nuevo -or $nuevo.Length -lt 100KB -or $nuevo.LastWriteTime -lt $inicio.AddMinutes(-1)) {
    Write-Output "agente: FALLO el respaldo (codigo $codigo)."; exit 1
}
Limit-Respaldos $local

if ($Copia) {
    try {
        New-Item -ItemType Directory -Force $Copia -ErrorAction Stop | Out-Null
        Get-ChildItem -LiteralPath $local -Filter "$($nuevo.BaseName)*" | Copy-Item -Destination $Copia -ErrorAction Stop
        Limit-Respaldos $Copia
    } catch { Write-Output "agente: respaldo local listo, pero no se pudo copiar: $_"; exit 1 }
}
Write-Output "agente: respaldo $($nuevo.Name) listo."
exit 0
