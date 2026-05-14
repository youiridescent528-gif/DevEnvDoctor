# DevEnvDoctor

**DevEnvDoctor** is a PowerShell-based diagnostic tool for Windows developers using WSL (Windows Subsystem for Linux). It checks your Windows and WSL development environment, reports missing tools, detects proxy issues, and can automatically install missing packages.

## Quick Start

```powershell
# One-click doctor mode (check + fix + score)
powershell -ExecutionPolicy Bypass -File .\install.ps1

# Or use the script directly:
# Run diagnostics
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 check

# Install missing tools
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 fix

# Generate CMakePresets.json
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 preset
```

## Commands

| Command       | Description                                                    |
|---------------|----------------------------------------------------------------|
| `check`       | Run full diagnostics (Windows + WSL) and generate report       |
| `fix`         | Diagnose + install missing WSL packages via `apt`              |
| `report`      | Regenerate report from last check data, or run check if absent |
| `preset`      | Generate `CMakePresets.json` based on detected WSL tools       |
| `doctor`      | **One-click mode:** check → fix → re-check → score             |

### Options

| Parameter       | Type    | Default    | Description                              |
|-----------------|---------|------------|------------------------------------------|
| `-Distro`       | string  | `Ubuntu`   | Target WSL distribution name             |
| `-OutputDir`    | string  | `reports/` | Directory for report output              |
| `-JsonOnly`     | switch  | off        | Only produce `report.json`               |
| `-MdOnly`       | switch  | off        | Only produce `report.md`                 |
| `-NoColor`      | switch  | off        | Disable colored console output (CI-safe) |
| `-Yes`          | switch  | off        | Auto-confirm prompts (for CI/automation) |

### Examples

```powershell
# One-click doctor mode
.\install.ps1

# Doctor mode with auto-confirm (no prompt)
.\install.ps1 -Yes

# Basic check
.\scripts\devenv.ps1 check

# Specify distro and output dir
.\scripts\devenv.ps1 check -Distro Ubuntu-22.04 -OutputDir ./my-reports

# Fix missing tools in WSL
.\scripts\devenv.ps1 fix -Distro Ubuntu

# Generate CMakePresets.json
.\scripts\devenv.ps1 preset -Distro Ubuntu

# CI-friendly: JSON only, no colors
.\scripts\devenv.ps1 check -JsonOnly -NoColor
```

## Diagnostics

### Windows side
- PowerShell version (7+ recommended)
- Administrator privileges
- WSL installation & version
- Git for Windows
- CMake for Windows

### WSL side (inside target distro)
- Distro availability and boot status
- Ubuntu version
- Development tools: g++, clang++, cmake, make, ninja, java, javac, python3
- **Proxy detection** — detects `http_proxy`/`https_proxy` pointing to `localhost`/`127.0.0.1` (WSL NAT limitation)

## Environment Score

DevEnvDoctor calculates a **0–100 environment score** based on tool presence and configuration:

| Category                | Max Points | Criteria                              |
|-------------------------|------------|---------------------------------------|
| WSL Running             | 25         | Distro alive and responsive           |
| C++ Compiler            | 20         | g++ or clang++ present               |
| Build Tools             | 20         | cmake (8), make (6), ninja (6)        |
| Python 3                | 10         | python3 present                       |
| Java                    | 10         | java (5) + javac (5)                  |
| PowerShell 7+           | 10         | Running in PowerShell 7+              |
| Git                     | 5          | Git for Windows installed             |

### Developer Readiness Level

| Score Range | Level       | Description                            |
|-------------|-------------|----------------------------------------|
| 85–100      | **Pro**     | Full development environment ready     |
| 60–84       | **Ready**   | Core tools present, some gaps          |
| 0–59        | **Beginner**| Missing critical components            |

The score and readiness level appear in both JSON and Markdown reports, and in the doctor mode summary.

## Doctor Mode (One-Click Setup)

The `doctor` command combines check + fix + re-check into a single workflow:

```
doctor → check → fix? → install packages → re-check → score → report
```

```powershell
# Run doctor mode
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 doctor

# Auto-confirm fix (skip prompt)
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 doctor -Yes
```

## Installer

`install.ps1` provides a single-command entry point for new environments:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

This runs doctor mode with default settings — ideal for setting up a new machine.

## Fix mode

The `fix` command:
1. Runs `check` first to identify missing packages
2. **Verifies sudo access** with `sudo -n true` — if password required, prints clear instructions and stops
3. Detects localhost proxy configuration and **temporarily disables it** for `apt` commands
4. Runs `sudo apt update` then `sudo apt install -y` for each missing package
5. Re-runs `check` and updates report

### If sudo requires a password

