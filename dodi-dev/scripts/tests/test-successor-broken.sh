#!/usr/bin/env bash
# KPR-869 § 5 — successor.sh broken, the one break predicate: the pure table
# (broken-of: facts in, answer out) for origins, resets, N - 1 / N / N + 1
# ended guard claims, stale and fresh claims, advances, the legacy hold and
# Rec 4's precedence; then the reads (broken over the offline fake): claims
# with and without an Origin line, an advance on a descendant as a root's
# newest reset (Rec 3), comments read only when the claims alone would break,
# the notice and `guard-loop-broken` never read, and a read failure exit 2.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=successor-harness.sh
source "$HERE/successor-harness.sh"
sh_setup
FX="$SH_TMP/facts.json"

# --- the pure table ------------------------------------------------------------
# of <labels csv|-> <advances: csv of id@minute, '-' none, 'null' unread> <claim>...
#   claim: id:minute:state:origin (minute: minutes after 12:00Z)
of() {
  python3 - "$FX" "$@" <<'PY'
import json, sys
out, labels, adv, claims = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
t = lambda m: "2026-10-07T12:%02d:00.000Z" % int(m)
f = {"actor": "KPR-1", "labels": [] if labels == "-" else labels.split(","),
     "advances": None if adv == "null" else [] if adv == "-" else
     [{"id": a.split("@")[0], "created": t(a.split("@")[1])} for a in adv.split(",")],
     "claims": [dict(zip(("id", "created", "state", "origin"), (c.split(":")[0], t(c.split(":")[1]), c.split(":")[2], c.split(":")[3])))
                for c in claims]}
json.dump(f, open(out, "w"))
PY
  run bash "$SUCC" broken-of "$FX"
}
want() {  # <rc> <output prefix> <label>
  [[ "$rc" -eq "$1" && "$out" == "$2"* ]] || sh_fail "$3: want rc=$1 '$2…', got rc=$rc '$out' $err"
}
# With no reset every guard claim counts: N - 1, N, N + 1 ended.
of - - g1:1:no-op:guard g2:2:no-op:guard;                      want 1 "no actor=KPR-1 guard-ended=2" n-minus-1
of - - g1:1:no-op:guard g2:2:no-op:guard g3:3:error:guard;     want 0 "loop actor=KPR-1 reset=none guard=g1,g2,g3" n
of - - g1:1:no-op:guard g2:2:stale:guard g3:3:parked:guard g4:4:taken-over:guard
want 0 "loop actor=KPR-1 reset=none guard=g1,g2,g3" n-plus-1-basis-first-three
# A stale claim counts (a crashed session); a fresh one neither counts nor resets.
of - - g1:1:stale:guard g2:2:stale:guard g3:3:open:guard;       want 1 "no actor=KPR-1 guard-ended=2" fresh-not-counted
of - - g1:1:stale:guard g2:2:open:guard g3:3:no-op:guard g4:4:no-op:guard
want 0 "loop actor=KPR-1 reset=none guard=g1,g3,g4" fresh-no-reset
# Resets: an operator or ruling claim, open or closed in any state, a lost
# acquire (no-op) included; only guard claims after the newest reset count.
for st in open stale parked refresh-park bloat-handoff no-op ruled taken-over error stranded; do
  for o in operator ruling; do
    of - - g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard r:4:$st:$o g4:5:no-op:guard g5:6:no-op:guard
    want 1 "no actor=KPR-1 guard-ended=2" "reset-$o-$st"
  done
