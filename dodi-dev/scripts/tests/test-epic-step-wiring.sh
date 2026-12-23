#!/usr/bin/env bash
# KPR-797 §§ 5, 8 — epic-step.sh's wiring (the decisions are pinned by the
# test-epic-step-*.py tables). select gathers the facts it decides on from the
# stubbed reads (the epic's own state and labels, the children, their
# comments, dormancy, the register), confirms only the candidates it names
# through dispatch-eligible.sh (a refusal is residue, an exit 2 is select's
# exit 2), answers exit 1 on a ticket and exit 2 on a partial or failed read,
# with no answer. adopt reads the lane's trail (and, for the mature lane, the
# issue history) and exits 2 on a failed read of either, 1 on an epic. merge
# runs over local git fixtures (a child branch behind and at the epic head, a
# dirty worktree, a squash-merged child, a cleaned-up branch) and a real
# child-review-gate.py check, with --context as the live hash.
# Offline: fixtures/fake-linear-tree.py, a local git origin.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
for s in epic-step.sh; do /bin/bash -n "$TH_SRC/$s"; done
trap tree_teardown EXIT
sel() { tree_run epic-step.sh select "$@" --run runMe --repo "$TH_REPO"; }
# stub_sub <script> <first arg|*> <exit> <stdout> : answer that one call, delegate the rest.
stub_sub() {
  [[ -f "$TH_SHIM/$1.real" ]] || cp "$TH_SHIM/$1" "$TH_SHIM/$1.real"
  printf '#!/usr/bin/env bash\nif [[ "%s" == "*" || "${1:-}" == "%s" ]]; then printf "%%s\\n" %q; exit %s; fi\nexec /bin/bash "$0.real" "$@"\n' \
    "$2" "$2" "$4" "$3" >"$TH_SHIM/$1"
}
unstub() { [[ ! -f "$TH_SHIM/$1.real" ]] || mv "$TH_SHIM/$1.real" "$TH_SHIM/$1"; }
val() { sed -n "s/^$1=//p" <<<"$TREE_OUT"; }
no_answer() { ! grep -qE '^(next|eligible)=' <<<"$TREE_OUT"; }

tree_setup flat; tree_git
tg_branch epic/kpr-1 main
# Pre-PR r2: the fake rejects, as Linear does, any query over its complexity
# ceiling (10,000 by the documented rule), so every read select, adopt and
# merge send below is held under it; the guard bites on the earlier windows.
tedit "st['complexity_limit'] = 10000"
OLD_CHILDREN="$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import epic_step_gather as g; print(g.CHILDREN.replace("children(first: 10", "children(first: 25").replace("labels(first: 25)", "labels(first: 100)").replace("inverseRelations(first: 25)", "inverseRelations(first: 100)"))' "$TH_SRC")"
if python3 "$TH_FIX/fake-linear-tree.py" "$TH_STATE" "$OLD_CHILDREN" '{"id":"KPR-1"}' >/dev/null 2>"$TH_TMP/cx.err"; then
  th_fail "the fake's complexity guard admits the earlier 25/100/100/50 windows"
fi
grep -q 'Maximum allowed complexity: 10000' "$TH_TMP/cx.err" || th_fail "the complexity refusal: $(cat "$TH_TMP/cx.err")"
# The flat fixture: KPR-2 ready (its blocker KPR-5 done), KPR-3 spec-ready only,
# KPR-4 behind KPR-3 with a legacy claim (off-vocabulary), KPR-5 completed.
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val next)" == deliver && "$(val ticket)" == KPR-2 && "$(val fill)" == KPR-2:deliver \
   && "$(val judge)" == KPR-4:off-vocabulary && "$(val stop)" == - \
   && "$(val classes)" == KPR-2:C22:deliver-ready,KPR-3:C24:mature-ready,KPR-4:C10:off-vocabulary,KPR-5:C1:done ]] \
  || th_fail "select gathers the children, their comments and the epic: $TREE_RC $TREE_OUT"
grep -q '^query issue KPR-1$' "$TH_STATE.log" || th_fail "the children read"
[[ "$(grep -c '^query issue KPR-5$' "$TH_STATE.log")" == 0 ]] || th_fail "a done child's comments are never read"
# Pre-PR r1 (§ 5 request budget): the children read carries every child's
# comments, so no open child gets a comment read of its own (KPR-3 and KPR-4
# are never confirmed, so any read of theirs would be one) ...
for t in KPR-3 KPR-4; do
  [[ "$(grep -c "^query issue $t\$" "$TH_STATE.log")" == 0 ]] || th_fail "select read $t's comments one child at a time (revert)"
done
# ... except one whose comments run past the nested window, read to the end.
tedit "iss['KPR-3'].setdefault('comments', []); iss['KPR-3']['comments'] += [{'id': 'pad%d' % i, 'createdAt': '2026-10-02T00:%02d:00.000Z' % i, 'body': 'note %d' % i} for i in range(55)]"
: >"$TH_STATE.log"
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val classes)" == *KPR-3:C24:mature-ready* ]] || th_fail "a child past the comment window: $TREE_RC $TREE_OUT"
[[ "$(grep -c '^query issue KPR-3$' "$TH_STATE.log")" -ge 1 && "$(grep -c '^query issue KPR-4$' "$TH_STATE.log")" == 0 ]] \
  || th_fail "only the child past the window is read on its own: $(cat "$TH_STATE.log")"
tedit "iss['KPR-3']['comments'] = [c for c in iss['KPR-3']['comments'] if not c['id'].startswith('pad')]"
tedit "st['omit'] = 'hasNextPage'; st['omit_in'] = ['comments']; st['omit_on'] = ['KPR-4']"
sel KPR-1
[[ "$TREE_RC" == 2 ]] && no_answer || th_fail "a batched comment page with no pagination facts: $TREE_RC $TREE_OUT"
tedit "st.pop('omit'); st.pop('omit_in'); st.pop('omit_on')"
sel KPR-1 --guard
[[ "$TREE_RC" == 0 && "$(head -n 2 <<<"$TREE_OUT")" == $'eligible=yes\nescalate=-' ]] || th_fail "--guard: $TREE_OUT"

# The epic's own labels and state: Gate 1 unsigned and blocked are stops.
tunlabel KPR-1 epic-signed-off
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val next)" == none && "$(val stop)" == gate1 && "$(val fill)" == - ]] || th_fail "gate1: $TREE_OUT"
tlabel KPR-1 epic-signed-off blocked
sel KPR-1 --guard
[[ "$TREE_RC" == 0 && "$(val eligible)" == no && "$(val stop)" == blocked ]] || th_fail "blocked: $TREE_OUT"
tunlabel KPR-1 blocked
tedit "iss['KPR-1']['state'] = 'completed'"
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val stop)" == terminal ]] || th_fail "terminal: $TREE_OUT"
tedit "iss['KPR-1']['state'] = 'started'"

# Dormancy (successor.sh dormant) is read and its failure is select's exit 2.
cp "$TH_SHIM/successor.sh" "$TH_TMP/successor.real"
printf '#!/usr/bin/env bash\n[[ "$1" == dormant ]] && { echo "dormant actor=$2 readiness=2026-10-01T00:00:00.000Z resumption=none"; exit 0; }\nexit 2\n' >"$TH_SHIM/successor.sh"
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val next)" == none && "$(val stop)" == dormant && "$(val judge)" == KPR-4:off-vocabulary ]] \
  || th_fail "dormant: $TREE_OUT"
printf '#!/usr/bin/env bash\necho "successor: read failed" >&2; exit 2\n' >"$TH_SHIM/successor.sh"
sel KPR-1
[[ "$TREE_RC" == 2 ]] && no_answer || th_fail "a failed dormancy read: $TREE_RC $TREE_OUT"
cp "$TH_TMP/successor.real" "$TH_SHIM/successor.sh"

# Confirmation: a refusal is residue and the next candidate is named; the
# predicate's exit 2 is select's exit 2.
tlabel KPR-3 ready-to-implement
tedit "iss['KPR-3']['blocks'] = []"
cp "$TH_SHIM/dispatch-eligible.sh" "$TH_TMP/de.real"
cat >"$TH_SHIM/dispatch-eligible.sh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${0%/*}/../de.calls"
[[ "$1" == KPR-2 ]] && { echo "open blocker: KPR-99"; exit 1; }
echo "eligible: $1"
STUB
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val next)" == deliver && "$(val ticket)" == KPR-3 && "$(val judge)" == KPR-4:off-vocabulary,KPR-2:refused \
   && "$(val refused)" == "KPR-2:open blocker: KPR-99" ]] || th_fail "a refused confirmation: $TREE_OUT"
