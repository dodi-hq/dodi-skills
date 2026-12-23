#!/usr/bin/env bash
# KPR-789 Task 6.2 — reconcile walks the tree (KPR-774 § 10): tree-step.sh
# lifecycle names the root and every descendant for Merged, then Deployed —
# never a cancelled sub-epic or anything under it (KPR-788 note 3) — and each
# landed sub-epic's retained branch for cleanup after the deploy; tree-step.sh
# digest lists every unresolved tree hold, and the two stuck states that park
# the root at row 21 with no tool to recover them (KPR-788 note 2e3a4c5c): a
# resolved reval: hold whose outcome is not exactly approve or
# redirect:<scope> while its dependent is not cancelled, and a cancelled
# sub-epic so ruled with no `# Sub-Epic Cancelled`, each with the operator's
# manual recovery. A landed-in-parent issue is never stale (watchdog-scan.sh).
# Both reads write nothing. Offline: fake Linear (tree-harness.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200
D="2026-10-11T"
ts() { tree_run tree-step.sh "$@"; [[ "$TREE_RC" == 0 ]] || th_fail "tree-step.sh $*: exit $TREE_RC: $TREE_OUT"; }
dg() { tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"; [[ "$TREE_RC" == 0 ]] || th_fail "digest: exit $TREE_RC: $TREE_OUT"; }
# gsetup : the program fixture over a temporary origin holding the root branch.
gsetup() { tree_teardown; tree_setup program; tree_git; tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null; }
col() { awk -F'\t' -v c="$1" '{print $c}' <<<"$TREE_OUT" | tr '\n' ' '; }

# --- lifecycle: the descendant walk ---------------------------------------------
tree_setup program
tedit "iss['KPR-503']['state'] = 'canceled'"
tlabel KPR-501 epic-signed-off landed-in-parent; tlabel KPR-502 epic-signed-off landed-in-parent
for i in 511 512 521; do tlabel "KPR-$i" landed-in-parent; done
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec landed sub=KPR-501 sha=aaaa1111aaaa attempt=a1 deps=none)"
tcomment KPR-500 "${D}02:00:00.000Z" "$(trec landed sub=KPR-502 sha=bbbb2222bbbb attempt=a2 deps=none)"
# A ticket under the cancelled sub-epic: never moved.
tedit "st['issues'].append({'identifier': 'KPR-531', 'parent': 'KPR-503', 'labels': [], 'state': 'backlog'})"
before="$(tmutations)"
ts lifecycle KPR-500
[[ "$(grep '^issue' <<<"$TREE_OUT" | cut -f2 | tr '\n' ' ')" == "KPR-500 KPR-501 KPR-502 KPR-511 KPR-512 KPR-521 " ]] \
  || th_fail "lifecycle: the root then every non-cancelled descendant: $TREE_OUT"
grep -q $'^branch\tepic/kpr-501\tepic/kpr-500\taaaa1111aaaa$' <<<"$TREE_OUT" || th_fail "lifecycle: 501's retained branch: $TREE_OUT"
grep -q $'^branch\tepic/kpr-502\tepic/kpr-500\tbbbb2222bbbb$' <<<"$TREE_OUT" || th_fail "lifecycle: 502's retained branch: $TREE_OUT"
grep -q 'KPR-503\|KPR-531\|kpr-503' <<<"$TREE_OUT" && th_fail "lifecycle: a cancelled sub-epic and its children never move: $TREE_OUT"
[[ "$(tmutations)" == "${before:-0}" ]] || th_fail "lifecycle writes nothing"
tree_run tree-step.sh lifecycle KPR-1
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"not a root"* ]] || th_fail "lifecycle: a flat epic keeps today's walk: $TREE_RC $TREE_OUT"
tree_run tree-step.sh lifecycle KPR-501
[[ "$TREE_RC" == 2 ]] || th_fail "lifecycle: a sub-epic is not a root: $TREE_RC $TREE_OUT"

