# What macup updates

[Get started](index.md) · [What it cleans](what-it-cleans.md) · [Checks](checks.md) · [Safety](safety.md)

To see [available updates](#what-macup-check-shows) before installing anything, [run a check](first-check.md). For apps outside Homebrew and the App Store, `macup apps --skip clean.reports` checks update feeds and catalogs. Use [`macup storage apps`](storage.md#inspect-installed-apps) for a local inventory of installed apps and related data paths.

**`macup update` installs updates.** `macup all` also runs cleanup and can permanently delete files. Review [what runs automatically](safety.md#before-a-check) first. Both skip missing tools. To skip Homebrew updates, add `update.brew` to `skip` in the config or use `--skip update.brew` for one run. `update.gem` is off by default.

Update steps have a time limit of `step_timeout_minutes` (60 minutes by default). Each App Store upgrade gets four times as long. A timed-out step is stopped and the run continues. Some status queries have separate time limits.

macOS updates are reported, never installed ([`check.macos_updates`](checks.md#updates-and-versions)).

## System and apps

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.brew` | Homebrew formulae and casks | `brew update`, then `brew upgrade` if packages are outdated | no `brew`. Self-updating casks that Homebrew leaves out are listed separately |
| `update.mas` | App Store apps | `mas upgrade <id>` for each outdated app | no [`mas`](https://github.com/mas-cli/mas), or no `sudo` authorization. If needed, macup asks for your Mac password in an interactive terminal and [invalidates the authorization afterward](safety.md#administrator-privileges) |
| `update.apps` | Apps outside Homebrew and the App Store that update themselves (OBS, VS Code, Postman, …) | nothing: [their own update feeds and the Homebrew cask catalog](#apps-that-update-themselves) say which are behind, to open or restart | no `curl`, or no source can be read. Apps Homebrew installed and App Store apps are left to their own steps |

If `brew update` fails, macup records the error, runs `brew outdated` and still tries `brew upgrade` if outdated packages are found. The run exits with status 3 even if the upgrade succeeds.

### Apps that update themselves

`macup apps` shows why each app could not be compared. `macup check` puts the count in the terminal and the names and reasons in its report. Neither command installs app updates. An app gets its answer from the first source that has one.

1. **Its Sparkle feed** (`SUFeedURL`). macup checks the supported macOS version and skips Windows updates and ARM-only updates on Intel. It uses the default channel and, if the installed build matches an entry in the feed, that entry's channel too.
2. **Its `app-update.yml`** (Electron). macup reads `latest-mac.yml` or the configured channel's `*-mac.yml` from the developer's server or the latest GitHub release. Other providers, such as Amazon S3, are skipped.
3. **The Homebrew cask catalog**, by the app's name, by the cask's name together with the bundle id, or by the one app a `.pkg` cask puts into `/Applications` (Zoom; only when both versions begin with the same number, as a package may be numbered on its own). A version the app's Sparkle feed has only for another macOS or chip is not taken from here either.

- **What goes out:** requests to the addresses the apps themselves name, only over https; an `http` feed is skipped. Feeds are kept for 3 hours in `~/Library/Caches/macup/feeds`. After three servers that do not answer in time, the run asks no more of them.
- **No guessing:** when every source is older than the installed app, cannot be read or does not know the app, the app is listed as one macup cannot compare, never as up to date.
- **Apps Homebrew installed** are left to `update.brew`. For relative cask paths macup checks `/Applications` and then `~/Applications`, using the first matching app so a second copy stays independent. macup knows them by the app a cask installs; for a cask with a `.pkg` or an installer of its own, by the app it deletes on uninstall, or by its name together with the bundle id. When the cask says neither (Microsoft Word), the app is compared like any other and mostly ends up as one macup cannot compare.
- **Homebrew can take an app over.** When a cask installs an outdated app as a plain `.app`, `macup apps` prints `brew install --cask --adopt <cask>` next to it and never runs it. Update the app first: Homebrew refuses an app of another version, or takes it over without updating it. For apps from a `.pkg` (Tailscale, TeamViewer) there is no such command.
- **Without the Homebrew catalog** macup cannot tell which apps Homebrew installed, so those are compared too.

## AI tools

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.claude` | Claude Code, its plugin marketplaces and plugins | `claude update`, `claude plugin marketplace update`, `claude plugin update --scope user <name>` | no `claude` |
| `update.skills` | Agent skills in `~/.agents` | `npx -y skills update -g` | no `~/.agents/.skill-lock.json`, no `npx` or no `node` |
| `update.grok` | Grok CLI | `grok update`, only when a newer version is out | no `grok`, or Homebrew or npm installed it (that step updates it) |
| `update.agy` | Antigravity CLI | `agy update` | no `agy` in your home folder |

## JavaScript

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.npm` | Global npm packages (Codex, Playwright, …) | `npm install -g <package>@<latest>` for each outdated one | no `npm` or no `node`. Linked packages stay as they are |
| `update.pnpm` | Global pnpm packages | `pnpm update -g` | no `pnpm`, no `node`, or no global packages |
| `update.bun` | Bun | `bun upgrade` | `bun` is not in your home folder: a Homebrew install is left to Homebrew |
| `update.deno` | Deno | `deno upgrade` | `deno` is not in your home folder: a Homebrew install is left to Homebrew |

## Python

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.pipx` | pipx tools | `pipx upgrade-all` | no `pipx` |
| `update.uv` | uv tools | `uv tool upgrade --all` | no `uv` |

## Rust

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.rustup` | Rust toolchains | `rustup update` | no `rustup` |
| `update.cargo` | Programs from `cargo install` | `cargo install-update -a` | no `cargo`, or no [`cargo-update`](https://github.com/nabijaczleweli/cargo-update) |

## Version managers

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.mise` | Tools mise manages | `mise upgrade` | no `mise` |
| `update.asdf` | asdf plugins (not the tool versions) | `asdf plugin update --all` | no `asdf` |

## Editors

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.editor_ext` | VS Code, Cursor, Windsurf and VSCodium extensions | `code --update-extensions`, and the same with `cursor`, `windsurf`, `codium` | an editor whose command is not on `PATH` |

## Other

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.omz` | Oh My Zsh | its own `tools/upgrade.sh` | no Oh My Zsh in `$ZSH` or `~/.oh-my-zsh`, or no `zsh` |
| `update.gh_ext` | GitHub CLI extensions | `gh extension upgrade --all` | no `gh`, or no extensions |
| `update.gcloud` | Google Cloud SDK components | `gcloud components update --quiet` | `gcloud` is not in your home folder: a Homebrew install is left to Homebrew |
| `update.dotnet` | .NET global tools | `dotnet tool update --global --all` | no `dotnet`, no global tools, or .NET older than 9 |
| `update.composer` | Composer global packages | `composer global update --no-interaction` | no `composer`, or no global `composer.json` |
| `update.gem` | Ruby gems. **Off** until `enable = update.gem`: updating every gem takes long | `gem update` | no `gem`, or it is the system Ruby's (`/usr/bin/gem`): those gems belong to macOS |

## What `macup check` shows

`macup check` installs nothing. It asks:

- Homebrew what is outdated (`brew outdated`), without `brew update`, and says when its package list is more than a day old;
- npm what is outdated globally (`npm outdated -g --json`);
- the App Store (`mas outdated`);
- Grok whether a newer version is out;
- the update feeds of apps outside Homebrew and the App Store, and the Homebrew cask catalog ([how](#apps-that-update-themselves));
- npm whether a newer Claude Code is out;
- Apple about macOS updates (`softwareupdate -l`).

The other tools are named on one line as updated by `macup update`.
