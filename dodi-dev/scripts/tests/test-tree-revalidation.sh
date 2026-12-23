#!/usr/bin/env bash
# KPR-788 — revalidation and cancellation events (KPR-774 § 7; § Paths rows 7
# and 19): the revalidation writes of tree-write.sh, each refused unless
# tree-step.sh names row 7 for exactly its pair, fenced on the root's driver
# claim, idempotent by its key and counted only when Linear confirms it (D69).
#   Task 5.1: HOLDS writes only the record; STALE strips the readiness labels
#   of the children it names, or records notes alone; the record is refused
#   before its effects, which are idempotent; a crash at every prefix of the
#   pair (row 7), the strip's every removal included, reruns it with no
#   duplicate effect or record; the fan-out waits for row 6; a sub-epic
#   start refuses while its own pair is open.
#   Task 5.2: OUTSIDE_OUTLINE posts its `dependent:` hold before the record,
#   idempotent by key; the root continues and only that start waits; the
#   ruling phase carries the reval: held route.
#   Task 5.3: a reject cancels the dependent in § 7's order (the cancelled
#   state, `# Sub-Epic Cancelled`, the RULING last), each write idempotent;
#   the event's dependents are revalidated before any start (rows 7/19); a
#   cancelled blocker satisfies a dependent only after HOLDS or STALE, or an
#   approve/redirect:<scope> RULING on its cancellation hold (KPR-788
#   reading (l) (KPR-772 e13accf8, 2026-10-15); the outcome spelled exactly,
#   the scope non-blank), and a rejection there publishes that dependent's own
#   cancellation.
# Offline: fake Linear (tree-harness.sh), temporary git repositories.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z; commits are dated 2026-10-05
D="2026-10-11T"                    # comments a test adds: before the writes' clock
SK="$TH_SRC/../skills"

tw() { tree_run tree-write.sh "$@"; }
expect() {  # <rc> <label> [output substring]
  [[ "$TREE_RC" == "$1" ]] || th_fail "$2: exit $TREE_RC, want $1; output: $TREE_OUT"
  [[ -z "${3:-}" || "$TREE_OUT" == *"$3"* ]] || th_fail "$2: output lacks [$3]: $TREE_OUT"
}
R() { tw "$1" "${2:-KPR-502}" --epic KPR-500 --run runR --repo "$TH_REPO" "${@:3}"; }
body() {  # <issue> <header> : the newest such comment's body
  python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
cs=[c for i in st["issues"] if i["identifier"]==sys.argv[2] for c in i.get("comments",[]) if c["body"].startswith(sys.argv[3])]
print(sorted(cs, key=lambda c: (c["createdAt"], c["id"]))[-1]["body"] if cs else "")' "$TH_STATE" "$1" "$2"
}
TAB="$(printf '\t')"
LM=9999999aaaa   # the landing merge SHA of 501
EV="landed:$LM"
# landed501: root KPR-500 (its driver claim, run runR); 501 landed (its event
# lists KPR-502), every follow-on done, the root clear; 502's children KPR-521
# and KPR-522 matured (spec-ready, ready-to-implement), KPR-523 not.
landed501() {
  tree_teardown; tree_setup program; tree_git
  tedit "st['clock'] = 1791720000
iss['KPR-521']['labels'] = ['spec-ready', 'ready-to-implement']
for n in ('KPR-522', 'KPR-523'):
    st['issues'].append({'identifier': n, 'parent': 'KPR-502', 'labels': ['spec-ready', 'ready-to-implement'] if n == 'KPR-522' else []})"
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tclaim KPR-500 runR
  tlabel KPR-501 epic-signed-off landed-in-parent; tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent
  tcomment KPR-500 "${D}06:01:00.000Z" "$(trec landed sub=KPR-501 sha=$LM attempt=a1 deps=KPR-502)"
  tcomment KPR-500 "${D}06:01:10.000Z" "$(trec verdict child=KPR-501 sha=$LM)"   # its D90 coherence verdict
}
STRIP=(--event "$EV" --upstream KPR-501 --children KPR-521,KPR-522)

# ============================ Task 5.1 ==========================================

# --- the fan-out waits for row 6; a start refuses while its pair is open ----------
landed501
tunlabel KPR-512 landed-in-parent
tree_row 6 landed-followons label-landed KPR-512 "a landed follow-on is owed first"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons "r"; expect 5 "row 7 waits for row 6" "names row 6 label-landed for KPR-512"
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 5 "the strip waits for row 6" "names row 6 label-landed for KPR-512"
tlabel KPR-512 landed-in-parent
tree_row 7 revalidate pair KPR-502 "row 7: the landing's dependent is unrevalidated"
[[ "$(tree_fact event)" == "$EV" && "$(tree_fact upstream)" == KPR-501 && "$(tree_fact pair)" == "$EV KPR-501 KPR-502" ]] \
  || th_fail "row 7 facts: $TREE_OUT"
printf 'package\n' >"$TH_TMP/pkg.md"
tw draft KPR-502 --epic KPR-500 --run runR --package-file "$TH_TMP/pkg.md"; expect 5 "a start refuses while its own pair is open" "open revalidation pair ($EV KPR-501)"
[[ "$(tcount KPR-502 '# Sub-Epic Gate 1 Draft')" == 0 ]] || th_fail "a refused start posted its draft"

