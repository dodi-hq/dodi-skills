#!/usr/bin/env bash
# KPR-788 final review r1 — a `reval:` hold's RULING against the order of its
# route's writes (KPR-774 § 7; § Paths rows 7, 19, 20, 21).
#   F1: a `reject`-resolved reval:*:<dep> hold (landing-keyed or
#   cancellation-keyed) never lets <dep> start while <dep> is not cancelled,
#   even when the RULING was written before the cancel writes; an outcome that
#   is not exactly `approve` or `redirect:<scope>` holds the start too (fail
#   closed). tree-step.sh's row 19 and tree-write.sh's draft agree. Pinned:
#   (a) landing-keyed reject before `cancel-subepic`, (b) cancellation-keyed
#   reject before `cancel-subepic`, (c) reject between `cancel-subepic` and
#   `cancelled-event`, (a2) a landing-keyed ruling naming no outcome.
#   F2 (P-OO-ruled): the OUTSIDE_OUTLINE hold is posted and ruled before the
#   pair's `# Revalidation` record exists: approve reruns row 7, the record
#   posts, then row 19 starts the dependent; reject (with the cancel writes)
#   still posts the record for the cancelled dependent and the root reaches
#   row 20. No duplicate effect or record.
#   (k) reading (l)'s key is exact: in (c)'s stall state, a landing-keyed,
#   another dependent's or another cancellation's ruling satisfies nothing;
#   control: the cancellation's own hold ruled approve starts the dependent.
# Carried to KPR-789's digest, not escalated here: every *resolved* reval:
# hold whose route is incomplete, or whose outcome is not exactly `approve` or
# `redirect:<scope>`, leaves the root silently parked at row 21 (cases a, a2,
# b, c, and the no-outcome and malformed-outcome rulings; reject-before-cancel
# on a landing-keyed hold, case a, is not recoverable by tooling).
# Offline: fake Linear (tree-harness.sh), temporary git repositories.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z; commits are dated 2026-10-05
D="2026-10-11T"                    # comments before the writes' clock
RT="2026-10-13T"                   # rulings after the writes' clock

