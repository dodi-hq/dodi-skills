#!/usr/bin/env bash
# KPR-785 Task 2.3 — tree-write.sh, the one fenced, order-refusing writer of a
# nested program's records and record-dependent labels (KPR-774 § 11), for this
# child's writes: the sub-epic start sequence (draft, outline-check verdict,
# self-signed record or signoff request, then the label) and the sub-epic's
# ready-to-land record and label. Every write refuses when the fence fails
# (exit 5), refuses out of order for each predecessor rule (exit 5), is
# idempotent by its record's key, and counts only a Linear-confirmed mutation:
# an unconfirmed one is exit 2, never success (D69). Offline: fake Linear
# (tree-harness.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
trap tree_teardown EXIT
PKG="$(mktemp)"; REQ="$(mktemp)"; trap 'tree_teardown; rm -f "$PKG" "$REQ"' EXIT
printf 'TL;DR: sub-epic 501 delivers the resolver.\n\n## Key Points\n- a point\n' >"$PKG"
printf '# Epic Signoff Request (Gate 1)\n\nEpic: `KPR-501`\n\n## TL;DR\n\nmisses: one\n' >"$REQ"
SHA="$(shasum -a 256 "$PKG" | cut -d' ' -f1)"
tw() { tree_run tree-write.sh "$@"; }
expect() {  # <rc> <label> <output substring>
  [[ "$TREE_RC" == "$1" ]] || th_fail "$2: exit $TREE_RC, want $1; output: $TREE_OUT"
  [[ -z "${3:-}" || "$TREE_OUT" == *"$3"* ]] || th_fail "$2: output lacks [$3]: $TREE_OUT"
}
fresh() { tree_teardown; tree_setup program; tclaim KPR-500 runR; }

# --- the fence: no claim, a foreign claim, the wrong epic's claim ------------
fresh; tedit "iss['KPR-500']['comments'] = []"
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"
expect 5 "fence: no claim" "does not pass the fence"
tclaim KPR-500 runF; tclaim KPR-500 runR
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"
expect 5 "fence: a foreign claim is the oldest fresh one"
[[ "$(tcount KPR-501 '# Sub-Epic Gate 1 Draft')" == 0 && "$(tmutations)" == 0 ]] || th_fail "fence: something was written"

# --- the pair: the caller is the sub-epic's root; ready-to-land is the sub-epic's own
fresh; tedit "st['issues'] += [{'identifier': 'KPR-600', 'labels': ['epic', 'epic-signed-off']}, {'identifier': 'KPR-601', 'parent': 'KPR-600', 'labels': ['epic']}]"
tclaim KPR-600 runR
tw draft KPR-501 --epic KPR-600 --run runR --package-file "$PKG"; expect 5 "pair: another tree's root" "not a sub-epic of KPR-600"
tw draft KPR-500 --epic KPR-500 --run runR --package-file "$PKG"; expect 5 "pair: a root is no sub-epic" "is a root"
tw draft KPR-1 --epic KPR-500 --run runR --package-file "$PKG"; expect 5 "pair: a flat epic" "is a flat-epic"
tw ready-to-land KPR-501 --epic KPR-500 --run runR --head 1234567 --root-head 1234567 --evidence ok
expect 5 "pair: ready-to-land is written by the sub-epic's own driver" "--epic must be KPR-501"