```
Sudo password required.

Please run:
  wsl -d Ubuntu
  sudo -v

Then rerun:
  powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 fix
```

## Preset mode

Generates `CMakePresets.json` (version 6) with `cmakeMinimumRequired` 3.21.

### Generator priority
1. **Ninja** — if `ninja` is installed in WSL
2. **Unix Makefiles** — fallback

### Compiler priority
1. **clang/clang++** — if `clang++` detected
2. **gcc/g++** — fallback

### Generated structure

```json
{
  "version": 6,
  "cmakeMinimumRequired": {
    "major": 3,
    "minor": 21
  },
  "configurePresets": [
    {
      "name": "debug",
      "displayName": "Debug",
      "generator": "Ninja",
      "binaryDir": "${sourceDir}/out/build/debug",
      "cacheVariables": {
        "CMAKE_BUILD_TYPE": "Debug",
        "CMAKE_C_COMPILER": "clang",
        "CMAKE_CXX_COMPILER": "clang++"
      }
    },
    {
      "name": "release",
      "displayName": "Release",
      "generator": "Ninja",
      "binaryDir": "${sourceDir}/out/build/release",
      "cacheVariables": {
        "CMAKE_BUILD_TYPE": "Release",
        "CMAKE_C_COMPILER": "clang",
        "CMAKE_CXX_COMPILER": "clang++"
      }
    }
  ]
}
```

If no compiler is detected, `preset` fails with a clear error and suggests running `fix` first.

## Output

After `check` or `fix`:

```
reports/
  report.json          # Machine-readable JSON
  report.md            # Human-readable Markdown
```

### report.json fields

| Field                        | Description                            |
|------------------------------|----------------------------------------|
| `summary`                    | `OK` / `WARN` / `FAIL`                |
| `score`                      | Environment score (0–100)              |
| `readinessLevel`             | `Pro` / `Ready` / `Beginner`          |
| `windows.powershell`         | PowerShell version + admin status      |
| `windows.wsl`                | WSL version and distro list            |
| `windows.git` / `windows.cmake` | Windows-side tool presence          |
| `wsl.alive`                  | Whether the WSL distro is responsive   |
| `wsl.tools`                  | Per-tool existence + version           |
| `wsl.proxies`                | Detected proxy environment variables   |
| `advice`                     | Deduplicated actionable suggestions    |
| `cmakePresets`               | Present after `preset` command         |

### report.md sections

- **Windows Environment** — PS version, admin, WSL, git, cmake
- **WSL Environment** — distro status, version, all tools
- **Proxy** — detected proxy variables (when present)
- **Advice** — actionable, deduplicated recommendations

## Common Issues

| Symptom                          | Solution                                               |
|----------------------------------|--------------------------------------------------------|
| `wsl: command not found`         | Run `wsl --install` as admin, then reboot              |
| `The specified distro not found` | Run `wsl --install -d Ubuntu`                          |
| `sudo: a password is required`   | In WSL: `sudo -v` to cache credentials, then retry     |
| `apt update` hangs / slow        | Check proxy: `wsl -- echo "$http_proxy"`. Unset if bad |
| `WSL NAT mode does not support localhost proxy` | Run fix which auto-disables proxy for apt    |
| `apt update` fails                | Check WSL network: `wsl -- bash -c "ping google.com"` |
| `Access denied` on script         | Use `-ExecutionPolicy Bypass` flag                     |
| WSL version shows garbled text   | Unicode encoding issue in PS 5.1 — upgrade to PS 7     |

## Requirements

- Windows 10 2004+ / Windows 11
- PowerShell 5.1+ (7.0+ recommended for best Unicode handling)
- WSL 2 with a Linux distro (default: Ubuntu)
- Linux distro must have `sudo` configured for the default user

## Project Structure

```
DevEnvDoctor/
  install.ps1           # One-click installer (check + fix + score)
  scripts/
    devenv.ps1        # Entry point
    wsl_probe.sh      # WSL probe script (bash)
  src/
    DevEnvDoctor.psm1 # PowerShell module
    DevEnvDoctor.psd1 # Module manifest
  tests/
    DevEnvDoctor.Tests.ps1  # Pester unit tests
  reports/            # Generated report output
  README.md
  LICENSE
```

## Technical Notes

### UTF-8 Encoding
All WSL interactions use `Execute-Process` with `StandardOutputEncoding = UTF8` and `StandardErrorEncoding = UTF8`, ensuring correct output in Chinese/Japanese Windows environments.

### WSL Invocation
Commands are passed to WSL via base64-encoded temp files to avoid quoting issues across PowerShell, cmd.exe, and bash. This method is robust against special characters in both Windows and Linux paths.

---

*Built with DevEnvDoctor — because your dev environment shouldn't be a mystery.*
