# Live events: `--events`

With `--json --events`, a check and a clean print one JSON object per line while they run, so another program (a menu bar app, a GUI) can show the run as it goes. Schema 1 stays: every field here is added to it, nothing changes its meaning, and without `--events` the output is what it was.

## The commands

| To | Run |
|---|---|
| Check | `macup check --json --events`, with `--only` and `--skip` as usual |
| Clean | **Acts without confirmation** on the approved keys in `macup clean --pick key,… --json --events` |
| Read the past runs | `macup history --json` |
| Stop | SIGTERM |

- `MACUP_BY` says who started the run: `app`, `schedule` or `terminal` (the default). It is kept in `history.csv` and in the lock.
- `check.time_machine` runs inside `check.security` and looks only at the skip list, so leaving it out takes its own `--skip check.time_machine`.

## Example with a bundled executable

**Even with `--only`, both check and clean can permanently delete old reports and trim history and `schedule.log`.** This happens before the selected tasks run. The cleanup estimate excludes these removals. To keep the old entries, add `--skip clean.reports` to each check and clean command below. Completed runs can still write a new report and history entry.

Here `macup` stands for the [bundled binary](scripting.md#invoking-a-bundled-executable). Limit the check to the SwiftPM cache. A small or missing cache may give no selection. The second command adds local storage measurements to that same check.

```bash
MACUP_BY=app macup check --only clean.spm --json --events </dev/null
MACUP_BY=app macup check --only clean.spm --deep --json --events </dev/null
```

Example fields from the first and last lines of a deep run that skipped a cloud placeholder in the sample home `/fixture`. These excerpts omit intermediate events, other groups and unrelated fields.

```jsonl
{"event":"start","version":"3.8.0","mode":"check+deep","parts":["cleanup"]}
{"event":"result","schema":1,"mode":"check+deep","storage":{"scope":"/fixture","incomplete":false,"groups":[{"group":"home","truncated":false}],"skipped_cloud_items":true}}
```

Read [`storage`](scripting.md#storage-results) only on `result`. No event type was added. The plain deep JSON result uses the same storage format. A partial scan increments `failed_steps` and returns 3. A bad exclusion can give `refused` with `bad_argument` and exit 2. Standalone `storage` commands do not stream.

**A pick can delete files permanently without another prompt.** Show the action and its scope before asking for approval. A cleanup key can cover a group or folder as it exists when cleanup runs. For example, `clean.trash` can permanently delete files added to Trash after the check with no change to the key. If the user approves only the files they saw, do not submit a group or folder key.

After approval, set `key` to the nonempty key from `cleanable` and keep the same task filters. Check the terminal event, exit status, individual outcomes and history. An unmatched key gives `gone` and exit 3. `freed_kb` excludes `trashed_kb`.

```bash
MACUP_BY=app macup clean --only clean.spm --pick "${key:?Select a key first}" --json --events </dev/null
MACUP_BY=app macup history --json </dev/null
```

## Events: one JSON object per line

| `event` | When | Fields |
|---|---|---|
| `start` | first line when work begins | `version`, `mode`, `date`, `parts`: the parts of this run in order, out of `mac`, `protection`, `updates`, `cleanup` |
| `part` | a part begins or ends | `part`, `state`: `started` or `done`. With `done`, what that part could not see: `sources` and `not_compared` for `updates`, `unseen` for `protection` and `cleanup`, as in the result |
| `health` | one thing was looked at | the same object as in `health` of the result |
| `update` | one update was found | the same object as in `updates.items` of the result |
| `measuring` | an item is being measured | `task`, `name` (empty when the item is not an app's) |
| `found` | it is measured | the same object as in `cleanable` of the result |
| `item` | a clean takes an item | `key`, `state`: `started`, or `done` with the fields of `outcomes` |
| `result` | last line of a run that ended | everything `--json` prints and the fields below |
| `stopped` | last line after SIGTERM | `free_kb`, `outcomes` so far; exit status 130 |
| `refused` | only line when macup declines a request | `code`: `busy`, `sudo`, `unknown_task`, `no_temp` or `bad_argument` (a command line macup rejects); `message`; `run` with `busy` (`pid` is 0 when the holder has not written its pid yet; `mode`, `by` and `started` are empty when it wrote no `run` file); exit status 1 or 2 |

If macup handles SIGTERM during startup, for example while waiting for the run lock, `stopped` can be the only line. Its `free_kb` is 0 and `outcomes` is empty. Allow a terminal event without a preceding `start`.

SIGTERM requests cancellation. During a check, macup tries to stop interruptible tools and any descendants it finds. It sends SIGTERM, then tries SIGKILL after a five-second grace period for signaled processes that are still running. Descendants that macup misses can keep running after `stopped`.

A clean finishes its current item before stopping. Pending file operations, including [automatic retention](#example-with-a-bundled-executable), can finish first. If macup is reloading a repaired schedule, it waits for the reload attempts before stopping. It warns if all attempts to load the schedule fail. A slow or stalled `launchctl` can delay that step indefinitely.

Continue reading until a terminal event arrives or the stream ends. `stopped` reports outcomes recorded so far. Earlier actions can remain in effect.

### When the stream ends early

If the stream ends without `result`, `stopped`, or `refused`, treat the run's outcome as unknown and check its exit status. Exit status 141 means macup tried to write after the reader closed the pipe. Earlier actions may already have taken effect, and macup may already have written the report and added a history entry.

Missing or malformed records in `history.csv` can hide completed work. An expired report can leave a missing path in history, and macup can reuse that path for a later run.

Before retrying, inspect `macup history --json`, compare the mode and contents of any candidate report with the run you were tracking, and check the affected files. Run a fresh check and get fresh approval before starting another cleanup.

## New fields of the result

| Field | What it is |
|---|---|
| `health` | `id`, `part`, `state` (`ok`, `warn`, `fail`, `unknown`) and the values of that id |
| `updates.items` | `source` (`macos`, `app_store`, `app`), `name`, `from`, `to`, `path`; with `app` also `via`, the source that knew the version: `sparkle`, `electron`, `github` or `cask` |
| `updates.sources` | for each source `state`: `ok`, `offline`, `unavailable`, or `off` when the check was told to leave it out. Empty in a check without any updates |
| `updates.not_compared` | names of apps whose newest version could not be found out: from the App Store, and those that update themselves |
| `updates.apps` | every app in the apps folders: `name`, `path`, `id`, `version`, `origin` (`app_store`, `homebrew`, `apple`, `own`). Those of `own` also have `state` (`outdated`, `current`, `unknown`), with `to` and `via`, or the `reason` of an `unknown`, [below](#details). Empty when the run did not look at them |
| `unseen` | macup could not list the Trash (`trash`), or `tmutil latestbackup` returned no `YYYY-MM-DD` text on stdout (`time_machine`). Missing Full Disk Access is one possible cause. |
| `cleanable[].name` | the app it belongs to; empty for logs, thumbnails and the Trash |
| `outcomes[].kb`, `.action` | what that item freed, or moved to the Trash |
| `outcomes[].reason` | why it stayed: `open`, `not_allowed`, `outside` (macup never deletes there) or `failed`. A `partial` item can carry `outside` when only what macup never deletes stayed, or `not_allowed` when macOS would not let macup empty a folder (a root-owned file in the Trash); its `kb` is what went |
| `outcomes[].detail` | with `not_allowed` and `failed`: the first lines the failed command wrote. They can hold file names |

The ids of `health` and their values: `uptime` (`days`), `disk` (`free_kb`, `total_kb`), `disk_health` (`smart`), `memory` (`free_pct`), `battery` (`max_pct`, `cycles`), `crashes` (`names`), `filevault`, `firewall`, `sip`, `gatekeeper`, `auto_updates`, `time_machine` (`days`), `startup_orphans` (`names`).

In a clean, `gone` means no current candidate matched that key. The completed `item` event and the final outcome show `kb: 0` and omit `action`. This does not prove that the files disappeared. `skipped` means the item was left in place.

A group can return `failed` and `kb: 0` even if an earlier file in the group reached the Trash. Use the final `freed_kb` and `trashed_kb` totals for the run. Adding up item values can miss that earlier work. Check the report before retrying.

`text` and `message` are for people and can be localized. A program with words of its own keys them on `id`, `task` and `code`.

`history --json` has `trashed_kb`, `by` (`app`, `schedule`, `terminal`) and `report` for each run; they are null or empty for runs of an older macup.

## Details

- **App Store versions without `mas`:** Apple's public lookup by bundle id, in the store of the Mac's region (the US one when the region is unknown), and only with `--events`. It does not know every app (on 2026-12-03 it answered for WhatsApp and not for `com.apple.iWork.Pages`), so an app without an answer goes to `not_compared`. It is never called up to date.
- **Why an app is `unknown`:** `no_version` (the app does not say its own), `feed_not_https`, `feed_unavailable`, `feed_unsupported`, `no_feed_version` (nothing for this Mac), `older_feed` and `older_source` (the feed or the catalog is behind the app), `not_in_catalog`, `several_casks`, `no_catalog_version` (the catalog says `latest` instead of a number), `other_numbering` (the catalog's version begins with another number: another major version, or a package numbered on its own), `no_catalog`. When several sources failed, it is the reason of the first one asked.
- **Who holds the lock:** a file `run` next to `lock/pid` with the mode, the start and `MACUP_BY`; `refused` with `busy` carries it as `run`. When an older macup holds the lock, its fields are empty strings.
- **Leftovers that need an administrator** are offered only in an interactive terminal, so `--json` never lists them and no password is asked.
- `found` lines come together, after the last `measuring` of the cleanup part: an item is final only once the sizes measured in the background are in and items in use are marked. A running total of what was found stays at zero until then. They come in the order of `cleanable`.
- `measuring` comes once per cleaner step and per app, not per item, and not twice in a row with the same line. Steps without a size of their own send none.
- For a pick restricted to active cleanup tasks, `start.parts` is `["cleanup"]`. The `cleanup` part sends `started` and `done` around its items. Adding checks to `--only` can add parts and health events. For example, `--only clean.spm,check.disk` includes `mac` before `cleanup`.
- An `item` `done` for a `gone` key has no `started` line before it.
- `reason: open` also covers an item still in use or changed since the check. A failed item has `kb: 0`. The totals still include measured space recovered before the failure.
- A field without a value is left out, not sent empty: `from`, `to`, `path` and `via` of an update, `id` and `version` of an app, `action` of a `gone` item, `reason` and `detail` when there is none.
- `crashes` is always `ok`; its `names` are the apps that crashed 3 or more times in the last 7 days.
- `startup_orphans.names` has each app once, however many launch agents it left.
- If either `tmutil` call times out or exits 124, `time_machine` is `unknown` with no values and stays out of `unseen`. Otherwise, a nonzero exit from `tmutil destinationinfo` or missing `Name` on stdout gives `warn` with no values. Once a destination is reported, macup takes the last `YYYY-MM-DD` pattern on stdout from `tmutil latestbackup`, even on a nonzero exit. It checks only the format, so `2026-99-99` matches. With no match, the state is `unknown` with no values and `unseen` includes `time_machine`.
- `disk` is `unknown` with no values when `df` gives no free or total size (`df` has no time limit).
- `battery` is left out when `pmset -g batt` fails or shows no internal battery (a Mac without one). It is `unknown` with no values when `system_profiler` gets no answer within its time limit; when it answers without a cycle count or a maximum capacity, that value is left out.
- `newer_macup` is empty when macup runs from inside an app bundle: that app updates it.
- **Cleanup keys do not freeze file lists.** The SwiftPM cache (`clean.spm`) and Trash (`clean.trash`) use folder paths. New or replacement files in those folders can be deleted under the same key. AI tool leftovers (`clean.ai_tools`) also use group keys that can stay the same as files come and go.
- Some keys include a list of paths. For example, a new stale build folder can change the `clean.stale_artifacts` key. A change inside an existing folder need not change its path or key.
- [Storage review tokens](storage.md#move-only-what-you-reviewed) are separate from `--pick` keys. `macup storage trash` rechecks each reviewed item’s identity before moving it to Trash. Supplying the token authorizes the move without another prompt.
- `result` keeps `log`, as plain `--json` does.
