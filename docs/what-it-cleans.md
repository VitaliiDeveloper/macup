# What macup cleans

[Get started](index.md) · [What it updates](updates.md) · [Checks](checks.md) · [Safety](safety.md) · [Usage](usage.md) · [Configuration](configuration.md)

Run `macup tasks` for every task id and whether it is on. Turn one off with `skip = clean.docker` in the config or `--skip clean.docker` for one run.

What is cleaned is deleted, unless its row says the Trash. Disk-space thresholds vary by task. Many cache cleaners require at least 5 MiB per folder or app cache group.

## Cleanup levels

`clean` and `all` can act **without a selection prompt**. They stop at `safe` unless you set `--level` or `clean_level`. Each level includes the previous ones.

- **safe** clears rebuildable data and old files such as logs. Deletion can be permanent.
- **standard** adds larger downloads such as Gradle caches. Allow time and network access for the next build.
- **aggressive** adds data such as browser caches. Apps may sign you out.

For a single item, [check the numbered list](first-check.md#choose-what-to-clean) instead of choosing a whole level. Some tasks are [off by default](#off-by-default). Others [require an individual choice](#only-after-macup-check-never-with-enable).

### 🟢 safe: rebuilds itself (the default)

| Task | What goes | Why it can go | What stays |
|---|---|---|---|
| `clean.derived_data` | Xcode DerivedData | Xcode builds it again on the next build | everything, while Xcode or `xcodebuild` runs |
| `clean.xcode_previews` | SwiftUI previews cache | Xcode makes the previews again | everything, while Xcode or `xcodebuild` runs |
| `clean.device_support` | Xcode's DeviceSupport folders (iOS, watchOS and others) older than `device_support_days` (90) | Xcode copies a device's files again when you connect it | newer folders |
| `clean.device_logs` | iOS device logs older than 90 days | Logs that old are not read any more | newer logs |
| `clean.sim_unavailable` | Simulators whose runtime is gone, Xcode's test clones too | They cannot start without their runtime | simulators that can run; everything, while Xcode or `xcodebuild` runs |
| `clean.sim_caches` | CoreSimulator caches | The Simulator makes them again | |
| `clean.spm` | SwiftPM cache | SwiftPM downloads the packages again | |
| `clean.cocoapods` | CocoaPods cache | `pod install` downloads the pods again | |
| `clean.carthage` | Carthage cache | Carthage downloads again | |
| `clean.brew` | Old Homebrew versions and downloads (`brew cleanup -s --prune=7`) | Homebrew's own cleanup | the versions installed now |
| `clean.npm` | npm cache garbage (`npm cache verify`), node-gyp headers; at `standard` also the npx cache | npm drops what it no longer needs; node-gyp and npx download again | the npx cache, while anything started with `npx` runs (MCP servers) |
| `clean.yarn` | Yarn cache | Yarn downloads again | |
| `clean.pnpm` | pnpm store: packages no project uses (`pnpm store prune`); pnpm's metadata cache | No project uses them | packages a project uses |
| `clean.pip` | pip cache (`pip3 cache purge`) | pip downloads again | |
| `clean.poetry` | Poetry cache and downloads | Poetry downloads again | its virtualenvs; everything, while `poetry` runs |
| `clean.uv` | uv cache: unused entries (`uv cache prune`) | uv's own cleanup | entries in use |
| `clean.go` | Go build cache (`go clean -cache`) | go builds it again | |
| `clean.bun` | Bun install cache | Bun downloads again | |
| `clean.deno` | Deno cache | Deno downloads again | its `localStorage` and KV data; everything, while `deno` runs |
| `clean.logs` | Logs and crash reports older than 30 days, npm and Gradle daemon logs too | Nobody reads them a month later | newer logs; macup's own reports |
| `clean.quicklook` | Quick Look thumbnail cache (`qlmanage -r cache`) | macOS makes the thumbnails again | |
| `clean.profiles` | Expired provisioning profiles | Past their date they sign nothing; Xcode downloads the ones it manages again | profiles still valid |
| `clean.ai_tools` | Leftovers of AI coding tools: Codex temporary files, unfinished downloads, unfinished state writes and plugin backups; old Grok and Antigravity CLI versions; unfinished Claude Code settings writes (`~/.claude.json.tmp.*`); edit backups of deleted Claude Code sessions. At `standard` also Codex plugin catalogs of accounts unused for 30 days | Unfinished writes were never finished, a replaced CLI version is not used, an edit backup is useless without its session, and a catalog is fetched again | chat history. Backups and unfinished writes go to the Trash. Everything, while the tool runs (Codex or ChatGPT.app, Claude Code or Claude.app, Grok) |
| `clean.editors` | Caches of Electron apps: VS Code, Cursor, Claude, Slack, Discord and others, found by folder layout | The app makes them again | settings, backups and databases; everything, while the app runs |

### 🟡 standard: downloaded again

| Task | What goes | Why it can go | What stays |
|---|---|---|---|
| `clean.go_mod` | Go module cache (`go clean -modcache`) | go downloads the modules again | |
| `clean.gradle` | Gradle caches, Gradle wrappers older than 30 days | The next build downloads them again | `gradle.properties`; the caches, while a Gradle daemon runs |
| `clean.android` | Android and Android Studio caches | The next build downloads them again | the SDK, emulators and keys; the Android Studio caches, while Android Studio runs |
| `clean.maven` | Maven repository `~/.m2/repository` | The next build downloads it again | `settings.xml`; everything, while Maven runs. When it holds your own `mvn install` builds, it goes only when you pick it: those exist nowhere else |
| `clean.cargo` | Cargo registry and git downloads | cargo downloads them again | everything, while `cargo` or `rustc` runs |
| `clean.jetbrains` | JetBrains IDE caches | The IDE indexes again | a cache the IDE has open |
| `clean.docker` | Docker build cache and dangling images | The next build makes them again | volumes, images in use; nothing is cleaned unless Docker runs |
| `clean.old_versions` | Older versions in nvm, fnm, Volta, rbenv, pyenv, mise and asdf | Version managers can reinstall them if needed | the newest version in each major or major.minor series, [pinned versions](safety.md#pinned-versions), versions in use |
| `clean.playwright` | Playwright browsers no installed Playwright uses; older Puppeteer and Cypress builds | Every install of Playwright is listed in `~/Library/Caches/ms-playwright/.links`, with the builds it uses; the tool downloads the build a project asks for | the builds a live install uses; every Playwright build, while an install cannot be read (a disk that is not connected, a folder macOS asks before opening); the newest Puppeteer and Cypress build |

### 🔴 aggressive: apps may sign you out

| Task | What goes | Why it can go | What stays |
|---|---|---|---|
| `clean.browsers` | Browser caches: Chrome, Arc, Edge, Brave, Firefox, Opera, Vivaldi and other Chromium or Firefox-based browsers | The browser downloads pages again; some sites may sign you out | profiles, passwords and history are never touched; Safari's cache; everything, while the browser runs |

## Automatic report cleanup

| Task | What goes | Why it can go | What stays |
|---|---|---|---|
| `clean.reports` | Old reports, legacy logs and stale temp files. Trims history and `schedule.log` | [Automatic cleanup](configuration.md#automatic-report-cleanup) runs even with `check`, `apps` and `--only` | Up to `keep_reports` (20) reports within `keep_reports_days` (30). `--skip clean.reports` keeps older files too. New reports and history entries still accumulate |

## Off by default

These tasks are off by default. Pick them after `macup check`, or turn them on with `--enable` / `enable`. Automatic cleanup runs enabled tasks only when the cleanup level includes them. For example, enabling `clean.trash` at `aggressive` can permanently empty the Trash. An explicit [`--pick`](scripting.md#cleanable-items) can do this even at the default `safe` level.

| Task | What goes | Level | Why it can go | What stays |
|---|---|---|---|---|
| `clean.sim_runtimes` | Simulator runtimes you no longer need | standard | Xcode downloads them again (Settings → Components) | a runtime a running simulator uses |
| `clean.sim_erase` | The apps and data of a simulator (100 MiB or more) | aggressive | The simulator stays and starts empty | the list only includes simulators that were shut down when checked |
| `clean.sim_unused` | Simulators unused for `simulator_days` (30) | standard | Add them again in Xcode → Devices and Simulators | the list only includes simulators that were shut down when checked |
| `clean.app_caches` | Other folders of 100 MiB or more in `~/Library/Caches` | aggressive | Apps rebuild their caches and may sign you out | `com.apple.*`, `CloudKit`, `FamilyCircle`, `familycircled`, `GameKit`, `GeoServices`, `PassKit`, Adobe Camera Raw caches, `.ShipIt` folders and detected Python virtual environments |
| `clean.stale_node_modules` | `node_modules` in projects untouched for `stale_project_days` (90) | standard | `npm install` brings them back | [the rules](safety.md#build-folders-in-projects) |
| `clean.stale_artifacts` | Build folders in such projects: `Pods`, `.build`, `.dart_tool`, `.next`, Rust and Maven `target`, Gradle `build` | standard | The next build makes them again | [the rules](safety.md#build-folders-in-projects) |
| `clean.docker_images` | Docker images no container uses | standard | docker pulls or builds them again | images a container uses |
| `clean.docker_containers` | Stopped Docker containers | aggressive | They are stopped; files saved inside them are lost | volumes |
| `clean.brew_autoremove` | Homebrew packages installed only as dependencies that nothing needs any more (`brew autoremove`) | standard | Nothing installed uses them | packages you installed yourself |
| `clean.trash` | **Can permanently delete items in the Trash**, including files added after the check | aggressive | Only if you have checked all of it and need nothing back | Protected or inaccessible items can remain. If macup cannot list the Trash, it skips this task |

## Only after `macup check`, never with `enable`

Choose each item by its number in Terminal or by its key with [`--pick`](scripting.md#cleanable-items). Leftovers, containers and worktrees also accept a range of one (`2-2`) in Terminal. Picked files go to the Trash, and picked programs are stopped.

| Task | What goes | Why it can go | How it goes |
|---|---|---|---|
| `clean.orphan_agents` | [Background programs of deleted apps](#leftovers-of-deleted-apps) and their folders | The app is gone, its program was deleted, or the file does nothing | stopped (`launchctl bootout`), then to the Trash. System ones ask for your Mac password once |
| `clean.orphan_data` | [Data of deleted apps](#leftovers-of-deleted-apps): settings, history, saved passwords | No app of that maker is installed | to the Trash |
| `clean.app_containers` | What is inside a [container of an app that is no longer installed](#app-containers-cleanapp_containers) | No installed app has its id | to the Trash; macOS keeps the empty folder |
| `clean.dev_containers` | Containers of your own dev builds whose app is gone ([`dev_container_prefixes`](configuration.md)) | No app has its id | to the Trash |
| `clean.editor_workspaces` | [What VS Code, Cursor and similar editors keep](#editor-workspaces) for a workspace whose folder is gone, AI chats included | The project folder is gone | to the Trash |
| `clean.ai_chats_gone` | [Claude Code chats](#claude-code-chats) of folders that are gone (deleted worktrees, temporary folders, deleted projects), and session folders left without their chat | The folder the chat belongs to is gone | to the Trash; memory stays |
| `clean.ai_chats_old` | [Claude Code chats](#claude-code-chats) older than `ai_chat_days` (14) that are archived in Claude.app or were never opened in it | Claude.app no longer shows them | to the Trash; memory stays |
| `clean.ai_worktrees` | [Claude Code worktrees](#claude-code-worktrees-cleanai_worktrees) that are merged, clean and idle for 7 days | Their work is already in another branch | to the Trash; the branch stays |
| `clean.stray_processes` | [Programs left running](#programs-left-running-cleanstray_processes) after what started them quit | Neither macOS nor an app looks after them | stopped along with their detected child processes |

### Leftovers of deleted apps

An app dragged to the Trash often leaves its updater running, its folders and its data. `macup check` lists them in plain words (what it is, why it can go):

- background programs and their folders;
- the app's data (settings, history, saved passwords);
- system services. These ask for your Mac password once.

### App containers (`clean.app_containers`)

Containers in `~/Library/Containers` of apps that are no longer installed, dev builds included. What is inside goes to the Trash; macOS keeps the empty folder. Picked only by their own number or a range of one (`2-2`). How macup decides that an app is gone: [Configuration → App containers](configuration.md#app-containers).

### Editor workspaces

What VS Code, Cursor and similar editors keep for a workspace whose folder in your home folder is gone, AI chats included.

### Claude Code chats

`clean.ai_chats_gone` and `clean.ai_chats_old` are picked only by their own number. What stays:

- a session in use (its `claude` still running, from `~/.claude/sessions`), changed in the last day, or shown in Claude.app again by the time it would go;
- memory (`memory/`, `MEMORY.md`, `~/.codex/memories`), `CLAUDE.md`, `AGENTS.md`, `GEMINI.md`, and chats Claude.app still shows in its sidebar: never offered;
- everything, when Claude.app's session records cannot be read, are in a format macup does not know or seem kept elsewhere, or when the running Claude Code sessions cannot be read.

A folder behind a symlink, on another disk, under `~/Library` (iCloud Drive), or in a `~/Desktop` or `~/Documents` kept in iCloud Drive never counts as gone: those only look gone while a disk is unmounted or iCloud is signed out or turned off.

### Claude Code worktrees (`clean.ai_worktrees`)

A worktree Claude Code made in `<repo>/.claude/worktrees` in your project folders, picked by its own number (or a range of one), when all of these hold:

- nothing in it is uncommitted (untracked files count);
- its HEAD is already in another branch (merged, or nothing committed; a squash merge is not seen);
- git has not touched it for 7 days;
- it is not locked or halfway through a merge, rebase, cherry-pick, revert or bisect;
- no session Claude.app still shows works in it, and no program has its folder open.

It goes to the Trash, files git ignores with it; the branch stays. Git keeps its record until `git worktree prune` (macup prints that command after the move; until then git will not switch to the branch elsewhere or delete it), so one put back where it was works again.

### Programs left running (`clean.stray_processes`)

A script, a test run or an MCP server whose terminal or tool quit keeps running with no one to stop it. `macup check` lists it (what, since when, from which folder, how much memory). Picked only by its own number, never with a range.

It is listed when its parent is gone, launchd adopted it, it has run for an hour or more, and nothing manages it. Never listed:

- an app or an app's helper; a launchd job (of this session, of the login, or a system daemon that runs as you); macOS's own; another user's;
- tmux, screen, zellij, dtach, abduco, ssh, ssh-agent, gpg-agent;
- a dev tool's own server that detaches on purpose: Gradle and Kotlin daemons, adb, watchman, sccache, pm2, `git fsmonitor--daemon`, nginx, epmd, postgres, MySQL with `mysqld_safe`, MariaDB, Redis, MongoDB, and the VMs of colima, lima and podman (gvproxy, vfkit, qemu);
- something that started one of these, an app or another user's process;
- something in a terminal that is still open, or the program macup itself runs in.

When you pick it, macup asks it and its detected descendants to quit, then tries to stop those still running after 5 seconds. The list shows up to five descendant names. macup rechecks process IDs and start times before signaling. A descendant created after the final scan can keep running. When launchd's jobs cannot be read (`launchctl list`, `launchctl print gui/<uid>` and `launchctl print system`), or a row of the process table cannot, nothing in doubt is listed.

## Reported, never changed

See [AI memory](checks.md#ai-memory) and [other measured data](checks.md#measured-never-deleted) in the checks reference.
