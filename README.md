# macup

**See what you can clean on your Mac.** macup is a Terminal tool for software developers. It checks system health, looks for updates and lists caches, build files and data left by deleted apps.

You need a **Mac with Apple silicon (M1 or newer)** running **macOS 13 Ventura or later**. [Install macup](#install-macup), then run the first check in Terminal as yourself.

**A plain `macup check` can start Claude’s configured servers. Before a prompt, it can also permanently delete old reports and trim history or `schedule.log`.** The command below skips server probes and report cleanup for this run. Copy the whole line, including `clean.reports` at the end.

```bash
macup check --skip check.mcp,clean.reports
```

**At `Clean now?`, press Return (Enter) on an empty line to skip every listed item.** If there’s no prompt, read the summary.

The check can contact Apple, GitHub, package registries and app update feeds. It installs no updates, writes a [new local report and history entry](docs/configuration.md#files-macup-makes), and can refresh local update caches.

## Install macup

Press **Command–Space**, type **Terminal** and press **Return**. Choose one way to install.

**If you use Homebrew**, run `brew install vitaliideveloper/macup/macup`. Then [run the first check](#macup).

**Without Homebrew**, [review the installer](install.sh). The command below downloads and runs it. It installs macup, writes settings and can change your shell’s startup file.

```bash
curl -fsSL https://raw.githubusercontent.com/VitaliiDeveloper/macup/main/install.sh | bash
```

1. Choose a language and the folders where you keep projects.
2. If the installer offers a first check, type **n** and press Return so you can use the command above.
3. Open a new Terminal window with **Command–N** and [run the first check](#macup).

[Installation details, updates and removal](docs/install.md) · [Change the language or project folders](docs/configuration.md)

## Read your first check

These excerpts use sample files and simulated sizes. The test run was limited to four tasks. Lines wrap here to fit a phone. Your numbers will differ.

![Four cleanup choices. Xcode build files and the SwiftPM cache are marked safe. Emptying Trash and moving Sample Labs data require an explicit choice. The prompt offers Enter to skip.](docs/images/guide-inspect.svg)

- **1 and 2** are files that Xcode can rebuild or SwiftPM, the Swift package manager, can download again. A cache is a local copy that saves time. Removing it can slow the next build.
- **3 would permanently empty the Trash**, including files added since the check. Leave it alone if you might need anything in it.
- **4** is data from a deleted app. It can include settings, history and saved passwords. Keep it if you’re unsure.

Pressing Return on the empty line gives **Could free: ~17.1 GB** in this example. That’s an estimate for the two caches at the default `safe` level. All four listed items stayed in place.

**You can stop here.** If the summary suggests `macup all`, that starts a new run with your configured cleanup level. It can install updates and permanently delete files without a selection prompt. Your first check’s `--skip` options apply only to that check.

## Choose what to clean

**Only try this after reviewing your own list.** Run the check again. Read the names before you type any numbers. A single cache selection can delete files permanently as soon as you press Return. A level such as `safe` selects a whole set of tasks. [Check what each task removes](docs/what-it-cleans.md).

In this example, the developer can rebuild the project and has already saved the passwords they need. They enter `1,2,4` to clear both caches and move the old app’s data to the Trash. They leave out `3` so they can still recover what’s in the Trash.

![Example only. The developer enters 1,2,4 at Clean now? and answers y to Continue? after a warning about signing out or rebuilding caches.](docs/images/guide-choose.svg)

Choosing the app data triggers **`Continue? [y/N]`**. Press Return to cancel the whole selection. Typing `y` and pressing Return confirms it. Some system items also require your Mac password. [Review the safeguards](docs/safety.md).

## Read the result

Xcode opened between the scan and cleanup. macup checked again and skipped its build files.

![Cleanup summary. SwiftPM freed 1.9 GB, 761 MB of Sample Labs data moved to the Trash, and 15.2 GB of Xcode DerivedData stayed in place.](docs/images/guide-result.svg)

| Result | What happened |
| --- | --- |
| **Freed** · 1.9 GB | macup deleted the SwiftPM cache directly. It counts toward space freed now. You can’t restore it from the Trash. |
| **Moved to the Trash** · 761 MB | These files still use disk space. Find the original paths in `macup last`. Open Trash in Finder and drag the files back without overwriting newer copies. |
| **Skipped** · 15.2 GB | Xcode was open. Save your work and quit Xcode before checking again if you still want to clear those files. |

The sizes use decimal MB and GB. Free space can change by a different amount, especially when files share disk blocks. If a step fails or you press **Control–C**, earlier changes can remain. Check the report and the Trash before retrying. Never empty the Trash until you’ve reviewed everything in it.

## Find a task

For later runs, `--skip check.mcp` skips server probes on `check`, `update`, `clean` and `all`. `--skip clean.reports` skips [automatic report cleanup](docs/configuration.md#automatic-report-cleanup) on those commands and on `apps`. Combine both task IDs with a comma as above.

| I want to… | Where to start |
| --- | --- |
| Check disk health, battery or security | [Read the checks](docs/checks.md) in `macup check` |
| See large folders and the total size of old downloads | Add `--deep` to the first check for a [disk scan](docs/storage.md#add-a-scan-to-a-check) |
| Inspect one folder without running a check | [Scan Downloads, compare sizes or find duplicates](docs/storage.md) |
| Inspect installed apps and related data | [See which apps can move to the Trash](docs/storage.md#inspect-installed-apps). Few qualify. If macup skips an app link, all related data stays in place. |
| See which apps have updates | `macup apps` checks apps outside Homebrew and the App Store |
| Update tools | `macup update` **installs updates** for [supported tools](docs/updates.md). macOS updates are reported only. |
| Review old chats or project files | [See which items need their own number](docs/what-it-cleans.md#only-after-macup-check-never-with-enable) |
| Look back at a run | `macup last` shows the latest report. `macup history` shows trends. |
| Browse the menu | `macup` opens it in Terminal. Choose English, Ukrainian or Russian. |

**`macup clean` and `macup all` can delete files without a selection prompt.** Both use your configured cleanup level (default `safe`). `macup all` also installs updates. [Review cleanup levels and opt-in tasks](docs/what-it-cleans.md#cleanup-levels) first.

[Commands and scheduling](docs/usage.md) · [Configuration](docs/configuration.md) · [Scripting and JSON](docs/scripting.md) · [Live events](docs/events.md) · [Development](docs/development.md) · [Release notes](CHANGELOG.md)

## License

[FSL-1.1-MIT](LICENSE) (Functional Source License): use, change and share macup for anything except a commercial product that competes with it. Each version becomes MIT two years after its release. Versions up to 3.2.0 were released under MIT.

## Author

**Vitalii Lavreniuk** · [GitHub](https://github.com/VitaliiDeveloper) · [LinkedIn](https://www.linkedin.com/in/vitalii-lavreniuk)

[![CI](https://github.com/VitaliiDeveloper/macup/actions/workflows/ci.yml/badge.svg)](https://github.com/VitaliiDeveloper/macup/actions/workflows/ci.yml)