# --- usage, the fence and the pair ---------------------------------------------
R revalidation KPR-502 --event "landed:xyz" --upstream KPR-501 --verdict HOLDS --reasons r; expect 2 "the event grammar" "--event must be"
R revalidation KPR-502 --event "cancelled:KPR-503" --upstream KPR-501 --verdict HOLDS --reasons r; expect 2 "a cancellation's upstream is its sub-epic" "--upstream must be"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict MAYBE --reasons r; expect 2 "the verdict set" "HOLDS|STALE"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons "r · Event: landed:0000000"; expect 2 "reasons never forge a field" "carries a \`Event:\` field segment"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons r --children KPR-521; expect 2 "HOLDS has no effects" "only a STALE revalidation names children"
tw revalidation KPR-502 --epic KPR-500 --run runX --repo "$TH_REPO" --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons r
expect 5 "the fence" "does not pass the fence"
R revalidation KPR-502 --event "landed:1234567" --upstream KPR-501 --verdict HOLDS --reasons r; expect 5 "another pair" "not the revalidation pair landed:1234567"
R revalidation KPR-503 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons r; expect 5 "a sub-epic the event does not list" "not the revalidation pair"
R revalidation KPR-521 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons r; expect 5 "a ticket is no dependent" "not a sub-epic"

# --- STALE: the record is refused before its effects, which are idempotent -------
M0="$(tmutations)"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
expect 5 "the record before its effects" "the STALE effects come before the record: spec-ready on KPR-521"
R revalidation-strip KPR-502 --event "$EV" --upstream KPR-501 --children KPR-511; expect 5 "only the dependent's own children" "KPR-511 is not a child of KPR-502"
R revalidation-strip KPR-502 --event "$EV" --upstream KPR-501 --children none; expect 2 "a strip names a child" "at least one child"
[[ "$(tmutations)" == "$M0" ]] || th_fail "a refused revalidation write mutated Linear"
tfault issueRemoveLabel reject
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 2 "D69: an unconfirmed strip" "issueRemoveLabel was not confirmed"
tree_row 7 revalidate pair KPR-502 "crash mid-strip: the pair reruns"
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 0 "the strip" "stripped "
[[ "$(tlabels KPR-521)" == "" && "$(tlabels KPR-522)" == "" ]] || th_fail "the strip left labels: $(tlabels KPR-521) / $(tlabels KPR-522)"
[[ "$(tlabels KPR-511)" == "landed-in-parent ready-to-implement spec-ready" && "$(tlabels KPR-523)" == "" ]] || th_fail "the strip touched another issue"
M1="$(tmutations)"
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 0 "the strip is idempotent" "exists readiness stripped on KPR-521,KPR-522"
[[ "$(tmutations)" == "$M1" ]] || th_fail "a repeated strip mutated Linear"
tree_row 7 revalidate pair KPR-502 "crash after the effects, before the record: the pair reruns"
[[ "$(tcount KPR-502 '# Revalidation')" == 0 ]] || th_fail "a record before the effects"
tfault commentCreate reject applied
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
expect 2 "D69: an unconfirmed record" "commentCreate was not confirmed"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
expect 0 "a repeat converges by its key" "exists revalidation on KPR-502 event=$EV"
[[ "$(tcount KPR-502 '# Revalidation')" == 1 ]] || th_fail "no duplicate record"
rb="$(body KPR-502 '# Revalidation')"
for want in "Dependent: \`KPR-502\` · Upstream: \`KPR-501\`" "- Event: \`$EV\`" "- Verdict: \`STALE\`" "- plan P1 cites the old seam" \
            "stripped \`spec-ready\`, \`ready-to-implement\` from \`KPR-521\`, \`KPR-522\`"; do
  [[ "$rb" == *"$want"* ]] || th_fail "record body lacks [$want]: $rb"
done
tree_run epic-tree.sh revalidation-gap KPR-500
[[ "$TREE_RC" == 0 && -z "$TREE_OUT" ]] || th_fail "the record closes the pair: $TREE_OUT"
tree_row 13 sync-main sync KPR-500 "the pair closed: row 7 is done"
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 0 "a closed pair's strip re-strips nothing" "exists"
tlabel KPR-521 spec-ready
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 5 "a closed pair never re-strips" "names row 13"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons other; expect 0 "a closed pair's record is never re-posted" "exists"
[[ "$(tcount KPR-502 '# Revalidation')" == 1 ]] || th_fail "a second record"

# --- a true partial strip: the first removal applied, then the crash ------------
# KPR-521's spec-ready is gone, its ready-to-implement and both of KPR-522's
# remain, no record: the record stays refused, the rerun finishes the strip
# without re-removing a label, and exactly one record results.
landed501
tfault issueRemoveLabel reject applied
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 2 "D69: the first removal applied, unconfirmed" "issueRemoveLabel was not confirmed"
[[ "$(tlabels KPR-521)" == "ready-to-implement" && "$(tlabels KPR-522)" == "ready-to-implement spec-ready" ]] \
  || th_fail "partial-strip prefix: $(tlabels KPR-521) / $(tlabels KPR-522)"
