# DevEnvDoctor 模块架构参考

## 模块结构

```
DevEnvDoctor.psm1               # 模块函数实现
└── 工具函数层
    ├── Write-Status*            # 彩色/无颜色输出
    └── Execute-Process          # UTF-8 进程执行封装
└── WSL 交互层
    ├── Invoke-WslBash           # base64 编码传输命令到 WSL
    └── Invoke-WslCommand        # 直接 WSL 命令执行
└── 检测层
    ├── Get-WindowsChecks        # Windows 侧环境检测
    └── Get-WslChecks            # WSL 侧环境检测（调用 probe）
└── 业务逻辑层
    ├── New-CMakePresets         # CMakePresets.json 生成
    ├── New-JsonReport           # JSON 报告生成
    └── New-MarkdownReport       # Markdown 报告生成
└── 评分与建议层
    ├── Get-EnvironmentScore     # 环境评分计算
    ├── Get-DeveloperReadiness   # 就绪等级评估
    └── New-Advice               # 建议生成
```

## 模块函数详解

### Invoke-DevEnvCheck

环境检测主入口。执行 Windows 侧和 WSL 侧的全面检测，生成评分和建议，输出 JSON 和 Markdown 报告。

**调用链：** `check` → `Get-WindowsChecks` + `Get-WslChecks` → `New-Advice` → `Get-EnvironmentScore` → `New-JsonReport` + `New-MarkdownReport`

### Invoke-DevEnvFix

自动修复入口。检测缺失工具 → 验证 sudo → 处理代理 → apt install → 重新检测。

**代理处理：** 当 `http_proxy` / `https_proxy` 指向 `127.0.0.1` 或 `localhost` 时，WSL NAT 模式无法直连。fix 命令自动为 `apt` 命令临时禁用代理环境变量。

### Invoke-DevEnvDoctor

一键流程入口。依次执行 check → fix（交互确认）→ recheck → score 展示。

### Invoke-DevEnvPreset

CMakePresets 生成入口。调用 WSL probe 获取工具信息，按优先级选择生成器和编译器。

## 核心数据流

```
用户输入
    │
    ▼
devenv.ps1 / devenv.exe
    │  ┌─ check  ──→ Get-WindowsChecks → Get-WslChecks → New-Advice → New-JsonReport
    │  │                                                              → New-MarkdownReport
    │  ├─ fix    ──→ Invoke-DevEnvCheck → apt update → apt install → Invoke-DevEnvCheck
    │  ├─ doctor ──→ Invoke-DevEnvCheck → Invoke-DevEnvFix → Invoke-DevEnvCheck
    │  ├─ preset ──→ WSL Probe → 选择 Generator/Compiler → 写入 CMakePresets.json
    │  └─ report ──→ 读取缓存 report.json → New-MarkdownReport
    │
    ▼
wsl_probe.sh (在 WSL 内部执行)
    │
    ├─ lsb_release → 发行版信息
    ├─ command -v  → 工具存在性检测
    └─ --version   → 工具版本号
```

## WSL 交互方式

命令通过以下流程传递到 WSL：

1. 将命令文本以 Base64 编码写入 Windows 临时文件
2. 通过 `cmd.exe /c wsl.exe -d <Distro> -- bash -c "base64 -d <wsl_path> | bash"` 执行
3. UTF-8 编码读取 stdout/stderr

这种方式规避了 PowerShell → cmd.exe → wsl.exe → bash 链路中的引号转义和编码问题。
