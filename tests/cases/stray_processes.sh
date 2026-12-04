# shellcheck shell=bash
# shellcheck disable=SC2154  # SC2154: work and the helpers come from tests/run.sh
# Sourced by tests/run.sh: programs left running (clean.stray_processes) and Claude Code sessions open in the Claude app
# (check.memory). The fake ps gives a process table taken from a real Mac, whose offered pids are above 99999, which no Mac
# gives out: a pick stops nothing real. The stopping is tested on processes this file starts in their own session, and
# those runs see only them (FAKE_PS_ROOTS).
home="$work/strays"; mkdir -p "$home/.config/macup" "$home/.fake"; printf 'language = en\n' >"$home/.config/macup/config"
me=$(id -u); started='Wed Nov 25 20:04:15 2026'
cat >"$home/.fake/ps" <<EOF
1 0 0 19472 02-19:28:17 ?? $started /sbin/launchd
820 1 $me 32464 02-19:27:44 ?? $started /Applications/Translatium.app/Contents/MacOS/Translatium
9712 1 $me 481104 02-19:00:18 ?? $started /Applications/Claude.app/Contents/MacOS/Claude
20396 9712 $me 1000 02-01:49:02 ?? $started /Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose
20397 20396 $me 100000 02-01:49:02 ?? $started /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose --input-format stream-json
20500 20397 $me 50000 02-01:40:00 ?? $started node /Users/me/.npm/_npx/6583fba12287d067/node_modules/.bin/mcp-pdf-server --stdio
23771 9712 $me 150000 05:00:00 ?? $started /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose
27374 1 $me 240 02-18:12:00 ?? $started /usr/bin/ssh-agent -l
27375 1 $me 240 02-18:12:00 ?? $started /usr/local/bin/launchd-job
106900 1 $me 240 02-18:12:00 ?? $started /usr/local/bin/system-daemon-as-me
193156 1 $me 1000 01-18:19:09 ?? $started script -q /dev/null env HOME=/var/folders/xx/T/macup-diff.geitFK/home MACUP_LANG=en tests/macup_run tasks
193160 193156 $me 704 01-18:19:09 ttys002 $started /bin/bash /Users/me/macup/macup tasks
172311 193160 $me 336 01-18:08:48 ttys002 $started /bin/bash /Users/me/macup/macup tasks
172313 172311 $me 320 01-18:08:48 ttys002 $started /bin/bash /Users/me/macup/macup tasks
5000 1 $me 2000 20:00 ?? $started /usr/local/bin/node server.js
5300 1 $me 9000 02-00:00:00 ttys009 $started /opt/homebrew/bin/python3 watcher.py
5301 777 $me 1000 02-00:00:00 ttys009 $started -zsh
105400 1 $me 40000 01-00:00:00 ?? $started /opt/homebrew/bin/node /Users/me/.npm/_npx/abc/node_modules/.bin/mcp-server-git --stdio
106000 1 $me 1000 03-00:00:00 ?? $started /bin/sh /opt/homebrew/opt/mysql/bin/mysqld_safe --datadir=/opt/homebrew/var/mysql
106001 106000 $me 400000 03-00:00:00 ?? $started /opt/homebrew/opt/mysql/bin/mysqld --basedir=/opt/homebrew/opt/mysql
106100 1 $me 1000 03-00:00:00 ?? $started /bin/bash /Users/me/bin/start-db.sh
106101 106100 $me 400000 03-00:00:00 ?? $started /opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16
106200 1 $me 1000 03-00:00:00 ?? $started /bin/bash /Users/me/bin/open-app.sh
106201 106200 $me 1000 03-00:00:00 ?? $started /Applications/Foo.app/Contents/MacOS/Foo
106300 1 $me 1000 03-00:00:00 ?? $started /bin/bash /Users/me/bin/as-root.sh
106301 106300 0 1000 03-00:00:00 ?? $started sudo /usr/local/bin/thing
EOF
printf '27374\t0\tcom.openssh.ssh-agent\n-\t0\tcom.example.idle\n' >"$home/.fake/launchctl-list"
printf '\t\t   27375      - \tcom.example.job\n\t\t       0      0 \tcom.example.idle\n' >"$home/.fake/launchctl-gui"
printf '\t\t  106900      - \tcom.example.daemon\n' >"$home/.fake/launchctl-system"
fake_first "$work/bin" ps HOME="$home" || return 1
env HOME="$home" macup_run check --only check.memory,clean.stray_processes --no-color </dev/null >"$work/strays.out" 2>&1
listed=$(tr -d '\r' <"$work/strays.out" | grep -E '^ +[0-9]+  ' | sed 's/  */ /g')
[ "$listed" = "$(printf '%s\n' " 1 aggressive script · left running for 1 d (2 MB of memory) (only if you pick it)" " 2 aggressive mcp-server-git · left running for 1 d (41 MB of memory) (only if you pick it)")" ] \
  && grep -q 'Programs left running after what started them quit — found 2' "$work/strays.out" && grep -q 'It started 3 more processes, which stop with it: macup$' "$work/strays.out" \
  && pass "left running: a test run and an MCP server whose tool quit; not apps, launchd's jobs (list, gui and system domains), ssh-agent, mysqld_safe, a script that started a database, an app or a root process, a young one, one in an open terminal" \
  || { fail "left running"; cat "$work/strays.out"; }
