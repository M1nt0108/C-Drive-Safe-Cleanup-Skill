---
name: c-drive-safe-cleanup
description: "Safely analyze and clean a Windows C: drive by measuring top-level usage, identifying uninstalled-software remnants and regenerable caches, protecting QQ/WeChat and other user-named data, quarantining ambiguous leftovers on another volume, and producing a verified report. Use for Chinese requests such as 清理C盘、分析C盘、释放C盘空间、清理已卸载软件残留, especially when chat data must be preserved."
license: MIT
compatibility: "Windows 10/11 with PowerShell 5.1+ or PowerShell 7+; robocopy is required for quarantine moves."
metadata:
  version: "1.1.0"
  author: "M1nt0108"
---

# C Drive Safe Cleanup

Analyze a Windows C: drive, remove only high-confidence regenerable caches/logs, quarantine
ambiguous old-program remnants on another volume, preserve protected user data, and verify the
result with measured before/after snapshots.

This skill is for **analysis plus reviewed cleanup**. It is not a blind disk eraser and not a
registry cleaner.

## Operating rules

1. **Analyze first.** Start with `-Stage Analyze`. Do not run `-Stage Execute` until the user has
   authorized cleanup of the reviewed plan, or their current policy already gives that authority.
2. **Default deny.** Only entries whose source is `cache-rule` may be permanently deleted.
   Everything else must be `skip` or `quarantine`; manual paths can never be `delete`.
3. **Protect chat data by default.** QQ, WeChat, Weixin, Tencent, `QQEX`, `WeChat Files`,
   `Tencent Files`, `QQMailPlugin`, and related names are blocked by the policy. If the user names
   more things to keep, pass them with `-PreserveName` or add them to a policy copy.
4. **Never hard-delete user data, system components, or program installs.** Do not touch
   `WinSxS`, `System32`, `DriverStore`, `Windows\Installer`, `ProgramData\Package Cache`, personal
   folders, Recycle Bin, credentials, or an installed application's main directory.
5. **Quarantine uncertain items.** Old-program candidates are only `review` by default. Approve
   one with `Set-CleanupDecision.ps1` after checking the evidence. Quarantine must be on a
   different volume so moving files actually frees C: space.
6. **Do not close apps or kill processes.** Cache rules with a running-process guard are skipped
   automatically. Do not force-delete their files.
7. **Do not elevate silently.** If not running as administrator, entries with
   `requiresAdmin` or ACL denial stay pending. Report them; only rerun elevated if the user's
   policy and request allow it.
8. **Do not publish run artifacts.** Plans and logs contain local paths, process names, and
   application names. Keep run folders local; commit only sanitized examples.

## Quick start

Set paths once in PowerShell:

```powershell
$skill = "C:\path\to\c-drive-safe-cleanup"
$run   = "D:\C-Cleanup-$(Get-Date -Format yyyyMMdd-HHmmss)"
```

### 1. Analyze (read-only)

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Analyze -RunDir $run
```

For additional protection:

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Analyze -RunDir $run `
  -PreserveName "Steam", "Photos", "MyProjects"
```

The default policy already protects QQ/WeChat/Tencent. The scan can take several minutes and
may need 100–200 MB of free space on the run drive for CSV/JSON reports.

### 2. Review

Read these files in the run folder:

- `analysis.md`: drive composition, largest directories, plan counts, review queue.
- `plan.csv`: one row per proposed action. Check `Source`, `Action`, `Decision`, `BlockedReason`.
- `c-tree-before.csv`: full directory inventory. Use it to find large hidden folders such as an
  accidental `.git` object store.
- `installed-apps.csv`, `processes.csv`, `services.csv`, `startup.csv`, `shortcuts.csv`:
  evidence for whether an old directory is still referenced.

For each `orphan-candidate`, decide from evidence. A safe approval needs all of:

- no installed-app match in the uninstall registry;
- no running process, service, startup entry, or shortcut target;
- no cache-rule ownership;
- no user data (saves, projects, chat history, documents, screenshots);
- old enough to be a real leftover, and the user did not ask to keep it.

Approve only reviewed paths:

```powershell
& "$skill\scripts\Set-CleanupDecision.ps1" -RunDir $run `
  -Path "C:\Program Files (x86)\OldVendor" `
  -Decision quarantine `
  -Reason "Old install; no uninstall entry, process, service, or shortcut; current app is on D:"
```

Use `-Decision skip` to reject a candidate. Use `-Decision quarantine` for a manually reviewed
path that is not in the plan yet. Never add a manual path as `delete`.

Useful review checks:

