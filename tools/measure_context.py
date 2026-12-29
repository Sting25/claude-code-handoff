"""Replay installed hooks in disposable projects. Run only with trusted source trees."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parents[1]
NOTE = ("Goal: make retries safe. Use a request ID to prevent duplicate charges. "
        "Tests: 12 passed, timeout path untested. Next: simulate a timeout in tests/retry.py.")
RULE = "Keep migrations paused until the staging test passes."


def run(tree, root):
    project = root / "project"
    home = root / "home"
    project.mkdir(parents=True)
    home.mkdir()
    env = dict(PATH=os.environ["PATH"], HOME=str(home), GIT_CONFIG_NOSYSTEM="1",
               GIT_CONFIG_GLOBAL=os.devnull, GIT_AUTHOR_NAME="Test", GIT_COMMITTER_NAME="Test",
               GIT_AUTHOR_EMAIL="test@example.invalid", GIT_COMMITTER_EMAIL="test@example.invalid")

    def call(*args, data=""):
        p = subprocess.run(args, input=data, cwd=project, env=env, text=True,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        if p.returncode:
            raise RuntimeError(f"{args[0]} failed: {p.stderr}")
        return p.stdout

    call("git", "init", "-q")
    call("git", "commit", "-qm", "fixture", "--allow-empty")
    call("bash", str(tree / "install.sh"), "--copy", "--scope", "project",
         "--project", str(project), "--local")
    settings = json.loads((project / ".claude/settings.local.json").read_text())
    env["CLAUDE_PROJECT_DIR"] = str(project)
    writer = str(home / ".claude/bin/write_handoff.sh")
    call("bash", writer, "--session-id", "previous")
    doc = project / ".claude/handoff_current.md"
    content = re.sub(r"<!-- HANDOFF_PLACEHOLDER:.*?(?=<!-- HANDOFF_SKEL_HMAC:)",
                     NOTE + "\n", doc.read_text(), flags=re.S)
    doc.write_text(re.sub(r"<!-- HANDOFF_RULES_PLACEHOLDER.*?-->", RULE, content))
    call("bash", writer, "--session-id", "previous", "--restamp")

    def hook(event, **extra):
        cmd = (settings["statusLine"]["command"] if event == "statusLine"
               else settings["hooks"][event][0]["hooks"][0]["command"])
        payload = dict(session_id="probe", cwd=str(project), hook_event_name=event, **extra)
        return call("bash", "-c", cmd, data=json.dumps(payload))

    scores = {}
    for source in ("startup", "resume", "fork", "compact"):
        out = hook("SessionStart", source=source)
        if source == "startup" and (NOTE not in out or RULE not in out):
            raise RuntimeError(f"missing decision or constraint: {out[:400]}")
        scores[source] = len(out)
    scores["prompts"] = scores["notices"] = 0
    for pct in range(10, 91, 5):
        usage = dict(context_window_size=1000000, used_percentage=pct,
                     total_input_tokens=pct * 4000, current_usage=dict(input_tokens=pct * 4000))
        meter = hook("statusLine", model=dict(id="claude-opus-5-6"), context_window=usage)
        if "ctx " not in meter and "meter " not in meter:
            raise RuntimeError("no live meter")
        out = hook("UserPromptSubmit", prompt="Continue")
        if out.startswith("{") and set(json.loads(out)) == {"systemMessage"}:
            scores["notices"] += 1
        else:
            scores["prompts"] += len(out)
    scores["descriptions"] = 0
    for name in ("handoff", "handoff-more", "handoff-recover"):
        path = home / ".claude/skills" / name / "SKILL.md"
        _, header, body = path.read_text().split("---\n", 2)
        if "disable-model-invocation: true" not in header:
            scores["descriptions"] += len(re.search(r"(?m)^description: (.*)", header)[1])
        scores[name] = len(body)
    # Count one fresh start, one copy of eligible descriptions, 17 submits
    # and one /handoff body. Exclude other scenarios, UI messages and tools.
    scores["automatic"] = scores["startup"] + scores["prompts"] + scores["descriptions"]
    scores["with_save"] = scores["automatic"] + scores["handoff"]
    return scores


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 tools/measure_context.py /path/to/trusted/baseline")
    with tempfile.TemporaryDirectory() as tmp:
        scratch = Path(tmp).resolve() / "fixture"
        before = run(Path(sys.argv[1]).resolve(), scratch)
        shutil.rmtree(scratch)
        after = run(HERE, scratch)
    print("Characters (notices are counts)     before    after    saved")
    for key, old in before.items():
        new = after[key]
        pct = f"{1 - new / old:.1%}" if old and key != "notices" else "-"
        print(f"{key:32} {old:8} {new:8} {pct:>8}")
    if (any(after[k] for k in ("resume", "fork", "compact", "prompts", "descriptions"))
            or after["notices"] != 1 or after["startup"] > 1200 or after["handoff"] > 2000):
        sys.exit("brief mode budget or reminder behavior regressed")
