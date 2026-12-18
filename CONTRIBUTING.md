# Contributing

Thanks for improving C Drive Safe Cleanup.

## Development setup

```powershell
git clone https://github.com/M1nt0108/C-Drive-Safe-Cleanup-Skill.git c-drive-safe-cleanup
cd c-drive-safe-cleanup
.\tests\Run-Tests.ps1
```

Run the tests under both PowerShell 7 and Windows PowerShell 5.1 when changing scripts or rules.
No external PowerShell modules are required.

## Rules for cache-rule changes

A new or changed `config/cache-rules.json` rule must:

- target a specific product/path, not a broad wildcard like `AppData\*\cache`;
- explain why the data is regenerable in `reason`;
- include `guardProcesses` when the app may be running;
- use `requiresAdmin: true` if the target is normally ACL-protected;
- keep settings, account data, projects, saves, screenshots, and extension code out of the path;
- be covered by a test in `tests/Run-Tests.ps1`.

Never add an installed app's whole directory, a Windows system directory, or a vendor-wide
directory as a delete rule. Reviewed old programs belong in quarantine.

## Policy changes

- Keep QQ/WeChat/Tencent protection by default. Changes that weaken the default need a strong
  rationale and updated tests.
- Protected templates should use environment variables where possible rather than a hard-coded
  username.
- Never add a personal path, machine name, email address, or token to the repository.

## Code style

- PowerShell 5.1-compatible syntax; avoid `??`, ternary operators, and PS7-only cmdlets.
- Use `Set-StrictMode -Version 1.0` as in existing modules and handle missing object properties
  carefully.
- Keep functions small and named with approved PowerShell verbs.
- Return generic lists with `.ToArray()` and avoid accidentally unrolling a single result.
- Preserve the distinction between `delete`, `quarantine`, `review`, and `skip`.

## Pull requests

Before opening a PR:

- [ ] `tests/Run-Tests.ps1` passes under PowerShell 7.
- [ ] `tests/Run-Tests.ps1` passes under Windows PowerShell 5.1.
- [ ] Docs and CHANGELOG are updated.
- [ ] No real run folder, personal path, username, token, or machine name is included.
- [ ] New behavior has a test and a safety explanation.

Use the repository issue templates for bugs/features and keep reports sanitized.