[[ "$(tcount KPR-502 '# Revalidation')" == 0 ]] || th_fail "a record in the partial-strip prefix"
tree_row 7 revalidate pair KPR-502 "crash mid-strip after one removal: the pair reruns"
M0="$(tmutations)"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
expect 5 "the record waits for the remaining effects" "ready-to-implement on KPR-521, spec-ready on KPR-522, ready-to-implement on KPR-522 still carried"
[[ "$(tmutations)" == "$M0" ]] || th_fail "a refused record mutated Linear"
R revalidation-strip KPR-502 "${STRIP[@]}"; expect 0 "the rerun finishes the strip" "stripped ready-to-implement from KPR-521, spec-ready from KPR-522, ready-to-implement from KPR-522 for"
[[ "$TREE_OUT" != *"spec-ready from KPR-521"* ]] || th_fail "the rerun re-removed an already-removed label: $TREE_OUT"
[[ "$(( $(tmutations) - M0 ))" == 3 ]] || th_fail "the rerun made $(( $(tmutations) - M0 )) mutations, want the 3 remaining removals"
[[ "$(tlabels KPR-521)" == "" && "$(tlabels KPR-522)" == "" ]] || th_fail "the rerun left labels: $(tlabels KPR-521) / $(tlabels KPR-522)"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
expect 0 "the record after the completed strip" "verdict=STALE"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
expect 0 "the record converges by its key" "exists revalidation on KPR-502 event=$EV"
[[ "$(tcount KPR-502 '# Revalidation')" == 1 ]] || th_fail "the partial-strip recovery left $(tcount KPR-502 '# Revalidation') records, want 1"
tree_row 13 sync-main sync KPR-500 "the recovered pair closed"

# --- the longer strip crash prefixes ----------------------------------------------
# strip_prefix <skip> <want 521> <want 522> <remaining, as the refusal lists it>
#   <rerun's stripped list> <rerun mutations>: the <skip>+1-th removal applied,
#   unconfirmed. (i) skip 1: both of KPR-521's labels gone, KPR-522 untouched;
#   (ii) skip 2: KPR-522's spec-ready gone too.
strip_prefix() {
  landed501
  tfault issueRemoveLabel reject applied "$1"
  R revalidation-strip KPR-502 "${STRIP[@]}"; expect 2 "D69: removal $(( $1 + 1 )) applied, unconfirmed" "issueRemoveLabel was not confirmed"
  [[ "$(tlabels KPR-521)" == "$2" && "$(tlabels KPR-522)" == "$3" ]] \
    || th_fail "strip prefix $1: $(tlabels KPR-521) / $(tlabels KPR-522)"
  [[ "$(tcount KPR-502 '# Revalidation')" == 0 ]] || th_fail "strip prefix $1: a record"
  tree_row 7 revalidate pair KPR-502 "strip prefix $1: the pair reruns"
  M0="$(tmutations)"
  R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
  expect 5 "strip prefix $1: the record waits" "come before the record: $4 still carried"
  [[ "$(tmutations)" == "$M0" ]] || th_fail "strip prefix $1: a refused record mutated Linear"
  R revalidation-strip KPR-502 "${STRIP[@]}"; expect 0 "strip prefix $1: the rerun finishes the strip" "stripped $5 for"
  [[ "$TREE_OUT" != *"from KPR-521"* ]] || th_fail "strip prefix $1: the rerun re-removed a KPR-521 label: $TREE_OUT"
  [[ "$(( $(tmutations) - M0 ))" == "$6" ]] || th_fail "strip prefix $1: the rerun made $(( $(tmutations) - M0 )) mutations, want $6"
  [[ "$(tlabels KPR-521)" == "" && "$(tlabels KPR-522)" == "" ]] || th_fail "strip prefix $1: labels left: $(tlabels KPR-521) / $(tlabels KPR-522)"
  R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
  expect 0 "strip prefix $1: the record" "verdict=STALE"
  R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "plan P1 cites the old seam" --children KPR-521,KPR-522
  expect 0 "strip prefix $1: the record converges" "exists revalidation on KPR-502 event=$EV"
  [[ "$(tcount KPR-502 '# Revalidation')" == 1 ]] || th_fail "strip prefix $1: $(tcount KPR-502 '# Revalidation') records, want 1"
  tree_row 13 sync-main sync KPR-500 "strip prefix $1: the recovered pair closed"
}
strip_prefix 1 "" "ready-to-implement spec-ready" "spec-ready on KPR-522, ready-to-implement on KPR-522" \
  "spec-ready from KPR-522, ready-to-implement from KPR-522" 2
strip_prefix 2 "" "ready-to-implement" "ready-to-implement on KPR-522" "ready-to-implement from KPR-522" 1

# --- HOLDS writes only the record ------------------------------------------------
landed501
M0="$(tmutations)"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict HOLDS --reasons "every plan stands" --children none
expect 0 "HOLDS" "verdict=HOLDS"
[[ "$(( $(tmutations) - M0 ))" == 1 ]] || th_fail "HOLDS made more than its record: $(( $(tmutations) - M0 )) mutations"
[[ "$(tlabels KPR-521)" == "ready-to-implement spec-ready" && "$(tlabels KPR-522)" == "ready-to-implement spec-ready" ]] \
  || th_fail "HOLDS touched a label"
[[ "$(body KPR-502 '# Revalidation')" == *"## Effects Applied"$'\n\n'"- none"* ]] || th_fail "HOLDS effects: $(body KPR-502 '# Revalidation')"
tree_row 13 sync-main sync KPR-500 "HOLDS closes the pair"

