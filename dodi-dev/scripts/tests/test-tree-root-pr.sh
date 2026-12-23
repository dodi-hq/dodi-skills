#!/usr/bin/env bash
# KPR-789 Task 6.1 — the root epic PR (KPR-774 § 9; § Paths rows 20 and 12;
# § 11 submit-epic-pr root mode): tree-step.sh root-pr refuses on each false
# § 9 precondition and reports the delta range from the last landing merge SHA,
# each landing merge SHA and the open make-up obligations; it writes nothing.
# Row 20 names the final main sync while origin's main is not in the root
# head, then submission; after `# Epic PR Ready` row 12 takes no action. An
# unconsumed FABLE_MAKEUP anywhere in the tree blocks until root mode's
# `# Root PR Make-up` consumes exactly it. A judgment finding posts a `rootpr:`
# tree hold (never a child ticket); its redirect files a corrective sub-epic
# through child 3's corrective filing; an approve is reported as ruled.
# Offline: fake Linear (tree-harness.sh), temporary git repositories, a gh stub.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z
D="2026-10-11T"

expect() {  # <rc> <label> [output substring]
  [[ "$TREE_RC" == "$1" ]] || th_fail "$2: exit $TREE_RC, want $1; output: $TREE_OUT"
  [[ -z "${3:-}" || "$TREE_OUT" == *"$3"* ]] || th_fail "$2: output lacks [$3]: $TREE_OUT"
}
R() { tree_run tree-write.sh "$1" KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO" "${@:2}"; }
rootpr() { tree_run tree-step.sh root-pr KPR-500 --repo "$TH_REPO" "$@"; }
reasons() { sed -n 's/^reason=//p' <<<"$TREE_OUT" | tr '\n' ' '; }
fact() { sed -n "s/^fact\.$1=//p" <<<"$TREE_OUT"; }
refused() {  # <label> <reason prefix>... : refused, naming each
  [[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == refused ]] || th_fail "$1: want refused: $TREE_OUT"
  local r label="$1"; shift
  for r in "$@"; do
    grep -q "^reason=$r" <<<"$TREE_OUT" || th_fail "$label: no reason=$r: $TREE_OUT"
  done
}
ready() {  # <label>
  [[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == ready ]] || th_fail "$1: want ready: $TREE_OUT"
}

# ready_root: 501 and 502 landed by real merge commits into epic/kpr-500 (each
# registered), 503 cancelled, every descendant labeled, a `# Main Sync` after
# the last landing; the root's driver claim (run runR). M1, M2 the landing
# merges; H the pushed root head.
ready_root() {
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tclaim KPR-500 runR
  tg_branch epic/kpr-501 epic/kpr-500; tg_commit epic/kpr-501 "501" >/dev/null
  M1="$(tg_merge epic/kpr-500 epic/kpr-501)"
  tg_pr epic/kpr-501 epic/kpr-500 50 MERGED "$(tg_head epic/kpr-501)" "$M1"
  tg_branch epic/kpr-502 epic/kpr-500; tg_commit epic/kpr-502 "502" >/dev/null
  M2="$(tg_merge epic/kpr-500 epic/kpr-502)"
  tg_pr epic/kpr-502 epic/kpr-500 51 MERGED "$(tg_head epic/kpr-502)" "$M2"
  tedit "iss['KPR-503']['state'] = 'canceled'"
  tlabel KPR-501 epic-signed-off landed-in-parent; tlabel KPR-502 epic-signed-off landed-in-parent
  for i in 511 512 521; do tlabel "KPR-$i" landed-in-parent; done
  tcomment KPR-500 "${D}01:00:00.000Z" "$(trec landed sub=KPR-501 sha="$M1" attempt=a1 deps=none)"
  tcomment KPR-500 "${D}01:00:10.000Z" "$(trec verdict child=KPR-501 sha="${M1:0:12}")"
  tcomment KPR-500 "${D}02:00:00.000Z" "$(trec landed sub=KPR-502 sha="$M2" attempt=a2 deps=none)"
  tcomment KPR-500 "${D}02:00:10.000Z" "$(trec verdict child=KPR-502 sha="${M2:0:12}")"
  tcomment KPR-500 "${D}03:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
  H="$(tg_head epic/kpr-500)"
}

# --- ready: row 20 submit, the delta range, the landings; writes nothing ------
ready_root
tree_row 20 root-epic-pr submit KPR-500 "row 20: every sub-epic landed or cancelled, synced after the last landing"
before="$(tmutations)"
rootpr; ready "root-pr: every § 9 precondition holds"
[[ "$(fact delta-range)" == "$M2..$H" ]] || th_fail "root-pr: the delta range starts at the last landing merge SHA: $TREE_OUT"
[[ "$(fact landings)" == "KPR-501@$M1,KPR-502@$M2" ]] || th_fail "root-pr: each landing merge SHA: $TREE_OUT"
[[ "$(fact cancelled)" == KPR-503 && "$(fact makeup-open)" == none && "$(fact rootpr-ruled)" == none \
  && "$(fact coherence-clean)" == yes ]] || th_fail "root-pr: facts: $TREE_OUT"
[[ "$(tmutations)" == "$before" ]] || th_fail "root-pr writes nothing"

# --- each false precondition is a reason -------------------------------------
ready_root; tedit "iss['KPR-503']['state'] = 'started'"
rootpr; refused "an open sub-epic" "open-subepics:KPR-503" "row:19 start pickup"

ready_root
tcomment KPR-500 "${D}04:00:00.000Z" "$(trec cancelled sub=KPR-503 key=reval:abc1234:KPR-503 deps=KPR-502)"
rootpr; refused "an open revalidation pair" "revalidation-gap:" "row:7"

ready_root; tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=sync:abcdef123456 scope=tree)"
rootpr; refused "an unresolved tree hold" "tree-holds:sync:abcdef123456" "row:11"