# --- a landed-in-parent issue is never stale or lacking progress ----------------
tree_run watchdog-scan.sh KPR-501
[[ "$TREE_RC" == 0 ]] && grep -q $'^CHILD\tKPR-511\t.*\tlast_progress=landed-in-parent\t' <<<"$TREE_OUT" \
  || th_fail "watchdog: a landed ticket never lacks progress: exit $TREE_RC: $TREE_OUT"
tree_teardown

# --- the lifecycle flow (Testing Contract: a merged root PR moves every
# descendant to Merged, then Deployed, then cleans retained branches) ----------
# Reconcile's consumer is prose (reconcile-tickets/SKILL.md, pinned by
# test-tree-doctrine.sh: Merged, then Deployed, then deploy-confirmed cleanup,
# retained branches first). Here its script seams run in that order over a real
# program: 501 and 502 landed by visible merges into epic/kpr-500, 503
# cancelled with an unlanded branch, the root PR merged into main.
program_merged() {
  gsetup
  tg_branch epic/kpr-501 epic/kpr-500; tg_commit epic/kpr-501 "501" >/dev/null
  M1="$(tg_merge epic/kpr-500 epic/kpr-501)"
  tg_branch epic/kpr-502 epic/kpr-500; tg_commit epic/kpr-502 "502" >/dev/null
  M2="$(tg_merge epic/kpr-500 epic/kpr-502)"
  tg_branch epic/kpr-503 epic/kpr-500; tg_commit epic/kpr-503 "503, cancelled before landing" >/dev/null
  tedit "iss['KPR-503']['state'] = 'canceled'"
  tedit "st['issues'].append({'identifier': 'KPR-531', 'parent': 'KPR-503', 'labels': [], 'state': 'backlog'})"
  tlabel KPR-501 epic-signed-off landed-in-parent; tlabel KPR-502 epic-signed-off landed-in-parent
  for i in 511 512 521; do tlabel "KPR-$i" landed-in-parent; done
  tcomment KPR-500 "${D}01:00:00.000Z" "$(trec landed sub=KPR-501 sha="$M1" attempt=a1 deps=none)"
  tcomment KPR-500 "${D}02:00:00.000Z" "$(trec landed sub=KPR-502 sha="$M2" attempt=a2 deps=none)"
  tg_merge main epic/kpr-500 >/dev/null   # the operator's Gate 2 click, simulated in the temporary origin
  git -C "$TH_REPO" fetch -q origin
}
# move <state name> : what reconcile does with each `issue` line (Merged and
# Deployed are completed-type states).
move() {
  local i
  for i in $(grep '^issue' <<<"$TREE_OUT" | cut -f2); do
    tedit "iss['$i']['state'] = 'completed'; iss['$i']['stateName'] = '$1'"
  done
}
state_of() { python3 -c 'import json,sys; i=next(i for i in json.load(open(sys.argv[1]))["issues"] if i["identifier"]==sys.argv[2]); print(i.get("stateName", i.get("state", "started")))' "$TH_STATE" "$1"; }
on_origin() { git -C "$TH_ORIGIN" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
cleanup() { set +e; CL_OUT="$(/bin/bash "$TH_SRC/cleanup-branch.sh" "$@" 2>&1)"; CL_RC=$?; set -e; }

program_merged
WALK="KPR-500 KPR-501 KPR-502 KPR-511 KPR-512 KPR-521 "
# Merged: the walk read once the root PR merged.
ts lifecycle KPR-500
[[ "$(grep '^issue' <<<"$TREE_OUT" | cut -f2 | tr '\n' ' ')" == "$WALK" ]] || th_fail "flow: the Merged walk: $TREE_OUT"
move Merged
for i in $WALK; do [[ "$(state_of "$i")" == Merged ]] || th_fail "flow: $i not Merged"; done
[[ "$(state_of KPR-503)" == canceled && "$(state_of KPR-531)" == backlog ]] || th_fail "flow: the cancelled subtree never moves to Merged"
# Deployed: the same walk, read again after the Merged moves (it keys on
# cancellation alone, never on the Merged state reconcile just wrote).
ts lifecycle KPR-500
[[ "$(grep '^issue' <<<"$TREE_OUT" | cut -f2 | tr '\n' ' ')" == "$WALK" ]] || th_fail "flow: the Deployed walk is the Merged walk: $TREE_OUT"
move Deployed
for i in $WALK; do [[ "$(state_of "$i")" == Deployed ]] || th_fail "flow: $i not Deployed after Merged"; done
[[ "$(state_of KPR-503)" == canceled && "$(state_of KPR-531)" == backlog ]] || th_fail "flow: the cancelled subtree never moves to Deployed"
# Cleanup after the deploy: each retained branch through cleanup-branch.sh with
# its base and landing merge SHA, then the root's own branch against main.
BR="$(grep '^branch' <<<"$TREE_OUT")"
[[ "$(cut -f2 <<<"$BR" | tr '\n' ' ')" == "epic/kpr-501 epic/kpr-502 " ]] || th_fail "flow: the retained branches, the cancelled one never: $BR"
while IFS=$'\t' read -r _ b base sha; do
  cleanup "$b" "${base}" "" "$TH_REPO" "$sha"
  [[ "$CL_RC" == 0 ]] || th_fail "flow: cleanup-branch.sh $b $base: exit $CL_RC: $CL_OUT"
  on_origin "$b" && th_fail "flow: $b survived its cleanup"
done <<<"$BR"
on_origin epic/kpr-503 || th_fail "flow: the cancelled sub-epic's branch is never cleaned through lifecycle"
cleanup epic/kpr-500 main "" "$TH_REPO"
[[ "$CL_RC" == 0 ]] && ! on_origin epic/kpr-500 || th_fail "flow: the root branch goes last: exit $CL_RC: $CL_OUT"
# Why the retained branches go first: their base is the root branch, so with
# the root branch gone first cleanup-branch.sh can no longer prove them merged
# and refuses, leaving them behind.
program_merged
ts lifecycle KPR-500
BR="$(grep '^branch' <<<"$TREE_OUT")"
cleanup epic/kpr-500 main "" "$TH_REPO"; [[ "$CL_RC" == 0 ]] || th_fail "flow (root first): root cleanup: $CL_OUT"
while IFS=$'\t' read -r _ b base sha; do
  cleanup "$b" "$base" "" "$TH_REPO" "$sha"
  [[ "$CL_RC" != 0 ]] && on_origin "$b" || th_fail "flow (root first): $b cleaned without its base: $CL_RC $CL_OUT"
done <<<"$BR"
tree_teardown

# --- digest: unresolved tree holds -----------------------------------------------
gsetup
dg
[[ -z "$TREE_OUT" ]] || th_fail "digest: nothing waiting: $TREE_OUT"
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec hold key=rootpr:abcdef123456 scope=tree)"
tcomment KPR-500 "${D}01:10:00.000Z" "$(trec hold key=reval:aaaa1111aaaa:KPR-502 scope=dependent:KPR-502)"
tcomment KPR-500 "${D}01:20:00.000Z" "$(trec hold key=sync:cccc3333cccc scope=tree)"
tcomment KPR-500 "${D}01:30:00.000Z" "$(trec ruling key=sync:cccc3333cccc outcome=approve)"
before="$(tmutations)"
dg
[[ "$(col 1)" == "tree-hold tree-hold " && "$(col 2)" == "KPR-500 KPR-502 " \
  && "$(col 3)" == "rootpr:abcdef123456 reval:aaaa1111aaaa:KPR-502 " ]] || th_fail "digest: the unresolved tree holds only: $TREE_OUT"
