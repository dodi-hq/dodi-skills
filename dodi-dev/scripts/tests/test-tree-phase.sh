#!/usr/bin/env bash
# KPR-785 Task 2.5 — drive-epic's `tree` phase (KPR-774 § 11): phase.sh maps
# it, the router form check passes over it, the router's budget is not raised
# (it is paid for from existing router text), the phase file routes every row
# tree-step.sh can name for a root or a sub-epic (1 never reaches it) and
# evaluates the park trigger at each completed step with the next row's work
# (Rec 4), and no live single-active-epic wording remains (one active tree).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DS="$(cd "$HERE/../../.." && pwd)"
SK="$DS/dodi-dev/skills"
fail() { echo "FAIL $*" >&2; exit 1; }

# --- phase.sh maps tree ----------------------------------------------------
home="$(mktemp -d)"; trap 'rm -rf "$home"' EXIT; chmod 700 "$home"
PH="$DS/dodi-dev/scripts/phase.sh"
KPR_PHASE_HOME="$home" bash "$PH" set k drive-epic tree --epic KPR-1 --run r1
got="$(KPR_PHASE_HOME="$home" bash "$PH" get k)"
grep -qx 'file=skills/drive-epic/phases/tree.md' <<<"$got" || fail "phase.sh get: $got"
grep -qx 'tree' <<<"$(bash "$PH" phases drive-epic)" || fail "phase.sh phases lacks tree"

# --- router form over the tree phase; the budget not raised ---------------
python3 "$DS/scripts/check-router-form.py" phased "$SK/drive-epic" "$DS/dodi-dev" || fail "router form"
python3 - "$SK/drive-epic/SKILL.md" "$DS/skill-budgets.json" <<'PY' || fail "router budget"
import json, math, sys
words = len(open(sys.argv[1]).read().split())
budget = json.load(open(sys.argv[2]))["budgets"]["drive-epic"]
tokens = math.ceil(words * 1.33)
# 1800 was the ratchet base (KPR-809; KPR-785 added the tree row within it);
# KPR-796 (Task 17, spec § 7 Budgets) lowered it to 1790; KPR-869 (§ 10
# Skills) to its measured 1785.
assert budget == 1785, "the drive-epic budget moved: %d" % budget
assert tokens <= budget, "drive-epic measures %d of %d" % (tokens, budget)
PY

# --- the phase file routes every row it can be handed ----------------------
tree="$(cat "$SK/drive-epic/phases/tree.md")"
python3 - "$tree" <<'PY' || fail "tree.md does not route every row"
import re, sys
text = sys.argv[1]
table = [l for l in text.splitlines() if l.startswith("| ") and not l.startswith("| ---")][1:]
named = set()
for row in table:
    cell = row.split("|")[1]
    for a, b in re.findall(r"(\d+)(?:–(\d+))?", cell):
        named.update(range(int(a), int(b or a) + 1))
# KPR-869 § 6: rows 5 and 25 are retired and never routed (never renumbered).
missing = sorted(set(range(3, 28)) - {5, 25} - named)
assert not missing, "rows with no route: %s" % missing
assert not named & {5, 25}, "a retired row is routed: %s" % sorted(named & {5, 25})
PY
for want in 'tree-step.sh eval' 'tree-write.sh' '--active-lanes 0' 'the `work=` of the row `tree-step.sh` names next' \
            'tree-write.sh sync-hold <root>' 'tree-write.sh main-sync <root>' '../../epic-orchestrator/conflict-resolver-prompt.md' \
            'tree-write.sh discard <subject>' 'tree-write.sh strip-ready-to-land <sub> --epic <root>' 'The root-sync hand-back, the strip alone' \
            'tree-write.sh sync-merge <sub> --epic <sub>' 'tree-write.sh sync-review <root>' 'tree-write.sh discard <sub> --epic <sub>' \
            '../../implement/implementer-prompt.md' '../../review/review-prompt.md' '`Capable, none, gate: review-early`'; do
  grep -qF -- "$want" <<<"$tree" || fail "tree.md lacks: $want"
