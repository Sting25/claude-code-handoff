#!/usr/bin/env bash
# Keep the routine path small and the rare paths user-selected.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
for name in handoff handoff-more handoff-recover; do
  file="$REPO_ROOT/skills/$name/SKILL.md"
  check "$name user only" 1 "$(grep -cx 'disable-model-invocation: true' "$file")"
  check "$name description <=150 bytes" yes "$(LC_ALL=C awk '/^description: / && length<=163 {print "yes"}' "$file")"
  check "$name under 2000 bytes including frontmatter" yes "$(if (( $(wc -c < "$file") < 2000 )); then echo yes; fi)"
done
main="$REPO_ROOT/skills/handoff/SKILL.md"
for phrase in 'goal' 'constraints' 'decisions and why' 'checks actually run' 'next step' 'unresolved' 'secrets' 'takeover' 'stop'; do
  check "save preserves $phrase guidance" yes "$(grep -qiF "$phrase" "$main" && echo yes)"
done
check "no separate signing step" 0 "$(grep -c -- --restamp "$main")"
check "recovery requires selection" yes "$(grep -q 'Ask which' "$file" && echo yes)"
check "no auto-save after recovery" yes "$(grep -q 'Only if asked to save' "$file" && echo yes)"
finish
