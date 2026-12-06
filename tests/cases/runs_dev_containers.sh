# shellcheck shell=bash
# shellcheck disable=SC2154,SC2088  # SC2154: work, quick_skip, build_path and the helpers come from tests/run.sh; SC2088: a literal ~ as users type it
# Sourced by tests/run.sh: exit status, --quiet, --json, hangs, lock, --deep, Full Disk Access, dev containers.
# --- exit status, --quiet, --json, a step that hangs, two runs at once
home="$work/rc"; mkdir -p "$home/.local/bin" "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"
# a fake Antigravity CLI: no CI machine has a real one in /opt/homebrew/bin, which macup puts first in PATH
agy(){ printf '#!/bin/bash\ncase "$1" in --version) echo 1.0 ;; update) %s ;; esac\n' "$1" >"$home/.local/bin/agy"; chmod +x "$home/.local/bin/agy"; }
agy 'exit 1'; env HOME="$home" macup_run update --only update.agy --no-color </dev/null >"$work/rc.out" 2>&1; rc=$?
[ $rc = 3 ] && grep -q '✗ Antigravity CLI: update failed' "$work/rc.out" && pass "a failed update step: exit status 3" || { fail "exit status of a failed step (rc=$rc)"; cat "$work/rc.out"; }
agy 'exit 0'; env HOME="$home" macup_run update --only update.agy --no-color --quiet </dev/null >"$work/rc.out" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Summary' "$work/rc.out" && grep -q 'Antigravity CLI' "$home"/Library/Logs/macup/*.md && ! grep -q '▸' "$work/rc.out" && pass "--quiet: only the summary, exit status 0" || { fail "--quiet (rc=$rc)"; cat "$work/rc.out"; }
report=$(ls -t "$home"/Library/Logs/macup/macup_*.md | head -1); grep -q '^## Command output$' "$report" && grep -qx '$ agy update' "$report" && [ -z "$(ls "$home"/Library/Logs/macup/*.log 2>/dev/null)" ] \
  && pass "one file per run: what the commands printed is at the end of the report, no .log" || { fail "command output in the report"; cat "$report"; }
env HOME="$home" macup_run check --only check.sizes --json </dev/null 2>/dev/null >"$work/rc.json"
python3 -c 'import json,sys; data=json.load(open(sys.argv[1])); assert data["mode"]=="check" and data["failed_steps"]==0 and isinstance(data["needs_attention"],list) and data["report"].endswith(".md") and data["log"]==data["report"]' "$work/rc.json" 2>/dev/null \
  && pass "--json: one valid JSON object" || { fail "--json"; cat "$work/rc.json"; }
agy 'sleep 60'; t0=$SECONDS
env HOME="$home" MACUP_STEP_SECS=2 macup_run update --only update.agy --no-color </dev/null >"$work/rc.out" 2>&1; rc=$?
[ $rc = 3 ] && [ $((SECONDS - t0)) -lt 40 ] && grep -q 'agy: stopped after' "$work/rc.out" && pass "a step that hangs is stopped" || { fail "hanging step (rc=$rc, $((SECONDS - t0))s)"; cat "$work/rc.out"; }
LK="$home/Library/Application Support/macup/lock"; mkdir -p "$LK"; echo $$ >"$LK/pid"
env HOME="$home" macup_run check --only check.sizes --no-color </dev/null >"$work/rc.out" 2>&1; rc=$?
[ $rc = 1 ] && grep -q 'already running' "$work/rc.out" && [ -d "$LK" ] && pass "a second run at the same time refuses to start" || { fail "lock (rc=$rc)"; cat "$work/rc.out"; }
true & wait $!; echo $! >"$LK/pid"   # a lock left by a run that was killed
env HOME="$home" macup_run check --only check.sizes --no-color </dev/null >"$work/rc.out" 2>&1; rc=$?
[ $rc = 0 ] && [ ! -e "$LK" ] && pass "a stale lock is taken over and removed" || { fail "stale lock (rc=$rc)"; cat "$work/rc.out"; }

