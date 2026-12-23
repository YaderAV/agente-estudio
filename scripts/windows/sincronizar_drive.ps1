# Copia las carpetas de los semestres de Google Drive a este PC.
#
# Docker no puede montar la unidad G:, asi que los contenedores leen una
# copia local. Drive manda: lo que cambia o se borra alla, cambia o se
# borra en la copia. Nunca escribe en Drive.
#
# Lee del .env:
#   DRIVE_SEMESTRES   carpeta de Drive que contiene los semestres
#   DRIVE_CARPETAS    semestres a copiar, separados por ;
#   SEMESTRES_DIR     carpeta local de destino (la que monta Docker)
$ErrorActionPreference = "Stop"
$raiz = (Resolve-Path "$PSScriptRoot\..\..").Path

$cfg = @{}
foreach ($l in [IO.File]::ReadAllLines("$raiz\.env", [Text.Encoding]::UTF8)) {
    if ($l -match '^\s*(DRIVE_SEMESTRES|DRIVE_CARPETAS|SEMESTRES_DIR)=(.*)$') {
        $cfg[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'")
    }
}
foreach ($k in "DRIVE_SEMESTRES", "DRIVE_CARPETAS", "SEMESTRES_DIR") {
    if (-not $cfg[$k]) { Write-Output "Falta $k en el .env."; exit 1 }
}

$fallo = 0
foreach ($c in ($cfg.DRIVE_CARPETAS -split ";" | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $origen = Join-Path $cfg.DRIVE_SEMESTRES $c
    $destino = Join-Path $cfg.SEMESTRES_DIR $c
    # Con Drive cerrado o a medio cargar la carpeta se ve vacia: espejarla
    # asi borraria la copia local.
    if (-not (Test-Path -LiteralPath $origen) -or
        -not (Get-ChildItem -LiteralPath $origen -Directory | Select-Object -First 1)) {
        Write-Output "No veo '$origen'. Drive esta cerrado? No copio nada."
        $fallo = 1; continue
    }
    robocopy $origen $destino /MIR /FFT /XJ /MT:8 /R:2 /W:5 /NP /NFL /NDL /NJH /XD .git .claude node_modules .venv /XF .env desktop.ini *.gdoc *.gsheet *.gslides
    if ($LASTEXITCODE -ge 8) { Write-Output "robocopy fallo con '$c' ($LASTEXITCODE)."; $fallo = 1 }
}
exit $fallo