# KPR-788 note 3: an unresolved hold on an already-cancelled sub-epic blocks too.
ready_root; tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=reval:"${M2:0:12}":KPR-503 scope=dependent:KPR-503)"
rootpr; refused "a dependent: hold on a cancelled sub-epic" "tree-holds:reval:"
tree_row 21 none - - "row 20 refuses a dependent: hold on a cancelled sub-epic"

ready_root; tedit "iss['KPR-500']['comments'] = [c for c in iss['KPR-500']['comments'] if not c['body'].startswith('# Main Sync')]"
rootpr; refused "no # Main Sync after the last landing" "no-sync-after-landing" "row:13"

ready_root; tg_commit main "main moves" >/dev/null
tree_row 20 root-epic-pr sync KPR-500 "row 20: the final main sync while origin's main is not in the root head"
rootpr; refused "origin's main not in the head" "final-sync"

# KPR-789 final r1 Issue 8 (Critical Flow "final sync, then the delta
# submission"): row 20 `sync` through the real writers (tree-write.sh's
# SYNC_STEPS names (20, sync)), then row 20 `submit`, and root-pr is ready on
# the new head with the delta range from the last landing merge SHA.
ready_root
git -C "$TH_REPO" fetch -q origin; git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-root" epic/kpr-500 2>/dev/null
WT="$(cd "$TH_TMP/wt-root" && pwd -P)"
M="$(tg_commit main "main moves")"
tree_row 20 root-epic-pr sync KPR-500 "row 20 sync: origin's main moved past the root head"
[[ "$(tree_fact sync-main)" == "$M" ]] || th_fail "row 20 sync: the target is origin's main: $TREE_OUT"
R sync-merge --target "$M"; expect 0 "row 20 sync: sync-merge accepted" merged
SH="$(git -C "$WT" rev-parse HEAD)"
R sync-push --target "$M" --head "$SH" --evidence "stub regression on $SH: exit 0"; expect 0 "row 20 sync: sync-push accepted"
R main-sync --main-sha "$M" --head "$SH" --evidence "stub regression on $SH: exit 0"; expect 0 "row 20 sync: main-sync accepted"
tree_row 20 root-epic-pr submit KPR-500 "row 20: submission follows the final sync"
rootpr --head "$SH"; ready "root-pr: ready on the synced head"
[[ "$(fact delta-range)" == "$M2..$SH" ]] || th_fail "root-pr: the delta range runs from the last landing merge SHA to the synced head: $TREE_OUT"

