#!/usr/bin/env bash
# successor.sh inside a tree. KPR-869 retired the hand-off (§ 6 the cross-epic
# form, § 8 mark and enqueue themselves): both are refused, writing nothing. Kept: `origin` reads any `Launched by:` line (a legacy tree
# reason's included) as `guard` and a tree-hold key as `ruling`; `step0` does
# not count a `landed-in-parent` child. KPR-998: the tree form of `trigger`,
# tree completions on the run's durable seam record. Offline: the fake Linear
# and a temporary HOME (successor-harness.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=successor-harness.sh
source "$HERE/successor-harness.sh"
sh_setup
/bin/bash -n "$SUCC"
WS="$SH_TMP/work/sub 101"; mkdir -p "$WS"

init() {  # a root KPR-100 with sub-epics 101 and 102, and a flat KPR-1
  sh_linear_init KPR-1 KPR-100
  sh_tree KPR-100 KPR-101 KPR-102
  rm -rf "$SUCC_HOME"
}

# --- the retired hand-off forms are gone, writing nothing (KPR-869 § 8) --------
init
sh_claim KPR-100 runR open $((SH_T0 - 300))
run bash "$SUCC" mark KPR-101 runR --from KPR-100 --origin operator --reason subepic-start --progress yes --workdir "$WS"
[[ "$rc" -eq 2 ]] || sh_fail "mark --from: rc=$rc $err"
run bash "$SUCC" enqueue KPR-101 runR --from KPR-100
[[ "$rc" -eq 2 ]] || sh_fail "enqueue --from: rc=$rc $err"
[[ "$(sh_count KPR-101 '# Successor Marker') $(sh_count KPR-100 '# Successor Marker')" == "0 0" && ! -e "$SUCC_HOME/queue" && ! -e "$SUCC_HOME/enrolled" ]] \
  || sh_fail "the refused forms wrote something"

# --- origin: tree reasons are guard (KPR-869), tree-hold keys are ruling ------
orig() { run bash "$SUCC" origin --prompt "$1"; }
for r in subepic-start ready-to-land landing-handback root-sync; do
  orig "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner ($r, chain chn-1)."
  [[ "$out" == guard ]] || sh_fail "origin $r: $out"
done
for k in landing:KPR-101:abc1234 reval:abc1234:KPR-102 reval:KPR-101:KPR-102 sync:abcdef1 rootpr:1234567; do
  orig "/dodi-dev:drive-epic rule-coherence $k redirect:scope"
  [[ "$out" == ruling ]] || sh_fail "origin key $k: $out"
done
# KPR-797 § 3: an unparseable rule-coherence instruction is malformed (it
# was `operator`, an operator driver start, before KPR-797).
orig "/dodi-dev:drive-epic rule-coherence notakey approve"; [[ "$out" == "malformed reason=bad-key:notakey" ]] || sh_fail "origin non-key: $out"
orig "/dodi-dev:drive-epic rule-coherence landing:KPR-101 approve"; [[ "$out" == "malformed reason=bad-key:landing:KPR-101" ]] || sh_fail "origin half key: $out"
orig "/dodi-dev:drive-epic rule-coherence 5d0361a7 approve"; [[ "$out" == ruling ]] || sh_fail "origin sha: $out"

# --- step0: a landed-in-parent child is not an open child ---------------------
init
sh_ready KPR-100 $((SH_T0 - 60))
sh_label KPR-101 landed-in-parent; sh_label KPR-102 landed-in-parent
run bash "$SUCC" step0 KPR-100 --origin operator
[[ "$rc" -eq 0 && "$out" == "dormant actor=KPR-100 origin=operator" ]] || sh_fail "step0 landed-only: rc=$rc $out $err"
sh_child KPR-100 KPR-103; sh_label KPR-103 epic
run bash "$SUCC" step0 KPR-100 --origin operator
[[ "$rc" -eq 0 && "$out" == "resumable actor=KPR-100 origin=operator" ]] || sh_fail "step0 a new open child: rc=$rc $out"
sh_edit "st['issues']['KPR-103']['state'] = 'canceled'"
run bash "$SUCC" step0 KPR-100 --origin ruling
[[ "$rc" -eq 0 && "$out" == "dormant actor=KPR-100 origin=ruling" ]] || sh_fail "step0 terminal child: rc=$rc $out"
sh_fail_on 'children('
run bash "$SUCC" step0 KPR-100 --origin operator
[[ "$rc" -eq 2 ]] || sh_fail "step0 unreadable children: rc=$rc"

