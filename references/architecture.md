# Architecture

## Files

```text
scripts/
  Invoke-CDriveCleanup.ps1   CLI: Analyze / Execute / Verify
  Set-CleanupDecision.ps1    review helper for plan decisions
  CleanupCore.psm1           scanner, policy, registry/runtime inventory
  CleanupPlanner.psm1        cache rules, orphan candidates, plan persistence
  CleanupExecutor.psm1       delete/quarantine, verification, Markdown report
config/
  default-policy.json
  cache-rules.json
```

## Data flow

```text
Invoke-CDriveCleanup.ps1 -Stage Analyze
  |
  +-- Get-CleanupPolicy / Get-CleanupCacheRules
  +-- Get-CleanupDriveSpace
  +-- Invoke-CleanupDirectoryScan  --> c-tree-before.csv
  +-- Get-CleanupInstalledApps     --> installed-apps.csv
  +-- Get-CleanupProcesses         --> processes.csv
  +-- Get-CleanupServices          --> services.csv
  +-- Get-CleanupStartupEntries    --> startup.csv
  +-- Get-CleanupShortcutTargets   --> shortcuts.csv
  +-- Get-CleanupProtectedState    --> plan.json (protectedState)
  +-- New-CleanupPlan              --> plan.json / plan.csv
  +-- Write-AnalysisMarkdown       --> analysis.md

Set-CleanupDecision.ps1
  +-- Set-CleanupPlanDecision      --> updated plan.json / plan.csv

Invoke-CDriveCleanup.ps1 -Stage Execute
  +-- Invoke-CleanupExecution
        +-- protected re-check
        +-- cache-rule delete OR robocopy quarantine
        +-- execution-log.csv / execution-summary.json

Invoke-CDriveCleanup.ps1 -Stage Verify
  +-- Invoke-CleanupVerification
        +-- free-space before/after
        +-- protected-path re-check
        +-- optional full rescan
        +-- verification.json
        +-- Write-CleanupReport --> cleanup-report.md
```

## Scanner

`CleanupCore.psm1` embeds a small C# `CDriveCleanup.TreeScanner` class. It:

- walks directories iteratively to avoid recursion limits;
- counts regular file bytes and file counts;
- records errors per directory instead of aborting;
- skips reparse-point directories (junctions/symlinks) and marks them
  `ReparseSkipped = true`, so a D:-targeted WeChat junction is never counted as C: usage and is
  never traversed for deletion;
- computes `Measure(path)` without double-counting parent/child frames.

## Policy

`default-policy.json` is snapshotted into each plan. Protected names are compiled into a
path-component regex; protected templates are expanded from environment variables. The
`neverTouch*` and `personalRootTemplates` lists apply to manual quarantine additions. The
`neverAutoCandidateNames` list keeps known system/shared/game-data folders out of the heuristic
review queue.

## Planner

`Get-CleanupCachePlanEntries` resolves each rule path, deduplicates, finds stats in the scan
index, and applies protected/process/age/admin checks. `Get-CleanupOrphanCandidates` builds the
review queue from direct children of the configured roots and emits evidence in each entry.
`New-CleanupPlan` combines both, assigns IDs, snapshots the policy, and stores a summary.

## Executor

`Invoke-CleanupExecution` loads `plan.json` and processes only entries with decision `delete` or
`quarantine`.

- `delete` requires `Source = cache-rule` and `CanDelete = true`;
- `quarantine` uses `robocopy /MOVE` to a different volume and compares stats before/after;
- `Skipped-NeedsAdmin`, `Blocked-Admin`, `Partial`, `Missing`, `Refused`, and `Error` are
  recorded distinctly.

`Invoke-CleanupVerification` compares the before snapshot with current free space, checks every
protected path (including reparse targets), optionally rescans, and writes the final report.

## Extending safely

1. Add or adjust a cache rule in `config/cache-rules.json`.
2. Add tests for the new rule's guard/age/admin behavior in `tests/Run-Tests.ps1`.
3. Run `tests/Run-Tests.ps1` under both PowerShell 7 and Windows PowerShell 5.1.
4. Do not add a broad wildcard rule such as `AppData\*\cache`; keep rules product/path-specific.
5. Do not add a delete path for a whole vendor directory; use orphan review + quarantine.
