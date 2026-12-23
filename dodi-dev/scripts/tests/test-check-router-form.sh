#!/usr/bin/env bash
# Unit test for scripts/check-router-form.py (KPR-791 router-form check):
# well-formed phased and mode routers pass; each missing part fails naming the
# part; a phased router whose phase table disagrees with `phase.sh get` fails.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-router-form.py"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# A fake plugin root carrying the real phase.sh, so the mapping is the real one.
mkdir -p "$tmp/root/scripts"
cp "$REPO_ROOT/dodi-dev/scripts/phase.sh" "$tmp/root/scripts/"

fail=0
rc=0; err=""
run() { # kind skill-dir
  rc=0
  err="$(python3 "$CHECK" "$1" "$2" "$tmp/root" 2>&1 >/dev/null)" || rc=$?
}
expect_pass() { # label kind dir
  run "$2" "$3"
  if [[ "$rc" -ne 0 ]]; then echo "FAIL $1: expected pass, got: $err" >&2; fail=1; fi
}
expect_fail() { # label kind dir needle
  run "$2" "$3"
  if [[ "$rc" -eq 0 ]]; then echo "FAIL $1: expected failure" >&2; fail=1
  elif [[ "$err" != *"$4"* ]]; then echo "FAIL $1: stderr lacks '$4': $err" >&2; fail=1; fi
}

