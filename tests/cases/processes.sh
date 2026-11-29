# shellcheck shell=bash
# shellcheck disable=SC2154  # work and the helpers come from tests/run.sh
# Sourced by tests/run.sh: programs left running (clean.stray_processes), on real processes this file starts in their own
# session, with no terminal and launchd as their parent. Each is picked by its own key or its number read in the same run,
# so a program left running on this Mac is never touched. The rules themselves: tests/MacupCoreTests/ProcessesTests.swift.
home="$work/procs"; mkdir -p "$home/.config/macup"; printf 'language = en\n' >"$home/.config/macup/config"
# a name of its own: another copy of this suite may run on the same Mac
stray_name="stray-$$-$RANDOM.sh"; printf '#!/bin/bash\nsleep 300 &\nsleep 301\n' >"$work/$stray_name"
started=""
stray(){ ( perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "$work/$stray_name" </dev/null >/dev/null 2>&1 & echo $! >"$work/stray.pid" )
  sleep 2; stray_pid=$(cat "$work/stray.pid"); started="$started $stray_pid"; }
children(){ ps -Ao pid=,ppid= | awk -v p="$1" '$2 == p { print $1 }' | paste -sd, -; }   # not pgrep: tests/run.sh puts a fake one first
stray_key(){ env HOME="$home" MACUP_STRAY_SECS=1 macup_run check --only clean.stray_processes --json </dev/null 2>/dev/null |
  STRAY="$stray_name" python3 -c 'import json,os,sys; print(" ".join(x["key"] for x in json.load(sys.stdin)["cleanable"] if x["text"].startswith(os.environ["STRAY"] + " ·")))'; }

stray; [ "$(ps -o ppid= -p "$stray_pid" | tr -d ' ')" = 1 ] || fail "test setup: the script is not left to launchd"
key=$(stray_key)
[ -n "$key" ] && pass "left running: a script whose tool quit is listed by its name" || fail "left running: the script is not listed"
env HOME="$home" MACUP_STRAY_SECS=1 macup_run clean --only clean.stray_processes --level aggressive </dev/null >"$work/procs.out" 2>&1
env HOME="$home" MACUP_STRAY_SECS=1 macup_run clean --only clean.stray_processes --enable clean.stray_processes --level aggressive </dev/null >>"$work/procs.out" 2>&1
kill -0 "$stray_pid" 2>/dev/null && pass "left running: a plain clean, enable included, never stops it" || { fail "left running: a clean stopped it"; cat "$work/procs.out"; }
env HOME="$home" MACUP_STRAY_SECS=1 macup_run clean --pick "clean.stray_processes:0" --no-color </dev/null >"$work/procs.out" 2>&1
kill -0 "$stray_pid" 2>/dev/null && pass "left running: a key it was not listed with stops nothing" || fail "left running: stopped by another key"
kids=$(children "$stray_pid")
env HOME="$home" MACUP_STRAY_SECS=1 macup_run clean --pick "$key" --no-color </dev/null >"$work/procs.out" 2>&1; rc=$?
sleep 1
[ $rc = 0 ] && [ -n "$kids" ] && ! kill -0 "$stray_pid" 2>/dev/null && [ -z "$(ps -o pid= -p "$kids" 2>/dev/null)" ] && grep -q "$stray_name · left running for .*: stopped" "$work/procs.out" \
  && pass "left running: --pick stops it and what it started" || { fail "left running: --pick (rc=$rc)"; cat "$work/procs.out"; }
env HOME="$home" MACUP_STRAY_SECS=1 macup_run clean --pick "$key" --no-color </dev/null >"$work/procs.out" 2>&1; rc=$?
[ $rc = 3 ] && grep -q 'no longer there' "$work/procs.out" && pass "left running: --pick of one that is gone says so" || { fail "left running: --pick again (rc=$rc)"; cat "$work/procs.out"; }

# --- after an interactive check: the number is read from the list of the same run, then the answers are typed
answer(){ # first-answer-with-N-for-its-number second-answer → the run's output in $work/procs.out
  local tries=0 number
  : >"$work/procs.out"
  ( while [ $tries -lt 120 ] && ! grep -q 'Clean now?' "$work/procs.out"; do sleep 0.5; tries=$((tries + 1)); done
    number=$(tr -d '\r' <"$work/procs.out" | grep -F "$stray_name · left running" | grep -E '^ +[0-9]+ ' | awk '{print $1}')
    printf '%s\n' "${1//N/${number:-0}}"; sleep 1; printf '%s\n' "$2"; until_done "$work/procs.out" ) |
    script -q /dev/null env HOME="$home" MACUP_STRAY_SECS=1 macup_run check --only clean.stray_processes --no-color >"$work/procs.out" 2>&1
}
stray
answer '1-N' y; kill -0 "$stray_pid" 2>/dev/null && pass "pick: a range never takes a program left running" || fail "pick: a range stopped one"
answer N n; kill -0 "$stray_pid" 2>/dev/null && pass "pick: no to the question stops nothing" || fail "pick: stopped without a yes"
answer N y; sleep 1
! kill -0 "$stray_pid" 2>/dev/null && grep -q 'The picked programs are stopped' "$work/procs.out" && grep -q "$stray_name · left running for .*: stopped" "$work/procs.out" \
  && pass "pick: its number and a yes stop it" || { fail "pick: number and yes"; cat "$work/procs.out"; }

# --- macup inside such a program (a test harness, a script): that one is never offered
stray
cat >"$work/runs-macup.sh" <<EOF
#!/bin/bash
sleep 2
env HOME="$home" MACUP_STRAY_SECS=1 "$PWD/tests/macup_run" check --only clean.stray_processes --json </dev/null >"$work/self.json" 2>/dev/null
EOF
rm -f "$work/self.json"; ( perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "$work/runs-macup.sh" </dev/null >/dev/null 2>&1 & )
tries=0; until [ -s "$work/self.json" ] || [ $tries -gt 120 ]; do sleep 0.5; tries=$((tries + 1)); done; sleep 0.5
STRAY="$stray_name" python3 -c 'import json,os,sys; t=[x["text"] for x in json.load(open(sys.argv[1]))["cleanable"]]; assert not [x for x in t if x.startswith("runs-macup.sh")] and [x for x in t if x.startswith(os.environ["STRAY"])], t' "$work/self.json" \
  && pass "left running: the program macup runs inside is never offered" || { fail "left running: macup offered its own parent"; cat "$work/self.json"; }

for pid in $started; do pkill -KILL -P "$pid" 2>/dev/null; kill -KILL "$pid" 2>/dev/null; done
