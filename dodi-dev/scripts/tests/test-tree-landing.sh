#!/usr/bin/env bash
# KPR-787 — landing gate A (KPR-774 § 6; § Paths rows 3, 4, 6, 14): the
# landing writes of tree-write.sh, each refused unless tree-step.sh names its
# step, fenced on the root's driver claim, idempotent by its record's key and
# counted only when Linear confirms it (D69).
#   Task 4.1: an attempt refuses on every § 6 step 1 precondition (an unlisted
#   FABLE_MAKEUP included), freezes the candidate under a minted,
#   normalization-safe id, and resumes fail-closed at `coherence-pending`.
#   Task 4.2: the gate resumes at its first step with no record, a recorded
#   failure routes before anything advances, a passed make-up consumes the
#   listed obligations for good, a non-candidate PR head abandons, and the
#   mechanical fix is pushed then abandoned at every crash prefix (row 4's
#   discard of sub-epic-worktree commits, new files and a checkout behind
#   the candidate; a gate record binds to a clean checkout of it). After
#   `# Landing Abandoned` row 4 completes the missing clear and never
#   advances the attempt (Rec 1).
#   The workspace key comes from the issue argument (05397759).
# Offline: fake Linear (tree-harness.sh), temporary git repositories, a gh stub.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/landing-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
trap tree_teardown EXIT

# ============================ Task 4.1 ==========================================

# --- the § 6 step 1 preconditions --------------------------------------------
land501
tree_row 14 landing-attempt attempt KPR-501 "row 14: ready to land, the root head contained"
[[ "$(tree_fact subepic-coherence-clean)" == yes && "$(tree_fact makeup-open)" == none \
  && "$(tree_fact subepic-head)" == "$H501" && "$(tree_fact root-head)" == "$RH" ]] || th_fail "row 14 facts: $TREE_OUT"
# the fence: no claim of this run, a foreign one first
tw landing-attempt KPR-501 --epic KPR-500 --run runX --repo "$TH_REPO" --makeup none
expect 5 "fence: another run's attempt" "does not pass the fence"
# the pair: the root's write, on its own sub-epic
tclaim KPR-501 runS
tw landing-attempt KPR-501 --epic KPR-501 --run runS --repo "$TH_REPO" --makeup none
expect 5 "pair: the sub-epic is no root" "is a sub-epic, not a root"
R landing-attempt KPR-500 --makeup none; expect 5 "pair: the root is no sub-epic" "is a root, not a sub-epic"
R landing-attempt KPR-1 --makeup none; expect 5 "pair: a flat epic" "is a flat-epic, not a sub-epic"
[[ "$(tcount KPR-500 '# Landing Attempt')" == 0 && "$(tmutations)" == 0 ]] || th_fail "refusals wrote something"
R landing-attempt KPR-501; expect 2 "usage: --makeup is required" "--makeup is required"
# not ready to land: no row 14
tunlabel KPR-501 ready-to-land
R landing-attempt KPR-501 --makeup none; expect 5 "not ready-to-land" "not a landing attempt of KPR-501"
tlabel KPR-501 ready-to-land
# an unresolved tree hold: row 14 is not eligible (row 11)
tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=rootpr:abcdef1 scope=tree)"
R landing-attempt KPR-501 --makeup none; expect 5 "an unresolved tree hold" "names row 11"
tcomment KPR-500 "${D}04:01:00.000Z" "$(trec ruling key=rootpr:abcdef1 outcome=approve)"
# the head lacks the root head: row 15, never an attempt
tg_commit epic/kpr-500 "root moved" >/dev/null
R landing-attempt KPR-501 --makeup none; expect 5 "the head lacks the root head" "names row 15"
git -C "$TH_WORK" push -q --force origin "$RH:refs/heads/epic/kpr-500" 2>/dev/null
# coherence not clean: a merged child PR with no verdict, then the label
tg_pr mokie/kpr-513 epic/kpr-501 13 MERGED 3333333cccc 3333333cccc
tree_row 14 landing-attempt attempt KPR-501 "row 14 still matches an unclean sub-epic"
[[ "$(tree_fact subepic-coherence-clean)" == no && "$(tree_fact subepic-coherence-unregistered)" == 3333333cccc ]] \
  || th_fail "row 14: the unregistered merge is not a fact: $TREE_OUT"
