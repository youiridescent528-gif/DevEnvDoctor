# DevEnvDoctor

**DevEnvDoctor** is a PowerShell-based diagnostic tool for Windows developers using WSL (Windows Subsystem for Linux). It checks your Windows and WSL development environment, reports missing tools, and can automatically install them.

## Quick start

```powershell
# Clone or copy the project, then:
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 check
```

## Commands

| Command       | Description                                                    |
|---------------|----------------------------------------------------------------|
| `check`       | Run full diagnostics (Windows + WSL) and generate report       |
| `fix`         | Diagnose + install missing WSL packages via `apt`              |
| `report`      | Regenerate report from last check data, or run check if absent |
| `preset`      | Generate `CMakePresets.json` based on detected WSL tools       |

### Options

| Parameter       | Type    | Default    | Description                              |
|-----------------|---------|------------|------------------------------------------|
| `-Distro`       | string  | `Ubuntu`   | Target WSL distribution name             |
| `-OutputDir`    | string  | `reports/` | Directory for report output              |
| `--json-only`   | switch  | off        | Only produce `report.json`               |
| `--md-only`     | switch  | off        | Only produce `report.md`                 |
| `-NoColor`      | switch  | off        | Disable colored console output (CI-safe) |

### Examples

```powershell
# Basic check
.\scripts\devenv.ps1 check

# Specify distro and output dir
.\scripts\devenv.ps1 check -Distro Ubuntu-22.04 -OutputDir ./my-reports

# Fix missing tools in WSL
.\scripts\devenv.ps1 fix -Distro Ubuntu

# Generate CMakePresets.json
.\scripts\devenv.ps1 preset -Distro Ubuntu

# CI-friendly: JSON only, no colors
.\scripts\devenv.ps1 check --json-only -NoColor
```

## What is checked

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

### Fix mode
- Runs `sudo apt update` then `sudo apt install -y` for each missing tool
- Reports stderr on failure
- Re-checks and updates report after installation

### Preset mode
- Generates `CMakePresets.json` (version 6) at project root
- Generator: **Ninja** if available, otherwise **Unix Makefiles**
- Compiler: **clang** if `clang++` is detected, otherwise **gcc/g++**
- Presets: `debug` and `release` with `out/build/<presetName>` binary dirs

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
| `windows.powershell`         | PowerShell version + admin status      |
| `windows.wsl`                | WSL version and distro list            |
| `windows.git` / `windows.cmake` | Windows-side tool presence          |
| `wsl.alive`                  | Whether the WSL distro is responsive   |
| `wsl.tools`                  | Per-tool existence + version           |
| `advice`                     | Deduplicated actionable suggestions    |
| `cmakePresets`               | Present after `preset` command         |

## Common issues

| Symptom                          | Solution                                               |
|----------------------------------|--------------------------------------------------------|
| `wsl: command not found`         | Install WSL: `wsl --install` (admin), then reboot      |
| `The specified distro not found` | Install distro: `wsl --install -d Ubuntu`              |
| `apt update` fails               | Check WSL network: `wsl -- bash -c "ping google.com"`  |
| `apt install` asks for password  | The tool uses `sudo` — ensure your WSL user has sudo   |
| `Access denied` on script        | Use `-ExecutionPolicy Bypass` flag                     |

## Requirements

- Windows 10 2004+ / Windows 11
- PowerShell 7.0+ (recommended) or PowerShell 5.1 with limited features
- WSL 2 with a Linux distro (default: Ubuntu)
- Linux distro must have `sudo` configured for the default user

## Project structure

```
DevEnvDoctor/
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

---

*Built with DevEnvDoctor — because your dev environment shouldn't be a mystery.*
