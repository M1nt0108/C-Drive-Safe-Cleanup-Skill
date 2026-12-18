# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project uses
[Semantic Versioning](https://semver.org/).

## [1.1.0] - 2026-12-19

### Added

- Simplified Chinese guide: `README.zh-CN.md`.
- Language switch links between the English and Chinese README files.

### Changed

- Repository renamed to `M1nt0108/C-Drive-Safe-Cleanup-Skill`; clone, contribution, and security
  links were updated.

## [1.0.0] - 2026-12-19

### Added

- Initial release of the `c-drive-safe-cleanup` Agent Skill.
- Read-only Analyze stage with a fast C#-backed C: directory scanner and CSV/JSON inventory.
- Installed-app, process, service, startup-entry, and shortcut evidence collection.
- Default QQ/WeChat/Tencent protected-name and protected-path policy.
- Explicit `cache-rules.json` allowlist with categories, reasons, process guards, age thresholds,
  and admin-only flags.
- Orphan-candidate review queue with evidence and review-only default decisions.
- `Set-CleanupDecision.ps1` validation helper for approving quarantine or skipping candidates.
- Execute stage with allowlisted cache deletion, robocopy quarantine moves to another volume,
  protected-path re-checks, partial/ACL handling, and execution logs.
- Verify stage with before/after free-space snapshots, protected-path verification, optional
  rescan, JSON verification, and Markdown report generation.
- Self-contained test suite with synthetic sandbox, GitHub Actions CI for PowerShell 7 and
  Windows PowerShell 5.1.
- README, SKILL.md, references, examples, evals, security/contribution docs, issue templates, and
  MIT license.

### Security

- Manual paths cannot be permanently deleted; only cache-rule entries have `CanDelete = true`.
- Default policy protects QQ/WeChat/Tencent and refuses system, shared, and personal roots for
  manual quarantine.
- Reparse points are never followed by the scanner or accepted as manual quarantine targets.
