#!/bin/bash
# shellcheck disable=SC2088  # a literal ~ is what users type into the installer
# macup test suite. Everything runs against throwaway fake home folders; the real one is never touched.
#   tests/run.sh   on the binary: MACUP_BIN, else .build/debug/macup (./build.sh builds it)
# Every run goes through tests/macup_run, which starts the binary under test.
cd "$(dirname "$0")/.." || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/macup-tests.XXXXXX") || exit 1; trap 'rm -rf "$work"' EXIT
unset ZDOTDIR XDG_CONFIG_HOME   # the installer would edit this Mac's own .zshrc and config there
failed=0; pass(){ echo "PASS $*"; }; fail(){ echo "FAIL $*"; failed=1; }
export MACUP_BIN=${MACUP_BIN:-$PWD/.build/debug/macup}; build_path=$MACUP_BIN
[ -f "$build_path" ] || { echo "no binary at $build_path: run ./build.sh"; exit 1; }
echo "testing $build_path"
# shellcheck disable=SC2034  # read by tests/cases/*.sh
quick_skip='update.*,clean.brew,clean.npm,clean.pnpm,clean.pip,clean.uv,clean.go,clean.go_mod,clean.sim_unavailable,clean.quicklook,clean.docker,clean.docker_images,clean.docker_containers,clean.brew_autoremove,check.*'

# shellcheck source=tests/fakes.sh
. tests/fakes.sh
fakes "$work/bin" pgrep lsof launchctl osascript ps
ln -s "$PWD/tests/macup_run" "$work/bin/macup_run"
export PATH="$work/bin:$PATH"
# fake_first DIR TOOL VAR=VALUE…: with that environment macup runs DIR's fake TOOL; else the rest of the case file is not run,
# so a real docker, brew, mas, npm or xcrun on this Mac is never reached (use as: fake_first … || return 1)
fake_first(){ local dir=$1 tool=$2 found; shift 2; found=$(env "$@" MACUP_RUN_WHICH="$tool" macup_run)
  [ "$found" = "$dir/$tool" ] && return 0; fail "$tool would be ${found:-none}, not the fake in $dir: the rest of this case file is not run"; return 1; }
deleted(){ # fixture-dir macup-args… → files the run deleted
  local home=$1; shift; tests/fixture.sh "$home"; (cd "$home" && find . \( -type f -o -type l \) | sort) >"$home.b"
  env HOME="$home" macup_run "$@" </dev/null >"$home.out" 2>&1
  (cd "$home" && find . \( -type f -o -type l \) | sort) >"$home.a"
  comm -23 "$home.b" "$home.a" | grep -v -e '^./Library/Logs/macup/' -e '^./Library/Application Support/macup/'
}
# keeps the fake terminal open until macup has written its report (slow machines need longer than a fixed sleep)
until_done(){ local tries=0; while [ $tries -lt 240 ]; do grep -qE 'Report: |Звіт: |Отчёт: ' "$1" 2>/dev/null && return; sleep 0.5; tries=$((tries + 1)); done; }
jq(){ python3 -c "import json,sys; data=json.load(open(sys.argv[1])); $2" "$1"; }   # file, python that reads data

# Replay just the storage scenarios with MACUP_BIN=/path/to/macup tests/run.sh storage.
storage_cases(){
  fakes "$work/storage-bin" df && answering "$work/storage-bin" curl softwareupdate brew mas &&
    python3 -I tests/cases/storage.py "$work" && pass "storage CLI" || fail "storage CLI"
}

if [ "${1:-}" = storage ]; then
  storage_cases
  exit "$failed"
fi

if [ "${1:-}" = events ]; then
  # shellcheck source=tests/cases/events.sh
  . tests/cases/events.sh || exit 1
  exit "$failed"
fi

for case_file in basics pick_simulators commands_uninstall runs_dev_containers system_schedule_install own_files_json stale_busy_docker tools_misc ai_chats stray_processes events apps; do   # the order the suite has always run in
  # shellcheck source=/dev/null
  if [ -f "tests/cases/$case_file.sh" ]; then . "tests/cases/$case_file.sh"; else fail "tests/cases/$case_file.sh is missing"; fi
done

storage_cases

# --- leftovers of deleted apps
tests/leftovers.sh || failed=1

# --- shipping: the release tools, the installer and the 2.9 bootstrap against a fake GitHub release
tests/shipping.sh || failed=1

echo; [ $failed = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
