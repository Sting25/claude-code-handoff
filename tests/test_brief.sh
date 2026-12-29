#!/usr/bin/env bash
# Replay the exact installed commands against a disposable Claude home.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
t="$(mktemp -d)"; cleanup_on_exit "$t"
t="$(cd "$t" && pwd -P)"
export HOME="$t/user home" CLAUDE_PROJECT_DIR="$t/my project"
unset HANDOFF_MODE CLAUDE_HOME HANDOFF_BACKUP_DIR HANDOFF_PROJECTS_DIR HANDOFF_RECOVER_TRANSCRIPT
export CLAUDE_CONFIG_DIR="$HOME/.claude"
must mkdir -p "$CLAUDE_PROJECT_DIR" "$CLAUDE_CONFIG_DIR/projects/test"
must cd "$CLAUDE_PROJECT_DIR" || exit 1
must git init -q
must bash "$REPO_ROOT/install.sh" --copy --scope project --project "$PWD" --local </dev/null >"$t/install.log"
settings=.claude/settings.local.json
bin="$HOME/.claude/bin"
doc=.claude/handoff_current.md
recover() { bash "$bin/handoff_recover_tail.sh" "$@"; }
save() { bash "$bin/write_handoff.sh" --notes --session-id author; }
has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }
hook() {
  local cmd payload
  cmd="$(jq -er --arg e "$1" 'if $e=="statusLine" then .statusLine.command else .hooks[$e][0].hooks[0].command end' "$settings")" || return 1
  payload="$(jq -cn --arg ev "$1" --arg sid "$2" --arg cwd "$PWD" --arg src "${3:-startup}" --arg tx "$CLAUDE_CONFIG_DIR/projects/test/$2.jsonl" \
    '{hook_event_name:$ev,session_id:$sid,source:$src,cwd:$cwd,transcript_path:$tx,context_window:{used_percentage:80,context_window_size:1000000,current_usage:{input_tokens:320000}}}')" || return 1
  bash -c "$cmd" <<<"$payload"
}
tx="$CLAUDE_CONFIG_DIR/projects/test/interrupted.jsonl"
must hook SessionStart interrupted >/dev/null
echo '{"type":"user","message":{"role":"user","content":"EARLY_REQUEST"}}' >"$tx"
check "before first Stop: discoverable" yes "$(has "$(recover --list)" "marker interrupted")"
check "before first Stop: recover from JSONL" yes "$(has "$(recover --preview interrupted)" EARLY_REQUEST)"
echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"SAVED_REPLY"}]}}' >>"$tx"
must hook Stop interrupted
dump=.claude/handoff_backups/handoff_raw_interrupted.md
must test -s "$dump"
must git check-ignore -q "$dump"
{
  echo '{"type":"user","message":{"role":"user","content":"LAST_REQUEST"}}'
  echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"LAST_REPLY"}]}}'
  printf '{"type":"assistant"'
} >>"$tx"
# No Stop or SessionEnd. A restarted client has only the dump and transcript.
out="$(hook SessionStart restarted)"
check 'restart offers recovery' yes "$(has "$out" '/handoff recover')"
check 'no automatic raw data' no "$(has "$out" 'SAVED_REPLY')"
check 'choose session after crash' yes "$(has "$(recover --list)" 'dump interrupted')"
preview="$(recover --preview interrupted)"
for value in EARLY_REQUEST SAVED_REPLY LAST_REQUEST LAST_REPLY; do
  check "recover exactly once: $value" 1 "$(grep -c "$value" <<<"$preview")"
done
check 'tail excludes saved reply' no "$(has "$(recover interrupted)" SAVED_REPLY)"
must rm "$tx"
check 'dump survives transcript deletion' yes "$(has "$(recover --preview interrupted 2>/dev/null)" SAVED_REPLY)"
recover --preview ../outside >/dev/null 2>&1
check 'reject unsafe selection' 2 "$?"
must save <<<'Keep the retry decision. Next test timeout.' >/dev/null
must cp "$doc" "$t/original"
must hook PreCompact restarted
must hook SessionEnd restarted
must cmp "$doc" "$t/original"
out="$(hook SessionStart author)"
check "load user intent" yes "$(has "$out" 'retry decision')"
check "no git boilerplate" no "$(has "$out" 'Recent commits')"
for src in resume fork compact; do
  check "$src silent" '' "$(hook SessionStart author "$src")"
