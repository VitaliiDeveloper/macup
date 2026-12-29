# Your first check

[Get started](index.md) · [Cleanup rules](what-it-cleans.md) · [Safety](safety.md)

Which files can you rebuild, and which might hold something you need? This walkthrough shows how to tell the difference. You can finish the check without choosing anything.

## Run the check

After [installing macup](install.md), open Terminal as your usual user. Copy the full line.

```bash
macup check --skip check.mcp,clean.reports
```

This checks [system health](checks.md) and [available updates](updates.md#what-macup-check-shows) and looks for cleanup candidates. It installs nothing. The two skips apply only to this run.

- `check.mcp` keeps the check from starting servers configured in Claude Code.
- `clean.reports` preserves previous reports, history and scheduled logs. Without it, macup can delete or trim them **before you see a prompt**, even with `--only`.

The check can contact Apple, GitHub, package registries and app update feeds, refresh local caches and write a new [report and history entry](configuration.md#files-macup-makes).

## Read the list

**At `Clean now?`, leave the line empty and press Return to skip every item.** If the question never appears, go straight to the summary. macup needs an interactive terminal and something to offer.

These excerpts show four sample choices with simulated sizes. The lines wrap to fit a phone. Your list and numbers will differ.

![Four cleanup choices. Xcode build files and the SwiftPM cache are marked safe. Emptying Trash and moving Sample Labs data require an explicit choice. The prompt offers Enter to skip.](images/guide-inspect.svg)

- **1 and 2** are files that Xcode can rebuild or SwiftPM, the Swift package manager, can download again. A cache is a local copy that saves time. Removing it can slow the next build.
- **3 can permanently delete items from your Trash**, including files added since the check. Leave it alone if you might need anything in it.
- **4** is data from a deleted app. It can include settings, history and saved passwords. Keep it if you’re unsure.

## Read the summary

After an empty Return, **Could free: ~17.1 GB** is the estimated size of the two caches at the default `safe` level. All four items stayed in place.

- **Free disk space** shows what is available now. Space shared by multiple files can make the actual gain smaller than an estimate.
- **Needs attention** lists warnings. For example, if the last backup is old, make a fresh backup before clearing anything.
- **Report** gives the local path. Use `macup last` for the latest summary or `macup reports open` to read the full output in Finder. Reports can include personal paths and tool output.

**You can stop here.** If the summary suggests `macup all`, that starts a new run with your configured cleanup level. It can install updates and permanently delete files without a selection prompt. Your first check’s `--skip` options apply only to that check.

## Choose what to clean

Back up anything you need, save your work and quit the apps involved. Run the same check again. **Read the new list before typing.** A cache selection can delete files permanently as soon as you press Return.

| At `Clean now?` | What macup selects |
| --- | --- |
| Empty line, then Return | Nothing |
| A number or comma-separated numbers | Just those entries in this run |
| A range such as `2-5` | Eligible entries in that range. Enter individual numbers to select [protected items](what-it-cleans.md#only-after-macup-check-never-with-enable) |
| `safe`, `standard` or `aggressive` | All enabled automatic tasks up to [that level](what-it-cleans.md#cleanup-levels) |

In this example, the developer can rebuild the project and has already saved the passwords they need. They enter `1,2,4` to clear both caches and move the old app’s data to the Trash. They leave out `3` so they can still recover what’s in the Trash.

![Example only. The developer enters 1,2,4 at Clean now? and answers y to Continue? after a warning about signing out or rebuilding caches.](images/guide-choose.svg)

Choosing the app data triggers **`Continue? [y/N]`**. Press Return to cancel the whole selection. Typing `y` and pressing Return confirms it. Some system items also require your Mac password. [Review the safeguards](safety.md).

## Check what changed

Xcode opened between the scan and cleanup. macup checked again and skipped its build files.

![Cleanup summary. SwiftPM freed 1.9 GB, 761 MB of Sample Labs data moved to the Trash, and 15.2 GB of Xcode DerivedData stayed in place.](images/guide-result.svg)

| Result | What happened |
| --- | --- |
| **Freed** · 1.9 GB | macup deleted the SwiftPM cache directly. It counts toward space freed now. You can’t restore it from the Trash. |
| **Moved to the Trash** · 761 MB | These files still use disk space. Find the original paths in `macup last`. Open Trash in Finder and drag the files back without overwriting newer copies. |
| **Skipped** · 15.2 GB | Xcode was open. Save your work and quit Xcode before checking again if you still want to clear those files. |

The sizes use decimal MB and GB. If a step fails or you press **Control–C**, earlier changes can remain. Check the report and the Trash before retrying. Never empty the Trash until you’ve reviewed everything in it.
