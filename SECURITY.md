# Security Policy

## Supported versions

| Version | Supported |
|---|---|
| 1.x | Yes |

## Reporting a vulnerability

Do not open a public issue for a vulnerability that could cause data loss, privilege escalation,
or exposure of local paths/credentials. Use the repository's GitHub **Security → Report a
vulnerability** private advisory flow, or contact the maintainer through the GitHub profile.

Please include:

- the affected version and PowerShell version;
- the rule/policy and path shape (redact usernames and secrets);
- a minimal reproduction using the synthetic test sandbox;
- the expected safety property that failed.

Do not include real run folders, `processes.csv`, tokens, passwords, private keys, or personal
file contents. A sanitized `execution-log.csv` or test case is enough.

## Security design

- The skill never asks for or stores GitHub/Windows credentials.
- The skill does not modify ACLs, take ownership, install software, create scheduled tasks, or
  elevate itself.
- Only `cache-rule` entries can be permanently deleted. Manual and orphan candidates require
  explicit quarantine approval.
- Protected-name/path checks run at plan time and again immediately before execution.
- Quarantine requires a different volume and preserves the mirrored path for recovery.
- `tests/Run-Tests.ps1` checks for common personal-data markers and JSON/Markdown hygiene.

If you find a rule that can delete user data, an installed app, a protected path, or a system
component, treat it as a security/data-safety bug.
