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

#region ---- Process execution with UTF-8 encoding ----

function Execute-Process {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FileName,
        [Parameter(Mandatory)]
        [string]$Arguments,
        [int]$TimeoutSeconds = 120
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FileName
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi

    try {
        $null = $p.Start()

        $stdoutTask = $p.StandardOutput.ReadToEndAsync()
        $stderrTask = $p.StandardError.ReadToEndAsync()

        if ($p.WaitForExit($TimeoutSeconds * 1000)) {
            $stdout = $stdoutTask.GetAwaiter().GetResult()
            $stderr = $stderrTask.GetAwaiter().GetResult()
            $exitCode = $p.ExitCode
        } else {
            $p.Kill()
            return @{ ExitCode = -1; Stdout = ''; Stderr = "Process timed out after ${TimeoutSeconds}s" }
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

    # Write script to a Windows temp file, then execute inside WSL via /mnt/
    # This completely avoids all cmdline quoting issues
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Command))
    $tmpFile = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($tmpFile, $encoded)

        # Convert C:\path\to\file -> /mnt/c/path/to/file (WSL path)
        $driveLetter = $tmpFile.Substring(0, 1).ToLower()
        $wslPath = "/mnt/$driveLetter" + ($tmpFile.Substring(2) -replace '\\', '/')

        $result = Execute-Process -FileName 'cmd.exe' -Arguments "/c wsl.exe -d $Distro -- bash -c `"base64 -d $wslPath | bash`" 2>&1" -TimeoutSeconds $TimeoutSeconds
        return $result
    } catch {
        return @{ ExitCode = -1; Stdout = ''; Stderr = "Error: $_" }
    } finally {
        if (Test-Path $tmpFile) { Remove-Item $tmpFile -Force }
    }
}

function Invoke-WslCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Distro,
        [Parameter(Mandatory)]
        [string]$Command,
        [int]$TimeoutSeconds = 120
    )

    # For simple commands (no pipes/redirects), use direct bash -c
    $result = Execute-Process -FileName 'cmd.exe' -Arguments "/c wsl.exe -d $Distro -- bash -c `"$Command`" 2>&1" -TimeoutSeconds $TimeoutSeconds
    return $result
}

#endregion

#region ---- Windows-side checks ----

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-WslVersionClean {
    $result = Execute-Process -FileName 'wsl.exe' -Arguments '--version' -TimeoutSeconds 15
    $output = $result.Stdout
    # Strip null bytes from UTF-16 corruption, keep first line
    $output = $output -replace '\0', ''
    return ($output -split "`n")[0].Trim()
}

