#!/usr/bin/env bash
# KPR-785 — Gate 1 at two levels (KPR-774 § 3), the prose the scripts cannot
# hold: the root Gate 1 package carries one outline per sub-epic with every
# outline field (Task 2.6); a sub-epic's Gate 1 is drafted from its outline,
# the root canon and its revalidation records, ruled by a seat-registered
# Frontier hard read-only outline check, and its branch is cut by pickup-epic
# in nested mode from the root's epic branch (Task 2.7).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DS="$(cd "$HERE/../../.." && pwd)"
SK="$DS/dodi-dev/skills"
fail() { echo "FAIL $*" >&2; exit 1; }
has() { grep -qF -- "$2" "$1" || fail "$(basename "$1"): missing: $2"; }

# --- Task 2.6: the root package carries one outline per sub-epic ------------
P="$SK/epic-orchestrator/gate1-package-prompt.md"
has "$P" '## Sub-epic Outlines'
has "$P" "(a root's package only: one outline per sub-epic, every field present)"
for f in 'Scope in:' 'Scope out:' 'Delegated assumptions:' 'Doctrine surfaces:' 'Edges: blocked by'; do has "$P" "- $f"; done
has "$P" 'that signoff is the delegation record for every sub-epic Gate 1 that later passes its outline check'
# the outline section sits inside the package's fenced block, after Needs Human Input
python3 - "$P" <<'PY' || fail "gate1-package-prompt.md: the outline section is not part of the package block"
import sys
t = open(sys.argv[1]).read()
start = t.index("```markdown")
end = t.index("```", start + 3)
block = t[start:end]
assert block.index("## Needs Human Input") < block.index("## Sub-epic Outlines")
PY

# --- Task 2.7: the sub-epic package, the outline check, nested pickup ------
has "$P" '## Sub-epic package'
for f in "the sub-epic's outline from the root's signed package" 'the root canon (read-only' "every \`# Revalidation\` record on the sub-epic"; do has "$P" "$f"; done
O="$SK/epic-orchestrator/outline-check-prompt.md"
has "$O" 'Dispatch at Frontier tier (routing request `Frontier, hard`'
has "$O" 'read-only'
has "$O" 'You are the outline checker (Frontier tier, high effort)'
has "$O" '- **Verdict:** `SELF_SIGN` when every field holds; `ESCALATE` on any miss.'
has "$O" 'it is never substituted'
grep -qE 'epic-orchestrator/outline-check-prompt.md\)[[:space:]]+echo "Frontier"' "$DS/scripts/validate-phase-skills.sh" || fail "outline check: no seat-registry row"
has "$SK/drive-epic/SKILL.md" '`../epic-orchestrator/outline-check-prompt.md`, `../implement/implementer-prompt.md`, `../review/review-prompt.md`, '
has "$SK/drive-epic/phases/tree.md" '`../../epic-orchestrator/outline-check-prompt.md`, Frontier, policy hard, read-only'
has "$SK/pickup-epic/SKILL.md" "nested mode: a sub-epic's is its root's epic branch, \`epic/<root>\` from \`epic-tree.sh root-of\`"

echo "PASS test-tree-gate1-doctrine"