[[ "$(cat "$TH_TMP/de.calls")" == $'KPR-2\nKPR-3' ]] || th_fail "only the named candidates are confirmed: $(cat "$TH_TMP/de.calls")"
printf '#!/usr/bin/env bash\nexit 2\n' >"$TH_SHIM/dispatch-eligible.sh"
sel KPR-1
[[ "$TREE_RC" == 2 ]] && no_answer || th_fail "a confirmation exit 2: $TREE_RC $TREE_OUT"
cp "$TH_TMP/de.real" "$TH_SHIM/dispatch-eligible.sh"

# A ticket is exit 1; a partial children page and a failed register read exit 2.
sel KPR-2
[[ "$TREE_RC" == 1 ]] && no_answer || th_fail "a ticket: $TREE_RC $TREE_OUT"
tedit "st['omit'] = 'hasNextPage'; st['omit_in'] = ['children']"
sel KPR-1
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"refusing a partial read"* ]] && no_answer || th_fail "a partial children page: $TREE_RC $TREE_OUT"
tedit "st.pop('omit'); st.pop('omit_in')"
tedit "st['fail'] = ['comments']"
sel KPR-1
[[ "$TREE_RC" == 2 ]] && no_answer || th_fail "a failed comment read: $TREE_RC $TREE_OUT"
tedit "st['fail'] = []"
# Pre-PR r4: a child fact of the wrong type in the batched read (a null state
# or label name) is a partial read, exit 2 with no answer (revert: a child of
# no state classified, a nameless label dropped).
for edit in "iss['KPR-3']['state'] = None" "iss['KPR-3']['labels'] = iss['KPR-3']['labels'] + ['']"; do
  cp "$TH_STATE" "$TH_TMP/state.bak"
  tedit "$edit"
  sel KPR-1
  [[ "$TREE_RC" == 2 && "$TREE_OUT" == *"refusing a partial read"* ]] && no_answer || th_fail "r4 batched child fact ($edit): $TREE_RC $TREE_OUT"
  cp "$TH_TMP/state.bak" "$TH_STATE"
done
# Pre-PR r8: a batched comment whose createdAt does not read is a partial
# read, never a record dropped from its span or misplaced in the order.
for at in "''" "'soon'"; do
  cp "$TH_STATE" "$TH_TMP/state.bak"
  tedit "iss['KPR-4']['comments'][0]['createdAt'] = $at"
  sel KPR-1
  [[ "$TREE_RC" == 2 && "$TREE_OUT" == *"refusing a partial read"* ]] && no_answer || th_fail "r8 batched comment createdAt $at: $TREE_RC $TREE_OUT"
  cp "$TH_TMP/state.bak" "$TH_STATE"
