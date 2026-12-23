# shellcheck shell=bash
# shellcheck disable=SC2154  # SC2154: work, quick_skip, build_path and the helpers come from tests/run.sh
# Sourced by tests/run.sh: picking after a check, simulators, npm without node, App Store.
# --- picking after an interactive check
pick(){ # answer [confirm] → files deleted
  local home="$work/p"; tests/fixture.sh "$home"; (cd "$home" && find . -type f | sort) >"$work/pb"
  (sleep 2; printf '%s\n' "$1"; sleep 1; printf '%s\n' "${2:-}"; until_done "$work/po") | script -q /dev/null env HOME="$home" macup_run check --no-color --skip "$quick_skip" ${PL:+--lang $PL} >"$work/po" 2>&1
  (cd "$home" && find . -type f | sort) | comm -23 "$work/pb" - | grep -v -e 'Logs/macup/' -e 'Support/macup/'
}
num(){ tr -d '\r' <"$work/po" | grep -E "^ +[0-9]+ .*$1" | head -1 | awk '{print $1}'; }
[ -z "$(pick '')" ] && pass "pick: Enter deletes nothing" || fail "pick: Enter"
[ -z "$(pick 'zzz, 999')" ] && pass "pick: garbage deletes nothing" || fail "pick: garbage"
pick '' >/dev/null; n1=$(num 'Xcode DerivedData'); n2=$(num 'SwiftPM cache'); nt=$(num 'Trash')
[ "$(pick "$n1,$n2" | LC_ALL=C sort)" = "$(printf '%s\n' './Library/Caches/org.swift.swiftpm/repos/blob' './Library/Developer/Xcode/DerivedData/App-abc/blob' | LC_ALL=C sort)" ] && pass "pick: numbers delete exactly those" || fail "pick: numbers"
[ -z "$(pick "$nt" n)" ] && pass "pick: opt-in item needs a yes" || fail "pick: confirmation"
[ "$(pick "$nt" y)" = "./.Trash/thing/blob" ] && pass "pick: opt-in item after yes" || fail "pick: yes"
nw=$(num 'data of workspaces whose folder is gone')
[ -n "$nw" ] && [ "$(pick "$nw" y | LC_ALL=C sort)" = "$(printf '%s\n' './Library/Application Support/Code/User/workspaceStorage/abc123/state.vscdb' './Library/Application Support/Code/User/workspaceStorage/abc123/workspace.json' | LC_ALL=C sort)" ] \
  && [ -f "$work/p/.Trash/abc123/state.vscdb" ] && pass "pick: a gone workspace's data goes to the Trash; present, unmounted, symlinked and iCloud ones stay" || fail "pick: editor workspaces"
got=$(PL=uk pick 'безпечна')
[ "$(echo "$got" | LC_ALL=C sort)" = "$(LC_ALL=C sort <tests/expect-safe.txt)" ] && pass "pick: a level word in the interface language" || { fail "pick: localized level"; diff <(LC_ALL=C sort <tests/expect-safe.txt) <(echo "$got") | head; }

# --- simulators: only on pick, never a booted one; a fake xcrun records what macup asks for
home="$work/sim"; mkdir -p "$home/.local/bin" "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"
SD="$home/Library/Developer/CoreSimulator/Devices"
mkdir -p "$SD/AAAA-0001/data" "$SD/BBBB-0002/data/Containers" "$SD/CCCC-0003/data" "$SD/DDDD-0004/data"
dd if=/dev/zero of="$SD/BBBB-0002/data/Containers/app" bs=1024 count=103424 2>/dev/null   # heavy, recently used
echo x >"$SD/CCCC-0003/data/x"; find "$SD/CCCC-0003" -exec touch -t 202401010000 {} +    # unused for a long time
echo x >"$SD/DDDD-0004/data/x"                                                           # used today
cat >"$home/.local/bin/xcrun" <<'FAKE'
#!/bin/bash
case "$*" in
  "simctl list devices -j") [ -n "$FAKE_SIM_SILENT" ] && exit 124; echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"AAAA-0001","state":"Booted","name":"iPhone A"},{"udid":"CCCC-0003","state":"Shutdown","name":"iPhone C"}],"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"udid":"BBBB-0002","state":"Shutdown","name":"iPhone B"},{"udid":"DDDD-0004","state":"Shutdown","name":"iPhone D"}],"com.apple.CoreSimulator.SimRuntime.iOS-25-0":[]}}' ;;
  "simctl runtime list -j") [ -n "$FAKE_SIM_FAIL" ] && exit 1; echo '{"A1B2-0026":{"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-5","version":"26.5","sizeBytes":8000000000,"lastUsedAt":"2026-10-10T00:00:00Z","deletable":true},"A1B2-0027":{"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","version":"27.0","sizeBytes":7000000000,"deletable":true},"A1B2-0025":{"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-25-0","version":"25.0","sizeBytes":6000000000,"lastUsedAt":"2025-01-01T00:00:00Z","deletable":true}}' ;;
  simctl\ list*) ;;
  *) echo "$*" >>"$HOME/xcrun.log" ;;
