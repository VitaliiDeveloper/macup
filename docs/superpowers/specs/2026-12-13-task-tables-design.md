# Task tables in the docs

## Why

The docs say what macup checks, updates and cleans in bullet lists. A person reading them should see, task by task, what macup looks at or removes, why, and what stays, without reading paragraphs. The tables must grow and shrink with the code: a task added to `Tasks.all` and left out of the docs is a failing test.

## Goals

- One table row per task id from `Tasks.all`, in exactly one of three files:
  - `docs/what-it-cleans.md`: `clean.*`. The file and its anchors stay (README, `usage.md` and `safety.md` link to them). Each section (safe, standard, aggressive, only when you pick them, only after `macup check`, reported) gets a table: Task · What goes · Why it can go · What stays. How it goes (deleted, to the Trash, stopped) is in the section heading, or a column where a section mixes them.
  - `docs/updates.md` (new): `update.*`. Task · Tool · What it runs · Skipped when.
  - `docs/checks.md` (new): `check.*`. Task · What it looks at · Why it matters · When it warns.
- Long conditions (AI chats, worktrees, programs left running) keep their sections under the tables.
- README and the other docs change only their links: `what-it-cleans.md#updates` goes to `updates.md`, and `checks.md` is linked.
- A unit test next to `ConfigTasksTests`: the task ids in the tables of the three files are exactly the ids of `Tasks.all`, each once.

## Non-goals

- No generation of docs from code; no new fields on `Task`.
- No change to the interface texts, translations or behaviour.

## Anti-goals

- A safety promise of the old text lost in the move.
- A "why" that the code, `CHANGELOG.md` or `docs/superpowers/specs` do not support. Those go to the user as a list instead.

## Approaches

1. **Hand-written Markdown tables + an id test** (picked). Easy to read and edit; the test keeps them in step with the code.
2. Tables generated from code: paragraphs of "why" in Swift strings, hard to read and edit there.
3. CSV files rendered by GitHub: no code formatting or links in cells.

## Checks

- An independent agent maps every clause of the old `docs/what-it-cleans.md` (and the parts of `README.md` that move) to the new files.
- Facts in the new rows are checked against the code.
- `swift test` and `tests/run.sh` pass.