# --- KPR-998: tree completions advance the durable seam count ------------------
# shellcheck source=successor-lane-cases.sh
source "$HERE/successor-lane-cases.sh"
SEAMS="$SUCC_HOME/seams"
# A tree-step.sh eval answer's three fields, as the driver copies them.
ans_seam() {  # <answer text> -> row/step/subject
  printf '%s/%s/%s' "$(sed -n 's/^row=//p' <<<"$1")" "$(sed -n 's/^step=//p' <<<"$1")" "$(sed -n 's/^subject=//p' <<<"$1")"
}
ttrig() {  # run tree-seam [work] [budget] [context]
  # shellcheck disable=SC2046
  run bash "$SUCC" trigger --context "${5:-unavailable}" --epic KPR-100 --run "$1" --tree-seam "$2" --active-lanes 0 --work "${3:-dispatchable}" \
    $( [[ -n "${4:-}" ]] && printf -- '--seam-budget %s' "$4" )
}
# One landing's distinct root eval answers (rows, steps and subjects as
# tree-step.sh names them), more than the default budget's worth.
ANSWERS=(
  $'row=19\naction=start\nstep=pickup\nsubject=KPR-101\nwork=dispatchable'
  $'row=14\naction=landing-attempt\nstep=attempt\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=apply-coherence-pending\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=gate:regression\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=gate:review\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=gate:docs-sync\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=gate:coherence\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=open-pr\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=merge\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=publish-verdict\nsubject=KPR-101\nwork=dispatchable'
  $'row=4\naction=landing\nstep=record-event\nsubject=KPR-101\nwork=dispatchable'
  $'row=6\naction=landed-followons\nstep=label-landed\nsubject=KPR-101\nwork=dispatchable'
  $'row=6\naction=landed-followons\nstep=remove-worktree\nsubject=KPR-101\nwork=dispatchable'
  $'row=13\naction=sync-main\nstep=sync\nsubject=KPR-100\nwork=dispatchable'
)

init
# The root fallback: below the budget it continues, at it the run refresh-parks.
n=0
for a in "${ANSWERS[@]:0:11}"; do
  n=$((n + 1)); ttrig runT "$(ans_seam "$a")"
  [[ "$rc" -eq 0 && "$(kv seams)" == "$n" && "$(kv decision)" == continue && "$(kv fallback)" == seams && "$(kv seam-budget)" == 12 ]] \
    || sh_fail "tree-fallback below the budget ($n): rc=$rc $out $err"
done
ttrig runT "$(ans_seam "${ANSWERS[11]}")"
[[ "$rc" -eq 0 && "$(kv seams)" == 12 && "$(kv decision)/$(kv reason)" == refresh-park/refresh-park ]] || sh_fail "tree-fallback at the budget: rc=$rc $out $err"
# The record, its keys and the gate step's rewrite. Distinct gate steps count apart.
grep -qx $'KPR-100:tree:4-gate-regression-KPR-101\tcounted' "$SEAMS/runT" || sh_fail "tree-key: gate:regression"
grep -qx $'KPR-100:tree:4-gate-review-KPR-101\tcounted' "$SEAMS/runT" || sh_fail "tree-key: gate:review"
grep -qx $'KPR-100:tree:19-pickup-KPR-101\tcounted' "$SEAMS/runT" || sh_fail "tree-key: pickup"
[[ "$err" != *"not countable"* ]] || sh_fail "tree key met the lane classifier: $err"
# A budget override, same path.
for i in 0 1; do ttrig runO "$(ans_seam "${ANSWERS[$i]}")" dispatchable 3; [[ "$(kv decision)" == continue ]] || sh_fail "tree-override below ($i): $out"; done
ttrig runO "$(ans_seam "${ANSWERS[2]}")" dispatchable 3
[[ "$(kv seams)/$(kv decision)/$(kv seam-budget)" == 3/refresh-park/3 ]] || sh_fail "tree-override at the budget: $out"

# A repeated key adds nothing; each call is a fresh process over the same
# durable state, so the count survives a restart; a new run starts empty.
ttrig runR 13/sync/KPR-100; [[ "$(kv seams)" == 1 ]] || sh_fail "tree-repeat first: $out"
ttrig runR 13/sync/KPR-100; [[ "$rc" -eq 0 && "$(kv seams)" == 1 ]] || sh_fail "tree-repeat counts once: $out"
[[ "$(grep -c . "$SEAMS/runR")" == 1 ]] || sh_fail "tree-repeat: a second line"
ttrig runR 16/sync/KPR-100; [[ "$(kv seams)" == 2 ]] || sh_fail "tree-distinct row: $out"
ttrig runR2 13/sync/KPR-100; [[ "$(kv seams)" == 1 ]] || sh_fail "tree-new-run starts empty: $out"
# Tree and lane completions share the run's budget.
run bash "$SUCC" trigger --context unavailable --context-park 400000 --run runR --seam KPR-2:testing --active-lanes 1 --work dispatchable
[[ "$rc" -eq 0 && "$(kv seams)" == 3 ]] || sh_fail "tree-and-lane share a count: $out"

