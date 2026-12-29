# Development

[Get started](index.md) · [Release notes](https://github.com/VitaliiDeveloper/macup/blob/main/CHANGELOG.md) · [Port from bash](https://github.com/VitaliiDeveloper/macup/blob/main/docs/swift-port-plan.md)

## Build and test

Anyone can build, modify and test macup to submit a contribution. Read section 6 of the [Macup Community License](https://github.com/VitaliiDeveloper/macup/blob/main/LICENSE) before submitting. You keep ownership and grant permission to use your contribution in commercial products including Macup Desktop.

```bash
./build.sh
```

```bash
swift test
```

```bash
tests/run.sh
```

- `./build.sh` embeds translations and the offline guide in `Sources/macup/Generated/` before running `swift build`. `./build.sh --check` checks both generated sources and the committed bootstrap checksum.
- `swift test` runs the unit tests.
- `tests/run.sh` runs the suite on `.build/debug/macup`, or on `MACUP_BIN`.

Building needs Xcode 16 or later or its Command Line Tools and Python 3.11 or later. The first build and changes to the guide need internet access for Zensical and its assets. Unchanged builds reuse the compressed guide in `.build/`.

## Documentation site

Edit the Markdown in `docs/`. [Get started](index.md) is the home page. Keep relative links to other guides so they work on GitHub and in the built site. Add new guides to `mkdocs.yml`.

Run the same checks as GitHub and Cloudflare Pages from the repository root. The script uses Python 3.13 in CI and installs Zensical in a virtual environment under `.build/`.

```bash
bash tools/build-docs.sh
open .build/docs/index.html
```

The link check covers local files and heading anchors in the README, changelog, Markdown guides and generated HTML. Keep generated files out of Git.

`tools/embed-docs.py` packages the same HTML, assets and search index in the executable. To test the fallback, run `./build.sh`, disconnect from the network and run `.build/debug/macup docs`. Each distinct guide has its own folder under `~/Library/Caches/macup/`. The command restores missing or changed files there. A later online launch opens the live site.

### Publish to Cloudflare Pages

GitHub Actions checks documentation pull requests to `main`. Cloudflare Pages builds the site directly from GitHub. Use the preview link on the pull request to check the site before merging. A matching push to `main` updates [macup.pages.dev](https://macup.pages.dev/).

In **Workers & Pages → macup → Settings → Build**, keep the repository root as the working directory and use these settings.

| Setting | Value |
| --- | --- |
| Production branch | `main` with automatic deployments enabled |
| Build command | `bash tools/build-docs.sh` |
| Build output directory | `.build/docs` |
| Include paths | `docs/*`, `overrides/*`, `mkdocs.yml`, `tools/build-docs.sh`, `tests/docs.py`, `README.md`, `CHANGELOG.md` |

Cloudflare [build watch paths](https://developers.cloudflare.com/pages/configuration/build-watch-paths/) use a single trailing `*` to include nested files. The GitHub workflow also checks changes to itself and to `install.sh` and `LICENSE`, which the README links to. Changes to those three files alone do not trigger a Pages build.

## Architecture

- **Swift on Apple silicon** (M1 or newer) with macOS 13 or later. macup has no dependencies beyond the system. It runs the tools it updates and measures (`brew`, `npm`, `du`, `find`, …) as programs, found through `PATH`.
- **Swift package:** `Sources/macup` is the command line; `Sources/MacupCore` holds everything else, one folder per area (`Foundation`, `Run`, `Checks`, `Updates`, `Tools`, `Cleaners`, `Cleanup`, `Leftovers`, `AIChats`, `Processes`, `Storage`, `Commands`). The translations live in `src/i18n/translations.json`; `build.sh` embeds them in the binary.
- **Task registry:** every step has an id (`check.*`, `update.*`, `clean.*`) in one table, `Tasks.all` in `Foundation/Tasks.swift`. `--skip`, `--only`, `skip` and `enable` all use these ids. Each id has one row in [checks.md](checks.md), [updates.md](updates.md) or [what-it-cleans.md](what-it-cleans.md); `DocsTablesTests` fails when a task has no row or a row has no task.
- **Cleaners as data:** cache folders are rows in `Cleanup/CacheTables.swift`. A new cache is usually one line.
- **Two-phase cleanup:** cleaners first register candidates with a size and level, then the chosen ones run. Every path is checked against an allow-list again right before it is deleted.
- **The root `macup` is not the program.** It is the bash bootstrap that moves a 2.9 install onto the binary: 2.9's `self-update` reads it from `main` and checks it against `macup.sha256`. Both are committed; `install.sh` runs the bootstrap too, so the download and its checks live in one place.

## Tests

- `swift test`: the unit tests.
- `tests/run.sh` runs the binary against throwaway fake home folders, with fake `pgrep`, `ps`, `lsof`, `xcrun`, `mas`, `docker`, `security`, `curl`, `launchctl` and system tools (`softwareupdate`, `system_profiler`, `memory_pressure`). It checks that each level deletes exactly the expected files and that protected files survive.
- `tests/shipping.sh` (run by `tests/run.sh`) tests the formula bump, the installer, the bootstrap and the binary's `self-update` against a fake GitHub release, including a 2.9.2 `self-update`.

## CI (GitHub Actions)

- ShellCheck on Ubuntu.
- The build, XCTest and the release archive on macOS 26; `tools/release.sh` runs on every pull request.
- The suite, an install from the checkout and smoke runs on Apple silicon with macOS 15 and 26. CI does not cover macOS 13 or 14.

### Check a disposable profile

After the smoke tests, the hosted macOS suite checks the runner's home and logs only group names, exit codes, item counts and timings. It also runs `storage apps --json` on the default Applications folders. The inventory must be complete and include at least one real app bundle. The check compares file metadata in macup's settings, state, cache and log folders before and after the inventory. It logs only the app command's exit code, `incomplete` flag and counts. If the inventory is incomplete, it also logs `incomplete_path` from the disposable runner. CI does not establish whether the runner has Full Disk Access.

Before publication, run these commands in two disposable macOS environments, one with and one without Full Disk Access for the terminal. Use fresh accounts with sample files, no personal data and no scheduled task. Leave the existing permissions alone. Keep the output private.

```sh
.build/release/macup check --only check.disk --deep --skip clean.reports --json
.build/release/macup storage scan "$HOME" --changes --json
.build/release/macup storage scan "$HOME" --changes --json
```

These commands leave the files being measured alone. The check writes a report and history. Keep `--skip clean.reports` to prevent automatic pruning. Complete scans save [local totals](storage.md#compare-two-scans). Record each exit code and `storage.incomplete`. Expect 0 and `false` for complete results. Two complete scans should give a `children` delta in allocated bytes. A partial result (3 and `true`) must leave the baseline unchanged and show no deltas.

## Releases

**Merge the version bump into `main` only when ready to publish immediately.** Until the release assets are available, new installs through the online `install.sh` and `macup self-update` on older standalone 3.x copies fail because both request the version named on `main`. Existing copies keep working. Homebrew uses the version in the tap and is unaffected.

- `tools/release.sh OUTDIR [VERSION]` builds the universal binary, strips and signs it, and packs `macup-<version>-macos-universal.tar.gz` with its SHA-256. CI runs it on every pull request, and `.github/workflows/release.yml` runs it on a `v*` tag and attests and uploads the archive.
- The bootstrap, 3.x self-updaters and the Homebrew formula expect this archive name. We keep both arm64 and x86_64 slices and verify each signature and version marker. Only arm64 runs in CI. Intel Macs are unsupported as of 3.8.0.
- Local builds use an ad hoc signature by default. To sign and notarize, set both `MACUP_SIGNING_IDENTITY` (Developer ID Application) and `MACUP_NOTARY_PROFILE` (a notarytool keychain profile). A rejected submission stops packaging.
- The release job uses the GitHub environment `release`, restricted to protected `v*` tags. It enables Apple signing when the environment variable `MACUP_SIGNING_IDENTITY` is set. Configure `MACUP_NOTARY_KEY_ID` and `MACUP_NOTARY_ISSUER` as variables and `MACUP_CERTIFICATE_BASE64` (PKCS#12), `MACUP_CERTIFICATE_PASSWORD` and `MACUP_NOTARY_KEY_BASE64` (App Store Connect team API private key) as environment secrets. Use a dedicated Developer ID Application certificate and its SHA-1 fingerprint as the identity. Set the identity last. Pull requests use ad hoc signing.
- After CI passes on main, push `vX.Y.Z` for the version in the binary, bootstrap and changelog. Actions builds, signs, waits for Apple, checks the team and notarization, attests the archive and publishes the matching changelog section. To exercise signing without publishing, push `vX.Y.Z-check` instead. This still submits the build to Apple. A check tag cannot fall back to a local binary. If a job fails before uploading release assets, re-run it on the original tag. If a draft already contains an archive, the workflow refuses to replace it. Verify the draft archive against its draft checksum file and the workflow attestation for the tagged commit, then publish the verified draft. Stop if files are missing or verification fails. Never move a published tag or replace published assets.
- Without a signing identity in Actions, sign locally from the tested main commit using the two local variables above. Stage only the signed executable in a draft before pushing the annotated tag. The workflow checks the digest, Developer ID team and Apple notarization before running the executable. It packages the executable with the tagged license and removes the staging file before publication. The GitHub attestation covers archive packaging. Compilation and signing in this mode happen on the release Mac.

  ```bash
  notes=$(mktemp)
  awk -v version="$version" '/^## / { if (printing) exit; printing=($2==version); next } printing' CHANGELOG.md > "$notes"
  test -s "$notes" || exit 1
  tools/release.sh dist "$version"
  tar -xzf "dist/macup-$version-macos-universal.tar.gz" -C dist macup
  gh release create "v$version" --draft --target "$(git rev-parse HEAD)" --title "macup $version" --notes-file "$notes" dist/macup
  git tag -a "v$version" -m "macup $version" -m "Macup-SHA256: $(shasum -a 256 dist/macup | cut -d' ' -f1)"
  git push origin "refs/tags/v$version"
  ```

  The workflow keeps the draft notes. Keep `dist/macup` until publication is verified. If the workflow deletes the staged executable and fails before uploading any release assets, confirm the release is still a draft and the executable matches the tag’s `Macup-SHA256` trailer. Upload the same file with `gh release upload "v$version" dist/macup` and rerun the workflow on the original tag. Never rebuild for that tag. If an archive is already present, follow the draft verification steps above.

- Verify a release archive with `gh attestation verify ARCHIVE --repo VitaliiDeveloper/macup` for releases built with attestations.
- The [tap workflow](https://github.com/VitaliiDeveloper/homebrew-macup/actions/workflows/update.yml) independently detects new stable releases twice an hour. It verifies the tag-bound attestation, Apple signature and archive checksum, tests both upgrade and installation, then updates the tap. Its manual trigger also tests the current release. No tap credentials are stored in macup.
- For manual recovery, `tools/bump-formula.sh X.Y.Z [TAP_DIR]` updates the URL, SHA-256 and license in the Homebrew tap's `Formula/macup.rb` from the published archive. It stops on an unknown license, shows the diff on success and prints the commit and push commands. `--commit` commits in the tap without pushing. The tap defaults to `~/Documents/Work-Projects/homebrew-macup`.
- `tools/screenshots.sh` rebuilds macup and writes `check.svg`, `summary.svg` and `menu.svg` in `docs/images` using a fake home and simulated sizes. The README’s `preview.svg` and the [walkthrough’s](first-check.md) `guide-*.svg` files are separate excerpts. Check their text against sanitized terminal captures with `tools/screenshots/ansi2svg.py` and verify readability at phone width.

Release notes are in [CHANGELOG.md](https://github.com/VitaliiDeveloper/macup/blob/main/CHANGELOG.md); the history of the port from bash is in [swift-port-plan.md](https://github.com/VitaliiDeveloper/macup/blob/main/docs/swift-port-plan.md).

### One-time Apple setup

Create an environment named `release` in the macup repository. Restrict it to tags matching `v*` and restrict tag creation, editing and deletion to release administrators. Use a dedicated Developer ID Application certificate with its private key exported as a password-protected PKCS#12 file. Create a team API key in App Store Connect and retain its key ID and issuer ID. Never commit either file.

From a trusted terminal, use the paths to those two files. The password prompt accepts the PKCS#12 export password. Enter the key ID, issuer ID and certificate SHA-1 fingerprint as environment variables in GitHub Settings → Environments → release using the names above. Set the fingerprint last. Check signing with the nonpublishing tag before a production release.

```bash
base64 -i /path/to/macup-ci.p12 | gh secret set MACUP_CERTIFICATE_BASE64 --env release --repo VitaliiDeveloper/macup
gh secret set MACUP_CERTIFICATE_PASSWORD --env release --repo VitaliiDeveloper/macup
base64 -i /path/to/AuthKey_KEYID.p8 | gh secret set MACUP_NOTARY_KEY_BASE64 --env release --repo VitaliiDeveloper/macup
```
