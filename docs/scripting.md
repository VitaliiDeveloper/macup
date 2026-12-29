# For scripts and other programs

[Get started](index.md) · [Usage](usage.md) · [Live events](events.md)

Private scripts and interfaces can use JSON and live events within your [licensed use](install.md#license). Under the Community License, distributing macup or offering others a GUI, plugin, API or hosted service built on it requires [separate written permission](mailto:lavreniuk.vitalii@gmail.com), even if users install the CLI themselves.

## The flow

1. Run `macup check --json` for a fresh list of cleanup candidates.
2. Show the scope and action of each choice. Get fresh approval for every run, including retries. **A folder pick can permanently delete files added after the check.** The default `safe` level leaves the Trash alone, but explicitly picking `clean.trash` can empty it even if every file in it has changed.
3. **`macup clean --pick key,… --json` acts without confirmation.** Send only nonempty keys approved for this run. Keep only the matching cleanup tasks in `--only` and preserve `--skip` and `--enable`. Never turn storage paths or review tokens into picks.

**If nobody selected anything, skip the command.** Omitting `--pick` entirely can run ordinary cleanup. An empty value selects nothing. A trailing `--pick` also selects nothing on its own. If another option follows `--pick` directly, macup takes that option as a key.

Both commands can [delete old reports and trim logs](configuration.md#automatic-report-cleanup) even with `--only`. Pass `--skip clean.reports` to both to keep previous entries. Completed runs still attempt to write a report and append to history.

Add `--events` to either command to get [one JSON object per line](events.md) as the run progresses. If the stream ends without a terminal event, [check the previous run before retrying](events.md#when-the-stream-ends-early).

## Invoking a bundled executable

If you have permission to bundle macup, use the absolute path to the executable inside the bundle. Pass arguments separately. Keep the user's valid absolute `HOME`, set `MACUP_BY=app` for history, disconnect stdin and read stdout and stderr separately without a terminal. A minimal system `PATH` is enough to start. macup normally adds common tool directories. Installed tools, permissions and [network access](safety.md) affect coverage.

Use this invocation set for an integration.

- `version`, `tasks --json`, `history --json` and `reports --json` for context.
- `check --json` (optionally `--deep`), `apps --json` and **explicitly approved** `clean --pick KEY --json`. See [events](events.md#example-with-a-bundled-executable) for progress and cancellation.
- [Standalone storage commands](storage.md) with `--json`. Require a separate user decision before `storage trash`.

Leave self-update, self-uninstall and schedule installation to the owner of the installation. The caller is responsible for restricting the commands it launches. Keep paths, reports and tokens out of diagnostics.

## Commands

| Command | What it prints |
|---|---|
| `macup check --json` | One object, [below](#the-check-object) |
| `macup check --deep --json` | Adds [storage](#storage-results) to the check result |
| `macup storage … --json` | One [standalone reply](#storage-results). No event stream |
| `macup clean --pick key,… --json` | Acts on [current candidates](#cleanable-items) matching the keys, including opt-in and aggressive ones. Skips updates. Checks can run if you include them in `--only`. Returns the same object with [`outcomes`](#what-a-pick-returns) |
| `macup all --json`, `macup update --json`, `macup clean --json` | **Can install updates or permanently delete files.** The same object after the run with an empty `cleanable` |
| `macup apps --json` | A check result with empty `cleanable` and an `updates` object. It lists outdated apps (`items`), apps it could not compare (`not_compared`) and an inventory (`apps`). [Update fields](events.md#new-fields-of-the-result) |
| `macup tasks --json` | Every task: `id`, `group`, `default`, `on`, `text`; and the path of the config. With `--only`, `clean.reports` can show `on: false` while old reports still expire. Use `--skip clean.reports` to stop automatic cleanup |
| `macup history --json` | A `runs` array with one object per record in `history.csv`, including `trashed_kb`, `by` (`app`, `schedule`, `terminal`) and `report` |
| `macup reports --json` | `folder`, `count`, `kb`, and `reports`: each with `file`, `date`, `mode` and `kb` |
| `macup check --json --events`, `macup clean --pick key,… --json --events` | One object per line as the run goes: `start`, `part`, `health`, `update`, `measuring`, `found`, `item`. Possible [terminal events](events.md#events-one-json-object-per-line) are `result` (the object below with `health`, `updates`, `unseen` and more detailed `outcomes`), `stopped` on cancellation (exit status 130) and `refused` before the run's tasks begin. The stream can end before a terminal event arrives. |

## The check object

Size fields ending in `_kb` count 1,024-byte units. The [storage fields](#storage-results) use bytes.

| Field | What it holds |
|---|---|
| `schema`, `version`, `mode`, `date`, `seconds` | Schema version, macup version, run mode, local end time (`YYYY-MM-DD HH:MM`) and elapsed whole seconds |
| `free_kb`, `total_kb` | Free disk space measured after the tasks run and total capacity measured at startup |
| `freed_kb`, `trashed_kb`, `stopped_programs` | What the run freed, moved to the Trash, stopped |
| `could_free_kb`, `could_free_more_kb`, `to_trash_kb` | Estimated size for cleanup at the selected level, extra items available at a higher level or by picking, and data cleanup at the selected level would move to the Trash. These are estimates, with known busy items left out of check results |
| `updated`, `skipped_open` | What was updated; apps skipped because they were open |
| `needs_attention` | Warnings and failure messages from the run |
| `failed_steps` | Number of failed steps, including incomplete deep scans and report or history writes |
| `newer_macup` | Newer macup version, or an empty string if none was found or checked |
| `report`, `log` | The same report path in both fields, empty on report write failure. The report includes the recorded command output |
| `items` | Structured task messages with `section`, `kind` (`ok`, `info`, `warn`, `fail`), `text` and `details` |
| `outcomes` | Results of attempted cleanup actions and unmatched picks. Plain JSON entries have `key` and `result`. [Events](events.md#new-fields-of-the-result) add detail |
| `cleanable` | Every item that can be cleaned, [below](#cleanable-items) |

### Cleanable items

| Field | Meaning |
|---|---|
| `key` | Pass it to `--pick` |
| `task`, `level`, `kb`, `text` | Which task, which level, how big, what it is |
| `opt_in` | Outside automatic cleanup with the current settings. Some tasks can be enabled and others [require an individual pick](what-it-cleans.md#only-after-macup-check-never-with-enable) |
| `in_clean` | The item qualifies for automatic cleanup at the selected level. Check `busy` separately |
| `hidden` | The terminal list leaves the item out, typically because it measures less than 1 MiB. Its key can still be picked |
| `busy` | In use right now: the cleanup skips it |
| `action` | `delete`; `trash`: moved to the Trash, freed when you empty it; or `stop`: a program left running is stopped |

`cleanable` comes in the order of the terminal list, items under 1 MB included: caches `safe`, `standard`, `aggressive`, then those taken only when picked, then leftovers, containers, worktrees, AI chats, editor workspace data and programs left running.

A `key` identifies a candidate or group. **It does not capture a snapshot.** macup looks for the key again at cleanup time. Skip the pick if the person wants to limit deletion to the files they saw.

- The SwiftPM cache (`clean.spm`) and Trash (`clean.trash`) can keep the same key as files come and go. AI tool leftovers can also keep their key as the group changes.
- Stale project groups (`clean.stale_node_modules` and `clean.stale_artifacts`) include the list of folder paths in the key calculation. A different list can change the key. Files inside the same folders can still change.

If the person approves only specific personal files, skip the group pick. [Storage review](storage.md#review-a-file) issues a token for each eligible file. `storage trash` rechecks its identity and metadata before moving it to the Trash.

## What a pick returns

An unmatched key gives `gone` and exit 3. Changes inside a folder can go undetected.

Check the `key` and `result` of each entry in `outcomes` even on exit 0. For example, if macup removes a file but leaves a protected `Backups` folder in the Trash, it can report `partial` with `failed_steps` set to 0.

| `result` | Meaning |
|---|---|
| `cleaned` | The selected action completed |
| `partial` | Part of it stayed: chat sessions in use, what macOS would not let macup move or delete, or what macup never deletes |
| `skipped` | The item stayed in place, for example because it was in use |
| `failed` | The action failed. Check the report before retrying |
| `gone` | No item has this key any more |

`freed_kb` excludes `trashed_kb`. For a Trash move, macup counts at most the smaller of the source and destination sizes. An incomplete measurement can leave a successful move with zero credit.

If a folder loses all its entries before macup can list them, emptying that folder alone returns `failed`. If a listed entry disappears without a confirmed removal, macup leaves that folder's decrease out of `freed_kb`.

## Storage results

```bash
macup storage scan "$HOME/Downloads" --json
macup storage duplicates "$HOME/Downloads" --json
macup storage apps --json
macup storage ai --json
```

Check the exit status and stderr even with `--json`. Standalone syntax errors can leave stdout empty (2). A review refusal can return `{"selections":[]}` (2 for invalid paths or paths outside the scope, otherwise 3). On interruption (130), Trash reports completed outcomes. Other storage commands may return no object.

Scan and duplicate replies wrap the report in `storage`. Deep checks add that same field to the existing schema 1 result only when requested. An ordinary check omits it. The [group lists, limits and exclusions](storage.md) differ by command. No storage finding goes into `cleanable`, cleanup estimates or ordinary history.

Example scan excerpt with the home shortened to `/fixture`. This shows one group and one file. Use a JSON parser to preserve spaces, tabs, line breaks and Unicode in paths.

```json
{
  "storage": {
    "scope": "/fixture/Downloads",
    "incomplete": false,
    "groups": [{
      "group": "children",
      "scope": "/fixture/Downloads",
      "incomplete": false,
      "truncated": false,
      "logical_bytes": 7,
      "allocated_bytes": 4096,
      "items": [{
        "path": "/fixture/Downloads/Example.dmg",
        "logical_bytes": 7,
        "allocated_bytes": 4096,
        "modified": 1700000000
      }]
    }],
    "matched_logical_bytes": 7,
    "matched_allocated_bytes": 4096
  }
}
```

| Field | How to use it |
| --- | --- |
| `scope`, `group` | Absolute scan or group root and stable group name. The deep project group can include external roots. Each duplicate set has its own `duplicates` group |
| `incomplete` | Check both report and group. Keep verified entries on exit 3. [Unrelated deep groups](storage.md#add-a-scan-to-a-check) can stay complete. An inaccessible root can return zero totals. A partial scan cannot establish an empty folder or a decrease |
| `truncated` | Only the item list hit a limit. Group totals still count all measured matches |
| `logical_bytes`, `allocated_bytes` | File length (`st_size`) and allocation (`st_blocks × 512`), in bytes. Folder totals include descendant files and folder allocation. Duplicate searches skip files with `logical_bytes` equal to zero. Duplicate totals include all members |
| `modified` | Unix time in whole seconds |
| `matched_logical_bytes`, `matched_allocated_bytes` | Combined scan filters before caps, counting overlap once |
| `private_state_excluded` | When true, `--changes` omitted macup's state directory |
| `skipped_packages` | Present and true when the scanner skipped a package. Standalone scans, comparisons and duplicate searches omit package sizes and contents. Deep checks count local packages as single items |
| `skipped_cloud_items` | Present and true when the scanner skipped a dataless file or folder or a name ending in lowercase `.icloud` |
| `baseline_missing`, `delta_bytes` | First comparable sample has `baseline_missing: true`. Later samples report a signed allocation change, including zero. If both fields are absent, do not infer a comparison |

Both skip flags belong to `storage` and contain no paths. A skipped descendant alone does not set `incomplete`. Check that field separately, including when a package or cloud placeholder blocks the requested root.

### AI storage inventory

`storage ai --json` returns one `ai_storage` object with `incomplete` and a `tools` array. The array always includes `codex`, `claude_code` and `claude_desktop`, in that order.

| Field per tool | Meaning |
| --- | --- |
| `tool`, `activity` | Tool associated with the known storage layout. Activity is `unknown`. |
| `roots` | Objects with absolute `path` and `status` of `complete`, `missing`, `excluded`, `incomplete` or `unavailable`. `known_host` identifies an app known to use that path when the tool runs as one of its services. Missing roots omit `known_host`. |
| `incomplete` | One or more measurements for this tool are incomplete or unavailable. Read the root statuses before interpreting zero values. |
| `skipped` | Reasons without paths, when encountered. Possible values are `packages`, `cloud_items`, `symbolic_links`, `foreign_owners` and `other_volumes`. A descendant skip alone allows exit 0. |
| `categories` | Objects with `category`, `logical_bytes`, `allocated_bytes` and a `review_reason` that describes why the data may matter. Each counted entry contributes to one category. |
| `rankings` | Items grouped by `kind` (`codex_sessions`, `visualization_ids`, `claude_projects` or `desktop_records`). Each list contains up to 10 storage items ranked by allocated bytes, `truncated` indicates more matches, and visualization items also have an `id`. |

The byte fields and `modified` use the same units as other storage reports. Ranking items are already included in the category totals. See the [inventory scope and limits](storage.md#inspect-ai-storage) for how data types and skips affect these amounts. Treat exact paths and identifiers as private.

### App inventory and reviewed moves

An empty inventory looks like `{"apps":[],"incomplete":false,"skipped_linked_folders":[]}`. Each app has `path`, `bundle_id`, `vendor`, `executable`, `protected`, `privileged_services`, `uninstallers` and `related`. Missing `running` means unknown. A related item has `path`, `kind` (`data`, `vendor` or `shared`) and `selectable`.

`skipped_linked_folders` lists linked reporting folders and `.app` links at all three inventory levels, including broken links. These skips alone allow exit 0 with `incomplete: false`.

On exit 3, `storage apps --json` sets `incomplete: true`. The first problem determines `incomplete_reason`. For `unverified`, macup could not verify an entry or folder. For `running_link`, a process is using a link. Both include `incomplete_path` when known. The other reasons have no path. `processes_unavailable` means the process check failed and `no_roots` means no Applications folders were specified. Keep paths out of shared logs.

An app has `unverified_path` when macup could not check a vendor folder in `Application Support` for an uninstaller. The inventory is incomplete and review refuses that app. This alone does not stop review of the others.

A skipped app link, even a link to Safari, makes every related item `selectable: false` and blocks earlier tokens for related data while the link exists. macup skips the deeper ownership check, so a helper or extension's cache may appear under the parent app with `kind: "vendor"`.

You can still request a bundle-only review of another supported app unless a process uses the skipped link. Few bundles qualify. Even a link inside a framework prevents a move. A selectable item still needs [fresh validation](storage.md#inspect-installed-apps).

On `app_refused`, `storage review-app --json` exits 3 and writes `{"selections":[]}` to stdout. The code and a localized explanation go to stderr and can include a path. Run `macup storage apps --json` to check the inventory instead of parsing translated text.

```bash
macup storage review "$HOME/Downloads" --file "$HOME/Downloads/Example.dmg" --json
```

Both review commands can write a key. On success expect `selections` in request order, with the owner last for apps. Example with the token redacted.

```json
{"selections":[{"path":"/fixture/Downloads/Example.dmg","token":"REDACTED"}]}
```

**Show each original path and get approval first.** Pass only approved tokens to [`storage trash`](storage.md#move-only-what-you-reviewed) with `--json`. Read each `outcomes` entry independently, even on exit 3. `result` is `trashed`, `refused` or `failed`. The optional `reason` is a machine code such as `changed`, `collision` or `app_refused`. A refused token can have an empty path. A failed move can have a destination. Preserve that location for [recovery](storage.md#recover-a-move).

```json
{"outcomes":[{"path":"/fixture/Downloads/Example.dmg","result":"trashed","destination":"/fixture/.Trash/Example 2.dmg"},{"path":"","result":"refused","reason":"invalid_token"}]}
```

Keep both `path` and `destination`. In this example, `Example.dmg` was already in Trash. macup chose a numbered name. A late conflict or exhaustion of the numbered names returns `collision` if the original is safe.

## Stability

- `--pick` asks nothing: the program that calls it shows the choice to the person first.
- Texts come in the language of `--lang` or the config.
- Maintenance results, tasks, history and reports use `"schema": 1`. Accept added fields. Event envelopes and standalone storage replies need their own parsing.
- Exit status: [Usage → Exit status](usage.md#exit-status).
