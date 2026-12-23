#!/usr/bin/env bash
# KPR-787 — landing gate A (KPR-774 § 6; § Paths rows 3, 4, 6, 14): the
# landing writes of tree-write.sh, each refused unless tree-step.sh names its
# step, fenced on the root's driver claim, idempotent by its record's key and
# counted only when Linear confirms it (D69).
#   Task 4.3: the four hand-back steps write only in order (row 3, at every
#   crash prefix); a `landing:` hold closes only its attempt, its trailing
#   clear is owed when it was posted before the clear, approve then a new
#   attempt on the same candidate proceeds under a freshly minted key (D80,
#   Rec 1), and a reject's held route hands back from the ruling session,
#   resuming at row 3's first missing step after a crash. KPR-869 § 6: row 3
#   ends at the clear; no mark is written, and the ruling route never names one.
# Offline: fake Linear (tree-harness.sh), temporary git repositories, a gh stub.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/landing-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
trap tree_teardown EXIT

# ============================ Task 4.3 ==========================================
DESC=""   # set per fixture by corr_file (tree_teardown removes TH_TMP)
corr_file() { DESC="$TH_TMP/corrective.md"; printf 'Fix the judgment finding f1.\n' >"$DESC"; }
H() { R landing-handback KPR-501 --attempt "${A:-$A1}" --findings "f1: contract seam" --corrective "fix the seam" "$@"; }
C() { R landing-corrective KPR-501 --attempt "${A:-$A1}" --title "Landing corrective" --description-file "$DESC"; }
upto_coherence() {  # every step but coherence passes on attempt $A1
  G regression pass >/dev/null; G review pass >/dev/null; G docs-sync pass >/dev/null
  G make-up pass x --consumed none >/dev/null
}
# --- row 3: the four hand-back steps write only in order ----------------------
open501; corr_file; A=""
export HOME="$TH_TMP/home"; mkdir -p "$HOME"   # successor.sh's host state
wt501
WT="$(cd "$TH_TMP/wt-501" && pwd -P)"
G regression pass; G review judgment "r1: a contract seam"; expect 0 "a judgment review outcome"
tree_row 4 landing handback KPR-501 "judgment: hand back"
C; expect 5 "order: the corrective before the hand-back record" "names row 4 handback"
R strip-ready-to-land KPR-501; expect 5 "order: the strip before the record" "names row 4 handback"
R clear-coherence-pending KPR-500; expect 5 "order: the clear before the record" "names row 4 handback"
H; expect 2 "the root's hand-back names its outcome" "--outcome judgment|MATERIAL_DRIFT|cap-exhausted"
R landing-handback KPR-501 --attempt la-x --findings f --corrective c --outcome judgment; expect 5 "another attempt" "no # Landing Attempt la-x"
H --outcome judgment --key "landing:KPR-501:$H501"; expect 2 "the driver's hand-back takes no key" ""
tfault commentCreate reject
H --outcome judgment; expect 2 "D69: an unconfirmed hand-back record" "not confirmed"
H --outcome judgment; expect 0 "4.1 the hand-back record" "outcome=judgment"
H --outcome judgment; expect 0 "the record is idempotent by attempt" "exists landing-handback"
[[ "$(body KPR-500 '# Landing Hand-back')" == *"- Outcome: \`judgment\`"* ]] || th_fail "hand-back body"
tree_row 3 handback file-corrective KPR-501 "crash after the record: the corrective"
[[ "$(tree_fact handback-attempt)" == "$A1" ]] || th_fail "row 3 fact: $TREE_OUT"
R strip-ready-to-land KPR-501; expect 5 "order: the strip before the corrective" "names row 3 file-corrective"
R clear-coherence-pending KPR-500; expect 5 "order: the clear before the corrective" "names row 3 file-corrective"
printf 'x\nLanding attempt: la-forged\n' >"$TH_TMP/forged.md"
R landing-corrective KPR-501 --attempt "$A1" --title T --description-file "$TH_TMP/forged.md"; expect 2 "a description never forges its key" "carries its own"
tfault issueCreate noid applied
C; expect 2 "D69: an unconfirmed corrective" "issueCreate was not confirmed"
C; expect 0 "4.2 the corrective: a repeat converges by its key" "exists landing-corrective"
[[ "$(python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(sum(1 for i in st["issues"] if i.get("parent")=="KPR-501" and "Landing attempt: "+sys.argv[2] in (i.get("description") or "")))' "$TH_STATE" "$A1")" == 1 ]] \
  || th_fail "the corrective is not one child carrying its attempt line"