R landing-attempt KPR-501 --makeup none; expect 5 "coherence: an unregistered child merge" "is not clean"
tcomment KPR-501 "${D}02:02:00.000Z" "$(trec verdict child=KPR-513 sha=3333333)"
tlabel KPR-501 coherence-pending
R landing-attempt KPR-501 --makeup none; expect 5 "coherence: the sub-epic's coherence-pending" "is not clean"
tunlabel KPR-501 coherence-pending
# a pending-human entry on the sub-epic, unresolved
tcomment KPR-501 "${D}02:03:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-512` · Merge SHA: `2222222`\n\n## Verdict\n\n`MINOR_DRIFT`\n+ GATE1_AMENDMENT\n'
R landing-attempt KPR-501 --makeup none; expect 5 "coherence: an unresolved Gate 1 amendment" "unresolved: 2222222"
tcomment KPR-501 "${D}02:04:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-512` · Merge SHA: `2222222`\n\n## Verdict\n\n`RULING`\n\n## Ruling\n\n- Resolves Merge SHA: `2222222`\n'
# FABLE_MAKEUP: an obligation on the sub-epic and one on its ticket must both be listed
tcomment KPR-501 "${D}02:05:00.000Z" $'# Decision Register Entry\n\nKind: FABLE_MAKEUP · Gate: `review-final` · Merge SHA: `1111111`\n\n## Session\n\n- Run id: `r1`\n'
tcomment KPR-512 "${D}02:06:00.000Z" $'# Decision Register Entry\n\n- `Kind: FABLE_MAKEUP` · Gate: `plan-review` · Merge SHA: `KPR-512`\n'
tree_row 14 landing-attempt attempt KPR-501 "row 14 with open obligations"
[[ "$(tree_fact makeup-open)" == "review-final@1111111,plan-review@KPR-512" ]] || th_fail "makeup-open: $TREE_OUT"
R landing-attempt KPR-501 --makeup none; expect 5 "an unlisted FABLE_MAKEUP refuses" "review-final@1111111, plan-review@KPR-512 on KPR-501 are not listed"
R landing-attempt KPR-501 --makeup review-final@1111111; expect 5 "one unlisted FABLE_MAKEUP refuses" "plan-review@KPR-512 on KPR-501 are not listed"
R landing-attempt KPR-501 --makeup review-final@1111111,plan-review@KPR-512,review-final@9999999
expect 5 "a listed key that is no open obligation" "lists review-final@9999999, not an open obligation"
[[ "$(tcount KPR-500 '# Landing Attempt')" == 0 ]] || th_fail "a refused attempt was posted"

# --- the attempt: frozen candidate, minted id, idempotent, D69 ----------------
tfault commentCreate reject
R landing-attempt KPR-501 --makeup review-final@1111111,plan-review@KPR-512
expect 2 "D69: an unconfirmed attempt record" "commentCreate was not confirmed"
[[ "$(tcount KPR-500 '# Landing Attempt')" == 0 ]] || th_fail "D69: a rejected post was written"
tfault commentCreate noid applied
R landing-attempt KPR-501 --makeup "review-final@1111111, plan-review@KPR-512"
expect 2 "D69: an applied post with no id is unconfirmed" "was not confirmed"
R landing-attempt KPR-501 --makeup review-final@1111111,plan-review@KPR-512
expect 0 "D69: a repeat converges by key" "exists landing-attempt on KPR-500"
[[ "$(tcount KPR-500 '# Landing Attempt')" == 1 ]] || th_fail "D69: the repeat re-posted"
A1="$(attempt_id)"
[[ "$A1" =~ ^la-[0-9]{8}t[0-9]{6}z-[0-9a-f]{6}$ ]] || th_fail "the attempt id is not normalization-safe: $A1"
b="$(body KPR-500 '# Landing Attempt')"
for want in "Sub-epic: \`KPR-501\` · Root: \`KPR-500\`" "- Attempt: \`$A1\`" "- Candidate SHA: \`$H501\`" \
            "- Root head: \`$RH\`" "- Make-up obligations: \`review-final@1111111,plan-review@KPR-512\`"; do
  [[ "$b" == *"$want"* ]] || th_fail "attempt record lacks [$want]: $b"
