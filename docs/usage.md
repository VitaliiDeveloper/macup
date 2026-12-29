# Commands and menu

**Check health and updates** · [See an example](first-check.md)

```bash
macup check --skip check.mcp,clean.reports
```

At `Clean now?`, **press Return on an empty line to skip.** A number can delete files immediately.

This checks update feeds and saves a report. It skips Claude server probes and old report deletion.

## Everyday commands

| Command | What you get |
| --- | --- |
| `macup` | [Interactive menu](#use-the-menu). Type `q` to quit |
| `macup docs` | Open the [web guide](https://macup.pages.dev/) or the built-in copy when offline. On releases through 3.8.0, use the link |
| `macup storage scan "$HOME/Downloads"` | [Largest files and folders](storage.md), without a report |
| `macup last` | [Latest report](#reports-and-history) summary |
| `macup tasks` | Task IDs and status |

`macup docs` waits up to two seconds for the site. If it cannot reach the guide, it opens the copy included with your version in your default browser. Search and command copying work offline, even on the first launch. External links still need a connection.

## Updates and cleanup

| Command | What changes |
| --- | --- |
| **`macup update`** | Installs [updates](updates.md). May ask for a password |
| **`macup clean`** | Can **permanently delete files** without asking |
| **`macup all`** | Installs updates and can **delete files** |

**Back up first.** Even [`safe` cleanup](what-it-cleans.md#cleanup-levels) can delete files permanently. Flags apply to one run.

<details markdown="1">
<summary>Limit an update or cleanup to specific tasks</summary>

- `macup update --skip update.mas` installs updates except the App Store task.
- `macup clean --only clean.spm` clears the SwiftPM cache without a prompt when the task is enabled and the cache qualifies. The next build may download packages again.

Both can still [remove old reports](#reports-and-history). If a step fails or you press Control–C, earlier changes can remain. Check `macup last` before retrying.

</details>

## Use the menu

Type `macup` in Terminal. Enter `h` for help or `q` to quit. **Empty Return starts a plain check**, which can launch Claude’s configured servers and delete old reports.

<details markdown="1">
<summary>Show all menu keys</summary>

| Key | Action |
| --- | --- |
| `1` or Return | `macup check` checks health and updates, then offers cleanup choices |
| `2` | **`macup all`** installs updates and cleans without a selection prompt |
| `3` | **`macup update`** installs updates |
| `4` | **`macup clean`** cleans without a selection prompt |
| `5` | `macup check --deep` adds a [home and project scan](storage.md#add-a-scan-to-a-check) |
| `6` | `macup history` shows trends |
| `7` | `macup last` shows the latest report |
| `8` | `macup tasks` lists tasks. Press Return to skip opening settings |
| `9` | `macup lang` changes the language |
| `h` | `macup help` lists commands and flags |
| `q` | Quit |

Run `macup` again to reopen the menu. Outside a terminal, it prints help and exits with code `2`.

Choices 1–5 can start Claude’s configured MCP servers and delete old reports before any cleanup prompt. To skip both, add `--skip check.mcp,clean.reports` to the equivalent command in Terminal.

</details>

## More commands

<details markdown="1">
<summary>Storage, duplicates and app data</summary>

| Command | Purpose |
| --- | --- |
| `macup storage scan "$HOME/Downloads" --changes` | Save totals and [compare scans](storage.md#compare-two-scans) |
| `macup storage duplicates "$HOME/Downloads"` | Find [identical nonempty files](storage.md#find-exact-duplicates). You choose which copies to keep |
| `macup storage apps` | List [installed apps and related data](storage.md#inspect-installed-apps) |
| `macup storage ai` | Measure [Codex and Claude storage](storage.md#inspect-ai-storage) |
| `macup storage review FOLDER --file FILE` | [Review a file](storage.md#review-a-file). May create a private key |
| `macup storage review-app APP` | [Review an app](storage.md#inspect-installed-apps) and optionally include selected data with `--related`. May create a private key |
| **`macup storage trash TOKEN`** | [Move a reviewed item to Trash](storage.md#move-only-what-you-reviewed) **without asking** |

</details>

<details markdown="1">
<summary>App updates, language and settings</summary>

| Command | Purpose |
| --- | --- |
| `macup apps --skip clean.reports` | Check app feeds outside Homebrew and the App Store, even if `update.apps` is off. Installs nothing |
| `macup config` | Create or edit [settings](configuration.md) |
| `macup lang` | Choose English, Ukrainian or Russian. Add `en`, `uk` or `ru` to save it directly |
| `macup version` | Show the installed version |
| `macup self-update` | Replace macup with the latest release if newer. Homebrew users get instructions |
| **`macup uninstall`** | [Remove macup and its local files](install.md#update-or-remove), including settings, reports, history, review key and schedule |

</details>

## Reports and history

`macup history` shows trends in disk space, swap and battery. `macup reports open` opens the reports folder in Finder.

**Keep old reports** with `--skip clean.reports`. Using `--only` alone still allows [automatic deletion](configuration.md#automatic-report-cleanup).

<details markdown="1">
<summary>Report limits and permanent deletion</summary>

The reports folder is `~/Library/Logs/macup/`. Opening it creates it if missing. Reports may contain private paths and tool output.

By default, `check`, `apps`, `update`, `clean` and `all` can permanently remove old reports before any cleanup prompt. Each completed run attempts to save a report and history entry. Automatic cleanup targets reports older than 30 days and keeps up to 20 eligible reports. It also removes stale temporary files and trims history and `schedule.log`. Scheduled output can still accumulate.

Use `macup reports` to see the count and size. **`macup reports clean` permanently deletes reports and old report logs.** Return cancels, `--yes` bypasses confirmation. History stays separate.

`macup reports` counts matching `.md` names, including symbolic links. `macup last` can display the target of such a link. The deletion count can differ from the list.

**`macup reports clean` works even when automatic cleanup is disabled.** It counts each regular `macup_*.md` report and old `macup_*.log` file, including empty files. It skips symbolic links. If the folder is missing or has no matching files, macup prints `Nothing to remove.` and exits with code `0`.

Two names can point to the same file. These are called hard links. The prompt counts both names but includes the file’s allocated space only once. If another hard link will remain, the file adds nothing to the estimate. The estimate does not guarantee how much free space you will gain.

macup refuses cleanup if `Library`, `Logs` or `macup` in `~/Library/Logs/macup` is a symbolic link. If it cannot list the folder or verify every report’s identity and size before the prompt, it deletes nothing and exits with code `3`.

After confirmation, macup checks the folder and each file again. It leaves new files alone. If a file changed, the folder was replaced or removal fails, macup names the affected file, tries the remaining files and exits with code `3`. Deletion is permanent. Use `macup reports open` to see what remains.

</details>

## Schedule (optional)

`macup schedule` shows the current schedule. It’s off by default.

<details markdown="1">
<summary>Set up or stop scheduled checks</summary>

| Command | When it runs |
| --- | --- |
| `macup schedule weekly` | Mondays at 10:00 |
| `macup schedule daily` | Every day at 10:00 |
| `macup schedule off` | Removes the schedule, as does uninstalling macup |

The LaunchAgent runs `macup check --quiet --notify`. Scheduled checks can [contact update services, probe servers and prune reports](safety.md#before-a-check). To skip server probes and keep old reports on scheduled runs, add `check.mcp` and `clean.reports` to [`skip` in your settings](configuration.md#choose-your-settings). macup requests a notification for warnings or a “Could free” estimate of at least 1 GiB. Read the report with `macup last`.

</details>

## Options

<details markdown="1">
<summary>Filter tasks and folders</summary>

Use `--skip check.mcp,clean.reports` on each `check`, `update`, `clean` or `all` to skip server probes and automatic report cleanup. [Storage commands](storage.md) accept fewer options.

| Option | Effect |
| --- | --- |
| `--skip id,…` | Skip tasks for one run. Quote groups in zsh, e.g. `--skip 'clean.*'` |
| `--only id,…` | Run only these tasks. [Report cleanup](#reports-and-history) still runs |
| `--deep` | Add a [home and project scan](storage.md#add-a-scan-to-a-check). `macup --deep` starts a deep check |
| `--exclude-dir PATH` | Repeat for existing absolute folders without symbolic links. Supported by deep checks, [folder scans, duplicate searches, AI storage and file reviews](storage.md#skip-a-folder). Cleanup tasks ignore these exclusions |

</details>

<details markdown="1">
<summary>Cleanup levels and confirmation</summary>

| Option | Effect |
| --- | --- |
| `--level LEVEL` | Limit `clean` or `all` to [`safe` (default), `standard` or `aggressive`](what-it-cleans.md#cleanup-levels) |
| `--enable id,…` | Enable opt-in tasks for this run. Enabling Trash cleanup at `aggressive` can permanently empty it |
| **`--pick key,…`** | Acts without asking. [Cleanup keys](events.md#details) from `macup check --json` can cover a folder including new files. `clean.trash` can permanently delete them. Use [storage tokens](storage.md#move-only-what-you-reviewed) for reviewed moves |
| **`--yes`** | Skip confirmation for `macup uninstall` or `macup reports clean` |

</details>

<details markdown="1">
<summary>Language, notifications and JSON</summary>

| Option | Effect |
| --- | --- |
| `--lang CODE` | Use `en`, `uk` or `ru` for one run. `macup storage ai` ignores the saved language, so use this flag or `MACUP_LANG` |
| `--no-color` | Plain output |
| `--quiet` | Print only the summary. Read the report for details |
| `--json` | Print the [result as JSON](scripting.md) |
| `--events` | With `--json`, print [one JSON object per line](events.md) during the run |
| `--notify` | Request a notification for warnings or an estimate of at least 1 GiB (1,048,576 KiB) |

</details>

<details markdown="1">
<summary>Legacy spellings</summary>

`-n` and `--dry-run` mean `check`. The following aliases can make changes. `run` means `all`, `--no-clean` means `update` and `--no-update` means `clean`.

</details>

## Examples

<details markdown="1">
<summary>Preview the SwiftPM cache or get a JSON report</summary>

Both commands skip server probes and report cleanup. Both can save a new report and history entry.

Preview the SwiftPM cache. A small or missing cache may give no entry. Press Return on an empty line to skip cleanup.

```bash
macup check --only clean.spm --skip check.mcp,clean.reports
```

Read a check as JSON without a cleanup prompt.

```bash
macup check --skip check.mcp,clean.reports --json
```

</details>

## Exit status

<details markdown="1">
<summary>Look up an exit code</summary>

| Code | Meaning |
|---|---|
| `0` | The run finished |
| `1` | Unknown command, busy lock, sudo refusal, setup error or a failed one-off command |
| `2` | Bad arguments |
| `3` | A step failed, a pick went missing, a scan was incomplete, or a storage action failed or was refused |
| `130` | Interrupted (Control–C or SIGTERM during a run). A pending operation may need to finish |
| `141` | The program reading macup’s output closed the pipe early |

Health warnings alone leave the exit status unchanged. Read `needs_attention` in the JSON output.

</details>