done
# The comments are needed only when the claims alone would break the epic.
of - null g1:1:no-op:guard g2:2:no-op:guard;                     want 1 "no" no-break-no-comments
of - null r:0:no-op:operator g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard
want 3 "need-comments actor=KPR-1" claims-alone-break
of - '-' r:0:no-op:operator g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard
want 0 "loop actor=KPR-1 reset=claim:r@2026-10-07T12:00:00.000Z guard=g1,g2,g3" reset-then-three
# An operator claim among them ends it.
of - - g1:1:no-op:guard g2:2:no-op:guard op:3:refresh-park:operator g3:4:no-op:guard
want 1 "no actor=KPR-1 guard-ended=1" operator-among-them
# A productive session after a reset (its advance), then three fruitless guard
# ones, breaks; the basis names the advance.
of - a1@5 r:0:no-op:operator p:4:refresh-park:guard g1:6:no-op:guard g2:7:no-op:guard g3:8:no-op:guard
want 0 "loop actor=KPR-1 reset=advance:a1@2026-10-07T12:05:00.000Z guard=g1,g2,g3" productive-then-three
# A fixture missing a reset answers broken; the complete one does not.
of - '-' g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard;   want 0 "loop" missing-reset-broken
of - a@2 g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard;   want 1 "no" complete-not-broken
# An advance at the same instant as a guard claim is not after it: strictly after.
of - a@3 g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard g4:4:no-op:guard
want 1 "no" advance-tie
# The legacy hold: the label alone holds whatever the claims; a guard claim after
# it changes nothing; no label (a legacy comment alone is no fact here) holds nothing.
of successor-chain-broken - ;                                      want 0 "held actor=KPR-1 label=successor-chain-broken" held-no-claims
of successor-chain-broken - op:1:open:operator g1:2:no-op:guard;   want 0 "held" held-guard-after
of epic,successor-chain-broken - op:1:refresh-park:operator;       want 0 "held" held-operator-claim
of - - ;                                                           want 1 "no actor=KPR-1 guard-ended=0" nothing
# Rec 4: a loop break and the legacy hold together: the loop answers (G7).
of successor-chain-broken - g1:1:no-op:guard g2:2:no-op:guard g3:3:no-op:guard
want 0 "loop actor=KPR-1 reset=none" rec4-loop-before-held
# guard-loop-broken is the gate's mirror, never an input.
of guard-loop-broken - g1:1:no-op:guard;                          want 1 "no" mirror-label-not-read
# Facts outside the vocabulary: an unknown origin or state, an unreadable time.
of - - g1:1:no-op:runner;                                          want 2 "" unknown-origin
of - - g1:1:no-op:Guard;                                           want 2 "" origin-case
of - - g1:1:closed:guard;                                          want 2 "" unknown-state
of - - g1:1:?:guard;                                               want 2 "" unread-state
printf '{"labels": [], "claims": [{"id": "g1", "created": "yesterday", "state": "no-op", "origin": "guard"}]}' >"$FX"
run bash "$SUCC" broken-of "$FX"; want 2 "" unreadable-time
printf 'not json' >"$FX"; run bash "$SUCC" broken-of "$FX"; want 2 "" unreadable-facts
# Pre-PR r3: a damaged label or key in the facts is a failed read, never `no`.
printf '{"labels": ["successor-chain-bro\xef\xbf\xbden"], "claims": []}' >"$FX"
run bash "$SUCC" broken-of "$FX"; want 2 "" damaged-label
printf '{"labels": [], "claims": [], "acto\xef\xbf\xbd": "KPR-1"}' >"$FX"
run bash "$SUCC" broken-of "$FX"; want 2 "" damaged-key

