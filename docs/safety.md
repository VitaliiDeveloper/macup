# Safety

[← README](../README.md) · [What it cleans](what-it-cleans.md) · [Usage](usage.md)

## Nothing changes without a command

Only `all`, `update`, `clean`, the menu, or your pick after a check change anything.

`macup check` installs and deletes nothing on your Mac. It tidies only macup's own old reports. It does go online: it asks Homebrew, npm, the App Store, Apple, GitHub and Grok for versions, and briefly starts your MCP servers to test them.

`clean` and `all` stop at `safe` unless you set `--level` or `clean_level`. Aggressive and opt-in picks ask for a yes.

## Only listed cache folders

Settings, chat history, keys, `gradle.properties`, Maven's `settings.xml`, browser profiles and pending app updates are never touched. Symlinks are never followed. Every path is checked against an allow-list again right before it is deleted.

The exceptions go to the Trash, and only when you pick them by their number: what a deleted app left (its background programs, their folders and its data), the containers of apps that are no longer installed (your own dev builds too), the data of an editor workspace whose folder is gone, Claude Code chats of folders that are gone, or old ones archived in Claude.app or never opened there, and a merged Claude Code worktree. Backups and unfinished writes of AI coding tools go to the Trash as well, in a plain `clean` too. The full list: [What it cleans](what-it-cleans.md#only-after-macup-check-never-with-enable).

## Pinned versions

Versions named in `.nvmrc`, `.tool-versions`, `.python-version`, `package.json` (`volta`, `engines`), virtualenvs and similar files are kept. A pin without the patch (`20.5`) keeps the newest `20.5.x`.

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

Deleted only on request, and only:

- next to the file that builds them again (`target` next to `Cargo.toml`);
- when git tracks no files in them;
- when they were not built recently.

Claude Code worktrees (`<repo>/.claude/worktrees/<name>`) count as projects of their own, so their `node_modules` and `.build` can go while the worktree and its session stay. Nothing else in a hidden folder is looked into.

## Other guarantees

- **Docker volumes are never deleted.**
- **One run at a time.** A second `macup` started while one is running refuses to start.
- **A command that hangs is stopped** after `step_timeout_minutes` (60), together with what it started, and the run goes on.

## No sudo, with two exceptions

`sudo macup` refuses to run.

1. **App Store updates** need your Mac password (`mas` requires it), and macup asks for it before installing them. It makes sudo forget the password right after them, so the updaters that run next cannot use it. A cask's own installer may also ask; that password is forgotten after `brew upgrade` too.
2. **Picked system leftovers of deleted apps** ask for it once, show the exact commands first, and sudo forgets it right after.

Scheduled and `--quiet` runs never ask.

## Fixes are printed, never run

For example, `brew link --overwrite node` for a command whose interpreter is gone. The exceptions:

- when you pick a leftover background program, macup stops it (`launchctl bootout`) before moving it to the Trash;
- when you pick a program left running, macup stops it.

Claude Code sessions open in the Claude app are only counted, never stopped.