done

# --- fail closed (§ 6 step 2): resume at coherence-pending ---------------------
# crash after the record, before the label: row 4 names the label, the attempt
# write is `exists`, and nothing advances until the label is applied
tree_row 4 landing apply-coherence-pending KPR-501 "crash before the label: row 4 resumes at coherence-pending"
[[ "$(tree_fact makeup-listed)" == "review-final@1111111,plan-review@KPR-512" && "$(tree_fact attempt)" == "$A1" ]] \
  || th_fail "row 4 facts: $TREE_OUT"
R landing-attempt KPR-501 --makeup review-final@1111111,plan-review@KPR-512
expect 0 "a repeat attempt is the open one" "exists landing-attempt on KPR-500 attempt=$A1 candidate=$H501"
tw apply-coherence-pending KPR-500 --epic KPR-501 --run runS --repo "$TH_REPO"
expect 5 "the label is the root's own write" "is a sub-epic, not a root"
R apply-coherence-pending KPR-501; expect 5 "the label goes on the root" "--epic must be KPR-501"
tfault issueAddLabel nosuccess
R apply-coherence-pending KPR-500; expect 2 "D69: an unconfirmed label" "issueAddLabel was not confirmed"
R apply-coherence-pending KPR-500; expect 0 "fail closed" "labeled coherence-pending on KPR-500 (attempt $A1)"
R apply-coherence-pending KPR-500; expect 0 "the label is idempotent" "exists coherence-pending on KPR-500"
tree_row 4 landing checkout KPR-501 "fail-closed: the gate starts (its checkout first: no sub-epic worktree)"
# a fresh root with no attempt never takes the label
land501
R apply-coherence-pending KPR-500; expect 5 "no attempt: the label is refused" "names row 14 attempt for KPR-501"
[[ " $(tlabels KPR-500) " != *" coherence-pending "* ]] || th_fail "the label was applied with no attempt"

# ============================ Task 4.2 ==========================================
# --- the gate resumes at the first step with no record ------------------------
open501 review-final@1111111
G review pass; expect 5 "the gate starts at regression" "names row 4 gate:regression for KPR-501"
G regression maybe; expect 2 "an outcome the step does not take" "--step regression takes --outcome"
G coherence mechanical; expect 2 "the coherence step is never mechanical" "--step coherence takes"
G regression pass $'two\nlines'; expect 2 "evidence is one line" "--evidence must be one line"
# every separator the readers' splitlines() splits on, never only LF/CR: none forges a Consumed line
for sep in $'\r' $'\v' $'\f' $'\x1c' $'\x1d' $'\x1e' $'\xc2\x85' $'\xe2\x80\xa8' $'\xe2\x80\xa9'; do
  G regression pass "review ok${sep}Consumed: review-final@new-debt"
  expect 2 "a line separator ($(printf '%s' "$sep" | od -An -tx1 | tr -d ' ')) is no one-line evidence" "--evidence must be one line"
done
G regression pass "ci ok · Consumed: review-final@1111111"; expect 2 "evidence never forges a field" "carries a \`Consumed:\` field segment"
G regression pass "ci ok · \`Consumed\`: review-final@1111111"; expect 2 "nor through backticks the readers strip" "carries a \`Consumed:\` field segment"
R landing-gate KPR-501 --attempt la-other --step regression --outcome pass --evidence x; expect 5 "another attempt's step" "not the regression step of attempt la-other"
# the gate binds to the frozen candidate: a step never records off a checkout of it
tg_commit epic/kpr-501 "pushed past the candidate" >/dev/null; git -C "$TH_REPO" fetch -q origin
git -C "$WS" reset -q --hard origin/epic/kpr-501
tree_row 4 landing abandon KPR-501 "the pushed head moved, the worktree on it: no longer frozen, abandon"
[[ "$(tree_fact route)" == moved-head ]] || th_fail "moved-head facts: $TREE_OUT"
G regression pass; expect 5 "no gate record off the candidate" "names row 4 abandon"
git -C "$TH_WORK" push -q --force origin "$H501:refs/heads/epic/kpr-501" 2>/dev/null; git -C "$TH_REPO" fetch -q origin
tree_row 4 landing discard-subepic-commits KPR-501 "the worktree past the candidate: discard"
R discard KPR-501; expect 0 "back to the candidate" "discarded 1 unpushed"
git -C "$WS" reset -q --hard HEAD~1   # a worktree behind its pushed candidate: zero unpushed, clean
tree_row 4 landing discard-subepic-commits KPR-501 "a worktree behind the candidate"
[[ "$(tree_fact unpushed)" == 0 && "$(tree_fact dirty)" == no && "$(tree_fact worktree-head)" == "$(git -C "$WS" rev-parse HEAD)" ]] \
  || th_fail "behind facts: $TREE_OUT"
