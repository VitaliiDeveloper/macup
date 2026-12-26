# shellcheck shell=bash
# shellcheck disable=SC2154  # work and the helpers come from tests/run.sh
# Sourced by tests/run.sh: --json --events, the lines another program reads while macup runs (docs/events.md).
# Every tool that would reach the network or the real Mac's state is a fake here: softwareupdate, curl, mas is absent.
EB="$work/evbin"; mkdir -p "$EB"; fakes "$EB" df diskutil tmutil brew
cat >"$EB/softwareupdate" <<'FAKE'
#!/bin/bash
echo $$ >"$HOME/su.started"
(trap '' TERM; exec sleep "${FAKE_SU_SLEEP:-0}") & echo $! >"$HOME/su.sleep"; wait   # a child that ignores SIGTERM
printf 'Software Update Tool\n\nFinding available software\nSoftware Update found the following new or updated software:\n'
printf '* Label: macOS Sequoia 15.1-24B83\n\tTitle: macOS Sequoia 15.1, Version: 15.1, Size: 6283533KiB, Recommended: YES, Action: restart, \n'
FAKE
# Apple's lookup knows com.example.known (2.0) and nothing else; the cask catalog cannot be downloaded
cat >"$EB/curl" <<'FAKE'
#!/bin/bash
echo "curl $*" >>"$HOME/calls.log"
[ -n "$FAKE_OFFLINE" ] && exit 6
case "$*" in
  *itunes.apple.com/lookup*bundleId=com.example.known*) echo '{"resultCount":1,"results":[{"bundleId":"com.example.known","version":"2.0"}]}' ;;
  *itunes.apple.com/lookup*) echo '{"resultCount":0,"results":[]}' ;;
  *) exit 6 ;;
