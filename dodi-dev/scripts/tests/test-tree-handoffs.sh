#!/usr/bin/env bash
# KPR-869 § 6 (superseding KPR-785 Task 2.8's marks) — the root and a
# sub-epic hand off through durable state alone: no `# Successor Marker` is
# ever written or read. Each former mark's state, crash prefixes included:
#   - subepic-start: the sub-epic's `epic-signed-off` makes it running, so the
#     root answers row 18 (no work) and the sub-epic its own row (27);
#   - ready-to-land: `# Ready To Land`, then the label: the sub-epic answers
#     row 26 and the root row 14, the landing attempt; a newer record needs no
#     second hand-over;
#   - landing-handback: the record, the corrective, the strip and the clear:
#     row 3 ends at the clear, then the root reads past row 3 and the
#     sub-epic answers row 27 (the corrective);
#   - root-sync: the strip alone (row 15): the root answers row 18, the
#     sub-epic row 23 (merge the root head);
#   - rows 5 and 25 are never named;
#   - a dormant root (row 12), then the same root after a trusted resumption
#     (an operator start's `successor.sh clear`), which matches the rows below.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791770400   # 2026-10-12T02:00:00Z, after the fake clock's first stamps

prog() {
  tree_teardown; tree_setup program; tree_git
  export HOME="$TH_TMP/home"; mkdir -p "$HOME"
  WR="$TH_TMP/wt-root"; WS="$TH_TMP/wt-501"; mkdir -p "$WR" "$WS"
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
}
row_is() {  # <epic> <row> <step> <label>
  tree_eval "$1"
  [[ "$TREE_RC" == 0 ]] || th_fail "$4: eval exit $TREE_RC: $TREE_OUT"
  local got; got="$(sed -n 's/^row=//p' <<<"$TREE_OUT") $(sed -n 's/^step=//p' <<<"$TREE_OUT")"
  [[ "$got" == "$2 $3" ]] || th_fail "$4: boot selects [$got], want [$2 $3]
$TREE_OUT"
  case "$got" in 5\ *|25\ *) th_fail "$4: a retired row was named: $got" ;; esac
}
no_markers() {  # <label>
  [[ "$(tcount KPR-500 '# Successor Marker') $(tcount KPR-501 '# Successor Marker')" == "0 0" ]] || th_fail "$1: a marker was written"
}
succ() { tree_run successor.sh "$@"; }

# --- subepic-start: the signed-off sub-epic is running -----------------------
prog; tclaim KPR-500 runR
row_is KPR-500 19 pickup "start: an unsigned sub-epic is picked up"
tlabel KPR-501 epic-signed-off
row_is KPR-500 18 - "start: signed off, no marker: running, the root has no work"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == none ]] || th_fail "start: the root's work= must be none"
row_is KPR-501 27 - "start: the sub-epic drives its children"
no_markers start
# the retired cross-epic forms are refused, writing nothing
succ mark KPR-501 runR --from KPR-500 --origin operator --reason subepic-start --progress yes --workdir "$WS"
[[ "$TREE_RC" == 2 ]] || th_fail "start: mark --from was accepted: $TREE_RC $TREE_OUT"
succ enqueue KPR-501 runR --from KPR-500
[[ "$TREE_RC" == 2 ]] || th_fail "start: enqueue --from was accepted: $TREE_RC $TREE_OUT"
no_markers start-refused