G regression pass; expect 5 "no regression over an older checkout" "names row 4 discard-subepic-commits"
R discard KPR-501; expect 0 "the behind worktree is reset" "discarded 0 unpushed commit(s) in"
[[ "$(git -C "$WS" rev-parse HEAD)" == "$H501" ]] || th_fail "discard: the worktree is not at the candidate"
git -C "$TH_REPO" worktree remove --force "$WS"
# review r3: no sub-epic worktree: row 4 names its checkout at the candidate
tree_row 4 landing checkout KPR-501 "no sub-epic worktree"
[[ "$(tree_fact route)" == no-worktree ]] || th_fail "checkout facts: $TREE_OUT"
G regression pass; expect 5 "no gate record with no worktree" "names row 4 checkout"
NWT="$(cd "$TH_TMP" && pwd -P)/repo-epic-kpr-501"
R landing-checkout KPR-501 --attempt la-x; expect 5 "checkout: another attempt" "not the checkout of attempt la-x"
tw landing-checkout KPR-501 --epic KPR-500 --run runX --repo "$TH_REPO" --attempt "$A1"; expect 5 "the checkout is fenced" "does not pass the fence"
mkdir "$NWT"
# KPR-796 § 11 read-ahead: eval escalates the taken path, so no guard pass
# re-boots a driver only to be refused by the writer.
tree_row 4 landing checkout KPR-501 "an occupied checkout path: the row stands"
[[ "$(sed -n 's/^actionable=//p' <<<"$TREE_OUT")" == escalate && "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human \
   && "$(tree_fact route)" == checkout-path-taken && "$(tree_fact checkout-path)" == "$NWT" ]] || th_fail "KPR-796 § 11: the taken checkout path escalates: $TREE_OUT"
R landing-checkout KPR-501 --attempt "$A1"; expect 5 "an occupied path is never overwritten" "exists and is no worktree"
rmdir "$NWT"
R landing-checkout KPR-501 --attempt "$A1"; expect 0 "the checkout at the candidate" "checked out epic/kpr-501 at the candidate $H501"
[[ "$(git -C "$NWT" rev-parse HEAD)" == "$H501" && -z "$(git -C "$NWT" status --porcelain)" ]] || th_fail "checkout: not clean at the candidate"
R landing-checkout KPR-501 --attempt "$A1"; expect 0 "the checkout is idempotent" "exists worktree"
tree_row 4 landing gate:regression KPR-501 "checked out: the gate starts"
git -C "$TH_REPO" worktree remove --force "$NWT"
wt501
tree_row 4 landing gate:regression KPR-501 "the candidate checked out again: the gate starts"
tfault commentCreate null
G regression pass; expect 2 "D69: an unconfirmed gate record" "commentCreate was not confirmed"
G regression pass; expect 0 "regression" "posted landing-gate on KPR-500"
G regression pass; expect 0 "a gate record is idempotent by (attempt, step)" "exists landing-gate"
G regression judgment; expect 5 "a recorded step never changes its outcome" "already recorded pass"
[[ "$(tcount KPR-500 '# Landing Gate')" == 1 ]] || th_fail "gate: re-posted"
tree_row 4 landing gate:review KPR-501 "the next step with no record"
[[ "$(tree_fact attempt-root-head)" == "$RH" && "$(tree_fact candidate)" == "$H501" ]] || th_fail "review inputs: $TREE_OUT"
G review pass "review-executor: landing-review/1 runtime=claude-code model=opus"; expect 0 "review"
# docs-sync crash prefix: a new module doc the sweep created, never staged, then the crash
printf 'new module doc\n' >"$WS/NEW-MODULE.md"
mkdir -p "$WS/.keepur"; printf '{}\n' >"$WS/.keepur/dispatch-manifest-runR.jsonl"
tree_row 4 landing discard-subepic-commits KPR-501 "an unstaged new doc in the sub-epic worktree"
[[ "$(tree_fact dirty)" == yes && "$(tree_fact unpushed)" == 0 ]] || th_fail "new-doc facts: $TREE_OUT"
G docs-sync pass; expect 5 "the rerun never reports no update over the stale doc" "names row 4 discard-subepic-commits"
R discard KPR-501; expect 0 "the root drops the new doc" "or new files"
[[ ! -e "$WS/NEW-MODULE.md" ]] || th_fail "discard left the untracked new doc"
[[ -f "$WS/.keepur/dispatch-manifest-runR.jsonl" ]] || th_fail "discard removed a .keepur manifest"
tree_row 4 landing gate:docs-sync KPR-501 "the sweep reruns on the candidate (the manifest is no edit)"
G docs-sync pass; expect 0 "docs-sync"
# make-up: a passed round consumes exactly the listed obligations
G make-up pass "fable round" --consumed none; expect 5 "a passed make-up consumes every listed obligation" "consumes exactly the obligations"
G make-up mechanical x --consumed review-final@1111111; expect 5 "only a pass consumes" "only a passed make-up round consumes"
G coherence pass x --consumed review-final@1111111; expect 5 "--consumed is the make-up step's" "names row 4 gate:make-up"
G make-up pass "fable round" --consumed review-final@1111111; expect 0 "make-up consumed"
[[ "$(body KPR-500 '# Landing Gate')" == *"- Consumed: \`review-final@1111111\`"* ]] || th_fail "make-up: no Consumed field"
G coherence pass "coherence/1 ALIGNED"; expect 5 "r5: a coherence pass without its review-executor: line" "verbatim \`review-executor:\` line as a whole"
G coherence pass "review-executor: coherence/1 runtime=claude-code · ALIGNED"; expect 0 "coherence"
tree_row 4 landing open-pr KPR-501 "every gate passed: the PR"
# the candidate fence: an open PR whose head is not the candidate abandons
tg_pr epic/kpr-501 epic/kpr-500 7 OPEN "$(printf 'f%.0s' {1..40})"
tree_row 4 landing abandon KPR-501 "candidate fence: a non-candidate PR head abandons"
R landing-abandon KPR-501 --attempt la-x --reason "candidate fence"; expect 5 "abandon: another attempt" "not the abandonment of attempt la-x"
R landing-abandon KPR-501 --attempt "$A1" --reason "candidate fence: PR head ffff differs"; expect 0 "abandon" "posted landing-abandon"
R landing-abandon KPR-501 --attempt "$A1" --reason "again"; expect 0 "abandon is idempotent" "exists landing-abandon"
# after `# Landing Abandoned` row 4 completes the missing clear and never advances the attempt
tree_row 4 landing clear-coherence-pending KPR-501 "abandoned: the trailing clear"
G coherence pass; expect 0 "a recorded step is still exists" "exists landing-gate"
R landing-attempt KPR-501 --makeup none; expect 5 "no new attempt before the clear" "names row 4 clear-coherence-pending"
R landing-gate KPR-501 --attempt "$A1" --step regression --outcome pass --evidence x; expect 0 "never advances (exists only)" "exists"
tw clear-coherence-pending KPR-500 --epic KPR-500 --run runX --repo "$TH_REPO"; expect 5 "the clear is fenced" "does not pass the fence"
tfault issueRemoveLabel strsuccess
R clear-coherence-pending KPR-500; expect 2 "D69: an unconfirmed clear" "issueRemoveLabel was not confirmed"
R clear-coherence-pending KPR-500; expect 0 "the trailing clear" "cleared coherence-pending on KPR-500 (row 4)"
R clear-coherence-pending KPR-500; expect 0 "the clear is idempotent" "exists coherence-pending cleared"
echo '[]' >"$TH_TMP/prs.json"
tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
# an obligation consumed at the gate never reads as open again
tree_row 14 landing-attempt attempt KPR-501 "a new attempt after the abandon"
[[ "$(tree_fact makeup-open)" == none ]] || th_fail "a consumed obligation reappeared: $TREE_OUT"

# --- mechanical: fix, push, abandon; a crash at every prefix ------------------
R landing-attempt KPR-501 --makeup none; A2="$(attempt_id)"; A="$A2"
R apply-coherence-pending KPR-500 >/dev/null
G regression pass; G review mechanical "r1: a doc typo"; expect 0 "a mechanical review outcome"
tree_row 4 landing mechanical-fix KPR-501 "mechanical, head = candidate: the fix"
G docs-sync pass; expect 5 "a recorded failure routes before anything advances" "names row 4 mechanical-fix"
wt501
WS="$TH_TMP/wt-501"
fix() { git -C "$WS" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "$1"; git -C "$WS" rev-parse HEAD; }
F1="$(fix "landing fix")"
# crash after the fix commit, before its push: row 4 discards it first, and the fix is redone
tree_row 4 landing discard-subepic-commits KPR-501 "crash before the push: the fix worker's commit"
tw discard KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "the root discards the sub-epic commit" "discarded 1 unpushed"
[[ "$(git -C "$WS" rev-parse HEAD)" == "$H501" ]] || th_fail "discard: the worktree is not at the candidate"
tree_row 4 landing mechanical-fix KPR-501 "the fix is redone"
# tracked edits left uncommitted (a docs-sync or fix worker's, interrupted) never evade the check
printf 'docs\n' >"$WS/AGENTS.md"; git -C "$WS" add AGENTS.md
tree_row 4 landing discard-subepic-commits KPR-501 "uncommitted tracked edits in the sub-epic worktree"
[[ "$(tree_fact dirty)" == yes && "$(tree_fact unpushed)" == 0 ]] || th_fail "dirty facts: $TREE_OUT"
R landing-gate KPR-501 --attempt "$A2" --step docs-sync --outcome mechanical --evidence "docs-sync: AGENTS.md"
expect 5 "no gate record over a dirty worktree" "names row 4 discard-subepic-commits"
tw discard KPR-501 --epic KPR-500 --run runR --repo "$TH_REPO"; expect 0 "the root discards the edits" "uncommitted edits"
[[ -z "$(git -C "$WS" status --porcelain --untracked-files=no)" ]] || th_fail "discard left tracked edits"
tree_row 4 landing mechanical-fix KPR-501 "the edits dropped: the fix step again"
tree="$(cat "$TH_SRC/../skills/drive-epic/phases/tree.md")"
grep -qF -- 'recorded only after `tree-write.sh discard <sub> --epic <root> --run <run> --repo <worktree>` drops them, and `mechanical-fix` redoes them' <<<"$tree" \
  || th_fail "tree.md: docs-sync edits have no mechanical route"
grep -qF -- 'for a `docs-sync` outcome the docs-sync worker again, its edits committed by you as `docs-sync: <summary>`' <<<"$tree" \
  || th_fail "tree.md: the docs-sync fix is never committed"
F1="$(fix "landing fix, redone")"
printf 'x\n' >"$WS/dirty.txt"; git -C "$WS" add dirty.txt
R landing-fix-push KPR-501 --attempt "$A2" --head "$F1" --evidence "fix"; expect 5 "a dirty worktree is never pushed" "is not clean at --head"
git -C "$WS" reset -q --hard "$F1"
R landing-fix-push KPR-501 --attempt "$A1" --head "$F1" --evidence "fix"; expect 5 "another attempt's fix" "not attempt $A1's mechanical fix"
R landing-fix-push KPR-501 --attempt "$A2" --head "$F1" --evidence "fix"; expect 0 "the fix is pushed" "pushed landing fix head=$F1"
[[ "$(tg_head epic/kpr-501)" == "$F1" ]] || th_fail "the fix did not reach epic/kpr-501"
R landing-fix-push KPR-501 --attempt "$A2" --head "$F1" --evidence "fix"; expect 0 "the push is idempotent" "exists landing-fix-push"
# crash after the push, before the abandon: the head moved, so straight to abandonment
tree_row 4 landing abandon KPR-501 "the fix pushed: abandon"
R landing-abandon KPR-501 --attempt "$A2" --reason "mechanical fix pushed as $F1"; expect 0 "the mechanical abandonment"
tree_row 4 landing clear-coherence-pending KPR-501 "abandoned: the clear"
R clear-coherence-pending KPR-500; expect 0 "cleared" "cleared coherence-pending on KPR-500 (row 4)"
# the next attempt starts at step 1 on the new head
tree_row 14 landing-attempt attempt KPR-501 "a new attempt on the fixed head"
R landing-attempt KPR-501 --makeup none; expect 0 "the new attempt" "candidate=$F1"

# --- review r3: a pushed head moved past the candidate with no recorded outcome --
open501
# shellcheck disable=SC2034  # read by G
A=""
G regression pass >/dev/null
MV="$(tg_commit epic/kpr-501 "pushed past the candidate")"
git -C "$WS" fetch -q origin; git -C "$WS" reset -q --hard "$MV"
tree_row 4 landing abandon KPR-501 "the moved head abandons (no recorded outcome)"
[[ "$(tree_fact route)" == moved-head && "$(tree_fact subepic-head)" == "$MV" ]] || th_fail "moved facts: $TREE_OUT"
G review pass; expect 5 "no gate record on the moved head" "names row 4 abandon"
R landing-abandon KPR-501 --attempt "$A1" --reason "sub-epic head moved: epic/kpr-501 is $MV, not the candidate"
expect 0 "the moved attempt is abandoned" "posted landing-abandon"
tree_row 4 landing clear-coherence-pending KPR-501 "the moved attempt's trailing clear"
R clear-coherence-pending KPR-500; expect 0 "cleared" "(row 4)"
tree_row 14 landing-attempt attempt KPR-501 "a new attempt on the moved head"
R landing-attempt KPR-501 --makeup none; expect 0 "the new attempt" "candidate=$MV"
# a recorded failure still routes before the moved head (A is still "")
open501
G regression judgment "a contract seam" >/dev/null
tg_commit epic/kpr-501 "pushed past the candidate" >/dev/null
tree_row 4 landing handback KPR-501 "a recorded judgment routes first, the head moved"

# --- the workspace key comes from the issue argument (desktop driver: no key) --
land501
tree_real_helper
printf 'export LINEAR_KPR_API_KEY="fake-kpr-key"\n' >"$TH_TMP/linear.env"
R landing-attempt KPR-501 --makeup none; expect 0 "the real helper" "posted landing-attempt"
nokey() {
  set +e
  TREE_OUT="$(PATH="$TH_TMP/bin:$PATH" KPR_LINEAR_ENV_FILE="$TH_TMP/linear.env" \
    env -u LINEAR_API_KEY -u LINEAR_KEY_FOR /bin/bash "$TH_SHIM/$1" "${@:2}" 2>&1)"; TREE_RC=$?
  set -e
}
nokey tree-write.sh apply-coherence-pending KPR-500 --epic KPR-500 --run runR --repo "$TH_REPO"
expect 0 "no LINEAR_API_KEY: the keys file serves the issue argument's workspace" "labeled coherence-pending on KPR-500"
nokey tree-step.sh eval KPR-500 --repo "$TH_REPO"
expect 0 "no LINEAR_API_KEY: tree-step.sh reads through the hint" "step=checkout"
nokey epic-tree.sh labels KPR-500; expect 0 "no LINEAR_API_KEY: epic-tree.sh" "coherence-pending"
nokey epic-tree.sh key sync:2222222; expect 0 "key never reaches Linear" "sync"
grep -q '^mutation' "$TH_TMP/curl.calls" || th_fail "the write never went through the real helper"

echo "PASS test-tree-landing"
