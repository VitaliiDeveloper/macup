# Usage

[← README](../README.md) · [What it cleans](what-it-cleans.md) · [Configuration](configuration.md) · [Scripting](scripting.md)

## Your first check

Open Terminal and run the first check as yourself.

**A plain `macup check` can start Claude’s configured MCP servers. Before a prompt, it can also permanently delete old reports and trim history or `schedule.log`.** The command below skips server probes and report cleanup for this run. Copy the whole line, including `clean.reports` at the end.

```bash
macup check --skip check.mcp,clean.reports
```

**At `Clean now?`, leave the line empty and press Return to skip every listed item.** If there’s no prompt, read the summary. “Could free” is an estimate.

The check can contact Apple, GitHub, package registries and app update feeds. It installs no updates, writes a new local report and history entry, and can refresh local update caches. See [network access and local writes](safety.md#before-a-check).

If the [installer](install.md#installer-recommended) offers a first check, **type `n` and press Return** to skip it. Pressing Return alone or typing `no` starts the plain check.

The suggested `macup all` starts a new run without your command-line filters. It can install updates and permanently delete files without a selection prompt.

See the [illustrated walkthrough](../README.md#read-your-first-check) before choosing. **Some choices take effect immediately.** If you select an aggressive item or one marked “only if you pick it”, macup asks for confirmation. Press Return at that prompt to cancel the whole selection.

- Enter individual numbers (`1,3`) or a range (`2-5`). Use [individual numbers](what-it-cleans.md#only-after-macup-check-never-with-enable) for leftovers, containers, worktrees, AI chats, editor workspace data and programs left running.
- A level (`safe`, `standard` or `aggressive`) selects all enabled automatic tasks up to that level. **Emptying Trash can permanently delete files added since the check.**

## Commands

`check`, `apps`, `update`, `clean` and `all` normally save a [report](#reports-and-history) in `~/Library/Logs/macup/`. Add `--skip check.mcp` each time you run `check`, `update`, `clean` or `all` to skip server probes. See [network access and local writes](safety.md) and [what each cleanup task removes](what-it-cleans.md).

| Command | What it does |
|---|---|
| `macup` | Interactive menu. Outside a terminal it prints help and exits 2 |
| `macup check` | Check updates, health and security, list what can be cleaned, let you pick |
| `macup check --deep` | Add a home and project scan to the check. See [the deep check example and what it writes](storage.md#add-a-scan-to-a-check) |
| `macup storage scan "$HOME/Downloads"` | [Inspect one folder](storage.md) without a check. Add `--changes` to save local totals |
| `macup storage duplicates "$HOME/Downloads"` | Compare nonempty files. No copy is chosen for you |
| `macup storage apps` | List installed apps and related data locally |
| `macup storage ai` | [Inspect local storage](storage.md#inspect-ai-storage) for Codex, Claude Code and Claude Desktop |
| `macup storage review`, `review-app`, `trash` | [Review a file](storage.md#review-a-file) or [an installed app](storage.md#inspect-installed-apps). Review can write a key. **[Trash moves reviewed items without asking](storage.md#move-only-what-you-reviewed)** |
| `macup apps` | Check feeds and catalogs for apps outside Homebrew and the App Store, even if `update.apps` is skipped. Installs nothing |
| `macup all` | **Installs updates and can permanently delete files** up to your configured level |
| `macup update` | **Installs updates** via [supported tools](updates.md). Some installers need a password |
| `macup clean` | **Can permanently delete files without asking.** Default level is `safe` unless configured otherwise |
| `macup last` | Read the latest report without the command output |
| `macup history` | Trends across runs: free space, swap, battery, freed space |
| `macup reports` | List local reports and sizes. `macup reports open` creates the folder if needed and opens Finder. **`macup reports clean` permanently removes reports** after confirmation. Return cancels, `--yes` bypasses confirmation. History stays separate |
| `macup tasks` | Every task id and whether it is on |
| `macup config` | Create [settings](configuration.md) if missing and open your editor in Terminal |
| `macup lang [en\|uk\|ru]` | Save the language in settings, for example `macup lang uk`. Use `--lang uk` for one run. `storage ai` ignores the saved language. Use `--lang` or `MACUP_LANG` for that command |
| `macup schedule [weekly\|daily\|off]` | Optional: run `macup check` on a schedule, with a notification. Without a word it shows the current state |
| `macup self-update` | Download and replace macup with a newer GitHub release. Homebrew users get instructions instead |
| `macup uninstall` | **Removes macup and its settings, reports, history, review key and schedule.** [Read before confirming](install.md#update-or-remove) |
| `macup help` · `macup version` | Help · version |

## Options

These are run options. [Standalone storage commands](storage.md) take a smaller set. Legacy spellings include `-n` or `--dry-run` for `check`, `run` for `all`, `--no-clean` for `update` and `--no-update` for `clean`. The last three modes can make changes.

| Option | What it does |
|---|---|
| `--exclude-dir PATH` | Repeat for existing absolute folders on deep scans, `storage scan`, `duplicates`, `ai` or file `review`. **Does not protect against cleanup** |
| `--level safe\|standard\|aggressive` | What `clean` and `all` may remove (default: `safe`) |
| `--deep` | Also list the largest folders, old and big files in Downloads, project build artifacts (`node_modules`, `Pods`, `.build`, Rust and Maven `target`, Gradle `build`, `.next`, `.venv`). On its own (`macup --deep`) it is a deep check |
| `--skip id,…` | Skip tasks for this run. Groups work: `'clean.*'` |
| `--only id,…` | Run only these tasks. [Automatic report cleanup](#reports-and-history) still runs |
| `--enable id,…` | Turn on named opt-in tasks for this run. **Enabling Trash cleanup at the aggressive level can permanently empty it** |
| `--lang en\|uk\|ru` | Language for this run |
| `--no-color` | Plain output |
| `--quiet` | Print only the summary; the rest is in the report |
| `--json` | Print the whole result as one JSON object ([Scripting](scripting.md)) |
| `--pick key,…` | **Acts without asking.** [Cleanup keys](events.md#details) from `macup check --json` can cover a whole group or folder, including new files. `clean.trash` can permanently delete them. Use [storage tokens](storage.md#move-only-what-you-reviewed) for reviewed moves to Trash |
| `--events` | With `--json`: one JSON object per line while the run goes ([events.md](events.md)) |
| `--notify` | Request a macOS notification for warnings or a “Could free” estimate of at least 1 GiB (1,048,576 KiB) |
| `--yes` | Skip confirmation for `uninstall` or `reports clean` |

Quote task groups in zsh: `--skip 'clean.*'`.

## Examples

Find task names.

```bash
macup tasks
```

**Copy each preview in full, including `clean.reports`.** Both skip MCP server probes and automatic report cleanup. Each can still write a new report and append a history entry.

Preview the SwiftPM cache. If the cache is small or missing, you may see no entry. At the prompt, press Return on an empty line to skip the listed items.

```bash
macup check --only clean.spm --skip check.mcp,clean.reports
```

Read the check as JSON without a cleanup prompt.

```bash
macup check --skip check.mcp,clean.reports --json
```

Read the most recent report.

```bash
macup last
```

**Back up your files before cleaning.**

- `macup clean --only clean.spm` clears an eligible SwiftPM cache **without a selection prompt**. The next build may need to download packages.
- `macup update --skip update.mas` **installs updates** except the App Store task. `macup all` also runs cleanup.

An interrupted or failed operation can leave earlier changes in place. Check the report before retrying. macup cannot roll back installations or restore permanently deleted data.

## Exit status

| Code | Meaning |
|---|---|
| `0` | The run finished |
| `1` | Unknown command, busy lock, sudo refusal, setup error or a failed one-off command |
| `2` | Bad arguments |
| `3` | A step failed, a pick went missing, a scan was incomplete, or a storage action failed or was refused |
| `130` | Interrupted (Control–C or SIGTERM during a run). A pending operation may need to finish |
| `141` | The output lost its reader (`macup check \| head -1`) |

Warnings from the health checks do not change it; read them from `--json` (`needs_attention`).

## Schedule (optional)

There is no schedule by default. `macup schedule` shows its state. `macup schedule weekly` (or `daily`) adds a LaunchAgent that runs `macup check --quiet --notify` at 10:00, on Mondays or every day. Scheduled checks [contact update services and test MCP servers](safety.md).

Scheduled checks request a notification only for warnings or a “Could free” estimate of at least 1 GiB (1,048,576 KiB). Read the report with `macup last`. Both `macup schedule off` and `macup uninstall` remove the schedule.

## Reports and history

Reports can contain file names and tool output. By default, `check`, `apps`, `update`, `clean` and `all` permanently delete old reports before any cleanup prompt. The defaults are 30 days and at most 20 reports. macup also removes stale temporary files and [trims history and `schedule.log`](configuration.md#automatic-report-cleanup). `macup history` shows free space, swap and battery across runs.

**`--only` does not stop this cleanup.** Use `--skip clean.reports` to keep previous files and log entries, or `--skip 'clean.*'` to skip all cleanup tasks. A completed run still writes a new report and adds a history entry. Scheduled output can still be appended to `schedule.log`.

`macup reports` counts matching `.md` names, including symbolic links. `macup last` can display the target of such a link. The deletion count can differ from the list.

**`macup reports clean` works even when automatic cleanup is disabled.** It counts each regular `macup_*.md` report and old `macup_*.log` file, including empty files. It skips symbolic links. If the folder is missing or has no matching files, macup prints `Nothing to remove.` and exits with code `0`.

Two names can point to the same file. These are called hard links. The prompt counts both names but includes the file’s allocated space only once. If another hard link will remain, the file adds nothing to the estimate. The estimate does not guarantee how much free space you will gain.

macup refuses cleanup if `Library`, `Logs` or `macup` in `~/Library/Logs/macup` is a symbolic link. If it cannot list the folder or verify every report’s identity and size before the prompt, it deletes nothing and exits with code `3`.

After confirmation, macup checks the folder and each file again. It leaves new files alone. If a file changed, the folder was replaced or removal fails, macup names the affected file, tries the remaining files and exits with code `3`. Deletion is permanent. Use `macup reports open` to see what remains.
