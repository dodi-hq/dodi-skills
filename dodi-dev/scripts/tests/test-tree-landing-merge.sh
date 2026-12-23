#!/usr/bin/env bash
# KPR-787 — landing gate A (KPR-774 § 6; § Paths rows 3, 4, 6, 14): the
# landing writes of tree-write.sh, each refused unless tree-step.sh names its
# step, fenced on the root's driver claim, idempotent by its record's key and
# counted only when Linear confirms it (D69).
#   Task 4.4: the candidate merges and the event publishes. Every gate passed:
#   PR, candidate merge (a merge commit: every child-PR merge SHA stays
#   reachable; a squash is refused), the verdict keyed by the landing merge SHA
#   (which then satisfies the root's set-difference), `# Sub-Epic Landed`,
#   `landed-in-parent` on the sub-epic and every descendant, the manifests
#   archived before the worktree is removed, the trailing clear, then the
#   revalidation gap and child 3's main sync (rows 4, 6, 7, 13), at every
#   crash prefix. The tree phase's merge route carries the candidate as its
#   head-match condition, PR reference first (Rec 6).
# Offline: fake Linear (tree-harness.sh), temporary git repositories, a gh stub.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/landing-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
trap tree_teardown EXIT
export REAL_CHILDREN=1
# The coherence round's verbatim `review-executor:` line (the harness stages
# its context, run id, report and transcript: G, report, stage_files).
EXL="review-executor: coherence/1 model=claude-fable effort=high source=dispatch runtime=claude-code"
upto() { local s; for s in regression review docs-sync; do G "$s" pass >/dev/null; done
  G make-up pass x --consumed none >/dev/null; }
passall() { upto; G coherence pass "$EXL · https://linear.app/x/comment/c1" >/dev/null; }
pr7() {  # <state> [merge sha] : the landing PR epic/kpr-501 -> epic/kpr-500, head the candidate
  python3 - "$TH_TMP/prs.json" <<'PY'
import json, sys
rows = [r for r in json.load(open(sys.argv[1])) if r["number"] != 7]
json.dump(rows, open(sys.argv[1], "w"))
PY
  tg_pr epic/kpr-501 epic/kpr-500 7 "$1" "$H501" ${2:+"$2"}
}
# V: the publication, from the records the coherence pass staged alone.
V() { R landing-verdict KPR-501 --attempt "${A:-$A1}" "$@"; }
# AU: the audit route's publication (an unproven transfer's repair).
AU() { [[ -s "$TH_TMP/audit.md" ]] || printf '%s\n' "## Audit of the merged result" "" "- **Coherence:** MINOR_DRIFT" "- Canon: D7 holds." >"$TH_TMP/audit.md"
  printf 'audit transcript\n' >"$TH_TMP/audit-t.txt"
  V --audit-report-file "$TH_TMP/audit.md" --verdict MINOR_DRIFT --executor "review-executor: audit/1 model=claude-fable effort=high source=dispatch" \
    --context "$CTX" --transcript-file "$TH_TMP/audit-t.txt" --run-id "20261011T130000Z-4343-2" "$@"; }

# --- the route: a visible merge-commit merge, PR reference first, head-matched --
tree="$(cat "$TH_SRC/../skills/drive-epic/phases/tree.md")"
grep -qF -- '`gh pr merge <fact.pr-url> --merge --match-head-commit <fact.candidate>`' <<<"$tree" \
  || th_fail "tree.md: the landing merge is not PR-first with the candidate as its head-match condition"
# KPR-796 § 2: the merge names its PR by URL, the URL the merge gate checks.
grep -qF -- '`tree-step.sh coherence <root> --repo <worktree> --merge --pr <fact.pr-url>`' <<<"$tree" \
  || th_fail "tree.md: the landing merge does not name the merge gate over its PR URL"
grep -qF -- 'verify-merge.sh <fact.pr-url> epic/<root>' <<<"$tree" || th_fail "tree.md: no verify-merge.sh after the landing merge"
# r4: proof, then the verdict entry, then the canon: the publish-verdict row
# writes no canon, and the record-event row (named only once the entry is
# posted) updates the canon, idempotently, before the event.
pv="$(grep -F '| 4 `publish-verdict` |' <<<"$tree")"; re="$(grep -F '| 4 `record-event` |' <<<"$tree")"
[[ "$pv" == *'nothing touches the root canon yet'* && "$pv" != *'go into the root'* && "$pv" == *'the canon untouched'* ]] \
  || th_fail "tree.md: publish-verdict canonizes before the transfer proof: $pv"
