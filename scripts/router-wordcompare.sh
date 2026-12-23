#!/usr/bin/env bash
# On-demand word-level before/after comparison for a restructured router skill.
# Usage: router-wordcompare.sh <base-ref> <head-ref>
# For each of drive-epic and review: every word of the baseline SKILL.md at
# <base-ref> must still appear (as a multiset) in SKILL.md at <head-ref> plus the
# files added between the refs under that skill directory, except the allowlist.
# Prints a removed-word summary; exits 1 when words were lost beyond the allowlist.
# Evidence tool, not a regression test: it is deliberately not under tests/.
set -euo pipefail
[ "$#" -eq 2 ] || { echo "usage: $0 <base-ref> <head-ref>" >&2; exit 2; }
TOP="$(git rev-parse --show-toplevel)"
python3 - "$TOP" "$1" "$2" <<'PY'
import collections, subprocess, sys
top, base, head = sys.argv[1:4]
def git(*a):
    return subprocess.run(["git", "-C", top, *a], capture_output=True, text=True, check=True).stdout
# Words legitimately removed: cross-reference direction words, retitled headings,
# the re-pathed clean-park link text, and KPR-808 final-round pointer rewordings.
ALLOW = collections.Counter({
    "(below)": 1, "Conditions": 1, "Mode)": 1, "Rules": 1, "above.": 2, "audit.": 1,
    "below": 2, "below).": 1, "rest.": 1, "test).": 1,
    "park](../epic-orchestrator/clean-park.md)": 3,
    "refresh-park,": 1, "Park,": 1, "**fence**,": 1, "following": 1, "sequence": 1,
})
bad = False
for skill in ("drive-epic", "review"):
    d = f"dodi-dev/skills/{skill}"
    old = git("show", f"{base}:{d}/SKILL.md")
    added = git("diff", "--name-only", "--diff-filter=A", base, head, "--", d).split()
    new = "\n".join(git("show", f"{head}:{f}") for f in [f"{d}/SKILL.md", *added])
    removed = collections.Counter(old.split()) - collections.Counter(new.split())
    extra = removed - ALLOW
    print(f"{skill}: removed={dict(removed)} beyond-allowlist={dict(extra)}")
    if extra:
        bad = True
sys.exit(1 if bad else 0)
PY