phases=(ruling guard boot loop exit tree)
write_phased() { # dir : a well-formed drive-epic-shaped router
  local d="$1"
  rm -rf "$d"; mkdir -p "$d/phases"
  local p rows=""
  for p in "${phases[@]}"; do
    printf 'phase %s\n' "$p" > "$d/phases/$p.md"
    rows+="| \`$p\` | [phases/$p.md](phases/$p.md) | when in $p |"$'\n'
  done
  cat > "$d/SKILL.md" <<MD
---
name: drive-epic
description: fixture
---

# Fixture

## Contract

| Trigger | Outputs |
| --- | --- |
| a | b |

## Standing rules

- never merge an epic PR

## Phase table

| Phase | File | Enter when |
| --- | --- | --- |
${rows}
## Without the adapter

Run \`phase.sh get\`; with no record, re-declare. Skip the read when \`keepur-phase-brief:\` is present.
MD
}
write_mode() { # dir : a well-formed review-shaped router
  local d="$1"
  rm -rf "$d"; mkdir -p "$d/modes"
  printf 'm\n' > "$d/modes/a.md"
  cat > "$d/SKILL.md" <<MD
---
name: review
description: fixture
---

# Fixture

## Contract

intro

## Standing rules

- fresh context

## Mode table

| Mode | File |
| --- | --- |
| manual | [modes/a.md](modes/a.md) |

## Without the adapter

Pick the file from the mode table.
MD
}

edit() { # file python-expr(old,new)
  python3 - "$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
t = open(p).read()
assert old in t, "mutation anchor absent: " + old
open(p, "w").write(t.replace(old, new, 1))
PY
}

D="$tmp/drive-epic"; R="$tmp/review"

write_phased "$D"; expect_pass phased-ok phased "$D"
write_mode "$R";   expect_pass mode-ok mode "$R"

write_phased "$D"; edit "$D/SKILL.md" "## Contract" "## Overview"
expect_fail phased-no-contract phased "$D" "missing contract"
write_mode "$R"; edit "$R/SKILL.md" "## Contract" "## Overview"
expect_fail mode-no-contract mode "$R" "missing contract"

write_phased "$D"; edit "$D/SKILL.md" "## Standing rules" "## Rules"
expect_fail phased-no-rules phased "$D" "missing standing rules"
# Rules present but placed after the table: not first after the contract.
write_phased "$D"
python3 - "$D/SKILL.md" <<'PY'
import sys
t = open(sys.argv[1]).read()
rules = "## Standing rules\n\n- never merge an epic PR\n\n"
t = t.replace(rules, "", 1).replace("## Without the adapter", rules + "## Without the adapter", 1)
open(sys.argv[1], "w").write(t)
PY
expect_fail phased-rules-not-first phased "$D" "standing rules not placed first"

write_phased "$D"; edit "$D/SKILL.md" "## Phase table" "## Phases"
expect_fail phased-no-table phased "$D" "missing phase table"
write_mode "$R"; edit "$R/SKILL.md" "## Mode table" "## Modes"
expect_fail mode-no-table mode "$R" "missing mode table"

write_phased "$D"; edit "$D/SKILL.md" "## Without the adapter" "## Notes"
expect_fail phased-no-absent-mod phased "$D" "missing absent-mod instruction"
write_mode "$R"; edit "$R/SKILL.md" "## Without the adapter" "## Notes"
expect_fail mode-no-absent-mod mode "$R" "missing absent-mod instruction"
write_phased "$D"; edit "$D/SKILL.md" "with no record" "when empty"
expect_fail phased-absent-mod-no-record phased "$D" "no record"

# Rec 2: the table must agree with phase.sh get's mapping.
write_phased "$D"; edit "$D/SKILL.md" "[phases/loop.md](phases/loop.md)" "[phases/boot.md](phases/boot.md)"
expect_fail phased-table-disagrees phased "$D" "phase.sh get says"
write_phased "$D"; printf 'x\n' > "$D/phases/extra.md"
expect_fail phased-file-not-in-table phased "$D" "not in the phase table"
write_phased "$D"; edit "$D/SKILL.md" "| \`exit\` |" "| \`bogus\` |"
expect_fail phased-unknown-phase phased "$D" "phase.sh rejects"

# KPR-809: an "Also read" column may name further required reads, including
# other phase files; the one-file-per-row rule reads the File column only.
write_phased "$D"
python3 - "$D/SKILL.md" <<'PY'
import sys
t = open(sys.argv[1]).read()
t = t.replace("| Phase | File | Enter when |\n| --- | --- | --- |", "| Phase | File | Also read | Enter when |\n| --- | --- | --- | --- |", 1)
t = t.replace("| when in ", "| [phases/loop.md](phases/loop.md), [phases/boot.md](phases/boot.md) | when in ")
open(sys.argv[1], "w").write(t)
PY
expect_pass phased-also-read-column phased "$D"

# Complete section ordering: the table and the absent-mod section each placed
# out of order fail.
mv_section() { # file heading before-heading : move the heading's section ahead of before-heading
  python3 - "$1" "$2" "$3" <<'PY'
import re, sys
p, head, before = sys.argv[1:4]
parts = re.split(r"(?m)^(?=## )", open(p).read())
sec = next(s for s in parts if s.startswith("## " + head))
parts.remove(sec)
i = next(i for i, s in enumerate(parts) if s.startswith("## " + before))
parts.insert(i, sec.rstrip("\n") + "\n\n")
open(p, "w").write("".join(parts))
PY
}
write_phased "$D"; mv_section "$D/SKILL.md" "Phase table" "Contract"
expect_fail phased-table-before-contract phased "$D" "placed before the contract"
write_phased "$D"; mv_section "$D/SKILL.md" "Phase table" "Standing rules"
expect_fail phased-table-before-rules phased "$D" "placed before the standing rules"
write_phased "$D"; mv_section "$D/SKILL.md" "Without the adapter" "Contract"
expect_fail phased-absent-before-contract phased "$D" "absent-mod instruction placed before the contract"
write_phased "$D"; mv_section "$D/SKILL.md" "Without the adapter" "Phase table"
expect_fail phased-absent-before-table phased "$D" "absent-mod instruction placed before the phase table"
write_mode "$R"; mv_section "$R/SKILL.md" "Mode table" "Contract"
expect_fail mode-table-before-contract mode "$R" "placed before the contract"
write_mode "$R"; mv_section "$R/SKILL.md" "Without the adapter" "Mode table"
expect_fail mode-absent-before-table mode "$R" "absent-mod instruction placed before the mode table"

# Completeness is measured against phase.sh's own inventory: deleting a phase's
# table row together with its file still fails.
write_phased "$D"; rm "$D/phases/exit.md"
grep -v "^| \`exit\` |" "$D/SKILL.md" > "$D/SKILL.new" && mv "$D/SKILL.new" "$D/SKILL.md"
expect_fail phased-phase-deleted phased "$D" "phase.sh phase \`exit\` is missing from the phase table"
expect_fail phased-phase-deleted-file phased "$D" "has no file phases/exit.md"

# A link counts as its target: a mode table may name a sibling skill's file by a
# `../` path with a bare file name as the link text (KPR-809).
write_mode "$R"; printf 's\n' > "$tmp/shared-ref.md"
edit "$R/SKILL.md" "[modes/a.md](modes/a.md) |" "[modes/a.md](modes/a.md) | [shared-ref.md](../shared-ref.md) |"
edit "$R/SKILL.md" "| Mode | File |" "| Mode | File | Also |"
expect_pass mode-link-target-parent-path mode "$R"
write_mode "$R"; edit "$R/SKILL.md" "[modes/a.md](modes/a.md) |" "[modes/a.md](modes/a.md) | [gone.md](../gone-ref.md) |"
edit "$R/SKILL.md" "| Mode | File |" "| Mode | File | Also |"
expect_fail mode-link-target-missing mode "$R" "missing file: ../gone-ref.md"

# A mode table naming a missing file fails.
write_mode "$R"; rm "$R/modes/a.md"
expect_fail mode-missing-file mode "$R" "missing file"

# Mode router: standing rules missing / not first, and an absent-mod section
# that does not point at the mode table, each fail naming the part.
write_mode "$R"; edit "$R/SKILL.md" "## Standing rules" "## Rules"
expect_fail mode-no-rules mode "$R" "missing standing rules"
write_mode "$R"
python3 - "$R/SKILL.md" <<'PY'
import sys
t = open(sys.argv[1]).read()
rules = "## Standing rules\n\n- fresh context\n\n"
t = t.replace(rules, "", 1).replace("## Without the adapter", rules + "## Without the adapter", 1)
open(sys.argv[1], "w").write(t)
PY
expect_fail mode-rules-not-first mode "$R" "standing rules not placed first"
write_mode "$R"; edit "$R/SKILL.md" "Pick the file from the mode table." "Pick a file."
expect_fail mode-absent-mod-no-table mode "$R" "does not point at the mode table"

# --- KPR-808: the real routers (Testing Contract integration + critical flows) ---
SKILLS="$REPO_ROOT/dodi-dev/skills"
PLUGIN="$REPO_ROOT/dodi-dev"
real_pass() { # label kind dir
  rc=0; err="$(python3 "$CHECK" "$2" "$3" "$PLUGIN" 2>&1 >/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then echo "FAIL $1: $err" >&2; fail=1; fi
}
real_pass real-drive-epic-form phased "$SKILLS/drive-epic"
real_pass real-review-form mode "$SKILLS/review"

# Router ceiling: spec section 5 counting rule (words x 1.33, rounded up) <= 4000.
python3 - "$SKILLS/drive-epic/SKILL.md" "$SKILLS/review/SKILL.md" <<'PY' || fail=1
import math, sys
for p in sys.argv[1:]:
    est = math.ceil(len(open(p, encoding="utf-8").read().split()) * 1.33)
    if est > 4000:
        print(f"FAIL router-ceiling: {p} is {est} estimated tokens (> 4000)", file=sys.stderr)
        sys.exit(1)
PY

# Critical flows, evidenced by the router text (the checker pins structure, these
# pin the instruction order and branches).
python3 - "$SKILLS" <<'PY' || fail=1
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
bad = []
def need(cond, msg):
    if not cond: bad.append(msg)

d = (root / "drive-epic" / "SKILL.md").read_text()
m = re.search(r"(?ms)^## Without the adapter\n(.*)\Z", d)
need(m, "drive-epic: no Without the adapter section")
body = m.group(1) if m else ""
cc, _, other = body.partition("**On Codex and Grok Build**")
i_get = cc.find('phase.sh" get')
i_read = cc.find("Read that file, unless the marker")
i_redecl = cc.find("returns no record")
i_fail = cc.find("fall back to the phase table")
need(0 <= i_get < i_read < i_redecl < i_fail, "drive-epic: Claude Code steps not in get/read/re-declare/fallback order")
need("re-declare the phase you are in with `phase.sh set`" in cc and "(exit 3)" in cc, "drive-epic: re-declare is not tied to no record (exit 3)")
need("keepur-phase-brief: drive-epic/<phase>" in cc, "drive-epic: marker skip names no marker")
need("make no `phase.sh` call" in other and "phase table" in other, "drive-epic: Codex/Grok branch must use the table with no phase.sh call")
need("On Codex and Grok Build, read the phase file from the table with no `phase.sh` call" in d, "drive-epic: Step 0a Codex/Grok branch")
rows = [l for l in d.splitlines() if l.startswith("| `")]
ids = [re.match(r"\| `([a-z]+)`", l).group(1) for l in rows]
need(ids.index("ruling") < ids.index("guard"), "drive-epic: ruling row is not before guard")
s0a = re.search(r"(?ms)^## Step 0a .*?\n(.*?)^## ", d)
s0a = s0a.group(1) if s0a else ""
i_origin = s0a.find('successor.sh" origin --prompt')
i_ruling = s0a.find("`ruling` — the operator ran the drive-epic skill with the input `rule-coherence")
i_route = s0a.find("run the **Human-Ruling Resolution Route**")
i_stop = s0a.find("and **stop** — do **not** fall through to the guard")
i_other = s0a.find("Any other answer is a normal driver run: proceed to Step 0")
need(0 <= i_origin < i_ruling < i_route < i_stop < i_other, "drive-epic: Step 0a does not route rule-coherence before the guard")
need(d.index('drive-epic ruling') < d.index("drive-epic guard"), "drive-epic: ruling declared after guard")

r = (root / "review" / "SKILL.md").read_text()
mm = re.search(r"(?ms)^## Mode table\n(.*?)^## ", r)
rows = [l for l in mm.group(1).splitlines() if l.startswith("|")][2:]
need(len(rows) == 4, f"review: expected 4 mode rows, got {len(rows)}")
for l in rows:
    cells = [c.strip() for c in l.strip("|").split("|")]
    files = re.findall(r"\(([A-Za-z0-9._-]+\.md)\)", cells[1])
    need(len(files) == 1, f"review: mode row does not resolve to exactly one file: {cells[0]}")
    for f in files:
        need((root / "review" / f).is_file(), f"review: mode row names a missing file {f}")
labels = " ".join(l.split("|")[1] for l in rows)
for want in ("post-implementation", "pre-PR", "child-final", "child-PR"):
    need(want in labels, f"review: no mode row for {want}")
need("needs no `phase.sh` call" in r, "review: router does not say it needs no phase.sh call")
for b in bad: print("FAIL critical-flow: " + b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY

if (( fail )); then echo "check-router-form tests FAILED" >&2; exit 1; fi
echo "check-router-form tests ok"
