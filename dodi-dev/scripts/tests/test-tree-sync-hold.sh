#!/usr/bin/env bash
# KPR-786 Task 3.2 — sync conflicts and failures route to a hold (KPR-774 § 8
# Conflict, Regression failure; § 4 Resolution; § 9 corrective sub-epic).
# tree-write.sh sync-hold aborts the sync and posts a `sync:` tree hold, and
# pushes nothing, whichever seat classified the canon touch and whatever the
# resolution; an exhausted review cap and a judgment failure post the same
# hold. The ruled hold drives the next sync through tree-step.sh's facts:
# approve applies the recorded resolution, reject and redirect re-resolve; a
# redirect files a corrective sub-epic ONLY when the ruling directs one
# (corrective-subepic, outlined from the ruling, before the RULING). D80: a
# hold on a SHA whose earlier hold was ruled gets a fresh key, so it never
# reads as resolved. Offline: fake Linear (tree-harness.sh), temporary git.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
OUTLINE="$(mktemp)"; trap 'tree_teardown; rm -f "$OUTLINE"' EXIT
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z; commits are dated 2026-10-05
D="2026-10-11T"
TAB=$'\t'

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
pushed() { git -C "$TH_REPO" fetch -q origin; git -C "$TH_REPO" rev-parse origin/epic/kpr-500; }
whead() { git -C "$WT" rev-parse HEAD; }
# conflicted : a program whose main and root both changed shared.txt; main moved
# (row 16 due); M is main's head, P0 the pushed root head, WT the root worktree.
conflicted() {
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_file epic/kpr-500 shared.txt "root side" >/dev/null
  M="$(tg_file main shared.txt "main side")"
  git -C "$TH_REPO" fetch -q origin
  git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-root" epic/kpr-500 2>/dev/null
  WT="$(cd "$TH_TMP/wt-root" && pwd -P)"; P0="$(pushed)"
  tclaim KPR-500 runR
}
merge() { tw sync-merge KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$@"; }
resolve() {  # resolve the conflict in the worktree and commit the merge; RES = the resolution commit
  printf '%s\n' "${1:-resolved}" >"$WT/shared.txt"; git -C "$WT" add shared.txt
  git -C "$WT" -c core.editor=true commit -q --no-edit; RES="$(whead)"
}
hold() { tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" "$@"; }
ruling() {  # <key> <outcome> <HH:MM>: the ruling session's last write
  tcomment KPR-500 "${D}$3:00.000Z" "$(trec ruling key="$1" outcome="$2")"
}
nothing_pushed() {
  [[ "$(pushed)" == "$P0" ]] || th_fail "$1: the sync was pushed"
  if [[ "$(whead)" != "$P0" ]] || ! git -C "$WT" diff --quiet HEAD || git -C "$WT" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    th_fail "$1: the worktree was not aborted to the pushed head"
  fi
}
K12() { printf 'sync:%s' "${M:0:12}"; }
# review <clean|findings> : one recorded conflict-review round of the worktree head
review() { tw sync-review KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$(whead)" --verdict "$1"; }
refix() { printf '%s\n' "$1" >"$WT/shared.txt"; git -C "$WT" commit -qam "resolution fix: $1"; }
rounds() { git -C "$TH_REPO" for-each-ref --format='%(refname)' refs/keepur/sync-review/ | wc -l | tr -d ' '; }

# --- a canon-touching conflict: held whichever seat classified it, whatever the resolution
for case in "resolver with" "reviewer with" "resolver without" "reviewer without"; do
  conflicted
  merge "$M"; expect 0 "$case: a conflict" "conflict head=$P0 files=shared.txt"
  read -r seat res <<<"$case"
  if [[ "$res" == with ]]; then resolve "both sides, the canon decision preserved"; extra=(--resolution "$RES"); else extra=(); fi
  hold --cause canon-conflict --classified-by "$seat" --evidence "region shared.txt touches D12" ${extra[@]+"${extra[@]}"}
  expect 0 "$case: the hold" "posted sync-hold on KPR-500 key=$(K12)"
  nothing_pushed "$case"
  tree_expect 0 "$(K12)${TAB}tree" "$case: an unresolved tree hold" epic-tree.sh holds KPR-500
  tree_row 11 none - - "$case: the root waits on rule-coherence"
  hold --cause canon-conflict --classified-by "$seat" --evidence again; expect 0 "$case: idempotent" "exists sync-hold on KPR-500 key=$(K12)"
  [[ "$(tcount KPR-500 '# Decision Register Entry')" == 1 ]] || th_fail "$case: the hold was re-posted"
  merge "$M"; expect 5 "$case: no sync under the hold" "blocks a sync"
done
body="$(python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print([c["body"] for i in st["issues"] if i["identifier"]=="KPR-500" for c in i["comments"] if c["body"].startswith("# Decision Register Entry")][0])' "$TH_STATE")"
[[ "$body" == *"Classified by: \`reviewer\`"* && "$body" == *"Resolution commit: \`none\`"* && "$body" == *"## Held Route"* ]] \
  || th_fail "hold body: $body"
hold --cause canon-conflict --evidence x; expect 2 "a canon-conflict hold names who classified it" "--classified-by"
hold --cause maybe --evidence x; expect 2 "the cause enum" "--cause"

# --- an exhausted cap and a judgment failure post the same hold --------------
for cause in cap-exhausted judgment; do
  conflicted
  merge "$M" >/dev/null; resolve
  if [[ "$cause" == cap-exhausted ]]; then
    review findings >/dev/null; refix r2; review findings >/dev/null; refix r3; review findings >/dev/null
  fi
  if [[ "$cause" == judgment ]]; then
    # the reviewed resolution was pushed? no: the regression failed on it, before any push
    printf 'broken\n' >"$WT/fix.txt"; git -C "$WT" add fix.txt; git -C "$WT" commit -q -m "attempted fix"
  fi
  hold --cause "$cause" --evidence "$cause evidence"
  expect 0 "$cause: the same hold" "posted sync-hold on KPR-500 key=$(K12)"
  nothing_pushed "$cause"
  tree_row 11 none - - "$cause: held"
done
# a pushed sync is never held for a conflict (row 9 holds only its rerun's judgment failure)
conflicted; merge "$M" >/dev/null; resolve; review clean >/dev/null
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$RES" --evidence ok
expect 0 "pushed"
hold --cause canon-conflict --classified-by reviewer --evidence late; expect 5 "a conflict hold after the push is refused" "only its regression rerun's judgment failure"

# --- the review cap is a durable counter in the script (r1 finding 5) ----------
conflicted
merge "$M" >/dev/null; resolve
hold --cause cap-exhausted --evidence "the caller's word"; expect 5 "cap: no rounds recorded" "needs 3 recorded review rounds"
review findings; expect 0 "cap: round 1" "recorded round=1/3 verdict=findings"
review findings; expect 0 "cap: a repeat converges by head" "exists round=1/3"
review clean; expect 5 "cap: one head, one verdict" "already recorded findings"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$(whead)" --evidence ok --review "r1"
expect 5 "cap: never pushed past a round of findings" "has no review coverage"
# crash: the merge is discarded (row 8) and redone; the count survives
tree_row 8 discard root-worktree KPR-500 "cap: the crash leaves an unpushed resolution"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "cap: discarded"
merge "$M" >/dev/null; resolve "second try"
review findings; expect 0 "cap: the count survived the discard" "recorded round=2/3"
hold --cause cap-exhausted --evidence x; expect 5 "cap: two rounds are not the cap" "recorded: r1 findings, r2 findings"
refix third; review findings; expect 0 "cap: the third round of findings" "recorded round=3/3 verdict=findings head=$(whead) cap-exhausted"
refix fourth; review findings; expect 5 "cap: no fourth round" "the review cap (3 rounds) is exhausted"
hold --cause cap-exhausted --evidence "3 rounds of findings"; expect 0 "cap: held at the cap" "posted sync-hold on KPR-500 key=$(K12)"
nothing_pushed "cap"
[[ "$(rounds)" == 0 ]] || th_fail "cap: the counter was not reset by the hold"
# a clean round closes the loop and the push resets the counter
conflicted
merge "$M" >/dev/null; resolve
review findings >/dev/null; refix better; review clean; expect 0 "cap: a clean round" "recorded round=2/3 verdict=clean"
refix extra; review findings; expect 5 "cap: closed clean" "already closed clean"
git -C "$WT" reset -q --hard HEAD^
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$(whead)" --evidence ok
expect 0 "cap: pushed after the clean round" "pushed head="
[[ "$(rounds)" == 0 ]] || th_fail "cap: the counter outlived the push"

# --- r2 finding 1: a crash after a clean round never strands the sync -----------
conflicted
merge "$M" >/dev/null; resolve
review findings >/dev/null; refix reviewed; C="$(whead)"
review clean; expect 0 "strand: a clean round" "recorded round=2/3 verdict=clean head=$C"
# crash before the push: row 8 discards the reviewed resolution
tree_row 8 discard root-worktree KPR-500 "strand: the crash leaves the reviewed resolution unpushed"
tw discard KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "strand: discarded"
tree_row 16 sync-backstop sync KPR-500 "strand: the sync restarts"
merge "$M"; expect 0 "strand: the reviewed resolution is re-applied, not re-resolved" "applied reviewed resolution head=$C"
review clean; expect 0 "strand: its clean round still counts" "exists round=2/3 verdict=clean head=$C"
[[ "$(rounds)" == 2 ]] || th_fail "strand: the cap was reset: $(rounds) rounds"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$C" --evidence "stub-regression on $C: exit 0"
expect 0 "strand: pushed after its regression" "pushed head=$C"

# --- r2 finding 2: coverage binds the exact resolution pushed -------------------
conflicted
merge "$M" >/dev/null; resolve "reviewed"; A="$RES"
review clean >/dev/null
# a different resolution against the older clean round: refused, --review or not
git -C "$WT" reset -q --hard "$P0"; git -C "$WT" merge -q "$M" >/dev/null 2>&1 || true
resolve "never reviewed"
[[ "$RES" != "$A" ]] || th_fail "fixture: the second resolution is the reviewed one"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$RES" --evidence ok --review "r1 clean"
expect 5 "exact: an older clean round never covers another resolution" "has no review coverage"
[[ "$(pushed)" == "$P0" ]] || th_fail "exact: the unreviewed resolution was pushed"
# a mechanical fix above the reviewed resolution needs --review, and only that
git -C "$WT" reset -q --hard "$A"
printf 'fix\n' >"$WT/fix.txt"; git -C "$WT" add fix.txt; git -C "$WT" commit -q -m "mechanical fix"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$(whead)" --evidence ok
expect 5 "exact: a fix above the reviewed resolution needs its round" "1 fix commit(s) above the reviewed $A"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$(whead)" --evidence ok --review "fix r1 clean"
expect 0 "exact: the reviewed resolution and its reviewed fix" "pushed head="

# --- approve: the next sync applies the recorded resolution -------------------
conflicted
merge "$M" >/dev/null; resolve "the reviewed resolution"
hold --cause canon-conflict --classified-by reviewer --resolution "$RES" --evidence "touches D12"; expect 0 "approve: held"
KEY="$(K12)"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title x --outline-file /dev/null
expect 2 "corrective: an empty outline" "is empty"
ruling "$KEY" approve 05:00
tg_file main later.txt "main moves on" >/dev/null   # the ruling holds for the SHA it ruled on
tree_row 16 sync-backstop sync KPR-500 "approve: the sync resumes"
[[ "$(tree_fact sync-main)" == "$M" && "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-ruling-key)" == "$KEY" \
   && "$(tree_fact sync-resolution)" == "$RES" ]] || th_fail "approve facts: $TREE_OUT"
merge "$M" --resolution "$P0"; expect 5 "approve: only the ruled resolution" "is not the approved ruling's recorded resolution"
merge "$M"; expect 5 "approve: the recorded resolution must be applied" "pass --resolution"
merge "$M" --resolution "$RES"; expect 0 "approve: the recorded resolution" "applied resolution head=$RES"
# the ruling is the applied resolution's authority: no review round, no --review
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$RES" --evidence "stub-regression exit 0"
expect 0 "approve: pushed after the regression" "pushed head=$RES"
[[ "$(rounds)" == 0 ]] || th_fail "approve: the approved marker outlived the push"
tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$M" --head "$RES" --evidence "stub-regression exit 0"
expect 0 "approve: recorded"
tree_row 19 start pickup KPR-501 "approve: the ruled sync is carried out"

# --- approve after the root moved: re-resolve under the same ruling (r1 finding 3)
conflicted
merge "$M" >/dev/null; resolve "the reviewed resolution"
hold --cause canon-conflict --classified-by reviewer --resolution "$RES" --evidence "touches D12"; expect 0 "moved: held"
KEY="$(K12)"
ruling "$KEY" approve 05:00
tg_file epic/kpr-500 hotfix.txt "the root moved" >/dev/null; P1="$(pushed)"
tree_row 16 sync-backstop sync KPR-500 "moved: the ruled sync is still owed"
[[ "$(tree_fact sync-main)" == "$M" && "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-ruling-key)" == "$KEY" \
   && "$(tree_fact sync-resolution)" == none && "$(tree_fact sync-stale-resolution)" == "$RES" ]] \
  || th_fail "moved: the evaluator still names a resolution that cannot apply: $TREE_OUT"
merge "$M" --resolution "$RES"; expect 5 "moved: the stale resolution is never applied" "is not the approved ruling's recorded resolution"
merge "$M"; expect 0 "moved: a fresh merge on the moved root re-resolves under the ruling" "conflict head=$P1"
resolve "re-resolved per the approve ruling"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$RES" --evidence ok --review "r1 clean; ruled approve"
expect 5 "moved: a re-resolution is reviewed in rounds, the ruling covers only its recorded resolution" "has no review coverage"
review clean >/dev/null
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$RES" --evidence ok
expect 0 "moved: pushed" "pushed head=$RES"
tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$M" --head "$RES" --evidence ok; expect 0 "moved: recorded"
tree_row 19 start pickup KPR-501 "moved: the ruling is carried out once"

# --- final r2 N1: an approved resolution git cannot read here (a fresh clone, a
# moved host, a dropped ref) is stale, never `none`: the seats classify afresh
conflicted
merge "$M" >/dev/null; resolve "the reviewed resolution"
hold --cause canon-conflict --classified-by reviewer --resolution "$RES" --evidence "touches D12"; expect 0 "unreadable: held"
GONE="deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
tedit "
for c in iss['KPR-500']['comments']:
    c['body'] = c['body'].replace('$RES', '$GONE')"
ruling "$(K12)" approve 05:00
tree_row 16 sync-backstop sync KPR-500 "unreadable: the ruled sync is owed"
[[ "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-resolution)" == none \
   && "$(tree_fact sync-stale-resolution)" == "$GONE" ]] || th_fail "unreadable: the resolution reads none, not stale: $TREE_OUT"
merge "$M" --resolution "$GONE"; expect 5 "unreadable: never applied" "is not the approved ruling's recorded resolution"
merge "$M"; expect 0 "unreadable: re-resolved, classified afresh" "conflict head=$P0"

# --- D80: a new hold on a SHA whose hold was ruled gets a fresh key ------------
conflicted
merge "$M" >/dev/null; resolve
hold --cause canon-conflict --classified-by resolver --resolution "$RES" --evidence one; expect 0 "D80: first hold"
ruling "$(K12)" approve 05:00
tree_expect 0 "" "D80: ruled" epic-tree.sh holds KPR-500
merge "$M" --resolution "$RES" >/dev/null
# the regression on the approved resolution fails with a judgment: the same SHA is held again
hold --cause judgment --evidence "regression: judgment failure on the approved resolution"
expect 0 "D80: a second hold on the same SHA" "posted sync-hold on KPR-500 key=sync:${M:0:13}"
nothing_pushed "D80"
tree_expect 0 "sync:${M:0:13}${TAB}tree" "D80: the new hold reads unresolved, never as the old ruling's" epic-tree.sh holds KPR-500
tree_row 11 none - - "D80: the root waits on the new hold"
tree_run epic-tree.sh holds KPR-500 --all
[[ "$TREE_OUT" == "$(K12)${TAB}tree${TAB}"*"${TAB}resolved${TAB}approve
sync:${M:0:13}${TAB}tree${TAB}"*"${TAB}unresolved${TAB}-" ]] || th_fail "D80: --all: $TREE_OUT"
ruling "sync:${M:0:13}" reject 06:00
tree_row 16 sync-backstop sync KPR-500 "D80: the newest ruling drives the sync"
[[ "$(tree_fact sync-ruling)" == reject && "$(tree_fact sync-ruling-key)" == "sync:${M:0:13}" && "$(tree_fact sync-resolution)" == none ]] \
  || th_fail "D80: reject facts: $TREE_OUT"
# a hand-posted hold keyed by the full SHA is never reused either
tcomment KPR-500 "${D}07:00:00.000Z" "$(trec hold key="sync:$M" scope=tree)"
ruling "sync:$M" reject 07:01
merge "$M" >/dev/null; resolve
hold --cause judgment --evidence three; expect 0 "D80: the next unused prefix" "key=sync:${M:0:14}"

# --- reject: the next sync re-resolves; no resolution is applied --------------
conflicted
merge "$M" >/dev/null; resolve
hold --cause canon-conflict --classified-by resolver --resolution "$RES" --evidence one; expect 0 "reject: held"
ruling "$(K12)" reject 05:00
tree_row 16 sync-backstop sync KPR-500 "reject: the sync re-runs"
[[ "$(tree_fact sync-ruling)" == reject && "$(tree_fact sync-resolution)" == "$RES" ]] || th_fail "reject facts: $TREE_OUT"
merge "$M"; expect 0 "reject: a fresh merge, re-resolved under the ruling" "conflict head=$P0"
# § 8 "whatever the resolution": the reject ruled on no new resolution, so a
# re-resolution a seat classifies as canon-touching holds again (fresh D80 key)
resolve "re-resolved under the reject"; review findings >/dev/null
hold --cause canon-conflict --classified-by reviewer --resolution "$RES" --evidence "re-resolution touches D12"
expect 0 "reject: a canon-touching re-resolution holds again" "posted sync-hold on KPR-500 key=sync:${M:0:13}"
nothing_pushed "reject: re-held"
tree_expect 0 "sync:${M:0:13}${TAB}tree" "reject: the new hold reads unresolved" epic-tree.sh holds KPR-500
tree_row 11 none - - "reject: the root waits on the new hold"

# --- redirect: a corrective sub-epic only when the ruling directs one ---------
conflicted
merge "$M" >/dev/null
hold --cause judgment --evidence "regression: judgment"; expect 0 "redirect: held"
KEY="$(K12)"
# the ruling directs no corrective: nothing is filed, the sync re-resolves per the ruling
ruling "$KEY" "redirect:keep main's retry semantics" 05:00
tree_row 16 sync-backstop sync KPR-500 "redirect without a corrective: the sync re-runs"
[[ "$(tree_fact sync-ruling)" == "redirect:keep main's retry semantics" ]] || th_fail "redirect facts: $TREE_OUT"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title x --outline-file "$OUTLINE"
expect 5 "redirect: a ruled hold files nothing" "already ruled"
[[ "$(tree_run epic-tree.sh subepics KPR-500; wc -l <<<"$TREE_OUT" | tr -d ' ')" == 3 ]] || th_fail "redirect: a sub-epic was filed"
# the ruling directs a corrective: filed before the RULING, outlined from it
conflicted
merge "$M" >/dev/null
hold --cause judgment --evidence "regression: judgment"; KEY="$(K12)"
printf 'Scope in: port the retry wrapper to main'"'"'s client.\nScope out: everything else.\n' >"$OUTLINE"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key landing:KPR-501:abcdef1 --title x --outline-file "$OUTLINE"
expect 5 "corrective: only a sync: or rootpr: redirect" "only those redirects"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key rootpr:abcdef1 --title x --outline-file "$OUTLINE"
expect 5 "corrective: no such hold" "no tree hold rootpr:abcdef1"
tw corrective-subepic KPR-501 --epic KPR-500 --run runR --key "$KEY" --title x --outline-file "$OUTLINE"
expect 5 "corrective: filed under the root by the root" "is a sub-epic, not a root"
tfault issueCreate noid
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title "Corrective: retry wrapper" --outline-file "$OUTLINE"
expect 2 "D69: an unconfirmed issueCreate" "issueCreate was not confirmed"
tedit "st['issues'] = [i for i in st['issues'] if i['identifier'] != 'KPR-522']"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title "Corrective: retry wrapper" --outline-file "$OUTLINE"
expect 0 "corrective: filed" "filed corrective-subepic KPR-522 for $KEY under KPR-500"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title "Corrective: retry wrapper" --outline-file "$OUTLINE"
expect 0 "corrective: idempotent by the hold key" "exists corrective-subepic KPR-522"
python3 - "$TH_STATE" "$KEY" <<'PY' || th_fail "corrective: its shape"
import json, sys
st = json.load(open(sys.argv[1]))
i = next(i for i in st["issues"] if i["identifier"] == "KPR-522")
assert i["parent"] == "KPR-500" and i["labels"] == ["epic"], i
assert "- Tree hold: `%s`" % sys.argv[2] in i["description"], i["description"]
assert "Scope in: port the retry wrapper to main's client." in i["description"], i["description"]
PY
tree_expect 0 "sub-epic" "corrective: a sub-epic of the root" epic-tree.sh kind KPR-522
ruling "$KEY" "redirect:file a corrective sub-epic for the retry wrapper" 05:00
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title again --outline-file "$OUTLINE"
expect 0 "corrective: a re-run ruling session after the RULING converges" "exists corrective-subepic KPR-522"
# a description that only quotes another key, or a prefix of it, is not the corrective
tedit "iss['KPR-503']['description'] = '- Tree hold: \`${KEY}0\`\\n- Tree hold: \`${KEY:0:15}\`\\nTree hold: \`$KEY\` is quoted mid-line here'"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title again --outline-file "$OUTLINE"
[[ "$(sed -n 's/.*exists corrective-subepic \(KPR-[0-9]*\).*/\1/p' <<<"$TREE_OUT")" == KPR-522 ]] || th_fail "corrective: matched a quote"

# --- r3 finding 1: a crash between the hold's post and its cleanup never lets a
# pre-hold artifact override the ruling (the posted hold opens a new review epoch)
keep_refs() { git -C "$TH_REPO" for-each-ref --format='%(refname) %(objectname)' refs/keepur/sync-review/ >"$TH_TMP/kept.refs"; }
put_refs() {  # the crash: the refs the hold's cleanup dropped are back
  local n s; while read -r n s; do git -C "$TH_REPO" update-ref "$n" "$s"; done <"$TH_TMP/kept.refs"
  [[ "$(rounds)" != 0 ]] || th_fail "fixture: no refs were kept"
}
for outcome in reject "redirect:keep main's side"; do
  conflicted
  merge "$M" >/dev/null; resolve "reviewed before the hold"; C="$RES"
  review clean >/dev/null
  keep_refs
  hold --cause judgment --resolution "$C" --evidence "regression: judgment failure"; expect 0 "r3 $outcome: held"
  put_refs
  ruling "$(K12)" "$outcome" 05:00
  tree_row 16 sync-backstop sync KPR-500 "r3 $outcome: the ruled sync"
  merge "$M"; expect 0 "r3 $outcome: re-resolved under the ruling, never the pre-hold resolution" "conflict head=$P0"
  git -C "$WT" merge --abort; git -C "$WT" reset -q --hard "$C"
  tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$C" --evidence ok
  expect 5 "r3 $outcome: the pre-hold clean round never covers a push" "has no review coverage"
  [[ "$(pushed)" == "$P0" ]] || th_fail "r3 $outcome: the pre-hold resolution was pushed"
done
# an approved resolution's marker from before a later hold covers nothing after it
conflicted
merge "$M" >/dev/null; resolve "the approved resolution"; A="$RES"
hold --cause canon-conflict --classified-by reviewer --resolution "$A" --evidence one; expect 0 "r3 approved: first hold"
ruling "$(K12)" approve 05:00
merge "$M" --resolution "$A"; expect 0 "r3 approved: applied" "applied resolution head=$A"
keep_refs
hold --cause judgment --resolution "$A" --evidence "regression on the approved resolution: judgment"
expect 0 "r3 approved: a second hold" "key=sync:${M:0:13}"
put_refs
ruling "sync:${M:0:13}" reject 06:00
merge "$M"; expect 0 "r3 approved: the reject re-resolves" "conflict head=$P0"
git -C "$WT" merge --abort; git -C "$WT" reset -q --hard "$A"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$A" --evidence ok
expect 5 "r3 approved: the earlier approval never covers a push after the rejecting hold" "has no review coverage"
[[ "$(pushed)" == "$P0" ]] || th_fail "r3 approved: the rejected resolution was pushed"
# the review cap restarts with the ruling, cleanup or not
conflicted
merge "$M" >/dev/null; resolve
review findings >/dev/null; refix r2; review findings >/dev/null; refix r3; review findings >/dev/null
keep_refs
hold --cause cap-exhausted --evidence "3 rounds of findings"; expect 0 "r3 cap: held"
put_refs
ruling "$(K12)" reject 05:00
merge "$M" >/dev/null; resolve "re-resolved under the ruling"
review findings; expect 0 "r3 cap: the ruled sync's rounds start over" "recorded round=1/3 verdict=findings"

# --- r4 finding 1: approve applies the whole reviewed head, a merge plus its review
# fix commit; r4 finding 2 (root side): main moving on never skips the ruled SHA
conflicted
merge "$M" >/dev/null; resolve "draft resolution"; MRG="$RES"
review findings >/dev/null; refix "the reviewed resolution"; F="$(whead)"
review clean; expect 0 "r4 fix: the fix commit's round closes clean" "recorded round=2/3 verdict=clean head=$F"
hold --cause canon-conflict --classified-by reviewer --resolution "$F" --evidence "touches D12"
expect 0 "r4 fix: held with the reviewed head" "posted sync-hold on KPR-500 key=$(K12)"
python3 - "$TH_STATE" "$F" <<'PYB' || th_fail "r4 fix: the hold records the reviewed head and its branch"
import json, sys
st = json.load(open(sys.argv[1]))
b = [c["body"] for i in st["issues"] if i["identifier"] == "KPR-500" for c in i["comments"] if "TREE_HOLD" in c["body"]][-1]
assert "- Resolution commit: `%s`" % sys.argv[2] in b and "- Branch: `epic/kpr-500`" in b, b
PYB
ruling "$(K12)" approve 05:00
M2="$(tg_file main later.txt "main moves on")"
tree_row 16 sync-backstop sync KPR-500 "r4 fix: the ruled sync of M is owed though main moved"
[[ "$(tree_fact sync-main)" == "$M" && "$(tree_fact sync-ruling)" == approve && "$(tree_fact sync-resolution)" == "$F" \
   && "$(tree_fact sync-stale-resolution)" == none ]] || th_fail "r4 fix: the reviewed head reads stale: $TREE_OUT"
merge "$M" --resolution "$MRG"; expect 5 "r4 fix: never the merge without its reviewed fix" "is not the approved ruling's recorded resolution"
merge "$M2"; expect 5 "r4 main moved: never the newer main before the ruled SHA" "is carried out first"
# a merge of the newer main made by hand is never reviewed or pushed past the ruled SHA
git -C "$WT" merge -q -s ours --no-edit "$M2"; X="$(whead)"
review clean; expect 5 "r4: a review round names the merge of its own target" "is not a resolution in flight"
tw sync-review KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M2" --head "$X" --verdict clean
expect 5 "r4 main moved: no review round of another target" "is carried out first"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M2" --head "$X" --evidence ok --review r1
expect 5 "r4 main moved: no push of another target" "is carried out first"
tw sync-hold KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M2" --cause judgment --evidence x
expect 5 "r4 main moved: no hold of another target" "carry out first"
[[ "$(pushed)" == "$P0" ]] || th_fail "r4 main moved: the newer main was pushed"
git -C "$WT" reset -q --hard "$P0"
merge "$M" --resolution "$F"; expect 0 "r4 fix: the reviewed head is applied whole" "applied resolution head=$F"
tw sync-push KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --target "$M" --head "$F" --evidence "stub-regression on $F: exit 0"
expect 0 "r4 fix: the ruling covers its reviewed head" "pushed head=$F"
tw main-sync KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" --main-sha "$M" --head "$F" --evidence ok; expect 0 "r4 fix: recorded"
[[ "$(git -C "$TH_REPO" show "$F:shared.txt")" == "the reviewed resolution" ]] || th_fail "r4 fix: the reviewed fix was dropped"
# the ruled SHA carried out, the newer main is an ordinary sync again
merge "$M2"; expect 5 "r4 main moved: no sync is due yet" "tree-step.sh names row 19"
# a hold's resolution that does not stand on the sync's merge is refused
conflicted
merge "$M" >/dev/null; resolve; git -C "$WT" reset -q --hard "$P0"
printf 'x\n' >"$WT/x.txt"; git -C "$WT" add x.txt; git -C "$WT" commit -q -m "not a resolution"
hold --cause canon-conflict --classified-by reviewer --resolution "$(whead)" --evidence x
expect 5 "r4 fix: a resolution off the sync's merge" "with only fix commits above it"

# --- D69 on the hold -----------------------------------------------------------
conflicted; merge "$M" >/dev/null
tfault commentCreate reject
hold --cause judgment --evidence x; expect 2 "D69: an unconfirmed hold" "commentCreate was not confirmed"
nothing_pushed "D69: aborted before the post"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "D69: the hold was written"
hold --cause judgment --evidence x; expect 0 "D69: the repeat posts it" "posted sync-hold"

echo "PASS test-tree-sync-hold"