[[ "$re" == *'Named only once the verdict entry is posted. First the canon'* && "$re" == *'each skipped when already there'* ]] \
  || th_fail "tree.md: record-event does not own the resumable canon write: $re"
[[ "${re%%tree-write.sh landing-event*}" == *"Decision Register — Canon"* ]] || th_fail "tree.md: the canon write is not before the event: $re"

# --- final r1: the transfer is staged and validated at the coherence gate, before
# anything merges; a refusal there is re-runnable and leaves no record ---------
open501; A=""
upto
GC() { G coherence pass "$EXL · https://linear.app/x/comment/c1" "$@"; }
NOSTAGE=1 GC; expect 2 "the pass stages the transfer: its inputs are required" "--verdict is required"
GC --context ""; expect 2 "no reviewed context, no pass" "--context is required"
GC --run-id ""; expect 2 "no run id, no pass" "--run-id is required"
GC --transcript-file ""; expect 2 "no transcript, no pass" "--transcript-file is required"
GC --context abc123; expect 2 "the context is a sha256" "decision context's sha256"
GC --run-id run-1; expect 2 "a malformed run id" "--run-id must be the round's ai-dispatch run id"
: >"$TH_TMP/empty-t.txt"; GC --transcript-file "$TH_TMP/empty-t.txt"; expect 2 "an empty transcript" "--transcript-file (the reviewer's output) is empty"
GC --transcript-file "$TH_TMP/no-such-file"; expect 2 "a missing transcript" "cannot read the --transcript-file"
: >"$TH_TMP/empty.md"; GC --report-file "$TH_TMP/empty.md"; expect 2 "the report is required" "--report-file (the proposal and review report) is empty"
GC --verdict MATERIAL_DRIFT; expect 2 "a failing verdict is never staged as a pass" "--verdict ALIGNED|MINOR_DRIFT|LEGITIMATE_DIVERGENCE"
GC --canon-delta "D7 · Verdict: MATERIAL_DRIFT"; expect 5 "free text never carries a verdict line the reader keys on" "unreadable to the register reader"
GC --canon-delta "D7 · Merge SHA: abc1234"; expect 2 "nor a field segment a reader keys on" "carries a \`Merge SHA:\` field segment"
G coherence pass "$EXL · $EXL x"; expect 5 "exactly one review-executor: segment" "exactly one, the round's"
GC --executor "review-executor: coherence/2 model=x"; expect 5 "--executor is the evidence's own line" "is not the evidence's review-executor: line"
# D99 at the gate: a report line the register reader keys on refuses the pass
for bad in "Verdict: MATERIAL_DRIFT" "Flags: GATE1_REFRESH" "Kind: MODE"; do
  report "$bad"; GC; expect 5 "a report carrying [$bad] is refused at the gate" "the composed entry"
done
[[ "$(tcount KPR-500 '# Landing Gate')" == 4 && "$(tcount KPR-500 '# Landing Coherence Report')" == 0 ]] \
  || th_fail "a refused gate left a record"
tree_row 4 landing gate:coherence KPR-501 "the refused pass leaves the coherence step due: fix and record again"
# An ordinary report repeating the writer's fields (the prompt asks for the
# reviewed identity; real reports carry `- Merge SHA:` lines) is accepted: the
# writer's header precedes it and its transcript line is the entry's last
FORGED="Dispatch transcript: sha256=$(printf x | shasum -a 256 | cut -c1-64) length=1 locator=run:$RUNID"
report "- Reviewed identity: child $H501 · Context sha256: $CTX" "- Merge SHA: 06baefec06baefec" "Review receipt: c-forged" \
  "Notes · Child head: abc1234" "$FORGED"
tfault commentCreate strsuccess
GC; expect 2 "D69: an unconfirmed report record" "commentCreate was not confirmed"
GC; expect 0 "the staged pass" "outcome=pass"
GC; expect 0 "the staged pass is idempotent" "exists landing-gate"
[[ "$(tcount KPR-500 '# Landing Coherence Report')" == 1 ]] || th_fail "the staged report was posted twice"
gb="$(body KPR-500 '# Landing Gate')"; rb="$(body KPR-500 '# Landing Coherence Report')"
RID="$(python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
print([c for i in st["issues"] if i["identifier"]=="KPR-500" for c in i["comments"] if c["body"].startswith("# Landing Coherence Report")][-1]["id"])' "$TH_STATE")"
TSHA="$(shasum -a 256 <"$TH_TMP/transcript.txt" | cut -c1-64)"
TLEN="$(python3 -c 'import sys; print(len(open(sys.argv[1],encoding="utf-8").read().encode("utf-16-le"))//2)' "$TH_TMP/transcript.txt")"
RSHA="$(python3 -c 'import sys,hashlib; print(hashlib.sha256(open(sys.argv[1],encoding="utf-8").read().strip().encode()).hexdigest())' "$TH_TMP/report.md")"
for want in "- Staged report: \`$RID\` · Staged report sha256: \`$RSHA\`" "- Staged verdict: \`ALIGNED\` · Staged context sha256: \`$CTX\`" \
            "- Staged run id: \`$RUNID\` · Staged transcript sha256: \`$TSHA\` · Staged transcript length: \`$TLEN\`" "- Staged canon delta: none"; do
  [[ "$gb" == *"$want"* ]] || th_fail "the gate record lacks [$want]: $gb"
