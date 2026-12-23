# For scripts and other programs

[← README](../README.md) · [Usage](usage.md) · [Live events](events.md)

A program that shows macup's results its own way (a menu bar app, a GUI) needs no terminal output to parse.

## The flow

1. `macup check --json` lists what can be cleaned, each item with a stable `key`.
2. Your program shows the choice to the person.
3. `macup clean --pick key,… --json` cleans exactly those items and asks nothing.

Add `--events` to either command to get the run as it goes, one JSON object per line: [events.md](events.md).

## Commands

| Command | What it prints |
|---|---|
| `macup check --json` | One object, [below](#the-check-object) |
| `macup clean --pick key,… --json` | Cleans exactly the items with these keys, opt-in and aggressive ones too, runs no update and no check, and prints the same object with [`outcomes`](#what-a-pick-returns) |
| `macup all --json`, `update`, `clean` | The same object after the run; `cleanable` is empty |
| `macup apps --json` | The object of a check with nothing to clean, and `updates`: which apps that update themselves are behind (`items`, with `via`), which could not be compared (`not_compared`) and every app with its state (`apps`). The fields: [events.md](events.md#new-fields-of-the-result) |
| `macup tasks --json` | Every task: `id`, `group`, `default`, `on`, `text`; and the path of the config |
| `macup history --json` | The runs of `history.csv` as objects, with `trashed_kb`, `by` (`app`, `schedule`, `terminal`) and `report` |
| `macup reports --json` | `folder`, `count`, `kb`, and `reports`: each with `file`, `date`, `mode` and `kb` |
| `macup check --json --events`, `macup clean --pick key,… --json --events` | One object per line as the run goes: `start`, `part`, `health`, `update`, `measuring`, `found`, `item`, and last `result` (the object below with `health`, `updates`, `unseen` and more detailed `outcomes`), `stopped` after SIGTERM (exit status 130) or `refused` when the run never began. The format: [events.md](events.md) |

## The check object

| Field | What it holds |
|---|---|
| `free_kb`, `total_kb` | Disk space after the run |
| `freed_kb`, `trashed_kb`, `stopped_programs` | What the run freed, moved to the Trash, stopped |
| `could_free_kb`, `could_free_more_kb`, `to_trash_kb` | What a plain clean could delete; what more a higher level or a pick could; what a plain clean would move to the Trash. Busy items are left out |
| `updated`, `skipped_open` | What was updated; apps skipped because they were open |
| `needs_attention` | Warnings from the health checks |
| `failed_steps` | Number of failed update, cleanup, report or history steps |
| `report` | The report's path, empty on write failure; `log` is the same path (the command output is at the end of the report) |
| `items` | Every line of the run with its `section`, `kind` (`ok`, `info`, `warn`, `fail`), `text` and `details` |
| `cleanable` | Every item that can be cleaned, [below](#cleanable-items) |

### Cleanable items

| Field | Meaning |
|---|---|
| `key` | Pass it to `--pick` |
| `task`, `level`, `kb`, `text` | Which task, which level, how big, what it is |
| `opt_in` | Cleaned only when picked or enabled |
| `in_clean` | A plain `macup clean` takes it |
| `hidden` | Under 1 MB, so the terminal list leaves it out; it can still be picked |
| `busy` | In use right now: the cleanup skips it |
| `action` | `delete`; `trash`: moved to the Trash, freed when you empty it; or `stop`: a program left running is stopped |

`cleanable` comes in the order of the terminal list, items under 1 MB included: caches `safe`, `standard`, `aggressive`, then those taken only when picked, then leftovers, containers, worktrees, AI chats, editor workspace data and programs left running.

A key stays the same from run to run while the item holds the same things. When it changes (another old version, a new stale build folder), so does the key; AI tool leftovers keep theirs.

## What a pick returns

A key that is no longer there is reported and the exit status is 3. `outcomes` says what became of each item: its `key` and `result`:

| `result` | Meaning |
|---|---|
| `cleaned` | |
| `partial` | Part of it stayed: chat sessions in use, what macOS would not let macup move or delete, or what macup never deletes |
| `skipped` | |
| `failed` | |
| `gone` | No item has this key any more |

`trashed_kb` went to the Trash and is not in `freed_kb`.

## Stability

- `--pick` asks nothing: the program that calls it shows the choice to the person first.
- Texts come in the language of `--lang` or the config.
- Every object has `"schema": 1`. New fields may be added, and the number changes only when an existing field does.
- Exit status: [Usage → Exit status](usage.md#exit-status).
