#Requires -Version 5.1
<#
.SYNOPSIS
    Ejecuta el pipeline completo de Dinora (Windows; también sirve en
    Linux/macOS con PowerShell 7 y Rscript en el PATH).

.DESCRIPTION
    Equivalente a run.sh pero sin depender de micromamba: usa el Rscript del
    sistema, que es la vía soportada en Windows (bioconda no publica xcms/mzR
    para win-64).

.PARAMETER Config
    Ruta al YAML de configuración. Por defecto config/config.yml.

.EXAMPLE
    .\run.ps1
    .\run.ps1 config\otro.yml
    powershell -ExecutionPolicy Bypass -File run.ps1

.NOTES
    Si Rscript no está en el PATH, define la variable de entorno RSCRIPT_BIN
    con la ruta completa a Rscript.exe.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Config = 'config/config.yml'
)

$ErrorActionPreference = 'Stop'

# Salida UTF-8 para que se vean bien los acentos en la consola de Windows.
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
    $OutputEncoding = [Console]::OutputEncoding
    if ($env:OS -eq 'Windows_NT') { chcp 65001 > $null }
} catch {
    # Consola sin soporte de UTF-8: se continúa igual.
}

function Get-RscriptPath {
    if ($env:RSCRIPT_BIN) {
        if (Test-Path -LiteralPath $env:RSCRIPT_BIN) {
            return (Resolve-Path -LiteralPath $env:RSCRIPT_BIN).Path
        }
        throw "RSCRIPT_BIN apunta a una ruta inexistente: $env:RSCRIPT_BIN"
    }

    foreach ($name in @('Rscript.exe', 'Rscript')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }

    $candidates = @()
    if ($env:R_HOME) { $candidates += (Join-Path $env:R_HOME 'bin\Rscript.exe') }
    if ($env:ProgramFiles) {
        $candidates += (Join-Path $env:ProgramFiles 'R\*\bin\Rscript.exe')
    }
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\R\*\bin\Rscript.exe')
    }

    foreach ($candidate in $candidates) {
        $found = Get-ChildItem -Path $candidate -ErrorAction SilentlyContinue |
                 Sort-Object FullName -Descending |
                 Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

Set-Location -LiteralPath $PSScriptRoot

$Rscript = Get-RscriptPath
if (-not $Rscript) {
    Write-Host 'No encuentro Rscript.' -ForegroundColor Red
    Write-Host '  1) Instala R >= 4.4:  winget install --id RProject.R -e'
    Write-Host '     (o https://cran.r-project.org/bin/windows/base/)'
    Write-Host '  2) Instala Rtools:    https://cran.r-project.org/bin/windows/Rtools/'
    Write-Host '  3) Instala los paquetes:  .\env\setup.ps1'
    Write-Host '  Si R ya está instalado, define RSCRIPT_BIN con la ruta a Rscript.exe.'
    exit 1
}

if ([System.IO.Path]::IsPathRooted($Config)) {
    $ConfigPath = $Config
} else {
    $ConfigPath = Join-Path $PSScriptRoot $Config
}
if (-not (Test-Path -LiteralPath $ConfigPath)) {
    Write-Host "No existe el archivo de configuración: $ConfigPath" -ForegroundColor Red
    exit 1
}

$steps = @(
    @{ Label = '1/2 Preprocesamiento'; Script = 'R/01_preprocess.R' },
    @{ Label = '2/2 Anotación';        Script = 'R/02_annotate.R' }
)

Write-Host ">> R:      $Rscript"
Write-Host ">> Config: $ConfigPath"

$global:LASTEXITCODE = 0
foreach ($step in $steps) {
    $scriptPath = Join-Path $PSScriptRoot $step.Script
    Write-Host ">> $($step.Label)"
    & $Rscript $scriptPath $ConfigPath
    if ($LASTEXITCODE -ne 0) {
        Write-Host ">> Falló $($step.Script) (código $LASTEXITCODE)" -ForegroundColor Red
        exit $LASTEXITCODE
    }
}

Write-Host '>> Hecho. Resultados en results\'
exit 0