done
[[ "$rb" == *$'\n## Report\n\n'"$(cat "$TH_TMP/report.md")"* && "$rb" == *"Basis: \`transfer\`"* ]] || th_fail "the report record: $rb"
[[ "$rb$gb" != *TRANSCRIPT-BODY-NEVER-PUBLISHED* ]] || th_fail "the transcript was posted"

# --- PR, merge, verdict, event: each prefix, a fresh session at every seam ------
# (the local report and transcript are gone: the successor has records only)
rm -f "$TH_TMP/report.md" "$TH_TMP/transcript.txt"
tree_row 4 landing open-pr KPR-501 "every gate passed: open the PR"
V; expect 5 "the verdict before the merge" "names row 4 open-pr"
pr7 OPEN
tree_row 4 landing merge KPR-501 "the PR head is the candidate: merge"
[[ "$(tree_fact pr)" == 7 && "$(tree_fact pr-head)" == "$H501" && "$(tree_fact candidate)" == "$H501" ]] || th_fail "merge facts: $TREE_OUT"
# the merge itself (the driver's visible merge-commit merge)
M="$(tg_merge epic/kpr-500 epic/kpr-501)"
pr7 MERGED "$M"
tree_row 4 landing publish-verdict KPR-501 "crash after the merge: the verdict"
[[ "$(tree_fact landing-merge)" == "$M" ]] || th_fail "landing-merge fact: $TREE_OUT"
R landing-event KPR-501 --attempt "$A1" --evidence x; expect 5 "the event before the verdict" "names row 4 publish-verdict"
V --context "$CTX"; expect 2 "the transfer takes no local input" "belong to an audit"
V --verdict MATERIAL_DRIFT; expect 2 "never a failing verdict" "--verdict ALIGNED|MINOR_DRIFT|LEGITIMATE_DIVERGENCE"
V --verdict MINOR_DRIFT; expect 5 "a cross-check against the staged verdict" "is not the staged verdict ALIGNED"
V --executor "review-executor: coherence/2 model=x effort=y source=dispatch"; expect 5 "the executor is the gate's own round" "does not record --executor"
V --executor "review-executor: coherence/1"; expect 5 "a truncated executor prefix never publishes" "does not record --executor"
V --attempt la-x; expect 5 "another attempt" "not the publish-verdict of attempt la-x"
# a child-PR merge the landing merge does not reach is refused
SIDE="$(tg_commit side "a stray merge")"
tg_pr mokie/kpr-519 epic/kpr-501 19 MERGED "$SIDE" "$SIDE"
V; expect 5 "every child-PR merge SHA must stay reachable" "#19 into epic/kpr-501 are not reachable"
python3 - "$TH_TMP/prs.json" <<'PY'
import json, sys
json.dump([r for r in json.load(open(sys.argv[1])) if r["number"] != 19], open(sys.argv[1], "w"))
PY
for oid in "$M511" "$M512"; do git -C "$TH_REPO" merge-base --is-ancestor "$oid" "$M" || th_fail "a child merge is not reachable from $M"; done
# the staged report is pinned by its gate's sha256: an edited one never transfers
tedit "c=[c for c in iss['KPR-500']['comments'] if c['id']=='$RID'][0]; c['orig']=c['body']; c['body']=c['body']+'edited'"
V; expect 5 "an edited staged report never transfers" "missing or changed since its gate"
[[ "$TREE_OUT" == *"(the audit route)"* ]] || th_fail "a changed staged report is an audit case: $TREE_OUT"
tedit "c=[c for c in iss['KPR-500']['comments'] if c['id']=='$RID'][0]; c['body']=c.pop('orig')"
# Pre-PR r6: the idempotency read is the register's one Kind rule. A
# FABLE_MAKEUP entry with this Child and Attempt and its Kind on line 3 is a
# non-verdict, never this attempt's verdict (revert: the header-only
# `"Kind:" not in ls[1]` test read it as `exists landing-verdict`, and the
# verdict never posted).
tcomment KPR-500 "2026-10-11T22:59:00.000Z" "$(printf '%s\n' '# Decision Register Entry' "Child: KPR-501 · Attempt: ${A1}" 'Kind: FABLE_MAKEUP · Gate: review-final · Merge SHA: abc1234' '- r6 planted')"
tfault commentCreate strsuccess
V; expect 2 "D69: an unconfirmed verdict" "commentCreate was not confirmed"
V; expect 0 "the verdict publishes from the records alone" "posted landing-verdict on KPR-500"
V; expect 0 "the verdict is idempotent" "exists landing-verdict"
# (blanked in place, never removed: the fake numbers comment ids by count)
tedit "[c.update(body='r6 planted, blanked') for c in iss['KPR-500']['comments'] if '- r6 planted' in c['body']]"
vb="$(body KPR-500 '# Decision Register Entry')"
# the contract's transfer shape: the fixed-width header — the landing merge SHA
# first, the verdict, the receipt id (the coherence # Landing Gate's comment
# id), the candidate, the reviewed root head, the context hash —, the proposal
# line, the report verbatim, the review-executor: line and, last, the writer's
# one Dispatch transcript: line, its locator the ai-dispatch run (ruling 45a7ff2d)
COH="$(python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
cs=[c for i in st["issues"] if i["identifier"]=="KPR-500" for c in i.get("comments",[])
    if c["body"].startswith("# Landing Gate") and "- Step: `coherence`" in c["body"]]