# --- STALE with no matured children records notes alone ---------------------------
landed501
M0="$(tmutations)"
R revalidation KPR-502 --event "$EV" --upstream KPR-501 --verdict STALE --reasons "the outline's premise moved: D7" --children none
expect 0 "STALE, notes alone" "verdict=STALE"
[[ "$(( $(tmutations) - M0 ))" == 1 && "$(tlabels KPR-521)" == "ready-to-implement spec-ready" ]] || th_fail "notes alone stripped a label"
[[ "$(body KPR-502 '# Revalidation')" == *"notes for the sub-epic Gate 1 drafter"* ]] || th_fail "STALE notes body"

# ============================ Task 5.2 ==========================================
# OUTSIDE_OUTLINE: its effect is a `dependent:` hold keyed by the pair, posted
# before the record; it holds only that start, and the root continues.
landed501
K="reval:$LM:KPR-502"
OO=(--event "$EV" --upstream KPR-501 --reasons "edge E2 no longer holds: 501 dropped the seam")
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 5 "the record before its hold" "no tree hold $K (revalidation-hold)"
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE --children KPR-521; expect 2 "OUTSIDE_OUTLINE names no children" "only a STALE"
R revalidation-hold KPR-502 --event "landed:1234567" --upstream KPR-501 --reasons r; expect 5 "a hold for another pair" "not the revalidation pair"
R revalidation-hold KPR-502 --event "$EV" --upstream KPR-501 --reasons "r · Scope: tree"; expect 2 "reasons never forge the scope" "carries a \`Scope:\` field segment"
tfault commentCreate reject
R revalidation-hold KPR-502 "${OO[@]}"; expect 2 "D69: an unconfirmed hold" "commentCreate was not confirmed"
R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "the hold" "posted revalidation-hold on KPR-500 key=$K"
R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "the hold is idempotent by its key" "exists revalidation-hold on KPR-500 key=$K"
tree_run epic-tree.sh holds KPR-500 --all   # the hold, never landed501's coherence verdict
[[ "$TREE_RC" == 0 && "$(grep -c "^$K$TAB" <<<"$TREE_OUT")" == 1 ]] || th_fail "a duplicate hold: $TREE_OUT"
[[ "$(/bin/bash "$TH_SHIM/epic-tree.sh" key "$K")" == "reval${TAB}$LM${TAB}KPR-502" ]] || th_fail "the hold's key is no reval: key"
hb="$(body KPR-500 '# Decision Register Entry')"
for want in "Kind: TREE_HOLD · Key: \`$K\` · Scope: \`dependent:KPR-502\`" "- Event: \`$EV\`" "- approve: no writes before the RULING" \
            "- reject: the dependent is cancelled before the RULING: \`tree-write.sh cancel-subepic KPR-502 --key $K\`"; do
  [[ "$hb" == *"$want"* ]] || th_fail "hold body lacks [$want]: $hb"
done
tree_run epic-tree.sh holds KPR-500
[[ "$TREE_OUT" == "$K${TAB}dependent:KPR-502" ]] || th_fail "holds: $TREE_OUT"
tree_row 7 revalidate pair KPR-502 "crash after the hold, before the record: the pair reruns"
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 0 "the record after its hold" "verdict=OUTSIDE_OUTLINE"
[[ "$(body KPR-502 '# Revalidation')" == *"- posted tree hold \`$K\` (scope \`dependent:KPR-502\`)"* ]] || th_fail "OUTSIDE_OUTLINE effects: $(body KPR-502 '# Revalidation')"
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 0 "the record is idempotent" "exists revalidation"
tree_row 13 sync-main sync KPR-500 "a dependent: hold holds no root action: the root continues"
printf 'package\n' >"$TH_TMP/pkg.md"
tw draft KPR-502 --epic KPR-500 --run runR --package-file "$TH_TMP/pkg.md"; expect 5 "the held dependent's start refuses" "the unresolved tree hold $K names KPR-502"
tree_run epic-tree.sh route "$K"
[[ "$TREE_RC" == 0 && "$TREE_OUT" == reval ]] || th_fail "the reval: held route has landed: $TREE_OUT"
# ruled (approve): the hold lifts; a rerun of the pair never re-holds it
tcomment KPR-500 "${D}23:00:00.000Z" "$(trec ruling key="$K" outcome=approve)"
tree_run epic-tree.sh holds KPR-500
[[ -z "$TREE_OUT" ]] || th_fail "the ruling lifts the hold: $TREE_OUT"
landed501
tcomment KPR-500 "${D}07:00:00.000Z" "$(trec hold key="$K" scope=dependent:KPR-502)"
tcomment KPR-500 "${D}07:01:00.000Z" "$(trec ruling key="$K" outcome=approve)"
R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "a ruled hold is never re-posted" "exists revalidation-hold on KPR-500 key=$K (resolved)"