# --- start sequence, SELF_SIGN: each write after its predecessor, idempotent ---
fresh
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict SELF_SIGN
expect 5 "order: a verdict before any draft" "no # Sub-Epic Gate 1 Draft"
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG" --outline "scope in: resolver"
expect 0 "draft" "draft-sha=$SHA"
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"
expect 0 "draft: idempotent by its sha256" "exists draft"
[[ "$(tcount KPR-501 '# Sub-Epic Gate 1 Draft')" == 1 ]] || th_fail "draft: re-posted"
tw self-signed KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --root-signoff link
expect 5 "order: self-signed before the verdict" "no SELF_SIGN # Outline Check"
tw label-signed-off KPR-501 --epic KPR-500 --run runR
expect 5 "order: the label before the self-signed record" "the record comes before the label"
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha 0123456789abcdef --verdict SELF_SIGN
expect 5 "order: a verdict for another draft" "is not the newest draft's"
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict SELF_SIGN --executor "review-executor: outline-check/1"
expect 0 "outline-check" "verdict=SELF_SIGN"
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict ESCALATE
expect 0 "outline-check: a verdict for the current draft is reused, never re-run" "exists outline-check on KPR-501 verdict=SELF_SIGN"
tw signoff-request KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --body-file "$REQ"
expect 5 "order: a signoff request needs an ESCALATE verdict" "no ESCALATE"
# a later conflicting verdict comment for the same draft never overrides the first
tcomment KPR-501 "2026-10-13T00:00:00.000Z" "$(trec check sub=KPR-501 sha="$SHA" verdict=ESCALATE)"
tw signoff-request KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --body-file "$REQ"
expect 5 "order: the first verdict for a draft stands" "no ESCALATE"
tw self-signed KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --root-signoff "https://linear.app/x/comment/sig"
expect 0 "self-signed" "posted self-signed"
tw self-signed KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --root-signoff link
expect 0 "self-signed: idempotent" "exists self-signed"
tw label-signed-off KPR-501 --epic KPR-500 --run runR
expect 0 "label-signed-off" "labeled epic-signed-off on KPR-501"
tw label-signed-off KPR-501 --epic KPR-500 --run runR
expect 0 "label-signed-off: idempotent" "exists epic-signed-off"
[[ "$(tlabels KPR-501)" == "epic epic-signed-off" ]] || th_fail "label-signed-off: labels $(tlabels KPR-501)"
# Review r3 (D76): the label read is complete past one window; the label
# already on a wide-label issue past the first 250 reads as present, never as a
# partial read (exit 2) or a missing label.
tedit "iss['KPR-501']['labels'] = ['w%03d' % n for n in range(260)] + ['epic', 'epic-signed-off']"
tw label-signed-off KPR-501 --epic KPR-500 --run runR
expect 0 "review r3: a wide-label issue's label past one window" "exists epic-signed-off"
tedit "iss['KPR-501']['labels'] = ['epic', 'epic-signed-off']"
[[ "$(tcount KPR-501 '# Outline Check')" == 2 ]] || th_fail "start sequence: the verdict was re-posted (one ours, one injected)"
[[ "$(tcount KPR-501 '# Gate 1 Self-Signed')" == 1 ]] || th_fail "start sequence: the self-signed record was re-posted"
body="$(python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print([c["body"] for i in st["issues"] if i["identifier"]=="KPR-501" for c in i["comments"] if c["body"].startswith("# Gate 1 Self-Signed")][0])' "$TH_STATE")"
[[ "$body" == *"Sub-epic: \`KPR-501\` · Root: \`KPR-500\` · Draft sha256: \`$SHA\`"* ]] || th_fail "self-signed: header: $body"
# the evaluator reads what the writer wrote: the sequence is complete, the
# sub-epic running (KPR-869 § 6: no row 5)
tree_git; tg_branch epic/kpr-500 main
tree_row 18 none - KPR-501 "the writer's records satisfy the evaluator"
[[ "$body" == *"- Root Gate 1 signoff: https://linear.app/x/comment/sig"* && "$body" == *"- Outline: the root Gate 1 outline"* ]] \
  || th_fail "self-signed: an ordinary sub-epic credits the root signoff: $body"

# --- final r2 A8: a corrective sub-epic (`Tree hold:`) credits the ruling's outline
fresh
tedit "iss['KPR-501']['description'] = 'Corrective.\\n\\n- Tree hold: \`sync:abcdef123456\`\\n\\n## Outline (from the ruling)\\n\\nScope in: x.'"
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"; expect 0 "corrective: draft"
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict SELF_SIGN; expect 0 "corrective: verdict"
tw self-signed KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --root-signoff "https://linear.app/x/comment/ruling"
expect 0 "corrective: self-signed" "posted self-signed"
python3 - "$TH_STATE" <<'PY' || th_fail "corrective: the records credit the root Gate 1 outline"
import json, sys
st = json.load(open(sys.argv[1]))
cs = [c["body"] for i in st["issues"] if i["identifier"] == "KPR-501" for c in i["comments"]]
d = [b for b in cs if b.startswith("# Sub-Epic Gate 1 Draft")][0]
s = [b for b in cs if b.startswith("# Gate 1 Self-Signed")][0]
want = "the ruling's outline on tree hold sync:abcdef123456"
assert want in d and "root Gate 1 outline" not in d, d
assert want in s and "root Gate 1" not in s and "- Ruling: https://linear.app/x/comment/ruling" in s, s
PY