done
# Final r1 (I1): only what an approve or redirect decided is exempt; a reject
# or a stale approve classifies every region afresh, so a canon touch holds again.
grep -qF 'under a `reject`, or when the approved resolution no longer applies (`fact.sync-stale-resolution`), classify every region afresh' \
  "$SK/epic-orchestrator/conflict-resolver-prompt.md" || fail "conflict-resolver: the reject/stale exemption is not narrowed"
# Final r1 (I2): a corrective sub-epic's outline is the ruling's, read from its own description.
for f in outline-check-prompt.md gate1-package-prompt.md; do
  grep -qF '`## Outline (from the ruling)` section' "$SK/epic-orchestrator/$f" || fail "$f: no corrective-outline input"
done
# Review r1: every full tree-write.sh example carries the required --run (a
# command without it exits 2, `--run is required`).
python3 - "$tree" <<'PY' || fail "a tree-write.sh example lacks --run"
import re, sys
spans = [s for s in re.findall(r"`(tree-write\.sh [^`]*)`", sys.argv[1]) if "--epic" in s]
assert spans, "no full tree-write.sh example"
bad = [s for s in spans if "--run <run>" not in s]
assert not bad, "missing --run: %s" % bad
PY
grep -qF '| `tree` | [phases/tree.md](phases/tree.md) |' "$SK/drive-epic/SKILL.md" || fail "router: no tree row"
# KPR-869 § 6: no cross-epic hand-off remains in any phase or tool description.
! grep -rqF -- '--from <' "$SK/drive-epic" || fail "drive-epic: a cross-epic --from hand-off remains"
! grep -rqE 'mark-subepic|mark-root|subepic-start' "$SK/drive-epic" "$DS/dodi-dev/hooks/adapter/tools.js" || fail "a retired hand-off mark is still named"
grep -qF 'enters `tree`' "$SK/drive-epic/phases/boot.md" || fail "boot.md: no tree routing"
grep -qF 'Sub-epic seam check' "$SK/drive-epic/phases/loop.md" || fail "loop.md: no seam check"
# Review r2: row 2 (work=pending-human) escalates from the guard instead of
# taking the no-work exit, and a sub-epic at row 2 boots into `tree` (its hard
# stop), never `loop`. The guard reads tree-step.sh's actionable= answer.
python3 - "$SK/drive-epic/phases/guard.md" "$SK/drive-epic/phases/boot.md" <<'PY' || fail "row 2 routing"
import sys
g, b = open(sys.argv[1]).read(), open(sys.argv[2]).read()
assert "actionable exactly when it prints `work=dispatchable`" not in g, "guard: work=dispatchable alone"
# KPR-796 § 3: the order lives in tree-step.sh actionable (row 2 is its step 1);
# the guard routes its escalate step, writing nothing.
assert "scripts/tree-step.sh actionable <epic-id> --origin" in g, "guard: Step 0 does not ask tree-step.sh actionable"
assert "- `escalate` → escalate and exit, writing nothing." in g, "guard: no escalate route"
assert "row is not 27; a flat epic and a row-27 sub-epic enter `loop`" in b, "boot: a row-2 sub-epic enters loop"
PY

# --- no live single-active-epic wording -------------------------------------
hits="$(grep -rniE 'single[- ]active[- ]epic|single active epic|second signed-off epic' "$SK" "$DS/DOCTRINE.md" "$DS/dodi-dev/README.md" "$DS/templates" || true)"
[[ -z "$hits" ]] || fail "live single-active-epic wording remains:
$hits"
grep -qF 'One active tree' "$SK/drive-epic/SKILL.md" || fail "router: no one-active-tree standing rule"
grep -qF 'epic-tree.sh trees' "$SK/drive-epic/phases/guard.md" || fail "guard.md: the single-active test is not epic-tree.sh trees"
grep -qF 'one active tree' "$DS/DOCTRINE.md" || fail "DOCTRINE.md: no one-active-tree posture"
for s in tree-step.sh tree-write.sh tree_step tree_write; do grep -qF "$s" "$DS/DOCTRINE.md" || fail "DOCTRINE.md lacks $s"; done

echo "PASS test-tree-phase"