esac
FAKE
cat >"$EB/pmset" <<'FAKE'
#!/bin/bash
[ "$*" = "-g batt" ] && printf "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t100%%; charged; 0:00 remaining present: true\n"
exit 0
FAKE
cat >"$EB/system_profiler" <<'FAKE'
#!/bin/bash
printf 'Power:\n\n    Battery Information:\n\n      Health Information:\n          Cycle Count: 212\n          Condition: Normal\n          Maximum Capacity: 91%%\n'
FAKE
cat >"$EB/memory_pressure" <<'FAKE'
#!/bin/bash
printf 'System-wide memory free percentage: 48%%\n'
FAKE
cat >"$EB/qlmanage" <<'FAKE'
#!/bin/bash
: >"$HOME/ql.started"; sleep "${FAKE_QL_SLEEP:-0}"
FAKE
chmod +x "$EB"/*

ev_home(){ # a fixture home with two App Store apps: one Apple's lookup knows, one it does not
  local home=$1 app; tests/fixture.sh "$home"
  for app in Known:com.example.known Unknown:com.example.unknown; do
    mkdir -p "$home/Applications/${app%:*}.app/Contents/_MASReceipt"
    printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleShortVersionString</key><string>1.0</string></dict></plist>' \
      "${app#*:}" >"$home/Applications/${app%:*}.app/Contents/Info.plist"
  done
  # a launch agent of an app that is gone: the only startup leftover, since /Library is the empty $work/evlib
  mkdir -p "$home/Library/LaunchAgents"
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>com.example.gone</string><key>ProgramArguments</key><array><string>/Applications/Gone.app/Contents/MacOS/Gone</string></array></dict></plist>' \
    >"$home/Library/LaunchAgents/com.example.gone.plist"
}
home="$work/ev"; ev_home "$home"
mkdir -p "$work/evlib"
ev_env=(HOME="$home" MACUP_PATH=keep MACUP_APPS="$home/Applications" PATH="$EB:$work/bin:/usr/bin:/bin:/usr/sbin:/sbin" MACUP_BY=app MACUP_SYSLIB="$work/evlib")
fake_first "$EB" softwareupdate "${ev_env[@]}" || return 1
fake_first "$EB" curl "${ev_env[@]}" || return 1
ev_only=check.system,check.disk,check.memory,check.battery,check.security,check.startup,check.macos_updates,check.crashes,update.mas,update.apps,clean.logs,clean.quicklook,clean.reports,clean.editors,clean.browsers,clean.app_caches,clean.trash,clean.orphan_agents,clean.orphan_data
# ev_lines FILE PYTHON: the events of a run as `lines` (one dict each), the python asserts on them
ev_lines(){ python3 -I -c "import json,sys; lines=[json.loads(line) for line in open(sys.argv[1]) if line.strip()]; $2" "$1"; }

# --- a check: one object per line, the parts in order, and the lines add up to the result
env "${ev_env[@]}" macup_run check --json --events --only "$ev_only" --skip check.time_machine </dev/null >"$work/ev.jsonl" 2>"$work/ev.err"; rc=$?
ev_lines "$work/ev.jsonl" '
start, last = lines[0], lines[-1]
assert last["schema"] == 1 and "storage" not in last
assert start["event"] == "start" and start["mode"] == "check" and start["version"] and len(start["date"]) == 16, start
assert start["parts"] == ["mac", "protection", "updates", "cleanup"], start
assert last["event"] == "result" and sum(line["event"] in ("result", "stopped", "refused") for line in lines) == 1
assert [(l["part"], l["state"]) for l in lines if l["event"] == "part"] == [(p, s) for p in start["parts"] for s in ("started", "done")]
current, health, updates, found, sources, not_compared, unseen = None, [], [], [], [], [], []
def own(line): return {k: v for k, v in line.items() if k != "event"}
for line in lines[1:-1]:
    event = line["event"]
    if event == "part":
        current = line["part"] if line["state"] == "started" else None
        if line["state"] == "done":
            sources += line.get("sources", []); not_compared += line.get("not_compared", []); unseen += line.get("unseen", [])
            assert ("sources" in line) == (line["part"] == "updates") and ("unseen" in line) == (line["part"] in ("protection", "cleanup")), line
    elif event == "health": assert line["part"] == current, line; health.append(own(line))
    elif event == "update": assert current == "updates", line; updates.append(own(line))
    elif event == "measuring": assert current == "cleanup" and set(line) == {"event", "task", "name"}, line
    elif event == "found": assert current == "cleanup", line; found.append(own(line))
    else: raise AssertionError(line)
result = last
assert health == result["health"] and updates == result["updates"]["items"] and found == result["cleanable"], "the events are the result"
assert sources == result["updates"]["sources"] and not_compared == result["updates"]["not_compared"] and unseen == result["unseen"] == []
ids = [h["id"] for h in health]
assert ids == ["uptime", "disk", "disk_health", "memory", "battery", "crashes", "filevault", "firewall", "sip", "gatekeeper", "auto_updates", "startup_orphans"], ids
byid = {h["id"]: h for h in health}
assert byid["disk"]["free_kb"] == 200000000 and byid["disk"]["total_kb"] == 500000000 and byid["disk"]["state"] == "ok"
assert byid["memory"]["free_pct"] == 48 and byid["battery"]["max_pct"] == 91 and byid["battery"]["cycles"] == 212 and byid["disk_health"]["smart"] == "Verified"
assert byid["crashes"]["names"] == [] and isinstance(byid["uptime"]["days"], int)
assert byid["startup_orphans"]["state"] == "warn" and byid["startup_orphans"]["names"] == ["Example"], byid["startup_orphans"]
assert all(h["state"] in ("ok", "warn", "fail", "unknown") for h in health)
assert {s["source"]: s["state"] for s in sources} == {"macos": "ok", "app_store": "ok", "app": "offline"}, sources
assert [s["source"] for s in sources] == ["macos", "app_store", "app"]
assert not_compared == ["Unknown"], not_compared
known = [u for u in updates if u["source"] == "app_store"]
assert known == [{"source": "app_store", "name": "Known", "from": "1.0", "to": "2.0", "path": known[0]["path"]}] and known[0]["path"].endswith("/Applications/Known.app"), updates
assert [u["name"] for u in updates if u["source"] == "macos"] == ["macOS Sequoia 15.1"]
assert found and all(set(f) >= {"key", "task", "level", "kb", "opt_in", "in_clean", "hidden", "busy", "action", "name", "text"} for f in found)
assert any(f["task"] == "clean.editors" and f["name"] for f in found) and all(f["name"] == "" for f in found if f["task"] in ("clean.logs", "clean.trash", "clean.quicklook"))
assert result["needs_attention"] and all(isinstance(text, str) for text in result["needs_attention"]) and "log" in result
' && [ $rc = 0 ] && pass "--events: a check is told line by line, and the lines add up to the result" || { fail "--events check (rc=$rc)"; head -c 3000 "$work/ev.jsonl"; cat "$work/ev.err"; }
grep -qE 'itunes\.apple\.com/lookup\?bundleId=com\.example\.known&country=[a-z]{2}$' "$home/calls.log" && pass "--events without mas: App Store versions from Apple's lookup, in the Mac's store" || fail "no lookup: $(cat "$home/calls.log")"

# --- offline: the first unanswered lookup ends it, instead of waiting out the time limit for every app
rm -f "$home/calls.log"; env "${ev_env[@]}" FAKE_OFFLINE=1 macup_run check --json --events --only update.mas </dev/null >"$work/ev-offline.jsonl" 2>/dev/null
ev_lines "$work/ev-offline.jsonl" '
result = lines[-1]
assert sum(line["event"] in ("result", "stopped", "refused") for line in lines) == 1
assert result["event"] == "result", result
assert {s["source"]: s["state"] for s in result["updates"]["sources"]} == {"macos": "off", "app_store": "offline", "app": "off"}, result["updates"]
assert result["updates"]["not_compared"] == [] and result["updates"]["items"] == [], result["updates"]
' && [ "$(grep -c itunes "$home/calls.log")" = 1 ] && pass "--events offline: App Store is offline after one lookup" || { fail "--events offline"; cat "$home/calls.log"; tail -c 800 "$work/ev-offline.jsonl"; }

# --- without --events the output is what it was: one object, no new fields
rm -f "$home/calls.log"; env "${ev_env[@]}" macup_run check --json --only "$ev_only" --skip check.time_machine </dev/null >"$work/ev-plain.json" 2>/dev/null
ev_lines "$work/ev-plain.json" '
assert len(lines) == 1; data = lines[0]
assert data["schema"] == 1 and "storage" not in data
assert not {"event", "health", "updates", "unseen"} & set(data), sorted(data)
assert data["cleanable"] and all("name" not in entry for entry in data["cleanable"])
' && ! grep -qs 'itunes' "$home/calls.log" && pass "plain --json: no event lines and no new fields" || { fail "plain --json changed"; head -c 600 "$work/ev-plain.json"; }

# --- a clean: each item as it starts and ends, then the result
ev_key(){ ev_lines "$work/ev.jsonl" "print([l[\"key\"] for l in lines if l[\"event\"] == \"found\" and l[\"task\"] == \"$1\"][0])"; }
ql=$(ev_key clean.quicklook); trash=$(ev_key clean.trash)
env "${ev_env[@]}" macup_run clean --pick "$ql,$trash,clean.nope:1" --only "${ql%:*},${trash%:*}" --json --events </dev/null >"$work/ev-clean.jsonl" 2>/dev/null; rc=$?
ev_lines "$work/ev-clean.jsonl" "
start, last = lines[0], lines[-1]
assert start['event'] == 'start' and start['mode'] == 'clean' and start['parts'] == ['cleanup'], start
assert not [l for l in lines if l['event'] in ('measuring', 'found', 'health', 'update')]
items = [(l['key'], l['state']) for l in lines if l['event'] == 'item']
assert items == [('$ql', 'started'), ('$ql', 'done'), ('$trash', 'started'), ('$trash', 'done'), ('clean.nope:1', 'done')], items
done = [{k: v for k, v in l.items() if k not in ('event', 'state')} for l in lines if l['event'] == 'item' and l['state'] == 'done']
assert last['event'] == 'result' and last['outcomes'] == done, (last['outcomes'], done)
emptied = done[1]
assert emptied['result'] == 'cleaned' and emptied['action'] == 'delete' and emptied['kb'] > 5000 and last['freed_kb'] >= emptied['kb'], emptied
assert done[2] == {'key': 'clean.nope:1', 'result': 'gone', 'kb': 0}, done[2]
" && [ $rc = 3 ] && [ ! -e "$home/.Trash/thing" ] && pass "--events: a clean says each item as it starts and what became of it" || { fail "--events clean (rc=$rc)"; cat "$work/ev-clean.jsonl"; }
tail -1 "$home/Library/Application Support/macup/history.csv" | grep -qE '^[0-9-]+ [0-9:]+,clean,.*,app,.*/macup_[0-9_-]+\.md$' && env "${ev_env[@]}" macup_run history --json >"$work/ev-hist.json" 2>/dev/null \
  && ev_lines "$work/ev-hist.json" 'run = lines[0]["runs"][-1]; assert run["by"] == "app" and run["mode"] == "clean" and run["report"].endswith(".md") and run["trashed_kb"] == 0, run' \
  && pass "history: who started the run (MACUP_BY), what went to the Trash and the report" || { fail "history with by and report"; tail -2 "$home/Library/Application Support/macup/history.csv"; }

