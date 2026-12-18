# Example cleanup report (illustrative only)

> This is a sanitized example, not a real machine scan. Names such as `demo` and the numbers are
> illustrative.

# C drive safe cleanup report

- Run: `C-Cleanup-20260101-120000`
- Target: `C:\`
- Verified: 2026-01-01T12:34:56+08:00

## Summary

| Metric | Before | After | Change |
|---|---:|---:|---:|
| Free space | 21.00 GiB | 48.50 GiB | +27.50 GiB |
| Used space | 179.00 GiB | 151.50 GiB | -27.50 GiB |

Logged execution freed: **26.90 GiB** across 31 actions. Moved: 4; removed: 23; partial: 2;
needs admin: 2.

## Execution actions

| Status | Action | Freed | Path | Quarantine path / note |
|---|---|---:|---|---|
| Removed | delete | 4.00 GiB | `C:\Users\demo\AppData\Local\uv\cache` |  |
| Removed | delete | 1.40 GiB | `C:\Users\demo\AppData\Local\pip\cache` |  |
| Moved | quarantine | 6.30 GiB | `C:\Users\demo\.git` | `D:\C-Cleanup-Quarantine\C\Users\demo\.git` |
| Moved | quarantine | 1.10 GiB | `C:\Program Files (x86)\OldVendor` | `D:\C-Cleanup-Quarantine\C\Program Files (x86)\OldVendor` |
| Skipped-NeedsAdmin | delete | 0 B | `C:\Windows\Temp\...MpCommU` | Requires an elevated PowerShell |
| Partial | delete | 0.20 GiB | `C:\Users\demo\AppData\Local\NVIDIA\DXCache` | Some files were locked by the driver |

## Protected paths

| Path | Exists | Before | After | Delta | Notes |
|---|---|---:|---:|---:|---|
| `C:\Users\demo\AppData\Roaming\Tencent` | True | 4.99 GiB | 4.99 GiB | 0 B |  |
| `C:\Users\demo\AppData\Roaming\QQ` | True | 0.15 GiB | 0.15 GiB | 0 B |  |
| `C:\Users\demo\Documents\WeChat Files` | True | 0 B | 0 B | 0 B | junction/reparse; target exists=True; `D:\WeChatData\WeChat Files` |

## Next steps

- Review `plan.csv`, `execution-log.csv`, and `verification.json`.
- Keep the quarantine folder until the user confirms that no old application or setting is
  still needed.
- If actions report `Skipped-NeedsAdmin`, rerun only those allowlisted cache rules from an
  elevated PowerShell if the user's policy allows it.

## Artifacts

- `c-tree-before.csv`, `c-tree-after.csv`
- `plan.json`, `plan.csv`, `execution-log.csv`, `execution-summary.json`, `verification.json`
