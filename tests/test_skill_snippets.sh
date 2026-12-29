#!/usr/bin/env bash
# Run every Bash example exactly as submitted, with spaces in both paths.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
t="$(mktemp -d)"; cleanup_on_exit "$t"
home="$t/user home"; custom="$t/custom home"
must mkdir -p "$home/.claude/bin" "$custom/bin"
for dir in "$home/.claude/bin" "$custom/bin"; do
  for script in write_handoff handoff_recover_tail; do
    cat > "$dir/$script.sh" <<'SH'
echo "$0 $*"
if [[ "$1" == --notes ]]; then cat; fi
SH
  done
done
n=0
for file in "$REPO_ROOT"/skills/*/SKILL.md; do
  while IFS= read -r -d '' block; do
    n=$((n+1))
    block="${block//SESSION_ID/fixture}"
    case "$block" in
      *--preview*) expected='handoff_recover_tail.sh --preview fixture' ;;
      *--list*) expected='handoff_recover_tail.sh --list' ;;
      *--history*) expected='handoff_recover_tail.sh --history' ;;
      *--notes*) expected=$'write_handoff.sh --notes\nBrief goes here.' ;;
      *) check 'unexpected snippet' known "$block"; continue ;;
    esac
    out="$(env -i HOME="$home" PATH="$PATH" bash -c "$block" </dev/null)"
    check "example $n default" "$home/.claude/bin/$expected" "$out"
    out="$(env -i HOME="$home" CLAUDE_HOME="$custom" PATH="$PATH" bash -c "$block" </dev/null)"
    check "example $n override" "$custom/bin/$expected" "$out"
    failed=no
    env -i HOME="$t/missing" PATH="$PATH" bash -c "$block" </dev/null >/dev/null 2>&1 || failed=yes
    check "example $n missing scripts fail" yes "$failed"
  done < <(awk '/^```bash$/ {b=1; next} b && /^```$/ {printf "%c",0; b=0; next} b {print}' "$file")
done
check 'all examples ran' 4 "$n"
finish