done
tree_run epic-step.sh select KPR-1 --run runMe
[[ "$TREE_RC" == 2 ]] && no_answer || th_fail "usage: --repo is required: $TREE_RC $TREE_OUT"
# Pre-PR r1: every subprocess read select makes, adversarially: exit 0 with a
# garbled answer, exit 1 and exit 2 are each a failed read (exit 2, no
# answer), except the documented negative facts (successor.sh dormant's exit
# 1 `active`, dispatch-eligible.sh's exit 1 with its reasons). An open foreign
# claim (liveness) and a ceiling streak (attempts) make those reads happen.
tcomment KPR-3 2026-10-05T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-3`\n\n## Claim\n\n- Session run id: `sridF`\n- Action: `mature-ticket`\n\n## Exit\n\n- Exit state: `<open>`\n'
for k in 1 2 3; do
  tcomment KPR-2 "2026-10-0${k}T00:00:00.000Z" $'# Ticket Claim\n\nTicket: `KPR-2`\n\n## Claim\n\n- Session run id: `old'"$k"$'`\n- Action: `deliver-ticket`\n\n## Exit\n\n- Exit state: `blocked`\n- Exited at: `2026-10-0'"$k"$'T01:00:00Z`\n'
done
sel KPR-1
[[ "$TREE_RC" == 0 ]] || th_fail "the adversarial table's baseline answers: $TREE_RC $TREE_OUT"
while IFS='|' read -r script sub rc out label; do
  [[ -n "$script" ]] || continue
  stub_sub "$script" "$sub" "$rc" "$(printf '%b' "$out")"
  sel KPR-1
  [[ "$TREE_RC" == 2 ]] && no_answer || th_fail "a failed read is never an answer ($label): $TREE_RC $TREE_OUT"
  unstub "$script"
done <<'TABLE'
tree-step.sh|coherence|0|garbage|coherence: garbled
tree-step.sh|coherence|0|clean|coherence: clean with no facts
tree-step.sh|coherence|1|unclean|coherence: exit 1
tree-step.sh|coherence|2||coherence: exit 2
register-kind.sh|mode|0|garbage|mode: garbled
register-kind.sh|mode|0|mode=sprint|mode: no concurrency or faults
register-kind.sh|mode|1|mode=sprint|mode: exit 1
register-kind.sh|mode|2||mode: exit 2
register-kind.sh|capacity|0|garbage|capacity: garbled
register-kind.sh|capacity|0||capacity: no newest-gate
register-kind.sh|capacity|1|newest-gate=-|capacity: exit 1
register-kind.sh|capacity|2||capacity: exit 2
successor.sh|dormant|0|garbage|dormant: exit 0 garbled
successor.sh|dormant|1|garbage|dormant: exit 1 garbled
successor.sh|dormant|2||dormant: exit 2
claim.sh|classify|0|garbage|liveness: classify garbled (revert: read as a crash)
claim.sh|classify|0|maybe|liveness: classify an unknown value
claim.sh|classify|1|alive|liveness: classify exit 1
claim.sh|classify|2||liveness: classify exit 2
driver-claim.sh|status|2||liveness: the driver claims exit 2
driver-claim.sh|status|3|fresh open driver claim exists: sridF|liveness: the driver claims exit 3
epic-tree.sh|kind|0|garbage|kind: garbled
epic-tree.sh|kind|2||kind: exit 2
dispatch-eligible.sh|*|1||dispatch-eligible: exit 1 naming no reason
dispatch-eligible.sh|*|2||dispatch-eligible: exit 2
tree-step.sh|coherence|0|clean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=abc1234\nfact.unresolved=none\nfact.merged=1|coherence: clean beside a queued merge (pre-PR r3)
tree-step.sh|coherence|0|unclean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=none\nfact.unresolved=none\nfact.merged=0|coherence: unclean with nothing queued or unresolved
tree-step.sh|coherence|0|unclean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=not-a-sha\nfact.unresolved=none\nfact.merged=1|coherence: a queue item that is no SHA
tree-step.sh|coherence|0|clean\nfact.repository=keepur/fixture\nfact.label=no\nfact.unregistered=none\nfact.unresolved=none|coherence: no branch or merged count
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=garbage\nheld=none\norder=none|mode: an unreadable fault item (revert: dropped, the pair runs)
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=e9:KPR-2+KPR-3@never\nheld=none\norder=none|mode: a fault with no time
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=none\ngarbage\nheld=none\norder=none|mode: a line that is no key=value
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=e9:KPR-2+KPR-3@2026-10-01T00:00:00Z\nfaults=none\nheld=none\norder=none|mode: an active fault pair, then faults=none (pre-PR r30, finding 1: read as no fault in force)
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=none\nfaults=none\nheld=none\norder=none|mode: faults twice, the same value (pre-PR r30)
register-kind.sh|mode|0|mode=sprint\nconcurrency=1\nconcurrency=2\nfaults=none\nheld=none\norder=none|mode: concurrency twice (pre-PR r30)
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=none\norder=none|mode: no held= (KPR-1034: a partial answer is no empty hold)
register-kind.sh|mode|0|mode=sprint\nconcurrency=2\nfaults=none\nheld=KPR-2 KPR-3\norder=none|mode: a held= that is no id list (KPR-1034)
tree-step.sh|coherence|0|clean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=none\nfact.unresolved=none\nfact.merged=0\nfact.label=yes|coherence: a fact twice (pre-PR r30)
register-kind.sh|capacity|0|park=x gate=y\nnewest-gate=-|capacity: a short park line
register-kind.sh|capacity|0|newest-gate=-\npark=a gate=b child=c run=d id=e|capacity: newest-gate not last
successor.sh|dormant|0|dormant|dormant: exit 0 a bare word (revert: read as dormant)
successor.sh|dormant|1|active|dormant: exit 1 a bare word
successor.sh|dormant|0|dormant actor=KPR-9 readiness=none resumption=none|dormant: another actor's answer
driver-claim.sh|status|0|garbage|liveness: the driver claims garbled on exit 0 (revert: tier1=no, a stale claim resumed)
driver-claim.sh|status|0|fresh open driver claim exists: sridF|liveness: the driver claim row short of its fields
driver-claim.sh|status|1|garbage|liveness: the driver claims garbled on exit 1
epic-tree.sh|labels|0|zeta\nalpha|labels: an unsorted answer
epic-tree.sh|labels|0|epic-signed-off\n\nzeta|labels: a blank line inside the answer
dispatch-eligible.sh|*|0|garbage|dispatch-eligible: exit 0 garbled (revert: confirmed)
dispatch-eligible.sh|*|0|eligible: KPR-99|dispatch-eligible: exit 0 naming another ticket
dispatch-eligible.sh|*|0|eligible: KPR-2 scope=no-new-canon|dispatch-eligible: a waiver the plain form never asked for
dispatch-eligible.sh|*|1|garbage reason|dispatch-eligible: exit 1 with a line that is no reason
TABLE
stub_sub successor.sh dormant 1 "active actor=KPR-1 readiness=none resumption=none"
sel KPR-1
[[ "$TREE_RC" == 0 ]] || th_fail "dormant's exit 1 active is its negative fact: $TREE_RC $TREE_OUT"
unstub successor.sh
# Pre-PR r2 (§ 5 request budget): the open foreign claim's liveness and the
# ceiling streak are read over the batched comments, never a comment read of
# their own (revert: claim.sh liveness and attempts reread KPR-2's and KPR-3's
# comments); the ceiling child's history is read, and its failure is exit 2.
: >"$TH_STATE.log"
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val ceiling)" == KPR-2 ]] || th_fail "the ceiling over the gathered comments: $TREE_RC $TREE_OUT"
[[ "$(grep -c '^query issue KPR-2$' "$TH_STATE.log")" == 1 ]] || th_fail "KPR-2: only its history is read of its own: $(cat "$TH_STATE.log")"
for sub in liveness attempts; do  # either per-child comment read, if made, fails select
  stub_sub claim.sh "$sub" 2 ""
  sel KPR-1
  [[ "$TREE_RC" == 0 ]] || th_fail "select calls claim.sh $sub (a second comment read): $TREE_RC $TREE_OUT"
  unstub claim.sh
done
tedit "st['fail'] = ['history']"
sel KPR-1
[[ "$TREE_RC" == 2 ]] && no_answer || th_fail "a failed history read at the ceiling: $TREE_RC $TREE_OUT"
tedit "st.pop('fail')"
# ... and the shared tier-2 reading over them: a fresh progress checkpoint of
# the claim's run makes KPR-3's open foreign claim alive (no longer a crash).
tcomment KPR-3 "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" $'# Lane Checkpoint\n\nTicket: `KPR-3` · Boundary: `testing`\n\n## Session\n\n- Run id: `sridF`\n'
sel KPR-1
[[ "$TREE_RC" == 0 && "$(val classes)" != *KPR-3:C18:resumable-mature* && "$(val fill)" != *KPR-3* ]] \
  || th_fail "a live foreign claim by its fresh checkpoint: $TREE_RC $TREE_OUT"
tree_teardown

# A root answers tree, reading nothing past its kind.
tree_setup tree; tree_git
: >"$TH_STATE.log"
sel KPR-100
[[ "$TREE_RC" == 0 && "$(val next)" == tree ]] || th_fail "a root: $TREE_OUT"
! grep -q 'Decision Register Entry' "$TH_STATE.log" || th_fail "a root reads no register"
tree_teardown

# claim.sh liveness: read-only, the acquire's own judgment.
tree_setup flat
tree_run claim.sh liveness KPR-4 runMe
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "liveness=closed claim=b1" ]] || th_fail "liveness, a legacy claim: $TREE_RC $TREE_OUT"
tcomment KPR-4 2026-10-05T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-4`\n\n## Claim\n\n- Session run id: `sridF`\n\n## Exit\n\n- Exit state: `<open>`\n'
tree_run claim.sh liveness KPR-4 runMe
[[ "$TREE_RC" == 0 && "$TREE_OUT" == liveness=claimable\ claim=* && "$(tmutations)" == 0 ]] || th_fail "liveness: $TREE_RC $TREE_OUT"
tree_run claim.sh liveness KPR-4 sridF
[[ "$TREE_RC" == 0 && "$TREE_OUT" == liveness=own\ claim=* ]] || th_fail "liveness, own: $TREE_OUT"
tree_run claim.sh liveness KPR-3 runMe
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "liveness=none claim=-" ]] || th_fail "liveness, no claim: $TREE_OUT"
tree_teardown
# --- adopt (§ 8) ---
tree_setup flat
tcomment KPR-2 2026-10-10T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-2`\n\n## Claim\n\n- Session run id: `runMe`\n- Action: `mature-ticket`\n\n## Exit\n\n- Exit state: `<open>`\n'
tcomment KPR-2 2026-10-10T01:00:00.000Z $'# Spec Ready\n\nTicket: `KPR-2`\n'
tedit "iss['KPR-2']['history'] = [{'id': 'h1', 'createdAt': '2026-10-10T02:00:00.000Z', 'addedLabels': [{'name': 'spec-ready'}]}]"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 0 && "$(val adopt)" == own && "$(val trail)" == *label-event:h1:runMe* ]] || th_fail "adopt, mature own: $TREE_RC $TREE_OUT"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe
[[ "$TREE_RC" == 0 && "$(val adopt)" == adopted && "$TREE_OUT" == *reason=unknown-window* ]] || th_fail "adopt, no window: $TREE_OUT"
tree_run epic-step.sh adopt KPR-2 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 0 && "$(val adopt)" == adopted && "$TREE_OUT" == *reason=no-own-claim* ]] || th_fail "adopt, the other lane: $TREE_OUT"
tedit "st['fail'] = ['history']"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "adopt, a failed history read: $TREE_RC $TREE_OUT"
tree_run epic-step.sh adopt KPR-2 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 0 ]] || th_fail "adopt --lane deliver reads no history: $TREE_RC $TREE_OUT"
tedit "st['fail'] = []; st['omit'] = 'hasNextPage'; st['omit_in'] = ['history']"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "adopt, a partial history page: $TREE_RC $TREE_OUT"
# Pre-PR r5: a malformed label element is a partial history read (exit 2),
# never an event with no labels (revert: a pre-window `[{}]` reads `own`).
tedit "st.pop('omit'); st.pop('omit_in'); iss['KPR-2']['history'] = [{'id': 'h0', 'createdAt': '2026-10-08T02:00:00.000Z', 'addedLabels': [{'name': 'spec-ready'}]}]"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 0 && "$(val adopt)" == adopted && "$TREE_OUT" == *pre-window:label-event:h0* ]] || th_fail "r5 adopt, a pre-window transition: $TREE_RC $TREE_OUT"
for bad in "[{}]" "[{'name': 5}]" "[{'name': ''}]" "'spec-ready'" "[None]"; do
  tedit "iss['KPR-2']['history'] = [{'id': 'h0', 'createdAt': '2026-10-08T02:00:00.000Z', 'addedLabels': $bad}]"
  tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --window-start 2026-10-09T00:00:00Z
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "r5 adopt, addedLabels $bad: $TREE_RC $TREE_OUT"
done
# an omitted field (the fake renders an absent key as null, so the read is
# driven directly): exit 2; GraphQL's null (no label changed) is an empty list
python3 - "$TH_SRC" <<'PY' || th_fail "r5 history: an omitted label field"
import sys
sys.path.insert(0, sys.argv[1])
import epic_step_gather as g
def page(e):
    return lambda q, v: {"issue": {"history": {"pageInfo": {"hasNextPage": False}, "nodes": [e]}}}
base = {"id": "h0", "createdAt": "2026-10-08T02:00:00.000Z", "addedLabels": None, "removedLabels": None}
g.gql = page(base)
assert g.read_history("KPR-2") == [dict(base, addedLabels=[], removedLabels=[])]
for drop in ("addedLabels", "removedLabels", "id", "createdAt"):
    g.gql = page({k: v for k, v in base.items() if k != drop})
    try:
        g.read_history("KPR-2")
    except g.Exit as e:
        assert e.code == 2, (drop, e.code)
    else:
        raise SystemExit("an omitted %s read as a whole page" % drop)
PY
tedit "iss['KPR-2']['history'] = [{'id': 'h1', 'createdAt': '2026-10-10T02:00:00.000Z', 'addedLabels': [{'name': 'spec-ready'}]}]; st['omit'] = 'hasNextPage'; st['omit_in'] = ['history']"
tedit "st.pop('omit'); st.pop('omit_in'); st['fail'] = ['comments']"
tree_run epic-step.sh adopt KPR-2 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "adopt, a failed comment read: $TREE_RC $TREE_OUT"
tedit "st['fail'] = []"
# Pre-PR r8: so is a paged comment whose createdAt does not read (exit 2).
cp "$TH_STATE" "$TH_TMP/state.bak"
tedit "iss['KPR-2']['comments'][-1]['createdAt'] = 'soon'"
tree_run epic-step.sh adopt KPR-2 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "r8 adopt, an unreadable comment createdAt: $TREE_RC $TREE_OUT"
cp "$TH_TMP/state.bak" "$TH_STATE"
# Pre-PR r19 (finding 1, the reviewer's repro through the production
# adopter): a checkpoint's or a brief's run span holding whitespace
# (`runMe `, ` runMe`) read as the own run once the field reader stripped it,
# so adopt answered own and the evidence checker was skipped (revert:
# adopt=own); the one id rule (lane_records.id_field) refuses it: exit 2, no
# answer. KPR-11 holds no other record.
tcomment KPR-11 2026-10-10T03:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-11`\n\n## Claim\n\n- Session run id: `runMe`\n- Action: `deliver-ticket`\n\n## Exit\n\n- Exit state: `<open>`\n'
cp "$TH_STATE" "$TH_TMP/state.r19"
tcomment KPR-11 2026-10-10T04:00:00.000Z $'# Lane Checkpoint\n\nTicket: `KPR-11` · Boundary: `testing`\n\n## Session\n\n- Run id: `runMe`\n'
tree_run epic-step.sh adopt KPR-11 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 0 && "$(val adopt)" == own ]] || th_fail "r19 adopt control, an own deliver trail: $TREE_RC $TREE_OUT"
for body in $'# Lane Checkpoint\n\nTicket: `KPR-11` · Boundary: `testing`\n\n## Session\n\n- Run id: `runMe `\n' \
            $'# Lane Checkpoint\n\nTicket: `KPR-11` · Boundary: `testing`\n\n## Session\n\n- Run id: ` runMe`\n' \
            $'# Continuation Brief\n\nEpic: `KPR-10` · Session run id: `runMe ` · Exit: `RESUMABLE`\n\nTicket / lane: `KPR-11 / deliver`\n'; do
  cp "$TH_TMP/state.r19" "$TH_STATE"
  tcomment KPR-11 2026-10-10T04:00:00.000Z "$body"
  tree_run epic-step.sh adopt KPR-11 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "r19 adopt, a run span holding whitespace: $TREE_RC $TREE_OUT (${body%%$'\n'*})"
