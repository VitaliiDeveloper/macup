# Inspect storage

[Get started](index.md) · [Usage](usage.md) · [Safety](safety.md) · [JSON fields](scripting.md#storage-results) · [Recovery](#recover-a-move)

Start with one local folder. Run this as yourself in Terminal.

```bash
macup storage scan "$HOME/Downloads"
```

Read the first group to see which files or folders take up space. To look inside a folder, scan its path next. For example, if you have a folder called Samples, run `macup storage scan "$HOME/Downloads/Samples"`. **You can stop here.** Neither command changes the files.

Standalone `storage` commands skip updates, MCP server probes, cleanup, reports and run history. They make no network requests of their own. They accept `--json`, `--lang en|uk|ru` and `--no-color`. They reject `--events`, `--yes`, `--pick` and task filters. Pass option values as separate arguments. Text escapes special characters in paths and shows local modification times with a UTC offset. For exact path values use JSON. [Comparisons](#compare-two-scans), [review](#review-a-file) and [moves](#move-only-what-you-reviewed) have separate local effects. Treat paths, output and tokens as private.

To get syntax errors in your language, put `--lang` before `storage`. For example, `macup --lang uk storage scan "$HOME/Downloads"` uses Ukrainian. If a mistake comes before `--lang`, macup can report it in the default language.

## Read the sizes

**Logical size** measures file length. **Allocated space** counts blocks reported by the file system, including folder allocation. A small file may occupy a whole block. A sparse file can have a large length with few blocks. APFS copies can share blocks. Neither number predicts how much space you could get back.

Standalone scans and duplicate searches show bytes (B) below 1,024 bytes. Larger sizes and changes use rounded binary units. For example, 1 KiB is 1,024 bytes and 1 MiB is 1,024 KiB. Use `--json` for exact byte counts.

| Group in scan order | What counts |
| --- | --- |
| `children` | Direct entries, including hidden ones. A folder includes its measured contents |
| `large_files` | Files anywhere below the folder over 1 GiB in length (strictly more than 1,073,741,824 bytes) |
| `old_downloads` | Direct entries in your Downloads when scanning your home or Downloads itself. At least 91 complete 24-hour days since modification. A folder uses its own date and can contain newer files |
| `installers` | Files ending in `.dmg` or `.pkg` anywhere below the folder |
| `archives` | Files ending in `.zip`, `.7z`, `.rar`, `.tar`, `.gz`, `.tgz`, `.bz2`, `.tbz`, `.tbz2`, `.xz`, `.txz`, `.zst` or `.tzst` |

Only the last extension matters, ignoring case. A name or date cannot tell you whether you still need an installer. Each group shows up to 100 entries by allocated bytes, largest first. Ties use the path's UTF-8 bytes. Totals include matches beyond that limit.

**Do not add the groups.** An old disk image can also be a large file and an installer. The matched totals count the last four groups together once, including overlap with old folders. Hard links (several names for one file) count once per group and once in that combined total. The first matching name gets the bytes.

## Skip a folder

If Private exists, leave it out of both the list and the sizes of its parents.

```bash
macup storage scan "$HOME/Downloads" --exclude-dir "$HOME/Downloads/Private"
```

- Repeat `--exclude-dir` for more existing, accessible directories. Duplicates are OK. Excluding the scan root or its parent gives an empty successful scan. A sibling named Private2 stays in scope.
- Use quoted absolute paths with the actual spelling on disk, including case and Unicode. Avoid links, extra slashes, `.` and `..`. Use `/private/tmp` instead of the `/tmp` symlink. An alias can fail even if Finder opens it. An invalid exclusion stops the command before scanning.
- The same option works with `duplicates`, `ai`, personal `review` and a [deep check](#add-a-scan-to-a-check). **Repeat your exclusions on each request.** They do not hide paths from other checks, app inventory or cleanup. Use [task filters](usage.md#options) separately. Maintenance runs accept exclusions only with a deep check. Omit `--yes` and `--pick`.

The scanner stays on the selected local volume. It skips symbolic links, other mounted volumes, special files, cloud placeholders flagged as dataless and names ending in lowercase `.icloud`. Locally downloaded cloud files can still appear. Changes to synced files may reach other devices.

Finder shows some folders as a single item, such as an app. macup identifies these **packages** by file type or Finder flag, which can vary by Mac. `storage scan`, `--changes` and `storage duplicates` skip entire packages. Growth inside them stays out of comparisons. To include their sizes, use a [deep check](#add-a-scan-to-a-check).

Text and [JSON](scripting.md#storage-results) flag skipped packages and cloud items without naming them. Skips inside the selected folder are normal. Requesting a package, a cloud placeholder or a folder inside either gives an incomplete scan (exit 3).

**Folder not found or not accessible?** Check the exact spelling, capitalization and permissions. Use a local folder with no symbolic links in its path. If macup cannot open the folder, it exits with code 3 and omits totals in text.

**Check for partial results.** macOS may ask for folder access. Denied access inside the folder or a changed tree can leave some sizes unknown (exit 3). Measured entries can still appear. An incomplete list cannot establish that a folder is empty. Close writers and retry if appropriate. Press Control–C to interrupt (130). Standalone scans have no overall time limit. A pending read can delay cancellation. There is no snapshot.

## Inspect AI storage

```bash
macup storage ai
macup storage ai --json
```

The inventory uses local file system metadata and works with the AI tools closed or absent. It reads no file contents, launches no external tools, and creates no reports, history, baselines or review tokens. For text, use `--lang en|uk|ru` or `MACUP_LANG` to override the system language.

| Tool | Default locations and data |
| --- | --- |
| Codex | `~/.codex` for sessions, archives, visualizations, generated images, SQLite databases (including WAL and SHM files), caches and other data. Also includes the runtime cache in `~/.cache/codex-runtimes` and the Codex service profile used by ChatGPT.app in `~/Library/Application Support/Codex`. |
| Claude Code | `~/.claude` for project and subagent transcripts, edit backups, session records and folders, debug logs, plugins and their caches, shell snapshots, project memory and other data. |
| Claude Desktop | `~/Library/Application Support/Claude` for the Cowork VM in `vm_bundles`, Desktop records in `claude-code-sessions`, app caches and other data. VM sizes include local packages inside the VM directory. The inventory never opens or mounts the VM disk. |

These are default layouts. Custom homes and paths outside these locations are outside the scan. Codex session files are recognized by rollout names. Visualization folders are recognized by their date path and ID. Claude Code project folders keep their encoded name on disk. Claude Desktop ranks local records by file size. Each list shows up to ten entries by allocated bytes with the path as a tie-breaker. The lists are views of the measured data, so use category totals when adding sizes.

The tool label follows the storage layout. The report identifies the hosting app where its role is known. Activity is unknown. Review notes point out data that can matter to an app, a project or a session. The amounts describe disk use. APFS clones and links can share allocation. A hard-linked file counts once across the inventory under the first measured name.

The scan stays on the home volume and skips links, items owned by other users, cloud placeholders, special files and packages outside the VM directory. Use `--exclude-dir` to omit additional folders. Missing roots and explicit exclusions allow exit 0. An inaccessible or unsafe root, denied access during traversal or a changing directory can leave a partial report (exit 3). The inventory is a live measurement. Press Control–C to stop (exit 130). A pending file system call can delay interruption.

## Compare two scans

```bash
macup storage scan "$HOME/Downloads" --changes
```

Repeat after a change with the same folder and exclusions. The first complete scan saves a starting point. Here are excerpts from two scans of a test folder before and after adding a second seven-byte file.

```text
Immediate contents  7 B logical, 4.0 KiB allocated
  No previous measurement.
```

```text
Immediate contents  14 B logical, 8.0 KiB allocated
  Change in allocated space: +4.0 KiB
```

Moving that copy out gave `-4.0 KiB` on the next scan. That only means the folder shrank. The file may still occupy space elsewhere. A further scan gave `0 B`, meaning no net change in the group.

`--changes` saves [local totals](configuration.md#files-macup-makes) in `~/Library/Application Support/macup` and skips that entire folder, including history and review state, when scanning. An ordinary scan includes that folder when in scope. Each comparison uses uncapped allocated bytes, group name, measurement method, scan and group paths, directory identities and the set of exclusion paths. A replaced folder, changed scope or evicted sample can give a new starting point.

**A partial scan shows no change figures and keeps the last complete measurement.** Retry once the folder is readable and quiet. If your home folder keeps changing, scan a smaller folder such as Downloads or exclude the busy folder. Repeat with the same scope and exclusions to build a separate comparison.

Missing or excluded Downloads cannot supply its own baseline. A failed write or lock timeout can leave partial output, state folders or a temporary file. Check permissions before retrying. The private file stores hashes and counts, without a path list. Someone with access could test guesses. Concurrent updates follow lock order. The wait for the comparison lock is limited to two seconds.

## Find exact duplicates

```bash
macup storage duplicates "$HOME/Downloads"
```

macup skips files whose main contents are zero bytes long, even if they take up space on disk. They can still appear in `storage scan`. For local files of the same nonzero length, macup compares their bytes. Larger sets use a hash first.

Each group has at least two distinct files. Groups are uncapped, ordered by file length descending, then first path. Members sort by path bytes. Large collections take time and memory.

During comparison macup asks macOS to avoid downloading cloud-only content. Only the main file contents are compared. A resource fork is a second stream of data on a Mac. A candidate with a nonempty or unreadable fork is skipped and makes the result incomplete, even if both forks might match. Other metadata, tags and permissions can differ. Verified groups can still appear on exit 3.

**Choose for yourself which copies to keep.** Totals include every member. A project may need a file at a specific path. Recheck both copies and back up what matters. Review and moving check the selected file only. They do not check that another copy still exists or matches.

## Add a scan to a check

**An ordinary deep check can permanently delete old reports and stale temporary files and trim `history.csv` and `schedule.log` before any prompt.** Copy the whole command, including `clean.reports` at the end. It skips MCP server probes and automatic report cleanup for this run.

```bash
macup check --deep --skip check.mcp,clean.reports
```

The check still queries update services, can refresh local caches, writes a new report that can contain file names, and appends a history entry. See [network access and local writes](safety.md#before-a-check).

**If `Clean now?` appears, leave the line empty and press Return to skip the listed items.** Storage results never create cleanup keys. Other tasks can still offer items independently.

`macup deep` and `macup --deep` also start a deep check. `-n` and `--dry-run` are aliases for `check`. Combining `--deep` with `update`, `clean` or `all` **still runs the requested updates or cleanup** and does not allow exclusions.

**Deep checks count local packages as single items.** For example, an app under `~/Applications` contributes to that folder’s size. macup reads file sizes inside packages, including nested packages, without listing their contents or finding large files or build folders inside. Exclusions and cloud skips still apply inside packages. Measuring large packages can take time.

| Group | Deep results |
| --- | --- |
| `home` | Largest 12 direct entries, including hidden names that begin with one dot |
| `application_support` | Largest 10 non-hidden direct entries in `~/Library/Application Support` |
| `old_downloads` | Same age rule as above. Text shows count and size, JSON includes all matches |
| `large_files` | First 10 matches over 1 GiB anywhere in Downloads, in traversal order. Larger files can appear later and be omitted |
| `project_artifacts` | Largest 8 outer build folders under [project_dirs](configuration.md), including configured roots outside home |

Size-ranked groups and displayed sizes use allocation. The deep text rounds up to whole KiB first and displays decimal KB, MB or GB. The “1 GB” heading uses the 1 GiB file length test. Totals precede display limits. Build folders include `node_modules`, `Pods`, `.build`, `.dart_tool`, `DerivedData`, `.next`, `.venv`, Rust or Maven `target` and Gradle `build`. macup checks the root itself and up to six levels below it. Nested artifacts contribute to their outer folder. Missing default project roots are normal.

A partial deep scan adds one failed step and exits 3. Check `incomplete` on the [JSON report and each group](scripting.md#storage-results). With the default project folders, a blocked folder under `~/Library/Caches` affects only `home`. A problem in Downloads also affects both Downloads groups. A separate project folder can affect just `project_artifacts`. A blocked parent or a timeout can leave several groups incomplete.

macup checks the group folders again after scanning. If one appeared, disappeared or changed spelling, retry once the folder names are stable. Changes that reverse before the final check can go undetected.

## Review a file

After checking an installer and keeping a backup, request a token for that file. Substitute your actual file name. **Review prints a private token on screen.** Stop screen sharing or recording before either review command.

```bash
macup storage review "$HOME/Downloads" --file "$HOME/Downloads/Example.dmg"
```

Review moves nothing. Repeat `--file` for distinct files inside that folder. Repeat any `--exclude-dir` options too. A scan is optional. Review can accept a file outside the displayed results. **Check every path yourself.** In text output, double quotes mark the ends of each path. A space before the closing quote belongs to the name. If one review fails, the request returns no usable batch.

Only local regular files you own with a single link qualify. Personal review refuses directories, package contents, links, dataless items, `.icloud` components in any case, and aliases of the stored path. Use the exact path without a trailing slash. Your `~/.Trash` folder must already exist on the same volume. You must own it and have permission to reach items by name and move files into it. If the group or other users have write permission, review reports `trash_unavailable` on stderr. Check the folder permissions without using `sudo`.

Both review commands can create a [private key](configuration.md#files-macup-makes), even if a later item fails. Each token authorizes one specific selection and has **no time limit**. Keep the key and tokens private. Do not paste tokens into logs, tickets or shell history. Discard unwanted tokens. No selection list is saved by macup.

Each token can use up to half of the Mac’s command-line limit in bytes (`getconf ARG_MAX`). Each file token includes all its exclusions. Repeated paths count once if their UTF-8 bytes match after removing extra slashes and `.` components. Different spellings stay separate. If any token is too large, review exits with code 3 and `token_too_large`. It returns no tokens. Splitting the file list cannot shrink an individual token. Keep all required exclusions. If they do not fit, leave the file in place.

## Inspect installed apps

```bash
macup storage apps
```

This reads app metadata, related Library locations, service definitions and the running process list. It lists apps directly in `/Applications` and `~/Applications` or up to two folders below them (levels 1 through 3). To measure a related data folder, use `macup storage scan`. `macup apps` separately checks for updates over the network. `macup uninstall` removes macup itself.

**Few apps qualify for a move to the Trash.** The inventory accepts relative framework links such as `Helpers` and `XPCServices` when they resolve inside the same app. Even a common link such as `Versions/Current` still disqualifies that app from a move.

macup lists `.app` symbolic links as skipped folders at all three levels it checks, including subfolders such as `/Applications/Utilities`. It skips broken links too. It never follows these shortcuts to find apps or offers to move them. You can still review another supported app on its own.

For other links, a folder or a missing target can hide an app and makes the inventory incomplete. A link to an ordinary file, such as Python documentation, does not hide an app.

When checking system services, macup can resolve links in a service path. If macup cannot check running processes or finds one using a skipped app link, the inventory is incomplete and review stops. The report explains the first problem and quotes the affected path when known. Keep paths private. If macOS privacy settings block access, macup suggests Full Disk Access for your terminal.

An unreadable vendor folder in `Application Support` stops review only for the apps it may belong to. macup shows the folder path under each affected app. You can still review the others.

**A skipped app link blocks all related data moves.** On Macs where the built-in `/Applications/Safari.app` is a symbolic link, that link alone is enough. macup cannot tell which caches or preferences the linked app might share. It skips the extra ownership check, shows related data for reference only and refuses earlier tokens for that data while the link is present.

Without that ownership check, **Vendor data** can include files that belong to a helper or extension from the same developer. For example, a helper's cache may appear under the main app. You cannot select those files with `--related`.

Quit the app and back up your data first. Prefer the vendor's instructions if a service or uninstaller is listed. To review just a supported app, substitute the exact path from the inventory.

```bash
macup storage review-app "$HOME/Applications/Example.app"
```

If review returns `app_refused`, read the reason beside it. For a running app, quit and try again. If the inventory is incomplete, run `macup storage apps` again for details. Leave unverified items in place. A refusal returns no tokens.

By default, the token covers the whole app bundle, including anything stored inside. External data stays put. **Adding preferences can cost you settings.** Only add paths explicitly shown as selectable for this app.

**Skip this example if macup skipped any app link, even Safari.** Otherwise, to include a selectable cache in the review, use the app's exact bundle identifier.

```bash
macup storage review-app "$HOME/Applications/Example.app" \
  --related "$HOME/Library/Caches/org.example.Sample"
```

- Only `~/Library/Caches/<bundle ID>` and `~/Library/Preferences/<bundle ID>.plist` can qualify, one of each. Shared containers, vendor matches and ambiguous data are for information only. Review returns related items in request order, app last. Moving the app first prevents later validation of related data.
- The ownership check can look deeper than the list, including nested apps, extensions and helpers. Other clients with matching or related identifiers can block a selection. The inventory also names linked Library folders it skipped for reporting. A fresh bundle-only review may still work if only the extra ownership search failed.
- Only supported, user-owned, local non-Apple bundles qualify. Running apps, missing process information, store receipts, privileged services, vendor uninstallers, nested apps, protected flags, special files and internal links can block review. No service is stopped or removed.
- These checks use names, paths, metadata and process probes. They cannot establish ownership through signatures or entitlements. They can miss shared data or a brief launch. Validation rereads regular file contents in the app and selected data several times. Large apps can be slow.

## Move only what you reviewed

**Pressing Return with a token moves that item immediately.** Check the quoted path in the latest review. Stop if you are unsure. For an app, move any selected related items first and the app last.

**Keep the token private.** It is visible in the review and at the prompt. It may also appear in scrollback, clipboard history or process listings. Avoid clipboard syncing. Anyone with the token and access to your account could use it while the selection still passes validation.

1. In macOS Terminal, run the whole block below as written. Leave the token out of the command.
2. Wait until you see `Reviewed token:` on its own line. Copy only the long string below the path you approved. Omit the leading spaces and the line break. Paste it at that prompt, never at the shell prompt.
3. Press **Control–C** to cancel before submitting, or **Return** to move. An empty Return skips the move. Check the result before repeating for another item.

```zsh
/bin/zsh -f -c '
  reviewToken=""
  vared -p "Reviewed token: " reviewToken &&
    [[ -n $reviewToken ]] &&
    macup storage trash "$reviewToken"
'
```

The separate zsh process starts with an empty value each time. Its line editor (`vared`) accepts long tokens that a plain `read` can cut off on macOS. Only the command goes into normal shell history. If macup runs, the block returns its exit status. If the paste looks incomplete, cancel and review again.

Each move rechecks scope, exclusions, parent and item identities, file metadata and Trash. App moves also repeat app validation. No permanent deletion fallback is used. Scripts can add `--token` followed by another approved token for each additional item. A repeated token or malformed option rejects the command before any move.

If a move returns `changed` or `app_refused`, check the item again. Run `storage review` or `storage review-app` and confirm the new selection before using its token.

If a name is taken in Trash, even by a broken link, macup tries numbered names such as `Example 2.dmg` or `Studio 2.app`. It never replaces an existing item. The move can stop if the item changes, the name is too long, all names through 10,000 are taken or another process takes the chosen name.

The command, all tokens and your shell environment share the system limit. If the shell reports “argument list too long”, run the command above once per token. Never split a token. Check each outcome before continuing and skip items already moved. Keep the app last.

**Read every outcome.** A refusal or failure gives exit 3. Other moves can succeed. On Control–C or SIGTERM, macup waits for the current move and reports completed outcomes before exiting 130. Checks and renames are separate operations. A crash or concurrent change can leave files in an unexpected location.

## Recover a move

1. Keep the original paths and reported destinations. Leave the Trash intact. Files there still occupy space.
2. Quit the app or other writers. Check the original folder and Trash in Finder. On `recovery_required` or an interrupted move, also check the reported destination and the `macup-recovery-<UUID>` folder beside the original location.
3. Match the copy to the reported destination. Drag it back only if both its current and original names are free in the original folder. Restore its original name if macup added a number. If a replacement exists, preserve both under different names and compare them first.
4. Verify the contents before retrying. There is no batch undo. If the Trash has been emptied or content was lost, use a backup.