# --- --deep: build folders only next to their build file; it also works with update (project_roots used to be undefined there)
home="$work/deep"; tests/fixture.sh "$home"
env HOME="$home" macup_run update --deep --only check.sizes --no-color </dev/null >"$work/deep.out" 2>&1
grep -q '~/Code/rs/target' "$work/deep.out" && ! grep -q 'Code/plain' "$work/deep.out" && ! grep -qE 'command not found|line [0-9]+:' "$work/deep.out" \
  && pass "--deep lists Rust target next to Cargo.toml, with update too" || { fail "--deep"; grep -iE 'artifact|Code/|not found' "$work/deep.out"; }

# --- the Trash cannot be read without Full Disk Access: said, not a silent 0 (root reads everything)
if [ "$(id -u)" != 0 ]; then
  home="$work/fda"; mkdir -p "$home/.Trash" "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"; chmod 000 "$home/.Trash"
  env HOME="$home" macup_run check --only check.sizes --no-color </dev/null >"$work/fda.out" 2>&1; chmod 700 "$home/.Trash"
  grep -q 'Trash: cannot be read' "$work/fda.out" && pass "unreadable Trash is said" || { fail "unreadable Trash"; cat "$work/fda.out"; }
fi

# --- dev containers (opt-in): only containers named by dev_container_prefixes whose app Spotlight cannot find; a fake mdfind knows FAKE_APPS
cat >"$work/bin/mdfind" <<'FAKE'
#!/bin/bash
id=$(printf '%s' "$*" | sed -n "s/.*== '\([^']*\)'.*/\1/p")
[ -n "$FAKE_NO_SPOTLIGHT" ] && exit 0
if [ "$1" = -attr ] && [ -n "$FAKE_SPOTLIGHT_ONCE" ]; then [ -e "$FAKE_SPOTLIGHT_ONCE" ] || exit 0; rm -f "$FAKE_SPOTLIGHT_ONCE"; fi   # Spotlight that answers the first time only
if [ "$1" = -attr ]; then for id in com.apple.finder $FAKE_APPS; do printf '/Applications/%s.app   kMDItemCFBundleIdentifier = %s\n' "$id" "$id"; done; exit 0; fi
case " com.apple.finder $FAKE_APPS " in *" $id "*) echo "/Applications/$id.app" ;; esac
FAKE
chmod +x "$work/bin/mdfind"
dch(){ # config → a fake home with containers: of a live app, its extension, gone ones, other names
  home="$work/dc"; rm -rf "$home"; mkdir -p "$home/.config/macup"; printf 'language = en\n%s\n' "$1" >"$home/.config/macup/config"
  for container in dev.acme.app dev.acme.app.share dev.acme.app-LoginHelper dev.acme.shots dev.acme.demo dev.acme.open dev.acmetool com.other.gone com.apple.Notes; do mkdir -p "$home/Library/Containers/$container/Data"; dd if=/dev/zero of="$home/Library/Containers/$container/Data/blob" bs=1024 count=64 2>/dev/null; echo m >"$home/Library/Containers/$container/.com.apple.containermanagerd.metadata.plist"; done
  mkdir -p "$home/Library/Containers/dev.acme.shell"; echo m >"$home/Library/Containers/dev.acme.shell/.com.apple.containermanagerd.metadata.plist"   # emptied before: macOS keeps the folder and the marker
  (cd "$home" && find . -type f | sort) >"$home.b"
}
dcgone(){ (cd "$work/dc" && find . -type f | sort) | comm -23 "$work/dc.b" - | grep -v 'macup/'; }
export FAKE_APPS='dev.acme.app'
dcrun(){ FAKE_OPEN="$work/dc/Library/Containers/dev.acme.open/Data/blob" env HOME="$work/dc" macup_run "$@" --no-color </dev/null >"$work/dc.out" 2>&1; }
dcpick(){ # answer confirm — an interactive check
  (sleep 2; printf '%s\n' "$1"; sleep 1; printf '%s\n' "$2" 2>/dev/null; until_done "$work/dc.out") | FAKE_OPEN="$work/dc/Library/Containers/dev.acme.open/Data/blob" script -q /dev/null env HOME="$work/dc" macup_run check --no-color --only clean.dev_containers >"$work/dc.out" 2>&1
}
prefixes='dev_container_prefixes = dev.acme, com.apple'
dch "$prefixes
enable = clean.dev_containers"; dcrun clean --level aggressive --only clean.dev_containers
[ -z "$(dcgone)" ] && pass "dev containers: never deleted without a pick, even when enabled" || { fail "dev containers: auto"; dcgone; }
dch "$prefixes"; dcrun check --only clean.dev_containers; rc=$?
[ $rc = 0 ] && grep -q 'Report: ' "$work/dc.out" && ! grep -q 'gone: ' "$work/dc.out" && pass "dev containers: unattended runs never read or offer containers" || { fail "dev containers: unattended"; cat "$work/dc.out"; }
dch "$prefixes"; dcpick '' ''; out=$(tr -d '\r' <"$work/dc.out")
echo "$out" | grep -q 'gone: dev.acme.shots (changed [0-9-]*).*only if you pick it' && echo "$out" | grep -q 'gone: dev.acme.demo' && echo "$out" | grep -q 'dev.acme.open: .*skipped' \
  && ! echo "$out" | grep -qE 'gone: (dev.acme.app|dev.acme.shell|dev.acmetool|com\.)' && [ -z "$(dcgone)" ] \
  && pass "dev containers: one pick-only item per gone container; live app, its extension, open ones, emptied ones, Apple's and other names are not offered" || { fail "dev containers: check"; echo "$out"; }
