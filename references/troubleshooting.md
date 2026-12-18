# Troubleshooting

## Scan is slow

A full C: scan may take several minutes on a machine with hundreds of thousands of files and
large `WinSxS`/driver trees. This is expected. The scanner uses an iterative C# walker and
records inaccessible directories instead of stopping. `c-tree-before.csv` is usually 40–60 MB.

If the disk is nearly full, put `-RunDir` on another volume (the default tries D: when present).

## Access denied / `Blocked` / `Blocked-Admin`

This is normal for:

- `C:\Windows\Temp` packages owned by SYSTEM;
- `Program Files (x86)\Google\GoogleUpdater` and EdgeUpdate caches owned by Administrators;
- `ProgramData\Intel\...\Logs`;
- old folders left with an ACL that only grants read/execute to `Users`;
- files held by a running service or driver.

Do not change ACLs or take ownership automatically. Report them as pending. If the user’s policy
allows an elevated pass, rerun the same reviewed plan from an elevated PowerShell; cache rules
with `requiresAdmin` are recorded as `Skipped-NeedsAdmin` in a standard run.

## Quarantine move reports `Partial`

Robocopy copied files but could not delete every source file. The destination copy is kept and
the source remainder is reported. Check `execution-log.csv` and `RemainingBytes`; do not delete
the source remainder manually unless it is safe and authorized.

If the entire source stayed intact, the executor reports `Blocked-Admin` and removes the
duplicate destination copy so it does not consume D: space for no benefit.

## Quarantine says same drive / not enough free space

Quarantine must be on a different volume from the target root. `-QuarantineRoot D:\...` is
correct for C: cleanup. If the destination volume lacks planned bytes + 256 MiB, choose another
volume or quarantine fewer reviewed items. Do not force a same-volume move and claim C: space
was freed.

## A cache rule is skipped with `process-running: ...`

The application is active. Leave it alone. If the user wants that cache cleaned, they can close
the app themselves and rerun Analyze; do not kill the process or force-unlock its files.

## A browser cache is skipped

Chrome, Edge, and Steam caches have process guards. They are not cleaned while those apps are
running. This is intentional to avoid disrupting an active session. Close the app only if the
user asks, then rerun Analyze.

## A candidate is a false positive

Common reasons:

- a portable app without an uninstall registry entry;
- a localized uninstall name with an English directory name;
- game saves/screenshots in AppData;
- vendor shared folders used by an installed suite;
- a service/scheduled task reference not covered by basic process/service/shortcut checks.

Use `Set-CleanupDecision.ps1 -Decision skip -Reason "..."`. Do not add a manual delete. If the
same false positive repeats, consider adding its exact directory name to
`neverAutoCandidateNames` in a policy copy, with tests.

## WeChat Files is a junction and looks empty in the scan

The scanner skips reparse-point directories to avoid counting another volume as C: usage. The
protected-state snapshot records `IsReparsePoint = true` and `LinkTarget`, and Verify checks that
the target still exists. Do not follow it with a delete. If the user asks where chat data lives,
report the link target rather than treating the zero C: size as absence of data.

## Free-space change differs from logged bytes

The drive free-space change is a live snapshot and may include background writes, pagefile or
system-managed activity. The report shows both `ExecutionFreedBytes` (logged actions) and
`FreeIncreaseBytes` (observed). Do not claim the difference as manually freed space. The
top-level scan delta is usually the best manual-cleanup attribution.

## `plan.csv` vs `plan.json`

`plan.csv` is for reading/spreadsheet review. Use `Set-CleanupDecision.ps1` to change decisions;
it updates `plan.json` and re-exports `plan.csv`. Editing only the CSV will not affect Execute.

## Manual path rejected

Check the error:

- protected path -> matches QQ/WeChat/Tencent or an extra `-PreserveName`;
- never-touch -> Windows/shared/system component;
- personal path -> Documents/Desktop/Downloads/etc.;
- outside target root -> the path is not under the plan target root;
- reparse point -> junction/symlink is refused for manual quarantine.

This is intentional. Choose another path or update the policy with tests, not by bypassing the
guard.

## Tests fail in CI

Run `pwsh -NoProfile -File tests/Run-Tests.ps1` and
`powershell -NoProfile -File tests/Run-Tests.ps1`. Check:

- PowerShell version is 5.1+;
- the test sandbox under the repo was cleaned up (`.test-sandbox-*` is gitignored);
- no other process is locking the test folder;
- JSON files are valid (`ConvertFrom-Json`).
