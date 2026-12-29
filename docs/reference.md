# Reference

Deep reference material for claude-code-handoff. The
[README](../README.md) summarizes each of these topics; this file holds
the full detail. For the design philosophy behind the pattern, see
[handoff-pattern.md](handoff-pattern.md); for the skill spec and full
env-var list, see [skills/handoff/README.md](../skills/handoff/README.md).

## Brief mode (default after installing)

The installed hooks pass `--brief`. **The detailed legacy hook flows
below describe full mode** (`HANDOFF_MODE=full` or unflagged scripts).
Both modes share file layouts, signing, project resolution, retention,
worktree salvage and the per-turn recorder. Both use user-only skills.

| Operation | Brief mode |
|---|---|
| Save | `write_handoff.sh --notes` reads plain text from stdin. Pass this flag first. The session ID comes from Claude Code or `--session-id`. No placeholder edit or restamp is needed. |
| Startup and clear | First 650 characters of Notes, up to 300 characters of verified constraints or a pointer, plus short status hints. Raw dumps and archives stay on disk. |
| Resume, fork or compaction | No handoff text. Origin tracking still runs. |
| UserPromptSubmit | One UI message at `HANDOFF_CTX_THRESHOLD_PCT` (default 75) or `HANDOFF_CTX_THRESHOLD_TOKENS` (default 100000) if only measured tokens are available. No percentage inferred from model names. Missing backup warnings are separate. |
| Status line | Current usage supplies tokens. The live meter and full window percentage are labeled separately when they differ. |
| SessionEnd and PreCompact | Preserve the last save. Salvage linked worktree data without writing placeholders or later-session pointers. |
| Recovery | `handoff_recover_tail.sh --list` shows up to ten candidates, including starts without Stop. `--preview ID` reads the last 4096 bytes each of saved turns and the remaining transcript. The bare ID returns the full tail. `--history` lists archived handoffs. |

