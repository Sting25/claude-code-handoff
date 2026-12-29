#!/usr/bin/env bash
# Settings readability misreports (#213):
#   1. a settings file under a directory the process cannot search is
#      "unknown" (WARN, sh_jq_failed, doctor non-zero), never "does not exist";
#   2. the install-time ensure_settings_json names the real cause: unreadable,
#      jq failure, not an object (null root), or not valid JSON;
#   3. the same unsearchable directory on --uninstall and on install is
#      "cannot be read" with a non-zero exit, never "does not exist" (H, J).
# Every run sandboxes HOME and CLAUDE_HOME. Permission cases are skipped as
# root, where mode 000 stays readable.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "install.sh settings readability (#213)"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq not installed; install.sh refuses to install without it"
  finish
  exit
fi

unset CLAUDE_CONFIG_DIR
REAL_JQ="$(command -v jq)"
SHIM="$(mktemp -d)"
cat > "$SHIM/jq" <<SH
#!/usr/bin/env bash
if [[ -n "\${FAIL_JQ_MATCH:-}" && "\$*" == *"\$FAIL_JQ_MATCH"* ]]; then exit 5; fi
exec "$REAL_JQ" "\$@"
SH
chmod +x "$SHIM/jq"

SRC="$(mktemp -d)"
cleanup_on_exit "$SHIM" "$SRC"
must cp "$REPO_ROOT/install.sh" "$SRC/"
must cp -r "$REPO_ROOT/bin" "$REPO_ROOT/skills" "$SRC/"

H=""; P=""
fresh_sandbox() {
  H="$(mktemp -d)"; P="$(mktemp -d)"
  cleanup_on_exit "$H" "$P"
  P="$(cd "$P" && pwd -P)"
  mkdir -p "$H/.claude" "$P/.claude"
}
inst() {
  OUT="$(cd "$P" && FAIL_JQ_MATCH="${FJ:-}" PATH="$SHIM:$PATH" HOME="$H" CLAUDE_HOME="$H/.claude" \
    bash "$SRC/install.sh" "$@" 2>&1 </dev/null)"
  RC=$?
}
has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }
nz() { [[ $1 -ne 0 ]] && echo yes || echo no; }
S() { echo "$P/.claude/settings.json"; }

# A. null root: valid JSON, not an object. Named as such, not "not valid JSON".
fresh_sandbox
echo null > "$(S)"
inst --scope project --project "$P"
check "A: null root exits 1"               1   "$RC"
check "A: names not a JSON object"         yes "$(has "$OUT" "not a JSON object (got: null)")"
check "A: not labelled 'not valid JSON'"   no  "$(has "$OUT" "is not valid JSON")"
check "A: file untouched"                  null "$(cat "$(S)")"

# B. genuinely invalid JSON keeps its label.
fresh_sandbox
echo '{ nope' > "$(S)"
inst --scope project --project "$P"
check "B: invalid JSON exits 1"            1   "$RC"
check "B: says not valid JSON"             yes "$(has "$OUT" "is not valid JSON")"

# C. jq itself failing is a jq failure, not "not valid JSON".
fresh_sandbox
echo '{}' > "$(S)"
FJ='try (fromjson' inst --scope project --project "$P"
check "C: jq failure exits 1"              1   "$RC"
check "C: names the jq failure"            yes "$(has "$OUT" "jq failed (exit 5)")"
check "C: not labelled 'not valid JSON'"   no  "$(has "$OUT" "is not valid JSON")"
check "C: file untouched"                  '{}' "$(cat "$(S)")"

if [[ -n "$(find "$SRC" -maxdepth 0 -user root 2>/dev/null)" ]] || [[ "$(id -u)" == 0 ]]; then
  skip "running as root: mode 000 is still readable, permission cases skipped"
  finish
  exit
fi

# D. unreadable settings file on the install path.
fresh_sandbox
echo '{}' > "$(S)"; chmod 000 "$(S)"
inst --scope project --project "$P"
chmod 600 "$(S)"
check "D: unreadable exits 1"              1   "$RC"
check "D: says cannot be read"             yes "$(has "$OUT" "cannot be read (check its permissions)")"
check "D: not labelled 'not valid JSON'"   no  "$(has "$OUT" "not valid JSON")"
check "D: file untouched"                  '{}' "$(cat "$(S)")"

