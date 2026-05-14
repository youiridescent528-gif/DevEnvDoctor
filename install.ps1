#!/usr/bin/env pwsh
# DevEnvDoctor Installer
# Usage: powershell -ExecutionPolicy Bypass -File install.ps1
# One-command setup: run diagnostics + auto-fix + generate report

[CmdletBinding()]
param(
    [Parameter()]
    [string]$Distro = 'Ubuntu',

    [Parameter()]
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  DevEnvDoctor - One-Click Environment Setup" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# Resolve project root (install.ps1 is at the root)
$ProjectRoot = Split-Path -Parent $PSCommandPath
$ScriptPath  = Join-Path $ProjectRoot 'scripts\devenv.ps1'

if (-not (Test-Path $ScriptPath)) {
    Write-Error "Script not found: $ScriptPath"
    Write-Host "Make sure install.ps1 is in the DevEnvDoctor project root." -ForegroundColor Yellow
    exit 1
}

Write-Host "Starting DevEnvDoctor in doctor mode..." -ForegroundColor Cyan
Write-Host "  Distro: $Distro" -ForegroundColor Gray
Write-Host ""

# Delegate to doctor mode
& $ScriptPath doctor -Distro $Distro -Yes:$Yes

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  DevEnvDoctor setup complete!" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