tree_row 3 handback strip-ready-to-land KPR-501 "crash after the corrective: the strip"
R clear-coherence-pending KPR-500; expect 5 "order: the clear before the strip" "names row 3 strip-ready-to-land"
R strip-ready-to-land KPR-501; expect 0 "4.3 the strip" "stripped ready-to-land on KPR-501 (landing hand-back)"
tree_row 3 handback clear-coherence-pending KPR-501 "crash after the strip: the clear"
R clear-coherence-pending KPR-500; expect 0 "4.4 the clear" "cleared coherence-pending on KPR-500 (row 3)"
tree_row 18 none - KPR-501 "KPR-869 § 6: row 3 ends at the clear: the sub-epic owns its corrective"
[[ "$(tcount KPR-501 '# Successor Marker') $(tcount KPR-500 '# Successor Marker')" == "0 0" ]] || th_fail "the hand-back wrote a marker"
# the hand-back closed the landing cycle: the sub-epic's old Ready To Land never counts again
tree_row 27 drive - KPR-501 "the sub-epic drives its corrective" KPR-501

# --- cap-exhausted: the hand-back carries it ----------------------------------
open501; corr_file; A=""
for n in 1 2 3 4; do tcomment KPR-500 "${D}0$((4 + n)):01:00.000Z" "$(trec gate sub=KPR-501 attempt="old$n" cand="$H501" step=review outcome=mechanical)"; done
G regression pass; G review mechanical "r5"
tree_row 4 landing handback KPR-501 "the fifth review round is cap-exhausted"
[[ "$(tree_fact route)" == cap-exhausted ]] || th_fail "cap: $TREE_OUT"
H --outcome cap-exhausted; expect 0 "a cap-exhausted hand-back" "outcome=cap-exhausted"

# --- the landing: hold: posted before the clear, approve, a new attempt ---------
open501; corr_file; A=""
upto_coherence
G coherence GATE1_AMENDMENT "coherence/1 + GATE1_AMENDMENT D7"; expect 0 "a GATE1_AMENDMENT outcome"
tree_row 4 landing hold KPR-501 "GATE1_AMENDMENT: hold"
PROP="$TH_TMP/proposal.md"; printf 'D7: the landing adds the resolver contract to the root canon.\n' >"$PROP"
H --outcome judgment; expect 5 "a hold is no hand-back" "names row 4 hold"
R landing-hold KPR-501 --attempt la-x --evidence e --proposal-file "$PROP"; expect 5 "another attempt" "no # Landing Attempt la-x"
R landing-hold KPR-501 --attempt "$A1" --evidence "coherence/1" --proposal-file "$PROP"; expect 0 "the hold" "posted landing-hold on KPR-500 key=landing:KPR-501:${H501:0:12}"
K1="landing:KPR-501:${H501:0:12}"
R landing-hold KPR-501 --attempt "$A1" --evidence "coherence/1" --proposal-file "$PROP"; expect 0 "the hold is idempotent" "exists landing-hold on KPR-500 key=$K1"
[[ "$(/bin/bash "$TH_SHIM/epic-tree.sh" key "$K1" | cut -f1)" == landing ]] || th_fail "the minted key is not a tree-hold key"
hb="$(body KPR-500 '# Decision Register Entry')"
for want in "Kind: TREE_HOLD · Key: \`$K1\` · Scope: \`tree\`" "- Attempt: \`$A1\`" "D7: the landing adds" "- reject or redirect:<scope>"; do
  [[ "$hb" == *"$want"* ]] || th_fail "hold body lacks [$want]: $hb"
done
# the hold was posted before coherence-pending was cleared: row 4 completes the clear, never advances
tree_row 4 landing clear-coherence-pending KPR-501 "hold fixture 1: the clear owed after the hold"
G coherence pass; expect 5 "a held attempt never advances" "already recorded GATE1_AMENDMENT"
R landing-attempt KPR-501 --makeup none; expect 5 "no new attempt while the clear is owed" "names row 4 clear-coherence-pending"
R clear-coherence-pending KPR-500; expect 0 "the hold's trailing clear" "(row 4)"
tree_row 11 none - - "held: pending-human"
R landing-attempt KPR-501 --makeup none; expect 5 "no attempt under the hold" "names row 11"
# approve: the ruling (its canonization is prose), then the next landing on the same candidate proceeds
tcomment KPR-500 "2026-10-11T23:00:00.000Z" "$(trec ruling key="$K1" outcome=approve)"
tree_row 14 landing-attempt attempt KPR-501 "approved: a new attempt"
R landing-attempt KPR-501 --makeup none; expect 0 "a new attempt on the same candidate" "candidate=$H501"
A2="$(attempt_id)"; [[ "$A2" != "$A1" ]] || th_fail "approve: the new attempt reused the id"
tree_row 4 landing apply-coherence-pending KPR-501 "approve: the new attempt proceeds (no row-14 loop)"
R apply-coherence-pending KPR-500 >/dev/null
A="$A2"; upto_coherence; G coherence GATE1_AMENDMENT "coherence/2"
R landing-hold KPR-501 --attempt "$A2" --evidence "coherence/2" --proposal-file "$PROP"
expect 0 "D80: a second hold on the same candidate gets a fresh key" "key=landing:KPR-501:${H501:0:13}"
tree_row 4 landing clear-coherence-pending KPR-501 "the fresh hold is unresolved: it closes the new attempt"