# --- start sequence, ESCALATE: request then label ---------------------------
fresh
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"; expect 0 "escalate: draft"
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict ESCALATE --misses "a child outside the outline"
expect 0 "escalate: verdict" "verdict=ESCALATE"
tw self-signed KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --root-signoff link
expect 5 "order: no self-signed record on ESCALATE" "no SELF_SIGN"
tw label-awaiting-signoff KPR-501 --epic KPR-500 --run runR
expect 5 "order: the label before the request" "the record comes before the label"
printf 'not a request\n' >"$REQ.bad"
tw signoff-request KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --body-file "$REQ.bad"
expect 2 "signoff-request: the body must be today's request" "must open with"
rm -f "$REQ.bad"
tw signoff-request KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --body-file "$REQ"
expect 0 "signoff-request" "posted signoff-request"
tw signoff-request KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --body-file "$REQ"
expect 0 "signoff-request: idempotent" "exists signoff-request"
tw label-awaiting-signoff KPR-501 --epic KPR-500 --run runR
expect 0 "label-awaiting-signoff" "labeled awaiting-epic-signoff"
tw label-signed-off KPR-501 --epic KPR-500 --run runR
expect 5 "order: ESCALATE never self-signs" "the record comes before the label"

# --- ready-to-land: record, then label; refused under a root tree hold -------
fresh; tlabel KPR-501 epic-signed-off; tclaim KPR-501 runS
tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1
expect 5 "order: the label before the record" "the record comes before the label"
tw ready-to-land KPR-501 --epic KPR-501 --run runR --head abcdef1 --root-head 1234567 --evidence ok
expect 5 "fence: the sub-epic's claim, not the root's run" "does not pass the fence"
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1 --root-head 1234567 --evidence "bash ci.sh exit 0"
expect 0 "ready-to-land" "posted ready-to-land on KPR-501"
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1 --root-head 1234567 --evidence ok
expect 0 "ready-to-land: idempotent by head" "exists ready-to-land"
tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head 9999999
expect 5 "order: the newest record names another head" "does not name head 9999999"
tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1
expect 0 "label-ready-to-land" "labeled ready-to-land on KPR-501"
fresh; tlabel KPR-501 epic-signed-off; tclaim KPR-501 runS
tcomment KPR-500 "2026-10-11T04:00:00.000Z" "$(trec hold key=sync:abcdef1 scope=tree)"
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1 --root-head 1234567 --evidence ok
expect 5 "hold: a root tree hold blocks the hand-back" "unresolved tree hold"
tcomment KPR-500 "2026-10-11T04:00:00.000Z" "$(trec hold key=reval:abc1234:KPR-502 scope=dependent:KPR-502)"
tcomment KPR-500 "2026-10-11T04:01:00.000Z" "$(trec ruling key=sync:abcdef1 outcome=approve)"
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1 --root-head 1234567 --evidence ok
expect 0 "hold: a dependent: hold does not block it" "posted ready-to-land"

# --- D69: an unconfirmed mutation is exit 2, never success; a repeat converges
for kind in reject null nosuccess strsuccess noid; do
  fresh; tfault commentCreate "$kind"
  tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"
  expect 2 "D69 commentCreate $kind" "commentCreate was not confirmed"
  [[ "$TREE_OUT" != *posted* && "$(tcount KPR-501 '# Sub-Epic Gate 1 Draft')" == 0 ]] || th_fail "D69 $kind: reported or wrote: $TREE_OUT"
done
fresh; tfault commentCreate reject applied
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"; expect 2 "D69: a rejected answer whose write landed"
tw draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"; expect 0 "D69: the repeat converges by key" "exists draft"
fresh; tlabel KPR-501 epic-signed-off; tclaim KPR-501 runS
tw ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1 --root-head 1234567 --evidence ok; expect 0 "D69 label: record"
for kind in reject null nosuccess strsuccess; do
  tfault issueAddLabel "$kind"
  tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1
  expect 2 "D69 issueAddLabel $kind" "issueAddLabel was not confirmed"
done
[[ "$(tlabels KPR-501)" == "epic epic-signed-off" ]] || th_fail "D69 label: applied: $(tlabels KPR-501)"
tw label-ready-to-land KPR-501 --epic KPR-501 --run runS --head abcdef1; expect 0 "D69 label: confirmed" "labeled ready-to-land"