dch "$prefixes"; touch -t 202611030000 "$work/dc/Library/Containers/dev.acme.demo/Data/blob"; touch -t 202401010000 "$work/dc/Library/Containers/dev.acme.demo/Data" "$work/dc/Library/Containers/dev.acme.demo"; dcpick '' ''
tr -d '\r' <"$work/dc.out" | grep -q 'gone: dev.acme.demo (changed 2026-11-03)' && pass "dev containers: changed is the newest file inside, not the folder" || { fail "dev containers: changed date"; tr -d '\r' <"$work/dc.out" | grep 'dev.acme.demo'; }
dch "$prefixes"; dcpick '' ''; pick_number=$(tr -d '\r' <"$work/dc.out" | grep -E '^ +[0-9]+ .*gone: dev.acme.shots' | awk '{print $1}')
dch "$prefixes"; dcpick "$pick_number" y
[ "$(dcgone)" = "./Library/Containers/dev.acme.shots/Data/blob" ] && [ -f "$work/dc/.Trash/dev.acme.shots/Data/blob" ] && grep -q 'hold app data' "$work/dc.out" && pass "dev containers: a pick and a yes, after a warning about app data, move that container's contents to the Trash; the folder and the macOS marker stay" || { fail "dev containers: pick"; dcgone; tr -d '\r' <"$work/dc.out" | tail -20; }
if [ "$(id -u)" != 0 ]; then
  dch "$prefixes"; chmod 500 "$work/dc/Library/Containers/dev.acme.shots"; dcpick "$pick_number" y; chmod 700 "$work/dc/Library/Containers/dev.acme.shots"
  tr -d '\r' <"$work/dc.out" | grep -q 'dev.acme.shots.*failed' && ! grep -q 'dev.acme.shots.*cleaned\|dev.acme.shots.*freed' "$work/dc.out" && pass "dev containers: a move macOS refuses is a failure, not cleaned" || { fail "dev containers: refused removal"; tr -d '\r' <"$work/dc.out" | tail -15; }
fi
if [ "$(id -u)" != 0 ]; then
  dch "$prefixes"; chmod 000 "$work/dc/Library/Containers/dev.acme.shots"; dcpick '' ''; chmod 700 "$work/dc/Library/Containers/dev.acme.shots"
  grep -q 'dev.acme.shots: cannot be read' "$work/dc.out" && pass "dev containers: an unreadable container is said, not skipped silently" || { fail "dev containers: unreadable"; cat "$work/dc.out"; }