done
# Pre-PR r25 (finding 1, the reviewer's repro through the production
# adopter): a checkpoint's run id holding a raw NUL (`run` NUL `Me`, which the
# read gate refuses) reached it through the comment pager's shell variable,
# which dropped the NUL: it read as `runMe`, the own run, adopt=own (revert).
# The pager gates the page's bytes as sent: exit 2, no answer.
cp "$TH_TMP/state.r19" "$TH_STATE"
tcomment KPR-11 2026-10-10T04:00:00.000Z $'# Lane Checkpoint\n\nTicket: `KPR-11` · Boundary: `testing`\n\n## Session\n\n- Run id: `run@NUL@Me`\n'
cp "$TH_SHIM/linear-api.sh" "$TH_TMP/linear-api.r25"
cat >"$TH_SHIM/linear-api.sh" <<STUB
linear_gql() { python3 "$TH_FIX/fake-linear-tree.py" "$TH_STATE" "\$1" "\${2:-}" | python3 -c 'import sys; sys.stdout.buffer.write(sys.stdin.buffer.read().replace(b"@NUL@", b"\\0"))'; }
STUB
tree_run epic-step.sh adopt KPR-11 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 2 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "r25 adopt, a run id holding a NUL byte: $TREE_RC $TREE_OUT"
tedit "iss['KPR-11']['comments'][-1]['body'] = iss['KPR-11']['comments'][-1]['body'].replace('run@NUL@Me', 'runMe')"
tree_run epic-step.sh adopt KPR-11 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 0 && "$(val adopt)" == own ]] || th_fail "r25 adopt control, the same trail without the NUL: $TREE_RC $TREE_OUT"
cp "$TH_TMP/linear-api.r25" "$TH_SHIM/linear-api.sh"
cp "$TH_TMP/state.bak" "$TH_STATE"
tree_run epic-step.sh adopt KPR-1 --lane deliver --run runMe --window-start 2026-10-09T00:00:00Z
[[ "$TREE_RC" == 1 ]] && ! grep -q '^adopt=' <<<"$TREE_OUT" || th_fail "adopt on an epic (Rec 7): $TREE_RC $TREE_OUT"
tree_run epic-step.sh adopt KPR-2 --lane review --run runMe
[[ "$TREE_RC" == 2 ]] || th_fail "adopt, an unknown lane: $TREE_RC"
export CLAUDE_CONFIG_DIR="$TH_TMP/claude"
mkdir -p "$CLAUDE_CONFIG_DIR/projects/p"
printf '%s\n' '{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-09T12:00:00.000Z"}' >"$CLAUDE_CONFIG_DIR/projects/p/s1.jsonl"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --session s1
[[ "$TREE_RC" == 0 && "$(val adopt)" == own && "$(val window-start)" == 2026-10-09T12:00:00.000Z ]] || th_fail "adopt --session: $TREE_OUT"
tree_run epic-step.sh adopt KPR-2 --lane mature --run runMe --session s-none
[[ "$TREE_RC" == 0 && "$(val adopt)" == adopted && "$(val window-start)" == - ]] || th_fail "adopt --session, no transcript: $TREE_OUT"
unset CLAUDE_CONFIG_DIR
tree_teardown
# --- merge (§ 8) ---
tree_setup flat; tree_git
tg_branch epic/kpr-1 main
tg_branch mokie/kpr-2 epic/kpr-1
c2="$(tg_commit mokie/kpr-2 "kpr-2 work")"
tg_pr mokie/kpr-2 epic/kpr-1 7 OPEN "$c2"
git -C "$TH_REPO" fetch -q origin
git -C "$TH_REPO" checkout -q -b epic/kpr-1 origin/epic/kpr-1
WT="$TH_TMP/wt-kpr-2"
git -C "$TH_REPO" worktree add -q "$WT" -b mokie/kpr-2 origin/mokie/kpr-2 2>/dev/null
PR="https://github.com/keepur/fixture/pull/7"
mg() { tree_run epic-step.sh merge KPR-2 --repo "$TH_REPO" --pr "$PR" --run runMe "$@"; }
step() { sed -n 's/^step=//p' <<<"$TREE_OUT"; }
CTX="$(printf 'a%.0s' $(seq 64))"; CTX2="$(printf 'b%.0s' $(seq 64))"
mg
[[ "$TREE_RC" == 0 && "$(step)" == context && "$(val fact.phase)" == pre-merge && "$(val fact.current)" == yes ]] \
  || th_fail "merge: current and clean, no --context: $TREE_RC $TREE_OUT"
