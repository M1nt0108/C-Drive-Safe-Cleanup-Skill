# Plan review checklist

Use this before setting any `orphan-candidate` to `quarantine`.

## For every candidate

- [ ] `Source` is `orphan-candidate` or the path was added by me after inspection.
- [ ] The path is under `Program Files`, `Program Files (x86)`, `ProgramData`, or an AppData
      root. It is not a drive root, Windows folder, shared Common Files, or a junction.
- [ ] `installed-apps.csv` has no current app, publisher, install location, or uninstall path
      that owns this folder.
- [ ] `processes.csv`, `services.csv`, `startup.csv`, and `shortcuts.csv` have no reference.
- [ ] The folder is not user data: no saves, projects, screenshots, chat history, documents,
      licenses, or credentials.
- [ ] If an installed copy exists elsewhere (e.g. D:), I confirmed the C: copy is the old one
      and not a shared runtime.
- [ ] The reason recorded in the plan explains the evidence.
- [ ] If uncertain: **skip**.

## Special cases

### Broken `.git` repository

- [ ] `git -C <path> rev-parse --is-inside-work-tree` works or the `.git` folder exists.
- [ ] `git -C <path> log -1` shows no commits (or the repository is clearly abandoned).
- [ ] `git -C <path> ls-files` shows no staged paths.
- [ ] `git -C <path> remote -v` shows no remote.
- [ ] `git -C <path> count-objects -vH` shows the large loose object count.
- [ ] The user has no project that depends on this repository.
- [ ] Quarantine the whole `.git` folder, never individual object files.

### Old install shadowed by a current install on another drive

- [ ] The installed app's `UninstallString` / `InstallLocation` points to the current drive.
- [ ] No running process or service points at the old C: folder.
- [ ] The old folder's timestamp predates the current install.
- [ ] The current install does not load DLLs/plugins from the old folder.
- [ ] If it might be a shared runtime, skip and ask the user.

### Game data

- [ ] The folder does not contain `Saved`, `SaveGames`, `Demos`, `Screenshots`, `KillCams`, or
      user-created content.
- [ ] Cache rules may clean logs/CDN caches, but the orphan queue should not be used to delete
      saves.
- [ ] If unsure, skip.