print(cs[-1]["id"])' "$TH_STATE")"
REPORT="$(python3 -c 'import sys; print(sys.argv[1].split("\n## Report\n\n",1)[1].strip())' "$rb")"
head="$(printf '%s\n' "# Decision Register Entry" "" "Merge SHA: $M" "Verdict: ALIGNED" "Review receipt: $COH" \
  "Child head: $H501" "Epic head: $RH" "Context sha256: $CTX" "Child: KPR-501 · Attempt: $A1" "" \
  "Proposal: comment:$RID · Canon delta: none")"
TREF="sha256=$TSHA length=$TLEN locator=run:$RUNID"
[[ "$vb" == "$head"$'\n\n'"$REPORT"$'\n\n'"$EXL"$'\n\n'"Dispatch transcript: $TREF" ]] \
  || th_fail "the verdict entry is not the contract's transfer shape: $vb"
[[ "$vb" != *TRANSCRIPT-BODY-NEVER-PUBLISHED* ]] || th_fail "the transcript was published"
# the reader resolves the writer's transcript line (the last), never the report's
printf '%s\n' "$vb" >"$TH_TMP/entry.md"; tree_run tree-step.sh read-entry "$TH_TMP/entry.md"
[[ "$TREE_OUT" == *"merge=$M"* && "$TREE_OUT" == *"transcript=$TREF"* && "$TREE_OUT" == *"verdict=ALIGNED"* ]] \
  || th_fail "read-entry: $TREE_OUT"
# ...and the posted entry parses through the real register reader as intended
python3 -c 'import json,sys; print(json.dumps([{"id":"v1","body":sys.argv[1]}]))' "$vb" >"$TH_TMP/posted.json"
rr="$(python3 "$TH_FIX/tree-register.py" "$TH_SRC/tree-step.sh" "$TH_TMP/posted.json")" || th_fail "the posted entry is unreadable: $rr"
[[ "$rr" == "KPR-501 ${M:0:8} ALIGNED flagged=False"$'\n'"unresolved=none" ]] || th_fail "the posted entry reads otherwise: $rr"
tree_row 4 landing record-event KPR-501 "crash after the verdict: tree-step.sh reads it, the event is next"
R landing-event KPR-501 --attempt "$A1" --evidence $'a\nb'; expect 2 "evidence is one line" "must be one line"
R landing-event KPR-501 --attempt "$A1" --evidence "gates: 5 records" --canon-delta "D7"; expect 0 "the event" "dependents=KPR-502"
R landing-event KPR-501 --attempt "$A1" --evidence x; expect 0 "the event is idempotent by attempt" "exists landing-event"
eb="$(body KPR-500 '# Sub-Epic Landed')"
for want in "- Landing merge SHA: \`$M\`" "- Attempt: \`$A1\`" "- Dependents: \`KPR-502\`"; do
  [[ "$eb" == *"$want"* ]] || th_fail "event body lacks [$want]: $eb"