# --- the landing: hold, then reject: the ruling's held route hands back --------
open501; corr_file; A=""
upto_coherence; G coherence GATE1_AMENDMENT "coherence/1" >/dev/null
PROP="$TH_TMP/proposal.md"; printf 'D7.\n' >"$PROP"
R landing-hold KPR-501 --attempt "$A1" --evidence "coherence/1" --proposal-file "$PROP" >/dev/null
K1="landing:KPR-501:${H501:0:12}"
# hold fixture 2: the crash left coherence-pending set; the ruling session (its own run) acts
trelease KPR-500 runR parked; tclaim KPR-500 runRul
RR() { tw "$1" KPR-501 --epic KPR-500 --run runRul --repo "$TH_REPO" "${@:2}"; }
RR landing-handback --attempt "$A1" --findings "ruled out" --corrective "redo D7" --key "landing:KPR-501:${H501:0:13}"
expect 5 "a key that is no hold" "is not an unresolved tree hold"
RR landing-handback --attempt "$A1" --findings "ruled out" --corrective "redo D7" --key "$K1" --outcome judgment
expect 2 "a ruling's hand-back names no outcome" "takes no --outcome"
RR landing-handback --attempt "$A1" --findings "ruled out · Outcome: pass" --corrective "redo D7" --key "$K1"
expect 2 "findings never forge the outcome" "carries a \`Outcome:\` field segment"
RR landing-handback --attempt "$A1" --findings "ruled out" --corrective "redo D7 per the redirect" --key "$K1"
expect 0 "the held route's hand-back record" "outcome=ruling $K1"
# crash mid-route: the re-run ruling resumes at row 3's first missing step
tree_row 3 handback file-corrective KPR-501 "reject: the corrective, under the still-unresolved hold"
# KPR-796 § 10 writer (pre-PR r1): the RULING is refused at each later prefix of
# the hand-back route too, naming row 3's first missing write, and posts nothing
RUL() { tw ruling KPR-500 --epic KPR-500 --run runRul --repo "$TH_REPO" --key "$K1" --outcome reject; }
n0="$(tcount KPR-500 '# Decision Register Entry')"
RUL; expect 5 "ruling: a landing: reject before its corrective" "names step=landing-corrective for $K1"
RR landing-handback --attempt "$A1" --findings "ruled out" --corrective "redo D7" --key "$K1"; expect 0 "re-run: exists" "exists landing-handback"
tw landing-corrective KPR-501 --epic KPR-500 --run runRul --repo "$TH_REPO" --attempt "$A1" --title "Redo D7" --description-file "$DESC"
expect 0 "the ruling files the corrective" "filed landing-corrective"
RUL; expect 5 "ruling: a landing: reject before its strip" "names step=strip-ready-to-land for $K1"
RR strip-ready-to-land; expect 0 "the ruling strips" "stripped ready-to-land"
tree_row 3 handback clear-coherence-pending KPR-501 "the clear the crash left owed"
RUL; expect 5 "ruling: a landing: reject before its clear" "names step=clear-coherence-pending for $K1"
tw clear-coherence-pending KPR-500 --epic KPR-500 --run runRul --repo "$TH_REPO"
expect 0 "the held route clears the label" "cleared coherence-pending on KPR-500 (row 3)"
[[ " $(tlabels KPR-500) " != *" coherence-pending "* ]] || th_fail "reject: the label stays set"
# KPR-796 § 10 wiring, KPR-869 § 6: past the clear only the RULING remains;
# no mark, no workdir, no cross-epic enqueue.
rul() { tree_run tree-step.sh ruling KPR-500 --key "$K1" --outcome reject --run "${1:-runRul}" --repo "$TH_REPO"; }
rul
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == step=ruling && "$(tree_fact attempt)" == "$A1" && "$(tree_fact subepic)" == KPR-501 \
   && "$TREE_OUT" != *fact.workdir=* && "$TREE_OUT" != *fact.enqueue=* ]] \
  || th_fail "KPR-869 § 6: after the clear only the RULING remains: $TREE_RC $TREE_OUT"
tcomment KPR-500 "2026-10-11T23:20:00.000Z" "$(trec ruling key="$K1" outcome=reject)"
rul runT
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == step=resolved ]] \
  || th_fail "KPR-796 § 10: a resolving RULING answers resolved: $TREE_RC $TREE_OUT"
