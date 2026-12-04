#requires -Version 7
<#
.SYNOPSIS
  Compila e instala Faro en %LOCALAPPDATA%\faro\bin, lo añade al PATH, lo arranca con Windows
  e integra los agentes indicados.
.EXAMPLE
  ./install.ps1                 # todo, con Claude Code
  ./install.ps1 -Agents @()     # solo Faro, sin integrar ningún agente
  ./install.ps1 -Uninstall
#>
param(
    [string[]]$Agents = @('claude'),
    [switch]$NoAutostart,
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$bin = Join-Path $env:LOCALAPPDATA 'faro\bin'
$faro = Join-Path $bin 'faro.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

function Stop-Faro {
    if (Test-Path $faro) { & $faro stop *> $null }
    Start-Sleep -Milliseconds 500
    Get-Process FaroDaemon -ErrorAction SilentlyContinue | Stop-Process -Force
}

if ($Uninstall) {
    Stop-Faro
    foreach ($a in @('claude')) { & (Join-Path $repo "agents\$a\install-$a.ps1") -Bin $bin -Uninstall }
    Remove-ItemProperty $runKey -Name 'Faro' -ErrorAction SilentlyContinue
    $p = [Environment]::GetEnvironmentVariable('Path', 'User')
    [Environment]::SetEnvironmentVariable('Path', (($p -split ';') | Where-Object { $_ -and $_ -ne $bin }) -join ';', 'User')
    Remove-Item -Recurse -Force $bin -ErrorAction SilentlyContinue
    Write-Host "Faro desinstalado. Historial y secretos pendientes siguen en $env:LOCALAPPDATA\faro (bórralo si quieres)."
    return
}

Write-Host "Compilando..."
Stop-Faro
dotnet publish (Join-Path $repo 'src\Faro.Cli\Faro.Cli.csproj') -c Release -o $bin --nologo -v q
if ($LASTEXITCODE) { throw 'falló la compilación de faro' }
dotnet publish (Join-Path $repo 'src\Faro.Daemon\Faro.Daemon.csproj') -c Release -o $bin --nologo -v q
if ($LASTEXITCODE) { throw 'falló la compilación de FaroDaemon' }
Write-Host "  binarios -> $bin"

$userPath = [Environment]::GetEnvironmentVariable('Path', 'User') ?? ''
if (($userPath -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $bin).TrimStart(';'), 'User')
    Write-Host "  PATH de usuario actualizado (abre terminales nuevas para verlo)"
}

if (-not $NoAutostart) {
    Set-ItemProperty $runKey -Name 'Faro' -Value "`"$(Join-Path $bin 'FaroDaemon.exe')`""
    Write-Host "  arranque con Windows activado"
}

foreach ($a in $Agents) {
    $script = Join-Path $repo "agents\$a\install-$a.ps1"
    if (-not (Test-Path $script)) { Write-Warning "no hay integración para el agente '$a'"; continue }
    Write-Host "Integrando $a..."
    & $script -Bin $bin
}

& $faro start | Out-Null
& $faro notify --level green --title 'Faro instalado' --body "Avisos y secretos listos. Historial: Ctrl+Alt+F o clic en el faro de la bandeja." | Out-Null
Write-Host "Listo."
