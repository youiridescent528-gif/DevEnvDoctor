# DevEnvDoctor.psm1
# PowerShell module: diagnostics, fix, reporting, CMakePreset generation for WSL dev environments

#region ---- Script-scoped state ----
$Script:NoColor = $false
$Script:Quiet = $false
#endregion

#region ---- Color / output utilities ----

function Write-Status {
    [CmdletBinding()]
    param(
        [string]$Text,
        [ValidateSet('OK', 'WARN', 'FAIL', 'INFO', 'HEADER')]
        [string]$Level = 'INFO'
    )
    if ($Script:Quiet) { return }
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
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Command))
    $tmpFile = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($tmpFile, $encoded)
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
    $output = $result.Stdout -replace '\0', ''
    return ($output -split "`n")[0].Trim()
}

function Get-WslDistroListClean {
    $result = Execute-Process -FileName 'wsl.exe' -Arguments '-l -v' -TimeoutSeconds 15
    $output = $result.Stdout -replace '\0', ''
    return $output.Trim()
}

function Get-WindowsChecks {
    $result = @{}
    $psVer = $PSVersionTable.PSVersion
    $result.PowerShell = @{ Version = $psVer.ToString(); AtLeast7 = $psVer.Major -ge 7 }
    $result.IsAdmin = Test-Admin
    $wslCmd = Get-Command 'wsl.exe' -ErrorAction SilentlyContinue
    $result.WslExists = $null -ne $wslCmd
    if ($result.WslExists) {
        $result.WslVersion = Get-WslVersionClean
        $result.WslDistroList = Get-WslDistroListClean
    } else {
        $result.WslVersion = $null
        $result.WslDistroList = $null
    }
    $gitCmd = Get-Command 'git' -ErrorAction SilentlyContinue
    if ($gitCmd) {
        $gitVer = & git --version 2>&1 | Out-String
        $result.Git = @{ Exists = $true; Version = $gitVer.Trim() }
    } else {
        $result.Git = @{ Exists = $false; Version = $null }
    }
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
        Distro = $Distro; Alive = $false; DistroVersion = $null
        Tools = @{}; Proxies = @{}; ProbeRaw = $null
    }

    $list = Get-WslDistroListClean
    if (-not ($list -match [regex]::Escape($Distro))) {
        $result.DistroVersion = "NOT_FOUND"; return $result
    }

    $probePath = Join-Path $PSScriptRoot '..\scripts\wsl_probe.sh'
    $probeContent = Get-Content $probePath -Raw -ErrorAction SilentlyContinue
    if (-not $probeContent) { $result.DistroVersion = "PROBE_MISSING"; return $result }

    $probeResult = Invoke-WslBash -Distro $Distro -Command $probeContent
    if ($probeResult.ExitCode -ne 0 -or -not $probeResult.Stdout) {
        $result.DistroVersion = "PROBE_FAILED"; $result.ProbeRaw = $probeResult.Stderr; return $result
    }

    $result.Alive = $true
    $result.ProbeRaw = $probeResult.Stdout
    $jsonText = $probeResult.Stdout
    $jsonStart = $jsonText.IndexOf('{')
    if ($jsonStart -ge 0) { $jsonText = $jsonText.Substring($jsonStart) }

    try {
        $json = $jsonText | ConvertFrom-Json -ErrorAction Stop
        $result.DistroVersion = $json.distroVersion; $result.Tools = $json.tools
    } catch { $result.DistroVersion = "PARSE_ERROR" }

    # Proxy detection
    $proxyResult = Invoke-WslBash -Distro $Distro -Command 'echo "http_proxy=${http_proxy:-}"; echo "https_proxy=${https_proxy:-}"; echo "all_proxy=${all_proxy:-}"; echo "no_proxy=${no_proxy:-}"'
    if ($proxyResult.ExitCode -eq 0) {
        $proxyInfo = @{}
        foreach ($line in ($proxyResult.Stdout -split "`n")) {
            if ($line -match '^(\w+)=(.*)$') { $proxyInfo[$Matches[1]] = $Matches[2] }
        }
        $result.Proxies = $proxyInfo
    }
    return $result
}

