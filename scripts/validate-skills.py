#!/usr/bin/env python3
"""Keep the plugin small and whole. Run from the repository root.

- every skill has a name matching its folder, a one-line description that says when to use it, and stays
  within its size limit (estimated tokens = words x 1.33);
- every script, skill and file a skill names exists, and so does every script command it shows;
- the workflow scripts together stay under their line limit;
- the routing table answers for every tier the complexity settings use, with a reviewer from another vendor;
- AGENTS.md stays under 4 KB, since harnesses load it into every session.
"""
import json
import math
import re
import subprocess
import sys
from pathlib import Path

LIMITS = {"brainstorm": 2000, "assess": 2000, "program": 1500, "drive": 3000, "mature": 2500, "deliver": 2500,
          "review": 2500, "file-ticket": 600, "plugin-release": 400}
SCRIPT_LINES = 5000
RELEASE_ONLY = {"plugin_release.py", "plugin-release.sh"}  # run by hand to release, never by the workflow

plugin, errors = Path("dodi-dev"), []
skills, scripts = plugin / "skills", plugin / "scripts"
if {p.name for p in skills.iterdir()} != set(LIMITS):
    errors.append("the skill folders and LIMITS in this file name different skills")
for path in sorted(skills.glob("*/SKILL.md")):
    text, name = path.read_text(), path.parent.name
    m = re.match(r"---\n(.*?)\n---\n", text, re.S)
    head = dict(line.split(": ", 1) for line in m.group(1).splitlines()) if m else {}
    if head.get("name") != name or not set(head) <= {"name", "description", "model"}:
        errors.append("%s: frontmatter must hold name (%s), description and optionally model" % (path, name))
    if not 0 < len(head.get("description", "")) <= 1024 or "Use when" not in head.get("description", ""):
        errors.append("%s: the description must say when to use the skill, in at most 1,024 characters" % path)
    size = math.ceil(len(text.split()) * 1.33)
    if size > LIMITS.get(name, 0):
        errors.append("%s: about %d tokens, over its limit of %d" % (path, size, LIMITS.get(name, 0)))
    for script, command in re.findall(r"\b([a-z_-]+\.(?:py|sh))\b(?: ([a-z]+))?", text):
        if not (scripts / script).exists():
            errors.append("%s names %s, which does not exist" % (path, script))
        elif command and script in ("track.py", "lane.py", "epic.py", "models.py"):
            usage = subprocess.run([sys.executable, "-B", str(scripts / script), "--help"], capture_output=True, text=True).stdout
            if "%s %s" % (script, command) not in usage:
                errors.append("%s names `%s %s`, which is not a command" % (path, script, command))
    for other in re.findall(r"dodi-dev:([a-z-]+)|(?:the|with) `([a-z-]+)` (?:skill|on)", text):
        if not (skills / (other[0] or other[1])).exists():
            errors.append("%s names the skill %s, which does not exist" % (path, other[0] or other[1]))
lines = sum(len(p.read_text().splitlines()) for p in scripts.iterdir()
            if p.suffix in (".py", ".sh") and p.name not in RELEASE_ONLY)
if lines > SCRIPT_LINES:
    errors.append("the workflow scripts hold %d lines, over the limit of %d" % (lines, SCRIPT_LINES))

sys.dont_write_bytecode = True
sys.path.insert(0, str(scripts))
import models  # noqa: E402
for level, rule in json.loads((plugin / "config" / "workflow.json").read_text())["complexity"].items():
    for seat in ("plan", "code"):
        if not models.candidates(rule[seat], cli="claude"):
            errors.append("no Claude model for the %s seat of a %s ticket" % (seat, level))
    for seat in ("review", "coherence"):
        gate = "review-final" if rule[seat] == "Frontier" else "review-early"
        for vendor in ("anthropic", "openai", "xai"):
            if not models.candidates(rule[seat], gate, not_vendor=vendor):
                errors.append("no %s reviewer for a %s ticket written by %s" % (seat, level, vendor))
if len(Path("AGENTS.md").read_bytes()) > 4096:
    errors.append("AGENTS.md is over 4 KB")
if errors:
    sys.exit("\n".join(errors))
print("skills ok: %d skills, %d workflow script lines" % (len(LIMITS), lines))
