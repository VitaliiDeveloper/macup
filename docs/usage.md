# Usage

[← README](../README.md) · [What it cleans](what-it-cleans.md) · [Configuration](configuration.md) · [Scripting](scripting.md)

Start with `macup check`. It lists what can be cleaned: caches by level, `safe` first, then `standard` and `aggressive`, then caches cleaned only when you pick them (the Trash, simulator runtimes, …), then leftovers of deleted apps, containers, worktrees, AI chats, editor workspace data and programs left running. Then it lets you pick: numbers (`1,3` or `2-5`), a level (`standard` takes what `macup clean --level standard` would), or Enter for nothing. Leftovers, containers, worktrees, AI chats, editor workspace data and programs left running are taken only by their own number ([details](what-it-cleans.md#only-after-macup-check-never-with-enable)).

Every run ends with a summary and saves a report to `~/Library/Logs/macup/`:

![macup clean: what each cleaner freed, then the summary with freed space and free disk space](images/summary.svg)

Plain `macup` opens a menu:

![The macup menu: check, update and clean, deep check, history, reports, settings, language](images/menu.svg)

## Commands

| Command | What it does |
|---|---|
| `macup` | Interactive menu (outside a terminal it only prints help) |
| `macup check` | Check updates, health and security, list what can be cleaned, let you pick |
| `macup apps` | Which apps outside Homebrew and the App Store are outdated, up to date or unknown, and why. Only looks: it installs nothing, and other command words on the line are ignored |
| `macup all` | Updates + cleanup up to your level + checks |
| `macup update` | Updates + checks |
| `macup clean` | Cleanup + checks |
| `macup last` | Print the latest report |
| `macup history` | Trends across runs: free space, swap, battery, freed space |
| `macup reports` | How many reports there are, their size, the oldest and newest. `macup reports clean` removes them all (asks first; `--yes` does not ask), `macup reports open` shows the folder in Finder |
| `macup tasks` | Every task id and whether it is on |
| `macup config` | Create or open the config file |
| `macup lang [en\|uk\|ru]` | Change the interface language |
| `macup schedule [weekly\|daily\|off]` | Optional: run `macup check` on a schedule, with a notification. Without a word it shows the current state |
| `macup self-update` | Install the latest macup from GitHub |
| `macup uninstall` | Remove macup and everything it made |
| `macup help` · `macup version` | Help · version |

## Options

| Option | What it does |
|---|---|
| `--level safe\|standard\|aggressive` | What `clean` and `all` may remove (default: `safe`) |
| `--deep` | Also list the largest folders, old and big files in Downloads, project build artifacts (`node_modules`, `Pods`, `.build`, Rust and Maven `target`, Gradle `build`, `.next`, `.venv`). On its own (`macup --deep`) it is a deep check |
| `--skip id,…` | Skip tasks for this run. Groups work: `'clean.*'` |
| `--only id,…` | Run only these tasks |
| `--enable id,…` | Turn on opt-in tasks for this run, e.g. `--enable clean.trash` |
| `--lang en\|uk\|ru` | Language for this run |
| `--no-color` | Plain output |
| `--quiet` | Print only the summary; the rest is in the report |
| `--json` | Print the whole result as one JSON object ([Scripting](scripting.md)) |
| `--pick key,…` | Clean exactly these items of `macup check --json`, without asking |
| `--events` | With `--json`: one JSON object per line while the run goes ([events.md](events.md)) |
| `--notify` | Show a macOS notification when something needs attention (the schedule uses it) |
| `--yes` | `uninstall` without the question |

Quote task groups in zsh: `--skip 'clean.*'`.

## Examples

```bash
macup check                         # see what's up; pick items to clean or press Enter to skip
macup all                           # update everything, clean the safe level
macup clean --level standard        # also Gradle, Maven, Docker, old Node/Ruby/Python patches
macup update --skip update.mas      # updates without the App Store
macup check --only check.security   # only the security checks
macup check --deep                  # find what fills the disk
macup all --no-color                # from a script: plain `macup` only prints help there
macup check --json                  # everything a check found, for a script or another program
macup clean --enable clean.stale_artifacts --level standard   # also stale build folders in projects
macup schedule weekly               # optional: a check every Monday at 10:00, with a notification
```

## Exit status

| Code | Meaning |
|---|---|
| `0` | The run finished |
| `1` | Unknown command, macup is already running, or no temporary file can be made |
| `2` | Bad arguments |
| `3` | An update, cleanup, folder removal during uninstall, report or history write failed |
| `130` | Interrupted |
| `141` | The output lost its reader (`macup check \| head -1`) |

Warnings from the health checks do not change it; read them from `--json` (`needs_attention`).

## Schedule (optional)

macup runs only when you start it. `macup schedule weekly` (or `daily`) adds a LaunchAgent that runs `macup check --quiet --notify` at 10:00, on Mondays or every day. Scheduled checks [contact update services and test MCP servers](safety.md).

You get a notification only when something needs attention or more than 1 GB can be freed; `macup last` shows the report. `macup schedule off` removes it, and so does `macup uninstall`.

## Reports and history

macup keeps its reports for `keep_reports_days` (30) and never more than `keep_reports` (20) runs, and removes its leftover temp files. `macup history` shows free space, swap and battery across runs.