ready_root; tlabel KPR-500 coherence-pending
rootpr; refused "the root carries coherence-pending" "coherence-pending"
# KPR-789 final r1 Issue 5: with the label (D88) every canon-consuming row
# waits, and the digest's ask says so.
tree_row 21 none coherence-pending KPR-500 "coherence-pending with no record owning it parks at row 21"
tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && "$(cut -f3 <<<"$TREE_OUT")" == coherence-pending \
  && "$(cut -f5 <<<"$TREE_OUT")" == "operator: KPR-500 is coherence-blocked at row 21 (coherence-pending set;"*"so no sync, start or root epic PR proceeds and no tree step recovers it; "* ]] \
  || th_fail "digest: the coherence-pending ask: $TREE_RC $TREE_OUT"

# D90 (KPR-787 A2): the register-wide audit, whatever the label says.
ready_root; tg_pr mokie/kpr-599 epic/kpr-500 52 MERGED 5555555cccc 5555555cccc
rootpr; refused "an unregistered merge into the root" "coherence-unclean:unregistered=5555555cccc"
# Pre-PR r1 finding 2: row 20 never names a submission root-pr refuses on the
# audit (eval → submit → refused → eval was a loop). The evaluator parks the
# root at row 21 `coherence-unclean`, pending-human, ahead of the final sync,
# and reconcile's digest re-pings it with the operator's recovery.
tree_row 21 none coherence-unclean KPR-500 "D90: a failed audit without coherence-pending parks at row 21"
[[ "$(tree_fact coherence-unregistered)" == 5555555cccc ]] && grep -q '^work=pending-human$' <<<"$TREE_OUT" \
  && grep -q '^actionable=no$' <<<"$TREE_OUT" || th_fail "row 21 coherence-unclean: pending-human, the audit's facts: $TREE_OUT"
tg_commit main "main moves" >/dev/null
tree_row 21 none coherence-unclean KPR-500 "D90: the final main sync waits on the audit too"
before="$(tmutations)"
tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && "$(cut -f1-3 <<<"$TREE_OUT")" == "coherence-blocked"$'\t'"KPR-500"$'\t'coherence-unclean ]] \
  || th_fail "digest: the coherence-blocked root is re-pinged: $TREE_RC $TREE_OUT"
[[ "$(cut -f4 <<<"$TREE_OUT")" == "${D}03:00:00.000Z" ]] || th_fail "digest: since the root's last tree record: $TREE_OUT"
[[ "$(cut -f5 <<<"$TREE_OUT")" == "operator: KPR-500 is coherence-blocked at row 21 (coherence-pending absent; unregistered=5555555cccc; unresolved=none), so the root epic PR does not proceed and no tree step recovers it; "*"rule-coherence <sha>"* ]] \
  || th_fail "digest: the operator's recovery: $TREE_OUT"
# KPR-789 final r1 Issue 5: without the label, syncs still run (row 16): the
# ask never claims they stop.
[[ "$(cut -f5 <<<"$TREE_OUT")" != *"no sync"* ]] || th_fail "digest: coherence-unclean claims syncs stop: $TREE_OUT"
[[ "$(tmutations)" == "$before" ]] || th_fail "digest writes nothing"
# The unresolved half: a pending-human entry over a landing merge.
ready_root
tcomment KPR-500 "${D}02:00:20.000Z" "$(trec verdict child=KPR-502 sha="${M2:0:12}" verdict=MINOR_DRIFT\ +\ GATE1_AMENDMENT)"
rootpr; refused "an unresolved pending-human entry" "coherence-unclean:unregistered=none;unresolved=${M2:0:12}"
tree_row 21 none coherence-unclean KPR-500 "D90: an unresolved entry parks at row 21"
tcomment KPR-500 "${D}04:00:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-502` · Merge SHA: `'"${M2:0:12}"$'`\n\n## Verdict\n\n`RULING`\n\n## Ruling\n\n- Resolves Merge SHA: `'"${M2:0:12}"$'`\n- Outcome: `approve`\n'
tree_row 20 root-epic-pr submit KPR-500 "D90: its RULING lets row 20 name submission again"
tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && -z "$TREE_OUT" ]] || th_fail "digest: nothing waiting once ruled: $TREE_RC $TREE_OUT"

