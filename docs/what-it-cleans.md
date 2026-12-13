# What macup updates and cleans

[← README](../README.md) · [Safety](safety.md) · [Usage](usage.md) · [Configuration](configuration.md)

Run `macup tasks` for every task id and whether it is on.

## Updates

| Group | Tools |
|---|---|
| System and apps | Homebrew, App Store apps (with [`mas`](https://github.com/mas-cli/mas)) |
| AI tools | Claude Code and its plugins, agent skills in `~/.agents`, Grok CLI, Antigravity CLI |
| JavaScript | global npm, pnpm packages, Bun, Deno |
| Python | pipx, uv tools |
| Rust | rustup, `cargo install` programs (with [`cargo-update`](https://github.com/nabijaczleweli/cargo-update)) |
| Version managers | mise tools, asdf plugins |
| Editors | VS Code, Cursor, Windsurf and VSCodium extensions |
| Other | Oh My Zsh, GitHub CLI extensions, Google Cloud SDK components, .NET global tools, Composer global packages, Ruby gems (opt-in) |

Tools you don't have are skipped.

- **Apps that update themselves** (installed from a download: Cursor, VS Code, Postman, …) are compared with the Homebrew catalog and listed when they fall behind. macup installs nothing for them.
- **macOS updates** are reported, never installed.

## Cleanup levels

`clean` and `all` stop at `safe` unless you set `--level` or `clean_level`.

### 🟢 safe: rebuilds itself (the default)

- **Xcode:** DerivedData, SwiftUI previews, old DeviceSupport, old device logs, simulator caches, unavailable simulators (also Xcode's test clones), expired provisioning profiles.
- **Package managers:** SwiftPM, CocoaPods, Carthage, Homebrew, npm, pnpm, Yarn, Bun, Deno (its `localStorage` and KV data stay), pip, Poetry (its virtualenvs stay), uv and Go build caches.
- **Electron apps:** caches of VS Code, Cursor, Claude, Slack, Discord and others, found by folder layout.
- **AI coding tools:** Codex temporary files, unfinished downloads and plugin backups; old Grok and Antigravity CLI versions; unfinished Claude Code settings writes (`~/.claude.json.tmp.*`); edit backups of deleted Claude Code sessions. Backups and unfinished writes go to the Trash.
- **Logs:** logs and crash reports older than 30 days, npm and Gradle daemon logs too; the Quick Look cache.

### 🟡 standard: downloaded again

- Gradle, Android Studio, JetBrains IDEs, Maven, Cargo registry and git downloads, the Go module cache, the npx cache.
- Docker build cache and dangling images.
- Playwright browsers that no installed Playwright uses: every install is listed in `~/Library/Caches/ms-playwright/.links`, and while one of them cannot be read (a project on a disk that is not connected, a folder macOS asks before opening) none is offered. Older Puppeteer and Cypress builds: the newest of each stays.
- Older patch versions in nvm, fnm, Volta, rbenv, pyenv, mise and asdf ([pinned versions stay](safety.md#pinned-versions)).
- Codex plugin catalogs of accounts unused for 30 days.

### 🔴 aggressive: apps may sign you out

- Browser caches: Chrome, Arc, Edge, Brave, Firefox, Opera, Vivaldi and other Chromium or Firefox-based browsers. Profiles, passwords and history are never touched.

## Only when you pick them

These never run with a plain `clean`. Pick them after `macup check`, or turn them on with `--enable` / `enable`:

- simulator runtimes, erasing a simulator, simulators unused for `simulator_days` (30);
- other big folders in `~/Library/Caches` (never macOS's own: `com.apple.*`, `CloudKit`, `FamilyCircle`, `familycircled`, `GameKit`, `GeoServices`, `PassKit`);
- stale `node_modules` and other stale build folders: `Pods`, `.build`, `.dart_tool`, `.next`, Rust and Maven `target`, Gradle `build` ([rules](safety.md#build-folders-in-projects));
- Docker images no container uses, stopped Docker containers;
- Homebrew packages nothing needs any more;
- the Trash.

## Only after `macup check`, never with `enable`

Everything here goes to the Trash, so you can put it back.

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

| Task | What is offered |
|---|---|
| `clean.ai_chats_gone` | Chats of folders that are gone (deleted worktrees, temporary folders, deleted projects) and session folders left without their chat |
| `clean.ai_chats_old` | Chats older than `ai_chat_days` (14) that are archived in Claude.app or were never opened in it |

Picked only by their own number. What stays:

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

When you pick it, it is asked to quit and stopped after 5 seconds if it does not, with every process it started (named in the list, five names at most). The pid and start time it was listed with must still match, and each started process is stopped only while it has the start time the process table gives right before. When launchd's jobs cannot be read (`launchctl list`, `launchctl print gui/<uid>` and `launchctl print system`), or a row of the process table cannot, nothing in doubt is listed.

## Reported, never changed

**AI memory** (`check.ai_memory`): how long Claude Code keeps chats, sessions Claude.app still shows that are older than `ai_chat_days`, the memory of a project folder that is gone (renamed or moved?), memory that names paths or index entries that no longer exist, big memory indexes, Codex memory.

**Measured, never deleted:** Xcode Archives, simulator devices, Flutter pub-cache, Codex chats, Codex generated images and logs, Claude's Cowork virtual machine, AI models, Android SDK and emulators, iPhone and iPad backups, Docker Desktop's disk image, Docker volumes, virtual machines (Colima, Lima, Podman, minikube, Parallels, VMware); render caches of Final Cut Pro (with its proxies and optimized media), Premiere/After Effects, DaVinci Resolve, Lightroom Classic and Camera Raw (with the app's own menu item to clear them); the CapCut cache; HyperFrames caches (`npx hyperframes clean --global --dry-run` lists what HyperFrames itself would remove).

## Health and security checks

- **Hardware:** disk space and SMART, memory (and Claude Code sessions left open in the Claude app for a day or more), CPU, battery.
- **Security:** FileVault, Firewall, SIP, Gatekeeper, Time Machine, Remote Login, Screen Sharing and Remote Management.
- **Dev setup:** launch agents, Claude Code MCP servers, `brew doctor`, commands that cannot start, a GitHub CLI login that stopped working, signing certificates about to expire, apps that keep crashing, core dumps, folders in `PATH` that do not exist.

`--deep` also lists the largest folders, old and big files in Downloads, and project build artifacts.