# --- why an item stayed: macOS refused a removal (not_allowed, with what rm said), or its app is open
logs=$(ev_key clean.logs); code=$(ev_lines "$work/ev.jsonl" 'print([l["key"] for l in lines if l["event"] == "found" and l["name"] == "Visual Studio Code"][0])')
chmod 555 "$home/Library/Logs/SomeApp"
env "${ev_env[@]}" FAKE_RUNNING="/Applications/Visual Studio Code.app/Contents/MacOS/Electron" macup_run clean --pick "$logs,$code" --only "${logs%:*},${code%:*}" --json --events </dev/null >"$work/ev-why.jsonl" 2>/dev/null; rc=$?
chmod 755 "$home/Library/Logs/SomeApp"
ev_lines "$work/ev-why.jsonl" "
done = {l['key']: {k: v for k, v in l.items() if k not in ('event', 'state')} for l in lines if l['event'] == 'item' and l['state'] == 'done'}
logs, code = done['$logs'], done['$code']
assert logs['result'] == 'failed' and logs['reason'] == 'not_allowed' and logs['action'] == 'delete', logs
assert 'Permission denied' in logs['detail'] and 'old.log' in logs['detail'] and not logs['detail'].startswith('\$'), logs
assert code == {'key': '$code', 'result': 'skipped', 'kb': 0, 'action': 'delete', 'reason': 'open'}, code
assert lines[-1]['event'] == 'result' and {o['key']: o for o in lines[-1]['outcomes']} == done, lines[-1]['outcomes']
" && [ $rc = 3 ] && [ -e "$home/Library/Logs/SomeApp/old.log" ] && pass "--events: why an item stayed: not_allowed with what rm said, or open" || { fail "--events reason and detail (rc=$rc)"; cat "$work/ev-why.jsonl"; }