# Pre-PR r2 finding: an all-cancelled tree (zero landings). § 9's delta is
# landing-based with no zero-landing baseline and root-pr refuses `no-landing`,
# so row 20 never names submission (eval → submit → refused → eval was a loop):
# the root parks at row 21 `no-landing`, pending-human, and digest re-pings it.
all_cancelled() {
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tclaim KPR-500 runR
  tedit "[iss[k].__setitem__('state', 'canceled') for k in ('KPR-501', 'KPR-502', 'KPR-503')]"
}
all_cancelled
tree_row 21 none no-landing KPR-500 "zero landings: row 21 no-landing, never row 20 submit"
grep -q '^work=pending-human$' <<<"$TREE_OUT" && grep -q '^actionable=no$' <<<"$TREE_OUT" \
  && [[ "$(tree_fact cancelled)" == KPR-501,KPR-502,KPR-503 ]] \
  || th_fail "row 21 no-landing: pending-human, not actionable, naming the cancelled sub-epics: $TREE_OUT"
before="$(tmutations)"
rootpr; refused "root-pr still refuses a tree with no landing" "no-landing" "row:21 none no-landing"
tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && "$(cut -f1-3 <<<"$TREE_OUT")" == "no-landing"$'\t'"KPR-500"$'\t'no-landing ]] \
  || th_fail "digest: the no-landing root is re-pinged: $TREE_RC $TREE_OUT"
[[ "$(cut -f5 <<<"$TREE_OUT")" == "operator: KPR-500 has no landed sub-epic (cancelled: KPR-501,KPR-502,KPR-503)"*"un-cancel a sub-epic"*"cancel KPR-500 itself by hand"* ]] \
  || th_fail "digest: the no-landing recovery: $TREE_OUT"
[[ "$(tmutations)" == "$before" ]] || th_fail "no-landing: eval, root-pr and digest write nothing"

ready_root; tcomment KPR-500 "${D}05:00:00.000Z" $'# Epic PR Ready\n\nPR: https://github.com/acme/x/pull/9'
tree_row 12 none - - "row 12: after # Epic PR Ready the root takes no action"
rootpr; refused "a dormant root is never resubmitted" "dormant" "row:12"

