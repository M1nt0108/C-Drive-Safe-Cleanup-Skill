## Summary

Describe the change and the user problem it solves.

## Safety

- [ ] No new arbitrary permanent-delete path
- [ ] Protected QQ/WeChat/Tencent defaults remain intact
- [ ] New cache rule has a specific path, reason, and process guard where needed
- [ ] No real personal paths, usernames, tokens, or run artifacts included

## Tests

- [ ] `tests/Run-Tests.ps1` passes under PowerShell 7
- [ ] `tests/Run-Tests.ps1` passes under Windows PowerShell 5.1
- [ ] Docs/CHANGELOG updated if behavior changed

## Notes

Anything reviewers should know about false positives, elevation, or recovery.
