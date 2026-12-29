# Configuration

[Get started](index.md) · [Usage](usage.md) · [What it cleans](what-it-cleans.md)

## Choose your settings

Run `macup tasks` to see which tasks are enabled. A command-line option such as `--skip check.mcp` applies to one run. For a lasting change, run `macup config`. It opens `~/.config/macup/config` in `$VISUAL` or `$EDITOR` (default `nano`).

If you keep projects in `~/Code` and `~/Work` and want to keep older reports and skip Claude server probes, edit the existing lines. Keep any other entries you still need.

```ini
project_dirs = ~/Code, ~/Work
skip = check.mcp, clean.reports
```

In nano, press Control–O, Return, then Control–X to save and exit. Check the result with `macup tasks`. With automatic report cleanup off, [reports and history](#automatic-report-cleanup) can keep growing.

To change the language, use `macup lang` and choose English, Ukrainian or Russian. For just one run, use a flag such as `macup --lang uk help`.

## Defaults

```ini
language = en                 # en, uk, ru (first run: your macOS language)
skip =                        # tasks to skip, including groups such as update.*, clean.*, check.*
enable =                      # opt-in tasks, e.g. clean.stale_node_modules, clean.stale_artifacts, clean.trash
clean_level = safe            # what clean/all may remove: safe, standard, aggressive
device_support_days = 90      # delete DeviceSupport folders older than this
simulator_days = 30           # offer simulators unused for this long
ai_chat_days = 14             # offer AI chats older than this (clean.ai_chats_old)
memory_days = 60              # a memory file counts as untouched after this (check.ai_memory)
stale_project_days = 90       # a project is stale after this many days without changes
project_dirs = ~/Developer, ~/Projects, ~/Code, ~/dev, ~/src, ~/repos, ~/work
dev_container_prefixes =      # bundle ids of your dev builds, e.g. dev.myapp
keep_reports_days = 30        # delete macup reports older than this
keep_reports = 20             # keep up to this many eligible run reports
step_timeout_minutes = 60     # stop an update or cleanup command that runs longer (App Store installs: four times as long)
```

`project_dirs` lists the parent folders of your projects, separated by commas. macup uses them in `--deep`, to find stale `node_modules` and other build folders, and to find version pins. macup skips your home folder itself.

Environment variables: `MACUP_LANG` (language), `NO_COLOR` (plain output), `XDG_CONFIG_HOME` (config location).

## App containers

A sandboxed app leaves a container in `~/Library/Containers`, and it stays after the app is gone: a deleted app, a cleaned DerivedData, a test bundle id. `macup check` in a terminal lists each container no installed app owns, with its size and last change, for you to pick (`clean.app_containers`). `clean` and `all` never delete them, and `--json` never lists them.

**An app counts as installed** when Spotlight knows it (anywhere, Xcode builds too), or when it, or an extension, XPC service or helper inside it, is in `/Applications` or `~/Applications`. Spotlight does not index what is inside an app, and a helper can have an id of its own (Telegram's calls helper is `org.telegram.calls.RemoteVideo`).

**A container also stays:**

- while its parent id has an app (`dev.myapp.share` while `dev.myapp` exists);
- while something has a file open in it;
- while macOS keeps its data from your terminal (give it Full Disk Access to see those).

Before macOS 26, without Full Disk Access, macup does not look into these containers at all, because that can make macOS ask about other apps' data; it only says how many there are.

What is inside goes. macOS keeps the empty folder and its `.com.apple.containermanagerd.metadata.plist` and refuses to remove them, so macup leaves them and does not offer them again. `com.apple.*` is never offered, and nothing is when Spotlight is off or an app folder cannot be read.

**Your own dev builds:** `dev_container_prefixes` names your own bundle ids (`dev.myapp` also covers `dev.myapp.demo`). Their containers are listed as dev builds (`clean.dev_containers`) instead.

## Files macup makes

| Path | Contents |
|---|---|
| `~/.local/bin/macup` | The installer’s default executable. Use `command -v macup` to find a Homebrew or custom installation |
| `~/.config/macup/config` | Settings |
| `~/Library/Logs/macup/` | One report per maintenance run (`.md`, including command output). `keep_reports_days` and `keep_reports` control automatic removal. **`macup reports clean` permanently deletes reports and old report logs.** Check the folder for private files left behind. The separate `schedule.log` holds scheduled output |
| `~/Library/Application Support/macup/history.csv` | Run history for `macup history` |
| `~/Library/Application Support/macup/storage-changes-v1.json` | [Change comparisons](storage.md#compare-two-scans) only. Up to 500 hashed identifiers and allocated byte counts |
| `~/Library/Application Support/macup/review-v1.key` | Private key created by [review](storage.md#review-a-file). Keep it secret. Removing it invalidates existing tokens |
| `~/Library/Caches/macup/` | The Homebrew cask catalog and the apps' update feeds, for the apps check |
| `~/Library/LaunchAgents/com.vitaliideveloper.macup.plist` | The schedule, only after `macup schedule weekly` or `macup schedule daily` |

If review reports `key_unavailable`, an interrupted older version may have left a short `review-v1.key`. Stop all macup runs. Only if you can verify that the path has no symbolic links and the key is your private, regular file with one hard link and fewer than 32 bytes, rename it to an unused backup name in the same folder. Keep the backup private. Review each selection again to create a new key and new tokens. If unsure, leave the file in place and get help.

## Automatic report cleanup

At the start of `check`, `apps`, `update`, `clean` and `all`, macup can permanently remove old reports and legacy report logs and clear stale temporary files from interrupted runs. This also happens with `--only` and on scheduled checks. When `schedule.log` exceeds 400 lines, macup keeps the last 200. When history exceeds 1,000 lines, it keeps the last 500 before adding the current run.

Automatic report removal and log or history trimming skip symbolic links anywhere below your home folder and files with more than one hard link. New reports and history entries can still be written through linked folders.

Add `clean.reports` to `skip` to keep those files and lines. For example, `skip = check.mcp, clean.reports` also skips server probes. `skip = clean.*` skips the whole cleanup group. For one run, use `--skip clean.reports` or `--skip 'clean.*'`. **New reports, history entries and scheduled output can still accumulate.** The separate [reports clean command](usage.md#reports-and-history) can still delete reports.

`macup apps` requests the app update check even with `skip = update.apps` or `skip = update.*`. It respects report cleanup skips.

**Uninstalling macup removes its settings and local state**, including comparisons and the review key. It cannot undo changes or restore files from the Trash. See [removal](install.md).
