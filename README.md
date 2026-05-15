# DevEnvDoctor

Windows + WSL 开发环境自动诊断与修复工具。一键检测 Windows 和 WSL 开发工具链完整性，自动安装缺失组件，生成环境评分报告。

## 功能

| 命令 | 说明 |
|------|------|
| `check` | 诊断 Windows 侧和 WSL 侧的开发环境，生成 JSON / Markdown 双格式报告 |
| `fix` | 检查 WSL 中缺失的工具包，自动通过 `apt` 安装 |
| `doctor` | 一键流程：check → fix → recheck → score |
| `preset` | 根据 WSL 中检测到的工具链生成 `CMakePresets.json` |
| `report` | 从上次检查的缓存数据重新生成报告 |

## 安装方式

### 方式一：直接使用 EXE（推荐）

`dist/devenv.exe` 是独立可执行文件，无需安装 PowerShell 模块或依赖文件，拷贝到任意目录即可运行。

```powershell
.\dist\devenv.exe check
```

### 方式二：install.ps1 一键安装

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

该脚本会自动执行 doctor 模式（check → fix → recheck → score）。

### 方式三：直接调用脚本

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\devenv.ps1 check
```

需要 PowerShell 5.1 或 7.0+，且脚本需在项目根目录下运行。

## 使用方法

### 默认参数运行诊断

```powershell
.\devenv.exe check
```

### 指定 WSL 发行版

```powershell
.\devenv.exe check -Distro Ubuntu-22.04
```

### 自动修复缺失工具

```powershell
.\devenv.exe fix
```

### 一键流程（推荐）

```powershell
.\devenv.exe doctor
```

### 自动确认模式（跳过交互提示，适合 CI）

```powershell
.\devenv.exe doctor -Yes
```

### 生成 CMakePresets.json

```powershell
.\devenv.exe preset
```

### 仅输出 JSON 报告

```powershell
.\devenv.exe check -JsonOnly
```

### 无颜色输出（适合 CI 日志）

```powershell
.\devenv.exe check -NoColor
```

## 输出

运行 `check` 或 `fix` 后：

```
reports/
  report.json       # 机器可读的 JSON 报告
  report.md         # 人类可读的 Markdown 报告
```

### 评分体系

| 项目 | 满分 | 说明 |
|------|------|------|
| WSL 运行中 | 25 | 目标发行版存活且可响应 |
| C++ 编译器 | 20 | g++ 或 clang++ 存在 |
| 构建工具 | 20 | cmake(8) + make(6) + ninja(6) |
| Python 3 | 10 | python3 存在 |
| Java | 10 | java(5) + javac(5) |
| PowerShell 7+ | 10 | 运行在 PowerShell 7.x 环境 |
| Git | 5 | Windows 侧 Git 已安装 |

### 开发者就绪等级

| 分数范围 | 等级 | 说明 |
|----------|------|------|
| 85–100 | **Pro** | 开发环境完善 |
| 60–84 | **Ready** | 核心工具具备，有少量缺失 |
| 0–59 | **Beginner** | 关键组件缺失严重 |

## 项目结构

```
DevEnvDoctor/
  install.ps1              # 一键安装入口
  dist/
    devenv.exe             # 独立可执行文件
    devenv_standalone.ps1  # 独立脚本（EXE 生成中间产物）
  scripts/
    devenv.ps1             # 脚本入口
    wsl_probe.sh           # WSL 探测脚本
    build.ps1              # EXE 打包脚本
  src/
    DevEnvDoctor.psm1      # PowerShell 模块
    DevEnvDoctor.psd1      # 模块清单
  tests/
    DevEnvDoctor.Tests.ps1 # Pester 单元测试
  reports/                 # 报告输出目录
  docs/                    # 技术文档
  LICENSE                  # MIT 许可
```

## 常见问题

| 问题 | 解决方案 |
|------|----------|
| `wsl: command not found` | 管理员身份运行 `wsl --install` 后重启 |
| `The specified distro not found` | 运行 `wsl --install -d Ubuntu` |
| `sudo: a password is required` | 在 WSL 中先执行 `sudo -v` 缓存凭据 |
| `apt update` 挂起/缓慢 | 检查代理设置：`wsl -- echo "$http_proxy"` |
| 脚本报 Access Denied | 使用 `-ExecutionPolicy Bypass` 参数 |

## 运行要求

- Windows 10 2004+ / Windows 11
- PowerShell 5.1+（推荐 7.0+）
- WSL 2 + Linux 发行版（默认 Ubuntu）
- WSL 发行版需为默认用户配置 `sudo`

## 许可

MIT License
