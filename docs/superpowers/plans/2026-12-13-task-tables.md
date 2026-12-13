# Task tables Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One docs table row per task id, in `docs/checks.md`, `docs/updates.md` and `docs/what-it-cleans.md`, kept in step with `Tasks.all` by a unit test.

**Architecture:** Hand-written Markdown. A row starts with `` | `<id>` ``; `DocsTablesTests` collects those ids per file and compares them with `Tasks.all`.

**Tech Stack:** Markdown, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-13-task-tables-design.md`

## Global Constraints

- Docs in English, the plain style of the existing docs; no claim the code, `CHANGELOG.md` or specs do not support.
- `docs/what-it-cleans.md` keeps its name and the heading behind `#only-after-macup-check-never-with-enable` (linked from `usage.md`).
- No change to code, interface texts or translations.

## Review Focus

- A clause of the old `docs/what-it-cleans.md` that no new file carries (checked by the verifier agent).
- A row whose level, Trash/delete or pick-only rule differs from the code (checked by the verifier agent against the code).
- A task row in the wrong file, or a table row whose first cell is a backticked id of another kind (the test reads only rows of the file's own group, so a misplaced row shows as missing).
- Links that pointed at `what-it-cleans.md#updates` or `#health-and-security-checks` (grep after the move).

---

### Task 1: The id test

**Files:**
- Create: `tests/MacupCoreTests/DocsTablesTests.swift`

- [x] **Step 1:** `testEveryTaskHasOneRow`: ids of rows `` | `check.…` `` in `docs/checks.md`, `update.…` in `docs/updates.md`, `clean.…` in `docs/what-it-cleans.md`; no task without a row, no row without a task, no task twice.
- [x] **Step 2:** `swift test --filter DocsTablesTests` fails: no `docs/checks.md`, no `docs/updates.md`, 99 ids without a row.

### Task 2: The tables

**Files:**
- Create: `docs/checks.md` (Task · What it looks at · Why it matters · When it warns)
- Create: `docs/updates.md` (Task · Tool · What it runs · Skipped when)
- Modify: `docs/what-it-cleans.md` (Updates and checks move out; each cleanup section gets a table: Task · What goes · Why it can go · What stays)
- Modify: `README.md`, `docs/safety.md`, `docs/usage.md`, `docs/configuration.md`: links and nav lines
- Modify: `docs/development.md`: a new task needs a row
- Modify: `CHANGELOG.md`: `## Unreleased`, one line

- [ ] **Step 1:** Facts per task from the code (three read-only agents: checks, updates, cleanup), each with its source.
- [ ] **Step 2:** Write the three files from those facts.
- [ ] **Step 3:** `swift test --filter DocsTablesTests` passes; `swift test` and `tests/run.sh` pass.
- [ ] **Step 4:** A fresh agent maps old to new clause by clause and checks the rows against the code; fix what it finds.
- [ ] **Step 5:** Commit on `claude/task-tables` when the user asks.
