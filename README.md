# macup

[![CI](https://github.com/VitaliiDeveloper/macup/actions/workflows/ci.yml/badge.svg)](https://github.com/VitaliiDeveloper/macup/actions/workflows/ci.yml)

**One command to update, clean and check a developer's Mac.**

Xcode DerivedData, simulators nobody uses, npm, Gradle and Cargo caches, old Node versions, the updater of an app you deleted last year, Claude Code chats of worktrees that are long gone. macup finds them, shows how big each one is, and deletes only what rebuilds itself or what you pick.

> On the author's Mac, October to December 2026: **105 GB freed** in 10 cleanups, up to **22 GB** in one.

![macup check: a numbered list of what can be cleaned, leftovers of deleted apps explained in plain words, startup items, then the pick](docs/images/check.svg)

## Installation

```bash
curl -fsSL https://raw.githubusercontent.com/VitaliiDeveloper/macup/main/install.sh | bash
```

or `brew install vitaliideveloper/macup/macup`. Then:

```bash
macup check
```

Review the list and press Enter to skip cleanup. macOS 13 or later, Apple silicon or Intel, one binary with no dependencies. [More ways to install](docs/install.md).

## What it does

**🔄 Updates everything in one command.** Homebrew, the App Store, npm, pnpm, Bun, pipx, uv, rustup, cargo, mise, asdf, Claude Code and its plugins, VS Code and Cursor extensions, and [more](docs/updates.md). Tools you don't have are skipped. macOS updates are reported, never installed.

**🧹 Cleans in three levels.**

| Level | What goes | Example |
|---|---|---|
| 🟢 `safe` (default) | Rebuilds itself | DerivedData, simulator caches, npm/pip/Homebrew caches, Electron app caches, old logs |
| 🟡 `standard` | Gets downloaded again | Gradle, Maven, Cargo registry, Docker build cache, old Node/Ruby/Python patch versions |
| 🔴 `aggressive` | Apps may sign you out | Browser caches (profiles, passwords and history stay) |

**👻 Finds what deleted apps left behind.** Updaters still running, settings, data, containers, system services. Each one is explained in plain words, and the ones you pick go to the Trash.

**🤖 Tidies AI coding tools.** Claude Code chats of folders that are gone, merged worktrees idle for a week, an MCP server still running after its terminal quit, memory that points at files that no longer exist. Memory, `CLAUDE.md` and `AGENTS.md` are never touched.

**🩺 Checks health and security.** Disk SMART, memory and swap, battery, FileVault, Firewall, SIP, Gatekeeper, Time Machine, `brew doctor`, broken commands, expiring signing certificates, apps that keep crashing.

**📈 Remembers.** Every run saves a Markdown report; `macup history` shows free space, swap and battery across runs. `macup schedule weekly` runs a check on its own and notifies you only when something needs a look.

Everything it [updates](docs/updates.md), [cleans](docs/what-it-cleans.md) and [checks](docs/checks.md), task by task

## Safe by design

- `macup check` waits for your selection before cleaning. It contacts update services, tests configured Claude MCP servers, and maintains its own reports and caches. Use `--skip check.mcp` to skip the server checks.
- **Only listed cache folders.** Automatic cleanup skips browser profiles, chat history and symlinked cache paths.
- **Leftovers of deleted apps, old AI chats and worktrees go to the Trash**, and only when you pick them, so you can put them back.
- **Open apps are skipped,** and versions pinned in `.nvmrc`, `.tool-versions` or `package.json` stay.
- App Store updates, some Homebrew installers and the system leftovers you pick may need your password.

[All the guarantees](docs/safety.md)

## Commands

| Command | What it does |
|---|---|
| `macup check` | Look at everything, then pick what to clean |
| `macup all` | Update, clean up to your level, check |
| `macup clean --level standard` | Clean more |
| `macup check --deep` | Find what fills the disk |
| `macup apps` | Which apps that update themselves are behind |
| `macup history` | Trends across runs |
| `macup` | Interactive menu |

[All commands and options](docs/usage.md)

## Documentation

- [Installation](docs/install.md): installer, Homebrew, from source, update, remove, moving from 2.9
- [Usage](docs/usage.md): commands, options, exit status, schedule
- [What it updates](docs/updates.md): every tool, the command macup runs, when it is skipped
- [What it cleans](docs/what-it-cleans.md): every level and opt-in item: what goes, why, what stays
- [Checks](docs/checks.md): what each check looks at, why, when it warns
- [Safety](docs/safety.md): what macup never does
- [Configuration](docs/configuration.md): the config file, app containers, files macup makes
- [For scripts and other programs](docs/scripting.md): `--json`, `--pick`, [live events](docs/events.md)
- [Development](docs/development.md): architecture, tests, releases
- [Release notes](CHANGELOG.md)

The interface is in English, Ukrainian and Russian.

## License

[FSL-1.1-MIT](LICENSE) (Functional Source License): use, change and share macup for anything except a commercial product that competes with it. Each version becomes MIT two years after its release. Versions up to 3.2.0 were released under MIT.

## Author

**Vitalii Lavreniuk** · [GitHub](https://github.com/VitaliiDeveloper) · [LinkedIn](https://www.linkedin.com/in/vitalii-lavreniuk)