# --- SIGTERM: the item that is going is finished and said, then the run stops with what became of everything so far
home="$work/evstop"; ev_home "$home"; ev_env[0]="HOME=$home"; ev_env[2]="MACUP_APPS=$home/Applications"
env "${ev_env[@]}" macup_run check --json --only clean.quicklook,clean.trash </dev/null >"$work/evstop.json" 2>/dev/null
ql=$(ev_lines "$work/evstop.json" 'print([c["key"] for c in lines[0]["cleanable"] if c["task"] == "clean.quicklook"][0])')
trash=$(ev_lines "$work/evstop.json" 'print([c["key"] for c in lines[0]["cleanable"] if c["task"] == "clean.trash"][0])')
env "${ev_env[@]}" FAKE_QL_SLEEP=3 macup_run clean --pick "$ql,$trash" --only "${ql%:*},${trash%:*}" --json --events </dev/null >"$work/evstop.jsonl" 2>/dev/null & pid=$!
# shellcheck disable=SC2034  # waits, counts nothing
for tries in $(seq 1 1200); do [ -e "$home/ql.started" ] && break; kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
holder=$(cat "$home/Library/Application Support/macup/lock/run" 2>/dev/null)
kill -TERM "$pid" 2>/dev/null; wait "$pid"; rc=$?
ev_lines "$work/evstop.jsonl" "
last = lines[-1]
assert [(l['key'], l['state']) for l in lines if l['event'] == 'item'] == [('$ql', 'started'), ('$ql', 'done')]
assert last['event'] == 'stopped' and isinstance(last['free_kb'], int) and [o['key'] for o in last['outcomes']] == ['$ql'] and last['outcomes'][0]['result'] == 'cleaned', last
assert sum(l['event'] in ('result', 'stopped', 'refused') for l in lines) == 1
" && [ $rc = 130 ] && [ -e "$home/.Trash/thing/blob" ] && [ ! -e "$home/Library/Application Support/macup/lock" ] \
  && pass "--events and SIGTERM: the going item ends, stopped lists it, nothing after it is taken, 130" || { fail "--events SIGTERM in a clean (rc=$rc)"; cat "$work/evstop.jsonl"; }
