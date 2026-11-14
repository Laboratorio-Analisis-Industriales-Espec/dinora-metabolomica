#Requires -Version 5.1
<#
.SYNOPSIS
    Instala el entorno de R del pipeline en Windows (o macOS/Linux con
    PowerShell 7).

.DESCRIPTION
    Instala los paquetes de R/Bioconductor con el R del sistema. En Windows
    esta es la única vía: bioconda no publica xcms ni mzR para win-64, así que
    env/environment.yml (micromamba) solo funciona en Linux/macOS.

    Requisitos previos:
      - R >= 4.4     https://cran.r-project.org/bin/windows/base/
      - Rtools       https://cran.r-project.org/bin/windows/Rtools/
        (solo si algún paquete debe compilarse desde fuente)

.PARAMETER BiocVersion
    Versión de Bioconductor a fijar ("auto" = la acorde al R instalado).
    Para replicar el entorno verificado del README: R 4.4 + "3.20".

.PARAMETER Force
    Reinstala también los paquetes que ya están presentes.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File env\setup.ps1

.EXAMPLE
    .\env\setup.ps1 -BiocVersion 3.20
#>
[CmdletBinding()]
param(
    [string]$BiocVersion = 'auto',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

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

$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

$Rscript = Get-RscriptPath
if (-not $Rscript) {
    Write-Host 'No encuentro Rscript. Instala R primero:' -ForegroundColor Red
    Write-Host '  winget install --id RProject.R -e'
    Write-Host '  https://cran.r-project.org/bin/windows/base/'
    Write-Host 'Después vuelve a ejecutar este script (puede que haya que abrir'
    Write-Host 'una consola nueva para que el PATH se actualice).'
    exit 1
}

$installer = Join-Path $PSScriptRoot 'install_packages.R'
$installArgs = @($installer, $BiocVersion)
if ($Force) { $installArgs += '--force' }

Write-Host ">> R: $Rscript"
Write-Host ">> Instalando paquetes (puede tardar 15-30 min la primera vez)..."
Write-Host ''

& $Rscript @installArgs
if ($LASTEXITCODE -ne 0) {
    Write-Host ">> La instalación falló (código $LASTEXITCODE)" -ForegroundColor Red
    exit $LASTEXITCODE
}

Write-Host ''
Write-Host '>> Entorno listo. Para ejecutar el pipeline:'
Write-Host '     .\run.ps1'
Write-Host '     .\run.bat              (equivale a lo anterior)'
Write-Host '     .\run.ps1 config\otro.yml'
exit 0
