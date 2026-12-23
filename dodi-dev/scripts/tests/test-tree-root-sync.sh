#!/usr/bin/env bash
# KPR-786 Task 3.3 — a moved root hands the sub-epic back to sync (KPR-774 § 6
# step 1 `root-sync`; § Paths rows 15 and 23). The crash-prefix fixture: a
# sub-epic at `ready-to-land` whose head lacks the root head after a backstop
# sync is row 15 (KPR-869 § 6: the strip alone, no mark); the sub-epic detects
# its work from content (row 23) and the root has none (row 18); the sub-epic
# merges the root head through its own conflict route, re-verifies and returns
# (row 24, then the root's row 14, with no root mark). Plan advisory 6: a canon-touching conflict during
# that merge pushes nothing, posts a `sync:` hold on the root keyed by the root
# head, and row 23 never re-runs the resolver while it is unresolved; approve
# applies the recorded resolution, and a redirect that directs no corrective
# files none. Offline: fake Linear (tree-harness.sh), temporary git, a gh stub.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z; commits are dated 2026-10-05
D="2026-10-11T"

tw() { tree_run tree-write.sh "$@"; }
expect() {  # <rc> <label> [output substring]
  [[ "$TREE_RC" == "$1" ]] || th_fail "$2: exit $TREE_RC, want $1; output: $TREE_OUT"
  [[ -z "${3:-}" || "$TREE_OUT" == *"$3"* ]] || th_fail "$2: output lacks [$3]: $TREE_OUT"
}
tg_file() {  # <branch> <path> <content> : a pushed commit writing <path>
  git -C "$TH_WORK" fetch -q origin
  git -C "$TH_WORK" checkout -q -B "$1" "origin/$1"
  printf '%s\n' "$3" >"$TH_WORK/$2"
  git -C "$TH_WORK" add "$2"
  _tg commit -q -m "$1: $2"
  git -C "$TH_WORK" push -q origin "$1" 2>/dev/null
  git -C "$TH_WORK" rev-parse HEAD
}
origin() { git -C "$TH_REPO" fetch -q origin; git -C "$TH_REPO" rev-parse "origin/$1"; }
work() { sed -n 's/^work=//p' <<<"$TREE_OUT"; }
# ready <conflict|clean> : root KPR-500 and its worktree WT; sub-epic 501 running, every
# child merged with its verdict; main moves and the root starts its backstop sync
# (row 16, while 501 runs); meanwhile 501 posts `# Ready To Land` at its head, labels
# and marks the root; then the root's sync is pushed and recorded, so 501's head lacks
# the root head. With `conflict`, the root's sync touched 501's file.
ready() {
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_file epic/kpr-500 root.txt "root spec" >/dev/null
  git -C "$TH_REPO" fetch -q origin
  git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-root" epic/kpr-500 2>/dev/null
  WT="$(cd "$TH_TMP/wt-root" && pwd -P)"
  tclaim KPR-500 runR; tclaim KPR-501 runS
  tlabel KPR-501 epic-signed-off
  tg_branch epic/kpr-501 epic/kpr-500; tg_file epic/kpr-501 shared.txt "501 side" >/dev/null
  git -C "$TH_REPO" fetch -q origin
  git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-501" epic/kpr-501 2>/dev/null
  WS="$(cd "$TH_TMP/wt-501" && pwd -P)"
  tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
  tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
  tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
  tcomment KPR-501 "${D}02:00:00.000Z" "$(trec verdict child=KPR-511 sha=1111111)"
  tcomment KPR-501 "${D}02:01:00.000Z" "$(trec verdict child=KPR-512 sha=2222222)"
  H1="$(origin epic/kpr-501)"; RH1="$(origin epic/kpr-500)"
  # the root moves: a backstop sync of main while 501 runs (row 16)
  if [[ "$1" == conflict ]]; then M="$(tg_file main shared.txt "main side")"; else M="$(tg_file main main.txt "main moves")"; fi
  tree_row 16 sync-backstop sync KPR-500 "fixture: a due sync while 501 runs"
  tw sync-merge KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M"; expect 0 "fixture: the root sync" "merged head="
  RH2="$(git -C "$WT" rev-parse HEAD)"
  # meanwhile 501 hands itself to the root at its head (which holds the old root head)
  tw ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H1" --root-head "$RH1" --evidence "bash ci.sh exit 0"
  expect 0 "fixture: # Ready To Land"
  tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H1"; expect 0 "fixture: the label"
  tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$RH2" --evidence ok; expect 0 "fixture: pushed"
  tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$M" --head "$RH2" --evidence ok; expect 0 "fixture: recorded"
}
sub() { tw "$1" KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO" --target "$RH2" "${@:2}"; }

# --- row 15: the strip alone ----------------------------------------------------
ready clean
tree_row 15 handback-root-sync strip-ready-to-land KPR-501 "row 15: ready to land, the head lacks the root head"
[[ "$TREE_OUT" != *fact.workdir=* ]] || th_fail "row 15: the strip alone names no mark workdir: $TREE_OUT"
tw strip-ready-to-land KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO"; expect 5 "strip: the root's write" "is a sub-epic, not a root"
tfault issueRemoveLabel reject
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 2 "D69: an unconfirmed strip" "issueRemoveLabel was not confirmed"
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "strip" "stripped ready-to-land on KPR-501"
[[ "$(tlabels KPR-501)" == "epic epic-signed-off" ]] || th_fail "strip: labels $(tlabels KPR-501)"
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "strip: idempotent" "exists ready-to-land stripped"
# after the strip: the root has no work, the sub-epic finds its own from content
tree_row 18 none - KPR-501 "after the strip: the root waits on the running sub-epic"
[[ "$(work)" == none ]] || th_fail "row 18: work"
tree_row 23 merge-root-head merge KPR-501 "after the strip: row 23 with no marker" KPR-501
[[ "$(tree_fact sync-main)" == "$RH2" && "$(tree_fact workdir)" == "$WS" && "$(tree_fact sync-ruling)" == none ]] || th_fail "row 23 facts: $TREE_OUT"
# an unrelated tree hold on the root never stops row 23 (an H row)
tcomment KPR-500 "${D}09:00:00.000Z" "$(trec hold key=rootpr:abcdef1 scope=tree)"
tree_row 23 merge-root-head merge KPR-501 "row 23 under another tree hold" KPR-501
tcomment KPR-500 "${D}09:01:00.000Z" "$(trec ruling key=rootpr:abcdef1 outcome=approve)"
# the sub-epic merges the root head in its own worktree, re-verifies and returns
tw sync-merge KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$RH2"; expect 5 "the sub-epic's merge is its own" "--epic must be KPR-501"
sub sync-merge --target "$(tg_file main later.txt "main moves again")"; expect 5 "a sub-epic merges its root's head, not main" "is not on origin/epic/kpr-500"
sub sync-merge; expect 0 "row 23: merged" "merged head="
H2="$(git -C "$WS" rev-parse HEAD)"
[[ "$(git -C "$WS" rev-parse HEAD^2)" == "$RH2" && "$(git -C "$WT" rev-parse HEAD)" == "$RH2" ]] || th_fail "row 23: not a merge of the root head, or the root worktree moved"
sub sync-push --head "$H2" --evidence "stub-regression on $H2: exit 0"; expect 0 "row 23: pushed after its regression" "pushed head=$H2"
tw main-sync KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO" --main-sha "$M" --head "$H2" --evidence x
expect 5 "a sub-epic records no # Main Sync" "is a sub-epic, not a root"
tree_row 24 ready-to-land verify-and-record KPR-501 "row 24: the merged head needs its own record" KPR-501
[[ "$(tree_fact head)" == "$H2" ]] || th_fail "row 24: head: $TREE_OUT"
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H2" --root-head "$RH2" --evidence "stub-regression on $H2: exit 0"
expect 0 "row 24: recorded"
tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H2"; expect 0 "row 24: labeled"
tree_row 26 none - KPR-501 "row 26: handed back to the root with no mark (KPR-869 § 6)" KPR-501
tree_row 14 landing-attempt attempt KPR-501 "back at the root: ready to land, the root head contained"
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"
expect 5 "strip: refused while tree-step.sh names row 14" "names row 14 attempt for KPR-501"

# --- r1 finding 1: an interrupted merge of the root head is the sub-epic's own to discard
ready conflict
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" >/dev/null
H1="$(origin epic/kpr-501)"
sub sync-merge; expect 0 "crash: a conflict left in progress" "conflict head=$H1"
# crash here: the merge is in progress in the sub-epic's worktree
tree_row 23 merge-root-head discard KPR-501 "crash mid-merge: row 23 discards first" KPR-501
[[ "$(tree_fact dirty)" == yes && "$(work)" == dispatchable ]] || th_fail "crash: discard facts: $TREE_OUT"
sub sync-merge; expect 5 "crash: no merge over the interrupted one" "row 23's discard discards it first"
tw discard KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 5 "crash: never the root's discard" "not this discard of KPR-501"
tw discard KPR-500 --epic KPR-501 --run runS --repo "$TH_REPO"; expect 5 "crash: only its own worktree" "--epic must be KPR-500"
tw discard KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO"; expect 0 "crash: the sub-epic discards its own" "an interrupted merge"
if [[ "$(git -C "$WS" rev-parse HEAD)" != "$H1" ]] || git -C "$WS" rev-parse -q --verify MERGE_HEAD >/dev/null; then
  th_fail "crash: the worktree is not back at the pushed head"
fi
tree_row 23 merge-root-head merge KPR-501 "crash: the merge restarts" KPR-501
# crash after the resolution was committed, before its push: unpushed commits
sub sync-merge >/dev/null
printf 'resolved\n' >"$WS/shared.txt"; git -C "$WS" add shared.txt; git -C "$WS" -c core.editor=true commit -q --no-edit
tree_row 23 merge-root-head discard KPR-501 "crash after the commit: row 23 discards first" KPR-501
[[ "$(tree_fact dirty)" == no && "$(tree_fact unpushed)" != 0 ]] || th_fail "crash: unpushed facts: $TREE_OUT"
tw discard KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO"; expect 0 "crash: discarded" "discarded"
tw discard KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO"; expect 0 "crash: idempotent" "exists nothing to discard"
tree_row 23 merge-root-head merge KPR-501 "crash: recovered" KPR-501
[[ "$(origin epic/kpr-501)" == "$H1" ]] || th_fail "crash: something was pushed"
# r2 finding 2: the resolution is pushed only under a recorded clean round of it
sub sync-merge >/dev/null
printf 'resolved\n' >"$WS/shared.txt"; git -C "$WS" add shared.txt; git -C "$WS" -c core.editor=true commit -q --no-edit
C="$(git -C "$WS" rev-parse HEAD)"
sub sync-push --head "$C" --evidence ok --review "r1 clean"; expect 5 "row 23: --review is no conflict review" "has no review coverage"
sub sync-review --head "$C" --verdict clean; expect 0 "row 23: a clean round" "recorded round=1/3 verdict=clean head=$C"
# r2 finding 1: crash after the clean round, before the push: discarded, then re-applied as reviewed
tree_row 23 merge-root-head discard KPR-501 "row 23: the reviewed resolution is unpushed" KPR-501
tw discard KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO"; expect 0 "row 23: discarded" "discarded"
tree_row 23 merge-root-head merge KPR-501 "row 23: the merge restarts" KPR-501
sub sync-merge; expect 0 "row 23: the reviewed resolution is re-applied" "applied reviewed resolution head=$C"
sub sync-review --head "$C" --verdict clean; expect 0 "row 23: its round still counts" "exists round=1/3 verdict=clean"
sub sync-push --head "$C" --evidence "stub-regression on $C: exit 0"; expect 0 "row 23: pushed" "pushed head=$C"
tree_row 24 ready-to-land verify-and-record KPR-501 "row 23 done after the crash" KPR-501

# --- r1 finding 4: the sub-epic merges only where tree-step.sh names row 23 merge
ready clean
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" >/dev/null
tedit "iss['KPR-512']['state'] = 'started'"
tree_row 27 drive - KPR-501 "children in flight: an ordinary drive" KPR-501
sub sync-merge; expect 5 "children in flight: no merge of the root head" "tree-step.sh names row 27"
[[ "$(git -C "$WS" rev-parse HEAD)" == "$(origin epic/kpr-501)" ]] || th_fail "children in flight: merged"

# --- advisory 6: a canon-touching conflict in the sub-epic's root-head merge -------
ready conflict
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "conflict: stripped"
H1="$(origin epic/kpr-501)"
sub sync-merge; expect 0 "conflict: the root head conflicts" "conflict head=$H1 files=shared.txt"
printf 'resolved\n' >"$WS/shared.txt"; git -C "$WS" add shared.txt; git -C "$WS" -c core.editor=true commit -q --no-edit
RES="$(git -C "$WS" rev-parse HEAD)"
sub sync-hold --cause canon-conflict --classified-by reviewer --resolution "$RES" --evidence "shared.txt touches D3"
expect 0 "conflict: held on the root" "posted sync-hold on KPR-500 key=sync:${RH2:0:12}"
[[ "$(origin epic/kpr-501)" == "$H1" && "$(git -C "$WS" rev-parse HEAD)" == "$H1" ]] || th_fail "conflict: something was pushed or kept"
tree_row 23 merge-root-head held KPR-501 "conflict: row 23 never re-runs the resolver under its hold" KPR-501
[[ "$(work)" == pending-human && "$(tree_fact sync-hold)" == "sync:${RH2:0:12}" ]] || th_fail "conflict: held facts: $TREE_OUT"
sub sync-merge; expect 5 "conflict: the merge is refused under its hold" "waits on rule-coherence"
tree_row 11 none - - "conflict: the root waits on rule-coherence"
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head "$H1" --root-head "$RH2" --evidence x
expect 5 "conflict: no hand-back under the tree hold" "unresolved tree hold"
# approve: the recorded resolution is applied, reviewed, verified and pushed
tcomment KPR-500 "${D}10:00:00.000Z" "$(trec ruling key="sync:${RH2:0:12}" outcome=approve)"
tree_row 23 merge-root-head merge KPR-501 "approve: row 23 resumes" KPR-501
[[ "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-resolution)" == "$RES" && "$(tree_fact sync-main)" == "$RH2" ]] \
  || th_fail "approve facts: $TREE_OUT"
# final r2 N1: a recorded resolution git cannot read here is stale, never `none`
GONE="deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
swap() { tedit "
for c in iss['KPR-500']['comments']:
    c['body'] = c['body'].replace('$1', '$2')"; }
swap "$RES" "$GONE"
tree_row 23 merge-root-head merge KPR-501 "unreadable: row 23 resumes" KPR-501
[[ "$(tree_fact sync-resolution)" == none && "$(tree_fact sync-stale-resolution)" == "$GONE" ]] \
  || th_fail "unreadable: the resolution reads none, not stale: $TREE_OUT"
sub sync-merge --resolution "$GONE"; expect 5 "unreadable: never applied" "is not the approved ruling's recorded resolution"
swap "$GONE" "$RES"
sub sync-merge --resolution "$RES"; expect 0 "approve: applied" "applied resolution head=$RES"
sub sync-push --head "$RES" --evidence "stub-regression exit 0"; expect 0 "approve: the ruling covers its applied resolution" "pushed head=$RES"
tree_row 24 ready-to-land verify-and-record KPR-501 "approve: back to row 24" KPR-501
# redirect with no directed corrective: re-resolved, nothing filed
ready conflict
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" >/dev/null
sub sync-merge >/dev/null
sub sync-hold --cause canon-conflict --classified-by resolver --evidence "touches D3"; expect 0 "redirect: held"
tcomment KPR-500 "${D}10:00:00.000Z" "$(trec ruling key="sync:${RH2:0:12}" outcome="redirect:keep 501's side")"
tree_row 23 merge-root-head merge KPR-501 "redirect: row 23 re-resolves per the ruling" KPR-501
[[ "$(tree_fact sync-ruling)" == "redirect:keep 501's side" && "$(tree_fact sync-resolution)" == none ]] || th_fail "redirect facts: $TREE_OUT"
tree_run epic-tree.sh subepics KPR-500
[[ "$(wc -l <<<"$TREE_OUT" | tr -d ' ')" == 3 ]] || th_fail "redirect: a corrective sub-epic was filed: $TREE_OUT"
sub sync-merge; expect 0 "redirect: a fresh merge to re-resolve" "conflict head="

# --- r3 finding 1 (sub-epic): a crash between the hold's post and its cleanup ------
ready conflict
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" >/dev/null
H1="$(origin epic/kpr-501)"
sub sync-merge >/dev/null
printf 'reviewed before the hold\n' >"$WS/shared.txt"; git -C "$WS" add shared.txt; git -C "$WS" -c core.editor=true commit -q --no-edit
C="$(git -C "$WS" rev-parse HEAD)"
sub sync-review --head "$C" --verdict clean; expect 0 "r3 sub: a clean round" "recorded round=1/3 verdict=clean"
git -C "$TH_REPO" for-each-ref --format='%(refname) %(objectname)' refs/keepur/sync-review/ >"$TH_TMP/kept.refs"
[[ -s "$TH_TMP/kept.refs" ]] || th_fail "r3 sub: fixture: no round recorded"
sub sync-hold --cause judgment --resolution "$C" --evidence "regression: judgment failure"; expect 0 "r3 sub: held on the root"
while read -r n s; do git -C "$TH_REPO" update-ref "$n" "$s"; done <"$TH_TMP/kept.refs"   # the crash before the cleanup
tcomment KPR-500 "${D}10:00:00.000Z" "$(trec ruling key="sync:${RH2:0:12}" outcome=reject)"
tree_row 23 merge-root-head merge KPR-501 "r3 sub: the rejected merge restarts" KPR-501
sub sync-merge; expect 0 "r3 sub: re-resolved, never the pre-hold resolution" "conflict head=$H1"
git -C "$WS" merge --abort; git -C "$WS" reset -q --hard "$C"
sub sync-push --head "$C" --evidence ok; expect 5 "r3 sub: the pre-hold clean round never covers a push" "has no review coverage"
[[ "$(origin epic/kpr-501)" == "$H1" ]] || th_fail "r3 sub: the rejected resolution was pushed"

# --- r4 findings 1 and 2 (sub-epic): its hold on root head RH2, a reviewed head with a
# fix commit; the root advances under it (row 9's recovery, an H row); the hold and
# its ruling still bind the sub-epic: RH2's reviewed resolution first, then the newer head
ready conflict
tw strip-ready-to-land KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" >/dev/null
H1="$(origin epic/kpr-501)"
sub sync-merge; expect 0 "r4 sub: a conflict" "conflict head=$H1"
printf 'draft\n' >"$WS/shared.txt"; git -C "$WS" add shared.txt; git -C "$WS" -c core.editor=true commit -q --no-edit
MRG="$(git -C "$WS" rev-parse HEAD)"
sub sync-review --head "$MRG" --verdict findings; expect 0 "r4 sub: round 1" "verdict=findings"
printf 'reviewed\n' >"$WS/shared.txt"; git -C "$WS" commit -qam "resolution fix"
F="$(git -C "$WS" rev-parse HEAD)"
sub sync-review --head "$F" --verdict clean; expect 0 "r4 sub: round 2 clean" "verdict=clean"
sub sync-hold --cause canon-conflict --classified-by reviewer --resolution "$F" --evidence "shared.txt touches D3"
expect 0 "r4 sub: the reviewed head is held whole" "posted sync-hold on KPR-500 key=sync:${RH2:0:12}"
# the root's sync of a newer main was pushed, then crashed before its record: row 9,
# an H row, recovers it under the sub-epic's hold (a mechanical fix, pushed and recorded)
M2="$(tg_file main later.txt "main moves again")"
git -C "$TH_REPO" fetch -q origin; git -C "$WT" merge -q --no-edit "$M2"; git -C "$WT" push -q origin HEAD:epic/kpr-500 2>/dev/null
tree_row 9 record-sync regression KPR-500 "r4 sub: the root's unrecorded sync under the sub-epic's hold"
printf 'fix9\n' >"$WT/fix9.txt"; git -C "$WT" add fix9.txt; git -C "$WT" commit -q -m "row 9 mechanical fix"
RH3="$(git -C "$WT" rev-parse HEAD)"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M2" --head "$RH3" --evidence ok --review "r1 clean"
expect 0 "r4 sub: row 9's fix pushed under the unrelated hold" "pushed head=$RH3"
tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$M2" --head "$RH3" --evidence ok
expect 0 "r4 sub: row 9 recorded"
tree_row 23 merge-root-head held KPR-501 "r4 sub: the newer root head never runs past the held one" KPR-501
[[ "$(tree_fact sync-hold)" == "sync:${RH2:0:12}" ]] || th_fail "r4 sub: held facts: $TREE_OUT"
sub sync-merge --target "$RH3"; expect 5 "r4 sub: no merge of the newer root head under the hold" "waits on rule-coherence"
git -C "$WS" merge -q -s ours --no-edit "$RH3"; X="$(git -C "$WS" rev-parse HEAD)"
sub sync-review --target "$RH3" --head "$X" --verdict clean; expect 5 "r4 sub: no review round past the hold" "waits on rule-coherence"
sub sync-push --target "$RH3" --head "$X" --evidence ok --review r1; expect 5 "r4 sub: no push past the hold" "waits on rule-coherence"
sub sync-hold --target "$RH3" --cause judgment --evidence x; expect 5 "r4 sub: no second hold past the first" "carry out first"
git -C "$WS" reset -q --hard "$H1"
[[ "$(origin epic/kpr-501)" == "$H1" ]] || th_fail "r4 sub: something was pushed under the hold"
# approve: RH2's reviewed head is applied whole, then the newer root head is merged
tcomment KPR-500 "${D}23:00:00.000Z" "$(trec ruling key="sync:${RH2:0:12}" outcome=approve)"
tree_row 23 merge-root-head merge KPR-501 "r4 sub: approve carries out the held head first" KPR-501
[[ "$(tree_fact sync-main)" == "$RH2" && "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-resolution)" == "$F" ]] \
  || th_fail "r4 sub: the ruling on the held head was lost: $TREE_OUT"
sub sync-merge --target "$RH3"; expect 5 "r4 sub: the newer head waits on the ruled one" "is carried out first"
sub sync-merge --resolution "$MRG"; expect 5 "r4 sub: never the merge without its reviewed fix" "is not the approved ruling's recorded resolution"
sub sync-merge --resolution "$F"; expect 0 "r4 sub: the reviewed head applied whole" "applied resolution head=$F"
sub sync-push --head "$F" --evidence "stub-regression on $F: exit 0"; expect 0 "r4 sub: pushed under the ruling" "pushed head=$F"
tree_row 23 merge-root-head merge KPR-501 "r4 sub: then the newer root head" KPR-501
[[ "$(tree_fact sync-main)" == "$RH3" && "$(tree_fact sync-ruling)" == none ]] || th_fail "r4 sub: newer head facts: $TREE_OUT"
sub sync-merge --target "$RH3"; expect 0 "r4 sub: the newer head merges clean" "merged head="
H4="$(git -C "$WS" rev-parse HEAD)"
sub sync-push --target "$RH3" --head "$H4" --evidence "stub-regression on $H4: exit 0"; expect 0 "r4 sub: pushed" "pushed head=$H4"
[[ "$(git -C "$TH_REPO" show "$H4:shared.txt")" == reviewed ]] || th_fail "r4 sub: the reviewed fix was dropped"
tree_row 24 ready-to-land verify-and-record KPR-501 "r4 sub: done" KPR-501

echo "PASS test-tree-root-sync"