done

# --- row 6: landed-in-parent everywhere, manifests archived, then the worktree --
tree_row 6 landed-followons label-landed KPR-501 "crash after the event: the labels"
R remove-worktree KPR-501; expect 5 "the worktree waits for the labels" "names row 6 label-landed for KPR-501"
R label-landed KPR-502; expect 5 "a sub-epic with no landed event" "no # Sub-Epic Landed for KPR-502"
tlabel KPR-501 landed-in-parent
tree_row 6 landed-followons label-landed KPR-511 "a descendant lacks it"
[[ "$(tree_fact landed-subepic)" == KPR-501 ]] || th_fail "row 6 fact: $TREE_OUT"
tfault issueAddLabel reject
R label-landed KPR-501; expect 2 "D69: an unconfirmed label" "issueAddLabel was not confirmed"
R label-landed KPR-501; expect 0 "landed-in-parent reaches every descendant" "labeled landed-in-parent on KPR-511,KPR-512"
for i in KPR-501 KPR-511 KPR-512; do [[ " $(tlabels "$i") " == *" landed-in-parent "* ]] || th_fail "$i lacks landed-in-parent"; done
R label-landed KPR-501; expect 0 "the labels are idempotent" "exists landed-in-parent on KPR-501 and its 2 descendant(s)"
wt501
WS="$(cd "$TH_TMP/wt-501" && pwd -P)"
mkdir -p "$WS/.keepur"; printf '{"ticket":"KPR-511"}\n' >"$WS/.keepur/dispatch-manifest-runS.jsonl"
tree_row 6 landed-followons remove-worktree KPR-501 "the worktree remains"
export CLAUDE_CONFIG_DIR="$TH_TMP/claude"; mkdir -p "$CLAUDE_CONFIG_DIR/projects"
export KPR_TELEMETRY_HOME="$TH_TMP/not-a-dir"; : >"$KPR_TELEMETRY_HOME"
R remove-worktree KPR-501; expect 2 "a failed archive removes nothing" "the worktree stays"
[[ "$TREE_OUT" == *"FileExistsError"* || "$TREE_OUT" == *"File exists"* ]] || th_fail "the archive failed for another reason: $TREE_OUT"
[[ -d "$WS" && -f "$WS/.keepur/dispatch-manifest-runS.jsonl" ]] || th_fail "the worktree went before its manifests were archived"
export KPR_TELEMETRY_HOME="$TH_TMP/telemetry"
R remove-worktree KPR-501; expect 0 "archive, then remove" "archived 1 manifest(s), removed worktree"
[[ -f "$KPR_TELEMETRY_HOME/manifests/wt-501__dispatch-manifest-runS.jsonl" ]] || th_fail "the manifest was not archived: $(ls -R "$KPR_TELEMETRY_HOME" 2>&1)"
[[ ! -d "$WS" ]] || th_fail "the worktree remains"
[[ -n "$(tg_head epic/kpr-501)" ]] || th_fail "the sub-epic branch went with the worktree"
R remove-worktree KPR-501; expect 0 "removal is idempotent" "exists no worktree"
# --- step 8: the verdict satisfies the root's set-difference; the clear; then 7 and 13
tree_row 6 landed-followons clear-coherence-pending KPR-500 "the landing verdict satisfies the root audit: the clear"
[[ "$(tree_fact coherence-unregistered)" == none ]] || th_fail "root audit: $TREE_OUT"
R clear-coherence-pending KPR-500; expect 0 "§ 6 step 8" "cleared coherence-pending on KPR-500 (row 6)"
tree_row 7 revalidate pair KPR-502 "§ 6 step 9: the dependent's revalidation"
tcomment KPR-502 "2026-10-11T23:00:00.000Z" "$(trec reval dep=KPR-502 up=KPR-501 event="landed:$M" verdict=HOLDS)"
tree_row 13 sync-main sync KPR-500 "the landing hands on to child 3's main sync"

# --- a squash keeps no child merge: never published ---------------------------
open501; A=""
passall
SQ="$(tg_commit epic/kpr-500 "squash of epic/kpr-501")"
pr7 MERGED "$SQ"
tree_row 4 landing publish-verdict KPR-501 "a squash-merged PR"
V; expect 5 "a squash is no merge commit of the candidate" "is not a merge commit of the candidate"
AU; expect 5 "no audit repairs a squash (the child merges are lost)" "is not a merge commit of the candidate"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "a squash's verdict was posted"
# --- the transfer proof: the reviewed root head is the first parent, the merged tree the candidate's
# a merge of the candidate onto a root head the review never saw (the squash moved epic/kpr-500)
MV="$(tg_merge epic/kpr-500 epic/kpr-501)"
[[ "$(git -C "$TH_WORK" rev-parse "$MV^2")" == "$H501" && "$(git -C "$TH_WORK" rev-parse "$MV^1")" != "$RH" ]] \
  || th_fail "fixture: the moved-root merge"
