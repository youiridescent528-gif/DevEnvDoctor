#!/usr/bin/env pwsh
# DevEnvDoctor - Windows Development Environment Doctor
# Usage: .\scripts\devenv.ps1 <command> [-Distro <name>] [-OutputDir <path>] [--json-only] [--md-only] [-NoColor]

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('check', 'fix', 'report', 'preset', 'doctor')]
    [string]$Command = 'check',

    [Parameter()]
    [string]$Distro = 'Ubuntu',

    [Parameter()]
    [string]$OutputDir = '',

    [Parameter()]
    [switch]$JsonOnly,

    [Parameter()]
    [switch]$MdOnly,

    [Parameter()]
    [switch]$NoColor,

    [Parameter()]
    [switch]$Yes,

    [Parameter()]
    [switch]$NonInteractive,

    [Parameter()]
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

# Resolve project root (scripts/ is one level down)
$ProjectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$ScriptsDir  = Join-Path $ProjectRoot 'scripts'
$ReportsDir  = Join-Path $ProjectRoot 'reports'
$ModulePath  = Join-Path $ProjectRoot 'src\DevEnvDoctor.psm1'

# Import module
if (-not (Test-Path $ModulePath)) {
    Write-Error "Module not found: $ModulePath"
    exit 1
}
Import-Module $ModulePath -Force

# Set defaults
if (-not $OutputDir) { $OutputDir = $ReportsDir }
if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }

# Apply NoColor / Quiet
if ($NoColor) { $Script:NoColor = $true }
if ($Quiet) { $Script:Quiet = $true }

# Dispatch
$exitCode = 0
switch ($Command) {
    'check' {
        Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -JsonOnly:$JsonOnly -MdOnly:$MdOnly -Quiet:$Quiet
    }
    'fix' {
        Invoke-DevEnvFix -Distro $Distro -OutputDir $OutputDir -Quiet:$Quiet
    }
    'report' {
        Invoke-DevEnvReport -Distro $Distro -OutputDir $OutputDir -JsonOnly:$JsonOnly -MdOnly:$MdOnly -Quiet:$Quiet
    }
    'preset' {
        Invoke-DevEnvPreset -Distro $Distro -ProjectRoot $ProjectRoot -OutputDir $OutputDir -Force -Quiet:$Quiet
    }
    'doctor' {
        $result = Invoke-DevEnvDoctor -Distro $Distro -OutputDir $OutputDir -Yes:$Yes -NonInteractive:$NonInteractive -Quiet:$Quiet
        if ($result -and $result.Summary -eq 'OK') { $exitCode = 0 } else { $exitCode = 1 }
    }
}
exit $exitCode