# KPR-789 final r1 Issue 1: a rootpr: hold's ask never offers the refused reject.
[[ "$(col 5)" == "rule-coherence rootpr:abcdef123456 approve|redirect:<scope> rule-coherence reval:aaaa1111aaaa:KPR-502 approve|reject|redirect:<scope> " ]] \
  || th_fail "digest: the ask: $TREE_OUT"
[[ "$(tmutations)" == "${before:-0}" ]] || th_fail "digest writes nothing"
tree_teardown

# --- digest: the stuck states (KPR-788 note 2e3a4c5c) ----------------------------
stuck() {  # <outcome> : 502's landing-keyed hold, ruled <outcome>; 502 not cancelled
  gsetup
  tcomment KPR-500 "${D}01:00:00.000Z" "$(trec hold key=reval:aaaa1111aaaa:KPR-502 scope=dependent:KPR-502)"
  tcomment KPR-500 "${D}02:00:00.000Z" "$(trec ruling key=reval:aaaa1111aaaa:KPR-502 outcome="$1")"
  dg
}
stuck reject
[[ "$(col 1)" == "ruling-stuck " && "$(col 2)" == "KPR-502 " ]] || th_fail "digest: a reval: reject on an uncancelled dependent: $TREE_OUT"
[[ "$(col 5)" == "operator: "*"set KPR-502 Canceled in Linear"*"templates/ticket-comments/sub-epic-cancelled.md"*", never an edit of the RULING (the register is append-only) " ]] \
  || th_fail "digest: the manual recovery recipe: $TREE_OUT"