pr7 MERGED "$MV"
tree_row 4 landing publish-verdict KPR-501 "a merge onto an unreviewed root head"
V; expect 5 "the first parent must be the attempt's reviewed root head" "is not the reviewed root head $RH of attempt $A1"
# parents [reviewed root head, candidate], but a tree no review saw (an evil merge)
blob="$(printf 'unreviewed\n' | git -C "$TH_WORK" hash-object -w --stdin)"
evtree="$(printf '100644 blob %s\tunreviewed.txt\n' "$blob" | git -C "$TH_WORK" mktree)"
EV="$(git -C "$TH_WORK" commit-tree "$evtree" -p "$RH" -p "$H501" -m "an evil merge")"
git -C "$TH_WORK" push -q origin "$EV:refs/heads/evil" 2>/dev/null
pr7 MERGED "$EV"
tree_row 4 landing publish-verdict KPR-501 "an evil merge of the reviewed parents"
V; expect 5 "the merged tree must be the reviewed candidate's" "tree is not the reviewed candidate"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "an unreviewed merged result's verdict was posted"
[[ " $(tlabels KPR-500) " == *" coherence-pending "* ]] || th_fail "an unproven transfer cleared coherence-pending"
# --- final r1: the unproven transfer's repair (review/child-review-contract.md):
# coherence-pending stays, and the hard Frontier audit of the actual merged
# result publishes in place of the transferred report, marked as an audit
pr7 MERGED "$MV"
tree_row 4 landing publish-verdict KPR-501 "the merge onto an unreviewed root head awaits its audit"
V; expect 5 "the transfer refusal names the audit route" "(the audit route)"
AU --run-id ""; expect 2 "the audit publishes its own round" "--run-id is required"
AU --executor "audit/1"; expect 2 "the audit's executor is its verbatim line" "audit round's verbatim \`review-executor:\` line"
printf '%s\n' "## Audit" "" "Kind: MODE" >"$TH_TMP/audit.md"
AU; expect 5 "the audit's entry is read by the register reader too" "the composed entry"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 && "$(tcount KPR-500 '# Landing Coherence Report')" == 1 ]] \
  || th_fail "a refused audit left a record"
rm -f "$TH_TMP/audit.md"
AU; expect 0 "the audit publishes" "basis=audit"
AU; expect 0 "the audit is idempotent" "exists landing-verdict"
ab="$(body KPR-500 '# Decision Register Entry')"
ARID="$(python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
print([c for i in st["issues"] if i["identifier"]=="KPR-500" for c in i["comments"] if c["body"].startswith("# Landing Coherence Report") and "Basis: `audit`" in c["body"]][-1]["id"])' "$TH_STATE")"
for want in $'Merge SHA: '"$MV"$'\nVerdict: MINOR_DRIFT\nReview receipt: '"$ARID" "Epic head: $SQ" "Child: KPR-501 · Attempt: $A1 · Basis: audit" \
            "- Canon: D7 holds." "review-executor: audit/1" "Proposal: comment:$ARID" "locator=run:20261011T130000Z-4343-2"; do
  [[ "$ab" == *"$want"* ]] || th_fail "the audit entry lacks [$want]: $ab"
done
tree_row 4 landing record-event KPR-501 "the audit's entry stands for the verdict: the event is next"

# --- final r1: the root fence — a root moved out-of-band abandons before any merge
open501; A=""
passall
OOB="$(tg_commit epic/kpr-500 "an out-of-band root push")"
tree_row 4 landing abandon KPR-501 "the root moved before the PR: abandon"
[[ "$(tree_fact route)" == moved-root && "$(tree_fact root-pushed)" == "$OOB" ]] || th_fail "moved-root facts: $TREE_OUT"
pr7 OPEN
tree_row 4 landing abandon KPR-501 "the root moved with the PR open: abandon, never merge"
R landing-abandon KPR-501 --attempt "$A1" --reason "root moved: epic/kpr-500 is $OOB, not the attempt's root head"
expect 0 "the moved root abandons" "posted landing-abandon"
tree_row 4 landing clear-coherence-pending KPR-501 "the abandoned attempt's trailing clear"

