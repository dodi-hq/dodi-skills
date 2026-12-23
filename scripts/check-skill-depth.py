#!/usr/bin/env python3
"""Required-reading depth check (KPR-791, spec sections 4 and 5).

Required reading is one level deep, measured from every entry point. Entry
points are every SKILL.md and every dispatched worker prompt (`*-prompt.md`).
An entry point names each file it needs directly. Any other reference file may
cite another skill file only as background.

Convention: a line carrying `(background)` or `<!-- background -->` marks every
cite on that line as background; every other cite that resolves to a file in
the skills tree is required reading. A reference file reached as required
reading from an entry point that itself requires reading another file fails,
naming both, unless that entry point also names the second file directly (then
no read is two hops away from it). A cite of a SKILL.md is an invocation of another skill, not a
read, and is exempt; an entry point reached from another file is measured on its
own.

Usage: check-skill-depth.py <skills-root>
Exit 0 when clean; 1 listing every offending cite.
"""
import os
import re
import sys
from pathlib import Path

from _skilltree import all_md, is_entry_point, rel, report

CITE = re.compile(r"(?<![A-Za-z0-9_./-])([A-Za-z0-9_./-]+\.md)(?![A-Za-z0-9_-])")
BACKGROUND = re.compile(r"\(background\)|<!--\s*background\s*-->")


def resolver(root):
    files = [rel(root, p) for p in all_md(root)]

    def resolve(src, token):
        """The skill file `token` names when cited from `src`, or None."""
        base = str(Path(rel(root, src)).parent)
        for start in (base, ""):
            joined = os.path.normpath(os.path.join(start, token))
            if joined in files:
                return joined
        hits = [f for f in files if f.endswith("/" + token.lstrip("./"))]
        if len(hits) == 1:
            return hits[0]
        sib = [h for h in hits if str(Path(h).parent) == base]
        return sib[0] if sib else None

    return resolve


def required_cites(root, path, resolve):
    src = rel(root, path)
    out = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        if BACKGROUND.search(line):
            continue
        for m in CITE.finditer(line):
            target = resolve(path, m.group(1))
            if target and target != src:
                out.add(target)
    return out


def check(root):
    root = Path(root)
    resolve = resolver(root)
    mds = all_md(root)
    required = {rel(root, p): required_cites(root, p, resolve) for p in mds}
    entry = {rel(root, p) for p in mds if is_entry_point(p)}
    problems, seen = [], set()
    for e in sorted(entry):
        for f in sorted(required[e] - entry):
            for g in sorted(required[f]):
                if os.path.basename(g) == "SKILL.md" or (f, g) in seen or g in required[e]:
                    continue
                seen.add((f, g))
                problems.append(
                    f"{f}: requires reading {g} (reached from {e}). A reference file may "
                    f"cite another file only as background: name {g} as required reading "
                    f"of the entry point and mark this cite `(background)`")
    return problems


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    return report("depth", check(sys.argv[1]))


if __name__ == "__main__":
    sys.exit(main())
