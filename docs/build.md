# DevEnvDoctor 构建与打包

本文档说明如何从源码构建 DevEnvDoctor 的各分发产物。

## 快速构建

```powershell
.\scripts\build.ps1
```

执行后会在 `dist/` 目录生成：

```
dist/
  devenv.exe              # 独立可执行文件（~58 KB）
  devenv_standalone.ps1   # 中间生成的独立脚本（~34 KB）
```

## 构建前提

### 工具要求

| 工具 | 版本要求 | 用途 |
|------|----------|------|
| PowerShell | 5.1 或 7.0+ | 运行构建脚本 |
| ps2exe 模块 | 0.5.x | 将 PowerShell 脚本打包为 EXE |

### 安装 ps2exe

```powershell
Install-Module -Name ps2exe -Force -Scope CurrentUser
```

验证安装：

```powershell
Get-Command Invoke-ps2exe
```

## 构建产物说明

### devenv.exe（~58 KB）

独立可执行文件，特点：

- **无外部依赖** — 内联了模块函数和 WSL 探测脚本
- **无需项目目录结构** — 可拷贝到任意位置运行
- **独立运行** — 基于 ps2exe 封装，使用 `[Environment]::GetCommandLineArgs()[0]` 确定自身路径
- **需要 PowerShell 宿主** — 需目标机器安装有 PowerShell 5.1+

### devenv_standalone.ps1（~34 KB）

EXE 的中间生成产物，也是一个可直接运行的独立脚本：

```powershell
powershell -ExecutionPolicy Bypass -File .\dist\devenv_standalone.ps1 check
```

可用于调试或在不支持 ps2exe 的环境中替代 EXE。

## 构建流程

### 步骤说明

```mermaid
flowchart LR
    A[devEnv.ps1] --> C[build.ps1]
    B[DevEnvDoctor.psm1] --> C
    D[wsl_probe.sh] --> C
    C --> E[standalone.ps1]
    E --> F[Invoke-ps2exe]
    F --> G[devenv.exe]
```

构建脚本执行以下步骤：

1. **读取源码** — 读取 `devenv.ps1`（入口脚本）、`DevEnvDoctor.psm1`（模块函数）、`wsl_probe.sh`（WSL 探测脚本）
2. **提取参数块** — 从 `devenv.ps1` 中提取 `[CmdletBinding()]` + `param()` 块（必须位于脚本最顶部）
3. **路径修复** — 针对 EXE 环境修复路径解析逻辑：
   - `$PSCommandPath` 在 ps2exe 中为空 → 回退到 `[Environment]::GetCommandLineArgs()[0]`
   - 移除 `Import-Module` 和模块文件存在性检查
4. **嵌入探测脚本** — `wsl_probe.sh` 通过 Base64 编码内联到脚本中
5. **合并脚本** — 按顺序组装：参数块 → 内联探测脚本 → 模块函数 → 入口逻辑
6. **打包 EXE** — 调用 `Invoke-ps2exe` 将独立脚本编译为 x64 可执行文件

### 路径修复说明

ps2exe 生成的 EXE 在运行时，`$PSCommandPath` 和 `$PSScriptRoot` 均为空字符串。构建脚本自动将源码中的：

```powershell
$ProjectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
```

替换为：

```powershell
$ScriptPath = if ($PSCommandPath) { $PSCommandPath } else { [Environment]::GetCommandLineArgs()[0] }
$ProjectRoot = Split-Path -Parent $ScriptPath
```

### Probe 脚本嵌入

`wsl_probe.sh` 的内容经过 Base64 编码后内联到独立脚本中：

```powershell
$Script:EmbeddedProbeContent = [System.Text.Encoding]::UTF8.GetString(
    [Convert]::FromBase64String('<base64>')
)
```

模块中所有原先通过文件系统加载 `wsl_probe.sh` 的代码均被替换为引用 `$Script:EmbeddedProbeContent`。

## 自定义构建

### 指定输出目录

```powershell
.\scripts\build.ps1 -OutputDir .\my-dist
```

### 不内联 PowerShell 运行时

默认生成的 EXE 需要在目标机器上安装 PowerShell。ps2exe 0.5.x 版本暂不支持内联运行时。

## 测试

### Pester 单元测试

```powershell
# 安装 Pester（如未安装）
Install-Module -Name Pester -Force -Scope CurrentUser

# 运行测试
Invoke-Pester .\tests\DevEnvDoctor.Tests.ps1
```

测试覆盖：

- 模块结构：确认导出函数正确
- CMakePresets 逻辑：验证生成器优先级和编译器选择
- JSON 报告格式：验证输出结构完整

### 手动验证

```powershell
# 验证 check 命令
.\dist\devenv.exe check

# 验证 help 输出（无参数时默认执行 check）
.\dist\devenv.exe

# 验证指定发行版
.\dist\devenv.exe check -Distro Ubuntu-22.04

# 验证 JSON 输出
.\dist\devenv.exe check -JsonOnly -NoColor
```

## 文件清单

| 文件 | 类型 | 说明 |
|------|------|------|
| `scripts/build.ps1` | 构建脚本 | EXE 打包入口 |
| `dist/devenv.exe` | 产物 | 独立可执行文件 |
| `dist/devenv_standalone.ps1` | 中间产物 | 独立运行脚本 |
| `src/DevEnvDoctor.psm1` | 源码 | PowerShell 模块 |
| `src/DevEnvDoctor.psd1` | 源码 | 模块清单 |
| `scripts/devenv.ps1` | 源码 | 脚本入口 |
| `scripts/wsl_probe.sh` | 源码 | WSL 探测脚本 |