# --- KPR-796 § 10: the tree-hold ruling route ----------------------------------
# Wiring: a reval: reject whose dependent is cancelled with no event yet names
# cancelled-event (a crash after cancel-subepic), with the dependent.
RK="reval:KPR-502:KPR-503"
fresh; tedit "iss['KPR-502']['state'] = 'canceled'; iss['KPR-503']['state'] = 'canceled'"
tcomment KPR-500 "2026-10-11T04:00:00.000Z" "$(trec hold key=$RK scope=dependent:KPR-503)"
tree_run tree-step.sh ruling KPR-500 --key "$RK" --outcome reject --run runR --repo "$TH_TMP"
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == step=cancelled-event && "$(tree_fact dependent)" == KPR-503 \
   && "$(tree_fact type)" == reval && "$(tree_fact class)" == reject ]] || th_fail "KPR-796 § 10: the crash after cancel-subepic: $TREE_RC $TREE_OUT"
# The writer: the RULING is refused before each earlier effect of its held
# route, naming the write that comes first (revert check: with the cancelled-
# state check removed, the first refusal names cancelled-event instead).
RW() { tw ruling KPR-500 --epic KPR-500 --run runR --repo "$TH_TMP" "$@"; }
TAB=$'\t'
body() {  # <issue> <header> : the newest such comment's body
  python3 -c 'import json,sys; st=json.load(open(sys.argv[1]))
cs=[c for i in st["issues"] if i["identifier"]==sys.argv[2] for c in i.get("comments",[]) if c["body"].startswith(sys.argv[3])]
print(sorted(cs, key=lambda c: (c["createdAt"], c["id"]))[-1]["body"] if cs else "")' "$TH_STATE" "$1" "$2"
}
rulings() { tcount KPR-500 '# Decision Register Entry'; }
fresh
tcomment KPR-500 "2026-10-11T04:00:00.000Z" "$(trec hold key=$RK scope=dependent:KPR-503)"
n0="$(rulings)"
RW --key "$RK" --outcome reject; expect 5 "ruling: a reval: reject before cancel-subepic" "names step=cancel-subepic"
tedit "iss['KPR-503']['state'] = 'canceled'"
RW --key "$RK" --outcome reject; expect 5 "ruling: a reval: reject before cancelled-event" "names step=cancelled-event"
RW --key "$RK" --outcome Reject; expect 5 "ruling: an outcome outside the set" "reason=route"
RW --key "reval:KPR-502:KPR-509" --outcome approve; expect 5 "ruling: no such hold" "reason=no-hold"
[[ "$(rulings)" == "$n0" ]] || th_fail "ruling: a refused RULING was posted"
tcomment KPR-500 "2026-10-11T04:05:00.000Z" "$(trec cancelled sub=KPR-503 key=$RK deps=none)"
RW --key "$RK" --outcome " reject "; expect 0 "ruling: the RULING, last" "posted ruling on KPR-500 key=$RK outcome=reject"
[[ "$(body KPR-500 '# Decision Register Entry')" == *"Kind: TREE_HOLD_RULING · Resolves: \`$RK\` · Outcome: \`reject\`"*"- Run id: \`runR\`"*"- Writes performed: \`cancel-subepic KPR-503\`, then \`cancelled-event KPR-503\`"* ]] \
  || th_fail "ruling: the entry's form: $(body KPR-500 '# Decision Register Entry')"
