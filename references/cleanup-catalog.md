# Cleanup catalog

This catalog explains what the default rules target, what is left alone, and how the orphan
review queue is produced. It is documentation, not a license to delete anything outside the
allowlist.

## 1. Regenerable cache rules (`cache-rules.json`)

### Package manager caches

- `%LOCALAPPDATA%\uv\cache` — uv Python package cache
- `%LOCALAPPDATA%\pip\cache` — pip HTTP/download cache
- `%LOCALAPPDATA%\npm-cache` — npm cache

These are safe to remove when no package-manager process is using them. They re-download.

### GPU shader caches

- `%LOCALAPPDATA%\NVIDIA\DXCache`
- `%LOCALAPPDATA%Low\Intel\ShaderCache`

Drivers regenerate them. A few files may be locked while the driver is active; a `Partial`
result is normal and no attempt is made to force unlock them.

### Application and editor caches

- NVIDIA App CEF cache
- JianyingPro media/browser cache (guarded by `JianyingPro`)
- Tencent Docs Service Worker cache (guarded by `TDAppDesktop`)
- Bambu Studio WebView cache (guarded by `BambuStudio`)
- ichat CEF caches (guarded by `ichat`)
- ACLOS web cache
- Baidu Netdisk cache (guarded by running Baidu processes)
- NetEase UU WebView cache (guarded by UU processes)
- Lenovo app store cache/logs and device-center logs
- WPS logs and downloaded component caches (guarded by WPS processes)
- Doubao downloaded update package and embedded-browser cache
- Adobe media cache files (guarded by Adobe media processes)
- Sogou input method cache
- old WebView cache under `Documents\WebView\Cache`
- VS Code and Cursor caches/VSIX downloads/crash reports (guarded by the editor process)
- Chrome/Edge/Steam browser caches (guarded by their running processes)

Project files, saves, account data, settings, and installed extension code are not included.

### Game logs and caches

- UAGame logs, CDN content cache, UI cache
- Teamfight Tactics logs
- PUBG crash dumps, coherence cache, logs

Replays (`Demos`), screenshots, kill cams, and game saves are deliberately not targeted.

### Downloaded update installers

- Doubao update download
- WPS downloaded installers
- pending vivo pcsuite installer
- Comfy Desktop updater
- VoiceStudio updater
- Arduino IDE updater
- r2modman updater
- Xmind auto-updater downloads

These are re-downloadable. Guards keep the rule from touching an updater while its app is
running.

### Admin-only cache rules

- `%PROGRAMFILES(X86)%\Google\GoogleUpdater\crx_cache`
- `%PROGRAMFILES(X86)%\Microsoft\EdgeUpdate\Download`
- `%PROGRAMDATA%\Intel\Intel Extreme Tuning Utility\Logs`
- `%SystemRoot%\Temp\*MpCommU` older than 30 days (stale Defender platform packages)

When not elevated these are recorded as `Skipped-NeedsAdmin`; they are not reported as freed.

## 2. Orphan review queue

The planner examines direct children of the usual program/data roots. It flags a directory only
when all of the following are true:

- size >= `orphanMinSizeMB` (20 MiB by default);
- last change older than `orphanMinAgeDays` (30 days by default);
- not a reparse point, protected path, never-auto name, or ancestor/owner of a cache rule;
- no normalized name/publisher match to installed apps;
- no installed `InstallLocation` match;
- no process, service, startup, shortcut, or PATH reference.

Every result is `Decision = review`, `Action = quarantine`, `CanDelete = false`.

Typical true positives seen in real audits:

- old vendor program directory left after moving the current app to D:;
- abandoned launcher with several old app versions;
- old IDE caches/settings after the IDE was removed;
- old application-data folder whose app has no uninstall entry, process, shortcut, or startup
  reference;
- broken `.git` object store in a user profile.

Typical false positives that must be skipped or inspected:

- portable apps that do not register an uninstall entry;
- game saves or screenshots in AppData;
- vendor shared plug-in folders used by an installed creative suite;
- current apps whose uninstall registry name is localized (Chinese display name with an English
  folder name);
- folders referenced only by a running service or a scheduled task not covered by the basic
  reference check.

This is why a candidate is never auto-approved.

## 3. What should not be manually deleted

| Location | Why |
|---|---|
| `C:\Windows\WinSxS` | component store; use supported servicing tools, not manual deletion |
| `C:\Windows\System32\DriverStore` | driver packages and rollback; removing can break devices |
| `C:\Windows\Installer` | MSI cache used for repair/uninstall |
| `C:\ProgramData\Package Cache` | installer payloads used for repair/uninstall |
| `C:\Windows\Temp` in general | may contain in-use installer/update files; only explicit stale rules are targeted |
| `C:\Windows\SoftwareDistribution` | Windows Update state; use Disk Cleanup/DISM if appropriate |
| Recycle Bin | may contain user files; leave it to the user |
| Browser profiles | bookmarks, cookies, passwords, extensions; only guarded cache subfolders are targeted |
| `Documents`, Desktop, Pictures, Videos, Music | user data |
| Installed app directories | removing by hand breaks uninstall/update |
| Registry uninstall keys | registry cleaning is out of scope and can break repair |

## 4. Real-world evidence examples (sanitized)

- A user-home `.git` had no commits, no index entries, and no remotes, yet 51,803 loose objects
  took 6.3 GiB. It was quarantined as a unit.
- An old `Program Files (x86)\Thunder Network` folder from 2021 remained while the registered
  current Xunlei install was on D: and the active process used a shared BHO directory. The old
  folder was quarantined; the shared active directory was not touched.
- A GPU driver updater cached an old 2025 driver package under
  `ProgramData\NVIDIA Corporation\...\UpdateFramework\ota-artifacts\grd`; the older cache was
  quarantined while the newer app-update cache stayed.
- A user profile contained several Take-Two launcher versions from 2022–2023, with no
  uninstall entry, process, shortcut, or startup reference; the whole launcher directory was
  quarantined.
- Some old folders were owned by `Administrators` or `SYSTEM` and could not be deleted by a
  standard user. The skill reported them as `Blocked-Admin` instead of changing ACLs.

These examples illustrate evidence patterns; the tool must re-check each machine.