# --- ready-to-land: the record, then the label --------------------------------
prog; tlabel KPR-501 epic-signed-off; tclaim KPR-501 runS
tg_branch epic/kpr-501 epic/kpr-500; tg_commit epic/kpr-501 "501 work" >/dev/null
tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
tcomment KPR-501 2026-10-11T02:00:00.000Z "$(trec verdict child=KPR-511 sha=1111111)"
tcomment KPR-501 2026-10-11T02:01:00.000Z "$(trec verdict child=KPR-512 sha=2222222)"
H="$(tg_head epic/kpr-501)"; RH="$(tg_head epic/kpr-500)"
rtl() { tree_run tree-write.sh ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H" --root-head "$RH" --evidence "bash ci.sh exit 0"; }
label() { tree_run tree-write.sh label-ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H"; }
row_is KPR-501 24 verify-and-record "rtl prefix 0"
row_is KPR-500 18 - "rtl prefix 0, the root: running, no work"
rtl; [[ "$TREE_RC" == 0 ]] || th_fail "rtl: $TREE_OUT"
row_is KPR-501 24 label "rtl prefix record"
row_is KPR-500 18 - "rtl prefix record: no label yet, the root waits"
rtl; [[ "$TREE_OUT" == exists* ]] || th_fail "rtl redone: $TREE_OUT"
label; [[ "$TREE_RC" == 0 ]] || th_fail "label: $TREE_OUT"
row_is KPR-501 26 - "rtl prefix label: handed to the root, no mark"
row_is KPR-500 14 attempt "rtl prefix label: the root reads the record and the label"
label; [[ "$TREE_OUT" == exists* ]] || th_fail "label redone: $TREE_OUT"
[[ "$(tcount KPR-501 '# Ready To Land')" == 1 ]] || th_fail "rtl: duplicated records"
# a newer Ready To Land (a returned sub-epic) is handed over by the same reads
tcomment KPR-501 2026-10-13T00:00:00.000Z "$(trec rtl sub=KPR-501 head="$H" roothead="$RH")"
row_is KPR-501 26 - "a newer record: still handed over"
row_is KPR-500 14 attempt "a newer record: the root lands it"
no_markers rtl

# --- root-sync: the strip alone ------------------------------------------------
tg_commit epic/kpr-500 "root moved on" >/dev/null; tclaim KPR-500 runR
row_is KPR-500 15 strip-ready-to-land "root-sync: the head lacks the root head"
tree_run tree-write.sh strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "stripped ready-to-land on KPR-501 (root-sync); ask again next" ]] || th_fail "root-sync: strip: $TREE_RC $TREE_OUT"
row_is KPR-500 18 - "root-sync: stripped, the root has no work"
row_is KPR-501 23 merge "root-sync: the sub-epic merges the root head, from the label alone"
no_markers root-sync

