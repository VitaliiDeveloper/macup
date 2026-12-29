# Get started with macup

Use macup in Terminal to find large files, check your Mac’s health and see which developer tools have updates. A check lets you choose what to clean.

![Sample check with 15.2 GB of Xcode build files and 1.9 GB of SwiftPM packages. Both stayed on disk.](images/preview.svg)

In this [sample check](first-check.md), **Could free** estimates a saving of 17.1 GB. The developer skipped cleanup and kept both caches.

## Install and verify

The CLI is free for individuals and teams of up to 3 people maintaining their own Macs. [Check the license before installing](install.md#license), especially if you provide services to clients.

**Apple silicon (M1 or newer) · macOS 13 Ventura or later**

Open Terminal with Command–Space. Run as yourself, without `sudo`.

**With Homebrew**

```bash
brew install vitaliideveloper/macup/macup
```

**Without Homebrew**, [use the installer](install.md#installer-recommended). Type `n` to skip its first check.

Open a new Terminal window and run `macup version`. [Command not found?](install.md#verify-the-installation)

## Pick your first command

### Find large files

```bash
macup storage scan "$HOME/Downloads"
```

**Immediate contents** lists the largest entries first. [Scan a folder](storage.md) to look inside. This stays local and changes no files.

### Check health and updates

```bash
macup check --skip check.mcp,clean.reports
```

**At `Clean now?`, press Return on an empty line to skip.** Read [Needs attention](checks.md) in the summary.

The full command skips Claude server probes and automatic report deletion. It can query update services, refresh caches and save a report and history entry. [See the walkthrough](first-check.md).

## What Return does

| Prompt | Empty Return | How to skip |
| --- | --- | --- |
| Installer’s first check `[Y/n]` | Starts a plain check | Type `n` and press Return. Typing `no` starts the check |
| Menu `Choose [1]` | Starts a plain check | Type `q` and press Return |
| `Clean now?` | Skips all listed items | Press Return with no numbers |
| `Continue? [y/N]` | Cancels the entire selection | Press Return without typing `y` |

**A number at `Clean now?` can delete files immediately.** Only some selections get the second prompt.

## Before you clean or update

Save your work, check your backup and quit affected apps. Even the [`safe` level](what-it-cleans.md#cleanup-levels) can permanently delete files.

| Command | What changes |
| --- | --- |
| **`macup update`** | Installs supported updates |
| **`macup clean`** | Can delete files without asking |
| **`macup all`** | Runs both using your saved settings and the flags you pass to this run |

Files moved to Trash still use space. [Review the results](first-check.md#check-what-changed) before emptying it or retrying.

## Where to find things

- [Commands and menu](usage.md) · [Settings](configuration.md) · [Reports and history](usage.md#reports-and-history)
- [Storage](storage.md) · [Checks](checks.md) · [Updates](updates.md) · [Cleanup](what-it-cleans.md) · [Safety](safety.md)
- [Schedules](usage.md#schedule-optional) · [JSON](scripting.md) · [Live events](events.md) · [Development](development.md)
- [Upgrade or uninstall](install.md#update-or-remove) · [Release notes](https://github.com/VitaliiDeveloper/macup/blob/main/CHANGELOG.md)
