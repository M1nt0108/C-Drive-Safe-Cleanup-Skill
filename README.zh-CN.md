# C 盘安全清理技能（C Drive Safe Cleanup Skill）

[English](README.md) | [简体中文](README.zh-CN.md)

这是一个面向 AI Agent 的 Windows C 盘安全清理技能：先只读分析磁盘构成，找出可重建的缓存和
疑似已卸载软件残留，默认保护 QQ、微信等数据；不确定的残留只移入隔离区，不直接删除；最后
通过清理前后对比和受保护路径复核生成可核验的报告。

这是一个 [Agent Skills](https://agentskills.io/) 技能包，Agent 的入口文件是
[`SKILL.md`](SKILL.md)。脚本全部是纯 PowerShell，不需要安装第三方模块。

## 为什么需要这个技能

“清理 C 盘”不是一条 `del` 命令。一次可靠的清理至少要回答四个问题：

1. 空间到底被什么占用了？
2. 哪些是已安装软件、用户数据、系统组件，必须保留？
3. 哪些可以重新生成，哪些是旧软件残留，需要人工确认？
4. 如何回滚，以及如何证明清理没有破坏受保护的数据？

这个技能把上述工作变成固定流程：

```text
分析（只读）
    -> 查看 plan.csv 和证据
    -> 只批准有证据的旧残留候选
    -> 执行：删除白名单缓存 + 把已审核残留移入隔离区
    -> 验证：对比清理前后空间 + 检查受保护路径 + 生成报告
```

它**不是**注册表清理器、Windows 组件删除器，也不是不看清单的批量删除工具。

## 安全保证

- **默认拒绝**：只有 `config/cache-rules.json` 白名单中的缓存规则才允许永久删除。
- **残留先审核**：旧程序/旧数据目录默认是 `review`，不会自动隔离或删除。
- **聊天数据保护**：默认保护 QQ、微信、Weixin、Tencent、`QQEX`、`WeChat Files`、
  `Tencent Files`、`QQMailPlugin` 及相关名称路径。
- **额外保护**：`-PreserveName` 可以追加用户要求保留的名称。
- **不强制关闭程序**：运行中的进程会触发缓存规则的保护条件，直接跳过，不杀进程。
- **隔离到另一块盘**：审核过的残留用移动而不是删除；目标盘必须不是 C 盘，确保真的释放 C 盘空间。
- **执行前二次检查**：真正执行前再次检查受保护路径。
- **不静默提权**：标准用户无法处理的管理员目录会保留为待处理项，不修改 ACL、不接管所有权。
- **结果可核验**：报告区分“日志记录释放量”和“资源管理器可用空间变化”，并验证受保护路径仍然存在。
- **产物只留在本机**：运行目录包含本机路径、进程名等信息，不要上传到公开仓库。

## 功能

- 基于 C# 的快速目录扫描，记录字节数、文件数、错误数，跳过目录联接/符号链接，不跟踪到其他盘。
- 按顶层目录展示 C 盘构成，并列出最大目录。
- 从 32/64 位 HKLM/HKCU 卸载注册表项读取已安装软件。
- 用进程、服务、启动项、快捷方式、PATH 判断旧目录是否仍被引用。
- 可审计的缓存白名单：每条规则有类别、原因、年龄阈值、进程保护和是否需要管理员权限。
- 疑似残留审核队列：给出存在时间、可信度和来源父目录等证据。
- 生成 Markdown 分析/清理报告以及 JSON/CSV 机器可读文件。
- 隔离清单、路径镜像恢复、部分移动/权限不足状态记录。
- 自包含 PowerShell 测试，GitHub Actions 在 PowerShell 7 和 Windows PowerShell 5.1 上运行。

## 环境要求

- Windows 10 或 Windows 11
- PowerShell 5.1 及以上（Windows PowerShell）或 PowerShell 7 及以上
- `robocopy.exe`（Windows 自带，用于隔离移动）
- 另一块有足够可用空间的磁盘，用于存放隔离区
- 可选：管理员 PowerShell，用于 `requiresAdmin` 的缓存规则

运行技能和测试不需要 Pester、PowerShell Gallery、Node.js 或 Python。

## 安装

把仓库克隆或复制到 Agent 的技能目录。示例：

```powershell
# Open Agent Skills 约定（Codex/DSH 风格技能目录）
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git `
  "$HOME\.agents\skills\c-drive-safe-cleanup"

# Claude Code 技能目录
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git `
  "$HOME\.claude\skills\c-drive-safe-cleanup"
```

如果你的 Agent 有技能管理器，请把仓库作为名为 `c-drive-safe-cleanup` 的技能安装；仓库根目录
已经包含 `SKILL.md`。

只想在本地试用、不安装到技能库：

```powershell
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git D:\c-drive-safe-cleanup
cd D:\c-drive-safe-cleanup
```

## 快速开始

### 1. 只读分析（不修改 C 盘）

```powershell
$skill = "D:\c-drive-safe-cleanup"
$run   = "D:\C-Cleanup-$(Get-Date -Format yyyyMMdd-HHmmss)"

& "$skill\scripts\Invoke-CDriveCleanup.ps1" `
  -Stage Analyze `
  -RunDir $run `
  -PreserveName "QQ", "WeChat", "Steam"
```

运行目录会生成：

```text
analysis.md
plan.json
plan.csv
c-tree-before.csv
installed-apps.csv
processes.csv
services.csv
startup.csv
shortcuts.csv
```

### 2. 审核计划

```powershell
notepad "$run\analysis.md"
Import-Csv "$run\plan.csv" | Where-Object Decision -eq 'review' |
  Sort-Object @{Expression={[int64]$_.SizeBytes};Descending=$true} |
  Select-Object Path,SizeGiB,Category,Reason,Evidence |
  Format-Table -AutoSize -Wrap
```

确认证据后，只批准某一个候选进入隔离区：

```powershell
& "$skill\scripts\Set-CleanupDecision.ps1" `
  -RunDir $run `
  -Path "C:\Program Files (x86)\OldVendor" `
  -Decision quarantine `
  -Reason "旧安装目录；无卸载项、进程、服务或快捷方式；当前版本在 D 盘"
```

用 `-Decision skip` 拒绝候选。手动路径只能是 `quarantine` 或 `skip`，`delete` 会被拒绝。

### 3. 执行已审核的计划

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" `
  -Stage Execute `
  -RunDir $run `
  -QuarantineRoot "D:\C-Cleanup-Quarantine"
```

执行器会写入 `execution-log.csv` 和 `execution-summary.json`。

### 4. 验证并阅读报告

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Verify -RunDir $run -Rescan
Get-Content "$run\cleanup-report.md" -Encoding UTF8
```

`-Rescan` 会再次遍历 C 盘并对比顶层目录大小。不加 `-Rescan` 时验证更快，只检查可用空间快照和
受保护路径。

## 示例提示词

> 帮我分析并清理 C 盘，已卸载软件的残留也清理一下。QQ、微信和它们的聊天记录不要动。先告诉我方案，我同意后再执行。

安装该技能后，Agent 应该：

1. 运行 Analyze；
2. 用中文概述 C 盘构成和审核队列；
3. 在获得用户授权后再批准/执行审核过的计划；
4. 只批准有证据的残留候选；
5. 执行 Execute 并运行 Verify；
6. 汇报清理前后可用空间、受保护路径、隔离区位置和待管理员处理项。

如果用户只说“分析一下 C 盘”，应停在 Analyze，不执行 Execute。

## 判断逻辑

### 自动删除候选

`config/cache-rules.json` 是显式白名单。一条规则可以包含：

| 字段 | 含义 |
|---|---|
| `id` | 稳定规则标识 |
| `path` | 精确路径或通配路径，支持 `%ENV%` 环境变量 |
| `category` | 报告分类，例如“包管理器缓存” |
| `reason` | 为什么该内容可重新生成 |
| `guardProcesses` | 如果其中任一进程在运行，计划标为 `skip` |
| `minAgeDays` | 如果路径最近修改时间晚于阈值，则跳过 |
| `requiresAdmin` | 非管理员执行时保持待处理，不尝试删除 |

默认规则覆盖常见包管理器缓存、GPU 着色器缓存、应用/浏览器缓存（运行中受进程保护）、游戏日志/
缓存、崩溃转储、下载的更新安装包。规则文件可读可编辑，新增规则前必须审核 diff。

### 只进入审核的疑似残留

规划器会检查以下根目录的直接子目录：

`Program Files`、`Program Files (x86)`、`ProgramData`、`%LOCALAPPDATA%\Programs`、
`%LOCALAPPDATA%`、`%APPDATA%`。

同时满足以下条件的目录才会成为 `orphan-candidate` / `review`：

- 大小达到 `orphanMinSizeMB`（默认 20 MiB），最后修改时间早于 `orphanMinAgeDays`（默认 30 天）；
- 不匹配受保护路径、never-auto 列表，不是缓存规则路径的祖先目录；
- 名称/发布者归一化后不匹配任何已安装软件；
- 不匹配任何已安装软件的 `InstallLocation`；
- 没有被运行进程、服务、启动项、快捷方式或 PATH 引用。

候选目录**永远不会自动隔离**。审核时必须检查是否包含用户数据（游戏存档、截图、项目、聊天数据），
以及是否存在没有卸载注册表项的便携应用。拿不准就 `skip`。

### 损坏的 Git 仓库

用户主目录下的大 `.git` 不会自动被当作残留。先显式检查：

```powershell
git -C C:\Users\me rev-parse --is-inside-work-tree
git -C C:\Users\me log -1
git -C C:\Users\me ls-files
git -C C:\Users\me remote -v
git -C C:\Users\me count-objects -vH
```

如果没有任何提交、暂存条目、引用和远程仓库，它可能是一个意外产生的对象库。应按整个目录隔离，
不要在目录里逐个删除对象文件。

## 输出文件

| 文件 | 用途 |
|---|---|
| `analysis.md` | 中文/英文可读的磁盘构成和审核队列摘要（脚本生成英文） |
| `plan.json` | 完整计划：策略快照、受保护状态、条目、汇总 |
| `plan.csv` | 方便表格查看的计划，用于审核决策 |
| `c-tree-before.csv` | 清理前完整目录扫描 |
| `installed-apps.csv` | 卸载注册表项 |
| `processes.csv`、`services.csv`、`startup.csv`、`shortcuts.csv` | 运行时引用证据 |
| `execution-log.csv` | 每次删除/隔离尝试的结果 |
| `execution-summary.json` | 状态计数和日志记录释放量 |
| `c-tree-after.csv` | Verify 使用 `-Rescan` 时的清理后扫描 |
| `verification.json` | 清理前后可用空间和受保护路径复核 |
| `cleanup-report.md` | 最终报告模板 |

完整字段说明见 [`references/output-schema.md`](references/output-schema.md)。

## 自定义

### 单次运行追加保护名称

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Analyze -RunDir $run `
  -PreserveName "QQ", "WeChat", "Steam", "Photos"
```

计划会保存受保护名称快照，Execute 阶段使用同一组名称再次检查。

### 使用自定义策略

复制 [`config/default-policy.json`](config/default-policy.json) 修改后传入：

```powershell
-PolicyPath "D:\my-policy.json"
```

### 增加或调整缓存规则

编辑 `config/cache-rules.json`。规则要尽量窄，写清 `reason`，应用可能运行时加入
`guardProcesses`，并先运行测试：

```powershell
.\tests\Run-Tests.ps1
```

### 恢复隔离的项目

隔离区按 `<QuarantineRoot>\<盘符>\...` 镜像原路径，例如：

```text
C:\Users\me\AppData\Local\OldApp
    -> D:\C-Cleanup-Quarantine\C\Users\me\AppData\Local\OldApp
```

把该目录移动或复制回原 C 盘路径即可。在用户确认不再需要旧软件/旧设置前，保留隔离区。

## 测试

运行自包含测试：

```powershell
.\tests\Run-Tests.ps1
```

测试只在仓库内创建临时沙箱，不接触真实 C 盘，覆盖：

- QQ/微信/Tencent 及额外名称保护；
- never-touch 和个人目录保护；
- 扫描字节总数、文件数和目录联接跳过；
- 缓存规则决策、进程保护和待管理员标记；
- 疑似残留证据和默认 review；
- 手动隔离审批、拒绝手动永久删除；
- 执行日志、隔离移动、部分/管理员处理；
- 验证、报告生成、JSON/Markdown 检查和仓库结构检查。

CI 在 `windows-latest` 上分别用 PowerShell 7 和 Windows PowerShell 5.1 运行同一套测试。

## 仓库结构

```text
.
├── SKILL.md                    # Agent 入口（先读这个）
├── README.md                   # 英文说明
├── README.zh-CN.md             # 本中文说明
├── CHANGELOG.md
├── CONTRIBUTING.md
├── SECURITY.md
├── CODE_OF_CONDUCT.md
├── LICENSE
├── VERSION
├── config/
│   ├── default-policy.json
│   └── cache-rules.json
├── scripts/
│   ├── Invoke-CDriveCleanup.ps1
│   ├── Set-CleanupDecision.ps1
│   ├── CleanupCore.psm1
│   ├── CleanupPlanner.psm1
│   └── CleanupExecutor.psm1
├── references/
│   ├── architecture.md
│   ├── cleanup-catalog.md
│   ├── output-schema.md
│   ├── safety-model.md
│   └── troubleshooting.md
├── examples/
│   ├── plan-review-checklist.md
│   ├── sample-report.md
│   └── sample-agent-prompt.md
├── evals/
│   └── trigger-cases.json
├── tests/
│   └── Run-Tests.ps1
└── .github/
    ├── workflows/ci.yml
    ├── ISSUE_TEMPLATE/
    └── PULL_REQUEST_TEMPLATE.md
```

## 限制与非目标

- **仅 Windows。** 使用 Windows 路径、注册表、WMI/CIM 和 `robocopy`。
- **不清理注册表。** 不删除卸载键或厂商注册表键。
- **不处理 Windows 组件服务。** 不运行 `DISM`、不重置 `WinSxS`、不删除
  `Windows\Installer`、不修改 `DriverStore`。
- **不做数据恢复。** 被永久删除的缓存规则无法由技能恢复；只有隔离区项目可以恢复。
- **不绕过权限。** ACL 保护的目标会留给用户批准后的管理员处理。
- **疑似残留靠启发式判断。** 没有卸载注册表项只是证据，不是结论；必须审核。
- **系统在运行中会变化。** 可用空间会因后台程序变化；报告同时给出日志释放量和实际快照变化。
- **本地产物可能敏感。** `processes.csv` 可能包含命令行。请保持运行目录私有，只公开脱敏示例。

## 隐私

运行目录默认创建在 C 盘之外（例如 D:），里面包含本机路径、用户名、已安装软件名和进程命令行。
不要提交运行目录。仓库只包含通用规则、代码和脱敏示例；测试套件会检查常见个人数据标记。

## 贡献与安全

规则和测试要求见 [`CONTRIBUTING.md`](CONTRIBUTING.md)。安全问题请按
[`SECURITY.md`](SECURITY.md) 私下报告，不要把真实凭据、个人路径或运行日志发到公开 Issue。

## 许可证

MIT，见 [`LICENSE`](LICENSE)。
