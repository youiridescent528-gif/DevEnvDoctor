#!/usr/bin/env pwsh
# DevEnvDoctor - Windows Development Environment Doctor
# Usage: .\scripts\devenv.ps1 <command> [-Distro <name>] [-OutputDir <path>] [--json-only] [--md-only] [-NoColor]

# Empty param block: ps2exe bypass - all args parsed manually from $args
param()

$ErrorActionPreference = 'Stop'

# ---- Manual argument parsing (ps2exe-safe, position-independent) ----
$Command = 'check'
$Distro = 'Ubuntu'
$OutputDir = ''
$JsonOnly = $false
$MdOnly = $false
$NoColor = $false
$Yes = $false
$NonInteractive = $false
$QuietMode = $false

$i = 0
while ($i -lt $args.Length) {
    $a = $args[$i]
    switch -regex ($a) {
        '^-{1,2}(y|yes)$'            { $Yes = $true }
        '^-{1,2}(q|quiet)$'          { $QuietMode = $true }
        '^-{1,2}(non-interactive)$'  { $NonInteractive = $true }
        '^-{1,2}(no-color|nocolor)$' { $NoColor = $true }
        '^-{1,2}(json-only|jsononly)$'   { $JsonOnly = $true }
        '^-{1,2}(md-only|mdonly)$'   { $MdOnly = $true }
        '^-{1,2}(d|distro)$' {
            $i++
            if ($i -lt $args.Length) { $Distro = $args[$i] }
        }
        '^-{1,2}(o|output-dir|outputdir)$' {
            $i++
            if ($i -lt $args.Length) { $OutputDir = $args[$i] }
        }
        '^-{1,2}(h|help)$' {
            $Command = 'help'
        }
        default {
            # Positional arg: command name (check, fix, doctor, report, preset)
            if ($a -match '^(check|fix|doctor|report|preset)$') {
                $Command = $Matches[1]
            }
        }
    }
    $i++
}
# ---- End manual arg parsing ----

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
if ($QuietMode) { $Script:Quiet = $true }

# Dispatch
$exitCode = 0
switch ($Command) {
    'check' {
        $r = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -JsonOnly:$JsonOnly -MdOnly:$MdOnly -Quiet:$QuietMode
        if ($r -and $r.Summary -eq 'FAIL') { $exitCode = 1 }
    }
    'fix' {
        Invoke-DevEnvFix -Distro $Distro -OutputDir $OutputDir -Quiet:$QuietMode
        $r = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -JsonOnly:$true -MdOnly:$true -Quiet:$QuietMode
        if ($r -and $r.Summary -eq 'FAIL') { $exitCode = 1 }
    }
    'report' {
        Invoke-DevEnvReport -Distro $Distro -OutputDir $OutputDir -JsonOnly:$JsonOnly -MdOnly:$MdOnly -Quiet:$QuietMode
        $rp = Join-Path $OutputDir 'report.json'
        if (Test-Path $rp) {
            $d = Get-Content $rp -Raw | ConvertFrom-Json
            if ($d.summary -eq 'FAIL') { $exitCode = 1 }
        }
    }
    'preset' {
        Invoke-DevEnvPreset -Distro $Distro -ProjectRoot $ProjectRoot -OutputDir $OutputDir -Force -Quiet:$QuietMode
    }
    'doctor' {
        $result = Invoke-DevEnvDoctor -Distro $Distro -OutputDir $OutputDir -Yes:$Yes -NonInteractive:$NonInteractive -Quiet:$QuietMode
        if ($result -and $result.Summary -eq 'FAIL') { $exitCode = 1 } else { $exitCode = 0 }
    }
    'help' {
        Write-Host @"
Usage: devenv.exe <command> [options]

Commands:
  check        Run environment diagnostics
  fix          Install missing packages in WSL
  doctor       One-click setup (check + fix + recheck)
  report       Generate report from cached data
  preset       Generate CMakePresets.json

Options:
  -y, --yes               Auto-confirm fix (skip prompt)
  -q, --quiet             Suppress intermediate output
  --non-interactive       No prompts (CI mode)
  --no-color              Disable colored output
  --json-only             Output JSON report only
  --md-only               Output Markdown report only
  -d, --distro <name>     WSL distro name (default: Ubuntu)
  -o, --output-dir <path> Report output directory
  -h, --help              Show this help
"@
    }
}
exit $exitCode
