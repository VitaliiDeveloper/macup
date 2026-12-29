# macup

**Find what’s filling your Mac’s disk, check system health and update developer tools from Terminal.**

See how much space Xcode builds, package caches and old app data take up. Choose what to clean or skip everything.

[Web guide](https://macup.pages.dev/) · [Install](#install-macup) · [Choose a task](#choose-a-task) · [Commands](docs/usage.md) · [Safety](docs/safety.md) · [Release notes](CHANGELOG.md)

![Sample macup check showing 15.2 GB of Xcode build files and 1.9 GB of SwiftPM packages. Skipping cleanup leaves both in place.](docs/images/preview.svg)

In this [example check](docs/first-check.md), **Could free** is an estimate. Pressing Return on an empty line at `Clean now?` kept all 17.1 GB in place.

## Install macup

You need **Apple silicon (M1 or newer) and macOS 13 Ventura or later**. Press Command–Space, type **Terminal** and press Return. Run macup as yourself, without `sudo`.

**With Homebrew**

```bash
brew install vitaliideveloper/macup/macup
macup version
```

<details>
<summary><strong>Install without Homebrew</strong></summary>

[Review the installer](install.sh) and [what it changes](docs/install.md#installer-recommended). The command below downloads and runs it. It can edit your shell’s startup file.

```bash
curl -fsSL https://raw.githubusercontent.com/VitaliiDeveloper/macup/main/install.sh | bash
```

Choose a language and the folders where you keep projects. At the installer’s first-check prompt, type **`n`** and press Return. Pressing Return alone or typing `no` starts a plain check. Open a new Terminal window and [verify the installation](docs/install.md#verify-the-installation).

</details>

Type `macup` for the [interactive menu](docs/usage.md#use-the-menu) or `macup help` for commands.

## Find what takes up space

```bash
macup storage scan "$HOME/Downloads"
```

**Immediate contents** lists the largest entries first. This [local scan](docs/storage.md) changes no files and writes no report or history.

## Check your Mac

Copy the full line to skip Claude server probes and [automatic report deletion](docs/configuration.md#automatic-report-cleanup) before the first prompt.

```bash
macup check --skip check.mcp,clean.reports
```

**At `Clean now?`, press Return on an empty line to skip.** Read **Needs attention** in the summary. Run `macup last` to see it again.

The check installs nothing. It can contact update services, refresh caches and save a local report and history entry. [Walk through the prompts and results](docs/first-check.md).

## Before you make changes

**Back up first.** A number at `Clean now?` can delete files immediately, even at the [`safe` level](docs/what-it-cleans.md#cleanup-levels).

| Command | What changes |
| --- | --- |
| **`macup update`** | Installs [supported updates](docs/updates.md) |
| **`macup clean`** | Can permanently delete files without asking |
| **`macup all`** | Does both, without the flags from your last run |

Control–C leaves earlier changes in place. [Check the result](docs/first-check.md#check-what-changed) and review the Trash before emptying it.

## Choose a task

| Command | Purpose |
| --- | --- |
| `macup` | [Menu](docs/usage.md#use-the-menu). Type `q` to quit. Empty Return starts a plain check |
| `macup docs` | Open the [web guide](https://macup.pages.dev/) or the built-in copy when offline. On releases through 3.8.0, use the link |
| `macup storage duplicates "$HOME/Downloads"` | [Find duplicate files](docs/storage.md#find-exact-duplicates) |
| `macup storage apps` | List [installed apps and related data](docs/storage.md#inspect-installed-apps) |
| `macup storage ai` | Measure [AI storage](docs/storage.md#inspect-ai-storage) |
| `macup tasks` | Review enabled [checks](docs/checks.md) and [cleanup tasks](docs/what-it-cleans.md) |
| `macup config` · `macup lang` | [Change project folders or language](docs/configuration.md) |
| `macup history` · `macup reports open` | See trends or open [reports](docs/usage.md#reports-and-history) in Finder |

[All guides](docs/index.md) · [Scheduling](docs/usage.md#schedule-optional) · [JSON](docs/scripting.md) · [Live events](docs/events.md) · [Development](docs/development.md) · [Build the documentation site](docs/development.md#documentation-site)

## License

[FSL-1.1-MIT](LICENSE) (Functional Source License) allows use, modification and sharing for its permitted purposes. It restricts competing uses and grants MIT terms for each version two years after release. Versions through 3.2.0 were released under MIT.

## Author

**Vitalii Lavreniuk** · [GitHub](https://github.com/VitaliiDeveloper) · [LinkedIn](https://www.linkedin.com/in/vitalii-lavreniuk)

[![CI](https://github.com/VitaliiDeveloper/macup/actions/workflows/ci.yml/badge.svg)](https://github.com/VitaliiDeveloper/macup/actions/workflows/ci.yml)
