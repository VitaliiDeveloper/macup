# What macup updates

[← README](../README.md) · [What it cleans](what-it-cleans.md) · [Checks](checks.md) · [Safety](safety.md)

`macup update` and `macup all` update every tool below that you have. Tools you don't have are skipped. Each task has an id: turn one off with `skip = update.brew` in the config or `--skip update.brew` for one run. `update.gem` is the only one that is off until you turn it on.

A command that runs longer than `step_timeout_minutes` (60) is stopped, and the run goes on; an App Store install gets four times as long.

macOS updates are reported, never installed ([`check.macos_updates`](checks.md#updates-and-versions)).

## System and apps

| Task | Updates | Runs | Skipped when |
|---|---|---|---|
| `update.brew` | Homebrew formulae and casks | `brew update`, then `brew upgrade` | no `brew`. Casks that update themselves are listed, not upgraded |
| `update.mas` | App Store apps | `mas upgrade <id>` for each outdated app | no [`mas`](https://github.com/mas-cli/mas), or no Mac password: it is asked once, in a terminal, and [forgotten right after](safety.md#no-sudo-with-two-exceptions) |
| `update.apps` | Apps outside Homebrew and the App Store that update themselves (Cursor, VS Code, Postman, …) | nothing: their versions are compared with the Homebrew cask catalog and the ones behind are listed, to open or restart | no `curl`, or the catalog cannot be read. Apps Homebrew installed and App Store apps are left to their own steps |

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
- npm what is outdated globally (`npm outdated -g`);
- the App Store (`mas outdated`);
- Grok whether a newer version is out;
- the Homebrew cask catalog about apps outside Homebrew;
- npm whether a newer Claude Code is out;
- Apple about macOS updates (`softwareupdate -l`).

The other tools are named on one line as updated by `macup update`.