esac
FAKE
chmod +x "$home/.local/bin/xcrun"; SO='clean.sim_runtimes,clean.sim_erase,clean.sim_unused'
fake_first "$home/.local/bin" xcrun HOME="$home" || return 1
env HOME="$home" macup_run clean --level aggressive --only "$SO" --no-color </dev/null >/dev/null 2>&1
[ ! -s "$home/xcrun.log" ] && pass "simulators: nothing without a pick, even at --level aggressive" || { fail "simulators touched without a pick"; cat "$home/xcrun.log"; }
(sleep 2; printf '1-20\n'; sleep 1; printf 'y\n'; until_done "$work/sim.out") | script -q /dev/null env HOME="$home" macup_run check --only "$SO" --no-color >"$work/sim.out" 2>&1
want=$(printf '%s\n' 'simctl runtime delete A1B2-0027' 'simctl runtime delete A1B2-0025' 'simctl erase BBBB-0002' 'simctl delete CCCC-0003' | sort)
[ "$(sort "$home/xcrun.log" 2>/dev/null)" = "$want" ] && pass "simulators: exactly the picked runtimes and devices; booted and recent ones stay" \
  || { fail "simulators"; echo "want:"; echo "$want"; echo "got:"; cat "$home/xcrun.log"; tr -d '\r' <"$work/sim.out" | grep -iE 'simulat|runtime' | head; }
# CoreSimulatorService slow to start: without the devices no runtime looks booted, so none is offered
env FAKE_SIM_SILENT=1 HOME="$home" macup_run check --only "$SO" --no-color </dev/null >"$work/sim-silent.out" 2>&1
grep -q 'simctl list devices: no answer in 60 seconds, skipped' "$work/sim-silent.out" && ! grep -qE 'Simulator runtime|Erase simulator|Simulators unused' "$work/sim-silent.out" \
  && pass "simulators: nothing offered when the devices list does not answer" || { fail "simulators offered without the devices list"; grep -iE 'simul|runtime|answer' "$work/sim-silent.out"; }
env FAKE_SIM_FAIL=1 HOME="$home" macup_run check --only "$SO" --no-color </dev/null >"$work/sim-silent.out" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Needs attention: nothing' "$work/sim-silent.out" && ! grep -qE 'Simulator runtime|Erase simulator|Simulators unused' "$work/sim-silent.out" && pass "simulators: nothing offered when the runtime list fails" || { fail "simulators offered without the runtime list"; grep -iE 'simul|runtime' "$work/sim-silent.out"; }

# --- unavailable simulators: the default set and Xcode's test clones (XCTestDevices), with their real size; never while Xcode runs
home="$work/unav"; mkdir -p "$home/.local/bin" "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"
U1=11111111-AAAA-4AAA-8AAA-111111111111; U2=22222222-BBBB-4BBB-8BBB-222222222222; XT="$home/Library/Developer/XCTestDevices"
for dir in "$home/Library/Developer/CoreSimulator/Devices/$U1" "$XT/$U2"; do mkdir -p "$dir/data"; dd if=/dev/zero of="$dir/data/x" bs=1024 count=3072 2>/dev/null; done
cat >"$home/.local/bin/xcrun" <<FAKE
#!/bin/bash
case "\$*" in
  "simctl list devices unavailable") [ -z "\$NODEFAULT" ] && echo "    iPhone A ($U1) (Shutdown) (unavailable, runtime profile not found)" ;;
  "simctl --set $XT list devices unavailable") echo "    Clone 2 of iPhone B ($U2) (Shutdown) (unavailable, runtime profile not found)" ;;
  simctl\ *list*) ;;
  *) echo "\$*" >>"\$HOME/xcrun.log" ;;
