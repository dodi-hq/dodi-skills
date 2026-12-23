"""Shared helpers for the skill structure checks (KPR-791)."""
import sys
from pathlib import Path


def all_md(root):
    return sorted(p for p in Path(root).rglob("*.md") if p.is_file())


def is_entry_point(path):
    """A SKILL.md, or a dispatched worker prompt a worker receives whole."""
    return path.name == "SKILL.md" or path.name.endswith("-prompt.md")


def rel(root, path):
    return str(Path(path).relative_to(root))


def report(label, problems):
    for p in problems:
        print(f"skill {label}: {p}", file=sys.stderr)
    return 1 if problems else 0