done
must hook statusLine author >/dev/null
notice="$(hook UserPromptSubmit author)"
check "one UI-only notice" true "$(jq -r 'keys==["systemMessage"] and (.systemMessage|length)<100' <<<"$notice")"
check "next prompt silent" '' "$(hook UserPromptSubmit author)"
must hook PostCompact author
must hook statusLine author >/dev/null
check "rearmed after compaction" "$notice" "$(hook UserPromptSubmit author)"
must mkdir .claude/.handoff_write.lock
save <<<"conflict" >/dev/null 2>&1
check "lock contention fails closed" 3 "$?"
# Kill an actual save while its completed replacement awaits the lock.
# Neither an interrupted write nor a competing edit should lose the original.
bash "$bin/write_handoff.sh" --notes --session-id author <<<"interrupted save" >"$t/saved" 2>&1 &
pid=$!
wait_for_temp() {
  local file
  for _ in {1..250}; do
    for file in .claude/.handoff_current.*; do
      [[ -f "$file" ]] && grep -q 'interrupted save' "$file" && return 0
    done
    sleep 0.02
  done
  return 1
}
must wait_for_temp
must kill -KILL "$pid"
wait "$pid" 2>/dev/null
check 'process killed during save' 137 "$?"
must cmp "$doc" "$t/original"
for staged in .claude/.handoff_current.* .claude/.handoff_pre.*; do
  must git check-ignore -q "$staged"
done
must rmdir .claude/.handoff_write.lock
save <<<'<!-- HANDOFF_BIND_BEGIN -->' >/dev/null 2>&1
check "no marker injection" 2 "$?"
must cmp "$doc" "$t/original"
echo 'PIN_REQUIRE_TESTS' >.claude/handoff_pinned.md
must save <<<"$(printf '界%.0s' {1..900})" >/dev/null
check "history available" yes "$(has "$(recover --history)" 'archive handoff_')"
must cmp "$t/original" .claude/handoff_history/handoff_*.md
out="$(hook SessionStart author)"
check "verified pinned constraint retained" yes "$(has "$out" 'PIN_REQUIRE_TESTS')"
check "Unicode clipped by character" 650 "$(printf '%s' "$out" | jq -Rrs 'split("界")|length-1')"
check "show where to read more" yes "$(has "$out" 'handoff_current.md')"
check "bounded startup" true "$(printf '%s' "$out" | jq -Rrs 'length<=1200')"
echo 'tamper' >>"$doc"
out="$(hook SessionStart author)"
check 'tampered pin excluded' no "$(has "$out" 'PIN_REQUIRE_TESTS')"
check 'unverified brief labeled' yes "$(has "$out" 'Unverified')"
# Partial curation by an older skill can leave the original template and
# a long list of session pointers. Neither belongs in a fresh context.
must bash "$bin/write_handoff.sh" --session-id author </dev/null >/dev/null
awk '
  /^<!-- HANDOFF_PLACEHOLDER:/ {
    for (i=0; i<40; i++) print "> Later (HANDOFF_LATER_SESSION sid=" i " t=1)"
    print "ORIGINAL_DECISION"; next
  }
  { print }
  /^SessionEnd safety-net detects/ { print "FOLLOWUP_DECISION" }
' "$doc" >"$t/partial"
must cp "$t/partial" "$doc"
out="$(hook SessionStart upgraded)"
check 'legacy decision retained' yes "$(has "$out" 'ORIGINAL_DECISION')"
check 'later decision retained' yes "$(has "$out" 'FOLLOWUP_DECISION')"
check 'no template instructions' no "$(has "$out" 'skill should replace')"
check 'no session pointers' no "$(has "$out" 'HANDOFF_LATER_SESSION')"
finish
