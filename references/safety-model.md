# Safety model

The skill is built around **evidence, reversibility, and least privilege**. Disk cleanup is a
destructive operation, so the default is always “do not act”.

## Layers of protection

### 1. Protected names and paths

`config/default-policy.json` protects path components by name and explicit environment-expanded
templates. The default names include `Tencent`, `QQ`, `QQEX`, `QQMailPlugin`, `WeChat Files`,
`WeChat`, `Weixin`, `xwechat_files`, and QQ game updaters. Default protected templates cover
QQ/WeChat/Tencent directories in Roaming, Local, LocalLow, Documents, ProgramData, Program
Files, Program Files (x86), and Public Documents.

`Test-CleanupProtectedPath` is called in three places:

- when building a cache-rule plan entry;
- when building the orphan candidate queue;
- immediately before Execute acts on any entry.

The plan also snapshots the policy and extra `-PreserveName` values so a later Execute cannot
silently lose the protection.

### 2. Default-deny plan decisions

Every entry has `Source`, `Action`, `Decision`, and `CanDelete`.

| Source | Allowed decision(s) |
|---|---|
| `cache-rule` | `delete`, `quarantine`, `skip` |
| `orphan-candidate` | `review`, `quarantine`, `skip` |
| `manual-review` | `quarantine`, `skip` |

Only `cache-rule` entries have `CanDelete = true`. `Set-CleanupPlanDecision` rejects a `delete`
decision for anything else, and Execute rechecks `Source` + `CanDelete` before permanent
deletion.

### 3. Never-touch and personal-path guards for manual additions

Manual quarantine decisions are rejected when the path:

- matches the protected-name/path policy;
- is a Windows/system/shared directory or has a never-touch component such as `WinSxS`,
  `WindowsApps`, `System32`, `DriverStore`, `Installer`, `Common Files`, `Package Cache`,
  `Microsoft`, or `$Recycle.Bin`;
- is under a personal root such as Documents, Desktop, Downloads, Pictures, Videos, Music,
  OneDrive, Saved Games, `.ssh`, or `.gnupg`;
- is outside the plan target root, is a drive root, or is a reparse point;
- is not on disk.

Cache rules under `Documents\WebView\Cache` or browser data under `AppData\Local\Microsoft` are
handled as explicit allowlisted rules, not as manual additions. That is why cache-rule
execution does not use the never-touch guard.

### 4. Reversible quarantine

Reviewed leftovers are moved to another volume with `robocopy /MOVE`. The quarantine path mirrors
the original path:

```text
<QuarantineRoot>\<DriveLetter>\<relative path from target root>
```

The executor:

1. checks the quarantine volume is outside the target root and not the same volume;
2. checks free space is at least planned quarantine bytes + 256 MiB;
3. copies with `/COPY:DAT /DCOPY:DAT /XJ /R:0 /W:0`;
4. compares source and destination stats;
5. treats a fully intact source as `Blocked-Admin` and removes the duplicate quarantine copy;
6. treats a partially moved source as `Partial` and keeps the quarantine copy;
7. records status and bytes in `execution-log.csv`.

### 5. Running-process guards

Cache rules may list process names. If any matching process is running, the entry is planned as
`skip` with `process-running: ...`. The skill does not close apps, kill processes, or force
unlock files. Browser caches are guarded by Chrome/Edge/Steam processes for this reason.

### 6. Elevation is explicit, never silent

The tool runs as the current user. Rules with `requiresAdmin` stay in the plan with
`BlockedReason = requires-elevation` and Execute records `Skipped-NeedsAdmin`. ACL-protected
quarantine moves are reported as `Blocked-Admin`. The skill never changes ACLs, takes ownership,
creates scheduled tasks, or launches an elevated process.

## What is never deleted by the skill

- `C:\Windows` system files, `WinSxS`, `System32`, `SysWOW64`, `DriverStore`, `Windows\Installer`
- `ProgramData\Package Cache`, application install folders in `Program Files*`
- personal documents, pictures, videos, music, game saves, screenshots, projects
- Recycle Bin contents
- installed application main directories
- QQ/WeChat/Tencent paths, including their caches (even though they may be large)
- arbitrary paths added by a user without review
- registry keys, services, scheduled tasks, credentials, or ACLs

## Evidence standard for orphan approval

An `orphan-candidate` is a lead, not a verdict. Before setting `quarantine`:

1. Check `installed-apps.csv` for a matching app, publisher, install location, or uninstall path.
2. Check `processes.csv`, `services.csv`, `startup.csv`, `shortcuts.csv` for references.
3. Check whether the folder holds user data: saves, projects, screenshots, chat data, documents,
   licenses, or credentials.
4. Check whether an installed app elsewhere (for example D:) is the current copy of the same
   vendor/product; old C: copies can be safe when the new path is confirmed.
5. For `.git`, inspect commits, index entries, refs, remotes, and object count as described in
   the README. Quarantine the whole repository, never individual objects.

When any of these is unclear, use `skip`.

## Recovery

Keep the quarantine folder until the user confirms that no old app or setting is needed. Restore
by moving the mirrored folder back to the original C: path. Caches deleted by `cache-rule` are
not backed up; they are expected to regenerate or re-download.