# Malformed input exits 2, writes nothing, and prunes nothing.
init; mkdir -p "$SEAMS"; printf 'KPR-3:testing\tcounted\n' >"$SEAMS/runOld"; touch -t 202001010000 "$SEAMS/runOld"
tt_bad() {  # label, then trigger arguments
  local label="$1"; shift
  run bash "$SUCC" trigger --context unavailable --active-lanes 0 "$@"
  [[ "$rc" -eq 2 && "$out" != *decision=* && ! -e "$SEAMS/runB" && -e "$SEAMS/runOld" && "$(ls "$SEAMS")" == runOld ]] \
    || sh_fail "tree-refusal ($label): rc=$rc $out $err"
}
for bad in 7/-/KPR-5 7/pair/- -/pair/KPR-5 0/pair/KPR-5 x/pair/KPR-5 1234/pair/KPR-5 7/pair 7/pair/KPR-5/x 7//KPR-5 \
           7/Pair/KPR-5 7/gate:/KPR-5 7/other:thing/KPR-5 7/pair-/KPR-5 7/pair/kpr 7/pair/KPR-5x '7/pair/KPR-5 ' ''; do
  tt_bad "input <$bad>" --epic KPR-100 --run runB --tree-seam "$bad" --work dispatchable
done
tt_bad "no --epic" --run runB --tree-seam 7/pair/KPR-5 --work dispatchable
tt_bad "no --run" --epic KPR-100 --tree-seam 7/pair/KPR-5 --work dispatchable
tt_bad "an epic outside the key's shape" --epic bad.id --run runB --tree-seam 7/pair/KPR-5 --work dispatchable
tt_bad "with --seam" --epic KPR-100 --run runB --tree-seam 7/pair/KPR-5 --seam KPR-2:testing --work dispatchable
tt_bad "with --seams" --epic KPR-100 --run runB --tree-seam 7/pair/KPR-5 --seams 3 --work dispatchable
tt_bad "with an empty --seams" --epic KPR-100 --run runB --tree-seam 7/pair/KPR-5 --seams '' --work dispatchable
tt_bad "with --context-park" --epic KPR-100 --context-park 400000 --run runB --tree-seam 7/pair/KPR-5 --work dispatchable
tt_bad "bad work" --epic KPR-100 --run runB --tree-seam 7/pair/KPR-5 --work bogus
tt_bad "bad budget" --epic KPR-100 --run runB --tree-seam 7/pair/KPR-5 --work dispatchable --seam-budget 0

# Row 27's work=-: the tree form records and decides as dispatchable; every
# other form still refuses it, writing nothing.
init
ttrig runW 6/merge/KPR-101 - ; [[ "$rc" -eq 0 && "$(kv seams)" == 1 && "$(kv decision)" == continue ]] || sh_fail "tree work=-: rc=$rc $out $err"
ttrig runW 7/pair/KPR-102 - 2; [[ "$(kv seams)/$(kv decision)" == 2/refresh-park ]] || sh_fail "tree work=- decides as dispatchable: $out"
run bash "$SUCC" trigger --context 1 --context-park 400000 --seams 0 --active-lanes 0 --work -
[[ "$rc" -eq 2 && "$out" != *decision=* ]] || sh_fail "numeric form admitted work=-: rc=$rc $out"
run bash "$SUCC" trigger --context 1 --context-park 400000 --run runW2 --seam KPR-2:testing --active-lanes 0 --work -
[[ "$rc" -eq 2 && ! -e "$SEAMS/runW2" ]] || sh_fail "lane form admitted work=-: rc=$rc"

# Ordinary park wins with no dispatchable work, the seam still recorded.
init
ttrig runP 13/sync/KPR-100 none 1; [[ "$(kv decision)/$(kv reason)/$(kv seams)" == park/-/1 ]] || sh_fail "tree-park none: $out"
ttrig runP 16/sync/KPR-100 pending-human 1; [[ "$(kv decision)/$(kv seams)" == park/2 ]] || sh_fail "tree-park pending-human: $out"
ttrig runP 14/attempt/KPR-101 capacity-only 1; [[ "$(kv decision)/$(kv label)/$(kv seams)" == park/pending-capacity/3 ]] || sh_fail "tree-park capacity-only: $out"