#endregion

#region ---- Scoring ----

function Get-EnvironmentScore {
    param($WinChecks, $WslChecks)

    $score = 0

    # WSL running: +25
    if ($WslChecks.Alive -and $WslChecks.DistroVersion -ne 'NOT_FOUND') { $score += 25 }

    # C++ compilers: +20
    $tools = $WslChecks.Tools
    if ($tools) {
        $hasGpp = $false; $hasClang = $false
        try { $hasGpp = $tools.'g++'.exists -eq $true } catch {}
        try { $hasClang = $tools.'clang++'.exists -eq $true } catch {}
        if ($hasGpp -or $hasClang) { $score += 20 }

        # cmake + make + ninja: +20
        $buildPoints = 0
        try { if ($tools.cmake.exists)  { $buildPoints += 8 } } catch {}
        try { if ($tools.make.exists)   { $buildPoints += 6 } } catch {}
        try { if ($tools.ninja.exists)   { $buildPoints += 6 } } catch {}
        $score += $buildPoints

        # java + javac: +10
        $javaPoints = 0
        try { if ($tools.java.exists)  { $javaPoints += 5 } } catch {}
        try { if ($tools.javac.exists) { $javaPoints += 5 } } catch {}
        $score += $javaPoints

        # python3: +10
        try { if ($tools.python3.exists) { $score += 10 } } catch {}
    }

    # Windows git: +5
    try { if ($WinChecks.Git.Exists) { $score += 5 } } catch {}

    # PowerShell 7: +10
    try { if ($WinChecks.PowerShell.AtLeast7) { $score += 10 } } catch {}

    return [Math]::Min($score, 100)
}

function Get-DeveloperReadinessLevel {
    param([int]$Score)
    if ($Score -ge 85) { return 'Pro' }
    if ($Score -ge 60) { return 'Ready' }
    return 'Beginner'
}

#endregion

#region ---- Advice generation ----

