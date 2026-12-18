# C Drive Safe Cleanup Skill

[English](README.md) | [简体中文](README.zh-CN.md)

A complete, safety-first agent skill for analyzing and cleaning a Windows C: drive.
It measures disk usage, distinguishes installed software from old remnants, protects QQ/WeChat and
other user-named data, quarantines uncertain leftovers on another volume, and produces a
verifiable cleanup report.

This is an [Agent Skills](https://agentskills.io/) package: the entry point is [`SKILL.md`](SKILL.md).
The scripts are plain PowerShell and work without third-party modules.

## Why this skill exists

“Clean C:” is not a single `del` command. A useful cleanup has to answer four questions:

1. What is actually taking space?
2. Which files are installed applications, user data, or system components that must stay?
3. Which items are safe to regenerate, and which are old software remnants that need review?
4. How do we undo a mistake and prove the cleanup did not damage protected data?

This skill turns that workflow into a repeatable sequence:

```text
Analyze (read-only)
    -> review plan.csv / evidence
    -> approve specific orphan candidates
    -> Execute: delete allowlisted caches + quarantine reviewed remnants
    -> Verify: before/after space + protected-path existence + report
```

It is intentionally **not** a registry cleaner, Windows component remover, or blind disk eraser.

## Safety guarantees

- **Default deny:** only entries from `config/cache-rules.json` can be permanently deleted.
- **Review before quarantine:** old-program candidates start as `review`, never auto-approved.
- **Chat-data protection:** QQ, WeChat, Weixin, Tencent, `QQEX`, `WeChat Files`, `Tencent Files`,
  `QQMailPlugin`, and related path names are protected by default.
- **Extra protection:** `-PreserveName` adds names the user wants kept.
- **No forced closes:** running-process guards skip active caches; apps are not killed.
- **Quarantine on another volume:** reviewed remnants are moved, not deleted; the move must
  actually free C: space.
- **Re-check at execution:** protected paths are checked again immediately before any action.
- **No silent elevation:** admin-owned targets remain pending when running as a standard user.
- **Measured result:** the report separates logged freed bytes from the drive’s observed free-space
  change and verifies protected paths still exist.
- **Local-only artifacts:** plans, logs, and CSV inventories stay in the run folder and may
  contain local paths; do not publish them.

## Features

- Fast C#-backed directory inventory with file counts, byte totals, error counts, reparse-point
  awareness, and no junction following.
- Top-level drive breakdown and largest-directory ranking.
- Installed-application inventory from the 32/64-bit HKLM/HKCU uninstall registry keys.
- Process, service, startup-entry, and shortcut reference checks for orphan candidates.
- Explicit, reviewable cache allowlist with per-rule category, reason, age threshold,
  process guards, and elevation requirement.
- Review queue for old program/data directories with evidence (`ageDays`, confidence, parent,
  no installed/runtime reference).
- Human-readable Markdown analysis and cleanup report plus machine-readable JSON/CSV.
- Quarantine manifests, restore-friendly path mirroring, partial-move handling, and admin-pending
  status.
- Self-contained PowerShell test suite and GitHub Actions CI for PowerShell 7 and Windows
  PowerShell 5.1.

## Requirements

- Windows 10 or Windows 11
- PowerShell 5.1+ (Windows PowerShell) or PowerShell 7+
- `robocopy.exe` (included with Windows) for quarantine moves
- A second volume with enough free space for the quarantine folder
- Optional: administrator PowerShell for `requiresAdmin` cache rules

No Pester, PowerShell Gallery, Node.js, or Python dependency is needed to run the skill or tests.

## Installation

Clone or copy this folder into your agent’s skill directory. Examples:

```powershell
# Open Agent Skills convention (Codex/DSH-style skill folders)
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git `
  "$HOME\.agents\skills\c-drive-safe-cleanup"

# Claude Code skill folder
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git `
  "$HOME\.claude\skills\c-drive-safe-cleanup"
```

If your agent has a skill manager, install the repository as a skill named
`c-drive-safe-cleanup`; the folder contains `SKILL.md` at its root.

For a quick local trial without installing:

```powershell
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git D:\c-drive-safe-cleanup
cd D:\c-drive-safe-cleanup
```

## Quick start

### 1. Analyze without changing C:

```powershell
$skill = "D:\c-drive-safe-cleanup"
$run   = "D:\C-Cleanup-$(Get-Date -Format yyyyMMdd-HHmmss)"

& "$skill\scripts\Invoke-CDriveCleanup.ps1" `
  -Stage Analyze `
  -RunDir $run `
  -PreserveName "QQ", "WeChat", "Steam"
```

The run folder receives:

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

### 2. Review

```powershell
notepad "$run\analysis.md"
Import-Csv "$run\plan.csv" | Where-Object Decision -eq 'review' |
  Sort-Object @{Expression={[int64]$_.SizeBytes};Descending=$true} |
  Select-Object Path,SizeGiB,Category,Reason,Evidence |
  Format-Table -AutoSize -Wrap
```

Only after checking the evidence, approve a specific candidate for quarantine:

```powershell
& "$skill\scripts\Set-CleanupDecision.ps1" `
  -RunDir $run `
  -Path "C:\Program Files (x86)\OldVendor" `
  -Decision quarantine `
  -Reason "Old install; no uninstall entry, process, service, or shortcut; current app is on D:"
```

Use `-Decision skip` to reject a candidate. A manual path can only be `quarantine` or `skip`;
`delete` is rejected for anything that is not an allowlisted cache rule.

### 3. Execute the reviewed plan

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" `
  -Stage Execute `
  -RunDir $run `
  -QuarantineRoot "D:\C-Cleanup-Quarantine"
```

The executor writes `execution-log.csv` and `execution-summary.json`.

### 4. Verify and read the report

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Verify -RunDir $run -Rescan
Get-Content "$run\cleanup-report.md"
```

`-Rescan` walks C: again to compare top-level sizes after cleanup. Omit it for a faster
verification using the drive free-space snapshot and protected-path checks.

## Example agent prompt

> 帮我分析并清理 C 盘，已卸载软件的残留也清理一下。QQ、微信和它们的聊天记录不要动。先告诉我方案，我同意后再执行。

With this skill installed, an agent should:

1. run Analyze;
2. summarize drive composition and the review queue;
3. ask for or confirm authorization for the reviewed plan;
4. approve only evidence-backed candidates;
5. Execute and Verify;
6. report before/after free space, protected paths, quarantine location, and pending admin items.

For a read-only request (“分析一下 C 盘”), stop after Analyze and do not Execute.

## How decisions are made

### Automatic delete candidates

`config/cache-rules.json` is an explicit allowlist. A rule can specify:

| Field | Meaning |
|---|---|
| `id` | Stable rule identifier |
| `path` | Exact path or wildcard path; `%ENV%` variables are expanded |
| `category` | Report group, e.g. `Package manager cache` |
| `reason` | Why this is regenerable |
| `guardProcesses` | If any process is running, plan the rule as `skip` |
| `minAgeDays` | Skip if the path changed too recently |
| `requiresAdmin` | Keep as pending unless Execute runs elevated |

Rules cover common package-manager caches, GPU shader caches, app/browser caches (guarded by
running processes), game logs/caches, crash dumps, and downloaded update installers. The rule
file is intentionally readable and editable; review the diff before adding anything.

### Review-only orphan candidates

The planner looks at direct children of:

`Program Files`, `Program Files (x86)`, `ProgramData`, `%LOCALAPPDATA%\Programs`,
`%LOCALAPPDATA%`, and `%APPDATA%`.

A directory becomes `orphan-candidate` / `review` when it:

- is at least `orphanMinSizeMB` (default 20 MiB) and last changed at least
  `orphanMinAgeDays` (default 30) days ago;
- is not protected, not on the never-auto list, not an ancestor of an allowlisted cache rule;
- has no normalized name/publisher match to an installed application;
- has no path match to an installed `InstallLocation`;
- is not referenced by a running process, service, startup value, shortcut, or PATH.

Candidates are **never auto-quarantined**. The review step must look for user data (game saves,
screenshots, projects, chat data) and current portable apps that may not have an uninstall
registry entry. When in doubt, skip.

### Broken Git repositories

A large `.git` folder in a user home directory is not automatically treated as an orphan.
Check it explicitly before adding a manual quarantine decision:

```powershell
git -C C:\Users\me rev-parse --is-inside-work-tree
git -C C:\Users\me log -1
git -C C:\Users\me ls-files
git -C C:\Users\me remote -v
git -C C:\Users\me count-objects -vH
```

A repository with no commits, no index entries, no refs, and no remotes may be an accidental
object store. Quarantine it as a unit; do not delete object files in place.

## Output files

| File | Purpose |
|---|---|
| `analysis.md` | Human-readable drive composition and review queue |
| `plan.json` | Full plan with policy snapshot, protected state, entries, summary |
| `plan.csv` | Spreadsheet-friendly plan; use this to review decisions |
| `c-tree-before.csv` | Full directory scan before cleanup |
| `installed-apps.csv` | Registry uninstall entries |
| `processes.csv`, `services.csv`, `startup.csv`, `shortcuts.csv` | Runtime reference evidence |
| `execution-log.csv` | One row per attempted delete/quarantine |
| `execution-summary.json` | Counts and logged freed bytes |
| `c-tree-after.csv` | Optional post-cleanup scan when Verify uses `-Rescan` |
| `verification.json` | Before/after free space and protected-path checks |
| `cleanup-report.md` | Final report template |

The full field reference is in [`references/output-schema.md`](references/output-schema.md).

## Customization

### Preserve more names for one run

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Analyze -RunDir $run `
  -PreserveName "QQ", "WeChat", "Steam", "Photos"
```

The plan snapshots the protected list, so Execute re-checks the same names.

### Use a custom policy file

Copy [`config/default-policy.json`](config/default-policy.json), edit it, and pass:

```powershell
-PolicyPath "D:\my-policy.json"
```

### Add or adjust cache rules

Edit `config/cache-rules.json`, keep the rule narrow, add a clear `reason`, add a
`guardProcesses` entry when the app may be active, and run tests before using it:

```powershell
.\tests\Run-Tests.ps1
```

### Restore a quarantined item

Quarantine mirrors the original path below `<QuarantineRoot>\<Drive>\...`. For example:

```text
C:\Users\me\AppData\Local\OldApp
    -> D:\C-Cleanup-Quarantine\C\Users\me\AppData\Local\OldApp
```

Move or copy that folder back to its original C: path. Keep the quarantine until the user
confirms nothing old is needed.

## Tests

Run the self-contained test suite:

```powershell
.\tests\Run-Tests.ps1
```

It creates a temporary sandbox, never touches the real C: drive, and checks:

- QQ/WeChat/Tencent and extra-name protection;
- never-touch and personal-path guards;
- scanner byte totals and reparse-point skipping;
- cache-rule decisions, process guards, and admin-pending marking;
- orphan candidate evidence and review-only defaults;
- manual quarantine approval, refusal of manual permanent deletion;
- execution logs, quarantine movement, partial/admin handling;
- verification, report generation, JSON/Markdown hygiene, and repository structure.

CI runs the same tests under PowerShell 7 and Windows PowerShell 5.1 on `windows-latest`.

## Repository layout

```text
.
├── SKILL.md                    # Agent entry point (load this first)
├── README.md                   # This guide
├── README.zh-CN.md             # Simplified Chinese guide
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

## Limits and non-goals

- **Windows only.** The skill uses Windows paths, registry, WMI/CIM, and `robocopy`.
- **No registry cleaning.** It does not delete uninstall keys or vendor registry keys.
- **No Windows component servicing.** It never runs `DISM`, resets `WinSxS`, removes
  `Windows\Installer`, or edits `DriverStore`.
- **No data recovery.** Permanently deleted cache rules cannot be restored by the skill; only
  quarantine items are recoverable.
- **No elevation bypass.** ACL-protected targets are reported for a user-approved admin pass.
- **Heuristic orphan detection.** A missing registry entry is evidence, not proof. Review is
  mandatory.
- **Live systems change.** Free space can move because of background apps; the report shows both
  logged bytes and the observed free-space snapshot.
- **Local artifacts may be sensitive.** `processes.csv` can include command lines. Keep run
  folders private; publish only sanitized examples.

## Privacy

Run folders are created outside C: (for example on D:) and contain local paths, usernames,
installed program names, and process command lines. Do not commit them. The repository contains
only generic rules, code, and sanitized examples; the test suite checks for common personal-data
markers.

## Contributing and security

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for rule and test expectations.
Report security issues privately as described in [`SECURITY.md`](SECURITY.md); do not paste real
credentials, personal paths, or run logs into a public issue.

## License

MIT. See [`LICENSE`](LICENSE).