esac
FAKE
chmod +x "$home/.local/bin/xcrun"
fake_first "$home/.local/bin" xcrun HOME="$home" || return 1
env HOME="$home" macup_run check --only clean.sim_unavailable --no-color </dev/null >"$work/unav.out" 2>&1
grep -qE 'safe +6 MB +Unavailable simulators \(2\)' "$work/unav.out" && [ ! -s "$home/xcrun.log" ] && pass "unavailable simulators: check shows both sets with their size" || { fail "unavailable simulators: check"; grep -i simulat "$work/unav.out"; }
FAKE_RUNNING='/Applications/Xcode.app/Contents/MacOS/Xcode' env HOME="$home" macup_run clean --only clean.sim_unavailable --no-color </dev/null >"$work/unav.out" 2>&1
[ ! -s "$home/xcrun.log" ] && grep -q 'Unavailable simulators (2).*skipped' "$work/unav.out" && pass "unavailable simulators: skipped while Xcode is open" || fail "unavailable simulators deleted while Xcode is open"
env HOME="$home" macup_run clean --only clean.sim_unavailable --no-color </dev/null >"$work/unav.out" 2>&1
[ "$(cat "$home/xcrun.log" 2>/dev/null)" = "$(printf '%s\n' 'simctl delete unavailable' "simctl --set $XT delete unavailable")" ] && pass "unavailable simulators: both sets deleted" || { fail "unavailable simulators: delete"; cat "$home/xcrun.log"; }
rm -f "$home/xcrun.log"; env NODEFAULT=1 HOME="$home" macup_run clean --only clean.sim_unavailable --no-color </dev/null >"$work/unav.out" 2>&1
[ "$(cat "$home/xcrun.log" 2>/dev/null)" = "simctl --set $XT delete unavailable" ] && pass "unavailable simulators: only the set that has some" || { fail "unavailable simulators: only test clones"; cat "$home/xcrun.log"; }

# --- npm/npx on PATH without node (unlinked keg-only node@24): both steps say so instead of a false "up to date"
if ! PATH="$work/bin:/usr/bin:/bin" command -v node >/dev/null; then
  home="$work/nonode"; mkdir -p "$home/.local/bin" "$home/.agents" "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"; echo '{"skills":{}}' >"$home/.agents/.skill-lock.json"
  for tool in npm npx; do printf '#!/bin/bash\necho "%s $*" >>"$HOME/npm.log"\n' "$tool" >"$home/.local/bin/$tool"; chmod +x "$home/.local/bin/$tool"; done
  fake_first "$home/.local/bin" npm PATH="$work/bin:/usr/bin:/bin" HOME="$home" || return 1
  mkdir -p "$home/brew/opt/node@24/bin"; cp /usr/bin/true "$home/brew/opt/node@24/bin/node"
  env PATH="$work/bin:/usr/bin:/bin" HOME="$home" HOMEBREW_PREFIX="$home/brew" macup_run check --only update.npm,update.skills --no-color </dev/null >"$work/nonode.out" 2>&1
  grep -q 'npm globals: skipped, node is not on PATH — run: brew link --.* node' "$work/nonode.out" && grep -q 'Agent skills: skipped, node is not on PATH — run: brew link' "$work/nonode.out" \
    && ! grep -q 'up to date' "$work/nonode.out" && [ ! -e "$home/npm.log" ] && pass "no node: npm globals and agent skills skipped with a warning" \
    || { fail "no node"; grep -iE 'npm|skill' "$work/nonode.out"; cat "$home/npm.log" 2>/dev/null; }
