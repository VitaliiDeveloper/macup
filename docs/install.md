# Installation

[Get started](index.md) · [Usage](usage.md) · [Configuration](configuration.md)

## License

Check the `LICENSE` file in the [release archive](https://github.com/VitaliiDeveloper/macup/releases) before installing or upgrading. Earlier versions keep their original terms.

Under the [Macup Community License 1.0](https://github.com/VitaliiDeveloper/macup/blob/main/LICENSE), individuals and organizations of up to 3 people can maintain their own Macs for free. Count everyone across the organization and its affiliates, including contractors. Larger organizations and anyone using macup to service clients’ Macs need a [paid business license](mailto:lavreniuk.vitalii@gmail.com) before use. Working on a client project on your own Mac is fine.

Macup Desktop has its own paid license. It covers the bundled engine when used through Desktop. Installing the CLI does not license Desktop.

## Requirements

- **Apple silicon (M1 or newer) and macOS 13 Ventura or later.** Starting with macup 3.8.0, Intel Macs are unsupported. The download stays universal for compatibility with existing installers and updaters.
- Automated tests run on Apple silicon with macOS 15 and 26. They do not cover macOS 13 or 14.
- **macOS 12 or older:** the installer and 2.9's `self-update` install or keep macup 2.9.2, the last version that runs there. The Homebrew formula requires macOS 13. The installer requires macOS.
- `curl`, which ships with macOS, for the installer and `self-update`.
- Optional: `git`, also from the Command Line Tools. Stale build folders are offered only when git can tell that it tracks no file in them. Claude Code worktrees are offered only with git.
- Optional: the tools macup updates (Homebrew, `mas`, Claude Code, npm, …). Missing ones are skipped.

## Installer (recommended)

**This downloads and runs a script.** [Read the installer](https://github.com/VitaliiDeveloper/macup/blob/main/install.sh) first. It can replace old copies and edit your shell startup file. If you already use Homebrew, you can [install with brew](#homebrew) instead. Choose one method.

```bash
curl -fsSL https://raw.githubusercontent.com/VitaliiDeveloper/macup/main/install.sh | bash
```

In Terminal, follow the prompts that appear.

1. Choose English, Ukrainian or Russian. You can change this later with `macup lang`.
2. Enter the folders that contain your projects, such as `~/Code`. macup looks there for build folders and pinned tool versions. [Change project folders](configuration.md#choose-your-settings) if you move your work.
3. If you have Homebrew and no `mas`, the installer offers to install it for App Store updates. It’s optional.
4. **Type `n` and press Return at the first-check prompt.** Typing `no` or pressing Return alone starts a plain check, which can launch Claude’s configured servers and delete old reports. [Verify the installation](#verify-the-installation) first.

The installer makes these changes.

- installs `~/.local/bin/macup`: the binary of the latest release (`macup-<version>-macos-universal.tar.gz` on the GitHub release), checked against its published SHA-256 and run once before it replaces anything, so a copy you already have keeps working if the download fails;
- removes recognized older standalone copies from `/usr/local/bin`, `/opt/homebrew/bin` and `~/.npm-global/bin`. If a schedule used a removed copy, the installer points it at the new one;
- creates the settings file if needed, saves the chosen language and updates project folders when supplied. Other settings are carried over on reinstall;
- adds `~/.local/bin` to `PATH` in `~/.zshrc` (`$ZDOTDIR/.zshrc` when that folder exists) when it is not there yet. When your shell is bash, also in the first of `~/.bash_profile`, `~/.bash_login` and `~/.profile` that you have, or a new `~/.bash_profile` (with another shell, in an existing `~/.bash_profile` or `~/.bash_login` too).

**Unattended:**

```bash
curl -fsSL https://raw.githubusercontent.com/VitaliiDeveloper/macup/main/install.sh | bash -s -- --yes --lang en --projects "~/Code"
```

`--yes` skips the prompts, the optional `mas` install and the first check. Use `--prefix DIR` to choose another installation directory.

## Homebrew

```bash
brew install vitaliideveloper/macup/macup
```

It installs the same release binary. There are no installer questions here. The language follows macOS. Use `macup lang` to change it and `macup config` to set your project folders.

## Verify the installation

Open a new Terminal window with Command–N. Run these commands as yourself.

```bash
command -v macup
macup version
```

The first line should print the path to macup. The second should print its version. If you see `command not found` after using the installer, try `~/.local/bin/macup version`. If that works, check that your shell loads `~/.local/bin` in `PATH`. With Homebrew, check `brew list --versions macup` and that your shell can find Homebrew’s bin directory.

Next, [inspect a folder](storage.md) or [run your first check](first-check.md).

## Release signatures

Starting with 3.7.2, the universal executable is signed with Developer ID and notarized by Apple. The first Gatekeeper check may need an internet connection. For earlier ad hoc signed releases, use Homebrew or the installer. See [release verification and signing](development.md#releases).

## From source

```bash
git clone https://github.com/VitaliiDeveloper/macup.git
```

```bash
cd macup && ./build.sh && ./install.sh
```

Building from source needs Xcode 16 or later or its Command Line Tools, Python 3.11 or later and internet access to build the bundled guide. `./install.sh` in a checkout installs the binary you just built. Prebuilt releases include the guide and require no Python installation for it.

## Update or remove

**This downloads and replaces the executable if a newer version is available.**

```bash
macup self-update
```

**This removes the CLI and its local files, including storage comparisons and the review key.** Save any reports you need first. Existing tokens will stop working. Press Return at confirmation to cancel. For other apps, see [storage inventory](storage.md#inspect-installed-apps).

```bash
macup uninstall
```

`self-update` installs the latest release from GitHub when it is newer: the binary attached to that release, checked against its published SHA-256 and required to report that version. It then takes the old file's place by a rename, so a macup that is running at that moment is not disturbed. For a Homebrew install it tells you to run `brew upgrade macup`.

`uninstall` lists the files it will remove, including the binary, settings, history, reports, schedule and the installer's `PATH` line. It asks once, unless you pass `--yes`. It keeps the `PATH` line if other programs live in that folder. For a Homebrew install it runs `brew uninstall macup` and tries to remove the macup tap if present. macup reports each folder or program copy it cannot remove, including folders behind symlinks such as `~/.config`. If any of these removals or `brew uninstall macup` fails, it exits with status 3 and skips the success message.

## From 2.9 to 3.0

Run `macup self-update` as usual (`brew upgrade macup` for Homebrew). Version 2.9 was a bash script; 3.0 is a binary, so 2.9's self-update installs a small bootstrap first. Its next run does the rest:

- downloads the 3.0 binary, checks its SHA-256 and that it runs, replaces itself with it and runs the command you typed;
- points a schedule from `macup schedule` at the binary. A scheduled check that comes first still runs, from a temporary copy, and its log says to run macup once in Terminal to finish;
- until the release's binary is uploaded (a release is tagged before its binary is attached), runs the command you typed with 2.9.2 from a temporary copy, says so and replaces nothing; the next run tries again. `self-update`, `schedule` and `uninstall` act on macup's own file, so they wait for the binary: they say so and change nothing, as every command does when neither download works (offline, for example);
- on macOS 12 or older, installs 2.9.2 instead.

With Homebrew, the first time you run macup 3.0 in Terminal, it moves the schedule onto the binary.