echo "$holder" | grep -qx 'mode=clean' && echo "$holder" | grep -qx 'by=app' && echo "$holder" | grep -qE '^started=[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$' \
  && pass "the lock says what holds it: mode, who and since when" || fail "lock/run: $holder"
# a check changes nothing, so the tool that is running is stopped at once instead of being waited for
rm -f "$home/su.started" "$home/su.sleep"
env "${ev_env[@]}" FAKE_SU_SLEEP=60 macup_run check --json --events --only check.macos_updates </dev/null >"$work/evstop2.jsonl" 2>/dev/null & pid=$!
# shellcheck disable=SC2034  # waits, counts nothing
for tries in $(seq 1 100); do [ -s "$home/su.sleep" ] && break; sleep 0.1; done
began=$SECONDS; kill -TERM "$pid" 2>/dev/null; wait "$pid"; rc=$?; took=$((SECONDS - began))
ev_lines "$work/evstop2.jsonl" "assert sum(line['event'] in ('result', 'stopped', 'refused') for line in lines) == 1; assert lines[0]['event'] == 'start' and lines[-1]['event'] == 'stopped' and lines[-1]['outcomes'] == [], lines[-1]" && [ $rc = 130 ] \
  && [ "$took" -lt 15 ] && ! /bin/kill -0 "$(cat "$home/su.started")" 2>/dev/null && ! /bin/kill -0 "$(cat "$home/su.sleep")" 2>/dev/null \
  && pass "--events and SIGTERM in a check: the running tool is stopped at once, a child that ignores SIGTERM too, stopped, 130" \
  || { fail "--events SIGTERM in a check (rc=$rc, took ${took}s)"; cat "$work/evstop2.jsonl"; /bin/kill -9 "$(cat "$home/su.sleep")" 2>/dev/null; }

LK="$home/Library/Application Support/macup/lock"
[ ! -e "$LK" ] && env "${ev_env[@]}" macup_run check --json --events --only clean.trash </dev/null >"$work/retry.jsonl" \
  && ev_lines "$work/retry.jsonl" "assert lines[-1]['event'] == 'result'" && [ ! -e "$LK" ] \
  && pass "check after SIGTERM can take and release the lock" || fail "check after SIGTERM"

# --- a run that never began says why in one line
# the holder lives until the test removes its file, however slow the runs below are
touch "$work/evhold"; (while [ -e "$work/evhold" ]; do sleep 0.2; done) & holder_pid=$!
mkdir -p "$LK"; echo "$holder_pid" >"$LK/pid"; printf 'mode=clean\nby=terminal\nstarted=2026-12-03 14:02\n' >"$LK/run"
env "${ev_env[@]}" macup_run check --json --events </dev/null >"$work/evbusy.jsonl" 2>/dev/null; rc=$?
ev_lines "$work/evbusy.jsonl" "assert len(lines) == 1 and lines[0]['event'] == 'refused' and lines[0]['code'] == 'busy' and lines[0]['message'] and lines[0]['run'] == {'pid': $holder_pid, 'mode': 'clean', 'by': 'terminal', 'started': '2026-12-03 14:02'}, lines" \
  && [ $rc = 1 ] && pass "--events: busy, with the run that holds the lock" || { fail "--events busy (rc=$rc)"; cat "$work/evbusy.jsonl"; }
rm -f "$LK/run"; env "${ev_env[@]}" macup_run check --json --events </dev/null >"$work/evbusy.jsonl" 2>/dev/null; rc=$?
ev_lines "$work/evbusy.jsonl" "assert lines[0]['code'] == 'busy' and lines[0]['run'] == {'pid': $holder_pid, 'mode': '', 'by': '', 'started': ''}, lines" && [ $rc = 1 ] \
  && pass "--events: busy with an older macup, which says nothing of its run" || { fail "--events busy, older (rc=$rc)"; cat "$work/evbusy.jsonl"; }
rm -f "$work/evhold"; wait "$holder_pid" 2>/dev/null; rm -rf "$LK"
env "${ev_env[@]}" macup_run check --json --events --only chek.disk </dev/null >"$work/evunk.jsonl" 2>/dev/null; rc=$?
ev_lines "$work/evunk.jsonl" "assert len(lines) == 1 and lines[0]['event'] == 'refused' and lines[0]['code'] == 'unknown_task' and 'chek.disk' in lines[0]['message'] and 'run' not in lines[0], lines" && [ $rc = 2 ] \
  && pass "--events: an unknown task, 2" || { fail "--events unknown task (rc=$rc)"; cat "$work/evunk.jsonl"; }
