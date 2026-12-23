#!/usr/bin/env bash
# KPR-785 Task 2.7 — a sub-epic starts, then self-signs or escalates (KPR-774
# § 3, § Paths rows 19, 10, 5, 17). Crash-prefix fixtures over the start
# sequence (draft, verdict, record, label): for every prefix of durable writes,
# boot's evaluation selects the matching row and step, the remaining steps
# complete through tree-write.sh exactly as tree-step.sh names them, and no
# write is duplicated (a repeated write is `exists`). The ESCALATE path ends
# pending-human (row 17) and parks with no successor; the operator's Gate 1
# then makes the sub-epic running (KPR-869 § 6: row 5 retired, the root
# answers row 18 with no marker). Verdicts are stubbed: no model call.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200
PKG="$TH_FIX/../../../skills/epic-orchestrator/gate1-package-prompt.md"   # any stable text stands in for a package
REQ="$(mktemp)"; printf '# Epic Signoff Request (Gate 1)\n\nEpic: `KPR-501`\n\n## TL;DR\n\nmisses: a child outside the outline\n' >"$REQ"
trap 'tree_teardown; rm -f "$REQ"' EXIT
SHA="$(shasum -a 256 "$PKG" | cut -d' ' -f1)"

prog() {
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tclaim KPR-500 runR
}
# the one write for a step, as the tree phase routes it
write() {  # <row> <step> <verdict>
  case "$1/$2" in
    19/pickup) tree_run tree-write.sh draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG" ;;
    10/outline-check) tree_run tree-write.sh outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict "$3" --misses none ;;
    10/record-self-signed) tree_run tree-write.sh self-signed KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --root-signoff link ;;
    10/label-signed-off) tree_run tree-write.sh label-signed-off KPR-501 --epic KPR-500 --run runR ;;
    10/signoff-request) tree_run tree-write.sh signoff-request KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --body-file "$REQ" ;;
    10/label-awaiting-signoff) tree_run tree-write.sh label-awaiting-signoff KPR-501 --epic KPR-500 --run runR ;;
    *) th_fail "no write for row $1 step $2" ;;
  esac
  [[ "$TREE_RC" == 0 ]] || th_fail "write $1/$2: exit $TREE_RC: $TREE_OUT"
}
row_of() { tree_eval KPR-500; [[ "$TREE_RC" == 0 ]] || th_fail "eval: $TREE_OUT"; ROW="$(sed -n 's/^row=//p' <<<"$TREE_OUT")"; STEP="$(sed -n 's/^step=//p' <<<"$TREE_OUT")"; }
# drive <verdict> <stop row> : the tree phase's loop until <stop row>, at most 8 steps
drive() {
  local i
  for i in 1 2 3 4 5 6 7 8; do
    row_of
    [[ "$ROW" == "$2" ]] && return 0
    write "$ROW" "$STEP" "$1"
  done
  th_fail "drive $1: never reached row $2 (at $ROW $STEP)"
}
counts() { echo "$(tcount KPR-501 '# Sub-Epic Gate 1 Draft') $(tcount KPR-501 '# Outline Check') $(tcount KPR-501 '# Gate 1 Self-Signed') $(tcount KPR-501 '# Epic Signoff Request')"; }

# --- SELF_SIGN: every crash prefix of draft, verdict, record, label ----------
steps=("19 pickup" "10 outline-check" "10 record-self-signed" "10 label-signed-off")
for k in 0 1 2 3 4; do
  prog
  for ((j = 0; j < k; j++)); do read -r r s <<<"${steps[$j]}"; write "$r" "$s" SELF_SIGN; done
  if (( k > 0 )); then
    # a crash right after the k-th write: redoing it writes nothing
    read -r r s <<<"${steps[$((k - 1))]}"; write "$r" "$s" SELF_SIGN
    [[ "$TREE_OUT" == exists* ]] || th_fail "prefix $k: redoing ${steps[$((k - 1))]} wrote again: $TREE_OUT"
  fi
  row_of
  if (( k < 4 )); then
    read -r r s <<<"${steps[$k]}"
    [[ "$ROW $STEP" == "$r $s" ]] || th_fail "prefix $k: boot selects $ROW $STEP, want $r $s"
  else
    [[ "$ROW $STEP" == "18 -" ]] || th_fail "prefix 4: boot selects $ROW $STEP, want row 18 (running)"
  fi
  drive SELF_SIGN 18
  [[ "$(counts)" == "1 1 1 0" ]] || th_fail "prefix $k: records duplicated or missing: $(counts)"
  [[ "$(tlabels KPR-501)" == "epic epic-signed-off" ]] || th_fail "prefix $k: labels $(tlabels KPR-501)"
done

# --- ESCALATE: request, label, then a pending-human park with no successor ----
steps=("19 pickup" "10 outline-check" "10 signoff-request" "10 label-awaiting-signoff")
for k in 0 1 2 3 4; do
  prog
  for ((j = 0; j < k; j++)); do read -r r s <<<"${steps[$j]}"; write "$r" "$s" ESCALATE; done
  row_of
  if (( k < 4 )); then
    read -r r s <<<"${steps[$k]}"
    [[ "$ROW $STEP" == "$r $s" ]] || th_fail "escalate prefix $k: boot selects $ROW $STEP, want $r $s"
  fi
  drive ESCALATE 17
  [[ "$(counts)" == "1 1 0 1" ]] || th_fail "escalate prefix $k: records: $(counts)"
  [[ "$(tlabels KPR-501)" == "awaiting-epic-signoff epic" ]] || th_fail "escalate prefix $k: labels $(tlabels KPR-501)"
done
# a completed ESCALATE path is row 17 (never row 10) and pending-human: the
# park trigger parks, registering no successor, and nothing marked anyone
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "escalate: work=$(sed -n 's/^work=//p' <<<"$TREE_OUT")"
tree_run successor.sh trigger --context 100000 --context-park 400000 --seams 3 --active-lanes 0 --work pending-human
grep -qx 'decision=park' <<<"$TREE_OUT" && ! grep -q '^successor=' <<<"$TREE_OUT" || th_fail "escalate: the trigger did not park (or still names a successor): $TREE_OUT"
[[ "$(tcount KPR-500 '# Successor Marker') $(tcount KPR-501 '# Successor Marker')" == "0 0" ]] || th_fail "escalate: a marker was posted"
tree_run tree-write.sh label-signed-off KPR-501 --epic KPR-500 --run runR
[[ "$TREE_RC" == 5 ]] || th_fail "escalate: the writer self-signed an escalated draft: $TREE_OUT"
# the human signs: the sub-epic is running, with no hand-off mark
tunlabel KPR-501 awaiting-epic-signoff; tlabel KPR-501 epic-signed-off
row_of
[[ "$ROW $STEP" == "18 -" ]] || th_fail "escalate: after the human Gate 1, boot selects $ROW $STEP"

echo "PASS test-tree-start"