# ============================ Task 5.3 ==========================================
# Cancellation events (rows 7 and 19): a reval: hold's reject cancels the
# dependent — its cancelled state, then `# Sub-Epic Cancelled`, then the RULING
# last — and the event fans out like a landing; a cancelled blocker satisfies
# a dependent only after its HOLDS or STALE revalidation or an approve/redirect
# RULING on its cancellation hold (KPR-788 reading (l) (KPR-772 e13accf8,
# 2026-10-15)), and a rejection there publishes that dependent's own
# cancellation.
X() { tw "$1" "$2" --epic KPR-500 --run runR --key "$3"; }
state() { python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(next(i.get("state","started") for i in st["issues"] if i["identifier"]==sys.argv[2]))' "$TH_STATE" "$1"; }
landed501
tcomment KPR-500 "${D}08:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "fixture: 502's hold"
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 0 "fixture: 502's record"
tree_row 21 none - - "502 held, 503 blocked by it: no actionable work"
# the ruling session's reject: the cancelled state, the event, then the RULING
X cancelled-event KPR-502 "$K"; expect 5 "order: the event before the cancelled state" "the cancelled state comes before the record"
X cancel-subepic KPR-503 "$K"; expect 5 "the key names its dependent" "is not a reval: hold on KPR-503"
X cancel-subepic KPR-502 "landing:KPR-501:abcdef1"; expect 5 "only a reval: reject cancels" "is not a reval: hold on KPR-502"
X cancel-subepic KPR-502 "reval:1234567:KPR-502"; expect 5 "an unposted hold" "is not an unresolved tree hold"
for bad in "garbage" "reval:" "reval:$LM:KPR-502:extra" "reval:$LM:kpr-502" "sync:$LM" "$K "; do
  X cancel-subepic KPR-502 "$bad"; expect 5 "a malformed key [$bad] cancels nothing" "is not a reval: hold on KPR-502"
done
tw cancel-subepic KPR-502 --epic KPR-500 --run runX --key "$K"; expect 5 "the fence" "does not pass the fence"
tlabel KPR-502 awaiting-epic-signoff
X cancel-subepic KPR-502 "$K"; expect 5 "a started sub-epic is never cancelled this way" "has started (awaiting-epic-signoff)"
tunlabel KPR-502 awaiting-epic-signoff
cp "$TH_STATE" "$TH_TMP/pre.json"
tcomment KPR-502 "${D}08:30:00.000Z" "$(trec draft sub=KPR-502 sha=abc1234)"
X cancel-subepic KPR-502 "$K"; expect 5 "a start in flight is never cancelled this way" "has started (# Sub-Epic Gate 1 Draft)"
cp "$TH_TMP/pre.json" "$TH_STATE"
tfault issueUpdate reject
X cancel-subepic KPR-502 "$K"; expect 2 "D69: an unconfirmed cancellation" "issueUpdate was not confirmed"
[[ "$(state KPR-502)" == started ]] || th_fail "a rejected update cancelled the sub-epic"
X cancel-subepic KPR-502 "$K"; expect 0 "the cancelled state" "cancelled KPR-502"
[[ "$(state KPR-502)" == canceled ]] || th_fail "KPR-502 is not cancelled: $(state KPR-502)"
tree_row 21 none - - "crash after the cancelled state: no event yet, so no pair, and 503 stays blocked"
X cancel-subepic KPR-502 "$K"; expect 0 "crash after the state: a re-run converges" "exists KPR-502 cancelled"
tfault commentCreate reject applied
X cancelled-event KPR-502 "$K"; expect 2 "D69: an unconfirmed event" "commentCreate was not confirmed"
X cancelled-event KPR-502 "$K"; expect 0 "the event is idempotent by sub-epic" "exists cancelled-event on KPR-500 sub-epic=KPR-502"
[[ "$(tcount KPR-500 '# Sub-Epic Cancelled')" == 1 ]] || th_fail "a duplicate cancellation event"
cb="$(body KPR-500 '# Sub-Epic Cancelled')"
for want in "Sub-epic: \`KPR-502\` · Root: \`KPR-500\`" "- Ruling key: \`$K\`" "- Dependents: \`KPR-503\`"; do
  [[ "$cb" == *"$want"* ]] || th_fail "cancellation body lacks [$want]: $cb"
done
tree_row 7 revalidate pair KPR-503 "crash after the event, before the RULING: the pair is open"
M0="$(tmutations)"
tcomment KPR-500 "${D}23:00:00.000Z" "$(trec ruling key="$K" outcome=reject)"
X cancel-subepic KPR-502 "$K"; expect 0 "after the RULING the state is not re-written" "exists KPR-502 cancelled"
X cancelled-event KPR-502 "$K"; expect 0 "after the RULING a re-run writes nothing" "exists"
[[ "$(tmutations)" == "$M0" ]] || th_fail "a re-run after the RULING mutated Linear"
# rows 7/19: the cancellation's dependent is revalidated before any start
tree_row 7 revalidate pair KPR-503 "row 7: the cancellation event's open pair"
[[ "$(tree_fact pair)" == "cancelled:KPR-502 KPR-502 KPR-503" ]] || th_fail "row 7 pair: $TREE_OUT"
printf 'package\n' >"$TH_TMP/pkg.md"
tw draft KPR-503 --epic KPR-500 --run runR --package-file "$TH_TMP/pkg.md"; expect 5 "row 19 waits on row 7" "open revalidation pair (cancelled:KPR-502 KPR-502)"
CE=(--event cancelled:KPR-502 --upstream KPR-502)
tedit "st['issues'].append({'identifier': 'KPR-531', 'parent': 'KPR-503', 'labels': ['spec-ready', 'ready-to-implement']})"
cp "$TH_STATE" "$TH_TMP/snap.json"
R revalidation KPR-503 "${CE[@]}" --verdict HOLDS --reasons "503 never used 502's seam" --children none; expect 0 "HOLDS against the cancellation"
tree_row 19 start pickup KPR-503 "row 19: the cancelled blocker is satisfied after HOLDS"
cp "$TH_TMP/snap.json" "$TH_STATE"
R revalidation KPR-503 "${CE[@]}" --verdict STALE --reasons "plan notes cite 502" --children none; expect 0 "STALE against the cancellation"
tree_row 19 start pickup KPR-503 "row 19: the cancelled blocker is satisfied after STALE"
# STALE with a matured child: the strip, a crash before the record, the rerun
cp "$TH_TMP/snap.json" "$TH_STATE"
CS=("${CE[@]}" --verdict STALE --reasons "531's plan cites 502" --children KPR-531)
R revalidation KPR-503 "${CS[@]}"; expect 5 "the cancellation's record before its effects" "spec-ready on KPR-531"
R revalidation-strip KPR-503 "${CE[@]}" --children KPR-531; expect 0 "the cancellation's strip" "stripped "
[[ "$(tlabels KPR-531)" == "" ]] || th_fail "the strip left labels on KPR-531: $(tlabels KPR-531)"
tree_row 7 revalidate pair KPR-503 "crash after the strip, before the record: the pair reruns, 503 still waits"
M0="$(tmutations)"
R revalidation-strip KPR-503 "${CE[@]}" --children KPR-531; expect 0 "the rerun strip writes nothing" "exists"
[[ "$(tmutations)" == "$M0" ]] || th_fail "a repeated strip mutated Linear"
R revalidation KPR-503 "${CS[@]}"; expect 0 "the record after the strip" "verdict=STALE"
[[ "$(tcount KPR-503 '# Revalidation')" == 1 ]] || th_fail "a duplicate cancellation revalidation"
tree_row 19 start pickup KPR-503 "row 19: satisfied after the STALE effects and record"
# OUTSIDE_OUTLINE there: a dependent: hold; its reject cancels 503 in turn
cp "$TH_TMP/snap.json" "$TH_STATE"
K2="reval:KPR-502:KPR-503"
R revalidation-hold KPR-503 "${CE[@]}" --reasons "503's outline assumed 502"; expect 0 "the cancellation's hold" "key=$K2"
R revalidation KPR-503 "${CE[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 502"; expect 0 "its record"
tree_row 21 none - - "an OUTSIDE_OUTLINE cancellation never satisfies the blocker"
X cancel-subepic KPR-503 "$K2"; expect 0 "the reject cancels 503" "cancelled KPR-503"
X cancelled-event KPR-503 "$K2"; expect 0 "503's own cancellation event" "dependents=none"
tcomment KPR-500 "${D}23:30:00.000Z" "$(trec ruling key="$K2" outcome=reject)"
[[ "$(tcount KPR-500 '# Sub-Epic Cancelled')" == 2 ]] || th_fail "503's cancellation was not published"
tree_run epic-tree.sh revalidation-gap KPR-500
[[ "$TREE_RC" == 0 && -z "$TREE_OUT" ]] || th_fail "no dependents, no pairs: $TREE_OUT"
tree_row 20 root-epic-pr submit KPR-500 "every sub-epic landed or cancelled: the root PR"

# --- KPR-788 reading (l) (KPR-772 e13accf8, 2026-10-15), May ------------
# An approve or redirect RULING resolving the cancellation's OUTSIDE_OUTLINE hold
# reval:<cancelled>:<dep> is the satisfying record for that cancelled blocker;
# a reject cancels the dependent instead. Nothing else counts: no unresolved
# hold, no ruling naming no outcome, no landing-keyed hold, no other key.
RT="2026-10-13T"   # rulings and events after the writes' clock
noout() {  # a RULING resolving <key> whose header names no outcome
  printf '# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `%s`\n\n## Session\n\n- Run id: `r1`\n' "$1"
}
oo503() {  # 502 cancelled (its event lists 503); 503's pair closed OUTSIDE_OUTLINE under K2
  cp "$TH_TMP/snap.json" "$TH_STATE"
  R revalidation-hold KPR-503 "${CE[@]}" --reasons "503's outline assumed 502"; expect 0 "fixture: the cancellation's hold" "key=$K2"
  tree_row 7 revalidate pair KPR-503 "crash after the cancellation's hold, before its record: the pair reruns"
  R revalidation KPR-503 "${CE[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 502"; expect 0 "fixture: its record"
}
# (a) unresolved: 503 never starts
oo503
tree_row 21 none - - "(a) an unresolved cancellation hold: 503 is not startable"
tw draft KPR-503 --epic KPR-500 --run runR --package-file "$TH_TMP/pkg.md"; expect 5 "(a) the held start refuses" "the unresolved tree hold $K2 names KPR-503"
# (b) approve: the RULING (no writes before it) satisfies 502 for 503
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K2" outcome=approve)"
tree_row 19 start pickup KPR-503 "(b) an approve on the cancellation hold satisfies the blocker"
R revalidation-hold KPR-503 "${CE[@]}" --reasons "again"; expect 0 "(b) a ruled hold is never re-posted" "(resolved)"
tree_row 19 start pickup KPR-503 "(b) a rerun of the hold write changes nothing"
# (c) redirect with an amended outline
oo503
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K2" outcome="redirect:KPR-503")
## Outline (amended by the ruling)

- 503 builds its own seam in place of 502's"
tree_row 19 start pickup KPR-503 "(c) a redirect on the cancellation hold satisfies the blocker"
# (c2) the outcome is read exactly as ruling.md spells it: a redirect with a
# blank scope, or any other spelling, satisfies nothing. (The hold reader trims
# the field and drops backticks, so a padded `approve` is approve.) KPR-796
# § 9: a spelling outside the key type's set resolves nothing (the hold stays
# unresolved); a reject resolves it and bars the start.
rawrule() {  # <key> <outcome text, verbatim>
  printf '# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `%s` · Outcome: %s\n\n## Session\n\n- Run id: `r1`\n' "$1" "$2"
}
for bad in 'redirect:' 'redirect:   ' '`redirect:`' '`redirect:  `' 'Redirect:KPR-503' 'REDIRECT:KPR-503' 'redirect KPR-503' \
           'redirected:KPR-503' 'Approve' 'APPROVE' 'approved' 'approve:KPR-503' 'approve KPR-503' 'reject' '-'; do
  oo503
  tcomment KPR-500 "${RT}01:00:00.000Z" "$(rawrule "$K2" "$bad")"
  tree_run epic-tree.sh holds KPR-500 --all
  if [[ "$bad" == reject ]]; then want="${TAB}resolved${TAB}"; else want="${TAB}unresolved${TAB}"; fi
  [[ "$TREE_RC" == 0 && "$(grep -F "$K2$TAB" <<<"$TREE_OUT")" == *"$want"* ]] || th_fail "(c2) [$bad]: the hold reader's resolution: $TREE_OUT"
  tree_row 21 none - - "(c2) outcome [$bad] does not satisfy the blocker"
done
for good in '  approve  ' '`approve`' 'redirect: KPR-503' '`redirect:KPR-503 builds its own seam`'; do
  oo503
  tcomment KPR-500 "${RT}01:00:00.000Z" "$(rawrule "$K2" "$good")"
  tree_row 19 start pickup KPR-503 "(c2) outcome [$good] satisfies the blocker"
done
# KPR-796 § 9, canon reading (D131): a malformed RULING resolves nothing, so a
# later well-formed approve is the first resolving RULING and satisfies the
# blocker: the start is lifted (it was barred while only the malformed one stood).
for bad in 'Approve' 'redirect:'; do
  oo503
  tcomment KPR-500 "${RT}01:00:00.000Z" "$(rawrule "$K2" "$bad")"
  tree_row 21 none - - "(c3) [$bad] alone: 503 is not startable"
  tcomment KPR-500 "${RT}02:00:00.000Z" "$(rawrule "$K2" approve)"
  tree_row 19 start pickup KPR-503 "(c3) a well-formed approve after [$bad] lifts the start"
done
# (d) reject: every prefix of § 7's order leaves 503 unstarted; the RULING last
oo503
X cancel-subepic KPR-503 "$K2"; expect 0 "(d) the reject cancels 503" "cancelled KPR-503"
tree_row 21 none - - "(d) crash after the cancelled state: 503 is finished, never started"
X cancelled-event KPR-503 "$K2"; expect 0 "(d) 503's own cancellation event" "dependents=none"
[[ "$(tcount KPR-500 '# Sub-Epic Cancelled')" == 2 ]] || th_fail "(d) 503's cancellation was not published"
tree_row 21 none - - "(d) crash after the event, before the RULING: the hold stands, no start"
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K2" outcome=reject)"
tree_row 20 root-epic-pr submit KPR-500 "(d) the reject RULING: 503 cancelled, never started"
# (e) a ruling on the cancellation hold that names no outcome satisfies
# nothing: it resolves nothing (KPR-796 § 9). From here on 503 is barred by
# that unresolved hold (fail closed) before any blocker is read, so (e)'s landing-keyed approve and (f) pin only
# end-to-end non-startability, not key exactness: that is pinned
# non-vacuously by test-tree-reval-ruling-order.sh (k).
oo503
tcomment KPR-500 "${RT}01:00:00.000Z" "$(noout "$K2")"
tree_row 21 none - - "(e) a ruling naming no outcome satisfies nothing"
tcomment KPR-500 "${RT}02:00:00.000Z" "$(trec hold key="reval:$LM:KPR-503" scope=dependent:KPR-503)"
tcomment KPR-500 "${RT}02:01:00.000Z" "$(trec ruling key="reval:$LM:KPR-503" outcome=approve)"
tree_row 21 none - - "(e) a landing-keyed approve on top of the no-outcome ruling: 503 still not startable"
# (f) rulings on other keys (another dependent of 502, another cancellation)
tcomment KPR-500 "${RT}03:00:00.000Z" "$(trec hold key="reval:KPR-502:KPR-509" scope=dependent:KPR-509)"
tcomment KPR-500 "${RT}03:01:00.000Z" "$(trec ruling key="reval:KPR-502:KPR-509" outcome=approve)"
tcomment KPR-500 "${RT}03:02:00.000Z" "$(trec hold key="reval:KPR-501:KPR-503" scope=dependent:KPR-503)"
tcomment KPR-500 "${RT}03:03:00.000Z" "$(trec ruling key="reval:KPR-501:KPR-503" outcome="redirect:KPR-503")"
tree_row 21 none - - "(f) other keys' rulings on top of the no-outcome ruling: 503 still not startable"
# (g) two cancelled blockers: each needs its own satisfying record
two() {  # 504 cancelled too, blocking 503: its event after 502's
  cp "$TH_TMP/snap.json" "$TH_STATE"
  tedit "st['issues'].append({'identifier': 'KPR-504', 'parent': 'KPR-500', 'labels': ['epic'], 'blocks': ['KPR-503'], 'state': 'canceled'})"
  tcomment KPR-500 "${RT}00:00:00.000Z" "$(trec cancelled sub=KPR-504 key="reval:$LM:KPR-504" deps=KPR-503)"
  R revalidation-hold KPR-503 "${CE[@]}" --reasons "503's outline assumed 502"; expect 0 "(g) fixture: 502's hold"
  R revalidation KPR-503 "${CE[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 502"; expect 0 "(g) fixture: 502's record"
  tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K2" outcome=approve)"
}
CE4=(--event cancelled:KPR-504 --upstream KPR-504)
K4="reval:KPR-504:KPR-503"
two
tree_row 7 revalidate pair KPR-503 "(g) 502 ruled through, 504's pair still open"
[[ "$(tree_fact pair)" == "cancelled:KPR-504 KPR-504 KPR-503" ]] || th_fail "(g) row 7 pair: $TREE_OUT"
R revalidation-hold KPR-503 "${CE4[@]}" --reasons "503's outline assumed 504"; expect 0 "(g) 504's hold" "key=$K4"
R revalidation KPR-503 "${CE4[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 504"; expect 0 "(g) 504's record"
tree_row 21 none - - "(g) 504's hold unresolved: 503 stays blocked"
tcomment KPR-500 "${RT}04:00:00.000Z" "$(noout "$K4")"
tree_row 21 none - - "(g) only 502 has a satisfying record: 503 stays blocked"
two
R revalidation KPR-503 "${CE4[@]}" --verdict HOLDS --reasons "503 never used 504's seam" --children none; expect 0 "(g) HOLDS against 504"
tree_row 19 start pickup KPR-503 "(g) one blocker ruled through, the other HOLDS: 503 starts"
two
R revalidation-hold KPR-503 "${CE4[@]}" --reasons "503's outline assumed 504"; expect 0 "(g) 504's hold"
R revalidation KPR-503 "${CE4[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 504"; expect 0 "(g) 504's record"
tcomment KPR-500 "${RT}04:00:00.000Z" "$(trec ruling key="$K4" outcome=approve)"
tree_row 19 start pickup KPR-503 "(g) both cancellation holds ruled through: 503 starts"

# --- doctrine: the route, the seat and the drafter's input ------------------------
tree="$(cat "$SK/drive-epic/phases/tree.md")"
for want in '| 7 `pair` |' '../../epic-orchestrator/revalidation-prompt.md' \
            'tree-write.sh revalidation-strip <dep> --epic <root> --run <run> --repo <worktree> --event <fact.event> --upstream <fact.upstream>' \
            'tree-write.sh revalidation <dep> --epic <root> --run <run> --repo <worktree> --event <fact.event> --upstream <fact.upstream> --verdict'; do
  grep -qF -- "$want" <<<"$tree" || th_fail "tree.md lacks: $want"
done
grep -qF '`../epic-orchestrator/revalidation-prompt.md`' "$SK/drive-epic/SKILL.md" || th_fail "router: the tree row's Also read lacks the revalidation prompt"
grep -qE 'epic-orchestrator/revalidation-prompt.md\)[[:space:]]+echo "Capable"' "$TH_SRC/../../scripts/validate-phase-skills.sh" \
  || th_fail "revalidation prompt: no seat-registry row"
grep -qF '(Capable tier, high effort)' "$SK/epic-orchestrator/revalidation-prompt.md" || th_fail "revalidation prompt: no tier declaration"
grep -qF 'every `# Revalidation` record on the sub-epic' "$SK/epic-orchestrator/gate1-package-prompt.md" \
  || th_fail "the Gate 1 drafter does not read the # Revalidation notes (§ 3)"
# Task 5.2: the ruling phase routes the reval: held route through tree-step.sh
# ruling (KPR-796 § 13: its order lives in the script); the drafter and the
# outline check read an outline the ruling amended.
ruling="$(cat "$SK/drive-epic/phases/ruling.md")"
for want in 'scripts/tree-step.sh ruling <root>' '`## Outline (amended by the ruling)` section' \
            'the outline a `reval:` ruling amends'; do
  grep -qF -- "$want" <<<"$ruling" || th_fail "ruling.md lacks: $want"
done
grep -qF 'tree-write.sh revalidation-hold <dep> --epic <root> --run <run> --repo <worktree>' <<<"$tree" || th_fail "tree.md: no OUTSIDE_OUTLINE hold route"
for f in gate1-package-prompt.md outline-check-prompt.md; do
  grep -qF 'a `TREE_HOLD_RULING` resolving a `reval:` hold on the sub-epic' "$SK/epic-orchestrator/$f" || th_fail "$f: no ruled-outline input"
done

echo "PASS test-tree-revalidation"