RW --key "$RK" --outcome reject; expect 0 "ruling: idempotent on a resolving RULING" "exists ruling on KPR-500 key=$RK"
[[ "$(rulings)" == "$((n0 + 1))" ]] || th_fail "ruling: exists posted again"
# A rootpr: redirect before its corrective; a landing: reject before its hand-back
# (its later corrective, strip, clear and mark prefixes are refused on the real
# hand-back fixture in test-tree-landing-handback.sh).
fresh
tcomment KPR-500 "2026-10-11T04:00:00.000Z" "$(trec hold key=rootpr:abcdef1 scope=tree)"
tcomment KPR-500 "2026-10-11T04:01:00.000Z" "$(trec hold key=landing:KPR-501:abcdef2 scope=tree)"
RW --key rootpr:abcdef1 --outcome redirect:corrective; expect 5 "ruling: a rootpr: redirect before its corrective" "names step=corrective-subepic"
RW --key landing:KPR-501:abcdef2 --outcome reject; expect 5 "ruling: a landing: reject before its hand-back" "names step=landing-handback"
# A malformed earlier RULING resolves nothing: the writer supersedes it.
tcomment KPR-500 "2026-10-11T04:02:00.000Z" "$(trec hold key=sync:abcdef3 scope=tree)"
tcomment KPR-500 "2026-10-11T04:03:00.000Z" "$(trec ruling key=sync:abcdef3 outcome=Approve)"
RW --key sync:abcdef3 --outcome approve; expect 0 "ruling: supersedes a malformed RULING" "posted ruling on KPR-500 key=sync:abcdef3"
tree_run epic-tree.sh holds KPR-500 --all
[[ "$(grep "^sync:abcdef3$TAB" <<<"$TREE_OUT")" == *"${TAB}resolved${TAB}approve" ]] || th_fail "ruling: the superseding RULING resolves: $TREE_OUT"
RW --key sync:abcdef3 --outcome "redirect:x · Resolves: sync:abcdef3"; expect 2 "ruling: an outcome cannot forge a field" "carries a \`Resolves:\` field segment"
# pre-PR r8: a sync: redirect that directs a corrective — the writer is given the
# evaluator's --corrective yes (ruling.md), so it checks the corrective's route:
# refused before the corrective, then the RULING records the corrective's write.
tcomment KPR-500 "2026-10-11T04:04:00.000Z" "$(trec hold key=sync:abcdef4 scope=tree)"
RW --key sync:abcdef4 --outcome redirect:corrective --corrective yes
expect 5 "ruling: a sync: redirect with a corrective, before it" "names step=corrective-subepic"
printf 'Scope in: the corrective.\n' >"$TH_TMP/outline-r8.md"
tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key sync:abcdef4 --title "Corrective: r8" --outline-file "$TH_TMP/outline-r8.md"
expect 0 "fixture: the sync: redirect's corrective" "filed corrective-subepic"
RW --key sync:abcdef4 --outcome redirect:corrective --corrective yes
expect 0 "ruling: a sync: redirect with a corrective, after it" "posted ruling on KPR-500 key=sync:abcdef4"
[[ "$(body KPR-500 '# Decision Register Entry')" == *"- Writes performed: \`corrective-subepic\` for \`sync:abcdef4\`"* ]] \
  || th_fail "ruling: the sync: corrective's write: $(body KPR-500 '# Decision Register Entry')"

# --- usage ------------------------------------------------------------------
tw draft KPR-501 --epic KPR-500 --run runR; expect 2 "usage: a required argument" "--package-file is required"
tw outline-check KPR-501 --epic KPR-500 --run runR --draft-sha "$SHA" --verdict MAYBE; expect 2 "usage: verdict enum"
tw bogus KPR-501 --epic KPR-500 --run runR; expect 2 "usage: an unknown write" "usage:"
# KPR-786: the usage names the main sync's writes and the root-sync strip (test-tree-sync*.sh, test-tree-root-sync.sh)
expect 2 "usage: the sync writes" "|discard|sync-merge|sync-review|sync-push|main-sync|sync-hold|corrective-subepic|strip-ready-to-land|"

# --- KPR-1009: every gh read in the tree scripts is bound (static) -----------
# A gh argv names --repo, and verify-merge.sh is handed the bound PR URL, never
# a bare number (tree-write.sh's bound_pr_url). Rejects 5720cb1c9's tree-write.sh.
python3 - "$TH_SRC/tree-write.sh" "$TH_SRC/tree-step.sh" <<'PY' || th_fail "a tree script reads gh without naming the audited repository"
import re, sys
def argv_at(src, i):
    """The balanced [...] argv list whose '[' is at src[i]."""
    depth = 0
    for j in range(i, len(src)):
        depth += {"[": 1, "]": -1}.get(src[j], 0)
        if depth == 0:
            return src[i:j + 1]
    raise SystemExit("unbalanced argv")
bad = []
for path in sys.argv[1:]:
    src = open(path).read()
    for m in re.finditer(r'\[\s*"gh"\s*,', src):
        if '"--repo"' not in argv_at(src, m.start()):
            bad.append("%s: gh argv without --repo: %s" % (path, argv_at(src, m.start())[:80]))
    for m in re.finditer(r'\[\s*"bash"\s*,\s*os\.path\.join\(HERE,\s*"verify-merge\.sh"\)\s*,', src):
        if not re.match(r'\s*bound_pr_url\(r,\s*pr\)\s*,', src[m.end():]):
            bad.append("%s: verify-merge.sh not given bound_pr_url(r, pr)" % path)
nv = sum(len(re.findall(r'"verify-merge\.sh"', open(p).read())) for p in sys.argv[1:3])
assert nv >= 1, "static check found no verify-merge.sh call"
if bad:
    raise SystemExit("\n".join(bad))
PY

echo "PASS test-tree-write"
