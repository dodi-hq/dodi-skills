#!/usr/bin/env python3
"""Contents-list check (KPR-791, spec sections 4 and 5).

Every reference file over 100 lines opens with a contents list: its first `## `
section is `Contents` (or `Table of contents`) and holds at least two list
items. A reference file is any Markdown file under the skills root that is not
an entry point (a SKILL.md or a dispatched `*-prompt.md`).

Usage: check-skill-contents.py <skills-root>
Exit 0 when clean; 1 listing every file that fails.
"""
import re
import sys
from pathlib import Path

from _skilltree import all_md, is_entry_point, rel, report

LINE_LIMIT = 100
# The contents list "opens" the file: its heading is the first `## ` section and sits
# within this many lines (the `# ` title plus a short intro, nothing substantive).
OPENING_LINES = 15
LIST_ITEM = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+\S")


def check(root):
    problems = []
    for path in all_md(root):
        if is_entry_point(path):
            continue
        lines = path.read_text(encoding="utf-8").splitlines()
        if len(lines) <= LINE_LIMIT:
            continue
        first, first_at, items, in_first = None, 0, 0, False
        for n, line in enumerate(lines, 1):
            if line.startswith("## "):
                if first is None:
                    first, first_at, in_first = line[3:].strip(), n, True
                else:
                    break
            elif in_first and LIST_ITEM.match(line):
                items += 1
        name = rel(root, path)
        if first is None or first.lower() not in ("contents", "table of contents"):
            problems.append(f"{name}: {len(lines)} lines and no contents list "
                            "(its first `## ` section must be `Contents`)")
        elif first_at > OPENING_LINES:
            problems.append(f"{name}: the contents list starts at line {first_at}; it must open the file "
                            f"(within the first {OPENING_LINES} lines: title and a short intro only)")
        elif items < 2:
            problems.append(f"{name}: the contents list holds {items} item(s); needs at least 2")
    return problems


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    return report("contents", check(sys.argv[1]))


if __name__ == "__main__":
    sys.exit(main())
