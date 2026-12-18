# Output schema

All outputs are written into the run folder chosen with `-RunDir`. The folder is intentionally
outside the cleanup target volume.

## `plan.json`

Top-level fields:

| Field | Meaning |
|---|---|
| `SchemaVersion` | Currently `1` |
| `RunId` | Run folder name / ID |
| `CreatedAt`, `UpdatedAt` | ISO timestamps |
| `TargetRoot` | Target volume root, normally `C:\` |
| `Policy` | Snapshot of the policy used for the plan |
| `ExtraPreserveNames` | Extra `-PreserveName` values |
| `IsAdministratorAtPlan` | Whether analysis ran elevated |
| `BeforeSpace` | `Drive`, `TotalBytes`, `FreeBytes`, `UsedBytes`, `Time` |
| `ProtectedState` | Protected path snapshot used by Verify |
| `Entries` | Action entries |
| `Summary` | Counts and byte totals |

Entry fields:

| Field | Meaning |
|---|---|
| `Id` | `cache-0001`, `orphan-0001`, or `manual-0001` |
| `Source` | `cache-rule`, `orphan-candidate`, or `manual-review` |
| `RuleId` | Cache rule ID, if any |
| `Path` | Absolute normalized path |
| `Action` | `delete` or `quarantine` |
| `Decision` | `delete`, `quarantine`, `review`, or `skip` |
| `Category` | Report group |
| `Reason` | Human explanation |
| `SizeBytes`, `FileCount` | Measured at analysis/approval time |
| `LastWriteUtc` | Last-write timestamp |
| `RequiresAdmin` | True for admin-only cache rules |
| `GuardProcesses` | Process names that block the rule |
| `BlockedReason` | e.g. `protected-path`, `process-running: chrome`, `requires-elevation`, `needs-review` |
| `Evidence` | Strings such as `ageDays=...`, `confidence=high`, `parent=...` |
| `CanDelete` | True only for cache-rule entries |

Summary fields:

`Entries`, `CacheEntries`, `OrphanCandidates`, `DeleteEntries`, `DeleteBytes`,
`QuarantineEntries`, `QuarantineBytes`, `ReviewEntries`, `ReviewBytes`, `SkipEntries`,
`PendingAdminEntries`, `PendingAdminBytes`.

## `plan.csv`

Flattened version of the plan for spreadsheet review:

`Id, Source, Path, Action, Decision, Category, SizeBytes, SizeGiB, FileCount, RequiresAdmin,
BlockedReason, RuleId, Reason, Evidence`

Do not edit this CSV directly to approve actions. Use `Set-CleanupDecision.ps1`, which validates
the path and rewrites both `plan.json` and `plan.csv`.

## `execution-log.csv`

One row per attempted decision:

| Column | Meaning |
|---|---|
| `Time` | Local timestamp |
| `Id` | Plan entry ID |
| `Action` | `delete` or `quarantine` |
| `Source` | Plan source |
| `Path` | Original path |
| `QuarantinePath` | Destination if moved, otherwise empty |
| `Category`, `Reason` | Plan metadata |
| `BeforeBytes` | Measured before action |
| `FreedBytes` | Before minus remaining |
| `RemainingBytes` | Files left at source |
| `Files` | File count at start |
| `Status` | `Removed`, `Moved`, `Partial`, `Blocked`, `Blocked-Admin`, `Skipped-NeedsAdmin`, `Missing`, `Refused`, or `Error` |
| `Note` | Detail (e.g. robocopy code, locked/ACL reason) |

## `execution-summary.json`

`SchemaVersion`, `StartedAt`, `FinishedAt`, `IsAdministrator`, `QuarantineRoot`, `Actions`,
`Moved`, `Removed`, `Partial`, `NeedsAdmin`, `Errors`, `FreedBytes`, `Files`.

## `verification.json`

| Field | Meaning |
|---|---|
| `Time`, `RunId`, `TargetRoot` | Identification |
| `BeforeFreeBytes`, `AfterFreeBytes`, `FreeIncreaseBytes` | Observed drive change |
| `BeforeUsedBytes`, `AfterUsedBytes` | Used-space snapshot |
| `ExecutionFreedBytes` | Logged action bytes (may differ from observed free change) |
| `Actions`, `Moved`, `Removed`, `Partial`, `NeedsAdmin` | Counts |
| `Protected` | Per-path `Exists`, `IsReparsePoint`, `LinkTarget`, `TargetExists`, `BeforeBytes`, `AfterBytes`, `DeltaBytes`, `BeforeFiles`, `AfterFiles` |
| `Rescanned` | Whether `-Rescan` ran |

## `cleanup-report.md`

Generated Markdown with:

1. Summary table (free/used before/after).
2. Logged execution totals and counts.
3. Execution actions table.
4. Protected paths table (including reparse/junction notes).
5. Top-level directory sizes when a rescan is available.
6. Next steps and artifact list.

The final user-facing answer may be translated/summarized by the agent, but should preserve:
before/after numbers, permanent vs recoverable actions, quarantine location, protected-path
verification, and pending admin/locked items.

## Status interpretation

| Status | Meaning |
|---|---|
| `Removed` | Cache path fully removed |
| `Moved` | Quarantine move complete |
| `Partial` | Some bytes freed; remaining source is locked/ACL-protected |
| `Blocked` | Nothing freed (locked/access denied) |
| `Blocked-Admin` | Source could not be removed by current user; duplicate quarantine copy was cleaned up |
| `Skipped-NeedsAdmin` | Admin-only rule was not attempted in a standard-user run |
| `Skipped-Protected` | Protected guard fired |
| `Missing` | Path vanished before action |
| `Refused` | Guard refused an unsafe/non-allowlisted action |
| `Error` | Unexpected error captured in `Note` |
