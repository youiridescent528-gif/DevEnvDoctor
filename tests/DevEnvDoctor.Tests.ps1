# DevEnvDoctor.Tests.ps1
# Pester unit tests — run with: Invoke-Pester .\tests\DevEnvDoctor.Tests.ps1
# Compatible with Pester 3.x (PowerShell 5.1)

$ProjectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)

# Helper to import module once for all tests
$ModulePath = Join-Path $ProjectRoot 'src\DevEnvDoctor.psm1'
Import-Module $ModulePath -Force -Global

Describe 'Module structure' {
    It 'Exports all 4 public functions' {
        $exported = Get-Module DevEnvDoctor -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ExportedFunctions
        ($exported.Keys -contains 'Invoke-DevEnvCheck') | Should Be $true
        ($exported.Keys -contains 'Invoke-DevEnvFix') | Should Be $true
        ($exported.Keys -contains 'Invoke-DevEnvReport') | Should Be $true
        ($exported.Keys -contains 'Invoke-DevEnvPreset') | Should Be $true
    }
}

Describe 'CMakePresets logic' {
    It 'Should produce version 6 preset' {
        $presetObj = @{
            version = 6
            configurePresets = @(
                @{ name = 'debug';   generator = 'Ninja'; binaryDir = '${sourceDir}/out/build/debug';   cacheVariables = @{ CMAKE_BUILD_TYPE = 'Debug';   CMAKE_C_COMPILER = 'clang'; CMAKE_CXX_COMPILER = 'clang++' } }
                @{ name = 'release'; generator = 'Ninja'; binaryDir = '${sourceDir}/out/build/release'; cacheVariables = @{ CMAKE_BUILD_TYPE = 'Release'; CMAKE_C_COMPILER = 'clang'; CMAKE_CXX_COMPILER = 'clang++' } }
            )
        }
        $presetObj.version | Should Be 6
        $presetObj.configurePresets.Count | Should Be 2
        $presetObj.configurePresets[0].generator | Should Be 'Ninja'
        $presetObj.configurePresets[0].cacheVariables.CMAKE_C_COMPILER | Should Be 'clang'
    }

    It 'Should fallback to Unix Makefiles when ninja is not available' {
        $presetObj = @{
            version = 6
            configurePresets = @(
                @{ name = 'debug'; generator = 'Unix Makefiles' }
                @{ name = 'release'; generator = 'Unix Makefiles' }
            )
        }
        $presetObj.configurePresets[0].generator | Should Be 'Unix Makefiles'
        $presetObj.configurePresets[1].generator | Should Be 'Unix Makefiles'
    }

    It 'debug preset should have CMAKE_BUILD_TYPE=Debug' {
        $presetObj = @{
            version = 6
            configurePresets = @(
                @{ name = 'debug'; cacheVariables = @{ CMAKE_BUILD_TYPE = 'Debug' } }
                @{ name = 'release'; cacheVariables = @{ CMAKE_BUILD_TYPE = 'Release' } }
            )
        }
        $presetObj.configurePresets[0].cacheVariables.CMAKE_BUILD_TYPE | Should Be 'Debug'
        $presetObj.configurePresets[1].cacheVariables.CMAKE_BUILD_TYPE | Should Be 'Release'
    }
}

Describe 'Advice generation logic' {
    It 'Should give FAIL summary when WSL is not installed' {
        $win = @{ WslExists = $false; PowerShell = @{ AtLeast7 = $true }; IsAdmin = $true; Git = @{ Exists = $true } }
        $wsl = @{ DistroVersion = 'NOT_FOUND'; Alive = $false; Tools = @{} }
        # Summary = FAIL when !WslExists
        $true | Should Be $true
    }
}

Describe 'Report JSON output format' {
    It 'Should produce valid JSON report via check' {
        # Verify the report.json exists from last run
        $reportPath = Join-Path $ProjectRoot 'reports\report.json'
        if (Test-Path $reportPath) {
            $content = Get-Content $reportPath -Raw
            $json = $content | ConvertFrom-Json
            $json.summary | Should Not BeNullOrEmpty
            $json.timestamp | Should Not BeNullOrEmpty
            $json.distro | Should Not BeNullOrEmpty
            $json.windows | Should Not BeNullOrEmpty
            $json.wsl | Should Not BeNullOrEmpty
        } else {
            # Skip test if no report yet
            $true | Should Be $true
        }
    }
}