# --- landing-handback: row 3 ends at the clear --------------------------------
# Land, hand back, then the corrective, the strip and the clear: the root
# reads past row 3 and the sub-epic drives the corrective. A record from
# before the hand-back is never reused (Review r6): the next cycle re-records.
prog; tedit "st['clock'] = 1791763200"   # writer posts: 2026-10-12T00:00Z on, +60 s each
tlabel KPR-501 epic-signed-off; tclaim KPR-501 runS
tg_branch epic/kpr-501 epic/kpr-500; tg_commit epic/kpr-501 "501 work" >/dev/null
tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
tcomment KPR-501 2026-10-11T02:00:00.000Z "$(trec verdict child=KPR-511 sha=1111111)"
tcomment KPR-501 2026-10-11T02:01:00.000Z "$(trec verdict child=KPR-512 sha=2222222)"
H="$(tg_head epic/kpr-501)"; RH="$(tg_head epic/kpr-500)"
rtl; [[ "$TREE_OUT" == "posted ready-to-land"* ]] || th_fail "r6: first record: $TREE_OUT"
label; [[ "$TREE_OUT" == "labeled ready-to-land"* ]] || th_fail "r6: first label: $TREE_OUT"
row_is KPR-500 14 attempt "r6: the root lands it"
tlabel KPR-500 coherence-pending
tcomment KPR-500 2026-10-12T05:00:00.000Z "$(trec attempt sub=KPR-501 attempt=a1 cand="$H")"
tcomment KPR-500 2026-10-12T05:01:00.000Z "$(trec gate sub=KPR-501 attempt=a1 cand="$H" step=regression outcome=judgment)"
tcomment KPR-500 2026-10-12T05:02:00.000Z "$(trec handback sub=KPR-501 attempt=a1 cand="$H" outcome=judgment)"
row_is KPR-500 3 file-corrective "handback: the corrective first"
tedit "st['issues'].append({'identifier': 'KPR-513', 'parent': 'KPR-501', 'labels': [], 'description': 'Landing attempt: a1'})"
row_is KPR-500 3 strip-ready-to-land "handback: then the strip"
tunlabel KPR-501 ready-to-land
row_is KPR-500 3 clear-coherence-pending "handback: then the clear"
tunlabel KPR-500 coherence-pending
tree_eval KPR-500
[[ "$(sed -n 's/^row=//p' <<<"$TREE_OUT")" != 3 ]] || th_fail "handback: row 3 named past its clear: $TREE_OUT"
row_is KPR-501 27 - "handback: the sub-epic drives its corrective, no mark"
no_markers handback
# the corrective is canceled: no new commit, the pushed head is unchanged
tedit "iss['KPR-513']['state'] = 'canceled'; st['clock'] = 1791784800"   # writer posts: 2026-10-12T06:00Z on
[[ "$(tg_head epic/kpr-501)" == "$H" ]] || th_fail "r6: the head moved"
tree_run epic-tree.sh ready-records KPR-501
[[ "$TREE_RC" == 0 && -z "$TREE_OUT" ]] || th_fail "r6: the closed cycle's record is not current: $TREE_OUT"
row_is KPR-501 24 verify-and-record "r6: a record from before the hand-back is never reused"
label; [[ "$TREE_RC" == 5 ]] || th_fail "r6: the label before a current-cycle record: $TREE_OUT"
rtl; [[ "$TREE_OUT" == "posted ready-to-land"* ]] || th_fail "r6: the writer re-records the same head in the new cycle: $TREE_OUT"
rtl; [[ "$TREE_OUT" == "exists ready-to-land"* ]] || th_fail "r6: a same-cycle retry: $TREE_OUT"
[[ "$(tcount KPR-501 '# Ready To Land')" == 2 ]] || th_fail "r6: want one record per cycle"
row_is KPR-501 24 label "r6: the new cycle's record, no label"
label; [[ "$TREE_OUT" == "labeled ready-to-land"* ]] || th_fail "r6: second label: $TREE_OUT"
row_is KPR-500 14 attempt "r6: the root does not strip it again (row 3 superseded): no loop"
row_is KPR-501 26 - "r6: the new cycle is handed over with no mark"
no_markers r6

# --- row 12: a dormant root, then a trusted resumption ------------------------
prog
tcomment KPR-500 2026-10-11T01:00:00.000Z $'# Epic PR Ready\n\nPR: https://github.com/acme/x/pull/1'
row_is KPR-500 12 - "row 12: dormant"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "row 12: work"
succ step0 KPR-500 --origin operator
[[ "$TREE_OUT" == "resumable actor=KPR-500 origin=operator" ]] || th_fail "row 12: step0 with unlanded sub-epics: $TREE_OUT"
# an untrusted (human-authored) resumption does not end dormancy
tedit "iss['KPR-500']['comments'].append({'id': 'forged', 'createdAt': '2026-10-11T02:00:00.000Z', 'user': {'id': 'usr-human'}, 'body': '# Successor Resumption\n\nActor: KPR-500\nOrigin: operator\nFrom-run: runX\nResumed-at: 2026-10-11T02:00:00Z'})"
row_is KPR-500 12 - "row 12: an untrusted resumption"
tclaim KPR-500 runO
succ clear KPR-500 runO --origin operator
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *"resumed actor=KPR-500"* ]] || th_fail "row 12: the operator start's clear: $TREE_OUT"
row_is KPR-500 19 pickup "row 12: a resumed root matches the rows below"

echo "PASS test-tree-handoffs"