function Get-WslDistroListClean {
    $result = Execute-Process -FileName 'wsl.exe' -Arguments '-l -v' -TimeoutSeconds 15
    $output = $result.Stdout
    return ($output -replace '\0', '').Trim()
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
        $result.WslVersion = Get-WslVersionClean
        $result.WslDistroList = Get-WslDistroListClean
    } else {
        $result.WslVersion = $null
        $result.WslDistroList = $null
    }

    # Git (Windows)
    $gitCmd = Get-Command 'git' -ErrorAction SilentlyContinue
    if ($gitCmd) {
        $gitVer = & git --version 2>&1 | Out-String
        $result.Git = @{ Exists = $true; Version = $gitVer.Trim() }
    } else {
        $result.Git = @{ Exists = $false; Version = $null }
    }

    # CMake (Windows)
    $cmakeCmd = Get-Command 'cmake' -ErrorAction SilentlyContinue
    if ($cmakeCmd) {
        $cmakeVer = & cmake --version 2>&1 | Out-String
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
        Proxies = @{}
        ProbeRaw = $null
    }

    # Check if distro exists in wsl -l -v output (UTF-8 safe)
    $list = Get-WslDistroListClean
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

    # Strip anything before the first { (WSL init messages mixed into output)
    $jsonText = $probeResult.Stdout
    $jsonStart = $jsonText.IndexOf('{')
    if ($jsonStart -ge 0) {
        $jsonText = $jsonText.Substring($jsonStart)
    }

    # Parse JSON
    try {
        $json = $jsonText | ConvertFrom-Json -ErrorAction Stop
        $result.DistroVersion = $json.distroVersion
        $result.Tools = $json.tools
    } catch {
        $result.DistroVersion = "PARSE_ERROR"
    }

    # ---- Proxy detection ----
    $proxyResult = Invoke-WslBash -Distro $Distro -Command 'echo "http_proxy=${http_proxy:-}"; echo "https_proxy=${https_proxy:-}"; echo "all_proxy=${all_proxy:-}"; echo "no_proxy=${no_proxy:-}"'
    if ($proxyResult.ExitCode -eq 0) {
        $proxyInfo = @{}
        foreach ($line in ($proxyResult.Stdout -split "`n")) {
            if ($line -match '^(\w+)=(.*)$') {
                $proxyInfo[$Matches[1]] = $Matches[2]
            }
        }
        $result.Proxies = $proxyInfo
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

    # ---- Proxy advice ----
    $proxies = $WslChecks.Proxies
    if ($proxies -and $proxies.Count -gt 0) {
        $hasLocalhostProxy = $false
        $proxyVars = @()
        foreach ($key in $proxies.Keys) {
            $val = $proxies[$key]
            if ($val -match '127\.0\.0\.1|localhost') {
                $hasLocalhostProxy = $true
                $proxyVars += "$key=$val"
            }
        }
        if ($hasLocalhostProxy) {
            $null = $list.Add("WSL NAT mode does not support localhost proxy. Detected: $($proxyVars -join ', ').")
            $null = $list.Add("  Recommended for apt: sudo env -u http_proxy -u https_proxy -u all_proxy -u no_proxy apt update")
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

    # ---- Proxy
    $proxies = $WslChecks.Proxies
    if ($proxies -and $proxies.Count -gt 0 -and $proxies.Keys -contains 'http_proxy') {
        $null = $sb.AppendLine("### Proxy")
        $null = $sb.AppendLine()
        $null = $sb.AppendLine("| Variable | Value |")
        $null = $sb.AppendLine("|----------|-------|")
        foreach ($key in $proxies.Keys) {
            $null = $sb.AppendLine("| $key | $($proxies[$key]) |")
        }
        $null = $sb.AppendLine()
    }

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

    # Strip WSL init garbage before JSON
    $jsonText = $result.Stdout
    $jsonStart = $jsonText.IndexOf('{')
    if ($jsonStart -ge 0) { $jsonText = $jsonText.Substring($jsonStart) }

    $json = $jsonText | ConvertFrom-Json -ErrorAction Stop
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
        Write-StatusFail "No C++ compiler detected in WSL ($Distro). Run fix first: .\scripts\devenv.ps1 fix"
        return $null
    }

    # Build debug preset
    $debugPreset = @{
        name          = 'debug'
        displayName   = 'Debug'
        generator     = $generator
        binaryDir     = '${sourceDir}/out/build/debug'
        cacheVariables = @{
            CMAKE_BUILD_TYPE  = 'Debug'
            CMAKE_C_COMPILER  = $cCompiler
            CMAKE_CXX_COMPILER = $cxxCompiler
        }
    }

    # Build release preset
    $releasePreset = @{
        name          = 'release'
        displayName   = 'Release'
        generator     = $generator
        binaryDir     = '${sourceDir}/out/build/release'
        cacheVariables = @{
            CMAKE_BUILD_TYPE  = 'Release'
            CMAKE_C_COMPILER  = $cCompiler
            CMAKE_CXX_COMPILER = $cxxCompiler
        }
    }

    $presets = @{
        version = 6
        cmakeMinimumRequired = @{
            major = 3
            minor = 21
        }
        configurePresets = @($debugPreset, $releasePreset)
    }

    $presetJson = $presets | ConvertTo-Json -Depth 10

    # Write to project root
    $outPath = Join-Path $ProjectRoot 'CMakePresets.json'
    Set-Content -Path $outPath -Value $presetJson -Encoding UTF8

    # Build summary
    $summary = @{
        path      = $outPath
        generator = $generator
        compiler  = "$cCompiler / $cxxCompiler"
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

    $missing = $missing | Select-Object -Unique
    if ($missing.Count -eq 0) {
        Write-StatusOK 'No missing packages to install.'
        return
    }

    Write-StatusWarn "Packages to install: $($missing -join ', ')"

    # ---- Sudo check ----
    Write-StatusInfo 'Checking sudo access (no password required)...'
    $sudoCheck = Invoke-WslCommand -Distro $Distro -Command 'sudo -n true 2>&1' -TimeoutSeconds 15
    if ($sudoCheck.ExitCode -ne 0) {
        Write-StatusFail 'Sudo password required.'
        Write-Host ''
        Write-Host 'Please run:' -ForegroundColor Yellow
        Write-Host "  wsl -d $Distro" -ForegroundColor Cyan
        Write-Host '  sudo -v' -ForegroundColor Cyan
        Write-Host ''
        Write-Host 'Then rerun:' -ForegroundColor Yellow
        Write-Host "  powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 fix -Distro $Distro" -ForegroundColor Cyan
        return
    }
    Write-StatusOK 'sudo access confirmed.'

    # ---- Proxy detection & unset for apt ----
    $proxies = $checkResult.WslChecks.Proxies
    $hasLocalhostProxy = $false
    if ($proxies -and $proxies.Count -gt 0) {
        foreach ($key in $proxies.Keys) {
            $val = $proxies[$key]
            if ($val -match '127\.0\.0\.1|localhost') {
                $hasLocalhostProxy = $true
            }
        }
    }

    # Build apt command with proxy unset if needed
    $envUnset = ''
    $proxyEnvVars = @('http_proxy', 'https_proxy', 'all_proxy', 'no_proxy')
    if ($hasLocalhostProxy) {
        Write-StatusWarn 'localhost proxy detected. Temporarily disabling for apt...'
        $unsetParts = $proxyEnvVars | ForEach-Object { "-u $_" }
        $envUnset = "env $($unsetParts -join ' ')"
    }

    # Step 1: apt update
    Write-StatusInfo 'Running apt update...'
    $update = Invoke-WslCommand -Distro $Distro -Command "sudo $envUnset apt update" -TimeoutSeconds 180
    if ($update.ExitCode -ne 0) {
        $errMsg = ($update.Stdout + "`n" + $update.Stderr) -replace "`n", '; '
        Write-StatusFail "apt update failed: $errMsg"
        return
    }
    Write-StatusOK 'apt update completed.'

    # Step 2: apt install
    $packages = $missing -join ' '
    Write-StatusInfo "Installing: $packages"
    $install = Invoke-WslCommand -Distro $Distro -Command "sudo $envUnset apt install -y $packages" -TimeoutSeconds 300
    if ($install.ExitCode -ne 0) {
        $errMsg = ($install.Stdout + "`n" + $install.Stderr) -replace "`n", '; '
        Write-StatusFail "apt install failed: $errMsg"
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
            # Convert JSON camelCase props back to PascalCase for New-MarkdownReport
            $win = @{
                PowerShell  = @{ Version = $data.windows.powershell.version; AtLeast7 = [int]($data.windows.powershell.version -split '\.')[0] -ge 7 }
                IsAdmin     = [bool]$data.windows.powershell.admin
                WslExists   = [bool]$data.windows.wsl.exists
                WslVersion  = $data.windows.wsl.version
                WslDistroList = $data.windows.wsl.distros
                Git         = $data.windows.git
                Cmake       = $data.windows.cmake
            }
            $wsl = @{
                Distro        = $data.distro
                Alive         = [bool]$data.wsl.alive
                DistroVersion = $data.wsl.distroVersion
                Tools         = $data.wsl.tools
            }
            New-MarkdownReport -WinChecks $win -WslChecks $wsl -Advice @($data.advice) -Summary $data.summary -OutputPath "$OutputDir\report.md"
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

    if (-not $summary) {
        Write-StatusFail 'CMakePresets.json generation failed.'
        return
    }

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