# KPR-789 final r1 Issue 7: no recipe edits an append-only register entry.
[[ "$(col 5)" != *"correct the RULING"* ]] || th_fail "digest: the recipe must not edit the RULING: $TREE_OUT"
# KPR-796 § 9 (D145 narrowed): a RULING outside the key type's outcome set
# resolves nothing, so its hold is the ordinary tree-hold ask, never stuck.
for o in Reject redirect: nonsense; do
  stuck "$o"
  [[ "$(col 1)" == "tree-hold " && "$(col 3)" == "reval:aaaa1111aaaa:KPR-502 " \
     && "$(col 5)" == "rule-coherence reval:aaaa1111aaaa:KPR-502 approve|reject|redirect:<scope> " ]] \
    || th_fail "digest: a malformed reval: ruling '$o' leaves the tree-hold ask: $TREE_OUT"
done
# A ruling naming no outcome.
gsetup
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec hold key=reval:KPR-501:KPR-502 scope=dependent:KPR-502)"
tcomment KPR-500 "${D}02:00:00.000Z" $'# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `reval:KPR-501:KPR-502`\n'
dg
[[ "$(col 1)" == "tree-hold " && "$(col 3)" == "reval:KPR-501:KPR-502 " ]] || th_fail "digest: a ruling with no outcome: $TREE_OUT"
# The next well-formed ruling resolves it (the first resolving RULING, D131).
tcomment KPR-500 "${D}03:00:00.000Z" "$(trec ruling key=reval:KPR-501:KPR-502 outcome=approve)"
dg
[[ -z "$TREE_OUT" ]] || th_fail "digest: a well-formed ruling after a malformed one resolves the hold: $TREE_OUT"
for o in approve "redirect:narrow scope"; do
  stuck "$o"
  [[ -z "$TREE_OUT" ]] || th_fail "digest: an '$o' ruling is carried out by the tree, not the operator: $TREE_OUT"
done
# A reject whose dependent was cancelled, with no cancellation event.
stuck reject; tedit "iss['KPR-502']['state'] = 'canceled'"
dg
[[ "$(col 1)" == "no-cancel-event " && "$(col 2)" == "KPR-502 " && "$(col 5)" == "operator: "*"post \`# Sub-Epic Cancelled\` on KPR-500 by hand"* ]] \
  || th_fail "digest: a cancelled sub-epic with no # Sub-Epic Cancelled: $TREE_OUT"
tcomment KPR-500 "${D}03:00:00.000Z" "$(trec cancelled sub=KPR-502 key=reval:aaaa1111aaaa:KPR-502 deps=KPR-503)"
dg
[[ -z "$TREE_OUT" ]] || th_fail "digest: the cancellation event closes it: $TREE_OUT"
tree_run tree-step.sh digest KPR-1
[[ "$TREE_RC" == 2 ]] || th_fail "digest: a flat epic is not a root: $TREE_RC $TREE_OUT"

echo "tree reconcile tests ok"