# --- review r3: the merge postcondition again before publication -------------
# a valid landing merge (reviewed parents, the candidate's tree, every child
# merge reachable), the PR MERGED with it, then a crash before verify-merge.sh
# and a root reset: the pushed root lacks the landed code, nothing publishes
open501; A=""
passall
M3="$(tg_merge epic/kpr-500 epic/kpr-501)"
pr7 MERGED "$M3"
git -C "$TH_REPO" fetch -q origin   # the root checkout saw the merge before the crash
git -C "$TH_WORK" push -q --force origin "$RH:refs/heads/epic/kpr-500" 2>/dev/null
tree_row 4 landing publish-verdict KPR-501 "a landing merge absent from the pushed root"
[[ "$(tree_fact pr)" == 7 && "$(tree_fact landing-merge)" == "$M3" ]] || th_fail "postcondition facts: $TREE_OUT"
V; expect 5 "a landing merge the pushed root lacks never publishes" "is not verified on epic/kpr-500"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "a verdict for a merge the root lacks was posted"
[[ " $(tlabels KPR-500) " == *" coherence-pending "* ]] || th_fail "the refused publication cleared coherence-pending"
git -C "$TH_WORK" push -q --force origin "$M3:refs/heads/epic/kpr-500" 2>/dev/null
V; expect 0 "the postcondition holds: published" "posted landing-verdict on KPR-500"
# the event rechecks it too
git -C "$TH_WORK" push -q --force origin "$RH:refs/heads/epic/kpr-500" 2>/dev/null
tree_row 4 landing record-event KPR-501 "the verdict published, then the root reset"
R landing-event KPR-501 --attempt "$A1" --evidence x; expect 5 "no event for a merge the pushed root lacks" "is not verified on epic/kpr-500"
[[ "$(tcount KPR-500 '# Sub-Epic Landed')" == 0 ]] || th_fail "an event for a merge the root lacks was posted"
git -C "$TH_WORK" push -q --force origin "$M3:refs/heads/epic/kpr-500" 2>/dev/null
R landing-event KPR-501 --attempt "$A1" --evidence x; expect 0 "the postcondition holds: the event" "posted landing-event"