# Pre-PR r24 (finding 2, the reviewer's repro first): worktree_of framed git's
# `worktree list --porcelain` answer with str.splitlines, so a valid path
# holding NEL, U+2028, U+2029 or a CR, in any registered worktree (an
# unrelated one included), became several records and the read failed
# (exit 2), blocking the merge evaluation. It reads `--porcelain -z` now, each
# path verbatim: an unrelated worktree holding any separator (a LF too) and
# the child's own worktree holding one of the four read as the clean answer
# does; only a LF in the child's own path, which the answer cannot relay on
# one line, is still a failed read (revert: exit 2 for every one).
for sep in $'\xc2\x85' $'\xe2\x80\xa8' $'\xe2\x80\xa9' $'\r' $'\n'; do
  OTHER="$TH_TMP/other${sep}wt"
  git -C "$TH_REPO" worktree add -q "$OTHER" -b r24-other origin/epic/kpr-1 2>/dev/null
  mg
  [[ "$TREE_RC" == 0 && "$(step)" == context && "$(val fact.worktree)" == *"/wt-kpr-2" && "$(val fact.worktree-clean)" == yes ]] \
    || th_fail "r24 merge: an unrelated worktree's path holding $(printf %q "$sep"): $TREE_RC $TREE_OUT"
  git -C "$TH_REPO" worktree remove --force "$OTHER"; git -C "$TH_REPO" branch -q -D r24-other
  WT2="$TH_TMP/wt${sep}kpr-2"
  git -C "$TH_REPO" worktree move "$WT" "$WT2"
  mg
  if [[ "$sep" == $'\n' ]]; then
    [[ "$TREE_RC" == 2 ]] || th_fail "r24 merge: the child's worktree path holding a LF was relayed: $TREE_RC $TREE_OUT"
  else
    [[ "$TREE_RC" == 0 && "$(step)" == context && "$(val fact.worktree)" == *"/wt${sep}kpr-2" \
       && "$(val fact.worktree-clean)" == yes ]] \
      || th_fail "r24 merge: the child's worktree path holding $(printf %q "$sep"): $TREE_RC $TREE_OUT"
  fi
  git -C "$TH_REPO" worktree move "$WT2" "$WT"
done
# Pre-PR r25 (finding 2, the reviewer's repro first): the whole worktree list
# was gated as one path, its lock reasons (prose) included, so an unrelated
# worktree locked with `operator note` + U+FFFD failed the merge read (exit 2)
# where its ASCII twin answered the child's worktree. Each attribute is read
# by its kind: a reason holding any valid Unicode (U+FFFD, a LF) reads, on an
# unrelated worktree and on the child's own (revert: exit 2 for U+FFFD).
OTHER="$TH_TMP/other-wt"
git -C "$TH_REPO" worktree add -q "$OTHER" -b r25-other origin/epic/kpr-1 2>/dev/null
for reason in $'operator note \xef\xbf\xbd' 'operator note Zqx' $'operator note Stra\xc3\x9fe' $'operator\nnote'; do
  for wt in "$OTHER" "$WT"; do
    git -C "$TH_REPO" worktree lock --reason "$reason" "$wt"
    mg
    [[ "$TREE_RC" == 0 && "$(step)" == context && "$(val fact.worktree)" == *"/wt-kpr-2" && "$(val fact.worktree-clean)" == yes ]] \
      || th_fail "r25 merge: $wt locked with the reason $(printf %q "$reason"): $TREE_RC $TREE_OUT"
    git -C "$TH_REPO" worktree unlock "$wt"
  done
done
git -C "$TH_REPO" worktree remove --force "$OTHER"; git -C "$TH_REPO" branch -q -D r25-other
mg --context "$CTX"
[[ "$TREE_RC" == 0 && "$(step)" == renew && "$(val fact.receipt)" == - ]] || th_fail "merge: no recorded receipt -> renew: $TREE_OUT"
git -C "$WT" commit -q --allow-empty -m local-only
mg --context "$CTX"
[[ "$(step)" == sync && "$(val fact.worktree-clean)" == no ]] || th_fail "merge: a worktree off its pushed head -> sync: $TREE_OUT"
git -C "$WT" reset -q --hard origin/mokie/kpr-2
echo scratch >>"$WT/README" 2>/dev/null; git -C "$WT" add README 2>/dev/null
mg --context "$CTX"
[[ "$(step)" == sync && "$(val fact.worktree-clean)" == no ]] || th_fail "merge: a dirty worktree -> sync: $TREE_OUT"
git -C "$WT" reset -q --hard origin/mokie/kpr-2
tg_commit epic/kpr-1 "the epic moves" >/dev/null
mg --context "$CTX"
[[ "$(step)" == sync && "$(val fact.current)" == no ]] || th_fail "merge: a stale child -> sync, before renew: $TREE_OUT"
git -C "$WT" fetch -q origin; git -C "$WT" merge -q --no-edit origin/epic/kpr-1 >/dev/null; git -C "$WT" push -q origin mokie/kpr-2 2>/dev/null
c2="$(git -C "$WT" rev-parse HEAD)"; eh="$(tg_head epic/kpr-1)"
# The PR's head moves with the push (gh's headRefOid): coverage binds to it.
python3 -c 'import json,sys; p=sys.argv[1]; rows=json.load(open(p)); rows[0]["headRefOid"]=sys.argv[2]; json.dump(rows, open(p, "w"))' "$TH_TMP/prs.json" "$c2"
# A real receipt for the live identity, its hash $CTX.
receipt() {  # <file> <context> [manual]
  python3 - "$1" "$2" "$c2" "$eh" "${3:-}" <<'PY'
import json, sys
path, ctx, ch, eh, manual = sys.argv[1:6]
ident = {"repo": "keepur/fixture", "child_ref": "mokie/kpr-2", "child_head": ch, "epic_ref": "epic/kpr-1",
         "epic_head": eh, "context_sha256": ctx}
r = {"schema": 1, "identity": ident, "correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []},
     "executor": {"tier": "Frontier", "policy": "hard", "qualified": True, "model": "opus", "effort": "high", "evidence": "e"},
     "verification": {"head": ch, "status": "passed", "local_ci_head": ch, "evidence": "v"}}
if manual:
    r["executor"] = {"tier": "Capable", "policy": "operator-choice", "qualified": False, "model": "opus", "effort": "high",
                     "evidence": "e"}
    r["operator_choice"] = {"kind": "manual-lane-session", "identity": ident, "executor": "opus@high",
                            "direction_ref": "d", "frontier_exhaustion_ref": "f"}
json.dump(r, open(path, "w"))
PY
}
mkdir -p "$WT/.keepur"; receipt "$WT/.keepur/review.json" "$CTX"
tcomment KPR-2 2026-10-11T00:00:00.000Z $'# Child PR Ready\n\nTicket: `KPR-2`\n\n## Branches\n\n- Child branch: `mokie/kpr-2`\n\n## Evidence\n\n- Coverage record: `../escape.json`\n'
cp "$WT/.keepur/review.json" "$TH_TMP/escape.json"
mg --context "$CTX"
[[ "$(step)" == renew && "$(val fact.receipt)" == - ]] || th_fail "merge: a locator outside the child worktree is missing: $TREE_OUT"
tcomment KPR-2 2026-10-11T01:00:00.000Z $'# Child PR Ready\n\nTicket: `KPR-2`\n\n## Branches\n\n- Child branch: `mokie/other`\n\n## Evidence\n\n- Coverage record: `.keepur/review.json`\n'
mg --context "$CTX"
[[ "$(step)" == renew && "$(val fact.receipt)" == - ]] || th_fail "merge: a record naming another child branch is no locator: $TREE_OUT"
tcomment KPR-2 2026-10-12T00:00:00.000Z $'# Child PR Ready\n\nTicket: `KPR-2`\n\n## Branches\n\n- Child branch: `mokie/kpr-2`\n\n## Evidence\n\n- Coverage record: `.keepur/review.json`\n'
mg --context "$CTX2"
[[ "$(step)" == renew && "$(val fact.check-mode)" == frontier ]] || th_fail "merge: the hash is --context's, never the receipt's (revert): $TREE_OUT"
mg --context "$CTX"
[[ "$(step)" == label && "$(val fact.check)" == current ]] || th_fail "merge: coverage current, label unset -> label: $TREE_OUT"
tlabel KPR-1 coherence-pending
mg --context "$CTX"
[[ "$(step)" == merge ]] || th_fail "merge: every pre-merge step holds -> merge: $TREE_OUT"
receipt "$WT/.keepur/review.json" "$CTX" manual
mg --context "$CTX"
[[ "$(step)" == renew && "$(val fact.check-mode)" == frontier ]] || th_fail "merge: a manual receipt without --manual -> renew: $TREE_OUT"
mg --context "$CTX" --manual
[[ "$(step)" == merge && "$(val fact.check-mode)" == manual-operator-choice ]] || th_fail "merge: --manual checks the attributed exception: $TREE_OUT"
receipt "$WT/.keepur/review.json" "$CTX"
# create-tests: --manual over a Frontier receipt never passes
# --manual-operator-choice (revert: the flag follows --manual alone).
mg --context "$CTX" --manual
[[ "$(step)" == merge && "$(val fact.check-mode)" == frontier ]] || th_fail "merge: --manual over a Frontier receipt checks as frontier: $TREE_OUT"
mg --context "$CTX"
[[ "$(step)" == merge ]] || th_fail "merge: the pre-PR r1 baseline: $TREE_OUT"
# Pre-PR r18 (finding 1, the reviewer's repro): a receipt that fails the read
# gate is renewed, and child-review-gate.py check never reads it: an
# escaped lone surrogate in executor.model failed the gate, the reader fell
# through to the check over the file itself, which accepted it (revert:
# step=merge). So do an FF byte and U+FFFD in a machine field. Its prose
# (the evidence) holds any valid Unicode: still merge.
rx() {  # <from> <to>: replace bytes in the receipt (printf escapes in <to>)
  python3 -c 'import sys; p = sys.argv[1]; r = open(p, "rb").read(); open(p, "wb").write(r.replace(sys.argv[2].encode(), sys.argv[3].encode("utf-8", "surrogateescape")))' \
    "$WT/.keepur/review.json" "$1" "$(printf "$2")"
}
for edit in '"model": "opus"|"model": "o\\udcffpus"' '"model": "opus"|"model": "o\xffpus"' \
            '"model": "opus"|"model": "o\xef\xbf\xbdpus"'; do
  receipt "$WT/.keepur/review.json" "$CTX"; rx "${edit%%|*}" "${edit#*|}"
  mg --context "$CTX"
  [[ "$TREE_RC" == 0 && "$(step)" == renew && "$(val fact.check)" == "the receipt does not read" ]] \
    || th_fail "r18 merge: a receipt that fails the gate renews, unchecked ($edit): $TREE_RC $TREE_OUT"