else echo "SKIP no node: node is installed here"; fi

# --- App Store: the list comes first, then one app at a time with its own result; no password means nothing runs
# file fakes and MACUP_PATH=keep: macup would otherwise put /opt/homebrew/bin, with a real mas in it, first in PATH
home="$work/mas"; mkdir -p "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"; answering "$home/bin" mas; fakes "$home/bin" sudo
answer "$home" mas outdated "$(printf '        1  Foo          (1.0    -> 1.1)\n123456789  Bar Baz Pro  (2.10.3 -> 3.0)')"; echo 1 >"$home/.fake/mas/upgrade 123456789.rc"
mas_env=(HOME="$home" MACUP_PATH=keep PATH="$home/bin:$work/bin:/usr/bin:/bin")
fake_first "$home/bin" mas "${mas_env[@]}" || return 1
env "${mas_env[@]}" FAKE_SUDO_RC=0 macup_run update --only update.mas --no-color </dev/null >"$work/mas.out" 2>&1
grep -q '^      Bar Baz Pro (2.10.3 → 3.0)$' "$work/mas.out" && grep -q '✓ App Store: Foo (1.0 → 1.1)$' "$work/mas.out" \
  && grep -q '✗ App Store: updates not installed: Bar Baz Pro (2.10.3 → 3.0) — open the App Store' "$work/mas.out" \
  && [ "$(cat "$home/calls.log")" = "$(printf 'mas upgrade 1\nmas upgrade 123456789')" ] && pass "App Store: list, then each app with its result" \
  || { fail "App Store update"; grep 'App Store\|→' "$work/mas.out"; cat "$home/calls.log" 2>/dev/null; }
rm -f "$home/calls.log"; env "${mas_env[@]}" FAKE_SUDO_ASK_RC=1 macup_run update --only update.mas --no-color </dev/null >"$work/mas.out" 2>&1
grep -q 'updates not installed: 2 — they need your Mac password' "$work/mas.out" && [ ! -e "$home/calls.log" ] && pass "App Store: no password, mas never runs" \
  || { fail "App Store without a password"; grep 'App Store' "$work/mas.out"; }

# --- intended differences from 2.9 (docs/swift-port-plan.md, "Intended differences")
# without python3 (here: no Command Line Tools, so /usr/bin/python3 does not count) npm globals still run: macup reads npm's JSON itself
home="$work/nopy"; mkdir -p "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"; answering "$home/bin" npm node xcode-select
answer "$home" npm root "$home/node_modules"
answer "$home" xcode-select -p /nonexistent; answer "$home" npm outdated '{"aaa":{"current":"1.0.0","latest":"2.0.0"}}'
env HOME="$home" MACUP_PATH=keep PATH="$home/bin:$work/bin:/usr/bin:/bin" macup_run check --only update.npm --no-color </dev/null >"$work/nopy.out" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Summary' "$work/nopy.out" && grep -q 'npm globals: 1 outdated' "$work/nopy.out" \
  && pass "no python3: npm globals still run" || { fail "no python3"; cat "$work/nopy.out"; }
# a step run from the home folder that is stopped: its warning counts in the summary and --json (2.9 lost it in a subshell)
home="$work/skillslow"; mkdir -p "$home/.config/macup" "$home/.agents"; printf 'language = en\n' >"$home/.config/macup/config"; echo '{"skills":{}}' >"$home/.agents/.skill-lock.json"
answering "$home/bin" npx node; mkdir -p "$home/.fake/npx"; echo 30 >"$home/.fake/npx/-y.sleep"
env HOME="$home" MACUP_PATH=keep PATH="$home/bin:$work/bin:/usr/bin:/bin" MACUP_STEP_SECS=2 macup_run update --only update.skills --json </dev/null >"$work/skillslow.json" 2>/dev/null
stopped=$(jq "$work/skillslow.json" 'print(sum("stopped after" in line for line in data["needs_attention"]))' 2>/dev/null)
[ "$stopped" = 1 ] && pass "a stopped step run from the home folder: its warning counts" \
  || { fail "stopped step from the home folder ($stopped)"; cat "$work/skillslow.json"; }