```powershell
Import-Csv "$run\plan.csv" | Where-Object Decision -eq 'review' |
  Sort-Object @{Expression={[int64]$_.SizeBytes};Descending=$true} |
  Select-Object Path,SizeGiB,Category,Reason,Evidence |
  Format-Table -AutoSize -Wrap
```

### 3. Execute (only after authorization)

Check that the quarantine volume has more free space than the planned quarantine bytes plus a
small buffer. Then run:

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Execute -RunDir $run `
  -QuarantineRoot "D:\C-Cleanup-Quarantine"
```

`-QuarantineRoot` is required when the plan has quarantine decisions. The executor writes
`execution-log.csv` and `execution-summary.json` and rechecks protected paths before acting.

### 4. Verify and report

```powershell
& "$skill\scripts\Invoke-CDriveCleanup.ps1" -Stage Verify -RunDir $run -Rescan
```

This writes `verification.json` and `cleanup-report.md`. Present the result in the user's
language: before/after free space, what was quarantined, what was permanently removed, protected
paths still present, remaining admin/locked items, and the quarantine/restore location.

## What is safe to delete automatically

Only entries loaded from `config/cache-rules.json` are eligible for `delete`. They are
regenerable caches, logs, crash dumps, or downloaded update installers. Typical examples:
package-manager caches, GPU shader caches, app/browser caches when the app is closed, and old
game logs.

Even for these rules:

- a path matching the protected-name guard becomes `skip`;
- a running-process guard becomes `skip`;
- a `minAgeDays` rule skips young files;
- an admin-only rule stays `Skipped-NeedsAdmin` when not elevated.

If the user wants to clean an unlisted cache, do **not** add it as a delete rule on the fly.
Quarantine it instead, or update a policy/rule file and review the diff before running again.

## What must be quarantined, not deleted

- Old program folders in `Program Files`, `Program Files (x86)`, or `ProgramData` with no
  installed-app or runtime references.
- Old app-data or updater folders whose owner cannot be identified confidently.
- Broken or abandoned Git repositories. Check `git rev-parse --is-inside-work-tree`,
  `git log -1`, `git ls-files`, `git remote -v`, and `git count-objects -vH` before approving.
- Anything the user might want to restore or inspect.

Quarantine mirrors the original path under `<QuarantineRoot>\<Drive>\...`. For example,
`C:\Users\demo\AppData\Local\OldApp` becomes
`D:\C-Cleanup-Quarantine\C\Users\demo\AppData\Local\OldApp`.

If robocopy copied the whole directory but the source could not be deleted because of ACLs,
the executor removes the duplicate quarantine copy and reports `Blocked-Admin`. If only some
files moved, it keeps the quarantine copy and reports `Partial`.

## Key files

- `config/default-policy.json`: protected names, protected path templates, never-touch and
  personal-path guards, candidate thresholds.
- `config/cache-rules.json`: explicit allowlist of regenerable delete candidates.
- `scripts/Invoke-CDriveCleanup.ps1`: Analyze / Execute / Verify CLI.
- `scripts/Set-CleanupDecision.ps1`: review helper; updates `plan.json` and `plan.csv`.
- `scripts/CleanupCore.psm1`: scanner, policy guards, registry/process/shortcut inventory.
- `scripts/CleanupPlanner.psm1`: cache-rule matching and orphan-candidate review queue.
- `scripts/CleanupExecutor.psm1`: quarantine, deletion, verification, report writer.

Read next when needed:

- [Safety model](references/safety-model.md)
- [Cleanup catalog](references/cleanup-catalog.md)
- [Architecture](references/architecture.md)
- [Output schema](references/output-schema.md)
- [Troubleshooting](references/troubleshooting.md)

## Failure handling

- **Protected path appears in a plan**: never override the guard. Inspect why it matched and
  fix the plan or rule instead.
- **Access denied / `Blocked` / `Blocked-Admin`**: record it as pending; do not change ACLs or
  take ownership without explicit user permission.
- **Quarantine volume full or same drive**: stop before Execute and choose another volume.
- **App running / guard skip**: leave it; do not close the app just to increase the number.
- **Free-space increase exceeds logged bytes**: report both numbers; do not claim system-managed
  or background changes as your own deletion.
- **Unclear orphan candidate**: `skip` it. A conservative report is better than a wrong cleanup.

## Definition of done

- `analysis.md`, `plan.json`, `plan.csv` exist.
- Every executed path was either a `cache-rule` delete or an explicitly reviewed quarantine.
- `execution-log.csv` records status and freed bytes.
- `verification.json` confirms protected paths still exist.
- `cleanup-report.md` exists and the final response states what was permanent vs recoverable,
  where quarantine lives, and what remains pending admin/locked.