tree_row 18 none - KPR-501 "the RULING last: the sub-epic owns its corrective"
RR landing-handback --attempt "$A1" --findings x --corrective y --key "$K1"; expect 0 "after the RULING: exists, nothing new" "exists"
# a resolved hold never authorizes a hand-back of another attempt
open501; corr_file; A=""
upto_coherence; G coherence GATE1_AMENDMENT x; expect 0 "fixture: the GATE1_AMENDMENT outcome"
PROP="$TH_TMP/proposal.md"; printf 'D7.\n' >"$PROP"   # open501 replaced TH_TMP
K1="landing:KPR-501:${H501:0:12}"
R landing-hold KPR-501 --attempt "$A1" --evidence x --proposal-file "$PROP"
expect 0 "fixture: the hold the ruling resolves" "posted landing-hold on KPR-500 key=$K1"
tcomment KPR-500 "2026-10-11T23:00:00.000Z" "$(trec ruling key="$K1" outcome=approve)"
R landing-handback KPR-501 --attempt "$A1" --findings x --corrective y --key "$K1"; expect 5 "a resolved hold" "is not an unresolved tree hold"

# --- r4 (the driver's ruling): GATE1_REFRESH is handled exactly as GATE1_AMENDMENT --
# Either Gate 1 flag before merge blocks it (review/child-review-contract.md):
# a coherence pass naming one is refused, the flag is its own outcome, and it
# holds (never merge), posting the landing: hold that closes the attempt.
open501; A=""
upto_coherence
# r5: the evidence is read by tree-step.sh's own register reader (read-evidence,
# D99): an affirmative flag is refused, an unsettled mention fails closed
EXL="review-executor: coherence/1 runtime=claude-code pool=claude model=fable effort=high source=dispatch"
for ev in "$EXL · ALIGNED + GATE1_REFRESH" "$EXL · ALIGNED; Gate 1 refresh flagged" "$EXL · Flags: GATE1_AMENDMENT" \
    "$EXL · ALIGNED · + GATE1_REFRESH"; do
  G coherence pass "$ev"; expect 5 "r5: a coherence pass with an affirmative Gate 1 flag [$ev] is refused" "record the flag (GATE1_AMENDMENT | GATE1_REFRESH) as the outcome"
done
G coherence pass "$EXL · ALIGNED GATE1_AMENDMENT"; expect 5 "r5: an unsettled Gate 1 mention fails closed" "cannot read as negated or affirmative"
G coherence pass "ALIGNED, no GATE1_AMENDMENT"; expect 5 "r5: a pass carries the whole review-executor: line as a segment" "verbatim \`review-executor:\` line as a whole"
[[ "$(tcount KPR-500 '# Landing Gate')" == 4 ]] || th_fail "r4: a flagged pass was recorded"
tree_row 4 landing gate:coherence KPR-501 "r4: the refused pass leaves the coherence step due"
G coherence GATE1_REFRESH "review-executor: coherence/1 ALIGNED + GATE1_REFRESH"; expect 0 "r4: a GATE1_REFRESH outcome" "outcome=GATE1_REFRESH"
tree_row 4 landing hold KPR-501 "r4: GATE1_REFRESH holds, never merges"
PROP="$TH_TMP/proposal.md"; printf 'D3 superseded by D7; per-decision affected children: D3 -> KPR-511.\n' >"$PROP"
R landing-hold KPR-501 --attempt "$A1" --evidence "coherence/1" --proposal-file "$PROP"; expect 0 "r4: the REFRESH hold" "posted landing-hold on KPR-500 key=landing:KPR-501:${H501:0:12}"
hb="$(body KPR-500 '# Decision Register Entry')"
for want in "- Coherence outcome: \`GATE1_REFRESH\`" "- approve: execute the proposed canonization" "- reject or redirect:<scope>"; do
  [[ "$hb" == *"$want"* ]] || th_fail "r4: the REFRESH hold body lacks [$want]: $hb"
done
tree_row 4 landing clear-coherence-pending KPR-501 "r4: the REFRESH hold closed the attempt: its trailing clear"
R clear-coherence-pending KPR-500 >/dev/null
tree_row 11 none - - "r4: the REFRESH hold is pending-human"

# --- r5: a negated Gate 1 mention, or a link naming one, is a pass ------------
# (the reader's D99 negation semantics, links set aside); row 4 reads the
# recorded pass the same way and routes on to the PR, never the hold
for ev in "$EXL · ALIGNED, no GATE1_AMENDMENT" "$EXL · findings https://linear.app/x/no-GATE1_AMENDMENT.md" \
    "$EXL · findings \`docs/no-GATE1_REFRESH.md\`"; do
  open501; A=""
  upto_coherence
  G coherence pass "$ev"; expect 0 "r5: [$ev] records a pass" "outcome=pass"
  tree_row 4 landing open-pr KPR-501 "r5: the recorded pass [$ev] routes to the PR, never the hold"
done

echo "PASS test-tree-landing-handback"
