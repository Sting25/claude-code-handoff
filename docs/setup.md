# Handoff setup and troubleshooting

[Quick start](../README.md#quick-start) · [Upgrade prompt](upgrade-prompt.md) · [Reference](reference.md)

Run the commands below from the Handoff checkout. Replace `~/code/myapp`
with the project you want to update. If you followed the quick start,
use `--local` when you check, update or remove your project install.

## Troubleshooting

- **No brief on startup?** Run `bash install.sh --doctor --scope project --project ~/code/myapp --local`
  and restart Claude Code in that project. Omit `--local` for shared project settings.
- **Two reminders?** Check whether both your user and project settings
  run the hooks. Use the [upgrade prompt](upgrade-prompt.md) to review them.
- **Session ended unexpectedly?** Run `/handoff recover` and choose the
  session. If the saved brief is missing, try `/handoff history` too.
- **Older commands** `/handoff-recover` and `/handoff-more` still work.

## What changes in brief mode

- One explicit save writes a signed snapshot and archives the previous
  curated handoff (five by default). Only the brief and short verified
  constraints load on a fresh start or clear. Resume, fork and compact
  events do not inject the handoff again.
- Skills are user-invoked. A single UI reminder appears at 75% of the
  live meter, or 100,000 measured input tokens without a usable meter.
  PostCompact resets the reminder. You decide when to save.
- The Stop hook keeps the existing per-turn backups. A crash before Stop
  can leave more text in Claude Code's transcript. Recovery reads beyond
  the saved cursor. The preview is capped at 4 KiB from each source.
  Saved files are never shortened by the preview. Ask to save the
  recovered summary when ready.
- If a brief is missing or damaged, use history or recovery. Work that
  never reached either the transcript or the backup cannot be recovered.
  Review [privacy and retention](../PRIVACY.md) before sharing any logs.
- The [cross-session overwrite guard](reference.md#cross-session-overwrite-guard)
  remains active. A busy or changed handoff stops a brief save. Check
  the other session before retrying.

To keep the earlier hook behavior, export `HANDOFF_MODE=full` before
starting Claude Code. The slash commands stay lightweight in both modes.

## Measuring context

In an isolated replay of one fresh start, 17 prompts and one save, the
handoff contributed **1,373 characters**, down from **38,290** (96.4%).
This measures hook text and skill source. It excludes the conversation,
tool calls, generated notes and Claude's own formatting. Token counts
and cost depend on the model and session.

Reproduce against the same baseline from the repository root with Python 3.
The script runs both installers in temporary homes. Use trusted checkouts.

```bash
git worktree add --detach ../handoff-before ee61844ecf341b2e626928c6c627d349fdc83d4e
python3 tools/measure_context.py ../handoff-before
git worktree remove ../handoff-before
```

## Install

### Shared project settings

```bash
./install.sh --scope project --project ~/code/myapp
```

What that does:

- Links the scripts into `~/.claude/bin` and the skills into
  `~/.claude/skills`.
- Writes seven hooks, a status line, and seven permission entries into
  `~/code/myapp/.claude/settings.json`.
- Backs that file up first, and leaves your own settings alone.
- Does not touch `~/.claude/settings.json`.

It is safe to run again. Repeat it for each project that should have
the handoff; they all share the same scripts.

Good to know:

- **Run it from inside the project** and you can drop `--project`.
- **Only wired projects run the hooks.** The three slash commands are
  installed for your user, but they do nothing useful in a project
  that is not wired.
- **Git worktrees of the project are covered** when the hooks live in
  `.claude/settings.json`.
- **Collaborators install it themselves.** The shared project settings
  refer to scripts that must be installed on each machine.

### Private project settings (quick start)

The project's `settings.json` ends up with your home directory path in
its permission entries. If you would rather not commit that:

```bash
./install.sh --scope project --project ~/code/myapp --local
```

This writes to `.claude/settings.local.json`. Keep that file out of Git.
Repeat the install in each worktree where you want the hooks to run.

### Every project on the machine

```bash
./install.sh
```

With no scope flag, the hooks go into `~/.claude/settings.json` and run
in every project. Skip this if you want the tool in one project only.
The doctor warns you when both your user file and a project file carry
the hooks.

### Check, update, uninstall

[Copy the project upgrade prompt](upgrade-prompt.md) into Claude Code
from the project you want to update. It checks for personal edits, backs
up your handoffs and asks before moving global hooks.

- Run `./install.sh --doctor` to check user settings. Add the project
  and scope flags you installed with to check a single project.
- To update, run `git pull --ff-only` in a clean clone, then re-run the
  installer with the same project path, scope and `--local` choice.
  Restart Claude Code to load the changes.
- To remove a private project install, run
  `./install.sh --uninstall --scope project --project ~/code/myapp --local`.
  Omit `--local` for a shared project install. The shared scripts, skills
  and signing key stay available for other projects.
- Before running a user-wide uninstall, read the
  [uninstall details](reference.md#uninstall-details). It can delete your signing key.

A few install options you will rarely need:

- Installing from a temporary path (`/tmp`, a CI scratch directory)
  switches to copying the files, since links would dangle. Copies do
  not update on `git pull`, so re-run the installer after pulling.
- `--copy` and `--link` force one mode or the other.
- `--model 'opus[1m]'` pins the model on a new machine.

More in [install internals](reference.md#install-internals).

### Keeping signed handoffs across a reinstall

A full `./install.sh --uninstall` deletes the signing key at
`~/.claude/handoff_secret`, so that no key material is left behind by a
tool you removed.

- If a registered project is still wired, the key is kept, because
  that project signs with it. The uninstall tells you so.
  `--remove-secret` deletes it anyway.
- If you are uninstalling only to reinstall (for example, to move from
  every-project to one-project wiring), use
  `./install.sh --uninstall --keep-secret`. Your existing handoffs keep
  verifying.
- Without `--keep-secret`, existing signed handoffs still load. Brief mode omits their unverified rules, and
  `/handoff` signs new ones with a fresh key.
- A project-scope uninstall never removes the key.

### Checking the installer checksum

`install.sh` is generated from the files in `install.d/` by
`tools/build-install.sh`. CI rebuilds it and compares on every change,
and it ships with a checksum.

To verify a downloaded copy, get `install.sh.sha256` from the same tag
and run this check in the checkout before installing. The installer
also needs the scripts and skills from that checkout.

```bash
shasum -a 256 -c install.sh.sha256
```

A mismatch means a corrupted or tampered download, so do not run it.
Both files travel the same channel, which means this catches
corruption and casual tampering, not a fully compromised host.

### Migrating from the plugin

If you installed version 0.19 or earlier as a Claude Code plugin, follow
these steps to switch to the current installer.

1. Remove the plugin at the scope you installed it with.
   `claude plugin list` shows the scope. For a global install:

   ```bash
   claude plugin uninstall claude-code-handoff@claude-code-handoff --scope user
   ```

   For a per-project install, run it from inside the project (use
   `--scope local` if that is how you installed it):

   ```bash
   cd <dir>
   claude plugin uninstall claude-code-handoff@claude-code-handoff --scope project
   ```

2. Remove the marketplace entry:

   ```bash
   claude plugin marketplace remove claude-code-handoff
   ```

3. Install the scripts and wire the project:

   ```bash
   ./install.sh --scope project --project <dir>
   ```

The signing key is the same file the plugin used, so handoffs it
signed keep verifying after the switch. Until the plugin is removed,
the installer and `./install.sh --doctor` remind you, because both
sets of hooks would otherwise run on every event.

## What it needs

- **`bash` and `jq`.** The installer refuses to run without `jq`.
- **Linux or macOS.** CI runs the tests on Linux (bash 5) and macOS
  (bash 3.2 with the BSD tools), and both must pass. Windows through
  Git Bash or WSL is untested.

Three more tools are used when they are present:

- **`git`:** outside a git repository the snapshot leaves out the git
  sections and treats the project directory as the root.
- **`openssl`:** without it brief mode omits unverified rules and labels
  the notes as unverified.
- **`perl`:** without it the per-turn backups keep some transcript
  noise that would otherwise be stripped.

## How it works

The installer wires seven hooks into the project's settings file:

| Hook | What it does |
|---|---|
| `SessionStart` | Loads brief notes and verified constraints on startup or clear. |
| `Stop` | Appends the finished turn to a backup and records context usage. |
| `UserPromptSubmit` | Shows the nudge toward `/handoff` as context fills. |
| `SessionEnd` | Preserves the brief and salvages linked worktree backups. |
| `PreCompact` | Also salvages linked worktree backups before compaction. |
| `PostCompact` | Resets the context measurements so the freed window counts as fresh. |
| `WorktreeRemove` | Saves a removed worktree's handoff and turn backups into the main checkout. |

The handoff itself is a Markdown file at
`.claude/handoff_current.md` in your project. When a new handoff
replaces one you wrote, the old one is archived in
`.claude/handoff_history/`.

## Configuration

The defaults suit a normal single-repo project. Everything else is set
through `HANDOFF_*` environment variables in your shell rc file
(`~/.bashrc`, `~/.zshrc`), for example:

- how many old handoffs to keep,
- how eagerly the nudge fires,
- whether trusted rules are enabled.

The variables are documented in
[docs/reference.md](reference.md) and in
[skills/handoff/README.md](../skills/handoff/README.md).

## Related guides

- [docs/reference.md](reference.md): the full reference. Each
  path in detail, context tracking, the status line, retention,
  pinned context, the signing design, and install internals.
- [docs/handoff-pattern.md](handoff-pattern.md): the thinking
  behind it. Why state lives on the filesystem and the handoff carries
  only what the filesystem cannot.
- [skills/handoff/README.md](../skills/handoff/README.md): the skill
  itself, its environment variables, and its limits. The main one:
  Claude Code cannot force a session restart at a context threshold,
  so starting the new session is still up to you.
- [PRIVACY.md](../PRIVACY.md): what the tool reads and writes, and where.

## Developing

- A symlink install means your edits are live right away.
- Run the tests with `./tests/run.sh`. They need only bash and git;
  tests that need `jq` or `openssl` skip themselves when the tool is
  missing.
- Each test file is a standalone `tests/test_*.sh`. New changes ship
  with a test.
- If you change a hook command or add a hook or permission entry, say
  so in `CHANGELOG.md`, so people know to re-run `./install.sh` after
  pulling.
- Before a release, run `tools/e2e_multi_session.sh` on the release
  tree. See [the reference](reference.md) for what it checks.