grep -q 'Claude Code sessions open in the Claude app for a day or more: 1, 154 MB of memory$' "$work/strays.out" && grep -q '/ · 2 d · 154 MB$' "$work/strays.out" \
  && pass "Claude sessions: one open for two days (with what it started), not one open for five hours" || { fail "Claude sessions"; cat "$work/strays.out"; }
env HOME="$home" macup_run check --only clean.stray_processes --json </dev/null >"$work/strays.json" 2>/dev/null
jq "$work/strays.json" 'found=[item for item in data["cleanable"] if item["task"]=="clean.stray_processes"]; assert len(found)==2 and all(item["kb"]==0 and item["opt_in"] and not item["in_clean"] for item in found), found' \
  && pass "--json: listed with a key, nothing on disk, never in a plain clean" || { fail "--json"; cat "$work/strays.json"; }
mv "$home/.fake/launchctl-list" "$home/.fake/launchctl-list.off"; printf '#!/bin/bash\nexit 1\n' >"$home/launchctl"; chmod +x "$home/launchctl"
env HOME="$home" PATH="$home:$PATH" macup_run check --only clean.stray_processes --no-color </dev/null >"$work/strays.nolaunchd" 2>&1; rc=$?
mv "$home/.fake/launchctl-list.off" "$home/.fake/launchctl-list"; rm "$home/launchctl"
[ $rc = 0 ] && grep -q 'Needs attention: nothing' "$work/strays.nolaunchd" && ! grep -q 'left running for' "$work/strays.nolaunchd" && pass "left running: none listed when launchctl cannot say which programs are its jobs" || { fail "launchctl failed"; cat "$work/strays.nolaunchd"; }
env HOME="$home" FAKE_NO_GUI=1 macup_run check --only clean.stray_processes --no-color </dev/null >"$work/strays.nogui" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Needs attention: nothing' "$work/strays.nogui" && ! grep -q 'left running for' "$work/strays.nogui" && pass "left running: none listed when the login's own launchd agents cannot be read" || { fail "gui domain failed"; cat "$work/strays.nogui"; }
env HOME="$home" FAKE_NO_SYSTEM=1 macup_run check --only clean.stray_processes --no-color </dev/null >"$work/strays.nogui" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Needs attention: nothing' "$work/strays.nogui" && ! grep -q 'left running for' "$work/strays.nogui" && pass "left running: none listed when the system domain's daemons cannot be read" || { fail "system domain failed"; cat "$work/strays.nogui"; }

# picked after an interactive check: by its own number and a yes; a range never takes one
stray_pick(){ (sleep 2; printf '%s\n' "$1"; sleep 1; printf '%s\n' "${2:-}" 2>/dev/null; until_done "$work/strays.pick") \
  | script -q /dev/null env HOME="$home" macup_run check --only clean.stray_processes --no-color >"$work/strays.pick" 2>&1; }
stray_pick 1-3 y; grep -q 'left running after what started them quit — found 2' "$work/strays.pick" && ! grep -qE 'left running for .*: (stopped|no longer)' "$work/strays.pick" && pass "pick: a range never takes a program left running" || { fail "pick: a range"; cat "$work/strays.pick"; }
stray_pick 1 n; grep -q 'left running after what started them quit — found 2' "$work/strays.pick" && ! grep -qE 'left running for .*: (stopped|no longer)' "$work/strays.pick" && pass "pick: no to the question stops nothing" || { fail "pick: no"; cat "$work/strays.pick"; }
stray_pick 1 y; grep -q 'The picked programs are stopped' "$work/strays.pick" \
  && grep -q 'script · left running for 1 d (2 MB of memory): no longer running or no longer left over, skipped' "$work/strays.pick" \
  && ! grep -qE 'mcp-server-git.*: (stopped|no longer)' "$work/strays.pick" \
  && pass "pick: its number and a yes take it, and only it (its pid is no real process's, so the start time does not match)" || { fail "pick: number and yes"; cat "$work/strays.pick"; }

# real processes: a script that started another, its tool gone (its own session, no terminal)
home="$work/strays-real"; mkdir -p "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"
printf '#!/bin/bash\nsleep 300 &\nsleep 301\n' >"$work/stray-test.sh"
stray_pids="" stray_started=""
started_at(){ /bin/ps -o lstart= -p "$1" | tr -s ' \n' '__'; }
stray_start(){ ( perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "$1" </dev/null >/dev/null 2>&1 & echo $! >"$work/stray.pid" ); sleep 2
  stray=$(cat "$work/stray.pid"); stray_pids="$stray_pids $stray"; stray_started="$stray_started $stray:$(started_at "$stray")"; }
