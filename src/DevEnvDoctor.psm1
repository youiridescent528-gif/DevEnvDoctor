# DevEnvDoctor.psm1
# PowerShell module: diagnostics, fix, reporting, CMakePreset generation for WSL dev environments

#region ---- Script-scoped state ----
$Script:NoColor = $false
#endregion

#region ---- Color / output utilities ----

function Write-Status {
    [CmdletBinding()]
    param(
        [string]$Text,
        [ValidateSet('OK', 'WARN', 'FAIL', 'INFO', 'HEADER')]
        [string]$Level = 'INFO'
    )
    if ($Script:NoColor) {
        $prefix = switch ($Level) {
            'OK'     { '[OK]' }
            'WARN'   { '[WARN]' }
            'FAIL'   { '[FAIL]' }
            'INFO'   { '[INFO]' }
            'HEADER' { '' }
        }
        $msg = if ($Level -eq 'HEADER') { "`n=== $Text ===" } else { "$prefix $Text" }
        Write-Host $msg
        return
    }
    $color = switch ($Level) {
        'OK'     { 'Green' }
        'WARN'   { 'Yellow' }
        'FAIL'   { 'Red' }
        'INFO'   { 'Cyan' }
        'HEADER' { 'Magenta' }
    }
    if ($Level -eq 'HEADER') {
        Write-Host "`n=== $Text ===" -ForegroundColor $color
    } else {
        Write-Host $Text -ForegroundColor $color
    }
}

function Write-StatusOK   { Write-Status @args -Level OK }
function Write-StatusWarn { Write-Status @args -Level WARN }
function Write-StatusFail { Write-Status @args -Level FAIL }
function Write-StatusInfo { Write-Status @args -Level INFO }
function Write-Header    { Write-Status @args -Level HEADER }

#endregion

#region ---- WSL invocation ----

function Invoke-WslBash {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Distro,
        [Parameter(Mandatory)]
        [string]$Command,
        [int]$TimeoutSeconds = 120
    )

    # Base64-encode to bypass all quoting issues
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Command))

    # Bash: decode -> write temp script -> execute -> capture exit -> clean up
    $bashCmd = "echo $encoded | base64 -d > /tmp/_dd.sh && chmod +x /tmp/_dd.sh && /tmp/_dd.sh; ec=`$?; rm -f /tmp/_dd.sh; exit `$ec"

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'wsl.exe'
    $psi.Arguments = "-d `"$Distro`" -- bash -c `"$bashCmd`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi

    try {
        $null = $p.Start()

        # Read both streams concurrently to avoid deadlock
        $stdoutTask = $p.StandardOutput.ReadToEndAsync()
        $stderrTask = $p.StandardError.ReadToEndAsync()

        if ($p.WaitForExit($TimeoutSeconds * 1000)) {
            $stdout = $stdoutTask.GetAwaiter().GetResult()
            $stderr = $stderrTask.GetAwaiter().GetResult()
            $exitCode = $p.ExitCode
        } else {
            $p.Kill()
            throw "WSL command timed out after ${TimeoutSeconds}s"
        }
    } catch {
        return @{ ExitCode = -1; Stdout = ''; Stderr = "Error: $_" }
    } finally {
        $p.Dispose()
    }

    return @{
        ExitCode = $exitCode
        Stdout   = ($stdout -replace '\r\n?', "`n").TrimEnd()
        Stderr   = ($stderr -replace '\r\n?', "`n").TrimEnd()
    }
}

#endregion