The full-mode instructions below about self-invocation, editing placeholder text and restamping apply only to older clients. Use the [current commands](../README.md#quick-start) for new saves.

## Contents

- [The four paths in detail](#the-four-paths-in-detail)
- [Context tracking and the nudge](#context-tracking-and-the-nudge)
- [Status line](#status-line)
- [Compaction safety net](#compaction-safety-net)
- [Where the handoff files live](#where-the-handoff-files-live)
- [Worktree sessions](#worktree-sessions)
- [Pinned context](#pinned-context-carried-forward-every-handoff)
- [Trusted rules: when the fences actually bind](#trusted-rules-when-the-fences-actually-bind)
- [Cross-session overwrite guard](#cross-session-overwrite-guard)
- [System-log nudge](#system-log-nudge)
- [What the handoff actually looks like](#what-the-handoff-actually-looks-like)
- [Advanced environment variables](#advanced-environment-variables)
- [Install internals](#install-internals)
- [Updating](#updating)
- [Uninstall details](#uninstall-details)
- [Release fence: multi-session e2e](#release-fence-multi-session-e2e)
- [What's in the repo](#whats-in-the-repo)

## The four paths in detail

Three slash commands plus two automatic paths (the auto-rebuild and the
`SessionEnd` safety net), doing different jobs:

- **`/handoff` (preferred, you invoke it at session end):** writes
  the snapshot AND asks the assistant to append a "Notes from this
  session" prose block — decisions, open questions, "next session
  should start with X." The prose is the part git can't see. Use
  this at clean boundaries (commit lands, track wraps) or when your
  context meter is getting tight. Rule of thumb: invoke at 30-50%
  remaining, not at 5% — quality degrades well before the meter runs
  out, and you want the reflection to happen while the model is
  still sharp.
- **`/handoff-more` (you invoke it in a fresh session):** pulls
  *older* handoffs into the new session's context, beyond the single
  most-recent one that auto-loads. Use it when the loaded handoff is
  thin, when you reference work from a session further back than
  yesterday, or to give a sibling re-entering the repo continuity
  deeper than the last session alone.
- **Auto-rebuild (automatic, no command to run):** before any of the
  above, if the `SessionStart` hook finds `.claude/handoff_current.md`
  missing, refused (a symlink), zero-length, missing any markdown
  heading, or carrying a malformed `HANDOFF_HMAC` trailer (a prefix
  present but not 64 lowercase hex), it composes a best-effort
  replacement from the newest valid `handoff_history/` snapshot plus
  the newest raw per-turn dump under `handoff_backups/` (excluding
  this session's own in-progress dump). The rebuild is emitted into
  session context only, labeled `AUTO-REBUILT` with each source named,
  through the same untrusted-defang path any unsigned document takes:
  it is never written to disk and never signed, so nothing persists
  for a later session to mistakenly trust. It's followed by the
  `ACTION: RUN /handoff-recover` banner below for a curated pass. A
  well-formed but non-verifying HMAC, or unbalanced skeleton markers,
  does not trigger a rebuild; those documents still load as untrusted
  reference data with warnings, unchanged from before.
- **`/handoff-recover` (prompted by an ACTION banner from the SessionStart hook):**
  composes a retroactive curated handoff when the previous session
  ended without `/handoff` — crashed, killed, or just never
  invoked. When the SessionStart hook detects the placeholder Notes
  block, it prints an `ACTION: RUN /handoff-recover` banner; the
  skill reads the previous session's raw per-turn dump under
  `.claude/handoff_backups/`, the prior curated handoff under
  `.claude/handoff_history/`, and (if present) the host-wide
  session registry, then reconstructs what the lost session would
  have written and persists it back into `handoff_current.md` so
  the recovery survives into future history.
- **`SessionEnd` hook (automatic, safety net):** on clean session
  exit, fires the same snapshot script — but no model is in the loop,
  so the "Notes from this session" block stays empty. You get git
  state (HEAD, branch, recent commits, working tree, in-flight docs)
  and nothing else. It's there so an unplanned exit isn't a total
  loss, not as a substitute for `/handoff`. The hook passes
  `--if-curated`, so if you already ran `/handoff` this session (it
  replaced the placeholder block with curated Notes), the safety-net
  write is a no-op: your curated content stays put rather than being
  rotated into history. A later session that ends without `/handoff`
  does not displace curated Notes either (issue #235). When the doc's
  `HANDOFF_WRITER` marker names an earlier session whose write predates
  this session's own start, this session never curated it. If its
  Notes are curated, the doc stays where it is and the safety net adds
  one line under the Notes heading, starting
  `> **Later session, no /handoff** (HANDOFF_LATER_SESSION sid=... t=...)`,
  that names the later session and its raw turn dump under
  `.claude/handoff_backups/` when one exists. The next session
  therefore loads the curated Notes and can see that later work
  happened without a write-up. Each session adds at most one line,
  however often its hooks fire. The `HANDOFF_WRITER` marker is left
  alone, so the author can still run `/handoff` again. A signed doc is
  re-signed after the insert only if its signature verified first; a
  doc whose signature does not verify is left byte for byte as it was.
  The rest of the kept doc, including its git state, still describes
  the moment it was curated. Only a stale doc whose Notes are still the
  placeholder and whose `## Rules` fences were curated is refreshed
  (issue #125): `--if-curated` falls through to a normal write, and
  that doc is archived into `.claude/handoff_history/`. The one doc
  removed without an archive copy is a carried copy: its Notes are the
  placeholder and its only curated content is fences carried from an
  earlier doc, which this refresh carries forward again (see
  [Trusted rules](#trusted-rules-when-the-fences-actually-bind)).
  Two limits keep that refresh from ever losing content: with
  `HANDOFF_HISTORY_KEEP=0` (archiving disabled) the doc is preserved
  as before, and when its provenance verifies, its `## Rules` fences
  are carried forward into the fresh doc so they keep binding (see
  [Trusted rules](#trusted-rules-when-the-fences-actually-bind)). A `/resume` session-switch (which fires
  `SessionEnd` with reason `resume`) is treated as a pause, not an
  ending, and skips the safety-net write; tune via
  `HANDOFF_SESSIONEND_SKIP_REASONS` (set it empty to always write).
  The same safety net also fires on **compaction** — see
  [Compaction safety net](#compaction-safety-net).

The next session in the same repo auto-loads the latest snapshot via
the `SessionStart` hook. No `/compact` to remember, no kickoff prompt
to write, no copy-paste. The new session starts with a fresh context
window — the loaded handoff itself consumes a few KB (more if the
`Notes from this session` prose is long), which is negligible against
a 200k or 1M window.

## Context tracking and the nudge

The `Stop` hook does two jobs each assistant turn:

1. Appends the turn to a raw-dump backup under `.claude/handoff_backups/`
   — the fallback for cases where the process is killed before
   `SessionEnd` can fire (SIGKILL, terminal closed).
2. Records context measurements into `.claude/handoff_backups/`: the
   real token count from the latest assistant turn's `usage` (same
   number `/context` shows) into `.ctx_tokens_<session_id>`, that
   turn's model id into `.ctx_model_<session_id>`, and the transcript
   JSONL byte size into `.ctx_<session_id>` as a fallback.

The `UserPromptSubmit` hook reads those on the next prompt, measures how
full the context is, and once usage crosses the nudge threshold injects a
`<system-reminder>` telling the assistant to flag this passively as
a natural `/handoff` moment. That's how the assistant knows to
mention it without you having to glance at the meter. The nudge is
advisory: Claude Code can't force a session restart at a context
threshold, so the human keystroke is still required.

**Cadence.** The first nudge comes at `HANDOFF_CTX_THRESHOLD_PCT` (default
30%) of the context window, then one more each time usage reaches the next
`HANDOFF_CTX_STEP_PCT` step (default 5 points): 30%, 35%, 40%, and so on
for as long as the session runs. There is no per-session cap by default;
`HANDOFF_CTX_MAX_FLAGS=1` restores the old one-nudge-per-session behavior.
A lower reading re-arms a step only once it is a full step below the last
one flagged (a compaction qualifies), so usage wobbling around 35% does not
fire on every prompt.

**Usage.** The token count comes, in order, from the live status line
cache; from the transcript itself (the last assistant line of this session
with a `usage` record: `input_tokens + cache_read_input_tokens +
cache_creation_input_tokens`, which is the context occupied at that turn;
lines from an earlier session in a resumed transcript, subagent sidechain
lines, `<synthetic>` placeholders and anything older than this session's
last `compact_boundary` are skipped); from the Stop hook's
record of the same sum; and only as the last fallback from transcript bytes
divided by 4, which runs high and is labeled as an estimate. No percentage
above 100 is ever printed: a count above the window is reported as at or
above it.

**Window.** The window size comes from `HANDOFF_CTX_WINDOW_TOKENS` when
set, else from the status line's `context_window_size` while that cache is
live, else from the session's own model id: a `[1m]` suffix means 1M, an id
matching `HANDOFF_CTX_1M_MODEL_REGEX` (if you set it) means 1M, and
otherwise a built-in table checked against the model docs decides (1M:
Fable 5, 5.1 and 5.2, Mythos 5, 5.1, 5.2 and Preview, Opus 4.7, 4.8, 5
and 5.5, Sonnet 5 and 5.5, Haiku 5.5; 200k: Opus, Sonnet and Haiku 4.5;
`CLAUDE_CODE_DISABLE_1M_CONTEXT=1` is honored). Only a listed id matches,
so one the table does not list (`claude-opus-5-1`, for example) leaves
the window unknown. Opus 4.6 and Sonnet 4.6 run
at 200k or 1M depending on the variant picked, which the model id does not
record, so they are not in the table. When nothing applies, the window is
**unknown**: the reminder says so, prints no percentage, and the absolute
`HANDOFF_CTX_THRESHOLD_TOKENS` gate (default 100,000 tokens) decides
instead, with `HANDOFF_CTX_COOLDOWN_KB` / `HANDOFF_CTX_COOLDOWN_TOKENS`
spacing the repeats. That absolute gate never applies when the window is
known: on a 1M window it used to fire at 10% (issue #173).

If Claude Code compacts earlier than the nudge fires, the nudge never
appears: a low `autoCompactWindow` setting or
`CLAUDE_CODE_AUTO_COMPACT_WINDOW` (for example 200000 on a 1M model)
compacts at about 20% of the window, before the 30% threshold is reached.
Lower `HANDOFF_CTX_THRESHOLD_PCT` there, or pin
`HANDOFF_CTX_WINDOW_TOKENS` to the compaction window.

Every reminder says where each number came from, for example
`Context at ~312000 tokens (measured from the transcript's last usage
record), ~31% of a 1000000-token window (from this hook's model table for
claude-opus-5-5; percentage is tokens / window)`.

| Variable | Default | Effect |
|---|---|---|
| `HANDOFF_CTX_THRESHOLD_PCT` | `30` (was 40) | Percent of a known window for the first nudge. |
| `HANDOFF_CTX_STEP_PCT` | `5` (new) | Points between later nudges. `0`: no step re-flags. |
| `HANDOFF_CTX_MAX_FLAGS` | `0`, uncapped (was 1 in suggest mode) | Nudges per session. `1` restores once-only. |
| `HANDOFF_CTX_THRESHOLD_TOKENS` | `100000` | Gate for an unknown window only. `0` disables it. |
| `HANDOFF_CTX_WINDOW_TOKENS` | unset | Pins the window; beats every other source. |
| `HANDOFF_CTX_1M_MODEL_REGEX` | unset (was a built-in regex) | Extra model ids to treat as 1M. |
| `HANDOFF_CTX_COOLDOWN_KB` | `100` | Byte growth between repeats, unknown window only. |
| `HANDOFF_CTX_COOLDOWN_TOKENS` | `COOLDOWN_KB * 1024 / 4` | Token growth between repeats, unknown window only. |
| `HANDOFF_CTX_SL_MAX_AGE_SECS` | `900` | Age after which the status line cache is not live. |
| `HANDOFF_CTX_REMINDER_MODE` | `suggest` | `act` makes the assistant run `/handoff` itself. |
| `HANDOFF_CTX_NO_STATUSLINE` | unset | `1` ignores the status line cache. |
| `HANDOFF_CTX_NO_DESKTOP_MODE` | unset | `1` drops the desktop app's meter sentence. |

When the [status line](#status-line) is wired, the percentage in the
reminder is Claude Code's own `context_window.used_percentage` whenever the
cache holds a valid, live reading (0-100; a stale or malformed value above
100 is treated as absent) and no `HANDOFF_CTX_WINDOW_TOKENS` pin is set:
this applies even when the cache has a percentage but no window size.
`HANDOFF_CTX_NO_STATUSLINE=1` ignores the cache.

The desktop app does not run the status line, and Claude Code exposes
`context_window` to hooks only through it. The app does, however, show the
real figure in its own context meter. The hook therefore runs in **desktop
mode** when the hook environment carries
`CLAUDE_CODE_ENTRYPOINT=claude-desktop` (the app sets it, together with
`CLAUDE_CODE_DESKTOP_APP_VERSION`), no live cached percentage exists, and
the window came from the model table or is unknown: the reminder is the same
line a terminal gets (the percentage and where its window came from, so the
5-point cadence stays visible) plus one sentence saying the app's context
meter is the authoritative figure. Until issue #173 the app got the token
count only, because the window was then a guess from the model id. A status
line wired by hand in the app still wins. `HANDOFF_CTX_NO_DESKTOP_MODE=1`
drops the meter sentence. Terminal sessions never enter desktop mode.

The nudge needs a growth measure to space its reminders, and until
0.14.2 that could only be the Stop hook's transcript byte count
(`.ctx_<session_id>`) — so if the Stop hook was not running, the
nudge exited silently no matter how full the context was, even with
the statusline cache sitting right beside it. It now selects a
ledger: **bytes** when `.ctx_<session_id>` exists (unchanged), or
**tokens** from a fresh statusline cache, or from the transcript's own
usage record, when it does not. The two
use separate flag files, so a byte count and a token count are never
compared as if they were the same quantity. `HANDOFF_CTX_SL_MAX_AGE_SECS`
(default 900) bounds how stale that cache may be before the token
ledger stands down; `0` disables it and restores the old behavior.
`HANDOFF_CTX_COOLDOWN_TOKENS` is the token ledger's equivalent of
`HANDOFF_CTX_COOLDOWN_KB` (growth required between re-flags, used only
when the window is unknown; a known window steps by `HANDOFF_CTX_STEP_PCT`):
it defaults to `HANDOFF_CTX_COOLDOWN_KB` converted at a 4-bytes-per-token
ratio, so the one KB knob governs both ledgers' spacing unless you set the
token knob directly. That 4:1 default is a heuristic bridge, not a measured
ratio: transcript bytes grow unboundedly (tool output, thinking blocks,
reminder injections all count), while window occupancy is capped by the
model's context window; the two quantities don't scale together, so if
you're tuning re-flag spacing precisely, set `HANDOFF_CTX_COOLDOWN_TOKENS`
explicitly rather than relying on the KB-derived default.
This matters most when the Stop hook is not recording, where the
statusline is the only accurate context signal left (see [Status
line](#status-line)).

### Stop-hook health warnings

The Stop hook can die silently (`jq` missing, hooks not registered,
a symlinked `.claude`/`handoff_backups`, an unreadable
`transcript_path`) and, before 0.14.2, nothing said so — the session
ran to completion believing it had a per-turn backup, and the first
thing that noticed was `/handoff` itself falling back to a one-shot
raw dump, exactly when context is already saturated and that
fallback is least reliable. Two detectors now warn earlier, both
using the existing `⚠️  handoff:` idiom on stdout, both silent when
healthy, both throttled to once per session:

- **Detector A** (`handoff_ctx_check.sh`, same session): counts
  `UserPromptSubmit` fires in `.ctx_prompts_<session_id>`. Once the
  count reaches `HANDOFF_HEALTH_PROMPTS` (default `3`, clamped to a
  minimum of `2` — at `0` or `1` the very first prompt of every
  session would already meet the threshold, before a working Stop
  hook has had any chance to fire) with **both** `.ctx_<session_id>`
  and `.ctx_model_<session_id>` still absent, it reads the transcript
  and warns once if this session has also completed at least that many
  turns (main-chain assistant lines that ended with `end_turn`, issue
  #159). A prompt whose turn never finished (an API error, an
  interrupt, a queued prompt) is not evidence of a dead Stop hook, and
  a missing or unreadable transcript means no warning. Checking
  both, not just the byte ledger file, matters across compaction:
  `handoff_compact_reset.sh` clears `.ctx_<session_id>` on every
  `PostCompact` fire but deliberately keeps `.ctx_model_<session_id>`,
  so a healthy session that auto-compacts would otherwise see the
  byte file absent on its very next prompt and warn on a working
  install. It can share a fire with the context nudge above (e.g.
  Stop hook dead, statusline ledger still driving the nudge): the
  health warning prints first.
- **Detector B** (`handoff_session_start.sh`, retrospective): looks
  at the most recent previous session represented in
  `.claude/handoff_backups/`, excluding the current (new) session's
  own files; if it has no Stop-hook-written evidence
  (`.ctx_tokens_`/`.ctx_model_`/`.ctx_`/`handoff_raw_`), warns that
  the Stop hook wasn't working last session either. This is the one
  that catches both per-turn hooks dying together — detector A needs
  `UserPromptSubmit` to fire at all, which it never does in that
  shape, but `SessionStart` still does. Stays `jq`-free, and never
  fires on a project's first session (nothing expected yet).

Both point at running the doctor (`./install.sh --doctor` from a
clone) as the next diagnostic step.

`HANDOFF_NO_HEALTH_WARN=1` disables both detectors — for a project
that deliberately runs without the per-turn safety net (e.g. only
`SessionStart`/`SessionEnd` wired on purpose).

## Status line

`bin/handoff_statusline.sh` is an optional statusLine command that
renders one plain line at the bottom of Claude Code:

```
Fable | ctx 34% (340k/1000k) | handoff: curated
```

The `handoff:` segment reads `none` (no snapshot yet), `auto` (the
safety net wrote a placeholder — run `/handoff` to curate), or
`curated`. Beyond the display, the script sideband-caches Claude
Code's authoritative `context_window_size` / `used_percentage` /
`current_usage` numbers into
`.claude/handoff_backups/.ctx_sl_<session_id>`, which the
`UserPromptSubmit` nudge then prefers over model-id guessing.

The installer wires `statusLine` **only when you don't already have
one** — an existing statusLine setting is never overwritten; the
installer prints the manual step instead. To keep your own status
line AND feed the cache, call
`bash ~/.claude/bin/handoff_statusline.sh` from your existing
statusline command (its stdout is the line; pipe or discard as you
prefer). Without `jq` the script prints a static
`handoff (ctx n/a - jq missing)` line and caches nothing. On Claude
Code versions that don't send `context_window` in the statusLine
payload, the line degrades to model + handoff state.

**Wiring.** `statusLine` is a single slot in the settings file the
installer patches (`~/.claude/settings.json` by default, the project's
`.claude/settings.json` with `--scope project`, or its
`.claude/settings.local.json` with `--scope project --local`), and only one command
can occupy it. `./install.sh` wires it for you, but only if that file
doesn't already have a statusLine (an existing one is never
overwritten; the installer prints the manual step instead).

## Compaction safety net

Compaction (auto or manual `/compact`) destroys conversational
context just like a session ending — and `SessionEnd` hooks don't
fire on it. Two hooks cover it:

- **`PreCompact`** runs the same `write_handoff.sh --if-curated`
  safety net as `SessionEnd`, so an uncurated session gets a
  mechanical checkpoint before the conversation is compacted away.
  If you already ran `/handoff`, it's a no-op. (Un-curated
  placeholder snapshots are deleted — not archived — on rotation, so
  repeated compactions can't churn curated snapshots out of the
  keep-N history.)
- **`PostCompact`** (Claude Code ≥ 2.1.76; older versions simply
  never fire it) runs `bin/handoff_compact_reset.sh`, which clears
  the session's context-measurement sidecars. The freed window is
  treated as session-start fresh: no nudge can fire off stale
  pre-compact numbers, and the nudge cadence starts over so the
  assistant can flag `/handoff` again when the window refills. Until
  the first assistant turn after the compaction, the nudge stays
  silent: the transcript's last usage record is pre-compact too. Without
  the PostCompact hook (Claude Code older than 2.1.76) the flag ledger
  survives the compaction, so a compaction that lands inside the last
  flagged step stays silent until the next step is crossed.

## Where the handoff files live

Only the latest snapshot is named `handoff_current.md`. Each new
write rotates the previous one into `<repo>/.claude/handoff_history/`,
filename stamped with the snapshot's own timestamp (a previous one that
was never curated, or whose only curated content is carried fences the
new write carries again, is replaced without an archive copy). The last 5 are
kept (override via `HANDOFF_HISTORY_KEEP=N`; `0` means keep no history
at all, which also disables rotation — see the note below before
setting it). So the on-disk layout looks like:

```
<repo>/.claude/
├── handoff_current.md                       # the latest snapshot (always)
├── handoff_pinned.md                        # optional: carried forward verbatim (see below)
└── handoff_history/                         # rotated older snapshots
    ├── handoff_2026-05-13_174853.md         # yesterday's
    ├── handoff_2026-05-12_194751.md         # two sessions ago
    ├── handoff_2026-05-11_103022.md
    ├── handoff_2026-05-10_215800.md
    └── handoff_2026-05-09_142105.md
```

Two consumers read this directory:

- The `SessionStart` hook auto-includes a history entry *if*
  `handoff_current.md` was an auto-write (no curated Notes from
  `/handoff`) — so an unplanned exit doesn't strand the next session
  with only mechanical git state. It picks the newest snapshot whose
  Notes were curated; only when no snapshot has curated Notes does it
  fall back to the newest one whose `## Rules` fences were curated.
  When current already has curated Notes, the hook just notes that
  history exists.
- `/handoff-more` reads up to N retained snapshots into context on
  demand, so the assistant can see further back than just yesterday.

**Linked git worktrees.** Each linked worktree is its own root with its
own `.claude/` (see `HANDOFF_ANCHOR` under "Advanced environment
variables"), so a fresh worktree has no handoff. A session started there
loads the main checkout's `handoff_current.md` as inherited context
instead: one `handoff: this worktree has no handoff yet; loading the
main checkout's handoff as inherited context: <path>` line, then the
same load a local doc would get (its rules were signed on this machine,
so they verify and bind). That load writes nothing into either checkout.
If the main checkout's doc was copied into the worktree (Claude Code's
`.worktreeinclude` does this for git-ignored files at worktree creation),
its `HANDOFF_ROOT` line names the main checkout, and the loader reports
it as inherited from there instead of warning about a moved project. In
both cases the `/handoff-recover` banner and the auto-rebuild never
fire, even when the inherited doc is an uncurated placeholder: the main
checkout's session may still be live, and there is nothing to recover
in the worktree. The placeholder's Notes fallback reads the main
checkout's `handoff_history/`. Once a session in the worktree writes its
own handoff (its `HANDOFF_ROOT` is the worktree), the worktree behaves
like any other root, banner included.

The retention dir is bootstrapped into the repo's `.gitignore` on
first write — handoffs are intentionally per-developer, not
checked-in artifacts.

**Retention behavior with `HANDOFF_HISTORY_KEEP=0`.** `0` means
"keep no history," **not** "keep everything." Existing snapshots
already in `handoff_history/` are never touched — that part was a real
bug before v0.13.0, where `0` deleted all of them on the next write,
and it is fixed. But `0` also skips **rotation**, so each write
overwrites `handoff_current.md` in place and the outgoing curated
handoff is gone with no archived copy (the pre-0.3.0 behavior).

One exception protects curated content: the `SessionEnd`/`PreCompact`
safety net (`--if-curated`) never overwrites a curated handoff when
`HANDOFF_HISTORY_KEEP=0`, even one a later session would otherwise
refresh as stale (issue #125). With nowhere to archive it, the stale
curated doc is kept as is; only an explicit `/handoff` or manual run
replaces it. In this mode a doc with curated Notes is also left without
the "Later session" pointer line (issue #235).

If you want unlimited retention, set a large `N` — there is no value
that means "never prune." If you want the tool to stop writing history
for a one-off run, `0` does that, at the cost of the document it
replaces.

**Curated snapshots outlive the retention window.** Pruning never
deletes the newest snapshot with curated Notes, nor the newest snapshot
with curated `## Rules` fences (often the same file), however many
uncurated sessions have ended since. A run of sessions that end without
`/handoff` therefore cannot age the last curated handoff out of
history.

**Retention only ever deletes files this tool generated.** If you drop
your own file into `handoff_history/` or `handoff_backups/` — say you
hand-preserve a snapshot you care about — it is left alone regardless of
what you name it, and it doesn't consume a retention slot. History prunes
only the exact shape it writes (`handoff_<YYYY-MM-DD>_<HHMMSS>.md`), and
a raw dump is only ever pruned when its companion cursor file (written
beside every dump the tool creates) is present. The optional statusline
janitor also prunes the context-cache sidecars (`.ctx_sl_*` files) it
generates in the same backups directory.

### Orphaned sidecar sweep

Most per-session sidecars under `handoff_backups/` get cleaned up as a
side effect of pruning the dump they belong to (see above). Five don't
have an owning dump to key eviction to, because they can outlive the
session that wrote them even when nothing ever goes wrong:
`.ctx_nojq_<id>` (once-per-session jq-missing warning), `.ctx_prompts_<id>`
and `.ctx_health_<id>` (Stop-hook health-warning counters and throttles,
see [Stop-hook health warnings](#stop-hook-health-warnings)),
`.ss_health_<id>` (the `SessionStart` hook's once-per-session throttle
for its retrospective Stop-hook health warning, detector B), and
`.session_started_<id>` (the cross-session overwrite guard's origin
marker, see [Cross-session overwrite guard](#cross-session-overwrite-guard)).

`handoff_session_start.sh` sweeps these five shapes on every `SessionStart`
fire, before any other work in the hook runs. Since there's no dump to
count them against, **age is the only signal**: anything older than
**7 days** (matching the statusline janitor's own horizon) is a
candidate. A candidate is only ever deleted if it proves it's one of
ours on both name shape (one of the five prefixes above, with a
session-id-charset suffix) and content shape (always empty, except
`.ctx_prompts_`/`.session_started_`, which are always a single decimal
counter) — a file that happens to collide on name but holds different
content is left alone, and a symlink is never followed or removed.

One deliberate exception: a `.session_started_<id>` marker is never
reaped for the *currently firing* session's own id, no matter how old it
is. A session paused past the 7-day horizon and then resumed re-fires
`SessionStart` with the same id while still genuinely live; reaping its
origin marker would make the hook recreate it with today's epoch,
silently moving the origin forward and reopening the exact
stale-overwrite hole the [cross-session overwrite
guard](#cross-session-overwrite-guard) (issue #63) closes.

## Worktree sessions

A linked git worktree (`git worktree add`, or the worktrees the Claude
Code desktop app creates under `.claude/worktrees/`) has its own
`.claude/` and therefore its own handoff. Three things keep that
handoff from being lost with the worktree:

1. **Hooks follow the worktree.** In a desktop worktree session
   `CLAUDE_PROJECT_DIR` names the main checkout while the hook
   payload `cwd` is the worktree. `handoff_resolve_root` anchors on
   the payload `cwd` when it lies in a linked worktree of
   `CLAUDE_PROJECT_DIR`'s checkout (`via=payload_cwd_worktree` in the
   `HANDOFF_DEBUG` trace), so every hook reads and writes the
   worktree's `.claude/`, the same place the `/handoff` skill writes.
   `HANDOFF_HOOKS_FOLLOW_WORKTREE=0` turns this off.
2. **A curated handoff is copied to the main checkout.** When
   `/handoff` (or `/handoff-recover`) restamps a curated doc in a
   linked worktree, and whenever the `SessionEnd`/`PreCompact` safety
   net runs there with a curated doc, a dated copy lands in
   `<main>/.claude/handoff_history/worktrees/handoff_<stamp>__<worktree>__<branch>.md`.
   The copy is narrative data only: its BIND markers and signature
   trailers are stripped, it is never overwritten (an unchanged doc
   adds no copy), and the worktree keeps its own doc untouched.
3. **An uncurated session's raw dump is salvaged.** The same safety
   net, on every outcome including the `resume` skip, saves this
   session's `handoff_backups/handoff_raw_<session_id>.md` as
   `<main>/.claude/handoff_history/worktrees/raw_<stamp>__<worktree>__<branch>__<sid8>.md`
   (`sid8` is the first 8 characters of the session id). The
   `WorktreeRemove` hook (`bin/handoff_worktree_remove.sh`, Claude
   Code 2.1.300 and later, only for worktrees Claude Code created)
   does the same for the worktree's `handoff_current.md` (when it is
   not an unedited placeholder) and every raw dump it still holds,
   which covers sessions killed before `SessionEnd`. Salvaged dumps
   are deduplicated (an identical dump for the same worktree, branch
   and session adds no file) and carry a header naming their origin.

The main checkout's `SessionStart` lists copies and salvaged dumps
newer than its own `handoff_current.md` (up to 5 of each) under the
reference-data caveat: the path to read, the worktree, branch and
session id prefix, and for a raw dump a pointer to `/handoff-recover`,
which can compose Notes from it. Only files whose names match the
writer's exact shape are listed, never their content, so nothing in
that folder can reach the binding tier.

Both copy and salvage refuse, with a message on stderr, unless the
main checkout git-ignores `.claude/handoff_history/` (running
`/handoff` once in the main checkout adds that), and they refuse a
symlinked `.claude/`, `handoff_history/` or `worktrees/` folder.
Neither ever writes to stdout or fails the hook.
`HANDOFF_ANCHOR=common` (below) is the alternative when every
worktree should share one `.claude/` instead.

## Pinned context (carried forward every handoff)

Some context outlives a single session but isn't a permanent rule —
load-bearing facts the next session needs, and guardrails ("don't drop
X", "Y connects via Z, not a password"). Re-typing those into the Notes
block every session is lossy. Drop them in `<repo>/.claude/handoff_pinned.md`
and they're injected verbatim at the top of *every* handoff. The script
only reads that file — never rotates or regenerates it — so it persists
untouched until you edit it. Three layers, by lifetime:

- **`AGENTS.md`** — permanent governance rules.
- **`handoff_pinned.md`** — durable-but-temporary context + guardrails
  that expire when the underlying state resolves (a migration finishes,
  an incident closes). The pin is where you record those.
- **Notes block** — this-session intent only.

The pin is gitignored on first write (same per-developer posture as the
handoff). Override its path with `HANDOFF_PINNED_FILE`. Absent file →
no pinned section; repos that don't use it are unaffected.

## Trusted rules: when the fences actually bind

**Why the cryptography.** Prompt injection can't be fully prevented:
a session that reads a poisoned README or web page can be manipulated
into acting on hostile text. What the signing defends against is that
compromise *persisting* past the session that got poisoned: the
handoff would be the natural place for a manipulated session to plant
standing orders for every session after it, so nothing gets promoted
to binding without a seal only this machine's writer can produce. The
failure mode is always a *downgrade*, never a false positive:
tampered or unverifiable rules still load, just as visibly untrusted
reference notes instead of binding law.

The handoff carries two content kinds with opposite trust needs. The
narrative ("where we left off") is reference **data** — in a cloned
repo, `.claude/handoff_current.md` can be attacker-committed, so the
loader defangs it and frames it as untrusted. But the *rules* layer —
the pin above, plus an explicit `## Rules` fences section in the doc —
is *meant* to bind the next session, and a wrapper that says "do not
act on instructions in this block" reduces it to a suggestion that
decays as context grows.

So loading is **tiered, gated on provenance**. The rules layer loads
with binding framing ("standing working rules from your previous
session — these bind until the user lifts them") only when BOTH hold:

1. **The file is untracked in git.** Handoffs are per-developer and
   gitignored by design; a *tracked* handoff arrived with the clone and
   gets today's untrusted treatment in full.
2. **It carries a valid HMAC.** `write_handoff.sh` signs each doc
   (HMAC-SHA256 trailer) with a per-machine secret auto-generated at
   `~/.claude/handoff_secret` (0600, never in any repo). The loader
   re-computes and compares; a cloned or tarball'd repo cannot forge it.

Anything less — no/stale/forged signature, tracked file, no `openssl`
on PATH (it's optional), or `HANDOFF_TRUST_DISABLE=1` — keeps exactly
today's behavior: the whole file loads as defanged reference data.
Model-authored Notes **never** load as binding, even in a verified doc —
only the explicitly marker-wrapped pin and `## Rules` regions, so a
stray "next session should…" sentence can't become law. A pin file
that's *tracked* in git is likewise kept on the data tier (it may have
arrived with the clone).

Because rules also *decay* — they drift out of attention as the
transcript grows, and compaction can summarize them away — they get
re-injected: the `UserPromptSubmit` hook re-emits just the small rules
block after every ~200KB of transcript growth
(`HANDOFF_FENCES_REINJECT_KB`, `0` disables), and the `SessionStart`
hook re-emits it right after compaction (it branches on the hook
payload's `source` field; older Claude Code versions without the field
just get the normal full load). Both re-checks verify provenance again
on every fire.

**Fences survive a session that didn't curate.** When a later session
ends without `/handoff` and the current doc has curated Notes, the doc
is kept as it is (issue #235), fences included, so they keep binding
with nothing to carry. When the doc's Notes are still the placeholder
and only its fences were curated, the safety net refreshes it
(issue #125) and archives it into history, where it would load only as
reference data through the history fallback. So that refresh carries
the old doc's `## Rules` fences into the new doc's `## Rules` block,
behind a one-line `HANDOFF_RULES_CARRIED` comment naming the source,
and the new doc is signed like any write, so the fences keep binding.
The comment names the session whose doc was carried (the last session
to write or restamp it) and adds "whose snapshot is archived in
handoff_history/" only when that doc is archived. A doc that was itself
only a carried copy is not archived (see below), so its comment makes no
archive claim.
It does this only when the old doc passes the same provenance check the
loader uses (untracked, balanced markers, valid HMAC); an unsigned,
tampered, planted, or tracked doc carries nothing, so an unverified
doc's fences can never end up in a signed doc's binding tier. Notes
are never carried. A project last written by a version from before
issue #235 can still hold the older layout, curated Notes archived in
history under a current doc with carried fences; those Notes load
through the fallback as data. A doc whose only curated content is carried fences (its Notes are
still the placeholder) is not archived again when the next refresh
carries the same fences forward, so a string of non-curating sessions
does not fill history with copies. That holds even when a session edited
those fences by hand and restamped: the edited fences are carried into
the new doc, so nothing is lost. The carried copy is archived like any
curated doc whenever the incoming write does not carry its fences (a
`/handoff` or manual write, or a carry refused by the provenance check).
The history fallback shows an archived doc's fences as reference text
without its BIND marker lines, since nothing in history binds. The pin
needs no carrying, since every write re-reads it from
`handoff_pinned.md`.

One consequence to know about: the `/handoff` skill *edits* the doc
after it's written (that's the curation step), which invalidates the
write-time signature. The skill therefore runs
`write_handoff.sh --restamp` as its final step to re-sign. If that
step is skipped, nothing breaks — the next session just loads the
whole handoff as data, exactly like before this feature existed.

### What re-signing is allowed to cover — the structural stamp

`--restamp` re-signs a document *after* an edit, so it has to answer a
sharper question than the write-time signature: which edits are
legitimate curation, and which are an attacker (a model steered by
prompt injection in something it read) smuggling new binding rules? The
two rules layers are *meant* to change during curation — the model
writes prose into the Notes body and fences into its own `## Rules`
region — but everything else about the document's shape must not.

You can't answer that from in-band text alone. The markers and headings
that delimit a writer region (`HANDOFF_BIND_BEGIN`, the `## Rules`
heading) are printed in every handoff, and the model editing the file
can type them anywhere, so a heuristic like "a `BEGIN` whose next line
is the Rules heading is the writer's" is bypassable — duplicate that
heading above Notes, or forge a region at the top, and the smuggled
rules read as writer-authored.

So the writer records a second, out-of-band **skeleton stamp**: a keyed
HMAC (`HANDOFF_SKEL_HMAC`, same per-machine secret) over the document's
*structure* with the two sanctioned edit zones blanked out — the Notes
body, and the content of the writer's own Rules region. Everything else
— the preamble, the git snapshot, every heading, the pin region, and
every BIND-marker *position* — is covered. `--restamp` recomputes it and
**refuses to publish a binding-capable signature when the structure
changed**: a bind marker, heading, or section added, moved, or deleted
outside those two zones. A refusal leaves the file byte-identical, so —
because the edit already staled the write-time signature — its rules
load as reference data, and the warning tells you to re-run `/handoff`.
A document with no skeleton stamp (written before this existed, or with
the stamp stripped) refuses the same way rather than falling back to the
old heuristic.

The boundary this draws is deliberate: **a model authoring fences inside
its own `## Rules` region is a feature, not an attack.** That zone is
excluded from the skeleton, so writing rules there is exactly what binds
in the next session. What's defended is everything *outside* the
sanctioned zones — the document can't grow a *new* rules region, move an
existing one, or hoist one above the narrative, without the restamp
noticing and declining to vouch for it. Because that zone does bind
automatically, review those rules whenever they change.

## Cross-session overwrite guard

Resuming an OLDER session after a newer one already wrote a curated
`handoff_current.md` used to be silent: nothing signaled that the
running session wasn't the document's author, and running `/handoff`
from it would rotate the fresher session's curation into history and
replace it with Notes drawn from stale context.

`write_handoff.sh` stamps a `HANDOFF_WRITER` marker (`sid=<session id>
t=<write epoch>`) into every document it builds, right after the
`HANDOFF_ROOT` comment — inside both the main and skeleton HMAC
regions, so `--restamp` never disturbs it. On the next real write
(never `--restamp`, never a `--if-curated` safety-net run — those stay
silent-but-safe), the guard fires only when BOTH hold:

- the current document's `HANDOFF_WRITER` session id differs from the
  writing session's own id, AND
- the document's stamped write time is LATER than this session's own
  recorded start (a one-time, per-session-id marker the `SessionStart`
  hook writes the first time it sees that id, with its stamped epoch
  never rewritten by a `resume`/`compact` re-fire of the same
  session). A same-session-id re-fire long after the marker was first
  written does refresh the marker file's mtime, never its content, so
  an actively resumed session's marker survives
  `handoff_session_start.sh`'s own orphan sweep instead of being
  reaped as stale; the recorded origin epoch the guard compares
  against is exactly as first written either way (#86).

Identity alone isn't the test: every legitimate handoff succession (B
picks up after A ends) would otherwise trip it. The origin-time
comparison is what tells a genuinely stale, resumed session apart from
a normal succession.

The guard protects curated content, so it does not fire when the later
document has none of its own (#236):

- **Placeholder Notes and no curated Rules.** This is what the
  `SessionEnd`/`PreCompact` safety net leaves when a session ends
  without `/handoff`. A desktop sub-session or `/btw` side chat opened
  from a long-running session is such a later session, and its
  placeholder used to lock the parent out of its own `/handoff`. The
  write now proceeds, the placeholder is replaced (it is never
  archived), and one stderr line names the session that wrote it.
- **Placeholder Notes plus carried-forward Rules**, while
  `HANDOFF_HISTORY_KEEP` is above 0. The document is archived to
  history first, so the carried fences stay on disk, and one stderr
  line says so. With `HANDOFF_HISTORY_KEEP=0` nothing would be
  archived, so the guard still fires.

It fires as before for a later document with curated Notes, or with
Rules that were curated in that document itself.

Session identity is resolved with precedence: the `--session-id` flag,
then `.session_id` from the hook payload, then `CLAUDE_CODE_SESSION_ID`
— first value matching `[A-Za-z0-9_-]+` wins. No id anywhere makes the
whole feature inert: no marker gets stamped, and there is nothing for a
later write to compare against.

On a fire, the default (`HANDOFF_OVERWRITE_GUARD=block`) refuses the
write with **exit 3**: nothing on stdout, and a loud stderr block
naming both session ids, the document's write time, whether its
signature verifies (verified means the recorded author is trustworthy
provenance, not just a claim), and the two ways forward — start a
fresh session (or resume the one that wrote it), or re-run with
`--takeover` if this session should really take over. `--takeover`
proceeds normally: the fresher document is still archived to history
like any rotation, unless `HANDOFF_HISTORY_KEEP=0`, in which case a
stderr note says it will NOT be archived — it is genuinely lost.
`HANDOFF_OVERWRITE_GUARD=warn` prints the same notice but proceeds
without `--takeover`; `=off` disables the guard entirely.

The `/handoff` skill treats exit 3 as a stop signal: it surfaces the
guard message to the user verbatim and does not retry with
`--takeover` on its own initiative — that override is for a human to
direct.

Two known gaps, by design: the guard is inert for one session after
install (the very first `SessionStart` fire has no prior marker to
compare against), and `--takeover` with `HANDOFF_HISTORY_KEEP=0`
genuinely loses the fresher document, as noted above.

## System-log nudge

If your repo keeps a `SYSTEM_LOG.md` (an append-only record of
shape-changing work — security posture, scaffold/topology, migrations),
the handoff flags a `⚠️` section when this session's commits *look*
system-level (by changed-path or commit-subject heuristic) but none of
them touched the log. It's a reminder to record the work before context
is lost, not a gate. It fires only at handoff time over the
previous-handoff→HEAD commit range, so routine sessions stay silent.
Override the watched file with `HANDOFF_SYSTEMLOG_FILE`; tune the
heuristics inline in `write_handoff.sh` if they over-fire for your repo.
Absent file → no nudge.

## What the handoff actually looks like

After `/handoff` (or any session exit) you get
`<repo>/.claude/handoff_current.md`:

````markdown
# myproject — session handoff (auto-generated)

**Generated:** 2026-05-12 14:59 UTC

<!-- HANDOFF_ROOT: /path/to/myproject in_git=1 -->
<!-- HANDOFF_WRITER: sid=0b6f2c1e-7d7a-4c55-9a51-3f2f6f0f8a10 t=1778597940 -->

_(Twelve or so lines of auto-written preamble follow here, explaining
what wrote this file, where it lives, and how rotation works. Elided in
this example; the real file has them.)_

---

## Repo: myproject

**HEAD:** `abc1234` — wire up the new endpoint

**Branch:** `feature/new-endpoint` (feature/new-endpoint...origin/feature/new-endpoint [ahead 2])

### Recent commits

```
abc1234 wire up the new endpoint
def5678 add request validator
9012abc move shared types out of the handler
```

### Working tree

```
 M src/handler.ts
?? docs/design-new-endpoint.md
```

## In-flight (untracked or modified .md under `docs/`)

- `docs/design-new-endpoint.md`

<!-- HANDOFF_BIND_BEGIN -->
## Verify state matches reality

Run this now, before anything else this session, and say what you found:

```bash
git -C '/path/to/myproject' status && git -C '/path/to/myproject' log --oneline -5
```

Emitted paths are shell-quoted (single quotes), so a project path containing spaces still pastes and runs.
<!-- HANDOFF_BIND_END -->

<!-- HANDOFF_BIND_BEGIN -->
## Rules (fences — carried into the next session)

- Do NOT start the multi-tenant track without a fresh decision.
<!-- HANDOFF_BIND_END -->

---

## Notes from this session

Decided to ship the single-tenant version first; multi-tenant deferred
to a follow-up. Open question: whether to validate the upload size on
the client or rely on the server limit. The design doc at
`docs/design-new-endpoint.md` is the source of truth; next session
should start by reading it.
<!-- HANDOFF_SKEL_HMAC: a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4a5b6c7d8e9f0a1b2 -->
<!-- HANDOFF_HMAC: 3f1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f12 -->
````

The auto-snapshot above the `---` is git state — cheap, mechanical,
always correct. The "Notes from this session" block is the part git
can't see: decisions, in-flight tracks, open questions. The
HMAC trailer (`<!-- HANDOFF_HMAC: ... -->`) proves the handoff was
written locally (see "Trusted rules" above); the `HANDOFF_SKEL_HMAC`
trailer just above it stamps the document's structure minus the two
sanctioned edit zones, so `--restamp` can tell curation from smuggling
(see "What re-signing is allowed to cover" above). The `HANDOFF_ROOT` line
near the top records which project root the writer resolved; the
SessionStart loader compares it against the root it resolves and warns
when the two disagree, which is how a moved or renamed project (or a
copied `.claude/`) announces itself instead of silently loading a
snapshot that describes somewhere else. (One copy is expected and named
as such: a doc copied from the main checkout into one of its linked
worktrees, see "Linked git worktrees" under "Where the handoff files
live".) The `HANDOFF_WRITER` line under it names the session that wrote
or last restamped the doc and when (see
[Cross-session overwrite guard](#cross-session-overwrite-guard)); it is
absent when no session id could be resolved. The `SessionEnd` hook
leaves the Notes block as a placeholder. Running `/handoff` is what
fills it in, so for any session that involved real discussion, `/handoff`
is the preferred path; `SessionEnd` is the safety net for unplanned exits.

## Advanced environment variables

These are implemented and supported, but deliberately kept out of the
README's configuration block — you should not need any of them for a
normal install. They are listed here so every variable meant to be set
is documented; internal heading and marker strings are not listed.

**`CLAUDE_HOME`** — install target, default `$HOME/.claude`. Everything
the installer writes goes under it, and `handoff_secret_path` resolves
the per-machine HMAC secret the same way, so `--doctor` and the signing
path always inspect the same file. Setting it after an install
effectively points the tooling at a different, empty install.

**`HANDOFF_ANCHOR`** — how `handoff_resolve_root` picks the project root
in a git worktree. Unset (or `toplevel`) keeps the default: each linked
worktree is its own root, with its own `.claude/`. `common` resolves
instead to the main repo (the parent of `git rev-parse
--git-common-dir`), so every linked worktree shares one `.claude/` and
handoffs survive `git worktree remove`. The default is per-worktree
deliberately — flipping it would silently relocate every existing user's
handoff files on upgrade. Two caveats for `common`: in a **submodule**
it resolves to `<super>/.git/modules`, and under `--separate-git-dir` to
the external git dir's parent — both outside the working tree. Prefer it
only in a plain multi-worktree checkout. With the default, a worktree
that has no handoff of its own loads the main checkout's as inherited
context (see "Linked git worktrees" under "Where the handoff files
live"), so a worktree session never starts blind.

**`HANDOFF_HOOKS_FOLLOW_WORKTREE`** (default on). In a Claude Code
desktop worktree session `CLAUDE_PROJECT_DIR` is the main checkout
and the hook payload `cwd` is the linked worktree. By default
`handoff_resolve_root` then anchors the hooks on the payload `cwd`,
so hooks and the `/handoff` skill agree on the worktree's `.claude/`
(see [Worktree sessions](#worktree-sessions)). Set it to `0` to
restore the plain precedence (`CLAUDE_PROJECT_DIR` first), which
sends every hook of a worktree session to the main checkout. It only
matters when the payload `cwd` is inside a linked worktree of
`CLAUDE_PROJECT_DIR`'s checkout; a subdirectory, an unrelated repo
or a non-git directory never trigger it. `HANDOFF_ANCHOR=common`
still applies afterwards.

**`HANDOFF_HOOKS_ALLOW_AGENTS`** (default off). Every hook script
exits 0 without acting (no file writes, no output) when its payload
carries a non-empty `agent_id`, the field Claude Code sets for hook
calls made inside a subagent, so a subagent cannot write, reset or
inject into the main session's handoff state. Only `agent_id` counts:
`agent_type` is also set for main sessions started with `--agent`, and
those must keep working. Set `HANDOFF_HOOKS_ALLOW_AGENTS=1` to run the
hooks for subagents too. As of Claude Code 2.1.319 none of the events these hooks bind
(SessionStart, SessionEnd, PreCompact, PostCompact, Stop,
UserPromptSubmit, WorktreeRemove) carries `agent_id`, so the guard is
defence in depth against a future CLI threading it in, not proof the
hooks are agent-safe today.

**`HANDOFF_DEBUG=1`** — prints a one-line root-resolution trace to
stderr (which precedence rung won, the anchor, the resolved root). The
first thing to reach for when a handoff is written somewhere the loader
doesn't read.

**`HANDOFF_MAC_PREFIX`** — the literal prefix of the HMAC trailer line,
default `<!-- HANDOFF_HMAC: `. Changing it invalidates every existing
signature, since verification strips and rebuilds the trailer using this
exact string. Present for testing; there is no reason to set it.

**`HANDOFF_OVERWRITE_GUARD`** — `block` (default), `warn`, or `off`.
Controls the [cross-session overwrite
guard](#cross-session-overwrite-guard): `block` refuses a stale
cross-session write with exit 3 unless `--takeover` is given; `warn`
prints the same notice but always proceeds; `off` disables the guard.

**`HANDOFF_SS_MAX_BYTES`**: byte budget for everything the `SessionStart`
hook prints, default `9000`; `0` turns trimming off. Claude Code puts hook
output into context only up to about 10,000 characters. Past that, the
model gets a 2 KB preview of the head and nothing else. To stay under the
limit, the loader puts the Notes ahead of the git snapshot and trims the
narrative and fallback sections from their ends, never the trusted rules.
The current doc's short git-state head (its `## Repo:` line, HEAD, Branch,
and up to 5 recent commits) is pulled into its own small region and trimmed
last of everything narrative, so it survives even a trimmed fallback load
that would otherwise have outranked the rest of the current doc. When it
trims, it says so on the first line and names the full file to read. The default sits just under the largest load measured arriving
inline (9,017 bytes); lower it if you ever see a preview anyway. A single
line that does not fit what is left of a section's allowance, when at
least 1 KB of that allowance is still unused, is replaced with a
one-line placeholder (naming its byte count) rather than dropping every
line after it, so the rest of that section still comes through; the
end-of-section note then says whether bytes were actually trimmed off
the end, or only omitted mid-section like this. If the loader cannot
create a temp buffer to trim into (e.g. `TMPDIR` points at a missing
directory), it says so on the first line and falls back to untrimmed
output instead of silently disabling trimming.

**`HANDOFF_SS_DISABLE_FALLBACK`** (default unset). Set to `1` and the
`SessionStart` hook never auto-includes a history snapshot when the
current doc's Notes are the placeholder. The auto-rebuild for a missing
or corrupted doc then loads no sources either (its warning and the
`/handoff-recover` banner still print).

**`HANDOFF_SS_DISABLE_RECOVER`** (default unset). Set to `1` and the
`SessionStart` hook never prints the `ACTION: RUN /handoff-recover`
banner, neither for a placeholder doc nor after an auto-rebuild. The
history fallback still loads.

**`HANDOFF_STDIN_TIMEOUT`** (default `2`, minimum `1`): whole seconds
each hook script and `write_handoff.sh` wait for the first byte of a
hook payload on stdin before going on without one. A value that is not
1 to 4 digits falls back to `2`. For `write_handoff.sh` a timeout means
the write proceeds as if no payload came.

**`HANDOFF_INFLIGHT_DIRS`** (default `docs`): space-separated
subdirectories of the project whose untracked or modified `.md` files
are listed in the handoff's "In-flight" sections, for example
`"docs design rfcs"`.

**`HANDOFF_SUBSTRATE_NAME`** (default empty): name of a sibling git
repo (a directory next to the project root) to snapshot in the same
handoff, under a `## Substrate:` heading. When it is set but no git repo
is found there, the write says so on stderr and skips that snapshot.

**`HANDOFF_SUBSTRATE_INFLIGHT_DIRS`** (default empty): space-separated
subdirectories of the substrate repo to scan for in-flight `.md` files.
Only used when `HANDOFF_SUBSTRATE_NAME` resolves to a repo.

**`HANDOFF_NO_GITIGNORE_BOOTSTRAP`** (default unset). Set to `1` and
neither `write_handoff.sh` nor the Stop hook adds the handoff paths
(`.claude/handoff_current.md`, `.claude/handoff_history/`,
`.claude/handoff_backups/`, and the pin file) to the project's
`.gitignore`; ignoring them is then up to you.

### Test/debug overrides

```bash
# Override where handoff_recover_tail.sh (and ONLY that script) looks for the
# per-session cursor file used by /handoff-recover. Default:
# <repo>/.claude/handoff_backups. This does NOT relocate the backup directory
# project-wide: the Stop hook, ctx-check, compact-reset, and statusline hooks
# each resolve <repo>/.claude/handoff_backups independently and ignore this
# var, so setting it to anything but the real write location desyncs
# recover_tail from its own cursor file (it warns on stderr if it detects
# this). Meant for tests that stage a throwaway cursor file, not for
# relocating handoffs.
export HANDOFF_BACKUP_DIR=/custom/path

# Override the projects root searched by /handoff-recover to find the
# current session's transcript. Default: $HOME/.claude/projects.
export HANDOFF_PROJECTS_DIR=/custom/projects/path

# Use this exact JSONL path as the transcript, skipping the projects-dir
# search. Useful for testing or when the transcript lives outside the
# normal Claude Code structure.
export HANDOFF_RECOVER_TRANSCRIPT=/path/to/transcript.jsonl

# How old a lock must be before it is presumed ORPHANED and forcibly
# reclaimed. Not a timeout: nothing waits this long, and lowering it does
# not make anything give up faster — it makes locks get STOLEN from
# holders that are slow but alive, which interleaves dump content and
# clobbers the cursor. Read by the Stop hook's per-turn dump lock AND by
# write_handoff.sh's whole-run and .gitignore locks. Default: 300, chosen
# to sit comfortably above Claude Code's 60s hook timeout. Raise it if you
# see dumps interleaving on a very slow machine; there is no reason to
# lower it. Must be a plain integer — anything else falls back to 300.
export HANDOFF_LOCK_STALE_SECS=600
```

### Environment variables and the trust boundary

A deliberate design note, so nobody rediscovers this as a "finding":
`CLAUDE_HOME` and
`HANDOFF_SECRET_FILE` both *select paths*: which scripts the skills
resolve, where the signing secret lives. Anything able to set
environment variables for a session (for example a trusted repo's
`.claude/settings.json` `env` block) can therefore redirect them, up to
and including pointing the skills' script lookup at a
repo-controlled directory. This tool does not defend against its own
host environment: that is Claude Code's trust boundary (folder trust,
settings review), and the same class applies to `PATH` or `HOME` for
any tool on the machine. The handoff-specific protections are scoped to
what *content* can do — a cloned repo's handoff file loads defanged as
data unless it carries a valid HMAC from this machine's secret — not to
what an already-trusted environment can override. Review a repo's
`.claude/settings.json` before trusting the folder; that review is the
control.

## Install internals

`./install.sh`:

1. Symlinks the bin scripts and skills into `~/.claude/`.
2. Patches a settings file to add seven hooks
   (`SessionStart`, `SessionEnd`, `PreCompact`, `PostCompact`,
   `Stop`, `UserPromptSubmit`, `WorktreeRemove`), seven permission
   entries, and (**only if you don't already have one**) the
   `statusLine` command. An
   existing statusLine is never overwritten; the installer prints
   the manual wiring step instead (see [Status line](#status-line)).

Which settings file is patched depends on the scope: `~/.claude/settings.json`
by default (`--scope user`), `<project>/.claude/settings.json` with
`--scope project`, or `<project>/.claude/settings.local.json` with
`--scope project --local`. See [Install scope](#install-scope-user-vs-project).

An existing settings file is backed up before any change and the patch is
idempotent — existing hooks and permissions are detected by marker
substring and skipped on re-runs. Unrelated entries in your
settings.json (other hooks, theme, etc.) are left untouched.

Requires `jq`. If `jq` is not on PATH, the installer refuses to install
(`exit 1`) because the Stop hook, context nudge, and `/handoff-recover`
all depend on it at runtime. (`--doctor` still runs without `jq` and
reports it as `BROKEN`. `--uninstall` completes without `jq` only when the
settings file is absent or empty; when the file has content it prints the
entries to remove by hand, removes nothing and exits 1, see
[Uninstall details](#uninstall-details).)

### Install scope: user vs. project

`--scope user` (the default, and the only behaviour before #171) patches
`~/.claude/settings.json`, so the hooks fire in every project.
`--scope project` patches `<project>/.claude/settings.json` instead, where
`<project>` is `--project <dir>` or, without it, the current directory;
`--project <dir>` on its own implies `--scope project`, and `--local`
switches the target to `.claude/settings.local.json`. The tracked
`settings.json` is the default because `settings.local.json` is
gitignored and per checkout, so it is absent from git worktrees of the
project; a clone without this install is unaffected, since every hook
command discards stderr and ends in `|| true`, so it simply no-ops. One
thing the tracked file does carry: the seven `permissions.allow` entries hold the
installer's absolute home path (for example
`Bash(bash /Users/you/.claude/bin/write_handoff.sh)`), so committing the
file publishes that path. `--local` keeps it out of git, at the cost of
not applying inside worktrees.

Without `--project`, the project is the git toplevel of the current
directory when it is inside a repo (Claude Code reads `.claude/` at the
project root, not in a subdirectory), else the current directory; the
choice is printed. The project directory is resolved to an absolute
physical path and must already exist; `.claude/` inside it is created
when missing. The
installer refuses (exit 2, nothing written) when the directory is
missing, when it is the handoff clone holding `install.sh` or any
directory inside it (the usual cause is running
`./install.sh --scope project` from inside the clone), when its `.claude/`
is `~/.claude` itself, and when `--scope user` is combined with
`--project` or `--local`. In both scopes the scripts and skills go into
`~/.claude/bin` and `~/.claude/skills` exactly as before, because the hook
commands point at `$HOME/.claude/bin`. A symlinked project settings file
is patched through its target, same as the user file.

Project-scope backups never go inside the project (a `.bak` next to a
tracked file is one `git add .` from being committed). They are written to
`~/.claude/handoff_settings_backups/<cksum of the project path>/settings.json.bak.<timestamp>`
(or `settings.local.json.bak.<timestamp>`), the path is printed, and an
aborted patch restores from it and names it. A file the run has just
created as `{}` gets no backup at all; an abort removes it again (or
empties it, if it was empty before). User scope keeps the historical
`settings.json.bak.<timestamp>` next to the file.

Each project-scope install is recorded in `~/.claude/handoff_projects`, one
line per wired file: the absolute project path, a tab, and the file name.
A repeat install adds no duplicate, and `--uninstall --scope project`
removes the line. A user-scope `--uninstall` prints every registered
project whose file still carries the hooks and warns that those hooks
will silently no-op (the scripts they call are being removed) until each
project is re-wired or uninstalled with
`./install.sh --uninstall --scope project --project <dir>`. While any
registered project is still wired, that uninstall also keeps the
per-machine HMAC secret (the projects sign with it) and says so; pass
`--remove-secret` to delete it anyway. The user-scope `--doctor` lists
registered projects whose file no longer carries the hooks (stale
entries), each with its uninstall command, which also works when the
directory is gone (a removed worktree): it then clears the registry line
and exits 0. Every printed command single-quotes its paths, so a project
path with a space can be pasted as is. When the user file is unwired but
the project (or a registered project) is, the doctor's "re-run" remedy
names the project-scope command rather than a bare `./install.sh`. When
several registered projects are wired and the scripts are missing, the
closing remedy prints one command and then lists every wired project (once
each, even when both of its settings files are wired) that the run also
repairs, since the scripts are shared.

`--uninstall --scope project [--project <dir>] [--local]` strips only
that project file (hooks, permissions, our `statusLine`, and a model pin
this installer wrote there). It never removes `~/.claude/bin`, the
skills, or the HMAC secret, since other projects on the machine share
them, and it says so in its output; a user-scope `--uninstall` is the
way to remove those. A `--model` pin in project scope is recorded in
`~/.claude/handoff-model-pin.project.<cksum of the settings path>`, one
record per project file, so it can never consume the user-scope record.
When the installer itself created the project settings file (it did not
exist before the install), the matching `--uninstall --scope project`
deletes the file again once only the empty `hooks` and `permissions`
skeleton is left. The install records a fingerprint of the file it
created in `~/.claude/handoff_settings_backups/`. The uninstall deletes the
file only when it is still byte-identical to what this installer last wrote
(and nothing but the empty skeleton is left after the strip), and never when
git tracks it, in the project's repository or in any other one (a dotfiles
repo the `.claude/` directory or the file links into). A file that existed
before the install, one you rewrote or added to since, and a tracked one
are kept, the last as the empty skeleton. If the record cannot be written,
the install warns and the uninstall leaves the skeleton. The
`<project>/.claude/` directory itself is never removed, even when the
install created it and it is empty: on some filesystems (FAT32) a
directory's identity cannot tell it from one you removed and recreated.
The record is trusted when the backup directory's `path` file names the
project, or when that file is absent (an install from before it existed);
a `path` file naming another project is left alone, since two paths can
share a cksum key. An install refuses a
dangling `.claude` link, or a settings file linked into a directory that
does not exist, before copying anything. An uninstall that cannot finish
(invalid JSON in the settings file, no jq) keeps the records and the
registry line and exits 1, so a re-run after the fix can complete.

`--doctor --scope project` checks the project file. Claude Code runs an
identical hook handler once even when several settings files define it,
so wiring in more than one file does not double fire. What the doctor
reports instead (and a project-scope install prints as a NOTE) is the
layout: it lists exactly which of the user file, the project's
`settings.json`, and its `settings.local.json` carry the hooks (the
project being `--project`, or in user scope the git toplevel of the
current directory, falling back to the directory itself). User-scope
wiring next to a project layout means the hooks fire in every project on
the machine, which the project-only layout exists to avoid; the remedy is
`./install.sh --uninstall --keep-secret`. Keep the secret: the
per-machine HMAC secret is shared by project-scope installs, and dropping
it would invalidate the signed handoffs in every wired project. A
user-scope uninstall also removes the shared scripts, so the doctor
prints the project install to re-run afterwards. When both project files
carry the hooks, the doctor names the extra one and the
`--uninstall --scope project --project <dir> [--local]` command that
removes it.

### Leftover plugin install (migration check)

Versions up to 0.19.0 also shipped as a Claude Code plugin. A plugin
install left in place after moving to `install.sh` runs its own hook
commands (from the plugin's directory) next to these scripts; the commands
differ, so Claude Code's identical-handler dedupe does not apply and
every hook runs twice. The installer (a `NOTE:`) and `--doctor` (a
`WARN`) both look for it, read-only: when Claude Code's
`installed_plugins.json` exists under `${CLAUDE_CONFIG_DIR:-~/.claude}`,
it must list this tool (a cache directory can outlive an uninstall, so
the cache alone would warn forever); with no such file, the plugin cache
directory decides. The message names the location and the two commands
that finish the migration (see the README's "Migrating from the plugin").
It is advisory: it never fails the install or the doctor.

### Install modes: symlink vs. copy

By default the bin scripts are **symlinked**, so a `git pull` in the
clone is live in the next session with no re-install. But if you install
from a **volatile checkout** — a `/tmp` worktree, a `git archive`
extract, a CI scratch dir — those symlinks dangle the moment the source
is cleaned up, and the hooks then silently no-op. So when the installer
detects a volatile `repo_root` (under `/tmp`, `/var/tmp`, `/dev/shm`,
`$TMPDIR`, or an mktemp-style `tmp.XXXX` path) it switches to **copy
mode** automatically and says so. A normal persistent clone always
symlinks.

```bash
./install.sh --copy      # force copy mode (snapshot; survives source deletion)
./install.sh --link      # force symlinks even from a volatile path
./install.sh --model 'opus[1m]'   # also pin "model" in settings.json (env: HANDOFF_MODEL)
./install.sh --doctor     # report any dangling/missing installed hooks (exit ≠0 if broken, or when jq fails to read a settings file)
```

**Model pin (new machines).** Claude Code's model choice lives in the
settings files on each machine, so a fresh install may default to a
model you did not pick. The window matters because the context nudge
measures against it: Opus 4.7 and later run at 1M, while Opus 4.6 and
Sonnet 4.6 run at 200k unless you pick the `[1m]` variant, which the bare
id does not record. The `--doctor` warning below names only the two ids it
can detect; a bare alias such as `opus` or `sonnet` may resolve to a 4.6
model on some providers (for example Microsoft Foundry for `opus`, the
Claude Platform on AWS for `sonnet`) and is not detected. `--model` pins the value
during install, but **never overwrites** a model you already set: a
differing request is reported and skipped. A plain install with no model
configured prints a one-line NOTE instead of leaving the gap silent, and
`--doctor` warns when the pinned model is a bare `claude-opus-4-6` or
`claude-sonnet-4-6` (it may be running at 200k). The one-liner for a new
machine: `./install.sh --model 'opus[1m]'`. `--model` writes the `model` key into
whichever settings file the scope selects (`~/.claude/settings.json`, or the
project's `.claude/settings.json` or `.claude/settings.local.json`).
`--uninstall` removes the key only if this installer set it and you never
changed it since.

If a path the installer manages already holds a symlink of **yours**
pointing somewhere else (a customized fork, a second clone, a dotfiles
manager), it is replaced — your file is never touched, and the old target
is appended to `~/.claude/handoff-install.log` so the wiring stays
recoverable. That log is append-only: an existing one is added to, never
rewritten, and `--uninstall` leaves it in place.

`HANDOFF_FORCE_SYMLINK=1` is the env-var escape hatch for the volatile
auto-copy. If a previous install left dangling links (e.g. you installed
from `/tmp`), re-run `./install.sh` from a persistent clone — or
`--copy` — to repair it; `--doctor` tells you whether you need to. As a
second line of defense, every SessionStart self-checks its own hook
links and prints a visible warning if any dangle.

## Updating

Because the install is symlink-based, updating the scripts is just:

```bash
cd ~/code/claude-code-handoff && git pull
```

No re-install needed. Edits in the repo are live in the next Claude
Code session. The exception is if a future release changes the hook
command string or adds a new hook — that's called out in
[`CHANGELOG.md`](../CHANGELOG.md), and re-running `./install.sh` after
`git pull` re-patches your settings.json.

Run `./install.sh --doctor` anytime to confirm every installed hook
still resolves (handy after moving or re-cloning the repo).

## Uninstall details

```bash
./install.sh --uninstall
```

Removes the symlinks and strips the patched hooks + permissions from
settings.json (backup first). The repo itself is untouched.

It leaves `~/.claude/handoff_projects` (the registry of project-scope
installs) and `~/.claude/handoff_settings_backups/` (the project-scope
backups and the records of files this installer created) in place on
purpose: they hold the state of project-scope installs, which a user-scope
uninstall does not remove. Delete them by hand once no project is wired.

It also deletes the per-machine HMAC secret at `~/.claude/handoff_secret`,
so no key material is left behind by a tool you just removed. Existing
signed handoffs then load as reference data instead of binding rules —
nothing breaks; re-installing and running `/handoff` re-signs them with a
fresh secret. That deletion is deliberately narrow: it only touches the
default path, only a regular file (never a symlink, never a directory),
and only when the content is exactly the 64-hex digest this tool
generates. A file of yours that happens to sit at that name, or a custom
`HANDOFF_SECRET_FILE` location, is reported and left alone.

While a registered project-scope install is still wired, the secret is
kept automatically (those projects sign with it; `--remove-secret` deletes
it anyway). If jq fails while reading a registered project's settings file
during that check, the uninstall cannot tell which projects still sign, so
it keeps the secret and the registry, prints an `ERROR` naming the file,
and exits 1. The settings and `bin/` links are already removed at that
point; fix jq or the named file and re-run the same `--uninstall` command.
A registered file that is empty or not a JSON object is not a jq failure:
it counts as a project that is no longer wired. jq failing while it makes
that distinction is one, and keeps the secret; so does a registered file
this process cannot read, and so does one that holds text that is not valid
JSON (its wiring is unknown until you fix it). All of these exit 1 and name
the file.

If the user-level settings file itself could not be stripped (invalid JSON,
or jq missing while the file has content), a user-scope `--uninstall` stops
before removing anything else: it prints `NOT done`, keeps the `bin/` links,
the skills and the secret so the hooks still wired there keep working, and
exits 1. Fix the file (or install jq) and re-run the same command. A missing
or empty settings file needs no jq and completes normally.

A completed project-scope `--uninstall` also removes the `path` record in
`~/.claude/handoff_settings_backups/<key>/` once no created-file marker is
left and the project's other settings file is not still registered. The
backups in that directory are kept.

Pass `--keep-secret` to skip that deletion entirely:

```bash
./install.sh --uninstall --keep-secret
```

Use this when you uninstall only to reinstall (for example moving the
wiring from user scope to `--scope project`, see the README's [Keeping
signed handoffs across a
reinstall](../README.md#keeping-signed-handoffs-across-a-reinstall)),
not when you're removing the tool for good. The secret is per-machine
identity, not per-install state, and every install reads it from the
same default path, so any already-signed `handoff_current.md` (and
anything in `handoff_history/`) keeps verifying as binding rules across
the reinstall instead of silently downgrading to reference data (issue
#65). A project-scope `--uninstall` never removes the secret, so the
flag has no effect there.

The skip message names the effective secret path it resolved before
printing, not always the default: with `HANDOFF_SECRET_FILE` set it
names that custom path and explains the override, and with no secret
file present at that location it reports "no secret file there;
nothing to keep" rather than claiming a preservation that didn't
happen (issue #82). `--keep-secret` still parses in plain-install and
`--doctor` modes too, so a wrapper script doesn't need to branch on
mode, but it only changes behavior under `--uninstall`; used
elsewhere it prints a one-line warning that it had no effect, and
`--help` documents that scope.

Everything else in your `settings.json` — your own hooks (including ones
co-located in the same event), permissions, `statusLine`, `env`, theme —
is preserved; uninstall only removes entries it can prove are its own.

## Release fence: multi-session e2e

Before any release, run the multi-session driver on the exact tree being
released and paste its results table into the release PR body:

```bash
bash tools/e2e_multi_session.sh <release-tree> <fresh-outdir>
```

It installs that tree for real into a throwaway HOME and project (the
installer runs with `HOME` and `CLAUDE_HOME` pointing into the jail, never
your own `~/.claude`), then replays sessions through the hook commands the
installer wrote: session A curates, B to J never curate, K only starts. The
variants cover Notes and Rules, Notes only, a linked worktree session, a
history pruned to one snapshot, and a 2000-byte SessionStart budget. Each
expected outcome (Notes and fences reaching every later session, history
counts, one pointer line per later session in A's kept doc, the worktree salvage) is a named
check; the driver exits 1 when any check fails, 2 on a usage or setup error,
and 0 only when every check held. `<outdir>/results.md` holds the table and
every check; per-call payloads, output and exit codes sit beside it. The
jails are removed when the run ends (`--keep-jails` keeps them for
debugging). It refuses a tree with uncommitted changes, since the fence is
a run on the exact release tree; `--allow-dirty` overrides that for
deliberate red runs on a modified copy.

It is not part of `./tests/run.sh` or CI: it sleeps on purpose between
writes (about two and a half minutes for all five variants) and needs jq,
git, openssl and perl. `--variant <name>` runs one variant. What it does
not cover (live Claude Code behaviour, the verbatim `|| true` hook strings,
concurrency) is listed in #203.

## What's in the repo

```
.
├── bin/
│   ├── write_handoff.sh           # snapshot script (skill + SessionEnd/PreCompact hooks); also rotates history
│   ├── handoff_session_start.sh   # SessionStart hook: cats current + previous-as-fallback + history pointer
│   ├── handoff_turn_append.sh     # Stop hook: per-turn dump + records transcript size
│   ├── handoff_ctx_check.sh       # UserPromptSubmit hook: flags /handoff past threshold; re-injects verified rules
│   ├── handoff_recover_tail.sh    # /handoff-recover helper: rescues crash-dropped final turns past the dump cursor
│   ├── handoff_statusline.sh      # statusLine command: status line + caches CC's own ctx numbers
│   ├── handoff_compact_reset.sh   # PostCompact hook: resets ctx sidecars for the freed window
│   ├── handoff_worktree_remove.sh # WorktreeRemove hook: salvages a removed worktree's handoff and raw dumps into the main checkout
│   └── handoff_provenance.sh      # sourced lib: HMAC signing/verification + BIND-region extraction + structural skeleton stamp (issue #42, H-A)
├── skills/
│   ├── handoff/
│   │   ├── SKILL.md               # /handoff slash command spec
│   │   └── README.md              # full docs: env vars, customization, limitations
│   ├── handoff-more/
│   │   └── SKILL.md               # /handoff-more slash command: load older handoffs into context
│   └── handoff-recover/
│       └── SKILL.md               # /handoff-recover slash command: retroactively compose Notes when the previous session crashed
├── docs/
│   ├── handoff-pattern.md         # design philosophy: the WRITE/READ discipline behind the tool
│   ├── install-split-v0.14-design.md  # design note: install.sh as a generated build artifact
│   └── reference.md               # this file
├── install.d/                     # install.sh SOURCE — contiguous slices, concatenated by tools/build-install.sh
│   ├── 00-preamble.sh
│   ├── 10-symlinks.sh
│   ├── 20-settings-patch.sh
│   ├── 30-settings-unpatch-doctor.sh
│   └── 40-main.sh
├── tools/
│   ├── build-install.sh           # concatenates install.d/*.sh -> install.sh + install.sh.sha256
│   └── e2e_multi_session.sh       # release-fence multi-session e2e driver (run before each release)
├── tests/                         # dependency-free bash test suite (./tests/run.sh)
├── install.sh                     # GENERATED: symlink + settings.json patcher (built from install.d/*.sh — do not edit directly)
├── install.sh.sha256              # GENERATED: sha256 of install.sh, for a future curl|bash consumer to verify
├── .github/workflows/ci.yml       # CI: tests (Linux, macOS), shellcheck, version sync, install.sh drift, and smaller gates
├── .gitattributes                 # forces LF line endings on *.sh
├── .gitignore
├── .shellcheckrc                  # shellcheck settings shared by CI and local runs
├── CHANGELOG.md
├── LICENSE                        # MIT
├── PRIVACY.md                     # privacy statement
├── README.md
└── VERSION                        # the current version, the single source of truth for releases
```