stray_macup(){ env HOME="$home" FAKE_PS_ROOTS="$stray_pids" macup_run "$@" </dev/null; }
stray_start "$work/stray-test.sh"
[ "$(ps -o ppid= -p "$stray" | tr -d ' ')" = 1 ] || fail "test setup: the script is not left to launchd"
key=$(stray_macup check --only clean.stray_processes --json 2>/dev/null >"$work/strays-real.json"; jq "$work/strays-real.json" 'print(" ".join(item["key"] for item in data["cleanable"] if item["text"].startswith("stray-test.sh ·")))')
[ -n "$key" ] && pass "a real script whose tool quit is listed by its name" || fail "real script not listed"
stray_macup clean --only clean.stray_processes --level aggressive --no-color >"$work/strays-plain.out" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Nothing to clean at level aggressive' "$work/strays-plain.out" && kill -0 "$stray" 2>/dev/null \
  && pass "a plain clean never stops it" || { fail "a plain clean stopped a program (rc=$rc)"; cat "$work/strays-plain.out"; }
stray_macup clean --enable clean.stray_processes --only clean.stray_processes --level aggressive --no-color >"$work/strays-plain.out" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'Nothing to clean at level aggressive' "$work/strays-plain.out" && kill -0 "$stray" 2>/dev/null \
  && pass "enable does not make it automatic" || { fail "enable stopped a program (rc=$rc)"; cat "$work/strays-plain.out"; }
children=$(/bin/ps -Ao pid=,ppid= | awk -v root="$stray" '$2 == root { print $1 }' | paste -sd, -)
stray_macup clean --pick "$key" --no-color >"$work/strays-real.out" 2>&1; rc=$?
[ $rc = 0 ] && [ -n "$children" ] && ! kill -0 "$stray" 2>/dev/null && [ -z "$(/bin/ps -o pid= -p "$children" 2>/dev/null)" ] \
  && grep -q 'stray-test.sh · left running for .*: stopped' "$work/strays-real.out" && grep -q 'Programs stopped: 1' "$work/strays-real.out" && ! grep -q 'Freed:' "$work/strays-real.out" \
  && pass "--pick stops it and what it started; the summary says so, not that it freed space" || { fail "--pick (rc=$rc)"; cat "$work/strays-real.out"; }
stray_pids=""   # gone: its pid may be another process's by now
stray_macup clean --pick "$key" --no-color >"$work/strays-real.out" 2>&1; rc=$?
[ $rc = 3 ] && grep -q 'no longer there' "$work/strays-real.out" && pass "--pick of one that is gone: said, nothing else stopped" || { fail "--pick again (rc=$rc)"; cat "$work/strays-real.out"; }
# the key of this pid with another start time, made the way its real key is made
stray_start "$work/stray-test.sh"
stray_key(){ printf 'clean.stray_processes:%s' "$(printf '%s' "cmd|proc:$stray:$1" | cksum | cut -d' ' -f1)"; }
key=$(stray_macup check --only clean.stray_processes --json 2>/dev/null >"$work/strays-real.json"; jq "$work/strays-real.json" 'print(" ".join(item["key"] for item in data["cleanable"] if item["text"].startswith("stray-test.sh ·")))')
[ -n "$key" ] && [ "$(stray_key "$(LC_ALL=C /bin/ps -o lstart= -p "$stray" | awk '{ $1 = $1; gsub(/ /, "_"); print }')")" = "$key" ] \
  || fail "test setup: the key made here is not the real key $key, so the next test proves nothing"
stray_macup clean --pick "$(stray_key Thu_Jan_1_00:00:00_1970)" --no-color >"$work/strays-other.out" 2>&1; rc=$?
[ $rc = 3 ] && grep -q 'Not cleaned, no longer there: clean.stray_processes:' "$work/strays-other.out" && kill -0 "$stray" 2>/dev/null \
  && pass "a key with another start time stops nothing" || { fail "a key with another start time (rc=$rc)"; cat "$work/strays-other.out"; }
cat >"$work/runs-macup.sh" <<EOF
#!/bin/bash
sleep 2
env HOME="$home" FAKE_PS_ROOTS="\$\$ $stray" macup_run check --only clean.stray_processes --json </dev/null >"$work/strays-self.json" 2>/dev/null
EOF
stray_start "$work/runs-macup.sh"
tries=0; until [ -s "$work/strays-self.json" ] || [ $tries -gt 120 ]; do sleep 0.5; tries=$((tries + 1)); done; sleep 0.5
jq "$work/strays-self.json" 'texts=[item["text"] for item in data["cleanable"]]; assert not [text for text in texts if text.startswith("runs-macup.sh")] and [text for text in texts if text.startswith("stray-test.sh")], texts' \
  && pass "the program macup runs inside is never offered" || { fail "macup offered its own parent"; cat "$work/strays-self.json"; }
# only what this file started, while its pid still has the start time it had
for entry in $stray_started; do
  stray=${entry%%:*}; [ "$(started_at "$stray")" = "${entry#*:}" ] && { pkill -KILL -P "$stray" 2>/dev/null; kill -KILL "$stray" 2>/dev/null; }
done
