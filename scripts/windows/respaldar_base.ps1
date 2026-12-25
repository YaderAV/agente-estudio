# Respaldo diario de la base, con copia en otra carpeta (por ejemplo, Drive).
#
#   powershell -ExecutionPolicy Bypass -File respaldar_base.ps1 -Copia "G:\Mi unidad\Respaldos\agente"
#
# Solo toca archivos "diario_*": los respaldos hechos a mano no se borran.
# Con -UnaVezAlDia no repite el de hoy; si solo falta su copia, la hace. Asi lo
# llama agente_automatico.ps1 cada 20 minutos.
param([string]$Copia, [int]$Conservar = 14, [switch]$UnaVezAlDia)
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

$nuevo = $null
if ($UnaVezAlDia) {
    $nuevo = Get-ChildItem -LiteralPath $local -Filter "diario_$(Get-Date -Format 'yyyyMMdd')_*.dump" | Sort-Object Name | Select-Object -Last 1
}
$hizo = $false
if (-not $nuevo) {
    $corriendo = docker ps --filter "name=^agente-db$" --format "{{.Names}}"
    if ($corriendo -ne "agente-db") { Write-Output "agente: la base esta apagada, no hay respaldo nuevo."; exit 1 }

    $previos = @(Get-ChildItem -LiteralPath $local -Filter "diario_*" | ForEach-Object { $_.Name })
    $env:RESPALDO_PREFIJO = "diario"
    docker compose run --rm -T respaldo | Out-Null
    $codigo = $LASTEXITCODE
    $env:RESPALDO_PREFIJO = $null
    $creados = @(Get-ChildItem -LiteralPath $local -Filter "diario_*" | Where-Object { $previos -notcontains $_.Name })
    $nuevo = $creados | Where-Object { $_.Extension -eq ".dump" } | Select-Object -Last 1
    if ($codigo -ne 0 -or -not $nuevo -or $nuevo.Length -lt 100KB) {
        # A medias no sirve, y pasaria por el respaldo de hoy.
        $creados | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
        Write-Output "agente: FALLO el respaldo (codigo $codigo)."; exit 1
    }
    Limit-Respaldos $local
    $hizo = $true
}

if ($Copia) {
    try {
        New-Item -ItemType Directory -Force $Copia -ErrorAction Stop | Out-Null
        foreach ($f in Get-ChildItem -LiteralPath $local -Filter "$($nuevo.BaseName)*") {
            $destino = Join-Path $Copia $f.Name
            if ((Test-Path -LiteralPath $destino) -and (Get-Item -LiteralPath $destino).Length -eq $f.Length) { continue }
            Copy-Item -LiteralPath $f.FullName -Destination $destino -ErrorAction Stop
            $hizo = $true
        }
        Limit-Respaldos $Copia
    } catch { Write-Output "agente: respaldo local listo, pero no se pudo copiar: $_"; exit 1 }
}
if ($hizo) { Write-Output "agente: respaldo $($nuevo.Name) listo." }
exit 0