# --- final r2 (A1): Linear rewrites the staged report on create; the gate
# re-checks the read-back and records its sha256, never the input's ----------
open501; A=""
upto
gcount() { python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
print(sum(1 for i in st["issues"] if i["identifier"]=="KPR-500" for c in i.get("comments",[])
          if c["body"].startswith("# Landing Gate") and "- Step: `coherence`" in c["body"]))' "$TH_STATE"; }
# a report the normalization makes unreadable is refused, with no gate record
report "- Note: plain"
tedit "st['rewrite'] = [['- Note: plain', 'Kind: MODE']]"
GC; expect 5 "a read-back the register reader refuses" "the composed entry"
[[ "$(gcount)" == 0 ]] || th_fail "a refused read-back left a coherence gate record"
# a readable rewrite stages: the recorded sha256 is the read-back's
report
tedit "st['rewrite'] = [['D7: the resolver contract', 'D7 — the resolver contract']]"
GC; expect 0 "a normalized but readable report stages" "outcome=pass"
[[ "$(gcount)" == 1 ]] || th_fail "the normalized pass recorded $(gcount) coherence gates"
gb="$(body KPR-500 '# Landing Gate')"; rb="$(body KPR-500 '# Landing Coherence Report')"
BACK="$(python3 -c 'import sys; print(sys.argv[1].split("\n## Report\n\n",1)[1].strip(), end="")' "$rb")"
[[ "$BACK" == *"D7 — the resolver contract"* ]] || th_fail "the fake did not rewrite the report: $rb"
BSHA="$(printf '%s' "$BACK" | shasum -a 256 | cut -c1-64)"
ISHA="$(python3 -c 'import sys; print(open(sys.argv[1]).read().strip(), end="")' "$TH_TMP/report.md" | shasum -a 256 | cut -c1-64)"
[[ "$BSHA" != "$ISHA" ]] || th_fail "the rewrite left the report's sha256 unchanged"
[[ "$gb" == *"Staged report sha256: \`$BSHA\`"* ]] || th_fail "the gate records not the read-back's sha256 ($BSHA): $gb"
tedit "st.pop('rewrite', None)"

# --- final r3 (A1): the audit route's refusals. An out-of-band merge of the
# candidate before any coherence pass is never published: row 4 names the
# coherence gate first (no step past a gate with no record), so the
# no-coherence-pass refusal is the writer's own fail-closed backstop
open501; A=""
upto
M4="$(tg_merge epic/kpr-500 epic/kpr-501)"
pr7 MERGED "$M4"
tree_row 4 landing gate:coherence KPR-501 "an out-of-band merge with no coherence pass: the coherence gate first"
V; expect 5 "no publication before the coherence gate" "names row 4 gate:coherence"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "a merge with no coherence pass was published"
# the other two audit-route refusals: an incomplete staged transfer, no reviewed root head
open501; A=""
passall
M5="$(tg_merge epic/kpr-500 epic/kpr-501)"
pr7 MERGED "$M5"
tree_row 4 landing publish-verdict KPR-501 "a coherence pass whose staged fields were lost"
tedit "import re
for c in iss['KPR-500']['comments']:
    if c['body'].startswith('# Landing Gate') and '- Step: \`coherence\`' in c['body']:
        c['body'] = re.sub(r'(?m)^- Staged run id: .*\n', '', c['body'])"
V; expect 5 "an incomplete staged transfer" "staged no complete transfer"
[[ "$TREE_OUT" == *"(the audit route)"* ]] || th_fail "the incomplete-staging refusal does not name the audit route: $TREE_OUT"
tedit "import re
for c in iss['KPR-500']['comments']:
    if c['body'].startswith('# Landing Attempt'):
        c['body'] = re.sub(r'(?m)^- Root head: .*$', '- Root head: \`none\`', c['body'])"
V; expect 5 "an attempt with no reviewed root head" "records no reviewed root head"
[[ "$TREE_OUT" == *"(the audit route)"* ]] || th_fail "the no-root-head refusal does not name the audit route: $TREE_OUT"
[[ "$(tcount KPR-500 '# Decision Register Entry')" == 0 ]] || th_fail "an unproven transfer's verdict was posted"

# --- KPR-1009: the landing reads name the audited repository, never GH_REPO ---
# gh resolves a PR URL selector, then --repo, then GH_REPO, then the checkout
# (gh's documented precedence: -R/--repo overrides GH_REPO; a PR URL names its
# own repository). The stub's decoy is armed by $TH_TMP/gh.decoy, so only this
# case sees it. The decoy's PR #7 is open, and its PR #99 is a merged PR into
# epic/kpr-501, the base the writer's merged-into read queries, whose merge the
# landing merge does not contain: either would stop a bare-number or
# unbound-list read (a refusal, never a publication).
open501; A=""
passall
M6="$(tg_merge epic/kpr-500 epic/kpr-501)"
pr7 MERGED "$M6"
STRAY="$(tg_commit epic/kpr-stray "a merge the landing merge lacks")"
printf 'decoy/other\n' >"$TH_TMP/gh.decoy"
python3 - "$TH_TMP/decoy-prs.json" "$STRAY" <<'PY'
import json, sys
json.dump([{"head": "epic/kpr-501", "base": "epic/kpr-500", "number": 7, "state": "OPEN", "headRefOid": "1" * 40, "mergeCommit": None},
           {"head": "epic/kpr-stray", "base": "epic/kpr-501", "number": 99, "state": "MERGED", "headRefOid": "2" * 40,
            "mergeCommit": {"oid": sys.argv[2]}}], open(sys.argv[1], "w"))
PY
: >"$TH_TMP/gh.calls"
export GH_REPO=decoy/other
tree_row 4 landing publish-verdict KPR-501 "the landing merge, with GH_REPO naming a decoy"
V; expect 0 "a decoy GH_REPO never redirects the verdict" "posted landing-verdict on KPR-500"
tree_row 4 landing record-event KPR-501 "the verdict published, GH_REPO a decoy"
R landing-event KPR-501 --attempt "$A1" --evidence x; expect 0 "a decoy GH_REPO never redirects the event" "posted landing-event"
unset GH_REPO
# every gh call both publications made names the audited repository
python3 - "$TH_TMP/gh.calls" <<'PY' || th_fail "a landing publication made a gh call that does not name the audited repository"
import json, re, sys
bound, url = "github.com/keepur/fixture", re.compile(r"https://github\.com/keepur/fixture/pull/\d+")
calls = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
assert calls, "no gh calls were logged"
bad = [c for c in calls if not (("--repo" in c and c[c.index("--repo") + 1] == bound) or any(url.fullmatch(x) for x in c))]
assert not bad, bad
assert any(c[:2] == ["pr", "view"] for c in calls) and any(c[:2] == ["pr", "list"] for c in calls), calls
PY
rm -f "$TH_TMP/gh.decoy" "$TH_TMP/decoy-prs.json"

echo "PASS test-tree-landing-merge"