# Corrupt or unwritable state fails closed: no decision, the record untouched.
init; mkdir -p "$SEAMS"
tt_corrupt() {  # label content(printf format)
  # shellcheck disable=SC2059
  printf "$2" >"$SEAMS/runC"
  local before; before="$(od -c "$SEAMS/runC")"
  ttrig runC 7/pair/KPR-5
  [[ "$rc" -eq 2 && "$out" != *decision=* && "$(od -c "$SEAMS/runC")" == "$before" ]] || sh_fail "tree-corrupt ($1): rc=$rc $out"
  rm -f "$SEAMS/runC"
}
tt_corrupt "garbage" 'garbage\n'
tt_corrupt "partial" 'KPR-100:tree:13-sync-KPR-100\tcounted'
tt_corrupt "a not-counted tree key" 'KPR-100:tree:13-sync-KPR-100\tnot-counted\n'
tt_corrupt "a tree key outside the grammar" 'KPR-100:tree:sync\tcounted\n'
# The stored key holds to --tree-seam's own grammar: what the trigger refuses, the reader fails closed on.
tt_corrupt "a four-digit row" 'KPR-100:tree:1234-pair-KPR-101\tcounted\n'
tt_corrupt "row zero" 'KPR-100:tree:0-pair-KPR-101\tcounted\n'
tt_corrupt "a trailing-hyphen step" 'KPR-100:tree:4-pair--KPR-101\tcounted\n'
tt_corrupt "a doubled hyphen inside a step" 'KPR-100:tree:4-apply--coherence-KPR-101\tcounted\n'
tt_corrupt "an uppercase step" 'KPR-100:tree:4-Pair-KPR-101\tcounted\n'
tt_corrupt "a gate step left unrewritten" 'KPR-100:tree:4-gate:review-KPR-101\tcounted\n'
# The tightened grammar still reads the longest shapes the trigger writes.
printf 'KPR-100:tree:999-gate-docs-sync-KPR-101\tcounted\n' >"$SEAMS/runC"
ttrig runC 7/pair/KPR-5; [[ "$rc" -eq 0 && "$(kv seams)" == 2 ]] || sh_fail "tree-key at the grammar's edge: rc=$rc $out $err"
rm -f "$SEAMS/runC"
mkdir "$SEAMS/runD"; ttrig runD 7/pair/KPR-5; [[ "$rc" -eq 2 && "$out" != *decision=* ]] || sh_fail "tree-record-not-a-file: rc=$rc $out"; rmdir "$SEAMS/runD"
chmod 500 "$SEAMS"; ttrig runE 7/pair/KPR-5; rc_e="$rc"; out_e="$out"; chmod 700 "$SEAMS"
[[ "$rc_e" -eq 2 && "$out_e" != *decision=* && ! -e "$SEAMS/runE" ]] || sh_fail "tree-record-unwritable: rc=$rc_e $out_e"

# Lane isolation: tree names stay unknown to the lane classifier, a lane-form
# record of a tree identity leaves tree admission intact, and the tagged key
# is invalid lane input.
init
[[ "$(python3 "$SH_SHIM/lane_records.py" countable tree)" == unknown ]] || sh_fail "classifier: tree"
[[ "$(python3 "$SH_SHIM/lane_records.py" countable 13-sync-KPR-100)" == unknown ]] || sh_fail "classifier: the tree identity"
strig_lane() { run bash "$SUCC" trigger --context unavailable --context-park 400000 --run runI --seam "$1" --active-lanes 1 --work dispatchable; }
strig_lane KPR-100:13-sync-KPR-100
[[ "$rc" -eq 0 && "$(kv seams)" == 0 && "$err" == *"not countable (unknown)"* ]] || sh_fail "lane-form tree identity: rc=$rc $out $err"
grep -qx $'KPR-100:13-sync-KPR-100\tnot-counted' "$SEAMS/runI" || sh_fail "lane-form tree identity not recorded not-counted"
ttrig runI 13/sync/KPR-100
[[ "$rc" -eq 0 && "$(kv seams)" == 1 ]] || sh_fail "lane-form record poisoned tree admission: rc=$rc $out"
grep -qx $'KPR-100:tree:13-sync-KPR-100\tcounted' "$SEAMS/runI" || sh_fail "tree key not recorded beside the lane key"
before="$(cat "$SEAMS/runI")"
strig_lane KPR-100:tree:14-attempt-KPR-101
[[ "$rc" -eq 2 && "$out" != *decision=* && "$(cat "$SEAMS/runI")" == "$before" ]] || sh_fail "tagged key admitted as lane input: rc=$rc $out"

# Lane answers, byte for byte against the recorded b8b1f17c9 baseline.
replay="$SH_TMP/lane-replay.txt"
lane_baseline_replay >"$replay"
cmp "$replay" "$HERE/fixtures/successor-lane-baseline.txt" || { diff "$replay" "$HERE/fixtures/successor-lane-baseline.txt" | head -40 >&2; sh_fail "lane answers moved from b8b1f17c9"; }

echo "PASS test-successor-tree"
