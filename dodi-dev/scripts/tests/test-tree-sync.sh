#!/usr/bin/env bash
# KPR-786 Task 3.1 — the root syncs main, verified (KPR-774 § 8 Successful
# sync, Interrupted sync, After every landing, Backstop; § Paths rows 8, 9,
# 13, 16). tree-write.sh's sync writes over temporary repositories with a
# moving main and a stubbed regression: a clean merge still runs the full
# regression before its push (no push without evidence for the exact head);
# `# Main Sync` is the last write and needs the pushed head; a crash before the
# push is row 8 (discard, then redo), a crash after it is row 9 (rerun the
# regression and record, never re-merge); a sync follows every landing before
# any start (row 13); a backstop sync leaves a running sub-epic untouched
# (row 16). Offline: fake Linear (tree-harness.sh), temporary git, a gh stub.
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
# tg_file <branch> <path> <content> : a commit writing <path> on <branch>, pushed; prints its sha.
tg_file() {
  git -C "$TH_WORK" fetch -q origin
  git -C "$TH_WORK" checkout -q -B "$1" "origin/$1"
  printf '%s\n' "$3" >"$TH_WORK/$2"
  git -C "$TH_WORK" add "$2"
  _tg commit -q -m "$1: $2"
  git -C "$TH_WORK" push -q origin "$1" 2>/dev/null
  git -C "$TH_WORK" rev-parse HEAD
}
prog() {  # a fresh program: the root branch with a commit, its worktree, the root driver's claim
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_file epic/kpr-500 root.txt "root spec" >/dev/null
  git -C "$TH_REPO" fetch -q origin
  git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-root" epic/kpr-500 2>/dev/null
  WT="$(cd "$TH_TMP/wt-root" && pwd -P)"
  tclaim KPR-500 runR
}
whead() { git -C "$WT" rev-parse HEAD; }
pushed() { git -C "$TH_REPO" fetch -q origin; git -C "$TH_REPO" rev-parse origin/epic/kpr-500; }
# regress <head> : the stubbed full regression (verify per test group) on <head>;
# REGRESSION_FAIL=1 makes it fail. Prints its evidence line.
regress() {
  [[ "$(whead)" == "$1" ]] || th_fail "regress: the worktree is not at $1"
  [[ -z "${REGRESSION_FAIL:-}" ]] || return 1
  echo "stub-regression on $1: exit 0"
}
merge() { tw sync-merge KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$1"; }
push() {  # <target> <head> <evidence> [--review <text>]
  local t="$1" h="$2" e="$3"; shift 3
  tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$t" --head "$h" --evidence "$e" "$@"
}
record() { tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$1" --head "$2" --evidence "$3"; }

# --- the fence and the pair ---------------------------------------------------
prog; M="$(tg_file main main.txt "main moves")"
tedit "iss['KPR-500']['comments'] = []"
merge "$M"; expect 5 "fence: no claim" "does not pass the fence"
tclaim KPR-500 runR
tw sync-merge KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M"
expect 5 "pair: the main sync is the root's own" "--epic must be KPR-501"
tclaim KPR-1 runR
tw sync-merge KPR-1 --epic KPR-1 --run runR --repo "$TH_REPO" --target "$M"
expect 5 "pair: a flat epic has no tree sync" "only a root or a sub-epic syncs"
tw sync-merge KPR-500 --epic KPR-500 --run runR --target "$M"; expect 2 "usage: --repo is required" "--repo is required"
merge "$(git -C "$TH_REPO" rev-parse origin/epic/kpr-500)"; expect 5 "a target off main is refused" "is not on origin/main"
[[ "$(git -C "$TH_REPO" rev-list --count origin/main..origin/epic/kpr-500)" == 1 && "$(tmutations)" == 0 ]] || th_fail "refusals wrote something"

# --- row 16: a backstop sync, end to end; crash before the push (row 8) -------
prog; M="$(tg_file main main.txt "main moves")"
tree_row 16 sync-backstop sync KPR-500 "row 16: main moved, the last sync older than 2 days"
[[ "$(tree_fact sync-main)" == "$M" && "$(tree_fact workdir)" == "$WT" ]] || th_fail "row 16 facts: $TREE_OUT"
P0="$(pushed)"
merge "$M"; expect 0 "sync-merge: clean" "merged head="
H="$(whead)"
[[ "$(git -C "$WT" rev-parse HEAD^1) $(git -C "$WT" rev-parse HEAD^2)" == "$P0 $M" ]] || th_fail "sync-merge: not a --no-ff merge of main"
record "$M" "$H" "x"; expect 5 "order: the record before the push" "the push comes before the record"
# crash here: an unpushed merge commit is row 8; the discard drops it, the sync restarts
tree_row 8 discard root-worktree KPR-500 "row 8: the unpushed sync merge"
tw discard KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"
expect 0 "discard: a sub-epic with no worktree has nothing to discard" "exists nothing to discard: KPR-501 has no worktree"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "discard: row 8" "discarded 2 unpushed commit(s) in $WT"
[[ "$(whead)" == "$P0" ]] || th_fail "discard: the worktree is not back at the pushed head"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "discard: idempotent" "exists nothing to discard"
tree_row 16 sync-backstop sync KPR-500 "row 8 discarded: the sync restarts at its first step"
merge "$M"; expect 0 "sync-merge again" "merged head="
H="$(whead)"
# a clean merge still runs the full regression before its push: no push without evidence for this head
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$H"
expect 2 "push: the regression evidence is required, a clean merge included" "--evidence is required"
push "$M" "$P0" "stub-regression on an older head"
expect 5 "push: the evidence must name the worktree head" "is not --head"
[[ "$(pushed)" == "$P0" ]] || th_fail "push: something was pushed before the regression"
if REGRESSION_FAIL=1 regress "$H" >/dev/null; then th_fail "the stub regression should fail"; fi
EV="$(regress "$H")"
push "$M" "$H" "$EV"; expect 0 "push: a clean merge with its regression" "pushed head=$H"
[[ "$(pushed)" == "$H" ]] || th_fail "push: origin is not at the sync head"
push "$M" "$H" "$EV"; expect 0 "push: idempotent" "exists pushed"
# crash here: pushed, no record — row 9 reruns the regression and records, never re-merging
tree_row 9 record-sync regression KPR-500 "row 9: a pushed sync with no record"
[[ "$(tree_fact sync-merge-base)" == "$M" && "$(tree_fact root-head)" == "$H" && "$(tree_fact workdir)" == "$WT" ]] || th_fail "row 9 facts: $TREE_OUT"
merge "$M"; expect 5 "row 9: sync-merge is not row 9's step (never re-merge)" "tree-step.sh names row 9 regression"
[[ "$(whead)" == "$H" ]] || th_fail "row 9: re-merged"
record "$P0" "$H" "$EV"; expect 5 "record: the Main SHA must be the merge-base" "is not the merge-base"
tfault commentCreate reject
record "$M" "$H" "$(regress "$H")"; expect 2 "D69: an unconfirmed record" "commentCreate was not confirmed"
[[ "$(tcount KPR-500 '# Main Sync')" == 0 ]] || th_fail "D69: the record was written"
record "$M" "$H" "$(regress "$H")"; expect 0 "record: last write" "posted main-sync on KPR-500"
record "$M" "$H" "$(regress "$H")"; expect 0 "record: idempotent by (Main SHA, Root head)" "exists main-sync"
[[ "$(tcount KPR-500 '# Main Sync')" == 1 ]] || th_fail "record: re-posted"
tree_row 19 start pickup KPR-501 "a recorded sync: back to row 19"

# --- an interrupted conflict merge is row 8 (the root's sole writer discards it)
prog
tg_file main shared.txt "main side" >/dev/null; M="$(tg_head main)"
tg_file epic/kpr-500 shared.txt "root side" >/dev/null; P0="$(pushed)"
git -C "$WT" pull -q --ff-only origin epic/kpr-500 2>/dev/null
merge "$M"; expect 0 "sync-merge: a conflict is left for the resolver" "conflict head=$P0 files=shared.txt"
tree_row 8 discard root-worktree KPR-500 "row 8: a merge in progress"
[[ "$(tree_fact dirty)" == yes && "$(tree_fact unpushed)" == 0 ]] || th_fail "row 8 dirty facts: $TREE_OUT"
merge "$M"; expect 5 "sync-merge: refused over an interrupted merge" "row 8 discards it first"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "discard: the interrupted merge" "an interrupted merge"
git -C "$WT" rev-parse -q --verify MERGE_HEAD >/dev/null && th_fail "discard: the merge is still in progress"
tree_row 16 sync-backstop sync KPR-500 "discarded: the sync restarts"
# KPR-801 § 7 (D141): untracked non-ignored files outside .keepur/ in the root
# worktree are row 8's; discard removes them, keeping .keepur/ and ignored files.
mkdir -p "$WT/.keepur" "$WT/d"; printf 'x\n' >"$WT/.keepur/keep.json"
tree_row 16 sync-backstop sync KPR-500 "D141: an untracked file only inside .keepur/ is not row 8"
printf '*.ign\n' >>"$(git -C "$WT" rev-parse --git-common-dir)/info/exclude"; printf 'x\n' >"$WT/scratch.ign"
printf 'x\n' >"$WT/debris.txt"; printf 'x\n' >"$WT/d/nested.txt"
tree_row 8 discard root-worktree KPR-500 "D141: untracked debris in the root worktree"
[[ "$(tree_fact dirty)" == yes && "$(tree_fact unpushed)" == 0 ]] || th_fail "D141 row 8 facts: $TREE_OUT"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "D141: discard removes the debris" "new files"
[[ ! -e "$WT/debris.txt" && ! -e "$WT/d/nested.txt" ]] || th_fail "D141: the untracked debris survived the discard"
[[ -f "$WT/.keepur/keep.json" && -f "$WT/scratch.ign" ]] || th_fail "D141: discard removed .keepur/ or an ignored file"
tree_row 16 sync-backstop sync KPR-500 "D141: discarded, the sync restarts"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "D141: nothing left to discard" "exists nothing to discard"
# a resolved conflict (and a mechanical fix commit) needs its review round before the push
merge "$M" >/dev/null
printf 'resolved\n' >"$WT/shared.txt"; git -C "$WT" add shared.txt
git -C "$WT" -c core.editor=true commit -q --no-edit
H="$(whead)"
push "$M" "$H" "$(regress "$H")"; expect 5 "push: a conflict resolution without its review" "has no review coverage"
# r2 finding 2: --review never stands in for the recorded conflict-review rounds
push "$M" "$H" "$(regress "$H")" --review "conflict review r1 clean"; expect 5 "push: --review is no conflict review" "has no review coverage"
tw sync-review KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$H" --verdict clean
expect 0 "review: a recorded clean round of this resolution" "recorded round=1/3 verdict=clean head=$H"
push "$M" "$H" "$(regress "$H")"; expect 0 "push: the recorded clean round covers this exact head" "pushed head=$H"
prog; M="$(tg_file main main.txt "main moves")"
merge "$M" >/dev/null
printf 'fix\n' >"$WT/fix.txt"; git -C "$WT" add fix.txt; git -C "$WT" commit -q -m "mechanical fix"
H="$(whead)"
push "$M" "$H" "stub-regression on the merge before the fix"; expect 5 "push: a fix commit without its review" "needs its one Capable review"
push "$M" "$(git -C "$WT" rev-parse HEAD^)" "x" --review r1; expect 5 "push: the rerun must name the fixed head" "is not --head"
push "$M" "$H" "$(regress "$H")" --review "fix review r1 clean"; expect 0 "push: the fix reviewed and rerun" "pushed head=$H"

# --- a tree hold blocks the sync --------------------------------------------
prog; M="$(tg_file main main.txt "main moves")"
tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=rootpr:abcdef1 scope=tree)"
merge "$M"; expect 5 "hold: a tree hold blocks the sync" "blocks a sync"

# --- row 13: a sync follows every landing, before any start ------------------
# landed: a landing merged on origin; the root worktree is left behind its pushed head
landed() {
  prog
  L="$(tg_file epic/kpr-500 landed.txt "501 landed")"
  tlabel KPR-501 epic-signed-off landed-in-parent; tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent
  tcomment KPR-500 "${D}06:00:00.000Z" "$(trec landed sub=KPR-501 sha="$L" deps=none)"
}
landed
tree_row 13 sync-main sync KPR-500 "row 13: the landing has no later sync, though 502 could start"
M="$(tree_fact sync-main)"
[[ "$M" == "$(tg_head main)" ]] || th_fail "row 13: sync-main: $TREE_OUT"
H="$(pushed)"
[[ "$(whead)" != "$H" ]] || th_fail "fixture: the worktree should be behind the landing"
tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$M" --head "$(whead)" --evidence x
expect 5 "record: only the pushed head" "the push comes before the record"
merge "$M"; expect 0 "row 13: main unmoved, nothing to merge (the worktree caught up first)" "up-to-date head=$H"
[[ "$(whead)" == "$H" ]] || th_fail "row 13: the worktree did not catch up with its pushed head"
EV="$(regress "$H")"
push "$M" "$H" "$EV"; expect 0 "row 13: nothing to push" "exists pushed"
record "$M" "$H" "$EV"; expect 0 "row 13: the regression still runs and the sync records" "posted main-sync"
tree_row 19 start pickup KPR-502 "row 13 done: the landed blocker unblocks 502"
record "$M" "$H" "$EV"; expect 0 "record: idempotent after the row moved on" "exists main-sync"

# --- row 13 up to date: a judgment failure holds, though nothing was merged (r1 finding 2)
landed
tree_row 13 sync-main sync KPR-500 "judgment: row 13"
M="$(tree_fact sync-main)"
merge "$M"; expect 0 "judgment: nothing to merge" "up-to-date head="
H="$(pushed)"
if REGRESSION_FAIL=1 regress "$H" >/dev/null; then th_fail "the stub regression should fail"; fi
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause judgment --evidence "regression: judgment failure"
expect 0 "judgment: an up-to-date sync is held, not mistaken for a pushed one" "posted sync-hold on KPR-500 key=sync:${M:0:12}"
[[ "$(pushed)" == "$H" && "$(whead)" == "$H" ]] || th_fail "judgment: something moved"
tree_row 11 none - - "judgment: the root waits on rule-coherence"
tcomment KPR-500 "${D}07:00:00.000Z" "$(trec ruling key="sync:${M:0:12}" outcome=approve)"
tree_row 13 sync-main sync KPR-500 "judgment: the ruled sync is carried out by row 13"
[[ "$(tree_fact sync-main)" == "$M" && "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-ruling-key)" == "sync:${M:0:12}" \
   && "$(tree_fact sync-resolution)" == none ]] || th_fail "judgment: the ruling context is lost: $TREE_OUT"
merge "$M"; expect 0 "judgment: re-run under the ruling" "up-to-date head=$H"
record "$M" "$H" "$(regress "$H")"; expect 0 "judgment: recorded" "posted main-sync"
tree_row 19 start pickup KPR-502 "judgment: carried out, the ruling is spent"
# --- row 9: the rerun of a pushed, unrecorded sync fails (fill pending operator confirmation)
prog; M="$(tg_file main main.txt "main moves")"
merge "$M" >/dev/null; H="$(whead)"; push "$M" "$H" "$(regress "$H")" >/dev/null
tree_row 9 record-sync regression KPR-500 "row 9: pushed, unrecorded"
# a mechanical failure: a local fix commit, its one Capable review round, a rerun, then push and record
printf 'fix\n' >"$WT/fix9.txt"; git -C "$WT" add fix9.txt; git -C "$WT" commit -q -m "row 9 mechanical fix"
F="$(whead)"
push "$M" "$F" "$(regress "$F")"; expect 5 "row 9: the fix needs its review round" "needs its one Capable review"
push "$M" "$F" "$(regress "$F")" --review "fix review r1 clean"; expect 0 "row 9: the reviewed, rerun fix is pushed" "pushed head=$F"
tree_row 9 record-sync regression KPR-500 "row 9: the fixed head still needs its record"
[[ "$(tree_fact root-head)" == "$F" && "$(tree_fact sync-merge-base)" == "$M" && "$(tree_fact sync-ruling)" == none ]] || th_fail "row 9 fix facts: $TREE_OUT"
record "$M" "$F" "$(regress "$F")"; expect 0 "row 9: the fixed head recorded" "posted main-sync"
tree_row 19 start pickup KPR-501 "row 9 fixed: recorded"
# a judgment failure: the `sync:` hold, nothing further pushed, no # Main Sync; row 9 then waits, held
prog; M="$(tg_file main main.txt "main moves")"
merge "$M" >/dev/null; H="$(whead)"; push "$M" "$H" "$(regress "$H")" >/dev/null
tree_row 9 record-sync regression KPR-500 "row 9 judgment: pushed, unrecorded"
if REGRESSION_FAIL=1 regress "$H" >/dev/null; then th_fail "the stub regression should fail"; fi
printf 'try\n' >"$WT/try.txt"; git -C "$WT" add try.txt; git -C "$WT" commit -q -m "an attempted fix"
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause canon-conflict --classified-by reviewer --evidence x
expect 5 "row 9: only a judgment failure is held" "only its regression rerun's judgment failure"
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause judgment --evidence "rerun: judgment failure"
expect 0 "row 9: the judgment failure is held" "posted sync-hold on KPR-500 key=sync:${M:0:12}"
[[ "$(pushed)" == "$H" && "$(whead)" == "$H" && "$(tcount KPR-500 '# Main Sync')" == 0 ]] || th_fail "row 9 held: pushed, kept or recorded something"
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause judgment --evidence again
expect 0 "row 9: the hold is idempotent" "exists sync-hold on KPR-500 key=sync:${M:0:12}"
tree_row 9 record-sync held KPR-500 "row 9: held, never a rerun loop"
[[ "$(tree_fact sync-hold)" == "sync:${M:0:12}" && "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "row 9 held facts: $TREE_OUT"
record "$M" "$H" "x"; expect 5 "row 9: no record while held" "not the record of this sync"
tcomment KPR-500 "${D}07:00:00.000Z" "$(trec ruling key="sync:${M:0:12}" outcome="redirect:accept the new timeout")"
tree_row 9 record-sync regression KPR-500 "row 9: ruled, the rerun carries the ruling"
[[ "$(tree_fact sync-ruling)" == "redirect:accept the new timeout" && "$(tree_fact sync-ruling-key)" == "sync:${M:0:12}" ]] || th_fail "row 9 ruling facts: $TREE_OUT"
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause judgment --evidence "fails again"
expect 0 "row 9: a second judgment failure gets a fresh key (D80)" "key=sync:${M:0:13}"
tree_row 9 record-sync held KPR-500 "row 9: held again"
tcomment KPR-500 "${D}08:00:00.000Z" "$(trec ruling key="sync:${M:0:13}" outcome=approve)"
record "$M" "$H" "$(regress "$H")"; expect 0 "row 9: recorded under the ruling" "posted main-sync"
tree_row 19 start pickup KPR-501 "row 9: carried out"

# --- r3 finding 2: an unrelated tree hold never blocks row 9's recovery, only a new sync
prog; M="$(tg_file main main.txt "main moves")"
merge "$M" >/dev/null; H="$(whead)"; push "$M" "$H" "$(regress "$H")" >/dev/null
tcomment KPR-500 "${D}05:00:00.000Z" "$(trec hold key=rootpr:abcdef1 scope=tree)"
tree_row 9 record-sync regression KPR-500 "r3: row 9 is eligible under the unrelated hold (an H row)"
printf 'fix\n' >"$WT/fix9.txt"; git -C "$WT" add fix9.txt; git -C "$WT" commit -q -m "row 9 mechanical fix"
F="$(whead)"
tree_row 8 discard root-worktree KPR-500 "r3: the unpushed fix sits over the pushed sync"
[[ "$(tree_fact sync-unrecorded)" == "$M" && "$(tree_fact root-head)" == "$H" ]] || th_fail "r3: row 8 sync-unrecorded facts: $TREE_OUT"
push "$M" "$F" "$(regress "$F")" --review "fix review r1 clean"
expect 0 "r3: row 9's reviewed fix is pushed under the unrelated hold" "pushed head=$F"
record "$M" "$F" "$(regress "$F")"; expect 0 "r3: and recorded" "posted main-sync"
tree_row 11 none - - "r3: then the root waits on the unrelated hold"
# a new sync is still refused under it, at its push as at its merge
M2="$(tg_file main main2.txt "main moves again")"
git -C "$TH_REPO" fetch -q origin; git -C "$WT" merge -q --no-ff --no-edit "$M2"
push "$M2" "$(whead)" "$(regress "$(whead)")"; expect 5 "r3: a new sync's push under the unrelated hold" "blocks a sync"
[[ "$(pushed)" == "$F" ]] || th_fail "r3: a new sync was pushed under the unrelated hold"
# row 8 over a commit that is not row 9's recovery names no unrecorded sync
tree_row 8 discard root-worktree KPR-500 "r3: an unpushed merge of main"
[[ "$(tree_fact sync-unrecorded)" == none ]] || th_fail "r3: row 8 names a recorded sync as unrecorded: $TREE_OUT"
# row 9's own judgment hold still refuses its push, unrelated hold or not
prog; M="$(tg_file main main.txt "main moves")"
merge "$M" >/dev/null; H="$(whead)"; push "$M" "$H" "$(regress "$H")" >/dev/null
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause judgment --evidence "rerun: judgment"
expect 0 "r3: row 9 held" "posted sync-hold"
printf 'fix\n' >"$WT/fix9.txt"; git -C "$WT" add fix9.txt; git -C "$WT" commit -q -m "a fix while held"
push "$M" "$(whead)" "$(regress "$(whead)")" --review "r1 clean"; expect 5 "r3: its own hold refuses the push" "holds this sync"
[[ "$(pushed)" == "$H" ]] || th_fail "r3: pushed under its own hold"

# --- order-refusing (§ 11, D88): a sync starts only where tree-step.sh names it (r1 finding 4)
prog; M="$(tg_file main main.txt "main moves")"
tlabel KPR-500 coherence-pending
tree_row 21 none coherence-pending KPR-500 "coherence-blocked: no sync (row 21)"
merge "$M"; expect 5 "row 21: sync-merge refused" "tree-step.sh names row 21 coherence-pending"
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --cause judgment --evidence x
expect 5 "row 21: no hold for a sync never started" "tree-step.sh names row 21"
[[ "$(whead)" == "$(pushed)" && "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "row 21: something was written"
tunlabel KPR-500 coherence-pending
M0="$(git -C "$TH_REPO" rev-parse "$M^")"
merge "$M0"; expect 5 "a target other than fact.sync-main" "not this sync of ${M0:0:12}"
merge "$M"; expect 0 "row 16: eligible again" "merged head="
# main-sync records only the sync tree-step.sh names
prog
tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$(tg_head main)" --head "$(pushed)" --evidence x
expect 5 "record: no sync is due (row 19)" "tree-step.sh names row 19"

# --- row 16 under a running sub-epic: the sub-epic is never touched ----------
prog
tlabel KPR-501 epic-signed-off
tg_branch epic/kpr-501 epic/kpr-500; S="$(tg_file epic/kpr-501 sub.txt "501 work")"
git -C "$TH_REPO" fetch -q origin
git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-501" epic/kpr-501 2>/dev/null
printf 'wip\n' >"$TH_TMP/wt-501/wip.txt"; git -C "$TH_TMP/wt-501" add wip.txt
git -C "$TH_TMP/wt-501" commit -q -m "501 unpushed work"
S2="$(git -C "$TH_TMP/wt-501" rev-parse HEAD)"; LBL="$(tlabels KPR-501)"
M="$(tg_file main main.txt "main moves")"
tree_row 16 sync-backstop sync KPR-500 "row 16: a due sync while 501 runs"
tw discard KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"
expect 5 "row 16: the root never discards a running sub-epic's work" "not this discard of KPR-501"
merge "$M" >/dev/null; H="$(whead)"
push "$M" "$H" "$(regress "$H")"; expect 0 "row 16: pushed"
record "$M" "$H" "$(regress "$H")"; expect 0 "row 16: recorded"
[[ "$(git -C "$TH_REPO" rev-parse origin/epic/kpr-501)" == "$S" && "$(git -C "$TH_TMP/wt-501" rev-parse HEAD)" == "$S2" \
   && "$(tlabels KPR-501)" == "$LBL" ]] || th_fail "row 16: the running sub-epic was touched"
tree_row 18 none - KPR-501 "row 16 done: the root has no work while 501 runs"

echo "PASS test-tree-sync"