tw() { tree_run tree-write.sh "$@"; }
expect() {  # <rc> <label> [output substring]
  [[ "$TREE_RC" == "$1" ]] || th_fail "$2: exit $TREE_RC, want $1; output: $TREE_OUT"
  [[ -z "${3:-}" || "$TREE_OUT" == *"$3"* ]] || th_fail "$2: output lacks [$3]: $TREE_OUT"
}
R() { tw "$1" "${2:-KPR-502}" --epic KPR-500 --run runR --repo "$TH_REPO" "${@:3}"; }
X() { tw "$1" "$2" --epic KPR-500 --run runR --key "$3"; }
state() { python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(next(i.get("state","started") for i in st["issues"] if i["identifier"]==sys.argv[2]))' "$TH_STATE" "$1"; }
holdcount() {  # <key>: TREE_HOLD entries posted under it
  tree_run epic-tree.sh holds KPR-500 --all
  grep -c "^$1$(printf '\t')" <<<"$TREE_OUT" || true
}
LM=9999999aaaa   # the landing merge SHA of 501
EV="landed:$LM"
K="reval:$LM:KPR-502"
K2="reval:KPR-502:KPR-503"
OO=(--event "$EV" --upstream KPR-501 --reasons "edge E2 no longer holds: 501 dropped the seam")
CE=(--event cancelled:KPR-502 --upstream KPR-502)

# landed501: root KPR-500 (its driver claim, run runR); 501 landed (its event
# lists KPR-502), every follow-on done, the root clear and synced; 503 is
# blocked by 502.
landed501() {
  tree_teardown; tree_setup program; tree_git
  tedit "st['clock'] = 1791720000"
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tclaim KPR-500 runR
  tlabel KPR-501 epic-signed-off landed-in-parent; tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent
  tcomment KPR-500 "${D}06:01:00.000Z" "$(trec landed sub=KPR-501 sha=$LM attempt=a1 deps=KPR-502)"
  tcomment KPR-500 "${D}06:01:10.000Z" "$(trec verdict child=KPR-501 sha=$LM)"   # its D90 coherence verdict
  tcomment KPR-500 "${D}08:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
  printf 'package\n' >"$TH_TMP/pkg.md"
}
draft() { tw draft "$1" --epic KPR-500 --run runR --package-file "$TH_TMP/pkg.md"; }
held502() {  # 502's landing pair closed OUTSIDE_OUTLINE under K, unruled
  landed501
  R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "fixture: 502's hold" "key=$K"
  R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 0 "fixture: 502's record"
  tree_row 21 none - - "fixture: 502 held, 503 blocked by it"
}
cancelled502() {  # 502 rejected in § 7's order; 503's cancellation pair open
  held502
  X cancel-subepic KPR-502 "$K"; expect 0 "fixture: 502 cancelled" "cancelled KPR-502"
  X cancelled-event KPR-502 "$K"; expect 0 "fixture: 502's event" "dependents=KPR-503"
  tcomment KPR-500 "${RT}00:30:00.000Z" "$(trec ruling key="$K" outcome=reject)"
  tree_row 7 revalidate pair KPR-503 "fixture: 503's cancellation pair is open"
}

# ============================ F1 ================================================
# (a) a landing-keyed reject RULING before cancel-subepic: 502 never starts
held502
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K" outcome=reject)"
[[ "$(state KPR-502)" == started ]] || th_fail "(a) fixture: 502 is not cancelled"
tree_row 21 none - - "(a) a landing-keyed reject with no cancel writes: 502 is not startable"
draft KPR-502; expect 5 "(a) the draft refuses" "the tree hold $K naming KPR-502 was ruled other than approve or redirect"
[[ "$(tcount KPR-502 '# Sub-Epic Gate 1 Draft')" == 0 ]] || th_fail "(a) a refused start posted its draft"
X cancel-subepic KPR-502 "$K"; expect 5 "(a) the cancellation after its RULING is refused" "is not an unresolved tree hold"
tree_row 21 none - - "(a) still not startable after the refused cancellation"

# (a2) a landing-keyed ruling naming no outcome holds the start too (fail
# closed): it resolves nothing (KPR-796 § 9), so the hold stays unresolved
held502
tcomment KPR-500 "${RT}01:00:00.000Z" "$(printf '# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `%s`\n\n## Session\n\n- Run id: `r1`\n' "$K")"
tree_row 21 none - - "(a2) a landing-keyed ruling naming no outcome: 502 is not startable"
draft KPR-502; expect 5 "(a2) the draft refuses" "the unresolved tree hold $K names KPR-502"
# control: the same hold ruled approve starts 502
held502
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K" outcome=approve)"
tree_row 19 start pickup KPR-502 "(a) control: a landing-keyed approve starts 502"

# (b) a cancellation-keyed reject RULING before cancel-subepic: 503 never starts
cancelled502
R revalidation-hold KPR-503 "${CE[@]}" --reasons "503's outline assumed 502"; expect 0 "(b) fixture: 503's hold" "key=$K2"
R revalidation KPR-503 "${CE[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 502"; expect 0 "(b) fixture: 503's record"
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K2" outcome=reject)"
[[ "$(state KPR-503)" == started ]] || th_fail "(b) fixture: 503 is not cancelled"
tree_row 21 none - - "(b) a cancellation-keyed reject with no cancel writes: 503 is not startable"
draft KPR-503; expect 5 "(b) the draft refuses" "the tree hold $K2 naming KPR-503 was ruled other than approve or redirect"
X cancel-subepic KPR-503 "$K2"; expect 5 "(b) the cancellation after its RULING is refused" "is not an unresolved tree hold"

# (c) a reject RULING between cancel-subepic and cancelled-event: 502 is
# cancelled and never started; its event is refused for good, so 503 gets no
# pair and the root parks at row 21 (carried to KPR-789's digest).
held502
X cancel-subepic KPR-502 "$K"; expect 0 "(c) 502 cancelled" "cancelled KPR-502"
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K" outcome=reject)"
X cancelled-event KPR-502 "$K"; expect 5 "(c) the event after the RULING is refused" "is not an unresolved tree hold"
[[ "$(state KPR-502)" == canceled && "$(tcount KPR-500 '# Sub-Epic Cancelled')" == 0 ]] \
  || th_fail "(c) want 502 cancelled with no event: $(state KPR-502), $(tcount KPR-500 '# Sub-Epic Cancelled') events"
tree_run epic-tree.sh revalidation-gap KPR-500
[[ "$TREE_RC" == 0 && -z "$TREE_OUT" ]] || th_fail "(c) no event, no pair: $TREE_OUT"
tree_row 21 none - - "(c) 502 cancelled, never started; 503 blocked with no pair"
[[ "$(tcount KPR-502 '# Sub-Epic Gate 1 Draft')" == 0 ]] || th_fail "(c) 502 started"

# (k) key exactness of reading (l), pinned non-vacuously. From (c)'s stall
# state (502 cancelled, no `# Sub-Epic Cancelled` event, no K2 hold), 503's
# only gate is ruled_through(502, 503): no pair is open and no resolved
# reval:*:KPR-503 hold is ruled other than approve/redirect, so row 21 below
# holds only because the key does not match exactly. The control (K2 ruled
# approve) proves the same state otherwise starts 503.
stall502() {
  held502
  X cancel-subepic KPR-502 "$K"; expect 0 "(k) fixture: 502 cancelled" "cancelled KPR-502"
  tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K" outcome=reject)"
  [[ "$(tcount KPR-500 '# Sub-Epic Cancelled')" == 0 && "$(holdcount "$K2")" == 0 ]] || th_fail "(k) fixture: want no event and no K2 hold"
  tree_row 21 none - - "(k) fixture: the stall state"
}
ruled() {  # <key> <scope> <outcome> <minute>: a TREE_HOLD and its resolving RULING
  tcomment KPR-500 "${RT}02:$4:00.000Z" "$(trec hold key="$1" scope="$2")"
  tcomment KPR-500 "${RT}02:$4:30.000Z" "$(trec ruling key="$1" outcome="$3")"
}
KL=(reval:$LM:KPR-503 dependent:KPR-503 approve)
KD=(reval:KPR-502:KPR-509 dependent:KPR-509 approve)
KC=(reval:KPR-501:KPR-503 dependent:KPR-503 redirect:KPR-503)
stall502; ruled "${KL[@]}" 01
tree_row 21 none - - "(k) a landing-keyed approve (reval:<landing merge sha>:KPR-503) does not satisfy the cancelled 502"
stall502; ruled "${KD[@]}" 01
tree_row 21 none - - "(k) another dependent's approve (reval:KPR-502:KPR-509) does not satisfy 502 for 503"
stall502; ruled "${KC[@]}" 01
tree_row 21 none - - "(k) another cancellation's redirect (reval:KPR-501:KPR-503) does not satisfy 502 for 503"
stall502; ruled "${KL[@]}" 01; ruled "${KD[@]}" 02; ruled "${KC[@]}" 03
tree_row 21 none - - "(k) all three wrong-key rulings together: 503 still not startable"
ruled "$K2" dependent:KPR-503 approve 04
tree_row 19 start pickup KPR-503 "(k) control: K2 ruled approve in the same state starts 503"

# ============================ F2: P-OO-ruled ====================================
# approve: the hold, then the RULING, before the record
landed501
R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "(oo-approve) the hold" "key=$K"
tree_row 7 revalidate pair KPR-502 "(oo-approve) the hold posted, no record: the pair is open"
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K" outcome=approve)"
tree_row 7 revalidate pair KPR-502 "(oo-approve) ruled before the record: row 7 reruns"
draft KPR-502; expect 5 "(oo-approve) the start waits on the record" "open revalidation pair ($EV KPR-501)"
M0="$(tmutations)"
R revalidation-hold KPR-502 "${OO[@]}"; expect 0 "(oo-approve) the rerun never re-posts the hold" "exists revalidation-hold on KPR-500 key=$K (resolved)"
[[ "$(tmutations)" == "$M0" && "$(holdcount "$K")" == 1 ]] || th_fail "(oo-approve) a duplicate hold"
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 0 "(oo-approve) the record posts" "verdict=OUTSIDE_OUTLINE"
R revalidation KPR-502 "${OO[@]}" --verdict OUTSIDE_OUTLINE; expect 0 "(oo-approve) the record is idempotent" "exists revalidation"
[[ "$(tcount KPR-502 '# Revalidation')" == 1 ]] || th_fail "(oo-approve) $(tcount KPR-502 '# Revalidation') records, want 1"
tree_row 19 start pickup KPR-502 "(oo-approve) the record closed the pair: 502 starts"

# reject: 503's cancellation hold, the cancel writes, the RULING, then the record
cancelled502
R revalidation-hold KPR-503 "${CE[@]}" --reasons "503's outline assumed 502"; expect 0 "(oo-reject) the hold" "key=$K2"
X cancel-subepic KPR-503 "$K2"; expect 0 "(oo-reject) 503 cancelled" "cancelled KPR-503"
X cancelled-event KPR-503 "$K2"; expect 0 "(oo-reject) 503's event" "dependents=none"
tcomment KPR-500 "${RT}01:00:00.000Z" "$(trec ruling key="$K2" outcome=reject)"
tree_row 7 revalidate pair KPR-503 "(oo-reject) ruled before the record: row 7 reruns"
M0="$(tmutations)"
R revalidation-hold KPR-503 "${CE[@]}" --reasons "503's outline assumed 502"; expect 0 "(oo-reject) the rerun never re-posts the hold" "(resolved)"
[[ "$(tmutations)" == "$M0" && "$(holdcount "$K2")" == 1 ]] || th_fail "(oo-reject) a duplicate hold"
R revalidation KPR-503 "${CE[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 502"; expect 0 "(oo-reject) the record posts for the cancelled 503" "verdict=OUTSIDE_OUTLINE"
R revalidation KPR-503 "${CE[@]}" --verdict OUTSIDE_OUTLINE --reasons "503's outline assumed 502"; expect 0 "(oo-reject) the record is idempotent" "exists revalidation"
[[ "$(tcount KPR-503 '# Revalidation')" == 1 && "$(tcount KPR-500 '# Sub-Epic Cancelled')" == 2 ]] \
  || th_fail "(oo-reject) want 1 record and 2 events: $(tcount KPR-503 '# Revalidation'), $(tcount KPR-500 '# Sub-Epic Cancelled')"
[[ "$(state KPR-503)" == canceled && "$(tcount KPR-503 '# Sub-Epic Gate 1 Draft')" == 0 ]] || th_fail "(oo-reject) 503 started"
tree_row 20 root-epic-pr submit KPR-500 "(oo-reject) every sub-epic landed or cancelled: the root PR"

echo "PASS test-tree-reval-ruling-order"