done
# Driver Ruling 9 (pre-PR r19): a lookalike letter is no failed read at the
# gate (r18 asserted renew, `the receipt does not read`, for these two;
# changed): the receipt reaches child-review-gate.py check, whose own rule
# answers. A Frontier receipt's effort is any non-empty word, so `h` + U+0456
# + `gh` is current (merge); a key spelled `ex` + U+0435 + `cutor` is no
# executor key, so the check fails (renew, the check's own reason).
receipt "$WT/.keepur/review.json" "$CTX"; rx '"effort": "high"' '"effort": "h\xd1\x96gh"'
mg --context "$CTX"
[[ "$TREE_RC" == 0 && "$(step)" == merge && "$(val fact.check)" == current ]] \
  || th_fail "r19 merge: a lookalike effort is the check's to read: $TREE_RC $TREE_OUT"
receipt "$WT/.keepur/review.json" "$CTX"; rx '"executor"' '"ex\xd0\xb5cutor"'
mg --context "$CTX"
[[ "$TREE_RC" == 0 && "$(step)" == renew && "$(val fact.check)" != "the receipt does not read" ]] \
  || th_fail "r19 merge: a lookalike executor key is no executor (the check fails): $TREE_RC $TREE_OUT"
receipt "$WT/.keepur/review.json" "$CTX"
rx '"evidence": "e"' '"evidence": "\xc3\xa7al\xc4\xb1\xc5\x9ft\xc4\xb1r \xce\xb1x \xef\xac\x82ag \xef\xbf\xbd"'
mg --context "$CTX"
[[ "$(step)" == merge && "$(val fact.check)" == current ]] || th_fail "r18 merge: the receipt's prose holds any valid Unicode: $TREE_OUT"
receipt "$WT/.keepur/review.json" "$CTX"
mg --context "$CTX"
[[ "$(step)" == merge ]] || th_fail "r18 merge: the baseline again: $TREE_OUT"
# Pre-PR r3: every git and helper answer the close-out parses, garbled on exit
# 0, is a failed read (exit 2, no step), never a sync or a renew: the epic
# head, the child branch head, the child worktree's HEAD, the worktree list,
# and child-review-gate.py check (revert: sync, or renew).
mv "$TH_TMP/bin/git" "$TH_TMP/bin/git.inner"
cat >"$TH_TMP/bin/git" <<STUB
#!/usr/bin/env bash
if [[ -s "$TH_TMP/git.garble" && "\$*" == *"\$(cat "$TH_TMP/git.garble")"* ]]; then echo garbage; exit 0; fi
exec "$TH_TMP/bin/git.inner" "\$@"
STUB
chmod +x "$TH_TMP/bin/git"
for call in "rev-parse --verify refs/remotes/origin/epic/kpr-1^{commit}" "rev-parse --verify refs/remotes/origin/mokie/kpr-2^{commit}" \
            "$WT rev-parse --verify HEAD" "worktree list --porcelain"; do
  printf '%s' "$call" >"$TH_TMP/git.garble"
  mg --context "$CTX"
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: git $call garbled on exit 0: $TREE_RC $TREE_OUT"
done
: >"$TH_TMP/git.garble"
mg --context "$CTX"
[[ "$(step)" == merge ]] || th_fail "merge: the garbling git stand-in passes every other call: $TREE_OUT"
cp "$TH_SHIM/child-review-gate.py" "$TH_TMP/crg.real"
printf 'print("garbage")\n' >"$TH_SHIM/child-review-gate.py"
mg --context "$CTX"
[[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: child-review-gate.py check garbled on exit 0: $TREE_RC $TREE_OUT"
cp "$TH_TMP/crg.real" "$TH_SHIM/child-review-gate.py"
# Pre-PR r1: an untracked file is unfinished work (a cleanup --force would
# delete it): sync. Only the receipt cache (.keepur/) may stay untracked.
echo wip >"$WT/new-module.py"
mg --context "$CTX"
[[ "$(step)" == sync && "$(val fact.worktree-clean)" == no && "$(val fact.dirty)" == new-module.py ]] \
  || th_fail "merge: an untracked implementation file -> sync (revert: --untracked-files=no): $TREE_OUT"
rm "$WT/new-module.py"; mkdir -p "$WT/src/deep"; echo wip >"$WT/src/deep/x.py"
mg --context "$CTX"
[[ "$(step)" == sync && "$(val fact.dirty)" == src/deep/x.py ]] || th_fail "merge: a nested untracked file -> sync: $TREE_OUT"
rm -r "$WT/src"; echo cache >"$WT/.keepur/other-cache.json"
mg --context "$CTX"
[[ "$(step)" == merge ]] || th_fail "merge: the receipt cache stays untracked: $TREE_OUT"
rm "$WT/.keepur/other-cache.json"
# A failed status read is exit 2, never sync (and never clean).
mv "$WT/.git" "$TH_TMP/wt-git"
mg --context "$CTX"
[[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: a failed git status read: $TREE_RC $TREE_OUT"
mv "$TH_TMP/wt-git" "$WT/.git"
# Coverage binds to the PR's own head (headRefOid): a PR whose head is not the
# audited branch's pushed head (a fork sharing the name) never answers.
python3 -c 'import json,sys; p=sys.argv[1]; rows=json.load(open(p)); rows[0]["headRefOid"]="f"*40; json.dump(rows, open(p, "w"))' "$TH_TMP/prs.json"
mg --context "$CTX"
[[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: a PR head other than the reviewed branch head (revert: step=merge): $TREE_RC $TREE_OUT"
python3 -c 'import json,sys; p=sys.argv[1]; rows=json.load(open(p)); rows[0]["headRefOid"]=sys.argv[2]; json.dump(rows, open(p, "w"))' "$TH_TMP/prs.json" "$c2"
# verify-merge.sh is asked by the audited URL, with no GH_REPO to redirect it;
# its exit 1 is "not merged" only beside an OPEN PR, its exit 2 (or a garbled
# verification) a failed read.
cp "$TH_SHIM/verify-merge.sh" "$TH_SHIM/verify-merge.sh.real"
cat >"$TH_SHIM/verify-merge.sh" <<'STUB'
#!/usr/bin/env bash
echo "$1 GH_REPO=${GH_REPO-unset}" >>"${0%/*}/../vm.calls"
if [[ -f "${0%/*}/../vm.answer" ]]; then read -r rc out <"${0%/*}/../vm.answer"; echo "$out"; exit "$rc"; fi
exec /bin/bash "$0.real" "$@"
STUB
: >"$TH_TMP/vm.calls"
GH_REPO=evil/elsewhere mg --context "$CTX"
[[ "$(step)" == merge && "$(cat "$TH_TMP/vm.calls")" == "$PR GH_REPO=unset" ]] \
  || th_fail "merge: verify-merge.sh gets the audited URL and no GH_REPO (revert: a bare number): $(cat "$TH_TMP/vm.calls") $TREE_OUT"
for answer in "2 -" "3 -" "0 not-a-sha" "0 -"; do
  echo "$answer" >"$TH_TMP/vm.answer"
  mg --context "$CTX"
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: verify-merge.sh answering '$answer' is a failed read: $TREE_RC $TREE_OUT"
done
echo "1 -" >"$TH_TMP/vm.answer"
mg --context "$CTX"
[[ "$(step)" == merge && "$(val fact.phase)" == pre-merge ]] || th_fail "merge: verify-merge.sh's exit 1 beside an OPEN PR: $TREE_OUT"
rm "$TH_TMP/vm.answer"; mv "$TH_SHIM/verify-merge.sh.real" "$TH_SHIM/verify-merge.sh"
# The merge gate's own answer, garbled, is a failed read (never coherence).
stub_sub tree-step.sh coherence 0 "armed"
mg --context "$CTX"
[[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: a garbled coherence --merge answer: $TREE_RC $TREE_OUT"
unstub tree-step.sh
# Pre-PR r30 (finding 1's class): each fact of the merge gate's answer once;
# a repeated one is a failed read, never the refusal either copy names
# (revert: exit 1, the target mismatch relayed).
stub_sub tree-step.sh coherence 1 "$(printf 'refused\nreason=target-mismatch\nfact.audit=clean\nfact.pr=%s\nfact.base=-\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=none\nfact.unresolved=none\nfact.merged=1\nfact.repository=other/fixture' "$PR")"
mg --context "$CTX"
[[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "pre-PR r30: merge: a coherence --merge answer naming a fact twice: $TREE_RC $TREE_OUT"
unstub tree-step.sh
stub_sub epic-tree.sh epic-of 0 "garbage"
mg --context "$CTX"
[[ "$TREE_RC" == 2 ]] || th_fail "merge: a garbled epic-of is a failed read, never 'not under the epic': $TREE_RC $TREE_OUT"
unstub epic-tree.sh
tunlabel KPR-1 coherence-pending
tg_pr mokie/kpr-x epic/kpr-1 8 MERGED x 9999999aaaa 2026-10-03T00:00:00Z
mg --context "$CTX"
[[ "$(step)" == coherence ]] || th_fail "merge: canon pending -> coherence, before everything: $TREE_OUT"
python3 -c 'import json,sys; p=sys.argv[1]; json.dump([r for r in json.load(open(p)) if r["number"] != 8], open(p, "w"))' "$TH_TMP/prs.json"
# Post-merge: a squash merge onto a moved epic (Rec 2: never sync).
tg_commit epic/kpr-1 "the epic moves again" >/dev/null
git -C "$TH_WORK" fetch -q origin; git -C "$TH_WORK" checkout -q -B epic/kpr-1 origin/epic/kpr-1
git -C "$TH_WORK" merge -q --squash origin/mokie/kpr-2 >/dev/null 2>&1; _tg commit -q --allow-empty -m "KPR-2 (squash)"; git -C "$TH_WORK" push -q origin epic/kpr-1 2>/dev/null
ms="$(tg_head epic/kpr-1)"
python3 -c 'import json,sys; p=sys.argv[1]; rows=json.load(open(p)); rows[0].update(state="MERGED", mergeCommit={"oid": sys.argv[2]}); json.dump(rows, open(p, "w"))' "$TH_TMP/prs.json" "$ms"
mg
[[ "$TREE_RC" == 0 && "$(step)" == publish && "$(val fact.phase)" == post-merge && "$(val fact.merge-sha)" == "$ms" ]] \
  || th_fail "merge: squash-merged, unregistered -> publish (Rec 2): $TREE_RC $TREE_OUT"
# Pre-PR r1: registration is the coherence audit's own reading (tree-step.sh
# coherence --sha), so a bold `**Merge SHA:**` entry the audit accepts
# registers here too (revert: a second reader saw no match -> publish forever).
tcomment KPR-1 2026-10-12T23:00:00.000Z "# Decision Register Entry

- **Child:** \`KPR-2\`
- **Merge SHA:** \`${ms:0:12}\`

## Verdict

\`ALIGNED\`"
mg
bold_entry="$(val fact.entry)"
[[ "$(step)" == route && "$bold_entry" != - ]] || th_fail "merge: a bold Merge SHA registers (the audit's reading) -> route: $TREE_OUT"
tree_run tree-step.sh coherence KPR-1 --repo "$TH_REPO"
[[ "$TREE_OUT" != *"$ms"* ]] || th_fail "merge: the audit and the close-out disagree on the bold entry: $TREE_OUT"
tcomment KPR-1 2026-10-13T00:00:00.000Z "# Decision Register Entry

Child: \`KPR-2\` · Merge SHA: \`${ms:0:12}\`

## Verdict

\`ALIGNED\`"
mg
entry="$(val fact.entry)"
[[ "$(step)" == route && "$entry" != - && "$entry" != "$bold_entry" ]] || th_fail "merge: registered, unrouted -> route (the newest entry): $TREE_OUT"
mg --routed "$bold_entry"
[[ "$(step)" == route ]] || th_fail "merge: --routed naming an older entry -> route: $TREE_OUT"
mg --routed e-wrong
[[ "$(step)" == route ]] || th_fail "merge: a wrong --routed -> route: $TREE_OUT"
mg --routed "$entry"
[[ "$(step)" == cleanup && "$(val fact.branch)" == present && "$(val fact.worktree-clean)" == yes ]] \
  || th_fail "merge: routed -> cleanup: $TREE_OUT"
# Pre-PR r2: after a crash, the worktree's cleanliness is read now, never
# carried from before the merge: a file added since shows (the receipt cache
# never does). The forced removal's own re-check and refusal are
# cleanup-branch.sh's, pinned in test-cleanup-branch.sh (Case 4).
mkdir -p "$WT/.keepur" && echo '{}' >"$WT/.keepur/receipt.json" && echo wip >"$WT/after-crash.ts"
mg --routed "$entry"
[[ "$(step)" == cleanup && "$(val fact.worktree-clean)" == no && "$(val fact.dirty)" == after-crash.ts ]] \
  || th_fail "merge: a post-merge worktree's current cleanliness: $TREE_OUT"
rm "$WT/after-crash.ts"
mg --routed "$entry"
[[ "$(step)" == cleanup && "$(val fact.worktree-clean)" == yes ]] || th_fail "merge: only the receipt cache left -> clean: $TREE_OUT"
git -C "$TH_REPO" worktree remove --force "$WT"; git -C "$TH_REPO" branch -q -D mokie/kpr-2
mg --routed "$entry"
[[ "$(step)" == cleanup && "$(val fact.worktree)" == gone && "$(val fact.branch)" == present ]] || th_fail "merge: the remote branch remains -> cleanup: $TREE_OUT"
git -C "$TH_WORK" push -q origin --delete mokie/kpr-2 2>/dev/null
mg --routed "$entry"
[[ "$(step)" == record ]] || th_fail "merge: cleaned -> record: $TREE_OUT"
[[ "$(val fact.child)" == open && "$(val fact.done-comment)" == "Merge SHA: $ms · PR: $PR" ]] \
  || th_fail "r5 merge: record names its first write, the done comment: $TREE_OUT"
# Pre-PR r5: the done comment first, then the child done. The crash prefix
# between the two (the comment posted, the child open) is still record, and
# names the remaining write (fact.done-comment=posted, fact.child=open).
tcomment KPR-2 2026-10-13T11:00:00.000Z "$(val fact.done-comment)"
mg --routed "$entry"
[[ "$(step)" == record && "$(val fact.done-comment)" == posted && "$(val fact.child)" == open ]] \
  || th_fail "r5 merge: the comment posted, the child open -> record: $TREE_OUT"
tedit "iss['KPR-2']['comments'] = [c for c in iss['KPR-2']['comments'] if c['createdAt'] != '2026-10-13T11:00:00.000Z']"
tedit "iss['KPR-2']['state'] = 'completed'"
# Pre-PR r1: the done comment is completion evidence (its Merge SHA and PR
# fields), never a substring: a question naming the SHA is no done comment.
tcomment KPR-2 2026-10-13T12:00:00.000Z "Please inspect ${ms:0:7} before closing."
mg --routed "$entry"
[[ "$(step)" == record ]] || th_fail "merge: a comment merely mentioning the SHA is no done comment (revert): $TREE_OUT"
tcomment KPR-2 2026-10-13T13:00:00.000Z "Done.

- Merge SHA: \`${ms:0:7}\`
- PR: https://github.com/keepur/fixture/pull/8"
mg --routed "$entry"
[[ "$(step)" == record ]] || th_fail "merge: a done comment naming another PR is not this one's: $TREE_OUT"
# The done comment the close-out names (fact.done-comment), posted as is, is read back as one.
[[ "$(val fact.done-comment)" == "Merge SHA: $ms · PR: $PR" ]] || th_fail "merge: record names its done comment: $TREE_OUT"
tcomment KPR-2 2026-10-14T00:00:00.000Z "Merged and published (register entry $entry).

$(val fact.done-comment)"
mg --routed "$entry"
[[ "$(step)" == done ]] || th_fail "merge: recorded -> done: $TREE_OUT"
# Exits: a ticket outside the epic, a PR on another base, a PR that does not read.
tree_run epic-step.sh merge KPR-11 --repo "$TH_REPO" --pr "$PR" --run runMe
[[ "$TREE_RC" == 1 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: a ticket outside the epic: $TREE_RC $TREE_OUT"
tg_pr mokie/kpr-2 main 9 OPEN x
tree_run epic-step.sh merge KPR-2 --repo "$TH_REPO" --pr https://github.com/keepur/fixture/pull/9 --run runMe
[[ "$TREE_RC" == 1 ]] || th_fail "merge: a PR on another base: $TREE_RC $TREE_OUT"
tree_run epic-step.sh merge KPR-2 --repo "$TH_REPO" --pr https://github.com/other/fixture/pull/7 --run runMe
[[ "$TREE_RC" == 1 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: a PR of another repository is never read: $TREE_RC $TREE_OUT"
tree_run epic-step.sh merge KPR-2 --repo "$TH_REPO" --pr https://github.com/keepur/fixture/pull/99 --run runMe
[[ "$TREE_RC" == 2 ]] && ! grep -q '^step=' <<<"$TREE_OUT" || th_fail "merge: an unreadable PR: $TREE_RC $TREE_OUT"
tree_run epic-step.sh merge KPR-2 --repo "$TH_REPO" --pr "$PR" --run runMe --context nothex
[[ "$TREE_RC" == 2 ]] || th_fail "merge: a malformed --context is a usage error: $TREE_RC"
tree_teardown
# Pre-PR r4: an unforeseen failure is exit 2, never the interpreter's exit 1
# (which select, adopt and merge document as a negative fact). The pure CLI
# over facts of the wrong type, and each gathering subcommand with its reader
# made to raise an unforeseen error (revert: exit 1).
for sub in select-of classify-of pair-of adopt-of; do
  set +e; out="$(printf '{"run":"r","epic":"x","child":"x","a":"x","b":"x","nodes":"x","facts":"x"}' | bash "$TH_SRC/epic-step.sh" "$sub" 2>&1)"; rc=$?; set -e
  [[ "$rc" == 2 ]] || th_fail "r4 pure $sub over facts of the wrong type: exit $rc ($out)"
done
for sub in select adopt merge; do
  set +e
  out="$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import epic_step_gather as g
def boom(*a, **k): raise RuntimeError("unforeseen")
g.gather = g.adopt = g.merge = boom
sys.exit(g.main([sys.argv[2], "KPR-1", "--run", "r", "--repo", "/nowhere"]))' "$TH_SRC" "$sub" 2>&1)"; rc=$?
  set -e
  [[ "$rc" == 2 && "$out" == *"a failed read"* ]] || th_fail "r4 gather $sub raising an unforeseen error: exit $rc ($out)"
done
# Pre-PR r5: a resume's changed paths are read at both tips of its branch,
# the local branch and origin's, united; neither is proven authoritative, so
# work pushed from elsewhere (origin ahead of the local branch) is reserved
# too, and a failed read of an existing tip is the unknown surface (None),
# never the other tip's paths (revert: the local paths only).
CP="$(mktemp -d)"
(
  set -e
  g() { git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
  git init -q --bare "$CP/origin.git"
  g init -q -b main "$CP/w"; g -C "$CP/w" remote add origin "$CP/origin.git"
  echo base >"$CP/w/base"; g -C "$CP/w" add -A; g -C "$CP/w" commit -qm base
  g -C "$CP/w" branch epic/kpr-1; g -C "$CP/w" push -q origin main epic/kpr-1
  g -C "$CP/w" checkout -qb mokie/kpr-3-x epic/kpr-1
  mkdir -p "$CP/w/src"; echo a >"$CP/w/src/a.py"; g -C "$CP/w" add -A; g -C "$CP/w" commit -qm a
  g -C "$CP/w" push -q origin mokie/kpr-3-x
  g clone -q "$CP/origin.git" "$CP/elsewhere"; g -C "$CP/elsewhere" checkout -q mokie/kpr-3-x
  echo b >"$CP/elsewhere/src/b.py"; g -C "$CP/elsewhere" add -A; g -C "$CP/elsewhere" commit -qm b
  g -C "$CP/elsewhere" push -q origin mokie/kpr-3-x
  g -C "$CP/w" fetch -q origin
  g -C "$CP/w" checkout -qb mokie/kpr-4-local epic/kpr-1
  mkdir -p "$CP/w/src"; echo c >"$CP/w/src/c.py"; g -C "$CP/w" add -A; g -C "$CP/w" commit -qm c
) >/dev/null 2>&1 || th_fail "r5 changed-paths fixture"
python3 - "$TH_SRC" "$CP/w" <<'PY' || th_fail "r5 changed paths at both tips"
import sys
sys.path.insert(0, sys.argv[1])
import epic_step_gather as g
repo = sys.argv[2]
got = g.changed_paths(repo, "KPR-1", "KPR-3")
assert got is not None and sorted(got) == ["src/a.py", "src/b.py"], got  # origin's newer work reserved
got = g.changed_paths(repo, "KPR-1", "KPR-4")
assert got == ["src/c.py"], got  # a local-only branch: its one tip
real, real_bytes = g.run, g.run_bytes
# Pre-PR r29: the merge-base is read from git's bytes (run_bytes, through
# lane_records.oid_answer) as the diff is since r6: both readers fail here.
def failing(cmd, **k):
    if any("origin/mokie/kpr-3-x" in c for c in cmd) and cmd[3] in ("diff", "merge-base"):
        return 128, "", "fatal"
    return real(cmd, **k)
def failing_bytes(cmd, **k):
    if any("origin/mokie/kpr-3-x" in c for c in cmd) and cmd[3] in ("diff", "merge-base"):
        return 128, b"", "fatal"
    return real_bytes(cmd, **k)
g.run, g.run_bytes = failing, failing_bytes
assert g.changed_paths(repo, "KPR-1", "KPR-3") is None  # a failed origin read: the surface is unknown
PY
rm -rf "$CP"
# Pre-PR r6: a resume's changed paths are read NUL-delimited, so a name git
# C-quotes in line output (`"src/\303\251.ts"`, and one with a newline) is
# the path it names, inside the surface `src/**` reserves (revert: the quoted
# string, which no surface pattern matches, so a pair over src/** passed).
CP="$(mktemp -d)"
(
  set -e
  g() { git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
  g init -q -b main "$CP/w"
  echo base >"$CP/w/base"; g -C "$CP/w" add -A; g -C "$CP/w" commit -qm base
  g -C "$CP/w" branch epic/kpr-1
  g -C "$CP/w" checkout -qb mokie/kpr-3-x epic/kpr-1
  mkdir -p "$CP/w/src"; echo a >"$CP/w/src/é.ts"; echo b >"$CP/w/src/$(printf 'n\nl.ts')"
  g -C "$CP/w" add -A; g -C "$CP/w" commit -qm a
) >/dev/null 2>&1 || th_fail "r6 quoted-paths fixture"
python3 - "$TH_SRC" "$CP/w" <<'PY' || th_fail "r6 changed paths read NUL-delimited"
import sys
sys.path.insert(0, sys.argv[1])
import epic_step_gather as g
got = g.changed_paths(sys.argv[2], "KPR-1", "KPR-3")
assert got is not None and sorted(got) == ["src/n\nl.ts", "src/\u00e9.ts"], got
PY
rm -rf "$CP"
echo "PASS test-epic-step-wiring"
