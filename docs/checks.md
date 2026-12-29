# What macup checks

[Get started](index.md) · [What it updates](updates.md) · [What it cleans](what-it-cleans.md) · [Safety](safety.md)

Start with [your first check](first-check.md). Read **Needs attention** in the summary, then use the tables below to see what triggered a warning. A warning alone leaves the exit status unchanged. Scripts can read `needs_attention` from `--json`.

Run `macup tasks` to see which checks are enabled. To turn one off, add its ID to `skip` in [settings](configuration.md) or use `--skip check.docker` for one run. Review [network access, server probes and report cleanup](safety.md#before-a-check) before running a plain check.

## The Mac

| Task | Looks at | Why it matters | Warns when |
|---|---|---|---|
| `check.system` | macOS version, model, uptime | Some updates take effect only after a restart | the Mac has run for 14 days or more without a restart |
| `check.disk` | Free space, disk health (SMART), local Time Machine snapshots, big swap files | A nearly full disk slows the Mac and stops updates and builds; a failing disk loses data | less than 20% is free (less than 10% is critically low), or SMART reports a value other than `Verified` or `Not Supported` ("back up now") |
| `check.memory` | Memory pressure, swap, Claude Code sessions open in the Claude app for a day or more | Little free memory and a big swap make the Mac slow | less than 15% of memory is free, or swap is over 6 GiB. The session count is informational |
| `check.cpu` | Load average, the top 3 processes by CPU and by memory, thermal throttling | Shows what keeps the Mac busy or hot | the load is above 1.5 × the number of cores, or the Mac is throttling right now |
| `check.battery` | Charge, cycle count, maximum capacity, condition | A worn battery runs out sooner and may need service | the condition is not Normal, or capacity is under 80%. A Mac without a battery skips this |

## Security

| Task | Looks at | Why it matters | Warns when |
|---|---|---|---|
| `check.security` | FileVault, Firewall, SIP, Gatekeeper, automatic updates; Remote Login, Screen Sharing, Remote Management | Without them the disk is not encrypted, apps from anywhere can run, and security fixes wait for you | one of FileVault, Firewall, SIP and Gatekeeper is off, or automatic update checks or automatic security responses are off. Remote Login, Screen Sharing and Remote Management are said, not judged: a build machine needs them |
| `check.time_machine` | The Time Machine disk and the last backup (part of `check.security`) | Without a recent backup a lost or broken Mac cannot be restored | no backup disk is set up (`skip = check.time_machine` hides it), or the last backup is more than 7 days old |

## Dev setup

| Task | Looks at | Why it matters | Warns when |
|---|---|---|---|
| `check.startup` | Launch agents and daemons that are not Apple's | A deleted app's background program keeps starting at every login | one belongs to an app or program that is gone, or its file is empty. It can be [picked after the check](what-it-cleans.md#leftovers-of-deleted-apps) |
| `check.mcp` | Claude Code MCP servers (`claude mcp list`) | A broken server fails quietly inside a Claude Code session | a server fails to connect or needs a login, or there is no answer in 2 minutes. Your MCP servers start briefly for the test |
| `check.brew_doctor` | `brew doctor` | Homebrew's own warnings about a setup that breaks installs | `brew doctor` reports warnings, fails or times out. Its output is in the report |
| `check.xcode` | Xcode or the Command Line Tools, simulator runtimes and their size | Builds fail without working developer tools | the developer tools are missing or broken (the fix: `xcode-select --install`) |
| `check.devtools` | Versions of Swift, CocoaPods, Flutter, Node, Ruby, Python, Codex, the Claude app | Versions at a glance | never |
| `check.commands` | Scripts and links in `~/.local/bin`, `~/.npm-global/bin`, `/opt/homebrew/bin`, `/usr/local/bin`; folders in `PATH` | A script whose interpreter is gone stays on `PATH` and fails only when you run it | a script's interpreter (`node`, `python`) is gone, or a link is broken. The fix is printed, never run. Folders in `PATH`, in your home folder, that do not exist are only said |
| `check.docker` | Docker disk use, what can be reclaimed, volumes no container uses (only while Docker runs) | Images, build cache and volumes can take a lot of disk | never. macup never deletes volumes |
| `check.gh` | The GitHub CLI's saved login (`gh auth status`) | A token GitHub no longer accepts fails later, in the middle of a push or a release | GitHub no longer accepts the saved login |
| `check.certs` | Code signing certificates | Xcode says nothing until the build fails on the day one expires | one expires within 30 days (of the same name, only the newest counts) |
| `check.crashes` | Crash reports of the last 7 days | An app that keeps crashing may need an update or a reinstall | never: apps that crashed 3 or more times are only listed |

## Updates and versions

| Task | Looks at | Why it matters | Warns when |
|---|---|---|---|
| `check.macos_updates` | Pending macOS updates (`softwareupdate -l`) | Security fixes come with them | updates are available. macup never installs them |
| `check.self_update` | The latest macup on GitHub, at most once a week | Fixes in macup reach you | never: a newer version is only said |

What a check shows about the tools macup updates: [What `macup check` shows](updates.md#what-macup-check-shows).

## Disk use and AI tools

| Task | Looks at | Why it matters | Warns when |
|---|---|---|---|
| `check.sizes` | Sizes of large items ([the list](#measured-never-deleted)) | Big folders you may want to review, with where to do it | Xcode Archives are over 5 GiB, core dumps in `/cores` are at least 100 MiB, or the Trash is over 2 GiB (while `clean.trash` is off) |
| `check.ai_memory` | What Claude Code and Codex keep ([the list](#ai-memory)) | Old chats and memory that points at things that are gone | never: report only |
| `check.creative` | Render and preview caches of Final Cut Pro (with its proxies and optimized media), Premiere/After Effects, DaVinci Resolve, Lightroom Classic and Camera Raw; the CapCut cache; HyperFrames caches | They can be large; each app clears its own, and macup names the menu item, or for HyperFrames `npx hyperframes clean --global --dry-run` | never: caches of 100 MiB or more are listed |
| `check.trends` | This run compared with the last one: free space, swap, battery | Shows whether something keeps filling the disk | free space fell by more than 20 GiB since the last run after accounting for swap growth. It suggests `macup check --deep` |

### Measured, never deleted

Xcode Archives, Flutter pub-cache, Codex chats, Codex generated images and logs, Claude's Cowork virtual machine, AI models, Android SDK and emulators, iPhone and iPad backups, Docker Desktop's disk image, Docker volumes, virtual machines (Colima, Lima, Podman, minikube, Parallels, VMware), core dumps.

The check also measures app caches and simulator devices. [Cleanup can remove unavailable simulators](what-it-cleans.md#cleanup-levels), and opt-in tasks can remove unused devices or erase their apps and data. The check reports the Trash size while `clean.trash` is off. [Enabling it lets aggressive cleanup empty the Trash](what-it-cleans.md#off-by-default).

### AI memory

`check.ai_memory` reports, and never changes: how long Claude Code keeps chats, sessions Claude.app still shows that are older than `ai_chat_days`, the memory of a project folder that is gone (renamed or moved?), memory that names paths or index entries that no longer exist, big memory indexes, Codex memory.

## Deep check

[Add a deep scan](storage.md#add-a-scan-to-a-check) to see home and Application Support sizes, old downloads, large files and build folders. For a single folder without update queries or MCP probes, use [`macup storage scan`](storage.md).