env "${ev_env[@]}" TMPDIR="$work/no-such-folder" macup_run check --json --events --only check.system </dev/null >"$work/evtmp.jsonl" 2>/dev/null; rc=$?
ev_lines "$work/evtmp.jsonl" "assert len(lines) == 1 and lines[0]['event'] == 'refused' and lines[0]['code'] == 'no_temp' and lines[0]['message'], lines" && [ $rc = 1 ] && [ ! -e "$LK" ] \
  && pass "--events: no temporary file, 1, the lock let go" || { fail "--events no_temp (rc=$rc)"; cat "$work/evtmp.jsonl"; }

# Pick a real key once, then retry it after the only matching workspace has moved.
fakes "$EB" ps
workspace="$home/Library/Application Support/Code/User/workspaceStorage/abc123"
only=clean.editor_workspaces,clean.trash
env "${ev_env[@]}" macup_run check --only "$only" --json --events </dev/null >"$work/workspace.jsonl" || { fail "workspace check"; return 1; }
key=$(ev_lines "$work/workspace.jsonl" '
assert sum(line["event"] in ("result", "stopped", "refused") for line in lines) == 1
found = [line for line in lines if line["event"] == "found"]
assert sorted(item["task"] for item in found) == ["clean.editor_workspaces", "clean.trash"], found
assert lines[-1]["event"] == "result" and lines[-1]["cleanable"] == [{field: value for field, value in item.items() if field != "event"} for item in found]
print(next(item["key"] for item in found if item["task"] == "clean.editor_workspaces"))
') || { fail "workspace key"; return 1; }
env "${ev_env[@]}" macup_run clean --only "$only" --pick "$key" --json --events </dev/null >"$work/workspace-clean.jsonl" &&
  env "${ev_env[@]}" macup_run history --json </dev/null >"$work/workspace-history.json" &&
  python3 -I - "$work/workspace-clean.jsonl" "$work/workspace-history.json" "$key" <<'PYTHON' &&
import json, sys
lines = [json.loads(line) for line in open(sys.argv[1])]
key = sys.argv[3]
result = lines[-1]
assert sum(line['event'] in ('result', 'stopped', 'refused') for line in lines) == 1
assert result['schema'] == 1 and result['event'] == 'result'
assert [(line['key'], line['state']) for line in lines if line['event'] == 'item'] == [(key, 'started'), (key, 'done')]
item, = result['outcomes']
assert item['key'] == key and item['result'] == 'cleaned' and item['action'] == 'trash', item
assert result['freed_kb'] == 0 and result['trashed_kb'] == item['kb'] > 0, result
history = json.load(open(sys.argv[2]))
run = history['runs'][-1]
assert history['schema'] == 1 and run['by'] == 'app' and run['mode'] == 'clean', run
assert run['freed_kb'] == 0 and run['trashed_kb'] == item['kb'], run
PYTHON
  [ ! -e "$workspace" ] && [ -f "$home/.Trash/abc123/state.vscdb" ] && [ -f "$home/.Trash/thing/blob" ] \
  && pass "picked workspace: only Trash grows, history matches, the unpicked control stays" || { fail "picked workspace"; cat "$work/workspace-clean.jsonl"; }
env "${ev_env[@]}" macup_run clean --only "$only" --pick "$key" --json --events </dev/null >"$work/workspace-gone.jsonl"; rc=$?
ev_lines "$work/workspace-gone.jsonl" "
result = lines[-1]
assert sum(line['event'] in ('result', 'stopped', 'refused') for line in lines) == 1
assert result['event'] == 'result' and result['freed_kb'] == result['trashed_kb'] == 0
assert result['outcomes'] == [{'key': '$key', 'result': 'gone', 'kb': 0}], result
" && [ "$rc" = 3 ] && [ -f "$home/.Trash/thing/blob" ] && [ -f "$home/.Trash/abc123/state.vscdb" ] \
  && pass "repeated pick: gone, exit 3, nothing else moved" || { fail "repeated pick (rc=$rc)"; cat "$work/workspace-gone.jsonl"; }