#region ---- Windows-side checks ----

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-WindowsChecks {
    $result = @{}

    # PowerShell version
    $psVer = $PSVersionTable.PSVersion
    $result.PowerShell = @{
        Version = $psVer.ToString()
        AtLeast7 = $psVer.Major -ge 7
    }

    # Admin
    $result.IsAdmin = Test-Admin

    # wsl.exe existence
    $wslCmd = Get-Command 'wsl.exe' -ErrorAction SilentlyContinue
    $result.WslExists = $null -ne $wslCmd

    if ($result.WslExists) {
        # wsl --version
        $wslVer = & wsl.exe --version 2>&1 | Out-String
        $result.WslVersion = $wslVer.Trim()

        # wsl -l -v
        $wslList = & wsl.exe -l -v 2>&1 | Out-String
        $result.WslDistroList = $wslList.Trim()
    } else {
        $result.WslVersion = $null
        $result.WslDistroList = $null
    }

    # Git (Windows)
    $gitVer = & git --version 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) {
        $result.Git = @{ Exists = $true; Version = $gitVer.Trim() }
    } else {
        $result.Git = @{ Exists = $false; Version = $null }
    }

    # CMake (Windows)
    $cmakeVer = & cmake --version 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) {
        $result.Cmake = @{ Exists = $true; Version = ($cmakeVer.Trim() -split "`n")[0] }
    } else {
        $result.Cmake = @{ Exists = $false; Version = $null }
    }

    return $result
}

#endregion

#region ---- WSL-side checks ----

function Get-WslChecks {
    param([string]$Distro)

    $result = @{
        Distro = $Distro
        Alive = $false
        DistroVersion = $null
        Tools = @{}
        ProbeRaw = $null
    }

    # Check if distro exists in wsl -l -v output
    $list = (& wsl.exe -l -v 2>&1 | Out-String).Trim()
    $distroExists = ($list -match [regex]::Escape($Distro))

    if (-not $distroExists) {
        $result.DistroVersion = "NOT_FOUND"
        return $result
    }

    # Read probe script and execute inline
    $probePath = Join-Path $PSScriptRoot '..\scripts\wsl_probe.sh'
    $probeContent = Get-Content $probePath -Raw -ErrorAction SilentlyContinue

    if (-not $probeContent) {
        $result.DistroVersion = "PROBE_MISSING"
        return $result
    }

    # Execute probe inline
    $probeResult = Invoke-WslBash -Distro $Distro -Command $probeContent

    if ($probeResult.ExitCode -ne 0 -or -not $probeResult.Stdout) {
        $result.DistroVersion = "PROBE_FAILED"
        $result.ProbeRaw = $probeResult.Stderr
        return $result
    }

    $result.Alive = $true
    $result.ProbeRaw = $probeResult.Stdout

    # Parse JSON
    try {
        $json = $probeResult.Stdout | ConvertFrom-Json -ErrorAction Stop
        $result.DistroVersion = $json.distroVersion
        $result.Tools = $json.tools
    } catch {
        $result.DistroVersion = "PARSE_ERROR"
    }

    return $result
}

#endregion

#region ---- Advice generation ----

