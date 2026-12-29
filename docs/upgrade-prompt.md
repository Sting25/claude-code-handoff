# Upgrade Handoff for one project

Open Claude Code in the project you want to update. Copy the prompt below.
For a new setup, hooks go in your private project settings. Existing project
hooks stay in their current file. The commands and scripts are shared by
projects on this machine, so the prompt checks them for local edits first.

```text
Upgrade Claude Code Handoff from https://github.com/Sting25/claude-code-handoff
to the latest main for this project only. Use the lightweight defaults.
Preserve my personal settings, local changes, saved handoffs and crash recovery.

1. Confirm the target from the current project or worktree. If ambiguous,
   ask me. Use a separate clean checkout of upstream main for the installer.
   Record the commit. Do not reset, stash or pull over my working files.
   Check for Bash, jq, git and openssl. Do not print secrets or note contents.

2. Inspect only Handoff wiring in the user and project settings.json and
   settings.local.json, including any custom Claude home. Check for active
   legacy plugins and duplicate hooks. A permission, old backup or registry
   entry alone does not mean hooks are active. Keep the existing project
   settings file if wired. Otherwise use .claude/settings.local.json.
   Do not edit tracked team settings without my approval.

3. The installer shares scripts and skills across projects. Compare installed
   Handoff files with upstream versions. Preserve custom edits, wrappers,
   symlinks, status lines and overrides. If ownership is unclear, JSON is
   invalid, a file is redirected, or an upgrade would overwrite custom work,
   stop before writing and explain the specific conflict. Never broaden
   permissions beyond the installer's exact Handoff entries.

4. If global Handoff hooks are active, explain which other projects would
   lose automatic backups and ask before changing global behavior. Do not
   leave two sets running. Plan to remove only exact stock global Handoff
   entries after approval and backup. Preserve adjacent hooks and permissions.
   Never run a user-wide uninstall. If a plugin or custom command conflicts,
   show me the proposed change first. Leave other projects untouched.

5. Before writing, make a private, timestamped backup outside the repository
   of affected settings, installed Handoff files, registry and project
   handoff data. Preserve links and modes. Record checksums for current,
   pinned, history, worktree saves, raw logs and cursors. Check the signing
   key is unchanged without displaying or exporting it. Never delete or
   rotate my key, handoffs or backups. Do not edit CLAUDE.md, AGENTS.md,
   memory, model preferences, unrelated skills, plugins or shell profiles.

6. From the clean checkout set PROJECT to the absolute target. For a new
   or already private install run these commands. For existing project
   settings.json omit --local from both. Use --copy with a temporary
   checkout. For an existing linked install use --link instead of --copy
   only with a durable, verified source. Apply any approved scope migration
   after backup, before running the project doctor.
   Do not use bare install.sh, --model, --takeover or secret removal.

   bash install.sh --copy --scope project --project "$PROJECT" --local
   bash install.sh --doctor --scope project --project "$PROJECT" --local

7. Verify exactly one Handoff command per event across effective scopes.
   SessionStart, UserPromptSubmit, PreCompact and SessionEnd should have
   --brief. Stop, PostCompact and WorktreeRemove must remain wired. Check
   that any existing custom status line still works. Flag HANDOFF_MODE=full
   without changing my preferences. Compare unrelated JSON values, private
   data checksums and key identity before and after. Test save, restart and
   recovery only with synthetic data in a disposable project and home.
   Never run a test save or replay a real transcript in my project.

8. If verification fails, roll back only your own changes from the backup.
   Never overwrite newer work or restore stale logs over live data. Report
   the cause and anything still unresolved. On success report the commit,
   scope, backup location, checks and any remaining action. Remind me to
   restart Claude Code. Do not commit, push or upload my local files.
```
