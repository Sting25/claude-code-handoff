# Claude Code Handoff

Type `/handoff` before you finish a session. The next time you open Claude Code
in that project, it picks up your decisions, unfinished work and next step.

**Already using Handoff?** [Open the upgrade prompt](docs/upgrade-prompt.md)
and paste it into Claude Code in your project. It asks Claude to check for
personal edits and back up your handoffs before updating.

## Quick start

On macOS or Linux, open a terminal in your project folder. You’ll need
Git, Bash and `jq`.

```bash
git clone https://github.com/Sting25/claude-code-handoff.git ~/code/claude-code-handoff
bash ~/code/claude-code-handoff/install.sh --scope project --project "$PWD" --local
```

Restart Claude Code. This setup turns on automatic backups and startup notes
for this project only.

## Everyday commands

| Type | What happens |
|---|---|
| `/handoff` | Save a short brief for your next session. |
| `/handoff recover` | Choose a crashed session and preview the saved conversation. |
| `/handoff history` | Read an older brief. |

Backups stay in your project’s `.claude/` folder and may contain sensitive text.
[See what gets saved](PRIVACY.md).

[Setup and troubleshooting](docs/setup.md) · [Full reference](docs/reference.md) · [MIT license](LICENSE)