function New-Advice {
    param($WinChecks, $WslChecks)

    $list = [System.Collections.ArrayList]@()

    # Windows
    if (-not $WinChecks.WslExists) {
        $null = $list.Add("WSL is not installed. Run 'wsl --install' from an admin PowerShell and reboot.")
    }
    if (-not $WinChecks.PowerShell.AtLeast7) {
        $null = $list.Add("PowerShell $($WinChecks.PowerShell.Version) is below 7.0. Upgrade to PowerShell 7+ for full support.")
    }
    if (-not $WinChecks.IsAdmin) {
        $null = $list.Add("Not running as administrator. Some operations (e.g., WSL install) may require elevated privileges.")
    }
    if (-not $WinChecks.Git.Exists) {
        $null = $list.Add("Git not found on Windows. Install from https://git-scm.com")
    }

    # WSL
    if ($WslChecks.DistroVersion -eq 'NOT_FOUND') {
        $null = $list.Add("WSL distro '$($WslChecks.Distro)' not found. Run 'wsl --install -d $($WslChecks.Distro)' or 'wsl --install' for default.")
    } elseif ($WslChecks.DistroVersion -eq 'PROBE_FAILED' -or -not $WslChecks.Alive) {
        $null = $list.Add("WSL distro '$($WslChecks.Distro)' exists but could not be started. Try 'wsl -d $($WslChecks.Distro)' manually to check state, or run 'wsl --shutdown' then retry.")
    } elseif ($WslChecks.Alive) {
        $missingTools = @()
        foreach ($t in ($WslChecks.Tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
            if (-not $WslChecks.Tools.$t.exists) {
                $missingTools += $t
            }
        }
        if ($missingTools.Count -gt 0) {
            $null = $list.Add("Tools missing in WSL: $($missingTools -join ', '). Run 'fix' command to auto-install: .\scripts\devenv.ps1 fix")
        }
    }

    # Deduplicate
    $unique = $list | Select-Object -Unique
    return @($unique)
}

#endregion

#region ---- Summary calculation ----

function Get-Summary {
    param($WinChecks, $WslChecks, $Advice)

    if (-not $WinChecks.WslExists -or $WslChecks.DistroVersion -eq 'NOT_FOUND') {
        return 'FAIL'
    }
    if ($WslChecks.DistroVersion -eq 'PROBE_FAILED' -or -not $WslChecks.Alive) {
        return 'FAIL'
    }
    if (-not $WinChecks.PowerShell.AtLeast7 -or -not $WinChecks.IsAdmin -or -not $WinChecks.Git.Exists) {
        return 'WARN'
    }
    # Check for missing WSL tools
    foreach ($t in ($WslChecks.Tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
        if (-not $WslChecks.Tools.$t.exists) {
            return 'WARN'
        }
    }
    return 'OK'
}

#endregion

#region ---- Report generation ----

function New-JsonReport {
    param($WinChecks, $WslChecks, $Advice, $Summary, $OutputPath)

    $report = @{
        timestamp      = (Get-Date).ToString('o')
        summary        = $Summary
        distro         = $WslChecks.Distro
        windows        = @{
            powershell  = @{ version = $WinChecks.PowerShell.Version; admin = $WinChecks.IsAdmin }
            wsl         = @{ exists = $WinChecks.WslExists; version = $WinChecks.WslVersion; distros = $WinChecks.WslDistroList }
            git         = $WinChecks.Git
            cmake       = $WinChecks.Cmake
        }
        wsl = @{
            alive          = $WslChecks.Alive
            distroVersion  = $WslChecks.DistroVersion
            tools          = $WslChecks.Tools
        }
        advice = @($Advice)
    }

    $json = $report | ConvertTo-Json -Depth 10
    Set-Content -Path $OutputPath -Value $json -Encoding UTF8
    return $json
}

function New-MarkdownReport {
    param($WinChecks, $WslChecks, $Advice, $Summary, $OutputPath)

    $sb = New-Object System.Text.StringBuilder

    $null = $sb.AppendLine("# DevEnvDoctor Report")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("**Generated:** $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $null = $sb.AppendLine("**Distro:** $($WslChecks.Distro)")
    $null = $sb.AppendLine("**Summary:** $Summary")
    $null = $sb.AppendLine()

    # ---- Windows
    $null = $sb.AppendLine("---")
    $null = $sb.AppendLine("## Windows Environment")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("| Check | Status |")
    $null = $sb.AppendLine("|-------|--------|")
    $null = $sb.AppendLine("| PowerShell 7+ | $(if($WinChecks.PowerShell.AtLeast7){'[OK]'}else{'[WARN]'}) $($WinChecks.PowerShell.Version) |")
    $null = $sb.AppendLine("| Administrator | $(if($WinChecks.IsAdmin){'[OK]'}else{'[WARN]'}) $(if($WinChecks.IsAdmin){'Yes'}else{'No'}) |")
    $null = $sb.AppendLine("| WSL Installed | $(if($WinChecks.WslExists){'[OK]'}else{'[FAIL]'}) $(if($WinChecks.WslVersion){$WinChecks.WslVersion.Split("`n")[0]}else{'Not found'}) |")
    $null = $sb.AppendLine("| Git | $(if($WinChecks.Git.Exists){'[OK]'}else{'[WARN]'}) $(if($WinChecks.Git.Exists){$WinChecks.Git.Version}else{'Not found'}) |")
    $null = $sb.AppendLine("| CMake (Windows) | $(if($WinChecks.Cmake.Exists){'[OK]'}else{'[WARN]'}) $(if($WinChecks.Cmake.Exists){$WinChecks.Cmake.Version}else{'Not found'}) |")
    $null = $sb.AppendLine()

    # ---- WSL
    $null = $sb.AppendLine("---")
    $null = $sb.AppendLine("## WSL Environment ($($WslChecks.Distro))")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("| Check | Status |")
    $null = $sb.AppendLine("|-------|--------|")
    $null = $sb.AppendLine("| Distro State | $(if($WslChecks.Alive){'[OK] Running'}else{'[FAIL] Unavailable'}) |")
    $null = $sb.AppendLine("| Distro Version | $($WslChecks.DistroVersion) |")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("### Tools")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("| Tool | Status |")
    $null = $sb.AppendLine("|------|--------|")
    foreach ($t in ($WslChecks.Tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
        $info = $WslChecks.Tools.$t
        if ($info.exists) {
            $null = $sb.AppendLine("| $t | [OK] $($info.version) |")
        } else {
            $null = $sb.AppendLine("| $t | [FAIL] Not found |")
        }
    }
    $null = $sb.AppendLine()

    # ---- Advice
    if ($Advice.Count -gt 0) {
        $null = $sb.AppendLine("---")
        $null = $sb.AppendLine("## Advice")
        $null = $sb.AppendLine()
        foreach ($a in $Advice) {
            $null = $sb.AppendLine("- $a")
        }
        $null = $sb.AppendLine()
    }

    $md = $sb.ToString()
    Set-Content -Path $OutputPath -Value $md -Encoding UTF8
    return $md
}

#endregion

#region ---- CMakePresets generation ----

function New-CMakePresets {
    param(
        [string]$Distro,
        [string]$ProjectRoot,
        [string]$OutputDir,
        [switch]$Force
    )

    # Run WSL probe to detect compiler / generator
    $probePath = Join-Path $ProjectRoot 'scripts\wsl_probe.sh'
    $probeContent = Get-Content $probePath -Raw -ErrorAction Stop
    $result = Invoke-WslBash -Distro $Distro -Command $probeContent

    if ($result.ExitCode -ne 0) {
        Write-StatusFail "WSL probe failed: $($result.Stderr)"
        return $null
    }

    $json = $result.Stdout | ConvertFrom-Json -ErrorAction Stop
    $tools = $json.tools

    # Generator: Ninja > Unix Makefiles
    $generator = if ($tools.ninja.exists) { 'Ninja' } else { 'Unix Makefiles' }

    # Compiler: clang > gcc
    if ($tools.'clang++'.exists) {
        $cCompiler   = 'clang'
        $cxxCompiler = 'clang++'
    } elseif ($tools.'g++'.exists) {
        $cCompiler   = 'gcc'
        $cxxCompiler = 'g++'
    } else {
        $cCompiler   = ''
        $cxxCompiler = ''
    }

    $presets = @{
        version = 6
        configurePresets = @(
            @{
                name        = 'debug'
                displayName = 'Debug'
                generator   = $generator
                binaryDir   = '${sourceDir}/out/build/debug'
                cacheVariables = @{
                    CMAKE_BUILD_TYPE = 'Debug'
                }
            },
            @{
                name        = 'release'
                displayName = 'Release'
                generator   = $generator
                binaryDir   = '${sourceDir}/out/build/release'
                cacheVariables = @{
                    CMAKE_BUILD_TYPE = 'Release'
                }
            }
        )
    }

    # Add compiler if detected
    if ($cCompiler) {
        $presets.configurePresets[0].cacheVariables.CMAKE_C_COMPILER   = $cCompiler
        $presets.configurePresets[0].cacheVariables.CMAKE_CXX_COMPILER = $cxxCompiler
        $presets.configurePresets[1].cacheVariables.CMAKE_C_COMPILER   = $cCompiler
        $presets.configurePresets[1].cacheVariables.CMAKE_CXX_COMPILER = $cxxCompiler
    }

    $presetJson = $presets | ConvertTo-Json -Depth 10

    # Write to project root
    $outPath = Join-Path $ProjectRoot 'CMakePresets.json'
    Set-Content -Path $outPath -Value $presetJson -Encoding UTF8

    # Build summary
    $summary = @{
        path      = $outPath
        generator = $generator
        compiler  = if ($cCompiler) { "$cCompiler / $cxxCompiler" } else { 'none detected' }
        presets   = @($presets.configurePresets | ForEach-Object { $_.name })
    }

    # Also copy to reports dir
    if (Test-Path $OutputDir) {
        $reportCopy = Join-Path $OutputDir 'CMakePresets.generated.json'
        Set-Content -Path $reportCopy -Value $presetJson -Encoding UTF8
    }

    Write-StatusOK "CMakePresets.json generated at $outPath"
    Write-StatusInfo "  Generator: $generator"
    Write-StatusInfo "  Compiler:  $cCompiler / $cxxCompiler"
    Write-StatusInfo "  Presets:   $($summary.presets -join ', ')"

    return $summary
}

#endregion

#region ---- Public entry points ----

function Invoke-DevEnvCheck {
    [CmdletBinding()]
    param(
        [string]$Distro = 'Ubuntu',
        [string]$OutputDir,
        [switch]$JsonOnly,
        [switch]$MdOnly
    )

    Write-Header "DevEnvDoctor - Environment Check"
    Write-StatusInfo "Target WSL distro: $Distro"

    # Phase 1: Windows checks
    Write-StatusInfo 'Checking Windows environment...'
    $win = Get-WindowsChecks

    # Phase 2: WSL checks
    Write-StatusInfo "Checking WSL ($Distro)..."
    $wsl = Get-WslChecks -Distro $Distro

    # Phase 3: Advice
    $advice = New-Advice -WinChecks $win -WslChecks $wsl
    $summary = Get-Summary -WinChecks $win -WslChecks $wsl -Advice $advice

    # Phase 4: Console output
    Write-Header 'Results'
    Write-Status "Summary: $summary" -Level $summary

    if (-not $MdOnly) {
        New-JsonReport -WinChecks $win -WslChecks $wsl -Advice $advice -Summary $summary -OutputPath "$OutputDir\report.json"
        Write-StatusOK "JSON report -> $OutputDir\report.json"
    }
    if (-not $JsonOnly) {
        New-MarkdownReport -WinChecks $win -WslChecks $wsl -Advice $advice -Summary $summary -OutputPath "$OutputDir\report.md"
        Write-StatusOK "Markdown report -> $OutputDir\report.md"
    }

    return @{
        Summary = $summary
        WinChecks = $win
        WslChecks = $wsl
        Advice = $advice
    }
}

function Invoke-DevEnvFix {
    [CmdletBinding()]
    param(
        [string]$Distro = 'Ubuntu',
        [string]$OutputDir
    )

    Write-Header "DevEnvDoctor - Fix mode"
    Write-StatusWarn "Fix mode will install missing packages in WSL ($Distro)"

    # First run check
    $checkResult = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -MdOnly

    $tools = $checkResult.WslChecks.Tools
    if (-not $tools -or $tools.PSObject.Properties.Count -eq 0) {
        Write-StatusFail 'No tool data from WSL probe. Cannot continue fix.'
        return
    }

    # Map tool names to apt packages
    $aptMap = @{
        'g++'     = 'g++'
        'clang++' = 'clang'
        'cmake'   = 'cmake'
        'make'    = 'make'
        'ninja'   = 'ninja-build'
        'java'    = 'default-jre'
        'javac'   = 'default-jdk'
        'python3' = 'python3'
    }

    $missing = @()
    foreach ($t in ($tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
        if (-not $tools.$t.exists -and $aptMap.ContainsKey($t)) {
            $missing += $aptMap[$t]
        }
    }

    if ($missing.Count -eq 0) {
        Write-StatusOK 'No missing packages to install.'
        return
    }

    # Deduplicate
    $missing = $missing | Select-Object -Unique
    Write-StatusWarn "Packages to install: $($missing -join ', ')"

    # Step 1: apt update
    Write-StatusInfo 'Running apt update...'
    $update = Invoke-WslBash -Distro $Distro -Command 'sudo apt update' -TimeoutSeconds 180
    if ($update.ExitCode -ne 0) {
        Write-StatusFail "apt update failed. Stderr: $($update.Stderr)"
        $errMsg = $update.Stderr -replace "`n", '; '
        Write-StatusFail "Reason: $errMsg"
        return
    }
    Write-StatusOK 'apt update completed.'

    # Step 2: apt install
    $packages = $missing -join ' '
    Write-StatusInfo "Installing: $packages"
    $install = Invoke-WslBash -Distro $Distro -Command "sudo apt install -y $packages" -TimeoutSeconds 300
    if ($install.ExitCode -ne 0) {
        Write-StatusFail "apt install failed. Exit code: $($install.ExitCode)"
        $errMsg = $install.Stderr -replace "`n", '; '
        Write-StatusFail "Stderr: $errMsg"
        return
    }
    Write-StatusOK 'Packages installed.'

    # Re-check to update report
    Write-Header 'Re-checking after fix...'
    $checkResult = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir
    Write-StatusOK "Fix complete. Summary: $($checkResult.Summary)"
}

function Invoke-DevEnvReport {
    [CmdletBinding()]
    param(
        [string]$Distro = 'Ubuntu',
        [string]$OutputDir,
        [switch]$JsonOnly,
        [switch]$MdOnly
    )

    Write-Header "DevEnvDoctor - Report generation"
    Write-StatusInfo "Output directory: $OutputDir"

    # If existing report.json, regenerate both formats
    $existing = Join-Path $OutputDir 'report.json'
    if (Test-Path $existing) {
        Write-StatusInfo 'Reusing cached check data...'
        $data = Get-Content $existing -Raw | ConvertFrom-Json
        if (-not $MdOnly) {
            Write-StatusOK "JSON report already exists: $existing"
        }
        if (-not $JsonOnly) {
            New-MarkdownReport -WinChecks $data.windows -WslChecks $data.wsl -Advice @($data.advice) -Summary $data.summary -OutputPath "$OutputDir\report.md"
            Write-StatusOK "Markdown report -> $OutputDir\report.md"
        }
    } else {
        Write-StatusInfo 'No cached report found; running check first...'
        Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -JsonOnly:$JsonOnly -MdOnly:$MdOnly
    }
}

function Invoke-DevEnvPreset {
    [CmdletBinding()]
    param(
        [string]$Distro = 'Ubuntu',
        [string]$ProjectRoot,
        [string]$OutputDir,
        [switch]$Force
    )

    Write-Header "DevEnvDoctor - CMakePresets generation"
    $summary = New-CMakePresets -Distro $Distro -ProjectRoot $ProjectRoot -OutputDir $OutputDir -Force:$Force

    # Append preset info to report if exists
    $reportPath = Join-Path $OutputDir 'report.json'
    if (Test-Path $reportPath) {
        $report = Get-Content $reportPath -Raw | ConvertFrom-Json
        $report | Add-Member -NotePropertyName 'cmakePresets' -NotePropertyValue $summary -Force
        $report | ConvertTo-Json -Depth 10 | Set-Content -Path $reportPath -Encoding UTF8
    }
}

# Export public API
Export-ModuleMember -Function Invoke-DevEnvCheck, Invoke-DevEnvFix, Invoke-DevEnvReport, Invoke-DevEnvPreset
