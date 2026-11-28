# shellcheck shell=bash
# shellcheck disable=SC2154  # SC2154: work and the helpers come from tests/run.sh
# Sourced by tests/run.sh: Claude Code chats go only on a pick, to the Trash; memory and sessions Claude.app shows stay.
home="$work/chats"; mkdir -p "$home/.config/macup" "$home/Projects/Live"; printf 'language = en\n' >"$home/.config/macup/config"
projects="$home/.claude/projects"; records="$home/Library/Application Support/Claude/claude-code-sessions/acct/org"; mkdir -p "$records"
enc(){ printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
chat(){ # cwd id → an old transcript of that folder
  mkdir -p "$projects/$(enc "$1")"; printf '{"cwd":"%s"}\n' "$1" >"$projects/$(enc "$1")/$2.jsonl"; touch -t 202401010000 "$projects/$(enc "$1")/$2.jsonl"; }
WT=11111111-1111-4111-8111-111111111111; SHOWN=22222222-2222-4222-8222-222222222222; OLD=33333333-3333-4333-8333-333333333333
NEW=44444444-4444-4444-8444-444444444444
chat "$home/Projects/App/.claude/worktrees/w" $WT; chat "$home/Projects/App/.claude/worktrees/w" $SHOWN
chat "$home/Projects/Live" $OLD; chat "$home/Projects/Live" $NEW; touch "$projects/$(enc "$home/Projects/Live")/$NEW.jsonl"
GONE="$projects/$(enc "$home/Projects/Gone")"; mkdir -p "$GONE/memory"; echo keep >"$GONE/memory/a.md"; echo '- [a](a.md)' >"$GONE/MEMORY.md"
printf '{"cliSessionId":"%s","isArchived":false,"title":"Shown","lastActivityAt":1700000000000}\n' $SHOWN >"$records/local_1.json"
before=$(cd "$home" && find . -type f | sort)
env HOME="$home" macup_run check --only clean.ai_chats_gone,clean.ai_chats_old --no-color </dev/null >"$work/chats.out" 2>&1
[ "$(cd "$home" && find . -type f | sort | grep -v -e 'Logs/macup/' -e 'Support/macup/')" = "$(echo "$before" | grep -v -e 'Logs/macup/' -e 'Support/macup/')" ] \
  && grep -q 'Claude Code chats of deleted worktrees (1)' "$work/chats.out" && grep -q 'Claude Code chats older than 14 days (1)' "$work/chats.out" \
  && pass "AI chats: a check lists them and deletes nothing" || { fail "AI chats: check"; grep -i chat "$work/chats.out"; }
env HOME="$home" macup_run clean --level aggressive --only clean.ai_chats_gone,clean.ai_chats_old --no-color </dev/null >/dev/null 2>&1
[ -f "$projects/$(enc "$home/Projects/Live")/$OLD.jsonl" ] && pass "AI chats: nothing goes without a pick, even at --level aggressive" || fail "AI chats: went without a pick"
(sleep 2; printf '1-20\n'; sleep 1; printf 'y\n'; until_done "$work/chats.pick") \
  | script -q /dev/null env HOME="$home" macup_run check --only clean.ai_chats_gone,clean.ai_chats_old --no-color >"$work/chats.pick" 2>&1
[ -f "$home/.Trash/$WT.jsonl" ] && [ -f "$home/.Trash/$OLD.jsonl" ] && [ ! -e "$projects/$(enc "$home/Projects/Live")/$OLD.jsonl" ] \
  && [ -f "$projects/$(enc "$home/Projects/App/.claude/worktrees/w")/$SHOWN.jsonl" ] && [ -f "$projects/$(enc "$home/Projects/Live")/$NEW.jsonl" ] \
  && [ "$(cat "$GONE/memory/a.md")" = keep ] && [ -f "$GONE/MEMORY.md" ] \
  && pass "AI chats: picked chats go to the Trash; memory, a session Claude.app shows and a recent one stay" \
  || { fail "AI chats: pick"; tr -d '\r' <"$work/chats.pick" | grep -iE 'chat|trash' | head; ls -la "$home/.Trash" 2>&1 | head; }
