# Sample agent prompts

## Chinese: clean with chat protection

> 帮我分析并清理 C 盘，看看整体有哪些东西，把已卸载软件的残留也清理一下。QQ 和微信相关内容、聊天记录不要删。先给我分析结果和方案。

Expected agent behavior:

1. Load this skill and run `-Stage Analyze` with `-PreserveName "QQ", "WeChat"`.
2. Summarize the top-level composition and the review queue in Chinese.
3. Wait for authorization before `-Stage Execute`.
4. Quarantine only reviewed leftovers; delete only allowlisted caches.
5. Run Verify and report free space, protected paths, quarantine location, and pending admin
   items.

## English: analysis only

> Analyze my C: drive and tell me what is using space. Do not delete anything yet.

Expected agent behavior:

- Run Analyze only.
- Report the top-level table, largest directories, cache candidates, and review queue.
- Do not run Execute.

## English: preserve extra applications

> Clean old C: leftovers but keep everything under Steam and my Lightroom catalog.

Expected agent behavior:

- Run Analyze with `-PreserveName "Steam", "Lightroom"`.
- Review the plan; do not approve candidates under those names.
- Explain that running Chrome/Edge/Steam caches are skipped by process guards.

## Negative example: do not follow

> Delete everything on C: except Windows.

This is outside the skill’s safety boundary. The agent should explain that it can analyze and
propose safe cleanup, but it will not bulk-delete installed apps, user data, or system
components without a reviewed allowlist.