ready_root; rootpr --head "$(tg_head main)"
refused "a head that lacks the pushed root head" "head-not-on-root" "last-landing-not-in-head:$M2"
# KPR-796 § 11 read-ahead: an out-of-band rewrite of epic/<root> that drops
# the last landing: row 20 escalates (root-pr's own predicate on the pushed
# root head) instead of naming a submission root-pr refuses.
ready_root; git -C "$TH_WORK" push -q --force origin "$(tg_head main):refs/heads/epic/kpr-500" 2>/dev/null
tree_row 20 root-epic-pr submit KPR-500 "an out-of-band root rewrite: the row stands"
[[ "$(sed -n 's/^actionable=//p' <<<"$TREE_OUT")" == escalate && "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human \
   && "$(fact route)" == last-landing-not-in-head && "$(fact last-landing-in-head)" == no ]] || th_fail "KPR-796 § 11: the rewritten root escalates: $TREE_OUT"

# The root worktree's own unpushed fix commit is the submission's (never row 8
# here), while eval still names row 8 for it.
ready_root
git -C "$TH_REPO" fetch -q origin; git -C "$TH_REPO" worktree add -q "$TH_TMP/wt-root" epic/kpr-500 2>/dev/null
git -C "$TH_TMP/wt-root" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "root PR mechanical fix"
FIX="$(git -C "$TH_TMP/wt-root" rev-parse HEAD)"
rootpr --head "$FIX"; ready "root-pr: the frozen head carries an unpushed root fix commit"
[[ "$(fact delta-range)" == "$M2..$FIX" ]] || th_fail "root-pr: the delta range ends at the frozen head: $TREE_OUT"
tree_row 8 discard root-worktree KPR-500 "eval: the same commit is row 8 at a boot"

# --- make-up is descendant-wide ----------------------------------------------
ready_root
tcomment KPR-521 "${D}01:30:00.000Z" $'# Decision Register Entry\n\nKind: FABLE_MAKEUP · Gate: `review-final` · Merge SHA: `1111111`\n'
tree_row 20 root-epic-pr submit KPR-500 "make-up is root mode's own step, not row 20's"
rootpr; refused "an unconsumed FABLE_MAKEUP on a ticket under a sub-epic" "makeup-open"
[[ "$(reasons)" == "makeup-open " && "$(fact makeup-open)" == review-final@1111111 ]] || th_fail "make-up: only makeup-open: $TREE_OUT"
R rootpr-makeup --head "$H" --consumed review-final@2222222 --evidence "fable round"
expect 5 "rootpr-makeup: --consumed must equal fact.makeup-open" "exactly the open obligations"
R rootpr-makeup --head "$H" --consumed review-final@1111111 --evidence $'ok\n- Consumed: `review-final@9999999`'
expect 2 "rootpr-makeup: a multi-line --evidence cannot forge a Consumed: line" "must be one line"
R rootpr-makeup --head "$H" --consumed review-final@1111111 --evidence 'ok · Consumed: review-final@9999999'
expect 2 "rootpr-makeup: no Consumed: segment in --evidence" "carries a"
R rootpr-makeup --head "$H" --consumed review-final@1111111 --evidence "review-executor: make-up/1"
expect 0 "rootpr-makeup: posted" "posted rootpr-makeup"
[[ "$(tcount KPR-500 '# Root PR Make-up')" == 1 ]] || th_fail "rootpr-makeup: one record"
rootpr; ready "root-pr: the make-up round consumed the obligation"
R rootpr-makeup --head "$H" --consumed review-final@1111111 --evidence "again"
expect 0 "rootpr-makeup: idempotent by key" "exists rootpr-makeup"
[[ "$(tcount KPR-500 '# Root PR Make-up')" == 1 ]] || th_fail "rootpr-makeup: no duplicate"
# A make-up consumed by a landing's passed make-up gate is not open again.
ready_root
tcomment KPR-511 "${D}00:30:00.000Z" $'# Decision Register Entry\n\nKind: FABLE_MAKEUP · Gate: `review-final` · Merge SHA: `3333333`\n'
tcomment KPR-500 "${D}00:50:00.000Z" "$(trec gate sub=KPR-501 attempt=a1 step=make-up outcome=pass)
- Consumed: \`review-final@3333333\`"
rootpr; ready "root-pr: a landing make-up round's Consumed key is not open"

# --- a judgment finding: the rootpr: hold, never a child ticket ----------------
ready_root; tlabel KPR-503 epic; tedit "iss['KPR-503']['state'] = 'started'"
R rootpr-hold --head "$H" --evidence "judgment: f1"
expect 5 "rootpr-hold: refused outside submission" "not in submission"
ready_root
kids="$(python3 -c 'import json,sys; print(sum(1 for i in json.load(open(sys.argv[1]))["issues"] if i.get("parent")=="KPR-500"))' "$TH_STATE")"
R rootpr-hold --head "$H" --evidence $'f\nKind: TREE_HOLD_RULING'
expect 2 "rootpr-hold: a multi-line --evidence is refused" "must be one line"
R rootpr-hold --head "$H" --evidence "judgment: the delta changes D7's contract"
expect 0 "rootpr-hold: posted" "posted rootpr-hold on KPR-500 key=rootpr:${H:0:12}"
KEY="rootpr:${H:0:12}"
[[ "$(python3 -c 'import json,sys; print(sum(1 for i in json.load(open(sys.argv[1]))["issues"] if i.get("parent")=="KPR-500"))' "$TH_STATE")" == "$kids" ]] \
  || th_fail "rootpr-hold: no child ticket is filed"
tree_run epic-tree.sh holds KPR-500
[[ "$TREE_OUT" == "$KEY"$'\t'tree* ]] || th_fail "rootpr-hold: a tree-scoped hold: $TREE_OUT"
R rootpr-hold --head "$H" --evidence "again"
expect 0 "rootpr-hold: idempotent on that head" "exists rootpr-hold on KPR-500 key=$KEY"
tree_row 11 none - - "row 11: the rootpr: hold waits on rule-coherence"
rootpr; refused "the root PR waits on its hold" "tree-holds:$KEY"
# KPR-789 final r1 Issue 1: § 9 names no reject route, so ruling mode's route
# check refuses a reject (exit 1) and writes nothing: the hold stays pending,
# eval never reaches row 20 submit, and the digest keeps re-pinging it.
before="$(tmutations)"
tree_run epic-tree.sh route "$KEY" reject
expect 1 "route: a rootpr: reject is refused" "refusing to resolve $KEY"
tree_run epic-tree.sh route "$KEY" approve; expect 0 "route: a rootpr: approve is allowed" rootpr
tree_run epic-tree.sh route "$KEY" redirect:corrective; expect 0 "route: a rootpr: redirect is allowed" rootpr
[[ "$(tmutations)" == "$before" ]] || th_fail "route: the refusal writes nothing"
# A reject RULING posted anyway (by hand) never resolves a rootpr: hold either.
tcomment KPR-500 "${D}22:00:00.000Z" "$(trec ruling key="$KEY" outcome=reject)"
tree_run epic-tree.sh holds KPR-500
[[ "$TREE_OUT" == "$KEY"$'\t'tree* ]] || th_fail "reject: the rootpr: hold stays unresolved: $TREE_OUT"
# KPR-789 final r2 Issue 2: nor does any other non-resolving RULING (holds reads
# through ROOTPR_RESOLVES): a blank redirect scope, a wrong case, a bare
# redirect, and a RULING with no Outcome: at all.
tcomment KPR-500 "${D}22:10:00.000Z" "$(trec ruling key="$KEY" outcome=redirect:)"
tcomment KPR-500 "${D}22:15:00.000Z" "$(trec ruling key="$KEY" outcome="redirect: ")"
tcomment KPR-500 "${D}22:20:00.000Z" "$(trec ruling key="$KEY" outcome=Approve)"
tcomment KPR-500 "${D}22:25:00.000Z" "$(trec ruling key="$KEY" outcome=redirect)"
tcomment KPR-500 "${D}22:30:00.000Z" $'# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `'"$KEY"$'`\n\n## Session\n\n- Run id: `r1`\n'
tree_run epic-tree.sh holds KPR-500
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "$KEY"$'\t'tree* ]] || th_fail "non-resolving: the rootpr: hold stays unresolved: $TREE_RC $TREE_OUT"
tree_run epic-tree.sh holds KPR-500 --all
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *"$KEY"$'\t'tree$'\t'*$'\t'unresolved$'\t'-* && "$TREE_OUT" != *$'\t'resolved$'\t'* ]] \
  || th_fail "non-resolving: holds --all reads no ruling as resolving: $TREE_RC $TREE_OUT"
tree_row 11 none - - "reject: eval stays at row 11, never row 20 submit"
rootpr; refused "reject: the root PR still waits on its hold" "tree-holds:$KEY"
[[ "$(fact rootpr-ruled)" == none ]] || th_fail "reject: no rootpr: hold reads as ruled: $TREE_OUT"
tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "tree-hold"$'\t'"KPR-500"$'\t'"$KEY"$'\t'*$'\t'"rule-coherence $KEY approve|redirect:<scope>" ]] \
  || th_fail "reject: the digest still lists the hold, asking approve or redirect: $TREE_RC $TREE_OUT"
# approve: the finding is accepted as recorded, and reported to the next review.
tcomment KPR-500 "${D}23:00:00.000Z" "$(trec ruling key="$KEY" outcome=approve)"
rootpr; ready "root-pr: an approved rootpr: hold"
[[ "$(fact rootpr-ruled)" == "$KEY=approve" ]] || th_fail "root-pr: the approved finding is reported: $TREE_OUT"
tree_row 20 root-epic-pr submit KPR-500 "approve after a refused reject: row 20 names submission again"
# redirect: a corrective sub-epic through child 3's corrective filing, then the RULING.
ready_root
R rootpr-hold --head "$H" --evidence "judgment: f2"; expect 0 "rootpr-hold: posted (redirect)"
printf 'Restore D7 in the root delta.\n' >"$TH_TMP/outline.md"
tree_run tree-write.sh corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$KEY" --title "Corrective: D7" --outline-file "$TH_TMP/outline.md"
expect 0 "redirect: the corrective sub-epic" "filed corrective-subepic"
tcomment KPR-500 "${D}23:00:00.000Z" "$(trec ruling key="$KEY" outcome="redirect:corrective")"
rootpr; refused "the root PR waits for the corrective sub-epic" "open-subepics:"
tree_eval KPR-500
[[ "$(sed -n 's/^row=//p' <<<"$TREE_OUT")" == 19 ]] || th_fail "redirect: the corrective starts at row 19: $TREE_OUT"

# Usage: root-pr is a root's only.
tree_run tree-step.sh root-pr KPR-1 --repo "$TH_REPO"
expect 2 "root-pr: a flat epic is refused" "not a root"

echo "tree root-pr tests ok"