# --- the reads: broken over the fake ------------------------------------------
# gclaim <issue> <run> <created-epoch> <exit-state|stale|open> [origin|-]
gclaim() {
  local refreshed state="$4" oline=""
  refreshed="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [[ "$state" != stale ]] || { refreshed="2000-01-01T00:00:00Z"; state=open; }
  [[ "${5:-guard}" == - ]] || oline="
- Origin: \`${5:-guard}\`"
  sh_comment "$1" "$(sh_iso "$3")" "# Driver Claim

Epic: \`u-$1\`

## Claim

- Session run id: \`$2\`
- Refreshed at: \`$refreshed\`
- Lease window: \`20m\`$oline

## Exit

- Exit state: \`$state\`
- Released at: \`<pending>\`"
}
brk() { run bash "$SUCC" broken "$1"; }
reads() { grep -c "$1" "$FAKE_LINEAR_STATE.log" || true; }
# Three ended guard claims, no reset: loop; the notice and the mirror label
# are on the epic and change nothing.
sh_linear_init KPR-1
gclaim KPR-1 g1 $((SH_T0 - 900)) no-op; gclaim KPR-1 g2 $((SH_T0 - 800)) stale; gclaim KPR-1 g3 $((SH_T0 - 700)) error
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 600)))" $'# Guard Loop Broken\n\nEpic: `KPR-1`'
sh_label KPR-1 guard-loop-broken
brk KPR-1; [[ "$rc" -eq 0 && "$out" == "loop actor=KPR-1 reset=none guard="*","*","* ]] || sh_fail "reads-loop: rc=$rc $out $err"
# A claim without an Origin line (written before the cutover) is a reset.
gclaim KPR-1 legacy $((SH_T0 - 500)) parked -
gclaim KPR-1 g4 $((SH_T0 - 400)) no-op
brk KPR-1; [[ "$rc" -eq 1 && "$out" == "no actor=KPR-1 guard-ended=1" ]] || sh_fail "reads-legacy-claim-resets: rc=$rc $out $err"
# Comments are read only when the claims alone would break: here they would not.
: >"$FAKE_LINEAR_STATE.log"
brk KPR-1; [[ "$rc" -eq 1 ]] || sh_fail "reads-no-comment-read: rc=$rc"
[[ "$(reads 'children')" -eq 0 ]] || sh_fail "reads-no-comment-read: descendants were read: $(cat "$FAKE_LINEAR_STATE.log")"
# Rec 3: a root's newest reset may be an advance on any descendant (a lane
# checkpoint on a grandchild), pinned as intended.
sh_linear_init KPR-1
sh_child KPR-1 KPR-10; sh_child KPR-10 KPR-100
gclaim KPR-1 op $((SH_T0 - 1000)) refresh-park operator
gclaim KPR-1 g1 $((SH_T0 - 900)) no-op; gclaim KPR-1 g2 $((SH_T0 - 800)) no-op; gclaim KPR-1 g3 $((SH_T0 - 700)) no-op
brk KPR-1; [[ "$rc" -eq 0 && "$out" == "loop actor=KPR-1 reset=claim:"* ]] || sh_fail "rec3-before: rc=$rc $out $err"
sh_comment KPR-100 "$(sh_iso $((SH_T0 - 850)))" $'# Lane Checkpoint\n\nTicket: `KPR-100`'
brk KPR-1; [[ "$rc" -eq 1 ]] || sh_fail "rec3-descendant-advance: rc=$rc $out $err"
# A gate-transition announcement on a child is an advance too; the notice is not.
sh_linear_init KPR-1
sh_child KPR-1 KPR-10
gclaim KPR-1 g1 $((SH_T0 - 900)) no-op; gclaim KPR-1 g2 $((SH_T0 - 800)) no-op; gclaim KPR-1 g3 $((SH_T0 - 700)) no-op
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 850)))" $'# Guard Loop Broken\n\nEpic: `KPR-1`'
brk KPR-1; [[ "$rc" -eq 0 ]] || sh_fail "notice-not-an-advance: rc=$rc $out $err"
sh_comment KPR-10 "$(sh_iso $((SH_T0 - 850)))" $'# Ready To Implement\n\nTicket: `KPR-10`'
brk KPR-1; [[ "$rc" -eq 1 ]] || sh_fail "announcement-advance: rc=$rc $out $err"
# The legacy hold read from the label (paged with the labels read).
sh_linear_init KPR-1
sh_label KPR-1 successor-chain-broken
brk KPR-1; [[ "$rc" -eq 0 && "$out" == "held actor=KPR-1 label=successor-chain-broken" ]] || sh_fail "reads-held: rc=$rc $out $err"
# Pre-PR r3: the owning scripts' answers go through the read gate: a damaged
# label in epic-tree.sh's labels answer, or a damaged field in driver-claim.sh's
# claims answer, is exit 2, never `no` (each owner stubbed to answer it).
sh_linear_init KPR-1
for o in epic-tree driver-claim; do
  mv "$SH_SHIM/$o.sh" "$SH_SHIM/$o.real.sh"
  printf '#!/usr/bin/env bash
if [[ "$1" == %s && -f "%s/%s.answer" ]]; then cat "%s/%s.answer"; exit 0; fi
exec bash "%s/%s.real.sh" "$@"
' \
    "$([[ $o == epic-tree ]] && echo labels || echo claims)" "$SH_LOG" "$o" "$SH_LOG" "$o" "$SH_SHIM" "$o" >"$SH_SHIM/$o.sh"
done
printf 'epic\nsuccessor-chain-bro\xef\xbf\xbden\n' >"$SH_LOG/epic-tree.answer"
brk KPR-1; [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "reads-damaged-label: rc=$rc $out $err"
rm -f "$SH_LOG/epic-tree.answer"
printf 'c1\t2026-10-07T12:00:00.000Z\tg1\tno-op\t-\tgu\xef\xbf\xbdrd\n' >"$SH_LOG/driver-claim.answer"
brk KPR-1; [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "reads-damaged-claim: rc=$rc $out $err"
printf 'c1\t2026-10-07T12:00:00.000Z\tg1\tno-op\t-\tguard\n' >"$SH_LOG/driver-claim.answer"
brk KPR-1; [[ "$rc" -eq 1 && "$out" == "no actor=KPR-1 guard-ended=1" ]] || sh_fail "reads-stub-clean: rc=$rc $out $err"
for o in epic-tree driver-claim; do mv -f "$SH_SHIM/$o.real.sh" "$SH_SHIM/$o.sh"; done
rm -f "$SH_LOG/driver-claim.answer"
# A legacy `# Successor Chain Broken` comment without the label holds nothing.
sh_linear_init KPR-1
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 100)))" $'# Successor Chain Broken\n\nActor: `KPR-1`'
brk KPR-1; [[ "$rc" -eq 1 ]] || sh_fail "reads-legacy-comment: rc=$rc $out"
# An unknown claim origin, or a failed read, is exit 2 with no answer.
sh_linear_init KPR-1
gclaim KPR-1 g1 $((SH_T0 - 900)) no-op runner
brk KPR-1; [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "reads-unknown-origin: rc=$rc $out"
sh_linear_init KPR-1
gclaim KPR-1 g1 $((SH_T0 - 900)) no-op; gclaim KPR-1 g2 $((SH_T0 - 800)) no-op; gclaim KPR-1 g3 $((SH_T0 - 700)) no-op
for f in "comments(" "labels("; do
  sh_fail_on "$f"; brk KPR-1
  [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "reads-failure ($f): rc=$rc $out"
done
sh_fail_on ""
brk KPR-1; [[ "$rc" -eq 0 ]] || sh_fail "reads-restored: rc=$rc $out $err"
run bash "$SUCC" broken; [[ "$rc" -eq 2 ]] || sh_fail "usage: rc=$rc"
run bash "$SUCC" broken 'bad id'; [[ "$rc" -eq 2 ]] || sh_fail "usage-id: rc=$rc"

# --- KPR-869 § 4: Step 0 reads the predicate for a guard origin --------------
# tree-step.sh actionable, before and after the acquire, over the same fake: a
# held or loop-broken epic, or a dormant one, answers no / exit before the
# acquire and release-no-op after it, reading neither the tree nor select.
act() { run bash "$SH_SHIM/tree-step.sh" actionable KPR-1 --origin "${1:-guard}" --run runMe --repo "$SH_TMP"; }
fact() { sed -n "s/^fact\.$1=//p" <<<"$out"; }
sh_linear_init KPR-1
sh_label KPR-1 successor-chain-broken
act; [[ "$rc" -eq 0 && "$(head -n 2 <<<"$out")" == $'actionable=no\nstep=exit' && "$(fact break)" == held && "$(fact kind)" == - ]] \
  || sh_fail "step0-held-before: rc=$rc $out $err"
gclaim KPR-1 runMe $((SH_T0 - 60)) open
act; [[ "$rc" -eq 0 && "$(sed -n 2p <<<"$out")" == step=release-no-op && "$(fact claim)" == own ]] || sh_fail "step0-held-after: rc=$rc $out $err"
sh_linear_init KPR-1
gclaim KPR-1 g1 $((SH_T0 - 900)) no-op; gclaim KPR-1 g2 $((SH_T0 - 800)) no-op; gclaim KPR-1 g3 $((SH_T0 - 700)) no-op
act; [[ "$rc" -eq 0 && "$(sed -n 2p <<<"$out")" == step=exit && "$(fact break)" == loop ]] || sh_fail "step0-loop-before: rc=$rc $out $err"
sh_linear_init KPR-1
sh_ready KPR-1 $((SH_T0 - 600))
act; [[ "$rc" -eq 0 && "$(sed -n 2p <<<"$out")" == step=exit && "$(fact step0)" == release-no-op && "$(fact break)" == - ]] \
  || sh_fail "step0-dormant-before: rc=$rc $out $err"
# Pre-PR r5 (finding 1): the whole broken reply is read through the gate, not
# its first word: a damaged field after a valid `no` is actionable's exit 2,
# before the acquire (never acquire) and after it (never boot). successor.sh
# is stubbed to answer the damaged line for `broken` alone.
mv "$SH_SHIM/successor.sh" "$SH_SHIM/successor.real.sh"
printf '#!/usr/bin/env bash
if [[ "$1" == broken && -f "%s/broken.answer" ]]; then cat "%s/broken.answer"; exit "$(cat "%s/broken.rc" 2>/dev/null || echo 1)"; fi
exec bash "%s/successor.real.sh" "$@"
' "$SH_LOG" "$SH_LOG" "$SH_LOG" "$SH_SHIM" >"$SH_SHIM/successor.sh"
sh_linear_init KPR-1
printf 'no actor=KPR-1 guard-end\xef\xbf\xbdd=0\n' >"$SH_LOG/broken.answer"
act; [[ "$rc" -eq 2 && "$out" != *actionable=* && "$err" == *"successor.sh broken KPR-1 failed or answered outside"* ]] || sh_fail "step0-damaged-reply-before: rc=$rc $out $err"
gclaim KPR-1 runMe $((SH_T0 - 60)) open
act; [[ "$rc" -eq 2 && "$out" != *actionable=* && "$err" == *"successor.sh broken KPR-1 failed or answered outside"* ]] || sh_fail "step0-damaged-reply-after: rc=$rc $out $err"
for bad in 'no actor=KPR-1 guard-ended=0 junk' 'no actor=KPR-2 guard-ended=0' $'no actor=KPR-1 guard-ended=0\nno actor=KPR-1 guard-ended=0'; do
  printf '%s\n' "$bad" >"$SH_LOG/broken.answer"
  act; [[ "$rc" -eq 2 && "$out" != *actionable=* && "$err" == *"successor.sh broken KPR-1 failed or answered outside"* ]] || sh_fail "step0-bad-reply ($bad): rc=$rc $out $err"
done
# The same stub's clean answer reads (held: Step 0 stops on it).
printf 'held actor=KPR-1 label=successor-chain-broken\n' >"$SH_LOG/broken.answer"; echo 0 >"$SH_LOG/broken.rc"
act; [[ "$rc" -eq 0 && "$(sed -n 2p <<<"$out")" == step=release-no-op && "$(fact break)" == held ]] || sh_fail "step0-stub-clean: rc=$rc $out $err"
printf 'held actor=KPR-1 label=successor-chain-bro\xef\xbf\xbden\n' >"$SH_LOG/broken.answer"
act; [[ "$rc" -eq 2 && "$out" != *actionable=* && "$err" == *"successor.sh broken KPR-1 failed or answered outside"* ]] || sh_fail "step0-damaged-held: rc=$rc $out $err"
rm -f "$SH_LOG/broken.answer" "$SH_LOG/broken.rc"; mv -f "$SH_SHIM/successor.real.sh" "$SH_SHIM/successor.sh"
# A failed break read is actionable's exit 2, never an answer.
sh_linear_init KPR-1
sh_fail_on "labels("; act; sh_fail_on ""
[[ "$rc" -eq 2 && "$out" != *actionable=* ]] || sh_fail "step0-break-read-failure: rc=$rc $out"

# --- the legacy hold is never added (§ 5): since KPR-1079 removed the guard's
# mirror writer, successor.sh adds no label at all; successor-chain-broken is
# read and removed, nothing else.
[[ "$(grep -cE '_label_mutation +add' "$HERE/../successor.sh")" -eq 0 ]] \
  && ! grep -qE '_provision_label|issueLabelCreate' "$HERE/../successor.sh" \
  || sh_fail "legacy-hold-add: successor.sh adds a label"
! grep -nE 'issueAddLabel|_label_mutation +add' "$HERE/../tree-step.sh" \
  || sh_fail "legacy-hold-add: tree-step adds a label directly"

echo "successor broken tests ok"
