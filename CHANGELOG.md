# Changelog

## 3.8.1 — 2026-12-29

**License change.** Before upgrading, review the [Macup Community License 1.0](https://github.com/VitaliiDeveloper/macup/blob/v3.8.1/LICENSE). Individuals and teams of up to 3 people can maintain their own Macs for free. Larger organizations and anyone servicing clients’ Macs need a [paid business license](mailto:lavreniuk.vitalii@gmail.com). Redistribution and offering third-party products built on macup require separate written permission.

This release has no automatic switch to MIT. Versions through 3.2.0 remain under MIT. Releases 3.3.0 through 3.8.0 retain their FSL-1.1-MIT terms, including MIT rights after two years per version.

- Run `macup docs` to open the [web guide](https://macup.pages.dev/) in your default browser. If the site is unreachable, macup opens its bundled copy with offline search and command copying. If the browser fails to launch, macup prints the URL or local path and returns the launcher's exit code.
- See a sample check in the [quick start](https://macup.pages.dev/) and copy individual commands from the [command guide](https://macup.pages.dev/usage).
- `macup storage ai --json` omits `known_host` for missing data folders.

## 3.8.0 — 2026-12-28

- macup now supports only Apple silicon Macs (M1 or newer). The minimum stays at macOS 13 Ventura. The release archive stays universal for existing installers and updaters.
- The 3.8 installer and `macup self-update` warn when they detect an Intel Mac. Older updaters cannot show this warning before upgrading to 3.8.
- `macup check --deep` counts local packages such as apps without listing their contents. Standalone scans, comparisons and duplicate searches skip packages. Text and JSON flag skipped packages and cloud placeholders.
- [Inspect a folder](docs/storage.md) with `macup storage scan`. See its largest entries, large files, installers and archives. Only scans of your home or `~/Downloads` list old downloads. These are direct entries in `~/Downloads` last modified at least 91 full days ago. If macup cannot open the folder, text explains the problem and omits the totals.
- Add `--changes` to [compare disk use](docs/storage.md#compare-two-scans) across complete scans of the same folder with the same exclusions. Text shows increases and decreases in units such as KiB and MiB. JSON gives exact byte counts.
- `macup storage duplicates` [compares file contents](docs/storage.md#find-exact-duplicates) and skips files with a logical size of 0 bytes. Files can share disk blocks, so a match does not guarantee savings.
- `macup check --deep` now includes grouped measurements in [JSON and the final result event](docs/scripting.md#storage-results). Repeat `--exclude-dir` to leave folders out of scans. Exclusions do **not** disable cleanup tasks. A partial deep scan flags the affected groups and exits with status 3.
- `storage apps` lists installed apps and related data. An incomplete list now identifies the first problem. `storage review-app` explains common refusals. Few apps qualify for removal. A running app or helper can block a move even under a numbered name in Trash. A skipped app link at any listed depth, even a link to Safari, blocks all related data moves. You can still [review another supported app](docs/storage.md#inspect-installed-apps) on its own if the link is idle.
- `macup storage ai` [reports local storage](docs/storage.md#inspect-ai-storage) for Codex, Claude Code and Claude Desktop. Text and JSON show logical and allocated sizes, including session data, generated files, caches and the Cowork virtual machine.
- [Review a file](docs/storage.md#review-a-file) or app before moving it. If saving a new [review key](docs/configuration.md#files-macup-makes) is interrupted, you can retry the review. `storage trash` moves only selected items and tries [numbered names](docs/storage.md#move-only-what-you-reviewed) without overwriting anything. Each move can fail independently. Ordinary cleanup can still delete files permanently.
- `--skip clean.reports` and `--skip 'clean.*'` now preserve old reports, history and `schedule.log` even during `macup apps`. The same skips work in the config. `--only` still allows [automatic report cleanup](docs/configuration.md#automatic-report-cleanup).
- `macup reports clean` counts empty files and legacy logs. The prompt counts each [hard link](docs/usage.md#reports-and-history) by name. It includes a file’s size once and only if no link will remain. A failed listing or measurement stops deletion. Incomplete cleanup exits with status 3. [#82](https://github.com/VitaliiDeveloper/macup/pull/82) [#105](https://github.com/VitaliiDeveloper/macup/pull/105)
- Cleanup reports missing targets and counts only verified space freed or moved to Trash. Incomplete measurements can understate the totals. [#83](https://github.com/VitaliiDeveloper/macup/pull/83)

## 3.7.2 — 2026-12-24

The universal macOS executable is signed with Developer ID and notarized by Apple. No changes to cleanup or update behavior.

## 3.7.1 — 2026-12-24

Fixed:

- **Safer cleanup.** Replacing a parent folder with a symlink during removal can no longer redirect cleanup to another folder. File names with line breaks cannot turn into separate cleanup targets. Ordinary Trash moves refuse to overwrite existing files and leave the source in place across volumes.
- **Keep pinned runtimes and tracked build files.** macup reads linked version files and multi-line Node manifests, distinguishes Python 3.1 from 3.10, and skips removal when Git, a pin scan or version sorting cannot give a reliable answer.
- **Report failed operations accurately.** Update checks distinguish tool failures from an up-to-date result. Cleanup totals count only the space recovered, and failed report or history writes return an error.
- **Trash moves** no longer require permission to list the destination folder. Uninstall now exits with status 3 and skips the success message if a folder or program copy remains or `brew uninstall macup` fails.
- **Partial scans** still list candidates in readable folders. Git stopping at a volume boundary no longer hides untracked build folders. macup checks version pins only when a managed runtime folder exists. If a version scan is incomplete, macup keeps older runtimes and reports the reason and path.
- **Homebrew** still checks for upgrades after a failed `brew update` and reports the failure with exit status 3. Cask detection also checks `~/Applications`.
- **Keep the previous schedule** if launchd rejects its replacement. System probes now have time limits to keep a stalled tool from blocking a check.

You can now verify the origin of release archives with GitHub build attestations. [Verification instructions](docs/development.md#releases).

## 3.7.0 — 2026-12-21

Fixed:

- **`clean.playwright` no longer removes the browsers a project still uses.** It kept the newest build of each browser and offered the older ones, but a project pinned to an older Playwright uses an older build, so its tests failed until `npx playwright install` downloaded it again. macup now follows Playwright's own rule: every install is listed in `~/Library/Caches/ms-playwright/.links`, and a build that no live install's `browsers.json` names is unused. A link to a folder that is gone names nothing. While any install cannot be read (a project on a disk that is not connected, a folder macOS asks before opening, a `browsers.json` that does not parse), or without `.links`, no Playwright build is offered. Puppeteer and Cypress keep no such list: the newest of each still stays.

Added:

- **`macup apps` says which apps outside Homebrew and the App Store are behind, up to date, or cannot be compared, and why.** It asks each app's own update feed first: Sparkle, or the `app-update.yml` of Electron apps (the developer's server or the latest GitHub release). Homebrew's cask catalog answers for the rest, now also by bundle id or by the app a cask deletes on uninstall, which finds apps installed from a `.pkg` (Tailscale, TeamViewer, Zoom). It only looks: for an outdated app that Homebrew could take over it prints `brew install --cask --adopt <cask>` and runs nothing. `macup apps --json` has every app with its state. [How it works](docs/updates.md#apps-that-update-themselves).
- **`check.creative` measures more (still never deletes):** Final Cut Pro's proxies and optimized media (`Transcoded Media`) together with its render files, which the same File → Delete Generated Library Files clears; the CapCut cache (`~/Movies/CapCut/User Data/Cache`); HyperFrames caches (`~/.cache/hyperframes` and its extract cache in the temporary folder), with `npx hyperframes clean --global --dry-run`, which lists what HyperFrames itself would remove. Final Cut Pro is found in `~/Applications` too.

Changed:

- **`update.apps` in `macup check` uses the same sources as `macup apps`,** so a check now also asks the servers the apps themselves ask for updates (https only, answers are kept for 3 hours). It names the source of each newer version and counts the apps it cannot compare; their names are in the report. An app newer than the catalog is no longer called up to date, `2.0` and `2.0.0` are the same version, and apps in subfolders count. In `--json --events`, `updates.items` has `via`, `updates.apps` is new, and `updates.not_compared` also names apps that update themselves.
- **The docs list every task in a table:** [what it updates](docs/updates.md) (the tool, the command, when it is skipped), [what it cleans](docs/what-it-cleans.md) (what goes, why it can go, what stays) and [what it checks](docs/checks.md) (what it looks at, why, when it warns). A test keeps the tables in step with `macup tasks`.

## 3.6.2 — 2026-12-09

Changed:

- **`macup check` lists caches by level: all `safe`, then `standard`, then `aggressive`, then those taken only when you pick them (the Trash).** Before, they came in the order the cleaners ran, so the levels were mixed. Inside one level the order is as before. Leftovers of deleted apps, containers, worktrees, AI chats and editor workspace data, and programs left running, stay below the caches in their own order. The numbers, ranges and level words of the pick and `--json` `cleanable` follow the order shown; `--pick` keys are unchanged. A clean still runs in the cleaners' order, so the Trash is emptied before later rows move things to it.
- **The README is short; the details are in [docs/](docs/):** installation, usage and the pick, what it cleans, safety, configuration, scripting.

## 3.6.1 — 2026-12-06

Fixed:

- **A folder in `~/Desktop` or `~/Documents` kept in iCloud Drive never counts as gone.** Turning Desktop & Documents in iCloud off, or signing out, leaves new, empty folders while the files stay in iCloud Drive, so every project there looked deleted, and its Claude Code chats (`clean.ai_chats_gone`) and editor data (`clean.editor_workspaces`) were offered for the Trash. macup now leaves them alone while iCloud Drive has a Desktop or Documents folder, or Finder's setting keeps them in iCloud.
- **`clean.app_caches` no longer offers macOS's own caches whose names do not start with `com.apple.`:** `CloudKit` (iCloud), `FamilyCircle` and `familycircled` (Family Sharing), `GameKit` (Game Center), `GeoServices` (Maps) and `PassKit` (Wallet).

## 3.6.0 — 2026-12-06

Added:

- **Containers of apps that are no longer installed** (`clean.app_containers`, on, no setting needed). `macup check` in a terminal lists each container in `~/Library/Containers` that no installed app owns, deleted apps and old dev builds alike, with its size and last change; what is inside goes to the Trash only when you pick it by its number and say yes (macOS keeps the empty folder). An app counts as installed when Spotlight knows it or when it, or an extension, XPC service or helper inside it, is in `/Applications` or `~/Applications`, so a helper with an id of its own (Telegram's `org.telegram.calls.RemoteVideo`) stays. Apple's containers, open ones, ones whose data macOS keeps from the terminal, and all of them when Spotlight is off or an app folder cannot be read, are never offered; so that macOS does not ask about access to other apps' data, without Full Disk Access macup does not open the data macOS protects (macOS 26 and later) or does not look into these containers at all and says how many there are (macOS 15 and older). If macup cannot tell again which apps are installed when you pick, the container stays and it says so. Containers named by `dev_container_prefixes` are still listed as dev builds; `clean` and `all` do not look for these containers.

Changed:

- **A dev container whose data macOS keeps from the terminal is said, not offered:** before, it was listed and the move failed.
- **Checking whether something has a file open is many times faster:** with 40 containers listed, a check spent about 15 seconds matching them against the open files.

Fixed:

- **An app linked into `/Applications` or `~/Applications` counts as installed,** also inside a linked folder of apps (Nix, home-manager): its data and background programs are no longer taken for a deleted app's leftovers.
- **After a pick that moves things to the Trash, the summary says how much went there:** "Moved to the Trash: 9 MB (freed when you empty it)", in the terminal and in the report. Before, it said "Freed: 0 KB" and nothing about the Trash, although each item said what it moved (containers, leftovers of deleted apps, worktrees, AI chats). When nothing was freed and something went to the Trash, `Freed:` is left out.

## 3.5.1 — 2026-12-04

Fixed:

- **A `--pick` key from an earlier check no longer takes items that joined since:** older Node, Ruby and Python versions, stale build folders, old test browsers and editor workspaces. Their key now names what was shown, so a key whose items changed ends as `gone`. AI tool leftovers keep one key: what joins them with time alone meets the same rule.
- **A stale `node_modules` goes only with a `package.json` next to it and nothing in it tracked by git,** like every other build folder. Without git, none is offered.
- **Xcode-beta or a renamed Xcode (`Xcode-16.2.app`) being open now keeps DerivedData, previews and simulators.**
- **What stayed is no longer "cleaned":** a folder macOS would not let macup empty all of is partial, with what went counted and a note, not a failed step; an item where only what macup never deletes stayed (the Trash's `Backups`) is partial; data of a deleted app that moved to the Trash only in part is partial, and failed when none of it moved. A tool's own exit status 2 is a failure, not "skipped".
- **When pgrep, lsof, find or git cannot answer, the item stays:** Claude Code edit backups whose transcript is in a linked project folder, a worktree whose branch git cannot name, leftovers of a deleted app when an app folder could not be read (the list then says so). A folder a program works in counts as in use, also when the home folder is reached through a link.
- **A hung `tmutil`, `diskutil`, `system_profiler`, `brew` or `du` no longer keeps a run, and its lock, forever.** Quick questions get 60 seconds, `du` and `brew outdated` the step time limit; a tool that did not answer gives no answer, never a wrong one.
- **Two runs started at the same moment can no longer both take the lock,** also when both found a lock left by a killed run. A lock folder dated in the future no longer keeps every run out.
- **A Mac where `df` fails no longer shows a critically low disk:** the disk is unknown.
- **`history --json`, `reports --json` and the result stay valid JSON whatever the files hold.**
- **An empty `PATH` no longer makes macup look for its tools in the current folder.**
- **Stopping `self-update` no longer waits for the download.**
- **The report's temporary files are never written through a symbolic link.**
- **The installer:** keeps a linked config a link, saves `--projects` even when the `project_dirs` line was removed or commented out, adds macup to `PATH` in `$ZDOTDIR/.zshrc` when that folder exists and, when your shell is bash, in the first of `~/.bash_profile`, `~/.bash_login` and `~/.profile` you have (a new `~/.bash_profile` only when there is none, so your `~/.profile` is not hidden), says "Added to PATH" only when the line was written, and points the schedule at the new copy when it removes the old copy the schedule ran. `macup uninstall` finds the `PATH` line in `$ZDOTDIR/.zshrc`, `~/.bash_login` and `~/.profile` too.

Changed:

- **`self-update` leaves a macup inside an app to that app,** and the update notice does not show there.
- **The installer and the 2.9 → 3.x bootstrap refuse to run as root or with sudo,** as macup itself does; the installer says so before it asks anything.
- **A schedule whose macup is gone is reported** instead of failing quietly every week.
- **A pick by range no longer takes editor workspace data** (it holds AI chats); pick it by its number.
- **An older Node, Ruby or Python version that a running program was started from is skipped.**
- **For other programs:** with `--events`, a command line macup rejects is a `refused` line with `code: bad_argument`; `updates.sources` is empty and `unseen` names only parts the run had, as [docs/events.md](docs/events.md) says.

## 3.5.0 — 2026-12-03

New:

- **For other programs (a GUI):** the `--json` of a clean says what became of each item (`outcomes`: a `key` and `cleaned`, `partial`, `skipped`, `failed` or `gone`), what went to the Trash (`trashed_kb`) and how many programs were stopped (`stopped_programs`). Each `cleanable` item of a check says what a clean does with it (`action`: `delete`, `trash` or `stop`).
- **`--events`, a live run for other programs:** with `--json`, `check` and `clean --pick` print one JSON object per line as they go: the parts of the run, each health check, each update, each item measured, found and cleaned, and last the result. The result then also has `health`, `updates` (with what each source could not tell) and `unseen`, and `outcomes` say what each item freed and why one stayed. SIGTERM stops a check at once, the tool it is waiting for included (a check changes nothing), and a clean after the item it is on, with a `stopped` line and exit status 130; a run that cannot begin prints one `refused` line, with the run that holds the lock. With `--events` and no `mas` installed, App Store versions come from Apple's public lookup, in the store of the Mac's region. `MACUP_BY` says who started the run, and `history --json` has `by`, `trashed_kb` and `report`. Without `--events` the output stays as it was. The format: [docs/events.md](docs/events.md).

## 3.4.0 — 2026-12-03

New:

- **`clean.ai_worktrees`:** worktrees Claude Code made in `<repo>/.claude/worktrees`, in your project folders, that are done with. Offered only when nothing in it is uncommitted (untracked files count), its HEAD is already in another branch (merged, or nothing was ever committed there; a squash merge is not seen, so it is not offered), git has not touched it for 7 days, it is not locked and no merge, rebase, cherry-pick, revert or bisect is halfway, no session Claude.app still shows works in it, and no program has it as its folder or a file open in it. Picked by its own number, it goes to the Trash; all of this is checked again right before. The branch stays, and git keeps its record of the worktree until `git worktree prune`, which macup prints after the move: until then git will not switch to the branch elsewhere or delete it, and a worktree put back where it was works again. Needs git. Files git ignores (`.env.local`, build folders) go with it.
- **Stale build folders inside Claude Code worktrees:** `clean.stale_node_modules` and `clean.stale_artifacts` now look into `<repo>/.claude/worktrees/<name>` as a project of its own, with the same rules (a build file next to it, nothing tracked by git, project untouched for `stale_project_days`). A worktree a Claude.app session still uses keeps its code; only the build output goes. Other hidden folders are still skipped.
- **`clean.ai_tools` takes an unfinished Claude Code settings write** (`~/.claude.json.tmp.<pid>.<hex>`, a week old) to the Trash. `~/.claude.json` and `~/.claude.json.backup` are never touched.

Fixed:

- **Stale build folders in a worktree git lost its record of stay:** git cannot tell there whether it tracks files in them, and macup took that for "tracks nothing".

## 3.3.0 — 2026-11-30

**A new license.** Nothing in how macup works changes.

- **License: FSL-1.1-MIT** (Functional Source License) instead of MIT. Using, changing and sharing macup stays free; a commercial product that competes with it is not allowed. Each version becomes MIT two years after its release. 3.2.0 and earlier stay MIT.
- **The README has a contents list** for quick navigation.

## 3.2.0 — 2026-11-29

**Programs left running.** A script, a test run or an MCP server whose terminal or tool quit is adopted by launchd and runs on with no one to stop it.

New:

- **`clean.stray_processes`:** `macup check` lists such programs under "Programs left running after what started them quit": what it is, how long it has run, from which folder, how much memory it and what it started hold, and the names of what it started. Picked by its own number (never by a range, never by `enable` or a plain `clean`), it is asked to quit, then stopped after 5 seconds, with everything it started; `--pick` takes its key from `--json`. Right before, macup reads the process table again and checks it is still the same process (pid and start time) and still left over; it stops only the processes that table shows under it, each with the start time listed there, and only this user's. Never listed: apps and their helpers (`.app`, `.appex`, `.xpc`), launchd's jobs, macOS's own programs, another user's, tmux, screen, zellij, dtach, abduco, ssh, ssh-agent, gpg-agent and similar programs kept on purpose, dev tools' own servers that detach on purpose (Gradle and Kotlin daemons, adb, watchman, sccache, pm2, `git fsmonitor--daemon`, nginx, epmd, postgres, MySQL with `mysqld_safe`, MariaDB, Redis, MongoDB, and the VMs of colima, lima and podman: gvproxy, vfkit, qemu), anything that started one of these, an app or another user's process, one in a terminal that is still open, one younger than an hour, and the program macup itself runs in. launchd's jobs are read from `launchctl list`, from the login's own domain (`launchctl print gui/<uid>`, which `launchctl list` may leave out over ssh) and from the system domain (`launchctl print system`: a daemon that runs as you); when any cannot be read, none is listed, and a tree holding a row of the process table macup cannot read is not listed either. The summary says how many programs were stopped, not that space was freed.
- **`check.memory`** counts Claude Code sessions open in the Claude app for a day or more, with each one's folder, age and memory (with the MCP servers and tools it started). Only counted, never stopped.

Fixes:

- **A Claude Code session whose `claude` still runs is never offered or moved** (in 3.1.0, a `claude` left open in a terminal or tmux, never opened in Claude.app and idle past `ai_chat_days`, or a day with its folder gone, could be offered, and a pick moved its chat out from under it: lsof never sees a file of an idle session open). macup reads `~/.claude/sessions/<pid>.json` and keeps every session whose pid still runs with the start time the file gives (or gives none), when it lists and again right before the move. When that folder, or the file of a running pid, cannot be read, no chat is offered.
- **Claude.app's records are refused in more cases where they may be kept elsewhere:** a Claude Code session Claude.app runs now whose record is not there (this also covers a week with no record active, when the share of recent records found says nothing), and Claude.app installed without its support folder. No chat is offered then, and the check says why.
- **`2-2` no longer takes Claude Code chats:** they go only by their own number, as 3.1.0 said.

Changed:

- **Picked leftovers count as moved to the Trash,** not as freed: background programs of deleted apps, their data and dev containers go to the Trash, and nothing is freed until it is emptied.
- **A `--pick` key of a leftover names what it takes:** the key of a background program hashes its startup file, the key of an app's data hashes its folders. A key from an older check no longer reaches another leftover that took its place in the list.
- **`xcodebuild -version`, `simctl runtime list`, `security` and `openssl` stop after 60 seconds** instead of holding up the run for good. The check says "no answer in 60 seconds, skipped"; the simulator cleanup (with `simctl list devices` limited too) offers nothing when either simulator list does not answer: without the devices, no runtime looks booted.

For developers:

- `tests/cases/stray_processes.sh` checks the program-left-running rules against a process table taken from a real Mac (the suite's fake `ps`; the offered pids are above 99999, so a pick stops nothing real) and stops real processes it starts itself in their own session, with every run seeing only those (`FAKE_PS_ROOTS`, which also shows them as running for a day; the binary has no hook for the one-hour minimum).
- `tests/fixture.sh` has no one-letter variable names.

## 3.1.0 — 2026-11-29

**AI chats and memory.** Chats of AI coding tools fill the disk faster than anything else macup sees, and the tools do not always prune them.

New:

- **`clean.ai_chats_gone`:** Claude Code chats of folders that are gone — deleted worktrees, temporary folders, deleted projects (each folder named, so a renamed project is noticed) — and session folders left without their chat.
- **`clean.ai_chats_old`:** Claude Code chats older than `ai_chat_days` (14 by default) of folders that still exist, archived in Claude.app or never opened in it.
- Both go only when you pick them, by their own number or key (never by a range), to the Trash, in any run, scheduled or not. A session modified in the last day, with a file open, or shown in Claude.app again stays whole and is checked again right before it moves. A `--pick` key names the sessions it listed: if they changed, it takes nothing. Never offered: anything in `memory/`, `MEMORY.md`, `~/.codex/memories`, `CLAUDE.md`, `AGENTS.md`, `GEMINI.md`; chats Claude.app still shows; chats of a folder macup cannot name; any Claude Code chat when Claude.app's session records cannot be read or are in a format macup does not know.
- **`check.sizes`** shows Claude Code's chats (archived in Claude.app, of folders that are gone, and what 7, 14, 30 days and `ai_chat_days` would free), Codex's chats and archive, and its generated images and logs, in place of the two chat history lines.
- **`check.ai_memory`** (report only): how long Claude Code keeps chats, sessions Claude.app still shows that are older than `ai_chat_days` (archive them there and macup offers them next time), memory of a project folder that is gone, memory that names paths or index entries that no longer exist, big memory indexes, Codex memory. `memory_days` (60) sets when a memory file counts as untouched; that alone never flags it.
- Codex chats are measured only: Codex keeps its own index of threads, and a file moved from under it could break that index.

Changed:

- A Claude Code edit backup in `~/.claude/file-history` is no longer removed through a symlinked `~/.claude` or `file-history` folder.

## 3.0.0 — 2026-11-28

**macup is now one universal binary, written in Swift, instead of a bash script.** Commands, options, the config file, reports, history, `--json` and exit statuses stay the same, and so does what each run prints, in all three languages, apart from the changes below. It needs macOS 13 Ventura or later, on Apple silicon or Intel.

Upgrading:

- **From 2.9: `macup self-update`.** 2.9 installs a small bootstrap and already says "macup updated: 2.9.x → 3.0.0". The bootstrap's first run downloads the 3.0 binary, checks its SHA-256 and that it runs, replaces itself with it and runs the command you typed. Until the release binary is uploaded (a release is tagged before its binary is attached), each run uses 2.9.2 from a temporary copy, says so and replaces nothing, so 2.9 keeps working, scheduled checks included; the next run tries again. `self-update`, `schedule` and `uninstall` wait for the binary instead: they say so and change nothing, as every command does when neither download works (offline, for example).
- **A schedule moves onto the binary.** 2.9's LaunchAgent ran `/bin/bash <path>`, which cannot start a binary. The bootstrap rewrites it and loads it again, and so does the first run of 3.0 in Terminal, which covers Homebrew. A scheduled check that runs before that still works: it runs from a temporary copy and its log says to run macup once in Terminal. If launchd refuses the reload, macup says the schedule applies after the next login.
- **macOS 12 and older keep 2.9.2.** The bootstrap installs the last 2.9 release there instead of a binary that cannot start, and the Homebrew formula requires macOS 13. 2.9.2 on such a Mac keeps saying that 3.0.0 is available; `self-update` there reports 3.0.0, and the next run puts 2.9.2 back and says why.
- **Homebrew:** `brew upgrade macup`. The formula installs the same release binary.
- **The installer** (`curl … | bash`) installs the release binary the same way. A copy you already have stays until the new one has run once. Run from a checkout, it installs the binary you built there.

Changed:

- **No more `python3`.** npm globals, agent skills, Claude Code plugins, simulators and simulator runtimes, apps that fall behind, finding app caches by folder layout, editor workspaces, expired provisioning profiles, the commands check, signing certificates and crash reports used to be skipped on a Mac without it. They now run everywhere.
- **`self-update` installs the release binary.** It is checked against the release's published SHA-256 and must report the version it was downloaded for. It is downloaded only when a newer version is out, and it takes the old file's place by a rename, so a macup that is running at that moment is not disturbed.
  - A folder macup cannot write is reported before the release is downloaded.
  - Through a symlink, the file it points at is replaced and the link stays.
  - A fork (`MACUP_REPO`) that publishes no release binary can no longer self-update: macup says the download failed.
- **`macup schedule` writes the binary itself** as the LaunchAgent's program, without `/bin/bash`.

Fixes:

- **Edit backups of Claude Code sessions that still exist are no longer offered for the Trash** when there are more than about 1,770 sessions; the check of which session a backup belongs to could answer wrong there. The Grok CLI check is fixed the same way.
- **Installed apps whose id has Cyrillic or CJK parts are no longer taken for deleted ones.** Their data could be listed as leftovers and offered for the Trash.
- **Numbers with leading zeros in the config are read as decimal.** `step_timeout_minutes = 09` stopped the config from loading (no level, no project folders, and `macup tasks` printed the help), and `010` meant 8 minutes. Days written as `007` now show as `7` in the cleaners' labels and the `--deep` tip.
- **Time Machine's backup age is right.** It occasionally came out a day short, so an 8-day-old backup passed the 7-day check.
- **`macup history`'s trend line is bold and starts with its label.** It used to begin with the last freed size in bytes.
- **A step-timeout warning from agent skills or a Claude Code plugin update counts** in the summary, `--json` and history, and that section's header prints once.
- **An empty memory size from `sysctl` reads as 0 GB** instead of ending the run.
- **A broken line in history.csv reads as 0** instead of stopping the run.
- **A task id that is not valid UTF-8** (in `--skip` and the like) is reported as unknown instead of being ignored.
- **`softwareupdate` output with non-UTF-8 text is read past that line,** and very long output can no longer turn into an error.
- **A system leftover no longer takes its vendor folder along when macup cannot read that folder.** An unreadable folder counted as empty, so after the leftover moved, the whole vendor folder, other products' data included, could go to the Trash. A container whose contents could not be listed no longer counts as moved.
- **A tool that leaves a process behind that ignores the stop signal no longer keeps a run waiting.** Once a tool's time is up, everything it started is killed 5 seconds later, and its output is taken at most 5 seconds after it ended; a scheduled check could wait forever and keep the lock.
- **A `HOME` of `//` or `/.` is refused like `/`.** Every cleaner would have looked at the system's Library.
- **`macup uninstall` removes what a killed self-update or install left next to macup** (`.macup-update.*`, `.macup-install.*`) and no longer keeps the PATH line because of it.

Small differences you might notice:

- When no temporary file can be made, the run stops with exit status 1 instead of going on without a report body.
- `macup lang` says "Couldn't write …" and exits 1 when it cannot write the config, instead of announcing the new language.
- A run killed by a signal it does not handle prints `Killed: 9` instead of bash's job line.
- Stray errors from `uptime`, `pmset` and `date`, and bash's "integer expression expected" lines, are no longer printed.
- Tool output that is not UTF-8 shows the replacement character (�) where bash printed the raw bytes. Counts and the report's command output are the same.

For developers:

- **The bash source is gone.** `src/*.sh`, the Python helpers (`src/py`, `tests/test_helpers.py`) and the differential harness (`tests/diff.sh`), which compared the two builds case by case during the port, are deleted. The unit tests that ran bash as their reference now assert the values bash gave. `build.sh` builds the binary, `swift test` runs the unit tests and `tests/run.sh` the suite.
- **The root `macup` is the 2.9 bootstrap,** committed with its `macup.sha256`; `./build.sh --check` fails when the two disagree. `tools/release.sh` builds and checks the release archive, and `tools/bump-formula.sh` points the Homebrew formula at it.

## 2.9.2 — 2026-11-25

New:

- **Leftovers of AI coding tools.** `clean.ai_tools` also takes, each only once it is provably unused:
  - old Grok CLI versions in `~/.grok/downloads` that `~/.grok/bin` no longer points at (each is about 180 MB);
  - Codex's backup of an old plugin set that an interrupted update left in `~/.codex/.tmp`, and state files ChatGPT.app began writing and never finished (to the Trash);
  - Codex plugin catalogs of an account unused for 30 days (standard; the catalog is fetched again after 3 hours);
  - edit backups (`~/.claude/file-history`) of Claude Code sessions whose transcript is gone, so rewind can no longer use them (to the Trash).
  Claude Code's leftovers wait while Claude Code or Claude.app runs, Codex's while Codex or ChatGPT.app runs. `~/.claude` stays closed to every other cleaner; chat history, transcripts, settings, `history.jsonl` and databases are never touched. Stale Codex git clones in `~/.codex/.tmp` go from 50 on, however small: each takes a few KB, so the old 1 MB floor let hundreds pile up. Folders the tools prune themselves are left to them: Claude Code's `session-env`, `shell-snapshots`, `debug` and the plugin versions it gave up (after 14 days, never while a session uses one), and obsolete editor extensions.
- **What goes to the Trash is counted apart.** A check says "Would move to the Trash" for it instead of adding it to "Could free": the space comes back only when the Trash is emptied. `--json` has it as `to_trash_kb`.
- **The report measures Claude's Cowork virtual machine** (`vm_bundles`, often 10 GB) Claude Code's chat history (`~/.claude/projects`), and counts `~/.codex/sqlite` into Codex's history. Neither is deleted.
- **`clean.editor_workspaces`:** what VS Code, Cursor and similar editors keep for a workspace whose folder in your home folder is gone, AI chats of that project included. Only when you pick it, to the Trash; a folder behind a symlink, on another disk, in iCloud Drive or a cloud provider's folder does not count, since those only look gone while unmounted or signed out. Shown at any size.

## 2.9.1 — 2026-11-21

Fixes:

- **`macup check` no longer opens a hidden password dialog.** 2.9.0 read Background Task Management with `sfltool dumpbtm` to report login items of deleted apps; macOS asks for an administrator password for that (SecurityAgent), so every check in a terminal waited 10 seconds behind a dialog and then gave up. That report is gone: macOS removes the records of a deleted app itself, and the launch agents an app leaves behind are still found from their files.
- **A range never picks leftovers of deleted apps or dev containers.** `1-30` took everything in between, data and saved passwords included, with only the yes before it. They now go only by their own number.
- **A kill or a closed terminal keeps the report.** Only Ctrl-C wrote what the commands had printed so far; SIGTERM and SIGHUP now do the same.
- **A source folder named `build` or `target` is looked into.** The check for recent edits skipped every folder with such a name, so a project edited only there counted as untouched and could lose its build folder. Only a real build folder (next to its build file) is skipped now.
- **A dev container's "changed" date is its newest file,** not the day the folder was made.

For developers:

- **`MACUP_PATH=keep`** leaves `PATH` as given. macup puts Homebrew's folders first, so a test or the screenshot generator could reach the real `brew` past its fakes; they now set it.

## 2.9.0 — 2026-11-20

Fixes:

- **A removal that macOS refuses is a failure.** It was reported as cleaned when `rm` could not delete the files.
- **Deno's cleanup keeps `location_data`.** `clean.deno` emptied the whole of `~/Library/Caches/deno`, and Deno keeps `localStorage` and the default `Deno.openKv()` databases there, in `location_data`. That folder now stays; the caches next to it are cleaned as before.
- **A mistyped task id is said.** `macup check --only chek.disk` ran no task and reported that nothing needs attention. An unknown id in `--only`, `--skip` or `--enable` now stops the run with exit status 2; one in the config's `skip` or `enable` is a warning.
- **`sudo macup` refuses to run.** Its reports, history and config became root's, and the next plain run could not write them. macup also does not start without `HOME`: its paths pointed at the system's `/Library`.
- **A command that hangs is stopped together with what it started.** Only the command itself was stopped; brew's downloads went on.
- **Caches are left alone while their tool runs:** Cargo's while `cargo` or `rustc` runs, Maven's while `mvn` runs, Poetry's and Deno's the same.
- **sudo forgets a password that a cask's installer asked for** during `brew upgrade`, as it already did after the App Store updates.
- **`macup self-update` exits with 1 when it cannot write the new file.** It exited with 0.
- **Picking after a check:** `08` is read as 8, and a range like `1-9999` no longer loops for minutes.
- **Growing swap is no longer "something is filling the disk".** "Since last run" compared free space only, and swap files take disk space until macOS removes them on restart. The swap that grew since the last run is now taken off the drop before it warns, and the line says how much of it is swap.
- **Stale `node_modules` are judged by the whole project.** Only the top three folder levels were looked at, so a project edited only in `src/app/components/…` counted as untouched and lost its `node_modules`. Every level is looked at now, except `.git` and build folders, and the search stops at the first recent file.
- **What is in use is said by the check.** The npx cache was listed and counted in "Could free" while MCP servers ran from it, and the cleanup then skipped it. A check now marks anything whose tool or app is running ("in use now") and leaves it out of the totals; the cleanup still asks again right before it cleans. Folders that only macOS's own watchers (UserEventAgent, Spotlight, fseventsd) hold open do not count as in use.
- **A uv tool whose Python was removed gets the right fix:** `uv tool install --reinstall <tool>`, not a `brew link` that changes nothing.
- **A faster check.** The big folders (DerivedData, the pnpm store, `~/Library/Caches`, simulators) are measured side by side, and `brew cleanup -n` runs alongside; `~/Library/Caches` is walked once, not twice. `--only` and `--skip` now skip the measuring of the cleaners they leave out.

macup's own files:

- **One file per run.** What the commands printed went to a `.log` next to each report; it is now at the end of the report, under "Command output". `macup last` stops before that part and says where it is. "(see log)" messages and a Ctrl-C point to the report, and a run stopped with Ctrl-C still writes it, with what the commands printed so far. In `--json`, `log` names the report, the same path as `report`.
- **Old reports go on every run, a check too.** This reverses the earlier rule that a check deletes nothing: reports are macup's own files, and a Mac that only ran `macup check` (the schedule does) kept every report for ever. Reports are kept for `keep_reports_days`, now 30 by default (a value in your config stays), and for at most `keep_reports` runs, 20 by default (it was a fixed 60). The `.log` files of earlier versions go with their reports, and those without a report after `keep_reports_days`.
- **`macup reports`** says how many reports there are, their size, the folder, the oldest and the newest. `macup reports clean` removes them all after asking (`--yes` does not ask), `macup reports --json` lists them for other programs. It used to open the folder in Finder; that is now `macup reports open`.
- **The history keeps its last 500 runs, the schedule's log its last 200 lines,** and temp files that a killed run left behind are removed after a day.
- **`macup check` no longer changes Homebrew.** It ran `brew update`, which also updates Homebrew itself and its taps. A check now calls `brew` with `HOMEBREW_NO_AUTO_UPDATE=1` and leaves `brew update` to `macup update`. When the package list is more than a day old, the check says from which date it is.
- **No connection to Apple's server is not "macOS: up to date".** When `softwareupdate -l` fails, a check says it could not check.

New:

- **Containers of dev builds whose app is gone** (`clean.dev_containers`, opt-in). List your bundle ids in `dev_container_prefixes`; `macup check` lists each container in `~/Library/Containers` that no installed app owns, with its size and last change; what is inside goes to the Trash only when you pick it and say yes (macOS keeps the empty folder). Apple's containers, open ones, extensions and helpers of a live app (`dev.app.share`, `dev.app-LaunchAtLoginHelper`) and anything outside the prefixes are never offered. A container the terminal cannot read is said, and the yes before deleting says that app data goes.
- **Leftovers of deleted apps.** An app dragged to the Trash often leaves its updater running, its folders and its data; `check.startup` only noticed an agent whose program was gone, so an updater kept in Application Support looked alive (Perplexity's Comet updater still ran every hour, with 330 MB beside it and an 800 MB profile). macup now finds an agent's owner by its signing team and bundle id, and `macup check` lists background programs, app data and system services of deleted apps in plain words. The ones you pick go to the Trash (`clean.orphan_agents`, `clean.orphan_data`); system services ask for your Mac password once. Login items that point to deleted apps are reported too.
- **Cleaners:** expired provisioning profiles, npm and Gradle daemon logs older than 30 days (safe); the npx cache (skipped while anything started with `npx` runs, MCP servers included), the Go module cache, Cargo's git downloads, old Cypress versions, older Node versions in fnm and Volta (standard).
- **Stale build folders** (`clean.stale_artifacts`, opt-in): `Pods`, `.build`, `.dart_tool`, `.next`, Rust and Maven `target`, Gradle `build` in projects untouched for `stale_project_days`. Only next to the file that builds them again, never when git tracks files in them, never when they were built recently.
- **Docker:** images no container uses and stopped containers can be picked after a check (or enabled: `clean.docker_images`, `clean.docker_containers`). Volumes are never deleted; a check says how many no container uses.
- **Homebrew packages nothing needs any more** (`brew autoremove`) can be picked after a check.
- **Measured, never deleted:** virtual machines (Colima, Lima, Podman, minikube, Parallels, VMware), core dumps in `/cores`.
- **Updates:** Windsurf and VSCodium extensions, Google Cloud SDK components (its own install), .NET global tools (.NET 9 or later), Composer global packages.
- **Checks:** signing certificates of your code-signing identities that expire within 30 days (a certificate renewed in Xcode no longer warns for the old one, and one without a private key is ignored), a GitHub CLI login that no longer works, apps in `/Applications` that crashed 3 or more times in a week (counted by the time in the report, `Retired/` included; macOS system processes are one count, not a list), Remote Login, Screen Sharing and Remote Management that are on, folders of yours in `PATH` that do not exist.
- **For other programs (a GUI):** `--json` now carries every line of the run (`items`) and every item that can be cleaned (`cleanable`, each with a stable `key`); `macup clean --pick key,…` cleans exactly those. `cleanable` also has the small items the terminal list hides (`"hidden": true`), so they can be picked too, and says which are in use right now (`"busy": true`). `macup tasks --json` and `macup history --json` print the lists. `--enable id,…` turns an opt-in task on for one run. See "For scripts and other programs" in the README.

## 2.8.1 — 2026-11-19

Fixes:

- **"pnpm globals: update failed" without global pnpm packages.** pnpm refuses `pnpm update -g` while its global bin folder (`~/Library/pnpm/bin`) is not on `PATH`, even when there is nothing to update. The step now runs only when `pnpm ls -g` lists packages.

## 2.8.0 — 2026-11-15

Fixes:

- **Creating the config file no longer runs `macup clean` and `macup all`.** The config template had those two commands in backticks, and bash ran them: the first `macup config`, `macup lang` or install on a Mac where `macup` was already on `PATH` (a Homebrew install, a reinstall) cleaned the safe level and updated everything without being asked, and pasted the output into the config. If your config has a long "# What macup …" block, delete that block.
- **Stale `node_modules` are really deleted.** `clean.stale_node_modules` said "cleaned" and deleted nothing: the last check before a delete allowed only `~/Library` and dot-folders. It now also allows a `node_modules` folder inside `project_dirs`, and a cleanup whose paths are all refused is reported as failed.
- **Pinned Node versions stay in more cases.** A pin without the patch (`.nvmrc` with `20.5`) keeps the newest installed `20.5.x`; pins in `package.json` (`volta`, `engines`) count too.
- **Poetry's virtualenvs are never offered as a cache.** "Other big folders in `~/Library/Caches`" listed `pypoetry`, where Poetry keeps them. A folder with a virtualenv inside is skipped; Poetry's real cache has its own safe cleaner.
- **`macup update --deep` works.** It printed `project_roots: command not found` instead of the build artifacts.
- **Xcode's caches are left alone while `xcodebuild` runs**, not only while Xcode is open.
- **sudo forgets the password after the App Store updates.** The updaters that run next (pipx, Oh My Zsh, gh extensions, …) could use it without asking for up to 5 minutes.
- **The Trash that cannot be read is said so.** Without Full Disk Access for the terminal it showed nothing.

New:

- **Exit status.** `3` when an update or cleanup step failed; it was always `0`. Failed steps show ✗.
- **`--quiet`** prints only the summary, **`--json`** prints it as one JSON object.
- **A command that hangs is stopped** after `step_timeout_minutes` (60; App Store installs get four times as long). The checks that ask other programs (`softwareupdate`, `brew doctor`, `claude mcp list`, `docker info`, …) have their own shorter limits.
- **One run at a time.** A second macup started meanwhile refuses to start. Report names carry seconds.
- **`self-update` and the installer install the tagged release and check its SHA-256** (`macup.sha256`, written by `build.sh`). They used to take whatever was on `main`, unchecked. Before a version is tagged they fall back to `main`, still checked.
- **Optional schedule:** `macup schedule weekly` or `daily` adds a LaunchAgent that runs `macup check` and shows a notification when something needs attention; `macup schedule off` removes it. Nothing is scheduled unless you ask.
- **Updates:** global pnpm packages, Bun, Deno (their own installs; Homebrew's are left to Homebrew), `cargo install` programs (needs `cargo-update`), mise tools, asdf plugins, VS Code and Cursor extensions. Ruby gems are opt-in: `enable = update.gem`.
- **Cleaners:** Bun, Deno and Poetry caches (safe); Cargo registry downloads and sources, JetBrains IDE caches (standard, skipped while the IDE is open).
- **Measured, never deleted:** iPhone and iPad backups, Docker Desktop's disk image.
- **`--deep`** also lists Rust and Maven `target`, Gradle `build`, `.next` and `.venv`.
- Tests for all of the above, and for reading `softwareupdate`, `system_profiler` and `memory_pressure` output. CI runs on macOS 15 and 26, Apple silicon and Intel.

## 2.7.2 — 2026-11-11

- **The summary names the apps that fell behind.** It showed only "Apps with a newer version: 14", and the list was in the section above. The names are now in the warning itself; the section still lists both versions.
- **Dead links say whose leftovers they are.** "Dead links in /usr/local/bin, leftovers of removed Python.framework, node_modules/quicktype: …", and that they are safe to remove with the printed command.
- **Time Machine can be turned off on its own:** `skip = check.time_machine`. The "no backup destination" warning says so. `--only check.security` still includes it.

## 2.7.1 — 2026-11-10

- **App Store updates ask for the Mac password once.** sudo forgets it after 5 minutes, and one install (Xcode, Final Cut Pro) takes longer, so macup asked again before the next app. It now keeps sudo's password fresh in the background until the App Store updates end, and stops when macup exits or is interrupted.

## 2.7.0 — 2026-11-10

- **Grok CLI and Antigravity CLI are updated** (`grok update`, `agy update`). `macup check` shows when a newer Grok is out; Antigravity has no read-only check, so a check lists it as updated by `macup update`. A Grok installed by brew or npm is left to that step.
- **Apps that update themselves are listed when they fall behind.** Apps in `/Applications` and `~/Applications` that Homebrew and the App Store did not install (Cursor, VS Code, Postman, OBS, …) are compared with the Homebrew catalog by their `.app` name, and the ones behind are listed with both versions: open or restart them to update. macup installs nothing for them. Task id: `update.apps`.
  - The catalog (formulae.brew.sh, about 20 MB) is kept in `~/Library/Caches/macup` and downloaded again only when it changed. `macup uninstall` removes it.
  - Beta casks are ignored; an app name that two casks share with different versions (Telegram) is skipped.
- **Old Antigravity CLI versions** (`~/.local/bin/agy.*.old`, about 190 MB each) are cleaned at the safe level.

## 2.6.1 — 2026-10-31

- **App Store updates say what is going on.** `macup update` lists the apps first (`Xcode (27.1 → 27.2)`), then:
  - asks for the Mac password on its own line, saying it is for the App Store updates, and only when sudo has none cached. mas used to ask a bare `Password:` stuck to the step line.
  - updates one app at a time, with a line that shows the step (downloading, installing) and the time, every second. The Xcode install prints nothing for many minutes, so it used to look hung.
  - reports each app on its own: updated, or not installed with the App Store to open.
- Without a password (no terminal, or sudo refused) mas does not run and macup says the updates need it.
- `macup check` lists App Store updates without their ids.

## 2.6.0 — 2026-10-30

- **Homebrew:** `brew install vitaliideveloper/macup/macup`. `macup self-update` and the "newer macup" notice say `brew upgrade macup` for a Homebrew install, and the installer leaves Homebrew's link alone.
- **`macup uninstall` removes everything macup made.** It lists it all and asks once (`--yes` skips the question):
  - the script and older copies in `~/.npm-global/bin`, `/usr/local/bin`, `/opt/homebrew/bin`
  - settings, history and reports
  - temporary files of interrupted runs
  - the `PATH` line the installer added to `~/.zshrc` and `~/.bash_profile`, unless other programs live in that folder; it says which
  - for a Homebrew install, it runs `brew uninstall macup` and removes the tap.
- `./macup uninstall` in a source checkout no longer deletes the built file.
- An interrupted run (Ctrl-C) no longer leaves the cleaners' temporary lists in `$TMPDIR`.

## 2.5.0 — 2026-10-30

- **Commands that cannot start come with the command that fixes them.** macup prints it and never runs it.
  - Dead links: a command that removes the dead links in that folder (`find … ! -exec test -e {} \; -print -delete`), with `sudo` for a folder owned by root such as `/usr/local/bin`.
  - A missing interpreter whose formula is installed but not linked: `brew link --overwrite node`, or `brew link --force --overwrite node@24` for the newest keg-only version.
  - No brew command when the interpreter is on PATH and only a venv's copy is gone; linking would not help.
- npm globals and agent skills: "skipped, node is not on PATH" carries the same `brew link` command.
- Casks that update themselves are listed by name (`flutter`), not as a count followed by a fixed "(Chrome, Slack, …)". Only `auto_updates` casks count now: a `version :latest` cask is always "outdated" and showed up on every run. The hint is `brew upgrade --cask --greedy-auto-updates`.
- Homebrew and App Store counts read "formulae: 1, casks: 0" and "updates: 1" instead of "1 formulae" and "1 updates".
- macOS updates show their name ("Command Line Tools for Xcode 27.2"), not their label ("…27.2-27.2").
- Older Python versions: virtualenvs made by pipenv, virtualenvwrapper and hatch also count as pins, so `clean.old_versions` keeps the Python they are built on.
- `macup update` shows the size of Xcode Archives and simulator devices too, not only `check` and `clean`.

## 2.4.0 — 2026-10-30

- **App and browser caches are found by their folder layout, not a list of names.** Any Chromium, Electron or Firefox-based app is covered (Chrome, Edge, Brave, Comet, Slack, Discord, Notion and others; App Store apps keep theirs in a container macOS does not let macup into): a cache folder next to Chromium's own files in Application Support, the same folders in `~/Library/Caches`, Firefox's `cache2`. Browsers stay aggressive, apps are safe. An app macup has no name for is skipped while any process has a file open in its folders. In Application Support only what is inside a cache folder can be deleted, so Chrome's profile caches are now cleaned while passwords, history and cookies are never touched.
- **New check: commands that cannot start.** Scripts in `~/.local/bin`, `~/.npm-global/bin`, `/opt/homebrew/bin` and `/usr/local/bin` whose interpreter is gone (an unlinked keg-only `node@24`, a pipx tool whose Python was removed) or whose link points at a deleted file, with the fix when there is one (`brew link --force --overwrite node@24`, `pipx reinstall-all`).
- npm globals and agent skills say "skipped, node is not on PATH" when npm/npx are there but node is not. npm globals used to show a false "up to date" and agent skills only "update failed".
- Downloaded app updates waiting to be installed (Sparkle, ShipIt) are never deleted. Arc's cache used to include its pending update, and the pick list offered VS Code's.
- Electron caches are also looked for in `Default/` and `Partitions/*`, and in `~/Library/Caches` (Codex keeps most of its cache there). Postman, Slack, Discord, Notion, Obsidian and Signal are named. An app also counts as open while a process uses its folder as `--user-data-dir` (Application Support/Codex belongs to ChatGPT).
- Unavailable simulators: also Xcode's parallel-test clones (`XCTestDevices`), with their real size in `check`; skipped while Xcode or xcodebuild runs.
- `--deep` lists the largest folders in Application Support.

## 2.3.2 — 2026-10-11

- `macup check`: the updates section is now titled "Update status (check only, nothing installed)", not "Available updates", because ✓ lines mean up to date. The line for agent skills, pipx and uv, which a check cannot version-check, says they are not checked in this mode and `macup update` updates them (no count that looked like pending updates).
- Cleaning: what was skipped because its app is open is now listed in the summary and the report ("Skipped because the app is open"), with the size, so a run that freed nothing is not a mystery. It is not a warning: editors are often open and "Needs attention" stays for real problems.
- Tests no longer depend on which apps happen to be running on the machine (a fake `pgrep`); they passed only with Xcode, Cursor, Chrome and others closed.

## 2.3.0 — 2026-10-10

- **Pick what to clean.** `macup check` lists everything that can be cleaned with its size and level, then asks: numbers (`1,3`, `2-5`), a level, or Enter for nothing.
- **Three levels.** `safe` (rebuilds itself, the default), `standard` (downloaded again), `aggressive` (browser caches). `macup clean --level standard`, or `clean_level` in the config.
- **New cleaners:** Gradle, Android Studio, Maven, Docker build cache, older patch versions in nvm/rbenv/pyenv/mise/asdf (pinned versions stay), old Playwright/Puppeteer browsers, caches of VS Code, Cursor, Windsurf, Antigravity, Claude and Codex, Codex leftovers, browser caches, pnpm metadata, node-gyp. Other big folders in `~/Library/Caches` can be picked one by one.
- **Simulators, on pick:** delete a runtime you no longer need (shows last use and how many simulators need it), erase a simulator's apps and data, delete simulators unused for `simulator_days` (30). Running ones are skipped.
- **Measured, never deleted:** Final Cut Pro, Premiere/After Effects, DaVinci Resolve, Lightroom Classic and Camera Raw caches, with the app's own menu item to clear them; Codex chat history; AI models; Android SDK and emulators.
- Apps that are open are skipped. Only listed cache folders are touched; settings, history, keys and symlink targets never are.
- `macup clean` and `macup all` without `--level` still clean only the `safe` level. New in it: editor and Claude/Codex app caches (skipped while open), Codex leftovers, pnpm metadata, node-gyp headers.
- Sizes in decimal units, as in Finder (1 GB = 1000³ bytes); swap files on disk are shown under Disk.
- Source split into `src/` (built into the single `macup` by `./build.sh`); translations in one JSON file; caches described in tables.
- Tests in `tests/run.sh`, run by CI.

## 2.2.0 — 2026-10-02

First public release.

- Updates for Claude Code, npm, agent skills, Homebrew, App Store, pipx, uv, rustup, Oh My Zsh and gh extensions
- Safe cleanup of Xcode, simulator and package-manager caches; opt-in removal of stale `node_modules` and the Trash
- Health and security checks, a Markdown report for every run, and trends across runs
- Nothing changes without an explicit command; `macup check` installs and deletes nothing
- Interface in English, Ukrainian and Russian
- Interactive installer, `self-update`, `uninstall`

Earlier versions were private.
