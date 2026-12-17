#!/bin/bash
# Builds a fake home with things macup may and may never delete. Usage: fixture.sh DIR
home="$1"; rm -rf "$home"; mkdir -p "$home"
blob(){ mkdir -p "$1"; dd if=/dev/zero of="$1/blob" bs=1024 count="${2:-6144}" 2>/dev/null; }
old(){ find "$@" -exec touch -t 202401010000 {} +; }
library="$home/Library"; developer="$library/Developer"
# --- safe today
blob "$developer/Xcode/DerivedData/App-abc"; blob "$developer/Xcode/UserData/Previews/x"
blob "$developer/Xcode/iOS DeviceSupport/16.0 (20A1)"; old "$developer/Xcode/iOS DeviceSupport/16.0 (20A1)"; blob "$developer/Xcode/iOS DeviceSupport/18.0 (22A1)"
mkdir -p "$developer/Xcode/iOS Device Logs"; dd if=/dev/zero of="$developer/Xcode/iOS Device Logs/old.crash" bs=1024 count=2048 2>/dev/null; old "$developer/Xcode/iOS Device Logs/old.crash"; echo new >"$developer/Xcode/iOS Device Logs/new.crash"
blob "$developer/CoreSimulator/Caches/dyld"; blob "$library/Caches/org.swift.swiftpm/repos"; blob "$library/Caches/CocoaPods/Pods"; blob "$library/Caches/org.carthage.CarthageKit/x"
mkdir -p "$library/Logs/SomeApp"; dd if=/dev/zero of="$library/Logs/SomeApp/old.log" bs=1024 count=2048 2>/dev/null; old "$library/Logs/SomeApp/old.log"; echo new >"$library/Logs/SomeApp/new.log"
# --- opt-in / manual today
blob "$home/.Trash/thing"
blob "$home/Code/old/node_modules/a"; touch "$home/Code/old/package.json"; old "$home/Code/old"; blob "$home/Code/new/node_modules/b"; touch "$home/Code/new/package.json"
# --- never: user data and secrets next to caches
blob "$developer/Xcode/Archives/App.xcarchive" 1024; blob "$home/Downloads/movie" 1024; blob "$home/Documents/doc" 1024
mkdir -p "$home/.codex/sessions" "$home/.codex/archived_sessions"; echo chat >"$home/.codex/sessions/s.jsonl"; echo db >"$home/.codex/thread_history_1.sqlite"
mkdir -p "$home/.gradle"; echo "signing.password=secret" >"$home/.gradle/gradle.properties"
mkdir -p "$home/.m2"; echo "<settings/>" >"$home/.m2/settings.xml"
mkdir -p "$home/.android/avd/Pixel.avd"; echo key >"$home/.android/debug.keystore"; echo key >"$home/.android/adbkey"
for app in Code Cursor Claude; do mkdir -p "$library/Application Support/$app/User" "$library/Application Support/$app/Backups"; echo '{}' >"$library/Application Support/$app/User/settings.json"; echo unsaved >"$library/Application Support/$app/Backups/file"; done
mkdir -p "$library/Application Support/Google/Chrome/Default"; echo pw >"$library/Application Support/Google/Chrome/Default/Login Data"
mkdir -p "$home/.nvm/alias"; echo keep >"$home/.zshrc"
# a cache folder that is a symlink to data elsewhere: the target must survive
mkdir -p "$home/elsewhere"; echo precious >"$home/elsewhere/precious"; ln -s "$home/elsewhere" "$library/Caches/org.carthage.CarthageKit/linked"
mkdir -p "$home/.config/macup"; printf 'language = en\nproject_dirs = ~/Code\n' >"$home/.config/macup/config"
# --- 3.0 cleaners
blob "$home/.gradle/caches/modules-2"; blob "$home/.gradle/wrapper/dists/gradle-7.0-bin"; old "$home/.gradle/wrapper/dists/gradle-7.0-bin"; blob "$home/.gradle/wrapper/dists/gradle-8.9-bin"
blob "$home/.android/cache/x"; blob "$library/Caches/Google/AndroidStudio2024.1/index"; blob "$home/.m2/repository/org"
for version in v18.1.0 v18.20.0 v20.1.0 v20.5.0 v20.11.0; do blob "$home/.nvm/versions/node/$version" 1024; done
echo "v20.1.0" >"$home/.nvm/alias/default"                      # an exact older default: must stay
mkdir -p "$home/Code/pinned"; echo "18.1.0" >"$home/Code/pinned/.nvmrc"  # pinned by a project: must stay
for version in 3.2.1 3.2.4; do blob "$home/.rbenv/versions/$version" 1024; done
for version in 3.11.1 3.11.9; do blob "$home/.pyenv/versions/$version" 1024; done; blob "$home/.pyenv/versions/3.11.1/envs/myenv" 64   # has a virtualenv: stays
blob "$library/Caches/ms-playwright/chromium-1100"; blob "$library/Caches/ms-playwright/chromium-1234"; blob "$library/Caches/ms-playwright/ffmpeg-1011" 64
# Playwright lists its installs in .links: the builds a live one names stay, the older chromium-1100 too, a link to a folder that is gone names nothing
mkdir -p "$home/pw/node_modules/playwright-core" "$library/Caches/ms-playwright/.links"
echo '{"browsers": [{"name": "chromium", "revision": "1100"}, {"name": "ffmpeg", "revision": "1011"}]}' >"$home/pw/node_modules/playwright-core/browsers.json"
printf %s "$home/pw/node_modules/playwright-core" >"$library/Caches/ms-playwright/.links/live"; printf %s "$home/gone/node_modules/playwright-core" >"$library/Caches/ms-playwright/.links/gone"
blob "$home/.codex/.tmp/git-abc"; old "$home/.codex/.tmp/git-abc"; blob "$home/.codex/.tmp/git-new" 64
mkdir -p "$home/.local/bin"; dd if=/dev/zero of="$home/.local/bin/agy.1790781307826422000.old" bs=1024 count=6144 2>/dev/null; echo keep >"$home/.local/bin/agy.notes"
blob "$home/.cache/codex-runtimes/codex-primary-runtime" 1024; blob "$home/.cache/codex-runtimes/codex-runtime-install-XYZ"; old "$home/.cache/codex-runtimes/codex-runtime-install-XYZ"
for app in Code Cursor Claude discord; do blob "$library/Application Support/$app/Cache/c"; blob "$library/Application Support/$app/Code Cache/js" 64; done
partition="$library/Application Support/Codex/Default/Partitions/browser"; blob "$partition/Code Cache/js"; mkdir -p "$partition/Local Storage"; echo site >"$partition/Local Storage/leveldb"   # site data next to a partition cache: stays
mkdir -p "$home/elsewhere3/Cache" "$library/Application Support/Codex/Partitions"; dd if=/dev/zero of="$home/elsewhere3/Cache/big" bs=1024 count=6144 2>/dev/null; ln -s "$home/elsewhere3" "$library/Application Support/Codex/Partitions/linked"
blob "$library/Caches/Arc/data"; blob "$library/Caches/Google/Chrome/Default/Cache"; blob "$library/Caches/Arc/org.sparkle-project.Sparkle/Installation/z"   # a pending update inside a browser cache folder stays
# found by layout, not by name: an unknown Electron app, Chrome's profile caches, a Firefox-based browser.
# A non-Chromium app with a Cache folder, Chrome's data and staged app updates stay.
electron="$library/Application Support/SomeApp"; mkdir -p "$electron"; echo '{}' >"$electron/Preferences"; : >"$electron/Cookies"; blob "$electron/Cache/c"; blob "$electron/Code Cache/js" 64; blob "$library/Caches/SomeApp/Default/Cache"
mkdir -p "$library/Application Support/QtApp"; echo x >"$library/Application Support/QtApp/Preferences"; blob "$library/Application Support/QtApp/Cache/q"
chrome="$library/Application Support/Google/Chrome"; echo '{}' >"$chrome/Local State"; echo '{}' >"$chrome/Default/Preferences"; echo h >"$chrome/Default/History"; echo c >"$chrome/Default/Cookies"; blob "$chrome/Default/Code Cache/js"; blob "$chrome/GrShaderCache/g"
blob "$library/Caches/zen/Profiles/abc.default/cache2/entries"
blob "$library/Caches/com.foo.ShipIt/update.x/Foo.app/Contents/Resources/Cache/r"; blob "$library/Caches/com.bar/org.sparkle-project.Sparkle/Installation/y/Bar.app/Contents/GPUCache/g"
mkdir -p "$home/elsewhere2"; echo precious >"$home/elsewhere2/precious"; dd if=/dev/zero of="$home/elsewhere2/big" bs=1024 count=6144 2>/dev/null; ln -s "$home/elsewhere2" "$library/Caches/Firefox"
blob "$library/Caches/BigApp" 103424; blob "$library/Caches/com.apple.bigdaemon" 103424
# a project venv built on an exact Python patch, an nvm alias chain, and a local mvn install: all must stay
blob "$home/.pyenv/versions/3.12.1" 1024; blob "$home/.pyenv/versions/3.12.8" 1024
mkdir -p "$home/Code/proj/.venv"; printf 'home = %s\nversion = 3.12.1\n' "$home/.pyenv/versions/3.12.1/bin" >"$home/Code/proj/.venv/pyvenv.cfg"
# venvs outside the project folders, made by pipenv and virtualenvwrapper
blob "$home/.pyenv/versions/3.13.1" 1024; blob "$home/.pyenv/versions/3.13.4" 1024; blob "$home/.pyenv/versions/3.10.2" 1024; blob "$home/.pyenv/versions/3.10.9" 1024
mkdir -p "$home/.local/share/virtualenvs/app-Ab12Cd34" "$home/.virtualenvs/tool"
printf 'home = %s\nversion = 3.13.1\n' "$home/.pyenv/versions/3.13.1/bin" >"$home/.local/share/virtualenvs/app-Ab12Cd34/pyvenv.cfg"
printf 'home = %s\nversion = 3.10.2\n' "$home/.pyenv/versions/3.10.2/bin" >"$home/.virtualenvs/tool/pyvenv.cfg"
for version in v22.1.0 v22.9.0; do blob "$home/.nvm/versions/node/$version" 1024; done
mkdir -p "$home/.nvm/alias/lts"; echo "lts/jod" >"$home/.nvm/alias/default2"; echo "v22.1.0" >"$home/.nvm/alias/lts/jod"
blob "$home/.m2/repository/com/me/lib/1.0-SNAPSHOT" 64; echo '<metadata/>' >"$home/.m2/repository/com/me/lib/maven-metadata-local.xml"
blob "$library/Caches/Microsoft Edge/Cache"
# --- 2.8 cleaners: Bun, Deno, Poetry (its virtualenvs stay), Cargo, JetBrains
blob "$home/.bun/install/cache/x"; blob "$library/Caches/deno/deps"; blob "$library/Caches/pypoetry/cache/x"; blob "$library/Caches/pypoetry/artifacts/y"
blob "$library/Caches/pypoetry/virtualenvs/proj-Ab12-py3.12/lib" 64; printf 'version = 3.12.1\n' >"$library/Caches/pypoetry/virtualenvs/proj-Ab12-py3.12/pyvenv.cfg"
blob "$home/.cargo/registry/cache/index.crates.io"; blob "$home/.cargo/registry/src/index.crates.io"; mkdir -p "$home/.cargo/registry/index"; echo idx >"$home/.cargo/registry/index/keep"
blob "$library/Caches/JetBrains/IntelliJIdea2025.1/index"
# Deno keeps localStorage and Deno.openKv() databases inside its cache folder: they stay
mkdir -p "$library/Caches/deno/location_data/abc"; echo kv >"$library/Caches/deno/location_data/abc/kv.sqlite3"; echo ls >"$library/Caches/deno/location_data/abc/local_storage"
# a pin without the patch (.nvmrc "21.2") keeps the newest 21.2.x; a pin in package.json (volta, engines) counts too
for version in v21.2.0 v21.2.5 v21.7.0 v23.1.0 v23.4.0; do blob "$home/.nvm/versions/node/$version" 1024; done
mkdir -p "$home/Code/partial" "$home/Code/volta"; echo "21.2" >"$home/Code/partial/.nvmrc"
printf '{"dependencies":{"left-pad":"23.4.0"},"volta":{"node":"23.1.0"}}\n' >"$home/Code/volta/package.json"
# --deep: target counts only next to Cargo.toml or pom.xml
blob "$home/Code/rs/target/debug"; echo '[package]' >"$home/Code/rs/Cargo.toml"; blob "$home/Code/plain/target/data" 64
# --- 2.9 cleaners: Cargo git, old Cypress versions, expired provisioning profiles, npm and Gradle daemon logs, npx
blob "$home/.cargo/git/checkouts/repo-1/abc"; blob "$home/.cargo/git/db/repo-1"
blob "$library/Caches/Cypress/13.1.0/Cypress"; blob "$library/Caches/Cypress/13.6.2/Cypress" 64
PP="$library/MobileDevice/Provisioning Profiles"; mkdir -p "$PP"
prof(){ printf 'sig<?xml version="1.0"?><plist version="1.0"><dict><key>ExpirationDate</key><date>%s</date></dict></plist>sig' "$2" >"$PP/$1"; }
prof expired.mobileprovision 2020-01-01T00:00:00Z; prof valid.mobileprovision 2099-01-01T00:00:00Z; echo broken >"$PP/unreadable.mobileprovision"
mkdir -p "$home/.npm/_logs" "$home/.gradle/daemon/8.9"; echo old >"$home/.npm/_logs/old-debug-0.log"; old "$home/.npm/_logs/old-debug-0.log"; echo new >"$home/.npm/_logs/new-debug-0.log"
echo old >"$home/.gradle/daemon/8.9/daemon-1.out.log"; old "$home/.gradle/daemon/8.9/daemon-1.out.log"; echo keep >"$home/.gradle/daemon/8.9/registry.bin"; old "$home/.gradle/daemon/8.9/registry.bin"
blob "$home/.npm/_npx/abc/node_modules/x"
# --- 2.9.2 AI tools. Grok: the version ~/.grok/bin points at and a download in progress stay
mkdir -p "$home/.grok/downloads" "$home/.grok/bin"; for version in 1.0.89 1.0.92 1.0.93; do dd if=/dev/zero of="$home/.grok/downloads/grok-$version-macos-aarch64" bs=1024 count=2048 2>/dev/null; done
old "$home/.grok/downloads/grok-1.0.89-macos-aarch64" "$home/.grok/downloads/grok-1.0.92-macos-aarch64"; ln -s ../downloads/grok-1.0.92-macos-aarch64 "$home/.grok/bin/grok"
# Codex: a stale plugin backup next to the live plugin set, an unfinished state write, the catalog of an account unused for a month
blob "$home/.codex/.tmp/plugins/repo" 64; blob "$home/.codex/.tmp/plugins-backup-Ab12Cd/repo" 2048; old "$home/.codex/.tmp/plugins-backup-Ab12Cd"
echo '{}' >"$home/.codex/.codex-global-state.json"; dd if=/dev/zero of="$home/.codex/..codex-global-state.json.tmp-1784380121760-c8bf" bs=1024 count=1024 2>/dev/null; old "$home/.codex/..codex-global-state.json.tmp-1784380121760-c8bf"
# Claude Code: an unfinished ~/.claude.json write goes to the Trash; the file and its own backup stay
echo '{}' >"$home/.claude.json"; echo '{}' >"$home/.claude.json.backup"; echo '{' >"$home/.claude.json.tmp.97104.a6a79325df3f"; old "$home/.claude.json.tmp.97104.a6a79325df3f" "$home/.claude.json.backup"
mkdir -p "$home/.codex/cache/remote_plugin_catalog"
dd if=/dev/zero of="$home/.codex/cache/remote_plugin_catalog/old.json" bs=1024 count=2048 2>/dev/null; old "$home/.codex/cache/remote_plugin_catalog/old.json"; echo '{}' >"$home/.codex/cache/remote_plugin_catalog/fresh.json"
# Claude Code prunes its own plugin versions: none of them go
plugin="$home/.claude/plugins/cache/mkt/plug"; for version in 0.8.0 0.9.0 1.0.0 1.0.1; do blob "$plugin/$version" 1024; done
for version in 0.8.0 0.9.0 1.0.0; do echo 1700000000000 >"$plugin/$version/.orphaned_at"; done; old "$plugin/0.8.0" "$plugin/1.0.0"
printf '{"plugins":{"plug@mkt":[{"installPath":"%s"}]}}\n' "$plugin/0.8.0" >"$home/.claude/plugins/installed_plugins.json"
# edit backups: of a session with a transcript (stays), of a deleted one (goes), of a deleted one from today (stays)
mkdir -p "$home/.claude/projects/-Users-me-app"; echo '{}' >"$home/.claude/projects/-Users-me-app/aaaa-1111.jsonl"; echo '{}' >"$home/.claude/history.jsonl"
for session in aaaa-1111 bbbb-2222 cccc-3333; do blob "$home/.claude/file-history/$session" 1024; done; old "$home/.claude/file-history/aaaa-1111" "$home/.claude/file-history/bbbb-2222"
# editors: a workspace whose folder is gone (only on a pick), one whose folder is there, one on a disk that is not mounted
WS="$library/Application Support/Code/User/workspaceStorage"; mkdir -p "$WS/abc123" "$WS/def456" "$WS/ext789"
printf '{"folder":"file://%s/Code/gone%%20app"}\n' "$home" >"$WS/abc123/workspace.json"; dd if=/dev/zero of="$WS/abc123/state.vscdb" bs=1024 count=2048 2>/dev/null
printf '{"folder":"file://%s/Code/new"}\n' "$home" >"$WS/def456/workspace.json"; echo db >"$WS/def456/state.vscdb"
printf '{"folder":"file:///Volumes/Ext/proj"}\n' >"$WS/ext789/workspace.json"; echo db >"$WS/ext789/state.vscdb"
# ...and folders that only look gone: behind a symlink to an unmounted disk, in iCloud Drive while signed out
ln -s /Volumes/macup-no-such-disk/Projects "$home/Linked"; mkdir -p "$WS/lnk111" "$WS/icl222"
printf '{"folder":"file://%s/Linked/app"}\n' "$home" >"$WS/lnk111/workspace.json"; echo db >"$WS/lnk111/state.vscdb"
printf '{"folder":"file://%s/Library/Mobile%%20Documents/com~apple~CloudDocs/notes"}\n' "$home" >"$WS/icl222/workspace.json"; echo db >"$WS/icl222/state.vscdb"