function New-Advice {
    param($WinChecks, $WslChecks)

    $list = [System.Collections.ArrayList]@()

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

    if ($WslChecks.DistroVersion -eq 'NOT_FOUND') {
        $null = $list.Add("WSL distro '$($WslChecks.Distro)' not found. Run 'wsl --install -d $($WslChecks.Distro)' or 'wsl --install' for default.")
    } elseif ($WslChecks.DistroVersion -eq 'PROBE_FAILED' -or -not $WslChecks.Alive) {
        $null = $list.Add("WSL distro '$($WslChecks.Distro)' exists but could not be started. Try 'wsl -d $($WslChecks.Distro)' manually to check state, or run 'wsl --shutdown' then retry.")
    } elseif ($WslChecks.Alive) {
        $missingTools = @()
        foreach ($t in ($WslChecks.Tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
            if (-not $WslChecks.Tools.$t.exists) { $missingTools += $t }
        }
        if ($missingTools.Count -gt 0) {
            $null = $list.Add("Tools missing in WSL: $($missingTools -join ', '). Run 'fix' command to auto-install: .\scripts\devenv.ps1 fix")
        }
    }

    # Proxy advice
    $proxies = $WslChecks.Proxies
    if ($proxies -and $proxies.Count -gt 0) {
        $hasLocalhostProxy = $false; $proxyVars = @()
        foreach ($key in $proxies.Keys) {
            $val = $proxies[$key]
            if ($val -match '127\.0\.0\.1|localhost') { $hasLocalhostProxy = $true; $proxyVars += "$key=$val" }
        }
        if ($hasLocalhostProxy) {
            $null = $list.Add("WSL NAT mode does not support localhost proxy. Detected: $($proxyVars -join ', ').")
            $null = $list.Add("  Recommended for apt: sudo env -u http_proxy -u https_proxy -u all_proxy -u no_proxy apt update")
        }
    }

    return @($list | Select-Object -Unique)
}

#endregion

#region ---- Summary calculation ----

function Get-Summary {
    param($WinChecks, $WslChecks, $Advice)

    if (-not $WinChecks.WslExists -or $WslChecks.DistroVersion -eq 'NOT_FOUND') { return 'FAIL' }
    if ($WslChecks.DistroVersion -eq 'PROBE_FAILED' -or -not $WslChecks.Alive) { return 'FAIL' }
    if (-not $WinChecks.PowerShell.AtLeast7 -or -not $WinChecks.IsAdmin -or -not $WinChecks.Git.Exists) { return 'WARN' }
    foreach ($t in ($WslChecks.Tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
        if (-not $WslChecks.Tools.$t.exists) { return 'WARN' }
    }
    return 'OK'
}

#endregion

#region ---- Report generation ----

function New-JsonReport {
    param($WinChecks, $WslChecks, $Advice, $Summary, $OutputPath)

    $score = Get-EnvironmentScore -WinChecks $WinChecks -WslChecks $WslChecks
    $level = Get-DeveloperReadinessLevel -Score $score

    $report = @{
        timestamp      = (Get-Date).ToString('o')
        summary        = $Summary
        score          = $score
        readinessLevel = $level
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

    $score = Get-EnvironmentScore -WinChecks $WinChecks -WslChecks $WslChecks
    $level = Get-DeveloperReadinessLevel -Score $score

    $sb = New-Object System.Text.StringBuilder

    $null = $sb.AppendLine("# DevEnvDoctor Report")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("**Generated:** $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $null = $sb.AppendLine("**Distro:** $($WslChecks.Distro)")
    $null = $sb.AppendLine("**Summary:** $Summary")
    $null = $sb.AppendLine("**Environment Score:** $score/100 ($level)")
    $null = $sb.AppendLine()

    # ---- Score bar
    $barLen = 20
    $filled = [Math]::Floor($score / 100 * $barLen)
    $empty = $barLen - $filled
    $bar = ('#' * $filled) + ('-' * $empty)
    $null = $sb.AppendLine("$bar $score/100")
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
    $null = $sb.AppendLine("| Tool | Status | Points |")
    $null = $sb.AppendLine("|------|--------|--------|")
    foreach ($t in ($WslChecks.Tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
        $info = $WslChecks.Tools.$t
        $pts = switch ($t) {
            'g++'     { 10 }; 'clang++' { 10 }; 'cmake' { 8 }; 'make' { 6 }
            'ninja'   { 6 }; 'java'    { 5 }; 'javac' { 5 }; 'python3' { 10 }
            default   { 0 }
        }
        if ($info.exists) {
            $null = $sb.AppendLine("| $t | [OK] $($info.version) | $pts |")
        } else {
            $null = $sb.AppendLine("| $t | [FAIL] Not found | 0 |")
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
        foreach ($key in $proxies.Keys) { $null = $sb.AppendLine("| $key | $($proxies[$key]) |") }
        $null = $sb.AppendLine()
    }

    # ---- Advice
    if ($Advice.Count -gt 0) {
        $null = $sb.AppendLine("---")
        $null = $sb.AppendLine("## Advice")
        $null = $sb.AppendLine()
        foreach ($a in $Advice) { $null = $sb.AppendLine("- $a") }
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

    $probePath = Join-Path $ProjectRoot 'scripts\wsl_probe.sh'
    $probeContent = Get-Content $probePath -Raw -ErrorAction Stop
    $result = Invoke-WslBash -Distro $Distro -Command $probeContent

    if ($result.ExitCode -ne 0) {
        Write-StatusFail "WSL probe failed: $($result.Stderr)"; return $null
    }

    $jsonText = $result.Stdout
    $jsonStart = $jsonText.IndexOf('{')
    if ($jsonStart -ge 0) { $jsonText = $jsonText.Substring($jsonStart) }

    $json = $jsonText | ConvertFrom-Json -ErrorAction Stop
    $tools = $json.tools

    $generator = if ($tools.ninja.exists) { 'Ninja' } else { 'Unix Makefiles' }

    if ($tools.'clang++'.exists) {
        $cCompiler = 'clang'; $cxxCompiler = 'clang++'
    } elseif ($tools.'g++'.exists) {
        $cCompiler = 'gcc'; $cxxCompiler = 'g++'
    } else {
        Write-StatusFail "No C++ compiler detected in WSL ($Distro). Run fix first: .\scripts\devenv.ps1 fix"
        return $null
    }

    $debugPreset = @{
        name = 'debug'; displayName = 'Debug'; generator = $generator
        binaryDir = '${sourceDir}/out/build/debug'
        cacheVariables = @{ CMAKE_BUILD_TYPE = 'Debug'; CMAKE_C_COMPILER = $cCompiler; CMAKE_CXX_COMPILER = $cxxCompiler }
    }
    $releasePreset = @{
        name = 'release'; displayName = 'Release'; generator = $generator
        binaryDir = '${sourceDir}/out/build/release'
        cacheVariables = @{ CMAKE_BUILD_TYPE = 'Release'; CMAKE_C_COMPILER = $cCompiler; CMAKE_CXX_COMPILER = $cxxCompiler }
    }

    $presets = @{
        version = 6
        cmakeMinimumRequired = @{ major = 3; minor = 21 }
        configurePresets = @($debugPreset, $releasePreset)
    }

    $presetJson = $presets | ConvertTo-Json -Depth 10
    $outPath = Join-Path $ProjectRoot 'CMakePresets.json'
    Set-Content -Path $outPath -Value $presetJson -Encoding UTF8

    $summary = @{ path = $outPath; generator = $generator; compiler = "$cCompiler / $cxxCompiler"; presets = @($presets.configurePresets | ForEach-Object { $_.name }) }

    if (Test-Path $OutputDir) {
        Set-Content -Path (Join-Path $OutputDir 'CMakePresets.generated.json') -Value $presetJson -Encoding UTF8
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
        [switch]$MdOnly,
        [Alias('Quiet')][switch]$QuietMode
    )
    if ($QuietMode) { $Script:Quiet = $true }

    Write-Header "DevEnvDoctor - Environment Check"
    Write-StatusInfo "Target WSL distro: $Distro"

    Write-StatusInfo 'Checking Windows environment...'
    $win = Get-WindowsChecks

    Write-StatusInfo "Checking WSL ($Distro)..."
    $wsl = Get-WslChecks -Distro $Distro

    $advice = New-Advice -WinChecks $win -WslChecks $wsl
    $summary = Get-Summary -WinChecks $win -WslChecks $wsl -Advice $advice

    $score = Get-EnvironmentScore -WinChecks $win -WslChecks $wsl
    $level = Get-DeveloperReadinessLevel -Score $score

    Write-Header 'Results'
    Write-Status "Summary: $summary" -Level $summary
    Write-StatusInfo "Score: $score/100 ($level)"

    if (-not $MdOnly) {
        New-JsonReport -WinChecks $win -WslChecks $wsl -Advice $advice -Summary $summary -OutputPath "$OutputDir\report.json"
        Write-StatusOK "JSON report -> $OutputDir\report.json"
    }
    if (-not $JsonOnly) {
        New-MarkdownReport -WinChecks $win -WslChecks $wsl -Advice $advice -Summary $summary -OutputPath "$OutputDir\report.md"
        Write-StatusOK "Markdown report -> $OutputDir\report.md"
    }

    return @{ Summary = $summary; WinChecks = $win; WslChecks = $wsl; Advice = $advice; Score = $score; ReadinessLevel = $level }
}

function Invoke-DevEnvFix {
    [CmdletBinding()]
    param(
        [string]$Distro = 'Ubuntu',
        [string]$OutputDir,
        [Alias('Quiet')][switch]$QuietMode
    )
    if ($QuietMode) { $Script:Quiet = $true }

    Write-Header "DevEnvDoctor - Fix mode"
    Write-StatusWarn "Fix mode will install missing packages in WSL ($Distro)"

    $checkResult = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -MdOnly

    $tools = $checkResult.WslChecks.Tools
    if (-not $tools -or $tools.PSObject.Properties.Count -eq 0) {
        Write-StatusFail 'No tool data from WSL probe. Cannot continue fix.'; return
    }

    $aptMap = @{
        'g++' = 'g++'; 'clang++' = 'clang'; 'cmake' = 'cmake'; 'make' = 'make'
        'ninja' = 'ninja-build'; 'java' = 'default-jre'; 'javac' = 'default-jdk'; 'python3' = 'python3'
    }

    $missing = @()
    foreach ($t in ($tools | Get-Member -MemberType NoteProperty | Select-Object -ExpandProperty Name)) {
        if (-not $tools.$t.exists -and $aptMap.ContainsKey($t)) { $missing += $aptMap[$t] }
    }
    $missing = $missing | Select-Object -Unique

    if ($missing.Count -eq 0) { Write-StatusOK 'No missing packages to install.'; return }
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

    # ---- Proxy detection & unset ----
    $hasLocalhostProxy = $false
    $proxies = $checkResult.WslChecks.Proxies
    if ($proxies -and $proxies.Count -gt 0) {
        foreach ($key in $proxies.Keys) {
            if ($proxies[$key] -match '127\.0\.0\.1|localhost') { $hasLocalhostProxy = $true }
        }
    }

    $envUnset = ''
    $proxyEnvVars = @('http_proxy', 'https_proxy', 'all_proxy', 'no_proxy')
    if ($hasLocalhostProxy) {
        Write-StatusWarn 'localhost proxy detected. Temporarily disabling for apt...'
        $envUnset = "env $($proxyEnvVars | ForEach-Object { "-u $_" } | Out-String) "
        $envUnset = $envUnset.Trim()
    }

    # ---- apt update (max 5 min) ----
    Write-StatusInfo 'Running apt update...'
    $update = Invoke-WslCommand -Distro $Distro -Command "sudo $envUnset apt update" -TimeoutSeconds 300
    if ($update.ExitCode -ne 0) {
        if ($update.ExitCode -eq -1) {
            Write-StatusWarn 'apt update timed out (>5 min). Skipping.'
        } else {
            Write-StatusFail "apt update failed: $(($update.Stdout + "`n" + $update.Stderr) -replace "`n", '; ')"
        }
        return
    }
    Write-StatusOK 'apt update completed.'

    # ---- apt install (max 5 min) ----
    $packages = $missing -join ' '
    Write-StatusInfo "Installing: $packages"
    $install = Invoke-WslCommand -Distro $Distro -Command "sudo $envUnset apt install -y $packages" -TimeoutSeconds 300
    if ($install.ExitCode -ne 0) {
        if ($install.ExitCode -eq -1) {
            Write-StatusWarn 'apt install timed out (>5 min). Some packages may not be installed.'
        } else {
            Write-StatusFail "apt install failed: $(($install.Stdout + "`n" + $install.Stderr) -replace "`n", '; ')"
        }
        return
    }
    Write-StatusOK 'Packages installed.'

    # ---- Re-check ----
    Write-Header 'Re-checking after fix...'
    $checkResult = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir
    Write-StatusOK "Fix complete. Summary: $($checkResult.Summary), Score: $($checkResult.Score)/100 ($($checkResult.ReadinessLevel))"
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

    $existing = Join-Path $OutputDir 'report.json'
    if (Test-Path $existing) {
        Write-StatusInfo 'Reusing cached check data...'
        $data = Get-Content $existing -Raw | ConvertFrom-Json
        if (-not $MdOnly) { Write-StatusOK "JSON report already exists: $existing" }
        if (-not $JsonOnly) {
            $win = @{
                PowerShell  = @{ Version = $data.windows.powershell.version; AtLeast7 = [int]($data.windows.powershell.version -split '\.')[0] -ge 7 }
                IsAdmin     = [bool]$data.windows.powershell.admin
                WslExists   = [bool]$data.windows.wsl.exists
                WslVersion  = $data.windows.wsl.version
                WslDistroList = $data.windows.wsl.distros
                Git         = $data.windows.git
                Cmake       = $data.windows.cmake
            }
            $wsl = @{ Distro = $data.distro; Alive = [bool]$data.wsl.alive; DistroVersion = $data.wsl.distroVersion; Tools = $data.wsl.tools }
            New-MarkdownReport -WinChecks $win -WslChecks $wsl -Advice @($data.advice) -Summary $data.summary -OutputPath "$OutputDir\report.md"
            Write-StatusOK "Markdown report -> $OutputDir\report.md"
        }
    } else {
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
    if (-not $summary) { Write-StatusFail 'CMakePresets.json generation failed.'; return }

    $reportPath = Join-Path $OutputDir 'report.json'
    if (Test-Path $reportPath) {
        $report = Get-Content $reportPath -Raw | ConvertFrom-Json
        $report | Add-Member -NotePropertyName 'cmakePresets' -NotePropertyValue $summary -Force
        $report | ConvertTo-Json -Depth 10 | Set-Content -Path $reportPath -Encoding UTF8
    }
}

function Invoke-DevEnvDoctor {
    [CmdletBinding()]
    param(
        [string]$Distro = 'Ubuntu',
        [string]$OutputDir,
        [switch]$Yes,
        [switch]$NonInteractive,
        [Alias('Quiet')][switch]$QuietMode
    )
    if ($QuietMode) { $Script:Quiet = $true }

    Write-Header "DevEnvDoctor - Doctor Mode (one-click setup)"
    Write-StatusInfo "Target WSL distro: $Distro"

    # Step 1: Run check
    Write-Header 'Step 1/4: Running diagnostics...'
    $result = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir -MdOnly
    Write-StatusInfo "Initial score: $($result.Score)/100 ($($result.ReadinessLevel))"

    # Step 2: Check if fix is needed
    if ($result.Score -lt 100) {
        Write-Header 'Step 2/4: Optimizing environment...'

        # Auto-fix: skip prompt with -Yes or -NonInteractive
        Write-StatusWarn "Current score is $($result.Score)/100. Auto-fix recommended."
        $proceed = $Yes -or $NonInteractive
        if (-not $proceed) {
            $answer = Read-Host "Proceed with fix? [Y/n]"
            $proceed = ($answer -eq '' -or $answer -eq 'y' -or $answer -eq 'Y')
        }
        if ($proceed) {
            # Step 3: Run fix
            Write-Header 'Step 3/4: Installing missing packages...'
            Invoke-DevEnvFix -Distro $Distro -OutputDir $OutputDir
        } else {
            Write-StatusInfo 'Skipped fix. Run manually: .\scripts\devenv.ps1 fix'
        }

        # Step 4: Re-check
        Write-Header 'Step 4/4: Final verification...'
    } else {
        Write-Header 'Step 2/4: Environment already optimal.'
        Write-Header 'Step 3/4: No fix needed.'
        Write-Header 'Step 4/4: Generating report...'
    }

    $final = Invoke-DevEnvCheck -Distro $Distro -OutputDir $OutputDir
    $score = $final.Score
    $level = $final.ReadinessLevel

    # Final output
    Write-Header "DevEnvDoctor Complete"
    Write-StatusOK "Environment Score: $score/100"
    Write-StatusInfo "Developer Readiness: $level"

    $scoreColor = if ($score -ge 85) { 'Green' } elseif ($score -ge 60) { 'Yellow' } else { 'Red' }
    Write-Host ''
    Write-Host "==============================================" -ForegroundColor Magenta
    Write-Host "  DevEnvDoctor - Environment Readiness" -ForegroundColor Magenta
    Write-Host "==============================================" -ForegroundColor Magenta
    Write-Host "  Summary        $($final.Summary)" -ForegroundColor $scoreColor
    Write-Host "  Score          $score/100" -ForegroundColor $scoreColor
    Write-Host "  Readiness      $level" -ForegroundColor $scoreColor
    Write-Host "  Reports        $OutputDir\report.json / .md" -ForegroundColor Cyan
    Write-Host "==============================================" -ForegroundColor Magenta
    Write-Host ''

    return $final
}

# Export public API
Export-ModuleMember -Function Invoke-DevEnvCheck, Invoke-DevEnvFix, Invoke-DevEnvReport, Invoke-DevEnvPreset, Invoke-DevEnvDoctor
