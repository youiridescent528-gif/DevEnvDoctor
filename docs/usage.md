# DevEnvDoctor 操作使用文档

## 概述

DevEnvDoctor 是一款 Windows + WSL 开发环境自动诊断与修复工具。它能够：

- 检测 Windows 侧：PowerShell 版本、管理员权限、WSL 安装状态、Git、CMake
- 检测 WSL 侧：发行版状态、C++ 编译器、构建工具、Python、Java、代理配置
- 自动安装缺失工具包
- 生成环境评分（0–100）和就绪等级
- 一键生成 CMakePresets.json

## 运行方式

### EXE 模式（推荐）

从 `dist/devenv.exe` 直接运行：

```powershell
.\dist\devenv.exe <command> [options]
```

EXE 完全独立运行，无需任何依赖文件。内部已内联模块函数和 WSL 探测脚本。

### 脚本模式

需要项目完整结构，通过 `scripts/devenv.ps1` 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 <command> [options]
```

脚本模式适合开发和调试场景。

## 命令详解

### check — 环境检测

执行全面的 Windows + WSL 环境诊断。

```powershell
# 默认检测（目标 WSL 发行版：Ubuntu）
.\devenv.exe check

# 指定 WSL 发行版
.\devenv.exe check -Distro Ubuntu-22.04

# 指定输出目录
.\devenv.exe check -OutputDir ./my-reports

# 仅输出 JSON 报告（不生成 Markdown）
.\devenv.exe check -JsonOnly

# 仅输出 Markdown 报告（不生成 JSON）
.\devenv.exe check -MdOnly

# 无颜色输出（适合重定向到文件或 CI）
.\devenv.exe check -NoColor
```

#### Windows 侧检测项

| 检测项 | 说明 |
|--------|------|
| PowerShell 版本 | 检查是否 ≥ 7.0 |
| 管理员权限 | 检测是否以管理员身份运行 |
| WSL 安装 | 检查 wsl.exe 是否存在及版本 |
| Git for Windows | 检查 git 命令是否存在及版本 |
| CMake for Windows | 检查 cmake 命令是否存在及版本 |

#### WSL 侧检测项

| 检测项 | 说明 |
|--------|------|
| 发行版状态 | 目标发行版是否存活 |
| Ubuntu 版本 | `lsb_release` 获取版本号 |
| g++ | GNU C++ 编译器 |
| clang++ | LLVM C++ 编译器 |
| cmake | 跨平台构建工具 |
| make | GNU Make |
| ninja | Ninja 构建系统 |
| java | Java 运行时 |
| javac | Java 编译器 |
| python3 | Python 3 解释器 |
| 代理检测 | `http_proxy` / `https_proxy` 等环境变量 |

### fix — 自动修复

检测 WSL 中缺失的开发工具，通过 `apt` 自动安装。

```powershell
# 检测并安装缺失工具
.\devenv.exe fix

# 指定目标发行版
.\devenv.exe fix -Distro Ubuntu-22.04
```

执行流程：

1. 运行 `check` 检测缺失工具
2. 验证 WSL 中 `sudo -n true`（密码无需交互）
3. 检测 localhost 代理（WSL NAT 模式不支持）→ 自动临时禁用
4. 执行 `sudo apt update`
5. 执行 `sudo apt install -y <缺失包>`
6. 重新运行 `check` 并更新报告

包名映射：

| WSL 工具 | apt 包名 |
|----------|----------|
| g++ | g++ |
| clang++ | clang |
| cmake | cmake |
| make | make |
| ninja | ninja-build |
| java | default-jre |
| javac | default-jdk |
| python3 | python3 |

### doctor — 一键流程

整合 check → fix → recheck → score 为一个命令。

```powershell
# 一键流程（交互式确认）
.\devenv.exe doctor

# 自动模式（跳过确认提示，适合 CI）
.\devenv.exe doctor -Yes
```

执行流程：

```
doctor
  ├─ Step 1/4: 运行 check 诊断
  ├─ Step 2/4: 若分数 < 100，询问是否执行 fix
  ├─ Step 3/4: 安装缺失包（如确认）
  └─ Step 4/4: 重新 check → 显示最终评分
```

### preset — 生成 CMakePresets.json

根据 WSL 中检测到的工具链生成 CMakePresets.json（version 6）。

```powershell
.\devenv.exe preset
```

生成器优先级：

1. **Ninja** — 如果 WSL 中安装了 `ninja`
2. **Unix Makefiles** — 回退方案

编译器优先级：

1. **clang/clang++** — 如果 WSL 中检测到 `clang++`
2. **gcc/g++** — 回退方案

生成的 preset 包含 debug 和 release 两个配置，输出到项目根目录和 `reports/` 目录。

### report — 生成报告

从上次 `check` 的缓存数据重新生成报告。

```powershell
# 重新生成 JSON + Markdown 报告
.\devenv.exe report