fi
dch "$prefixes"; mkdir -p "$work/dc/Library/Containers/dev.acme.o'q"; echo x >"$work/dc/Library/Containers/dev.acme.o'q/f"; dcpick '' ''
grep -q 'gone: dev.acme.shots' "$work/dc.out" && ! grep -q "o'q" "$work/dc.out" && pass "dev containers: a name that is not a bundle id is never offered" || { fail "dev containers: odd name"; cat "$work/dc.out"; }
dch ''; dcpick '' ''
grep -q 'Report: ' "$work/dc.out" && ! grep -q 'dev build' "$work/dc.out" && pass "dev containers: nothing without prefixes" || { fail "dev containers: no prefixes"; cat "$work/dc.out"; }
dch "$prefixes"; FAKE_NO_SPOTLIGHT=1 dcpick '' ''
grep -q 'Spotlight does not answer' "$work/dc.out" && ! grep -q 'gone: ' "$work/dc.out" && pass "dev containers: nothing offered when Spotlight is off" || { fail "dev containers: Spotlight off"; cat "$work/dc.out"; }
unset FAKE_APPS

# --- app containers (on, no setting): containers of apps that are gone, judged by every bundle id an installed app carries
infoplist(){ mkdir -p "$(dirname "$1")"; printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string></dict></plist>\n' "$2" >"$1"; }
ach(){ # config → a fake home: an app whose XPC service has an id of its own, a build Spotlight knows, containers of them and of gone apps
  home="$work/ac"; rm -rf "$home"; mkdir -p "$home/.config/macup"; printf 'language = en\n%s\n' "$1" >"$home/.config/macup/config"
  infoplist "$home/Apps/Chat.app/Contents/Info.plist" org.chat.app
  infoplist "$home/Apps/Chat.app/Contents/XPCServices/Calls.xpc/Contents/Info.plist" net.calls.video
  infoplist "$home/Apps/Chat.app/Contents/PlugIns/Share.appex/Contents/Info.plist" org.chat.app.share
  for container in org.chat.app net.calls.video org.chat.app.share ABCDE12345.org.chat.app.helper dev.live.app.qa com.gone.app com.gone.app.widget dev.acme.shots com.apple.Notes; do mkdir -p "$home/Library/Containers/$container/Data"; dd if=/dev/zero of="$home/Library/Containers/$container/Data/blob" bs=1024 count=64 2>/dev/null; echo m >"$home/Library/Containers/$container/.com.apple.containermanagerd.metadata.plist"; done
  mkdir -p "$home/Library/Containers/com.gone.shell" "$home/.Trash"; echo m >"$home/Library/Containers/com.gone.shell/.com.apple.containermanagerd.metadata.plist"   # a Trash it can list: Full Disk Access
  (cd "$home" && find . -type f | sort) >"$home.b"
}
acgone(){ (cd "$work/ac" && find . -type f | sort) | comm -23 "$work/ac.b" - | grep -v 'macup/'; }
acrun(){ env HOME="$work/ac" MACUP_APPS="$work/ac/Apps" macup_run "$@" --no-color </dev/null >"$work/ac.out" 2>&1; }
acpick(){ # answer confirm — an interactive check
  (sleep 2; printf '%s\n' "$1"; sleep 1; printf '%s\n' "$2" 2>/dev/null; until_done "$work/ac.out") | script -q /dev/null env HOME="$work/ac" MACUP_APPS="$work/ac/Apps" macup_run check --no-color --only clean.app_containers,clean.dev_containers >"$work/ac.out" 2>&1
}
export FAKE_APPS='dev.live.app'
ach ''; (sleep 1; until_done "$work/ac.out") | script -q /dev/null env HOME="$work/ac" MACUP_APPS="$work/ac/Apps" macup_run clean --level aggressive --no-color --only clean.app_containers >"$work/ac.out" 2>&1
[ -z "$(acgone)" ] && grep -q 'Report: ' "$work/ac.out" && ! grep -q 'containers of apps that are gone' "$work/ac.out" && pass "app containers: a clean in a terminal does not look for them and deletes none" || { fail "app containers: clean"; acgone; tr -d '\r' <"$work/ac.out" | tail -8; }
ach ''; acrun check --only clean.app_containers
grep -q 'Report: ' "$work/ac.out" && ! grep -q 'gone: ' "$work/ac.out" && pass "app containers: unattended runs never read or offer containers" || { fail "app containers: unattended"; cat "$work/ac.out"; }
ach ''; acpick '' ''; out=$(tr -d '\r' <"$work/ac.out")
echo "$out" | grep -q 'app that is gone: com.gone.app (changed [0-9-]*).*only if you pick it' && echo "$out" | grep -q 'app that is gone: com.gone.app.widget' && echo "$out" | grep -q 'app that is gone: dev.acme.shots' \
  && ! echo "$out" | grep -qE 'gone: (org.chat|net.calls|ABCDE|dev.live|com.apple|com.gone.shell)' && [ -z "$(acgone)" ] \
  && pass "app containers: offered without any setting; an installed app's own, its extension's, its XPC service's, a team-prefixed helper's, a Spotlight-found build's, Apple's and emptied ones are not" || { fail "app containers: check"; echo "$out"; }
ach 'dev_container_prefixes = dev.acme'; acpick '' ''; out=$(tr -d '\r' <"$work/ac.out")
echo "$out" | grep -q 'dev build whose app is gone: dev.acme.shots' && ! echo "$out" | grep -q 'app that is gone: dev.acme.shots' && pass "app containers: a container dev_container_prefixes names is offered once, as a dev build" || { fail "app containers: offered twice"; echo "$out"; }
ach ''; acpick '' ''; pick_number=$(tr -d '\r' <"$work/ac.out" | grep -E '^ +[0-9]+ .*gone: com.gone.app \(' | awk '{print $1}')
ach ''; acpick "$pick_number" y
[ "$(acgone)" = "./Library/Containers/com.gone.app/Data/blob" ] && [ -f "$work/ac/.Trash/com.gone.app/Data/blob" ] && grep -q 'hold app data' "$work/ac.out" && pass "app containers: a pick and a yes move that container's contents to the Trash; the folder and the macOS marker stay" || { fail "app containers: pick"; acgone; tr -d '\r' <"$work/ac.out" | tail -20; }
out=$(tr -d '\r' <"$work/ac.out"); moved=$(echo "$out" | sed -n 's/.*com\.gone\.app.*: moved \(.*\) to the Trash$/\1/p')
[ -n "$moved" ] && [ "$moved" != "0 KB" ] && echo "$out" | grep -qF "Moved to the Trash: $moved (freed when you empty it)" && ! echo "$out" | grep -q 'Freed: ' \
  && grep -qF -- "- **Moved to the Trash: $moved (freed when you empty it)**" "$work/ac/Library/Logs/macup/"macup_*.md && ! grep -q 'Freed: ' "$work/ac/Library/Logs/macup/"macup_*.md \
  && pass "app containers: after a pick that only moved to the Trash, the summary and the report say what went to the Trash, not \"Freed: 0 KB\"" || { fail "app containers: Trash in the summary"; echo "$out" | sed -n '/Summary/,$p'; }
ach ''; touch "$work/ac.once"; FAKE_SPOTLIGHT_ONCE="$work/ac.once" acpick "$pick_number" y
[ -z "$(acgone)" ] && grep -q 'com.gone.app: macup cannot tell right now which apps are installed, skipped' "$work/ac.out" && pass "app containers: a pick stays when macup cannot tell again which apps are installed, and says so" || { fail "app containers: recheck unknown"; acgone; tr -d '\r' <"$work/ac.out" | tail -12; }
ach ''; store="$work/ac/Store"
infoplist "$store/Linked.app/Contents/Info.plist" org.linked.app; infoplist "$store/Linked.app/Contents/XPCServices/Helper.xpc/Contents/Info.plist" net.linked.helper
infoplist "$store/Apps/Stored.app/Contents/Info.plist" org.stored.app; ln -s "$store/Linked.app" "$work/ac/Apps/Linked.app"; ln -s "$store/Apps" "$work/ac/Apps/Nix Apps"
for container in org.linked.app net.linked.helper org.stored.app; do mkdir -p "$work/ac/Library/Containers/$container/Data"; echo data >"$work/ac/Library/Containers/$container/Data/blob"; echo m >"$work/ac/Library/Containers/$container/.com.apple.containermanagerd.metadata.plist"; done
acpick '' ''; out=$(tr -d '\r' <"$work/ac.out")
echo "$out" | grep -q 'gone: com.gone.app (' && ! echo "$out" | grep -qE 'gone: (org.linked|net.linked|org.stored)' && pass "app containers: an app linked into an app folder, or in a linked folder of apps, counts as installed with its helpers" || { fail "app containers: linked apps"; echo "$out"; }
ach ''; FAKE_NO_SPOTLIGHT=1 acpick '' ''
grep -q 'Spotlight does not answer' "$work/ac.out" && ! grep -q 'gone: ' "$work/ac.out" && pass "app containers: nothing offered when Spotlight is off" || { fail "app containers: Spotlight off"; cat "$work/ac.out"; }
if [ "$(id -u)" != 0 ]; then
  ach ''; mkdir -p "$work/ac/Apps/Locked"; chmod 000 "$work/ac/Apps/Locked"; acpick '' ''; chmod 700 "$work/ac/Apps/Locked"
  grep -q 'an app folder could not be read' "$work/ac.out" && ! grep -q 'gone: ' "$work/ac.out" && pass "app containers: nothing offered while an app folder cannot be read" || { fail "app containers: unread apps"; cat "$work/ac.out"; }
  ach ''; chmod 000 "$work/ac/Library/Containers/com.gone.app/Data"; acpick '' ''; chmod 700 "$work/ac/Library/Containers/com.gone.app/Data"
  grep -q 'com.gone.app: cannot be read' "$work/ac.out" && ! grep -q 'gone: com.gone.app (' "$work/ac.out" && grep -q 'gone: com.gone.app.widget' "$work/ac.out" && pass "app containers: one whose data macOS keeps from the terminal is said, not offered" || { fail "app containers: protected data"; cat "$work/ac.out"; }
  # without Full Disk Access (the Trash cannot be listed) macOS 15 and older are not looked into at all
  ach ''; chmod 000 "$work/ac/.Trash"; acpick '' ''; chmod 700 "$work/ac/.Trash"
  if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then
    grep -q 'App containers: 3 may be left by apps that are gone' "$work/ac.out" && ! grep -q 'gone: ' "$work/ac.out" && pass "app containers: before macOS 26, without Full Disk Access, none is looked into and that is said" || { fail "app containers: before 26 without FDA"; cat "$work/ac.out"; }
  else
    grep -q 'gone: com.gone.app (' "$work/ac.out" && ! grep -q 'may be left by apps' "$work/ac.out" && pass "app containers: on macOS 26 and later they are listed without Full Disk Access" || { fail "app containers: 26 without FDA"; cat "$work/ac.out"; }
  fi
  # data macOS protects carries com.apple.macl; without Full Disk Access opening it would make macOS ask. A written macl stands
  # for a real one only on macOS 26 and later: on 15 the test's own folder becomes one macOS guards
  if [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] && ach '' && xattr -w com.apple.macl test "$work/ac/Library/Containers/com.gone.app/Data" 2>/dev/null; then
    chmod 000 "$work/ac/.Trash"; acpick '' ''; chmod 700 "$work/ac/.Trash"
    grep -q 'com.gone.app: cannot be read' "$work/ac.out" && ! grep -q 'gone: com.gone.app (' "$work/ac.out" && grep -q 'gone: com.gone.app.widget' "$work/ac.out" && pass "app containers: protected data is not opened without Full Disk Access: said, not offered" || { fail "app containers: protected without FDA"; cat "$work/ac.out"; }
    acpick '' ''
    grep -q 'gone: com.gone.app (' "$work/ac.out" && pass "app containers: with Full Disk Access protected data is offered" || { fail "app containers: protected with FDA"; cat "$work/ac.out"; }
  fi
fi
unset FAKE_APPS

