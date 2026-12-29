# Safety

[Get started](index.md) · [What it cleans](what-it-cleans.md) · [Usage](usage.md)

## Before a check

A check waits for your selection before running cleanup tasks on your projects or apps.

**Before any cleanup prompt, even `check` and `apps` can permanently delete old reports and trim history and `schedule.log`.** Use `--skip clean.reports` to preserve them. `--only` alone still allows [automatic cleanup](configuration.md#automatic-report-cleanup). macup still attempts to write a new report and history entry.

Checks can update local caches, query update services including app feeds, and start configured Claude MCP servers. This also applies to scheduled checks. Add `check.mcp` to `skip` to exclude server checks. On startup, commands outside `storage` can migrate a legacy LaunchAgent.

**`clean` and `all` can permanently delete files without asking.** Both default to `safe` unless you change `--level` or `clean_level`. A single interactive choice can take effect as soon as you press Return. **`clean --pick` skips confirmation** even for aggressive and opt-in items. Check each action first. The summary counts direct deletions as freed. Shared blocks can make the actual gain smaller. Trashing leaves data on disk until the Trash is emptied. Stopping a program can lose unsaved work.

**Review each [cleanup pick](scripting.md#cleanable-items) again before use.** A folder key can stay the same when its contents change. In particular, picking `clean.trash` can permanently delete new arrivals, including files moved there by `storage trash` since the check.

## Storage inspection and moves

- [Scan one folder](storage.md) without update checks, a routine log or a cleanup prompt. A deep check still writes a report with names. Scan exclusions leave independent checks and cleanup tasks enabled.
- [Comparisons](storage.md#compare-two-scans) write totals locally. [Review](storage.md#review-a-file) can write a private key. Tokens have no expiration. Protect them like the files they authorize.
- **`storage trash` acts immediately.** It uses same-volume moves with no permanent deletion fallback. It can move personal files, supported apps and explicitly selected data, including preferences. A running process or shared data can escape detection. Quit the app, check backups and read [app validation limits](storage.md#inspect-installed-apps) first.
- Each move stands alone. [Check both locations and any recovery folder](storage.md#recover-a-move) after a failure. Never overwrite a replacement. Emptying the Trash, including through a cleanup task, can make recovery impossible.

## Only listed cache folders

Ordinary cache cleanup leaves settings, chat history, keys, `gradle.properties`, Maven's `settings.xml`, browser profiles and pending app updates alone. Symlinks are never followed. Every path is checked against an allow-list again right before it is deleted.

For direct cleanup, macup opens the parent directory without following links below your home folder and runs removal relative to that directory. A renamed parent cannot redirect the operation through a replacement link. Moving an item to the Trash requires search and write access to its destination, without listing the folder. Ordinary moves to the Trash refuse to overwrite an existing entry. If the source and Trash are on different volumes, the move fails and the source stays in place.

The exceptions go to the Trash, when explicitly selected: what a deleted app left (its background programs, their folders and its data), the containers of apps that are no longer installed (your own dev builds too), the data of an editor workspace whose folder is gone, Claude Code chats of folders that are gone, or old ones archived in Claude.app or never opened there, and a merged Claude Code worktree. Backups and unfinished writes of AI coding tools go to the Trash as well, in a plain `clean` too. The full list: [What it cleans](what-it-cleans.md#only-after-macup-check-never-with-enable).

## Pinned versions

Versions named in `.nvmrc`, `.tool-versions`, `.python-version`, `package.json` (`volta`, `engines`), virtualenvs and similar files are kept. A pin without the patch (`20.5`) keeps the newest `20.5.x`.

If a version file cannot be read, a scan fails, a package manifest contains invalid JSON or a project scan exceeds 2,000 matching files, `clean.old_versions` keeps all versions and reports the first reason and path.

## Apps that are open are skipped

The summary lists them. Also left alone while they run:

| Caches of | While this runs |
|---|---|
| Xcode | Xcode or an `xcodebuild` |
| Cargo | `cargo` or `rustc` |
| Gradle | a Gradle daemon |
| Maven | `mvn` or `mvnd` |
| Android Studio | Android Studio |
| Poetry | `poetry` |
| Deno | `deno` |
| npx | anything started with `npx` (MCP servers) |
| Claude Code | Claude Code or Claude.app |
| Codex | Codex or ChatGPT.app |
| Grok CLI | Grok |

A JetBrains IDE cache, an old Node, Ruby or Python version, a container and a Claude Code worktree also stay while a program has a file open in them.

A check already marks such items in its list and leaves them out of what could be freed.

## Build folders in projects

Unreadable folders do not hide candidates in readable folders. Checks that must prove the absence of recent files or user data still require a complete search. Git stopping at a mount point counts as finding no repository.

Deleted only on request, and only:

- next to the file that builds them again (`target` next to `Cargo.toml`);
- when git tracks no files in them;
- when they were not built recently.

Claude Code worktrees (`<repo>/.claude/worktrees/<name>`) count as projects of their own, so their `node_modules` and `.build` can go while the worktree and its session stay. Nothing else in a hidden folder is looked into.

## Other guarantees

- **Docker volumes are never deleted.**
- **One maintenance run at a time.** Checks, updates and cleanup share a lock. Avoid concurrent changes during separate storage requests.
- Maintenance tools have time limits. The default step timeout is 60 minutes. A pending system call can delay interruption.

## Administrator privileges

Run macup as yourself. Maintenance runs refuse `sudo`. Help, version and uninstall are exceptions to that startup check.

1. **App Store updates** need administrator access through `mas`. If sudo needs a password, macup asks before installing updates and expires that sudo authorization afterward. A Homebrew cask installer may ask as well. macup expires authorization acquired during `brew upgrade`.
2. **Picked system leftovers of deleted apps** ask for it once, show the exact commands first, and sudo forgets it right after.

macup skips its own password prompts on scheduled and `--quiet` runs.

## Fixes are printed, never run

For example, `brew link --overwrite node` for a command whose interpreter is gone. The exceptions:

- when you pick a leftover background program, macup stops it (`launchctl bootout`) before moving it to the Trash;
- when you pick a program left running, macup stops it.

Claude Code sessions open in the Claude app are only counted, never stopped.
