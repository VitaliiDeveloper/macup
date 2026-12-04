# What the app reads from macup

The agreed format for the screens on the design canvas. Schema 1 stays: every field here is added to it, nothing changes its meaning, and without `--events` the output is what it is today.

## The commands

| The app does | Command |
|---|---|
| Check | `macup check --json --events --only LIST --skip check.time_machine` |
| Clean | `macup clean --pick key,… --json --events` |
| History | `macup history --json` |
| Stop | SIGTERM |

`LIST` is what a person without Terminal needs. It is a list of what to run, not of what to skip, so a new developer task never shows up by itself:

```
check.system,check.disk,check.memory,check.battery,check.security,check.startup,check.macos_updates,check.crashes,update.mas,update.apps,clean.logs,clean.quicklook,clean.reports,clean.editors,clean.browsers,clean.app_caches,clean.trash,clean.orphan_agents,clean.orphan_data
```

- With **Developer tools** on in Settings there is no `--only`.
- With **Time Machine backups** on there is no `--skip check.time_machine`. It needs its own `--skip`, because `check.security` runs it and looks only at the skip list.
- The app sets `MACUP_BY=app`. The weekly check of the app sets `MACUP_BY=schedule`.

## Events: one JSON object per line

| `event` | When | Fields |
|---|---|---|
| `start` | first line | `version`, `mode`, `date`, `parts`: the parts of this run in order, out of `mac`, `protection`, `updates`, `cleanup` |
| `part` | a part begins or ends | `part`, `state`: `started` or `done`. With `done`, what that part could not see: `sources` and `not_compared` for `updates`, `unseen` for `protection` and `cleanup`, as in the result |
| `health` | one thing was looked at | the same object as in `health` of the result |
| `update` | one update was found | the same object as in `updates.items` of the result |
| `measuring` | an item is being measured | `task`, `name` (empty when the item is not an app's) |
| `found` | it is measured | the same object as in `cleanable` of the result |
| `item` | a clean takes an item | `key`, `state`: `started`, or `done` with the fields of `outcomes` |
| `result` | last line of a run that ended | everything `--json` prints today and the fields below |
| `stopped` | last line after SIGTERM | `free_kb`, `outcomes` so far; exit status 130 |
| `refused` | only line of a run that never began | `code`: `busy`, `sudo`, `unknown_task`, `no_temp` or `bad_argument` (a command line macup rejects); `message`; `run` with `busy` (`pid` is 0 when the holder has not written its pid yet; `mode`, `by` and `started` are empty when it wrote no `run` file); exit status 1 or 2 |

No last line at all means the engine broke off. Exit status 141 means the output lost its reader: there is no report and no `stopped` line. The app then shows what the events said until there and asks for a new check.

SIGTERM stops a check at once: the tool it waits for and what that tool started get SIGTERM, whatever is left SIGKILL 5 seconds later, and `stopped` comes after that (a check changes nothing). A clean first finishes the item it is on.

## New fields of the result

| Field | What it is |
|---|---|
| `health` | `id`, `part`, `state` (`ok`, `warn`, `fail`, `unknown`) and the values of that id |
| `updates.items` | `source` (`macos`, `app_store`, `app`), `name`, `from`, `to`, `path` |
| `updates.sources` | for each source `state`: `ok`, `offline`, `unavailable`, or `off` when this check was told to leave it out (**Apps that update themselves** is off in Settings). Empty in a check without any updates |
| `updates.not_compared` | names of App Store apps whose newest version could not be found out |
| `unseen` | what macOS hid for want of Full Disk Access: `trash`, `time_machine` |
| `cleanable[].name` | the app it belongs to, for the caption under a block; empty for logs, thumbnails and the Trash |
| `outcomes[].kb`, `.action` | what that item freed, or moved to the Trash |
| `outcomes[].reason` | why it stayed: `open`, `not_allowed`, `outside` (macup never deletes there) or `failed`. A `partial` item can carry `outside` when only what macup never deletes stayed, or `not_allowed` when macOS would not let macup empty a folder (a root-owned file in the Trash); its `kb` is what went |
| `outcomes[].detail` | with `not_allowed` and `failed`: the first lines the failed command wrote, for support. The report screen shows them and they can hold file names |

The ids of `health` and their values: `uptime` (`days`), `disk` (`free_kb`, `total_kb`), `disk_health` (`smart`), `memory` (`free_pct`), `battery` (`max_pct`, `cycles`), `crashes` (`names`), `filevault`, `firewall`, `sip`, `gatekeeper`, `auto_updates`, `time_machine` (`days`), `startup_orphans` (`names`).

In a clean, `gone` means that nothing had this key any more: the app shows it as already gone and takes it off the list, with no size. `skipped` stays on the list.

The app has its own words for every id and task. `text` and `message` are for the report and for ids it does not know.

`history --json` gets `trashed_kb`, `by` (`app`, `schedule`, `terminal`) and `report` for each run.

## Decided on the way

- **App Store versions without `mas`:** Apple's public lookup by bundle id, in the store of the Mac's region (the US one when the region is unknown), and only with `--events`. It does not know every app (on 2026-12-03 it answered for WhatsApp and not for `com.apple.iWork.Pages`), so an app without an answer goes to `not_compared` and the screen says so. It is never called up to date.
- **Who holds the lock:** a file `run` next to `lock/pid` with the mode, the start and `MACUP_BY`. Without it (an older macup) the app says "Another macup is running" and no time.
- **Leftovers that need an administrator:** the engine offers them only in an interactive terminal, so the app never sees them and needs no password dialog.
- **How long a check takes:** the app keeps `seconds` of its last check.
- **Reports:** the app keeps the JSON of its own runs and shows them as a screen. A run from Terminal opens its Markdown file.
- **The weekly check** runs in the app while its menu bar item is on. `macup schedule weekly` stays a Terminal command; when its launch agent exists, the app leaves its own weekly check off.
- **The engine** is inside the app bundle and `MACUP_BIN` still wins. The app does not use a macup of another version from Homebrew.

## How the engine writes it

Where the format above left room, macup 3.5.0 does this:

- `found` lines come together, after the last `measuring` of the cleanup part: an item is final only once the sizes measured in the background are in and items in use are marked. Until then "found so far" has nothing to add.
- `measuring` comes once per cleaner step and per app, not per item, and not twice in a row with the same line. Steps without a size of their own send none.
- A clean has `part` `cleanup` `started` and `done` around its items; its `start.parts` is `["cleanup"]`.
- An `item` `done` for a `gone` key has no `started` line before it.
- `reason: open` also covers an item still in use or changed since the check. A failed item has `kb: 0`, even when part of it went.
- A field without a value is left out, not sent empty: `from`, `to` and `path` of an update, `action` of a `gone` item, `reason` and `detail` when there is none.
- `crashes` is always `ok`; its `names` are the apps that crashed 3 or more times in the last 7 days.
- `startup_orphans.names` has each app once, however many launch agents it left.
- `time_machine` is `warn` with no values when `tmutil destinationinfo` fails or names no destination. It is `unknown`, and `unseen` has `time_machine`, when `tmutil latestbackup` shows no latest backup (it failed or printed none). When either `tmutil` question gets no answer within its time limit, it is `unknown` with no values and without `unseen`.
- `disk` is `unknown` with no values when `df` gives no free or total size (`df` has no time limit).
- `battery` is left out when `pmset -g batt` fails or shows no internal battery (a Mac without one). It is `unknown` with no values when `system_profiler` gets no answer within its time limit; when it answers without a cycle count or a maximum capacity, that value is left out.
- `newer_macup` is empty when the engine runs from inside an app bundle: the app updates it.
- A key names the items shown: when what an item holds changes (another old version, a new stale build folder), its key changes, and the old key ends as `gone`. An unchanged item keeps its key. AI tool leftovers (`clean.ai_tools`) keep one key while their files come and go with age alone.
- `result` keeps `log`, as plain `--json` does.