# 仅重新生成 Markdown
.\devenv.exe report -MdOnly

# 仅重新生成 JSON
.\devenv.exe report -JsonOnly
```

如果未找到缓存的 `report.json`，会自动执行 `check`。

## 参数参考

### 全局参数

| 参数 | 类型 | 默认值 | 说明 |
|------|------|--------|------|
| `-Distro` | string | `Ubuntu` | 目标 WSL 发行版名称 |
| `-OutputDir` | string | `reports/` | 报告输出目录 |
| `-JsonOnly` | switch | off | 仅生成 JSON 报告 |
| `-MdOnly` | switch | off | 仅生成 Markdown 报告 |
| `-NoColor` | switch | off | 禁用彩色输出 |
| `-Yes` | switch | off | 自动确认（跳过交互提示） |

### 命令位置参数

```powershell
devenv.exe <command> [options]

# command 取值：check, fix, report, preset, doctor
# 不指定时默认执行 check
```

## 评分体系

### 评分规则

| 类别 | 满分 | 评分条件 |
|------|------|----------|
| WSL 运行中 | 25 | 发行版存活且可响应 |
| C++ 编译器 | 20 | g++ 或 clang++ 存在 |
| 构建工具 | 20 | cmake(8) + make(6) + ninja(6) |
| Python 3 | 10 | python3 存在 |
| Java | 10 | java(5) + javac(5) |
| PowerShell 7+ | 10 | 运行在 PowerShell 7+ |
| Git | 5 | Windows 侧 Git 已安装 |

### 就绪等级

| 分数 | 等级 | 含义 |
|------|------|------|
| 85–100 | **Pro** | 开发环境完善，可直接开发 |
| 60–84 | **Ready** | 核心工具具备，有少量缺失 |
| 0–59 | **Beginner** | 关键组件缺失严重，需修复 |

## 输出文件格式

### report.json

```json
{
  "timestamp": "2026-05-15T00:20:14.3361500+08:00",
  "summary": "WARN",
  "score": 90,
  "readinessLevel": "Pro",
  "distro": "Ubuntu",
  "windows": {
    "powershell": { "version": "5.1.26100.8457", "admin": false },
    "wsl": { "exists": true, "version": "WSL 版本: 2.7.3.0", "distros": "..." },
    "git": { "Exists": true, "Version": "git version 2.54.0" },
    "cmake": { "Exists": false, "Version": null }
  },
  "wsl": {
    "alive": true,
    "distroVersion": "24.04",
    "tools": {
      "g++": { "exists": true, "version": "g++ (Ubuntu 13.3.0) 13.3.0" },
      "clang++": { "exists": true, "version": "Ubuntu clang version 18.1.3" }
    }
  },
  "advice": [
    "PowerShell 5.1 is below 7.0. Upgrade to PowerShell 7+ for full support."
  ]
}
```

### report.md

Markdown 格式，包含：Windows 环境表格、WSL 环境表格、工具状态与得分、代理信息、建议列表。

## 常见问题

### WSL 相关

#### WSL 未安装

```
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

以管理员身份运行：

```powershell
wsl --install
```

#### 指定发行版未找到

```powershell
wsl --install -d Ubuntu-22.04
```

#### WSL 无法启动

先手动尝试：

```powershell
wsl -d Ubuntu
```

如果卡住，重启 WSL：

```powershell
wsl --shutdown
```

### sudo 相关

#### sudo 需要密码

在 WSL 中执行一次：

```bash
sudo -v
```

然后重新运行 `fix` 或 `doctor`。

### 代理相关

#### apt update 因代理挂起

```powershell
# 检查 WSL 中的代理变量
wsl -- echo "$http_proxy"

# 手动禁用代理执行 apt
wsl -- sudo env -u http_proxy -u https_proxy apt update
```

DevEnvDoctor 的 `fix` 命令会自动检测 localhost 代理并临时禁用。

### 权限相关

#### 脚本 Access Denied

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 check
```

#### 需要管理员权限

部分操作（如 WSL 安装）需要管理员身份。右键 PowerShell → 以管理员身份运行。

## 技术说明

### UTF-8 编码

所有 WSL 交互使用 `System.Text.Encoding.UTF8` 编码，确保中/日文 Windows 环境下输出正确。

### WSL 调用方式

命令通过 base64 编码写入临时文件，再经由 `wsl.exe -d <Distro> -- bash -c "base64 -d <path> | bash"` 执行，避免跨进程引号转义问题。

### 颜色输出

默认启用彩色输出。在 CI 环境或重定向到文件时，建议使用 `-NoColor` 参数。