# E. settings file under a .claude/ the process cannot search: unknown, not
#    "does not exist". The project doctor must say so and exit non-zero.
fresh_sandbox
inst --scope project --project "$P"
chmod 000 "$P/.claude"
inst --doctor --scope project --project "$P"
chmod 755 "$P/.claude"
check "E: doctor exits non-zero"           yes "$(nz $RC)"
check "E: doctor says cannot be read"      yes "$(has "$OUT" "cannot be read (check its permissions)")"
check "E: not called 'does not exist'"     no  "$(has "$OUT" "settings.json does not exist")"

# F/G. the project directory itself (F) or a higher ancestor (G) cannot be
#      searched: the registered project's file is unknown, not a "stale" entry.
#      User-scope doctor must exit non-zero and not offer to clear the entry.
for case in F G; do
  fresh_sandbox
  if [[ $case == G ]]; then
    C="$(mktemp -d)"; cleanup_on_exit "$C"; C="$(cd "$C" && pwd -P)"
    P="$C/proj"; mkdir -p "$P/.claude"; LOCK="$C"
  else
    LOCK="$P"
  fi
  inst --scope project --project "$P"
  chmod 000 "$LOCK"
  OUT="$(cd "$H" && HOME="$H" CLAUDE_HOME="$H/.claude" bash "$SRC/install.sh" --doctor 2>&1 </dev/null)"; RC=$?
  chmod 755 "$LOCK"
  check "$case: user doctor exits non-zero"     yes "$(nz $RC)"
  check "$case: says cannot be read"            yes "$(has "$OUT" "cannot be read (check its permissions)")"
  check "$case: not a stale registry entry"     no  "$(has "$OUT" "stale project registry")"
done


# H. project-scope --uninstall with the .claude/ unsearchable: unknown, not
#    "does not exist; nothing to strip" with the registry line cleared and
#    exit 0. H2 drops the registry line and the created-file marker first, so
#    the wrong-file check (refuse_uninstall_if_other_file_wired) has no
#    leftovers to go on and must not call the hidden file absent either.
for case in H H2; do
  fresh_sandbox
  inst --scope project --project "$P"
  REG="$H/.claude/handoff_projects"
  if [[ $case == H2 ]]; then
    : > "$REG"
    find "$H/.claude/handoff_settings_backups" -name '*.created' -exec rm -f {} +
  fi
  REG_BEFORE="$(cat "$REG")"
  chmod 000 "$P/.claude"
  inst --uninstall --scope project --project "$P"
  chmod 755 "$P/.claude"
  check "$case: uninstall exits 1"             1   "$RC"
  check "$case: says cannot be read"           yes "$(has "$OUT" "settings.json cannot be read (check its permissions")"
  check "$case: not called 'does not exist'"   no  "$(has "$OUT" "does not exist")"
  check "$case: registry left as it was"       "$REG_BEFORE" "$(cat "$REG")"
  check "$case: hooks still in the file"       7   "$(jq '.hooks | length' "$(S)")"
done

# J. install into a project whose .claude/ cannot be searched: named as
#    unreadable, not "created with {}" followed by a jq failure.
fresh_sandbox
chmod 000 "$P/.claude"
inst --scope project --project "$P"
chmod 755 "$P/.claude"
check "J: install exits 1"                   1   "$RC"
check "J: says cannot be read"               yes "$(has "$OUT" "settings.json cannot be read (check its permissions")"
check "J: no false 'created with {}'"        no  "$(has "$OUT" "created with {}")"
check "J: no jq failure reported"            no  "$(has "$OUT" "jq failed")"
check "J: nothing written"                   no  "$([[ -e "$(S)" ]] && echo yes || echo no)"

# A relative link may be visible even though an ancestor of its target
# prevents stat from reaching the settings file (#231).
fresh_sandbox
inst --scope user --copy
check "user install for linked settings" 0 "$RC"
must mkdir -p "$H/vault/nested"
must mv "$H/.claude/settings.json" "$H/vault/nested/settings.json"
must ln -s ../vault/nested/settings.json "$H/.claude/settings.json"
must chmod 000 "$H/vault"
inst --doctor
must chmod 700 "$H/vault"
check "hidden settings target fails doctor" 1 "$RC"
check "hidden settings target names permissions" yes "$(has "$OUT" "cannot be read (check its permissions)")"
check "hidden settings target never reports healthy" no "$(has "$OUT" "all hooks resolve")"
inst --doctor
check "searchable settings target passes doctor" 0 "$RC"
check "doctor preserved the link" yes "$(if [[ -L "$H/.claude/settings.json" ]]; then echo yes; fi)"

finish
