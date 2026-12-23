#!/usr/bin/env bash
# KPR-785 Task 2.2 — tree-step.sh, the one evaluator of the § Paths tables
# (KPR-774): each of rows 1–27 for a fixture of its durable state; the hold
# filter, first match and the catch-alls; the first missing step of each
# sequence (start, landing attempt and gate, hand-back, landed follow-ons);
# routing of every recorded gate outcome; the predicates it owns (active,
# running, unblocked, root head contained, unrecorded sync, backstop due, the
# root PR's preconditions and delta range);
# the work= value per row (a row-18 or row-21 answer is `none`); and that it
# writes nothing. Prior Recs: a completed ESCALATE path never matches row 10;
# row 20 reads "landed or cancelled". 2026-10-11 Recs: an attempt closed by a
# hold, abandon or landed record still gets its trailing clear, a `landing:`
# hold closes only its own attempt (approve, then a new attempt on the same
# candidate, is no row-14 loop) (Rec 1); the review cap counts from the newest
# `# Ready To Land` (Rec 3). Offline: fake Linear (tree-harness.sh), temporary
# git repositories, a gh stub.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
trap tree_teardown EXIT
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z; commits are dated 2026-10-05
D="2026-10-11T"                    # comments a test adds: before the fake's clock

prog() {  # a fresh program: root branch cut from main with one commit
  tree_teardown; tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
}
running501() {  # 501 signed (running once active, KPR-869 § 6), its branch cut from the root head
  tlabel KPR-501 epic-signed-off
  tg_branch epic/kpr-501 epic/kpr-500; tg_commit epic/kpr-501 "501 work" >/dev/null
}
done501() {  # every 501 child merged (its PR into epic/kpr-501), each with a coherence verdict on 501
  tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
  tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
  tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
  tcomment KPR-501 "${D}02:00:00.000Z" "$(trec verdict child=KPR-511 sha=1111111)"
  tcomment KPR-501 "${D}02:01:00.000Z" "$(trec verdict child=KPR-512 sha=2222222)"
}
rtl501() {  # 501 ready to land at its pushed head: record, label
  H501="$(tg_head epic/kpr-501)"; RH="$(tg_head epic/kpr-500)"
  tcomment KPR-501 "${D}03:00:00.000Z" "$(trec rtl sub=KPR-501 head="$H501" roothead="$RH")"
  tlabel KPR-501 ready-to-land
}
attempt() {  # <attempt> <HH:MM> [cand]
  tcomment KPR-500 "${D}$2:00.000Z" "$(trec attempt sub=KPR-501 attempt="$1" cand="${3:-$H501}" roothead="$(tg_head epic/kpr-500)")"
}
gate() {  # <attempt> <HH:MM> <step> <outcome>
  tcomment KPR-500 "${D}$2:00.000Z" "$(trec gate sub=KPR-501 attempt="$1" cand="$H501" step="$3" outcome="$4")"
}
twt() {  # <dir> <branch> : a worktree of the test checkout on <branch>
  git -C "$TH_REPO" fetch -q origin
  git -C "$TH_REPO" worktree add -q "$1" "$2" 2>/dev/null
}
passall() {  # <attempt> <HH> : every gate step passes
  local i=0 s
  for s in regression review docs-sync make-up coherence; do gate "$1" "$2:1$i" "$s" pass; i=$((i + 1)); done
}

# --- rows 1, 19, 2: flat, start, shape -----------------------------------------
prog
tree_row 1 flat - - "row 1: a flat epic" KPR-1
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == - ]] || th_fail "row 1: work"
tree_row 19 start pickup KPR-501 "row 19: nothing active, 501 unblocked"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == dispatchable ]] || th_fail "row 19: work"
tree_eval KPR-511; [[ "$TREE_RC" == 1 ]] || th_fail "a ticket is not an epic: $TREE_RC"
tlabel KPR-501 epic-signed-off; tlabel KPR-502 epic-signed-off
tree_row 2 escalate - - "row 2: two active sub-epics"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "row 2: work"
act() { sed -n 's/^actionable=//p' <<<"$TREE_OUT"; }
[[ "$(act)" == escalate ]] || th_fail "review r2: row 2 is actionable=escalate, never the guard's no-work exit: $TREE_OUT"
# Review r2: row 2 binds a sub-epic too. 501 alone is row 24 (verify-and-record);
# a second active sub-epic makes the same tree row 2 for the root and for 501.
prog; running501; done501
tree_row 24 ready-to-land verify-and-record KPR-501 "review r2: one active sub-epic, done: row 24" KPR-501
[[ "$(act)" == yes ]] || th_fail "review r2: row 24 is actionable=yes: $TREE_OUT"
tlabel KPR-502 epic-signed-off
tree_row 2 escalate - - "review r2: two active sub-epics, the root" KPR-500
tree_row 2 escalate - - "review r2: two active sub-epics, the sub-epic escalates (no row 24 hand-off)" KPR-501
[[ "$(act)" == escalate && "$(tree_fact shape-error)" == *"2 active sub-epics"* ]] || \
  th_fail "review r2: the sub-epic's row 2: $TREE_OUT"
tree_row 2 escalate - - "review r2: two active sub-epics, the other sub-epic" KPR-502
prog
tedit "st['issues'].append({'identifier': 'KPR-599', 'parent': 'KPR-500', 'labels': []})"
tree_row 2 escalate - - "row 2: a non-epic child of the root"
[[ "$(tree_fact shape-error)" == *"non-epic child KPR-599"* ]] || th_fail "row 2: shape fact: $TREE_OUT"

# --- row 10 (start sequence) to row 5 to row 18: SELF_SIGN --------------------
prog
tcomment KPR-501 "${D}00:01:00.000Z" "$(trec draft sub=KPR-501 sha=aaaa1111)"
tree_row 10 start-sequence outline-check KPR-501 "row 10: draft, no verdict"
tcomment KPR-501 "${D}00:02:00.000Z" "$(trec check sub=KPR-501 sha=aaaa1111 verdict=SELF_SIGN)"
tree_row 10 start-sequence record-self-signed KPR-501 "row 10: SELF_SIGN, no record"
tcomment KPR-501 "${D}00:02:30.000Z" "$(trec check sub=KPR-501 sha=aaaa1111 verdict=ESCALATE)"
tree_row 10 start-sequence record-self-signed KPR-501 "row 10: the first verdict for a draft stands"
tcomment KPR-501 "${D}00:03:00.000Z" "$(trec selfsigned sub=KPR-501 sha=aaaa1111)"
tree_row 10 start-sequence label-signed-off KPR-501 "row 10: record, no label"
tlabel KPR-501 epic-signed-off
# KPR-869 § 6: row 5 retired: signed off is running, with no marker.
tree_row 18 none - KPR-501 "row 18: signed, no marker: running, not ready to land"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == none ]] || th_fail "row 18: work= must be none"
[[ "$(act)" == no ]] || th_fail "review r2: row 18 is actionable=no: $TREE_OUT"
# a newer draft is a new start sequence: the old verdict is never reused
prog
tcomment KPR-501 "${D}00:01:00.000Z" "$(trec draft sub=KPR-501 sha=aaaa1111)"
tcomment KPR-501 "${D}00:02:00.000Z" "$(trec check sub=KPR-501 sha=aaaa1111 verdict=SELF_SIGN)"
tcomment KPR-501 "${D}00:03:00.000Z" "$(trec draft sub=KPR-501 sha=bbbb2222)"
tree_row 10 start-sequence outline-check KPR-501 "row 10: a verdict keyed by an older draft"

# --- row 10 ESCALATE to row 17 (never row 10 once complete), then running ----
prog
tcomment KPR-501 "${D}00:01:00.000Z" "$(trec draft sub=KPR-501 sha=aaaa1111)"
tcomment KPR-501 "${D}00:02:00.000Z" "$(trec check sub=KPR-501 sha=aaaa1111 verdict=ESCALATE)"
tree_row 10 start-sequence signoff-request KPR-501 "row 10: ESCALATE, no request"
tcomment KPR-501 "${D}00:03:00.000Z" "$(trec request epic=KPR-501)"
tree_row 10 start-sequence label-awaiting-signoff KPR-501 "row 10: request, no label"
tlabel KPR-501 awaiting-epic-signoff
tree_row 17 none - KPR-501 "row 17: a completed ESCALATE path is pending-human, never row 10"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "row 17: work"
tunlabel KPR-501 awaiting-epic-signoff; tlabel KPR-501 epic-signed-off   # the human signs
tree_row 18 none - KPR-501 "KPR-869 § 6: the human signs: running, no row 5"

# --- sub-epic rows 27, 24, 25, 26, 23, 22 --------------------------------------
prog; running501
tree_row 27 drive - KPR-501 "row 27: children in flight" KPR-501
[[ "$(act)" == - ]] || th_fail "review r2: row 27 is actionable=-: $TREE_OUT"
done501
tree_row 24 ready-to-land verify-and-record KPR-501 "row 24: no Ready To Land for the head" KPR-501
H501="$(tg_head epic/kpr-501)"; RH="$(tg_head epic/kpr-500)"
tcomment KPR-501 "${D}03:00:00.000Z" "$(trec rtl sub=KPR-501 head="$H501" roothead="$RH")"
tree_row 24 ready-to-land label KPR-501 "row 24: the record, no label" KPR-501
tlabel KPR-501 ready-to-land
# KPR-869 § 6: row 25 retired: the record and the label hand it to the root.
tree_row 26 none - KPR-501 "row 26: labeled, no root marker: handed to the root" KPR-501
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == none ]] || th_fail "row 26: work"
tree_row 14 landing-attempt attempt KPR-501 "row 14: ready to land, root head contained"
# the root moves (a backstop sync): row 15 on the root, row 23 on the sub-epic
tg_commit epic/kpr-500 "root moved" >/dev/null
tree_row 15 handback-root-sync strip-ready-to-land KPR-501 "row 15: the head lacks the root head"
tunlabel KPR-501 ready-to-land
tree_row 23 merge-root-head merge KPR-501 "row 23: merged, clean, the root head missing" KPR-501
tg_merge epic/kpr-501 epic/kpr-500 >/dev/null
tree_row 24 ready-to-land verify-and-record KPR-501 "row 24: a new head needs its own record" KPR-501
# coherence not clean: a merged child without a verdict, or coherence-pending
prog; running501
tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
tcomment KPR-501 "${D}02:00:00.000Z" "$(trec verdict child=KPR-511 sha=1111111)"
tree_row 27 drive - KPR-501 "row 27: a merged child without a verdict" KPR-501
# Review r1: the set-difference is over merged child-PR SHAs and verdict
# entries' Merge SHA keys, never child names or bookkeeping entries.
tcomment KPR-501 "${D}02:00:30.000Z" "$(trec verdict child=KPR-512 sha=)"
tree_row 27 drive - KPR-501 "review r1: a verdict naming the child with no Merge SHA is not clean" KPR-501
[[ "$(tree_fact coherence-unregistered)" == 2222222bbbb ]] || th_fail "review r1: unregistered fact: $TREE_OUT"
tcomment KPR-501 "${D}02:00:40.000Z" $'# Decision Register Entry\n\nKind: FABLE_MAKEUP · Gate: `review-final` · Merge SHA: `2222222bbbb`\n\n## Session\n\n- Run id: `r1`\n'
tree_row 27 drive - KPR-501 "review r1: a Kind: entry keyed by the merge SHA never satisfies the audit" KPR-501
# KPR-1092 (D99): a SEAT_OVERRIDE entry, even one naming the merge SHA, is bookkeeping too: never a verdict.
tcomment KPR-501 "${D}02:00:45.000Z" $'# Decision Register Entry\n\n`Kind: SEAT_OVERRIDE` · Epic: `KPR-501` · Merge SHA: `2222222bbbb`\n\n- Seat: `frontier` -> `codex:gpt-6.3-astra@high`\n- Authorized-by: May via in-session direction\n- Operator words: route it\n'
tree_row 27 drive - KPR-501 "KPR-1092: a SEAT_OVERRIDE entry never satisfies the audit" KPR-501
[[ "$(tree_fact coherence-unregistered)" == 2222222bbbb ]] || th_fail "KPR-1092: the SEAT_OVERRIDE entry registered a verdict: $TREE_OUT"
tcomment KPR-501 "${D}02:01:00.000Z" "$(trec verdict child=KPR-512 sha=2222222 verdict=MINOR_DRIFT\ +\ GATE1_AMENDMENT)"
tree_row 27 drive - KPR-501 "row 27: an unresolved GATE1_AMENDMENT" KPR-501
ruling512() {  # <HH:MM:SS> : a RULING verdict entry resolving 2222222
  tcomment KPR-501 "${D}$1.000Z" $'# Decision Register Entry\n\nChild: `KPR-512` · Merge SHA: `2222222`\n\n## Verdict\n\n`RULING`\n\n## Ruling\n\n- Resolves Merge SHA: `2222222`\n- Outcome: `approve`\n'
}
ruling512 02:00:50
tree_row 27 drive - KPR-501 "review r1: a RULING older than the GATE1_AMENDMENT does not resolve it" KPR-501
[[ "$(tree_fact coherence-unresolved)" == 2222222 ]] || th_fail "review r1: unresolved fact: $TREE_OUT"
ruling512 02:02:00
tree_row 24 ready-to-land verify-and-record KPR-501 "review r1: a later RULING resolves it" KPR-501
tlabel KPR-501 coherence-pending
tree_row 27 drive - KPR-501 "row 27: coherence-pending on the sub-epic" KPR-501
tlabel KPR-501 landed-in-parent
tree_row 22 out-of-scope - KPR-501 "row 22: landed" KPR-501

# --- the hold filter: a root tree hold --------------------------------------
prog; running501; done501; rtl501
tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=sync:abcdef1 scope=tree)"
tree_row 11 none - - "row 11: under a tree hold, row 14 is not eligible"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "row 11: work"
tunlabel KPR-501 ready-to-land
tree_row 27 drive - KPR-501 "row 27: rows 24-25 are not eligible under a root tree hold" KPR-501
tcomment KPR-500 "${D}04:01:00.000Z" "$(trec ruling key=sync:abcdef1 outcome=approve)"
tree_row 24 ready-to-land label KPR-501 "the hold resolved: row 24 again" KPR-501
# a dependent: hold removes only that sub-epic from row 19
prog
tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=reval:abc1234:KPR-501 scope=dependent:KPR-501)"
tree_row 21 none - - "row 21: the only startable sub-epic is held"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == none ]] || th_fail "row 21: work= must be none"

# --- row 4: the landing attempt's first missing step and outcome routing ------
prog; running501; done501; rtl501
attempt a1 05:00
tree_row 4 landing apply-coherence-pending KPR-501 "row 4: attempt, no coherence-pending"
tlabel KPR-500 coherence-pending
tree_row 4 landing checkout KPR-501 "review r3: a gate step is due and the sub-epic has no worktree: check it out"
[[ "$(tree_fact route)" == no-worktree && "$(tree_fact candidate)" == "$H501" ]] || th_fail "review r3: checkout facts: $TREE_OUT"
twt "$TH_TMP/wt-501" epic/kpr-501
tree_row 4 landing gate:regression KPR-501 "row 4: no gate record"
gate a1 05:01 regression pass
tree_row 4 landing gate:review KPR-501 "row 4: resume at the first step with no record"
gate a1 05:02 review mechanical
tree_row 4 landing mechanical-fix KPR-501 "row 4: mechanical, head = candidate: redo the fix"
git -C "$TH_TMP/wt-501" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "unpushed fix"
tree_row 4 landing discard-subepic-commits KPR-501 "row 4: the fix worker's unpushed commits"
git -C "$TH_TMP/wt-501" reset -q --hard origin/epic/kpr-501
tg_commit epic/kpr-501 "mechanical fix" >/dev/null
git -C "$TH_TMP/wt-501" fetch -q origin; git -C "$TH_TMP/wt-501" reset -q --hard origin/epic/kpr-501
git -C "$TH_TMP/wt-501" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "second unpushed fix"
tree_row 4 landing discard-subepic-commits KPR-501 "review r1: the head moved, unpushed commits are discarded before the abandon"
git -C "$TH_TMP/wt-501" reset -q --hard origin/epic/kpr-501
tree_row 4 landing abandon KPR-501 "row 4: mechanical, the fix already pushed"
tcomment KPR-500 "${D}05:03:00.000Z" "$(trec abandoned sub=KPR-501 attempt=a1 cand="$H501")"
tree_row 4 landing clear-coherence-pending KPR-501 "row 4: abandoned, the trailing clear owed"
tunlabel KPR-500 coherence-pending
tree_row 14 landing-attempt attempt KPR-501 "row 14: a new attempt after the abandon"
H501="$(tg_head epic/kpr-501)"; attempt a2 05:04; tlabel KPR-500 coherence-pending
git -C "$TH_TMP/wt-501" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "stray unpushed"
tree_row 4 landing discard-subepic-commits KPR-501 "review r1: an open attempt discards unpushed sub-epic commits at any step"
git -C "$TH_TMP/wt-501" reset -q --hard origin/epic/kpr-501
tree_row 4 landing gate:regression KPR-501 "review r1: discarded: the attempt resumes"
# Review r3: the pushed sub-epic head moved past the candidate with no recorded
# outcome, the worktree clean on it: the attempt is no longer frozen, abandon it.
gate a2 05:05 regression pass
tg_commit epic/kpr-501 "pushed past the candidate" >/dev/null
git -C "$TH_TMP/wt-501" fetch -q origin; git -C "$TH_TMP/wt-501" reset -q --hard origin/epic/kpr-501
tree_row 4 landing abandon KPR-501 "review r3: the pushed head moved, no recorded outcome: abandon"
[[ "$(tree_fact route)" == moved-head && "$(tree_fact subepic-head)" == "$(tg_head epic/kpr-501)" ]] || th_fail "review r3: moved facts: $TREE_OUT"
git -C "$TH_TMP/wt-501" reset -q --hard "$H501"
tree_row 4 landing abandon KPR-501 "review r3: a checkout at the candidate never resumes a moved attempt"
# a recorded failure still routes first
gate a2 05:06 review judgment
tree_row 4 landing handback KPR-501 "review r3: a recorded judgment routes before the moved head"
for oc in judgment MATERIAL_DRIFT cap-exhausted GATE1_AMENDMENT GATE1_REFRESH; do
  prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
  attempt a1 05:00; gate a1 05:01 regression pass; gate a1 05:02 review pass; gate a1 05:03 docs-sync pass
  gate a1 05:04 make-up pass; gate a1 05:05 coherence "$oc"
  want=handback; [[ "$oc" == GATE1_* ]] && want=hold
  tree_row 4 landing "$want" KPR-501 "row 4: a recorded $oc outcome is routed before anything advances"
done
# r4: a coherence pass whose evidence names a Gate 1 flag (tree-write.sh refuses
# to record one) is the flag's hold, never a pass the PR and merge follow
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; gate a1 05:01 regression pass; gate a1 05:02 review pass; gate a1 05:03 docs-sync pass
gate a1 05:04 make-up pass
tcomment KPR-500 "${D}05:05:00.000Z" "$(trec gate sub=KPR-501 attempt=a1 cand="$H501" step=coherence outcome=pass evidence="ALIGNED + GATE1_REFRESH")"
tg_pr epic/kpr-501 epic/kpr-500 7 OPEN "$H501"
tree_row 4 landing hold KPR-501 "r4: a pass carrying GATE1_REFRESH holds, never merge"
[[ "$(tree_fact route)" == gate1-flag ]] || th_fail "r4: gate1-flag route: $TREE_OUT"
# r5: the recorded evidence is read with the register reader's semantics
# (read-evidence): an unsettled mention still holds (fail closed); a negated
# one, or a link naming one, is the pass it says
for ev in "ALIGNED GATE1_AMENDMENT" "ALIGNED, no GATE1_AMENDMENT" "findings https://x/no-GATE1_AMENDMENT.md"; do
  prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
  attempt a1 05:00; gate a1 05:01 regression pass; gate a1 05:02 review pass; gate a1 05:03 docs-sync pass
  gate a1 05:04 make-up pass
  tcomment KPR-500 "${D}05:05:00.000Z" "$(trec gate sub=KPR-501 attempt=a1 cand="$H501" step=coherence outcome=pass evidence="review-executor: coherence/1 x=y · $ev")"
  tg_pr epic/kpr-501 epic/kpr-500 7 OPEN "$H501"
  want=merge; [[ "$ev" == "ALIGNED GATE1_AMENDMENT" ]] && want=hold
  tree_row 4 landing "$want" KPR-501 "r5: a recorded pass [$ev] routes $want"
done
python3 - "$TH_TMP/prs.json" <<'PY'
import json, sys
json.dump([r for r in json.load(open(sys.argv[1])) if r["number"] != 7], open(sys.argv[1], "w"))
PY
# every gate passes: PR, candidate fence, merge, verdict, event
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
tree_row 4 landing open-pr KPR-501 "row 4: gates passed, no PR"
tg_pr epic/kpr-501 epic/kpr-500 7 OPEN "$H501"
tree_row 4 landing merge KPR-501 "row 4: the PR head is the candidate"
[[ "$(tree_fact pr)" == 7 && "$(tree_fact pr-url)" == https://github.com/keepur/fixture/pull/7 ]] || \
  th_fail "KPR-796 § 2: row 4's merge answer carries the PR's URL beside its number: $TREE_OUT"
# final r1: the root fence — a root moved off the attempt's root head abandons
# before the merge, which would land an unreviewed combination
RH0="$(tg_head epic/kpr-500)"; OOB="$(tg_commit epic/kpr-500 "out-of-band")"
tree_row 4 landing abandon KPR-501 "row 4: the root fence (the root moved)"
[[ "$(tree_fact route)" == moved-root && "$(tree_fact root-pushed)" == "$OOB" ]] || th_fail "moved-root facts: $TREE_OUT"
git -C "$TH_WORK" push -q --force origin "$RH0:refs/heads/epic/kpr-500" 2>/dev/null
tree_row 4 landing merge KPR-501 "row 4: the root back at the attempt's root head: merge"
python3 - "$TH_TMP/prs.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
for r in rows:
    if r["number"] == 7: r["headRefOid"] = "f" * 40
json.dump(rows, open(sys.argv[1], "w"))
PY
tree_row 4 landing abandon KPR-501 "row 4: the candidate fence (PR head differs)"
echo '[]' >"$TH_TMP/prs.json"; tg_pr epic/kpr-501 epic/kpr-500 7 MERGED "$H501" 9999999aaaa
tree_row 4 landing publish-verdict KPR-501 "row 4: merged, no verdict keyed by the landing merge"
tcomment KPR-500 "${D}06:00:00.000Z" "$(trec verdict child=KPR-501 sha=9999999aaaa)"
tree_row 4 landing record-event KPR-501 "row 4: verdict published, no event"

# --- Rec 3: the landing review cap counts from the newest Ready To Land -------
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
for n in 1 2 3 4; do attempt "a$n" "0$((4 + n)):00"; gate "a$n" "0$((4 + n)):01" review mechanical
  tcomment KPR-500 "${D}0$((4 + n)):02:00.000Z" "$(trec abandoned sub=KPR-501 attempt="a$n" cand="$H501")"; done
attempt a5 09:00; gate a5 09:01 regression pass; gate a5 09:02 review mechanical
twt "$TH_TMP/wt-501" epic/kpr-501
tree_row 4 landing handback KPR-501 "rec 3: the fifth review round since the Ready To Land is cap-exhausted"
[[ "$(tree_fact route)" == cap-exhausted && "$(tree_fact review-rounds)" == 5 ]] || th_fail "rec 3: facts: $TREE_OUT"
tcomment KPR-501 "${D}07:30:00.000Z" "$(trec rtl sub=KPR-501 head="$H501" roothead="$RH")"
tree_row 4 landing mechanical-fix KPR-501 "rec 3: a newer Ready To Land restarts the count"
# Review r7: the cap binds whatever closed the earlier attempts — five passed
# reviews, each attempt abandoned at a later gate, leave no sixth review round.
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
for n in 1 2 3 4 5; do attempt "a$n" "0$((4 + n)):00"; gate "a$n" "0$((4 + n)):01" regression pass
  gate "a$n" "0$((4 + n)):02" review pass; gate "a$n" "0$((4 + n)):03" docs-sync mechanical
  tcomment KPR-500 "${D}0$((4 + n)):04:00.000Z" "$(trec abandoned sub=KPR-501 attempt="a$n" cand="$H501")"; done
attempt a6 10:00
twt "$TH_TMP/wt-501" epic/kpr-501
tree_row 4 landing handback KPR-501 "review r7: a sixth attempt after five passed-then-abandoned reviews is cap-exhausted"
[[ "$(tree_fact route)" == cap-exhausted && "$(tree_fact review-rounds)" == 5 ]] || th_fail "review r7: facts: $TREE_OUT"
gate a6 10:01 regression pass
tree_row 4 landing handback KPR-501 "review r7: never gate:review past the cap"
tcomment KPR-501 "${D}09:30:00.000Z" "$(trec rtl sub=KPR-501 head="$H501" roothead="$RH")"
tree_row 4 landing gate:review KPR-501 "review r7: a newer Ready To Land restarts the count"

# --- Rec 1: a landing: hold closes only its own attempt; its trailing clear ----
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
tcomment KPR-500 "${D}06:00:00.000Z" "$(trec hold key="landing:KPR-501:$H501" scope=tree)"
tree_row 4 landing clear-coherence-pending KPR-501 "rec 1: a hold posted before the clear: the clear is owed"
tunlabel KPR-500 coherence-pending
tree_row 11 none - - "rec 1: the held attempt is closed; the hold is pending-human"
tcomment KPR-500 "${D}06:01:00.000Z" "$(trec ruling key="landing:KPR-501:$H501" outcome=approve)"
tree_row 14 landing-attempt attempt KPR-501 "rec 1: approve: the next landing starts a new attempt"
attempt a2 06:02
tree_row 4 landing apply-coherence-pending KPR-501 "rec 1: a new attempt on the same candidate is open (no row 14 loop)"

# --- row 3: the hand-back's follow-ons, in order -----------------------------
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; gate a1 05:01 regression judgment
tcomment KPR-500 "${D}05:02:00.000Z" "$(trec handback sub=KPR-501 attempt=a1 cand="$H501" outcome=judgment)"
tree_row 3 handback file-corrective KPR-501 "row 3: no corrective yet"
tedit "st['issues'].append({'identifier': 'KPR-514', 'parent': 'KPR-501', 'labels': [], 'description': 'Landing attempt: a10'})"
tree_row 3 handback file-corrective KPR-501 "review r1: a10's corrective is not a1's (exact attempt id)"
tedit "st['issues'].append({'identifier': 'KPR-513', 'parent': 'KPR-501', 'labels': [], 'description': 'Landing attempt: a1'})"
tree_row 3 handback strip-ready-to-land KPR-501 "row 3: corrective filed"
tunlabel KPR-501 ready-to-land
tree_row 3 handback clear-coherence-pending KPR-501 "row 3: label stripped"
tunlabel KPR-500 coherence-pending
tree_row 18 none - KPR-501 "KPR-869 § 6: row 3 ends at the clear: the running sub-epic owns the corrective"

# Review r5: a hand-back superseded by a newer `# Ready To Land` (no newer
# attempt) still owes its clear: row 3, never row 14's new attempt with the
# root coherence-pending and unblocked.
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; gate a1 05:01 regression judgment
tcomment KPR-500 "${D}05:02:00.000Z" "$(trec handback sub=KPR-501 attempt=a1 cand="$H501" outcome=judgment)"
tedit "st['issues'].append({'identifier': 'KPR-513', 'parent': 'KPR-501', 'labels': [], 'description': 'Landing attempt: a1'})"
tcomment KPR-501 "${D}06:00:00.000Z" "$(trec rtl sub=KPR-501 head="$H501" roothead="$(tg_head epic/kpr-500)")"
tree_row 3 handback clear-coherence-pending KPR-501 "review r5: a superseded hand-back keeps its owed clear"
tunlabel KPR-500 coherence-pending
tree_row 14 landing-attempt attempt KPR-501 "review r5: after the clear the new attempt matches"
# Review r5: a root coherence-pending no record owns (no attempt) is blocked:
# no row 19 start.
prog; tlabel KPR-500 coherence-pending
tree_row 21 none coherence-pending KPR-500 "review r5: an unowned root coherence-pending blocks row 19"
[[ "$(tree_fact coherence-blocked)" == yes ]] || th_fail "review r5: unowned coherence-blocked fact: $TREE_OUT"
tunlabel KPR-500 coherence-pending
tree_row 19 start pickup KPR-501 "review r5: unlabeled, the start matches"

# --- row 6: the landed event's follow-ons, then 7, 13, 19 ---------------------
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
tcomment KPR-500 "${D}06:00:00.000Z" "$(trec verdict child=KPR-501 sha=9999999aaaa)"
tcomment KPR-500 "${D}06:01:00.000Z" "$(trec landed sub=KPR-501 sha=9999999aaaa attempt=a1 deps=KPR-502)"
tree_row 6 landed-followons label-landed KPR-501 "row 6: the sub-epic lacks landed-in-parent"
tlabel KPR-501 landed-in-parent
tree_row 6 landed-followons label-landed KPR-511 "row 6: a descendant lacks it"
tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent
twt "$TH_TMP/wt-501" epic/kpr-501
tree_row 6 landed-followons remove-worktree KPR-501 "row 6: the sub-epic worktree remains"
git -C "$TH_REPO" worktree remove "$TH_TMP/wt-501"
# Review r3: the register-wide predicate audits every merged PR into the root
# branch, not only the landed records' SHAs: one recorded landing plus another
# merged PR with no verdict (and no landed event) keeps the clear back.
tg_pr epic/kpr-501 epic/kpr-500 50 MERGED "$H501" 9999999aaaa
tg_pr mokie/kpr-599 epic/kpr-500 51 MERGED 5555555cccc 5555555cccc
tree_eval KPR-500
[[ "$(sed -n 's/^step=//p' <<<"$TREE_OUT")" != clear-coherence-pending ]] \
  || th_fail "review r3: row 6 cleared with an unregistered merged PR into the root branch: $TREE_OUT"
[[ "$(tree_fact coherence-unregistered)" == 5555555cccc ]] || th_fail "review r3: root unregistered fact: $TREE_OUT"
# Review r5: under the failed audit the landing's open pair (row 7, § 6 step 9)
# waits for the step-8 clear: the answer is the blocked row 21. A boot recovery
# (row 8, an unpushed root commit) still matches.
tree_row 21 none coherence-pending KPR-500 "review r5: the failed root audit holds row 7 (step 8 before step 9)"
[[ "$(tree_fact coherence-blocked)" == yes ]] || th_fail "review r5: coherence-blocked fact: $TREE_OUT"
twt "$TH_TMP/wt-root" epic/kpr-500
git -C "$TH_TMP/wt-root" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "unpushed"
tree_row 8 discard root-worktree KPR-500 "review r5: a boot recovery still matches under the failed root audit"
git -C "$TH_REPO" worktree remove --force "$TH_TMP/wt-root"
tcomment KPR-500 "${D}06:02:00.000Z" $'# Decision Register Entry\n\nKind: FABLE_MAKEUP · Gate: `review-final` · Merge SHA: `5555555cccc`\n\n## Session\n\n- Run id: `r1`\n'
tree_eval KPR-500
[[ "$(sed -n 's/^step=//p' <<<"$TREE_OUT")" != clear-coherence-pending ]] \
  || th_fail "review r3: a Kind: entry satisfied the root audit: $TREE_OUT"
tcomment KPR-500 "${D}06:03:00.000Z" "$(trec verdict child=KPR-599 sha=5555555)"
tree_row 6 landed-followons clear-coherence-pending KPR-500 "row 6: a landed record still gets its trailing clear (§ 6 step 8)"
tunlabel KPR-500 coherence-pending
tree_row 7 revalidate pair KPR-502 "row 7: the landing's dependent is unrevalidated"
tcomment KPR-502 "${D}07:00:00.000Z" "$(trec reval dep=KPR-502 up=KPR-501 event=landed:9999999aaaa verdict=HOLDS)"
tree_row 13 sync-main sync KPR-500 "row 13: no Main Sync after the landing"
tcomment KPR-500 "${D}08:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
tree_row 19 start pickup KPR-502 "row 19: the landed blocker unblocks 502"
# the step-8 clear waits for the register-wide predicate
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
tcomment KPR-500 "${D}06:01:00.000Z" "$(trec landed sub=KPR-501 sha=9999999aaaa attempt=a1 deps=none)"
tlabel KPR-501 landed-in-parent; tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent
tree_eval KPR-500
[[ "$(sed -n 's/^row=//p' <<<"$TREE_OUT")" != 6 ]] || th_fail "row 6: cleared with no verdict for the landing merge: $TREE_OUT"

# Review r4: a failed root audit (the step-8 clear owed) blocks new
# canon-consuming work — no row 19 start, no row 20 root PR — and answers
# row 21 coherence-pending, pending-human; the clean audit then clears (row 6)
# and only after it does the start match.
blocked21() {  # <label>
  tree_row 21 none coherence-pending KPR-500 "$1"
  [[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human \
    && "$(sed -n 's/^actionable=//p' <<<"$TREE_OUT")" == no ]] || th_fail "$1: work/actionable: $TREE_OUT"
}
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
tcomment KPR-500 "${D}06:00:00.000Z" "$(trec verdict child=KPR-501 sha=9999999aaaa)"
tcomment KPR-500 "${D}06:01:00.000Z" "$(trec landed sub=KPR-501 sha=9999999aaaa attempt=a1 deps=KPR-502)"
tlabel KPR-501 landed-in-parent; tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent
tg_pr epic/kpr-501 epic/kpr-500 50 MERGED "$H501" 9999999aaaa
tg_pr mokie/kpr-599 epic/kpr-500 51 MERGED 5555555cccc 5555555cccc
tcomment KPR-502 "${D}07:00:00.000Z" "$(trec reval dep=KPR-502 up=KPR-501 event=landed:9999999aaaa verdict=HOLDS)"
tcomment KPR-500 "${D}08:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
blocked21 "review r4: a failed root audit never selects row 19"
tcomment KPR-500 "${D}08:01:00.000Z" "$(trec verdict child=KPR-599 sha=5555555)"
tree_row 6 landed-followons clear-coherence-pending KPR-500 "review r4: the audit now holds: row 6 clears"
tunlabel KPR-500 coherence-pending
tree_row 19 start pickup KPR-502 "review r4: after the clear the start matches"
# every sub-epic landed or cancelled: an unresolved entry blocks row 20
prog
tedit "iss['KPR-503']['state'] = 'canceled'"
for s in 501 502; do tlabel "KPR-$s" epic-signed-off landed-in-parent; done
tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent; tlabel KPR-521 landed-in-parent
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec landed sub=KPR-501 sha=aaaa111 attempt=a1 deps=none)"
tcomment KPR-500 "${D}01:30:00.000Z" "$(trec attempt sub=KPR-502 attempt=a2 cand=bbbb222)"
tcomment KPR-500 "${D}02:00:00.000Z" "$(trec landed sub=KPR-502 sha=bbbb222 attempt=a2 deps=none)"
tcomment KPR-500 "${D}02:00:00.000Z" "$(trec verdict child=KPR-501 sha=aaaa111)"
tcomment KPR-500 "${D}02:00:10.000Z" "$(trec verdict child=KPR-502 sha=bbbb222 verdict=MINOR_DRIFT\ +\ GATE1_AMENDMENT)"
tcomment KPR-500 "${D}03:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
tlabel KPR-500 coherence-pending
blocked21 "review r4: an unresolved root entry never selects row 20"
[[ "$(tree_fact coherence-unresolved)" == bbbb222 ]] || th_fail "review r4: unresolved fact: $TREE_OUT"
tcomment KPR-500 "${D}03:01:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-502` · Merge SHA: `bbbb222`\n\n## Verdict\n\n`RULING`\n\n## Ruling\n\n- Resolves Merge SHA: `bbbb222`\n- Outcome: `approve`\n'
tree_row 6 landed-followons clear-coherence-pending KPR-500 "review r4: the ruling resolves it: row 6 clears"
tunlabel KPR-500 coherence-pending
tree_row 20 root-epic-pr submit KPR-500 "review r4: after the clear the root PR matches"

# --- row 7 and 19 with a cancellation; row 20 reads landed or cancelled -------
prog
tedit "iss['KPR-501']['state'] = 'canceled'"
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec cancelled sub=KPR-501 key=reval:abc1234:KPR-501 deps=KPR-502)"
tree_row 7 revalidate pair KPR-502 "row 7: a cancellation event's open pair"
tcomment KPR-502 "${D}01:01:00.000Z" "$(trec reval dep=KPR-502 up=KPR-501 event=cancelled:KPR-501 verdict=OUTSIDE_OUTLINE)"
tree_row 21 none - - "row 21: an OUTSIDE_OUTLINE cancellation never satisfies the blocker"
tcomment KPR-502 "${D}01:02:00.000Z" "$(trec reval dep=KPR-502 up=KPR-501 event=cancelled:KPR-501 verdict=STALE)"
tree_row 19 start pickup KPR-502 "row 19: a cancelled blocker with a STALE revalidation is satisfied"
prog
tedit "iss['KPR-503']['state'] = 'canceled'"
for s in 501 502; do tlabel "KPR-$s" epic-signed-off landed-in-parent; done
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec landed sub=KPR-501 sha=aaaa111 attempt=a1 deps=none)"
tcomment KPR-500 "${D}02:00:00.000Z" "$(trec landed sub=KPR-502 sha=bbbb222 attempt=a2 deps=none)"
tcomment KPR-500 "${D}02:00:00.000Z" "$(trec verdict child=KPR-501 sha=aaaa111)"
tcomment KPR-500 "${D}02:00:00.000Z" "$(trec verdict child=KPR-502 sha=bbbb222)"
tlabel KPR-511 landed-in-parent; tlabel KPR-512 landed-in-parent; tlabel KPR-521 landed-in-parent
tcomment KPR-500 "${D}03:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
tree_row 20 root-epic-pr submit KPR-500 "row 20: every sub-epic landed or cancelled"
[[ "$(tree_fact delta-range)" == "bbbb222..$(tg_head epic/kpr-500)" ]] || th_fail "row 20: delta range: $TREE_OUT"
tedit "iss['KPR-503']['state'] = 'completed'"
tree_row 21 none - - "review r1: a completed sub-epic neither landed nor cancelled is no row 20"
tedit "iss['KPR-503']['state'] = 'canceled'"
tcomment KPR-500 "${D}04:00:00.000Z" "$(trec hold key=rootpr:abcdef1 scope=tree)"
tree_row 11 none - - "row 20 refuses an unresolved tree hold"

# --- row 8: unpushed commits in the root worktree --------------------------
prog
twt "$TH_TMP/wt-root" epic/kpr-500
git -C "$TH_TMP/wt-root" -c user.email=t@e -c user.name=t commit -q --allow-empty -m "unpushed"
tree_row 8 discard root-worktree KPR-500 "row 8: an unpushed root commit"
git -C "$TH_TMP/wt-root" reset -q --hard origin/epic/kpr-500
tree_row 19 start pickup KPR-501 "row 8 discarded: back to row 19"
rm -rf "$TH_TMP/wt-root"
tree_eval KPR-500
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"cannot count the unpushed commits"* ]] || th_fail "review r1: an unreadable worktree is a read error, never zero: $TREE_RC $TREE_OUT"

# --- rows 9 and 16: syncs (pushed refs only) --------------------------------
prog
tg_commit main "main moves" >/dev/null
tree_row 16 sync-backstop sync KPR-500 "row 16: main moved, no sync in 2 days (pickup time stands in)"
[[ "$(tree_fact sync-main)" == "$(tg_head main)" && "$(tree_fact workdir)" == none ]] || th_fail "row 16 facts: $TREE_OUT"
tree_run tree-step.sh backstop-due KPR-500 --repo "$TH_REPO"
[[ "$(head -n 1 <<<"$TREE_OUT")" == due ]] || th_fail "backstop-due: $TREE_OUT"
tcomment KPR-500 "2026-10-11T12:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
tree_row 19 start pickup KPR-501 "row 16: a sync within 2 days is not due"
tree_run tree-step.sh backstop-due KPR-500 --repo "$TH_REPO"
[[ "$(head -n 1 <<<"$TREE_OUT")" == not-due ]] || th_fail "backstop-due recent: $TREE_OUT"
prog
M1="$(tg_commit main "main moves" >/dev/null; tg_head main)"
tg_merge epic/kpr-500 main >/dev/null
tree_row 9 record-sync regression KPR-500 "row 9: a pushed sync with no record"
# KPR-786: row 9 names what the record needs: the Main SHA (the merge-base) and the pushed head
[[ "$(tree_fact sync-merge-base)" == "$M1" && "$(tree_fact root-head)" == "$(tg_head epic/kpr-500)" ]] || th_fail "row 9 facts: $TREE_OUT"
tcomment KPR-500 "${D}01:00:00.000Z" "$(trec mainsync main="$M1" head="$(tg_head epic/kpr-500)")"
tree_row 19 start pickup KPR-501 "row 9: recorded"
# a sync merged only in the local worktree is not pushed: backstop reads pushed refs
prog; tg_commit main "main moves" >/dev/null
twt "$TH_TMP/wt-root" epic/kpr-500
git -C "$TH_TMP/wt-root" fetch -q origin
git -C "$TH_TMP/wt-root" -c user.email=t@e -c user.name=t merge -q --no-ff origin/main -m local
tree_run tree-step.sh backstop-due KPR-500 --repo "$TH_REPO"
[[ "$(head -n 1 <<<"$TREE_OUT")" == due ]] || th_fail "backstop-due reads pushed refs only: $TREE_OUT"
# a running sub-epic: a due sync is still row 16 (the one action while one runs)
prog; running501; tg_commit main "main moves" >/dev/null
tree_row 16 sync-backstop sync KPR-500 "row 16 before row 18"
# review r1: the pickup time is the root's Linear startedAt, never a commit time
due() { tree_run tree-step.sh backstop-due KPR-500 --repo "$TH_REPO"; DUE="$(head -n 1 <<<"$TREE_OUT")"; }
prog; tg_commit main "main moves" >/dev/null   # the cut point and root commit are 2026-10-05
tedit "iss['KPR-500']['startedAt'] = '2026-10-11T23:00:00.000Z'"
due; [[ "$DUE" == not-due ]] || th_fail "review r1: a root picked up just now, old cut point, no # Main Sync: $TREE_OUT"
[[ "$(tree_fact last-sync)" == "none (pickup 2026-10-11T23:00:00Z)" ]] || th_fail "review r1: pickup fact: $TREE_OUT"
tree_row 19 start pickup KPR-501 "review r1: a fresh pickup routes past row 16"
TG_DATE=1791763000 tg_commit main "main moves again" >/dev/null   # commits now, pickup 2026-10-09
TG_DATE=1791763000 tg_commit epic/kpr-500 "fresh root work" >/dev/null
tedit "iss['KPR-500']['startedAt'] = '2026-10-09T00:00:00.000Z'"
due; [[ "$DUE" == due ]] || th_fail "review r1: startedAt older than 2 days, main ahead, no # Main Sync: $TREE_OUT"
tcomment KPR-500 "2026-10-11T12:00:00.000Z" "$(trec mainsync main="$(tg_head main)" head="$(tg_head epic/kpr-500)")"
due; [[ "$DUE" == not-due ]] || th_fail "review r1: a newer # Main Sync wins over startedAt: $TREE_OUT"
prog; tg_commit main "main moves" >/dev/null
tedit "iss['KPR-500']['startedAt'] = None"
tree_run tree-step.sh backstop-due KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"startedAt"* && "$(wc -l <<<"$TREE_OUT")" -eq 1 ]] || \
  th_fail "review r1: a null startedAt is a read error: $TREE_RC $TREE_OUT"
tree_eval KPR-500
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"startedAt"* ]] || th_fail "review r1: eval on a null startedAt: $TREE_RC $TREE_OUT"

# --- row 12: dormant, then resumed (D67) -----------------------------------
prog
tcomment KPR-500 "${D}01:00:00.000Z" $'# Epic PR Ready\n\nPR: https://github.com/acme/x/pull/1'
tree_row 12 none - - "row 12: dormant"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human ]] || th_fail "row 12: work"
tcomment KPR-500 "${D}02:00:00.000Z" $'# Successor Resumption\n\nActor: KPR-500\nOrigin: operator\nFrom-run: runRes\nResumed-at: 2026-10-11T02:00:00Z'
tree_row 19 start pickup KPR-501 "row 12: a resumed root matches the rows below"

# --- KPR-869 § 6: the runner's `guard` root skip is retired ------------------
# The guard asks `actionable`, which answers `no` at row 18; `guard` is refused.
prog; tlabel KPR-501 epic-signed-off
tree_run tree-step.sh guard KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *launch* && "$TREE_OUT" != *skip* ]] || th_fail "kpr-869: guard is not refused: $TREE_RC $TREE_OUT"
tunlabel KPR-501 epic-signed-off

# --- Final r1: the register's verdict-line grammar, over real entry shapes -----
# KPR-772's register as posted: header form `Verdict \`X\` · …`, bold
# `**Verdict:** X`, a `## Verdict` section line, and negated mentions ("no
# GATE1_AMENDMENT", "There is no GATE1_…") that must never read pending-human.
REG="$TH_FIX/kpr772-register-real.json"
regrun() {  # <nodes.json> : register() of the shim tree-step.sh; REG_OUT, REG_RC
  set +e; REG_OUT="$(python3 "$TH_FIX/tree-register.py" "$TH_SRC/tree-step.sh" "$1" 2>&1)"; REG_RC=$?; set -e
}
regrun "$REG"
[[ "$REG_RC" == 0 ]] || th_fail "final r1: the real KPR-772 register is unreadable: $REG_RC $REG_OUT"
[[ "$(tail -n 1 <<<"$REG_OUT")" == unresolved=none ]] || th_fail "final r1: the real register has no unresolved entry: $REG_OUT"
[[ "$(grep -c ' flagged=False$' <<<"$REG_OUT")" == 10 && "$(grep -c ' flagged=' <<<"$REG_OUT")" == 10 ]] || \
  th_fail "final r1: all 10 real verdict entries parse, none flagged: $REG_OUT"
for c in KPR-807 KPR-808 KPR-809; do
  grep -q "^$c [0-9a-f]* ALIGNED flagged=False$" <<<"$REG_OUT" || th_fail "final r1: $c (no GATE1_AMENDMENT, no GATE1_REFRESH): $REG_OUT"
done
grep -q '^KPR-810 [0-9a-f]* LEGITIMATE_DIVERGENCE flagged=False$' <<<"$REG_OUT" || th_fail "final r1: KPR-810 (There is no GATE1_…): $REG_OUT"
grep -q '^KPR-784 [0-9a-f]* MINOR_DRIFT flagged=False$' <<<"$REG_OUT" || th_fail "final r1: KPR-784 (header form): $REG_OUT"
regcase() {  # <python expression over b, the body of the real entry for <child>> <child> : one-node file
  # (the expression is this file's own literal edit of a fixture body, so eval() runs no outside input)
  python3 - "$REG" "$TH_TMP/reg.json" "$2" "$1" <<'PY'
import json, sys
n = next(x for x in json.load(open(sys.argv[1])) if "Child: `%s`" % sys.argv[3] in x["body"])
b = n["body"]
n["body"] = eval(sys.argv[4])
json.dump([n], open(sys.argv[2], "w"))
PY
  regrun "$TH_TMP/reg.json"
}
nobold='"\n".join(l for l in b.splitlines() if not l.startswith("**Verdict"))'
# a header-form entry carrying an affirmative flag is pending-human (the old parser read it clean)
regcase "$nobold.replace('Verdict \`MINOR_DRIFT\` · Receipt', 'Verdict \`MINOR_DRIFT\` + \`GATE1_AMENDMENT\` · Receipt')" KPR-784
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-784 ]] || \
  th_fail "final r1: a header-form + GATE1_AMENDMENT reads pending-human: $REG_RC $REG_OUT"
regcase "$nobold.replace('Verdict \`MINOR_DRIFT\`. This', 'Verdict \`MINOR_DRIFT\` + \`GATE1_REFRESH\`. This')" "keepur/keepur#309 (operator-started, no ticket)"
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=keepur* ]] || \
  th_fail "final r1: a merged-audit header form + GATE1_REFRESH reads pending-human: $REG_RC $REG_OUT"
regcase "b.replace('\`ALIGNED\` — no GATE1_AMENDMENT, no GATE1_REFRESH.', '\`MATERIAL_DRIFT\` + \`GATE1_AMENDMENT / GATE1_REFRESH\`').replace('Verdict \`ALIGNED\`', 'Verdict \`MATERIAL_DRIFT\`')" KPR-807
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-807 ]] || \
  th_fail "final r1: the template's ## Verdict flag form reads pending-human: $REG_RC $REG_OUT"
# a negated mention never flags, in any form
regcase "$nobold.replace('Verdict \`MINOR_DRIFT\` · Receipt', 'Verdict \`MINOR_DRIFT\`, no GATE1_AMENDMENT · Receipt')" KPR-784
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=none ]] || \
  th_fail "final r1: a negated header-form mention is clean: $REG_RC $REG_OUT"
# unreadable entries: exit 2, never clean
regcase "$nobold.replace('Verdict \`MINOR_DRIFT\` · Receipt', 'Receipt')" KPR-784
[[ "$REG_RC" == 2 && "$REG_OUT" == *"no verdict line"* ]] || th_fail "final r1: no verdict line is exit 2: $REG_RC $REG_OUT"
regcase "b.replace('\`ALIGNED\` — no', 'Looks fine — no')" KPR-808
[[ "$REG_RC" == 2 && "$REG_OUT" == *"names no verdict"* ]] || th_fail "final r1: an unparseable ## Verdict line is exit 2: $REG_RC $REG_OUT"
regcase "b.replace('**Verdict:** MINOR_DRIFT.', '**Verdict:** ALIGNED.')" KPR-784
[[ "$REG_RC" == 2 && "$REG_OUT" == *"disagree"* ]] || th_fail "final r1: disagreeing verdict lines are exit 2: $REG_RC $REG_OUT"
regcase "b.replace('No GATE1_AMENDMENT and no GATE1_REFRESH.', 'See GATE1_AMENDMENT below.')" KPR-773
[[ "$REG_RC" == 2 && "$REG_OUT" == *"neither"* ]] || th_fail "final r1: a bare GATE1 mention is exit 2: $REG_RC $REG_OUT"
# end to end: a sub-epic whose verdicts are in the real KPR-807 shape is coherence clean (row 24)
realv() {  # <child> <sha> <flag-edit|-> : the KPR-807 entry re-keyed
  python3 - "$REG" "$1" "$2" "$3" <<'PY'
import json, sys
b = next(x for x in json.load(open(sys.argv[1])) if "Child: `KPR-807`" in x["body"])["body"]
b = b.replace("KPR-807", sys.argv[2]).replace("32d0d36c59f7a18c0ad11327d2cf24d5d3661f20", sys.argv[3])
if sys.argv[4] != "-":
    b = b.replace("Verdict `ALIGNED` · Receipt", "Verdict `ALIGNED` + `%s` · Receipt" % sys.argv[4])
sys.stdout.write(b)
PY
}
prog; running501
tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
tcomment KPR-501 "${D}02:00:00.000Z" "$(realv KPR-511 1111111aaaa -)"
tcomment KPR-501 "${D}02:01:00.000Z" "$(realv KPR-512 2222222bbbb -)"
tree_row 24 ready-to-land verify-and-record KPR-501 "final r1: real-shape verdicts with negated mentions are coherence clean" KPR-501
tcomment KPR-501 "${D}02:02:00.000Z" "$(realv KPR-512 2222222bbbb GATE1_REFRESH)"
tree_row 27 drive - KPR-501 "final r1: a header-form + GATE1_REFRESH holds the sub-epic" KPR-501
[[ "$(tree_fact coherence-unresolved)" == 2222222bbbb ]] || th_fail "final r1: unresolved fact: $TREE_OUT"
tcomment KPR-501 "${D}02:03:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-512` · Merge SHA: `2222222bbbb`\n\nVerdict `ALIGNED` · Receipt: `x`\n'
tcomment KPR-501 "${D}02:03:30.000Z" $'# Decision Register Entry\n\nChild: `KPR-512` · Merge SHA: `2222222bbbb`\n\n## Session\n\n- Run id: `r1`\n'
tree_eval KPR-501
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"no verdict line"* ]] || th_fail "final r1: an entry with no verdict is a read error: $TREE_RC $TREE_OUT"

# --- Final r2: the grammar over the whole workspace's shapes -------------------
# One real entry per shape family, from 20 epics' registers (not one epic's):
# Verdict field segments mid-line, bold and bulleted Verdict lines, a pasted
# report under ## Verdict, `## Verdict: X` headings, every negation form, Kind:
# off line 2, real affirmative flags written off the `+` grammar, and the two
# genuinely ambiguous entries (exit 2).
SAMPLE="$TH_FIX/register-workspace-sample.json"
set +e; REG_OUT="$(python3 "$TH_FIX/tree-register.py" "$TH_SRC/tree-step.sh" "$SAMPLE" --each 2>&1)"; REG_RC=$?; set -e
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == mismatches=0 ]] || th_fail "final r2: workspace sample readings: $REG_OUT"
[[ "$(grep -c ' | ' <<<"$REG_OUT")" -ge 28 ]] || th_fail "final r2: the sample is complete: $REG_OUT"
for want in 'flagged=True' 'flagged=False' '| skip' '| exit2'; do
  grep -qF -- "$want" <<<"$REG_OUT" || th_fail "final r2: the sample covers $want: $REG_OUT"
done
# KPR-796 final r1: real one-field-per-line headers (KPR-451, DOD-1813) whose
# neighbouring field lines a wrap-join read as one sentence (exit 2); each reads
# as the epic-head reader (0848bf5f) read it
set +e; REG_OUT="$(python3 "$TH_FIX/tree-register.py" "$TH_SRC/tree-step.sh" "$TH_FIX/fieldline-register-real.json" --each 2>&1)"; REG_RC=$?; set -e
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == mismatches=0 && "$(grep -c '| ALIGNED flagged=False$' <<<"$REG_OUT")" == 3 ]] || \
  th_fail "final r1: real field-line headers read as the epic head read them: $REG_OUT"
sampled() {  # <python expression over the sample s, a list of nodes> : write it and run register()
  python3 - "$SAMPLE" "$TH_TMP/reg.json" "$1" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
by = {n["id"][:8]: n for n in s}
json.dump(eval(sys.argv[3]), open(sys.argv[2], "w"))
PY
  regrun "$TH_TMP/reg.json"
}
# the readable sample as one register: only the real affirmative flags are pending-human
sampled '[n for n in s if n["expect"] != "exit2"]'
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-454,KPR-325,- ]] || \
  th_fail "final r2: the sampled register reads three pending-human flags: $REG_RC $REG_OUT"
# one unreadable entry still stops the register (never read clean) ...
sampled '[n for n in s if n["expect"] != "exit2"] + [by["b0b4e923"]]'
[[ "$REG_RC" == 2 && "$REG_OUT" == *b0b4e923*"supersedes"* ]] || th_fail "final r2: an ambiguous entry is exit 2: $REG_RC $REG_OUT"
# ... until a LATER readable entry with its Merge SHA supersedes it (append-only repair)
repair='dict(by["b0b4e923"], id="repair-1", createdAt="2026-10-13T00:00:00.000Z", body="# Decision Register Entry\n\nChild: KPR-417 · Merge SHA: 2499a57da6a72e84f3fd9f7d3fa7e7179dbf98e8\n\n## Verdict\n\nALIGNED + GATE1_AMENDMENT\n")'
sampled "[by['b0b4e923'], $repair]"
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-417 ]] || th_fail "final r2: a later entry repairs: $REG_RC $REG_OUT"
sampled "[dict($repair, createdAt='2026-08-01T00:00:00.000Z'), by['b0b4e923']]"
[[ "$REG_RC" == 2 ]] || th_fail "final r2: an EARLIER entry never repairs: $REG_RC $REG_OUT"
sampled "[by['b0b4e923'], dict($repair, body=${repair}['body'].replace('2499a57d', '1111111d'))]"
[[ "$REG_RC" == 2 ]] || th_fail "final r2: an entry for another Merge SHA never repairs: $REG_RC $REG_OUT"
sampled "[by['00181a9f'], dict($repair, body=${repair}['body'].replace('2499a57d', 'e9f4a8d3'))]"
[[ "$REG_RC" == 2 && "$REG_OUT" == *"no verdict line"* ]] || th_fail "final r2: an entry naming no verdict stays exit 2 with no repair: $REG_RC $REG_OUT"
sampled "[by['00181a9f'], dict($repair, body=${repair}['body'].replace('2499a57da6a72e84f3fd9f7d3fa7e7179dbf98e8', 'e9f4a8d3fbd9d5949dabe1c47ba8f2b3d4c9c2c5'))]"
[[ "$REG_RC" == 0 ]] || th_fail "final r2: a later entry repairs a no-verdict entry: $REG_RC $REG_OUT"
# advisory 2: a flag on the line after the ## Verdict token is read (never clean)
regcase "b.replace('\`ALIGNED\` — no GATE1_AMENDMENT, no GATE1_REFRESH.', '\`MATERIAL_DRIFT\`\n\`+ GATE1_AMENDMENT\`').replace('Verdict \`ALIGNED\`', 'Verdict \`MATERIAL_DRIFT\`')" KPR-807
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-807 ]] || \
  th_fail "final r2: a + GATE1_ flag on the line after the token reads pending-human: $REG_RC $REG_OUT"
# affirmative mentions off the + grammar read flagged, never clean
regcase "b.replace('No GATE1_AMENDMENT and no GATE1_REFRESH.', 'GATE1_AMENDMENT flagged.')" KPR-773
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || th_fail "final r2: 'X flagged' is pending-human: $REG_RC $REG_OUT"
regcase "b.replace('No GATE1_AMENDMENT and no GATE1_REFRESH.', 'Flags: GATE1_REFRESH.')" KPR-773
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || th_fail "final r2: a Flags: value is pending-human: $REG_RC $REG_OUT"
regcase "b + 'GATE1_REFRESH: flagged, pending the operator.\n'" KPR-773
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || th_fail "final r2: a GATE1_X: flagged line is pending-human: $REG_RC $REG_OUT"
# a RULING line names the flag it resolves and is never ambiguous
regcase "b.replace('**Verdict:** \`MINOR_DRIFT\`. No GATE1_AMENDMENT and no GATE1_REFRESH.', '**Verdict:** RULING, resolving the GATE1_AMENDMENT.').replace('Verdict \`MINOR_DRIFT\`', 'Verdict \`RULING\`')" KPR-773
[[ "$REG_RC" == 0 && "$REG_OUT" == *" RULING flagged=False"* ]] || th_fail "final r2: a RULING naming its flag reads: $REG_RC $REG_OUT"
# Final r3 Issue 1: `flagged` / `raised` after the mention is read before any
# negation, and only a governing no / neither / nor (directly before the mention
# or its chain) negates; a not / without elsewhere in the clause never reads clean.
f3='No GATE1_AMENDMENT and no GATE1_REFRESH.'
regcase "b.replace('$f3', 'No label strips but GATE1_REFRESH flagged.')" KPR-773
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || \
  th_fail "final r3: 'no … but GATE1_REFRESH flagged' is pending-human: $REG_RC $REG_OUT"
for para in 'The outline does not cover this: GATE1_AMENDMENT.' 'It cannot land without a GATE1_AMENDMENT ruling.' \
            'This is not a routine change and needs a Gate 1 amendment.' 'No corrective needed but a GATE1_AMENDMENT is held for May.'; do
  regcase "b.replace('$f3', '$para')" KPR-773
  [[ "$REG_RC" == 2 || "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || \
    th_fail "final r3: '$para' is flagged or exit 2, never clean: $REG_RC $REG_OUT"
done
for para in 'No GATE1_AMENDMENT or GATE1_REFRESH.' 'Neither GATE1_AMENDMENT nor GATE1_REFRESH.' \
            'Aligned with no GATE1_AMENDMENT and no Gate 1 refresh.' 'No GATE1_AMENDMENT/GATE1_REFRESH.'; do
  regcase "b.replace('$f3', '$para')" KPR-773
  [[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=none ]] || \
    th_fail "final r3: the governed negation '$para' is clean: $REG_RC $REG_OUT"
done
# Final r4 Issue 1: a negation chains only across / or nor (never `,` / `and`), a
# value reads clean only by a closed list, and a live value word reads flagged;
# Advisory 1: `not yet ruled`, and a mention named inside a `Flags:` value, never read clean.
for para in 'no GATE1_REFRESH, GATE1_AMENDMENT held for May.' 'No Gate 1 refresh, Gate 1 amendment pending the ruling.' \
            'no GATE1_REFRESH, GATE1_AMENDMENT required.' 'GATE1_AMENDMENT: required, a corrective is not needed.' \
            'GATE1_AMENDMENT: proposed — the change is not required by the spec.' \
            'GATE1_REFRESH: recommended (it was not flagged at the time).' \
            'GATE1_AMENDMENT: not yet ruled.' 'GATE1_AMENDMENT not yet ruled.' \
            'Flags: none, but GATE1_AMENDMENT held.' 'Flags: no GATE1_REFRESH, GATE1_AMENDMENT.' \
            'No GATE1_AMENDMENT, but one is still required.'; do
  regcase "b.replace('$f3', '$para')" KPR-773
  [[ "$REG_RC" == 2 || "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || \
    th_fail "final r4: '$para' is flagged or exit 2, never clean: $REG_RC $REG_OUT"
done
# Final r4 Issue 2: a governed negation is read before a trailing `flagged`
for para in 'Neither GATE1_AMENDMENT nor GATE1_REFRESH is flagged.' 'no GATE1_AMENDMENT or GATE1_REFRESH flagged.'; do
  regcase "b.replace('$f3', '$para')" KPR-773
  [[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=none ]] || \
    th_fail "final r4: the governed negation '$para' is clean: $REG_RC $REG_OUT"
done
# Final r4: the adversarial matrix — every accepted negation shape joined to a live
# flag (same or other token, both spellings, every read position) is never clean,
# and every pure negation is clean.
set +e; MAT_OUT="$(python3 "$TH_FIX/tree-register-matrix.py" "$TH_SRC/tree-step.sh" 2>&1)"; MAT_RC=$?; set -e
# final r5 advisory 4: the counts are pinned, so an empty generator never passes
# (KPR-796 A1/A2 families added: the live clause before a negation, `<live> flag(s)`;
# pre-PR r1: every adversarial line wrapped at each token boundary, never cleaner than joined)
# final r1: field lines — a label line after a mid-sentence or prose line is still
# read joined (never clean); one whole field per line reads line by line
[[ "$MAT_RC" == 0 && "$(tail -n 1 <<<"$MAT_OUT")" == "adversarial=156100 wrapped=1432164 liveness=456 fieldlines=3642 failures=0" ]] || \
  th_fail "final r4/r5: adversarial matrix: $MAT_OUT"
# Final r5 Issue 1: a negation is clean only when no live word is left in its
# sentence — a live clause with no mention and no turn word is never clean, in the
# real entry and in the header, token-line, heading and Flags: positions.
r5_probes=("GATE1_AMENDMENT was not flagged at Gate 1 and is now required."
           "Gate 1 amendment was not invoked, and May's ruling is pending."
           "GATE1_REFRESH was not needed for KPR-784 and is now warranted by cumulative drift."
           "GATE1_AMENDMENT was not raised at Gate 1 and is required now."
           "No GATE1_AMENDMENT yet — one is pending May's ruling."
           "no GATE1_AMENDMENT, one is held for May"
           "GATE1_AMENDMENT: none yet, held for May"
           "GATE1_AMENDMENT: not required, yet held for May"
           "GATE1_AMENDMENT: false, May's ruling pending"
           "GATE1_AMENDMENT is not required by the spec and is required by canon."
           "no GATE1_REFRESH or GATE1_AMENDMENT, the latter held for May"
           "Flags: none — one is held for May"
           "No GATE1_REFRESH in v0.38.1 but one is held for May"
           "No GATE1_AMENDMENT (e.g. scope) — one is held for May")
for para in "${r5_probes[@]}"; do
  regcase "b.replace('$f3', \"$para\")" KPR-773
  [[ "$REG_RC" == 2 || "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || \
    th_fail "final r5: '$para' is flagged or exit 2, never clean: $REG_RC $REG_OUT"
done
python3 - "$TH_SRC/tree-step.sh" "${r5_probes[@]}" <<'PY' || th_fail "final r5: a probe reads clean in a read position"
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}; exec(compile(body, sys.argv[1], "exec"), g)
H = "# Decision Register Entry\n\nChild: KPR-1 · Merge SHA: abcdef1234\n\n"
POS = ["Verdict: ALIGNED — {t}\n", "## Verdict\n\nALIGNED — {t}\n", "## Verdict: ALIGNED — {t}\n",
       "## Verdict\n\nALIGNED\n\nFlags: {t}\n"]
bad = []
for t in sys.argv[2:]:
    for p in POS:
        text = H + ("## Verdict\n\nALIGNED\n\n%s\n" % t if p.startswith("## Verdict\n\nALIGNED\n\nFlags") and
                    t.startswith("Flags:") else p.format(t=t))
        try:
            v, _ = g["register"]([{"id": "p", "body": text, "createdAt": "2026-10-01T00:00:00.000Z"}])
            if v and not v[0]["flagged"]:
                bad.append("clean: %r" % text)
        except g["Exit"]:
            pass
sys.exit("\n".join(bad) if bad else 0)
PY
# ... while a pure negation that names a version or `e.g.` stays clean
for para in 'No GATE1_AMENDMENT and no GATE1_REFRESH in v0.38.1.' 'GATE1_AMENDMENT: none (e.g. no new decision). GATE1_REFRESH: none.'; do
  regcase "b.replace('$f3', '$para')" KPR-773
  [[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=none ]] || \
    th_fail "final r5: the negation '$para' is clean: $REG_RC $REG_OUT"
done
# Final r3 Issue 2: a sentence naming a kind is not a Kind: field; the entry stays a verdict
flag807="b.replace('\`ALIGNED\` — no GATE1_AMENDMENT, no GATE1_REFRESH.', '\`MATERIAL_DRIFT\` + \`GATE1_AMENDMENT\`').replace('Verdict \`ALIGNED\`', 'Verdict \`MATERIAL_DRIFT\`')"
regcase "$flag807 + '\n## Decisions Recorded\n\n- \`Kind: TREE_HOLD\` entries are posted on the root only\n'" KPR-807
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-807 ]] || \
  th_fail "final r3: a Decisions bullet naming Kind: TREE_HOLD never drops a flagged verdict: $REG_RC $REG_OUT"
# Final r3 advisory 1: an affirmative mention elsewhere in ## Verdict or ## Gate 1 Flags flags
regcase "b.replace('\`ALIGNED\` — no GATE1_AMENDMENT, no GATE1_REFRESH.', '\`MATERIAL_DRIFT\`\n\`GATE1_AMENDMENT\`').replace('Verdict \`ALIGNED\`', 'Verdict \`MATERIAL_DRIFT\`')" KPR-807
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-807 ]] || \
  th_fail "final r3: a bare GATE1_AMENDMENT line under ## Verdict is pending-human: $REG_RC $REG_OUT"
regcase "b + '\n## Gate 1 Flags\n\n- GATE1_REFRESH\n'" KPR-773
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=KPR-773 ]] || \
  th_fail "final r3: a ## Gate 1 Flags body is pending-human: $REG_RC $REG_OUT"
regcase "b + '\n## Gate 1 Flags\n\nNone.\n'" KPR-773
[[ "$REG_RC" == 0 && "$(tail -n 1 <<<"$REG_OUT")" == unresolved=none ]] || \
  th_fail "final r3: an empty ## Gate 1 Flags section is clean: $REG_RC $REG_OUT"
# Kind: anywhere marks a non-verdict entry, and so do the TREE_HOLD headers
python3 - "$TH_SRC" "$SAMPLE" <<'PY' || th_fail "final r2: Kind: detection reads a non-verdict entry as a verdict"
import json, os, sys
src = sys.argv[1]
text = open(os.path.join(src, "tree-step.sh")).read()
body = text.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", src)
g = {"__name__": "tree_step"}; exec(compile(body, "tree-step.sh", "exec"), g)
H = "# Decision Register Entry\n\n"
probes = [H + "Kind: MODE\n", H + "Child: x\nKind: FABLE_MAKEUP\n## Verdict\nALIGNED\n", H + "Session: s\n\nKind: CAPACITY_PARK  \n",
          H + "**Kind:** MODE\n", H + "Epic: KPR-1 · Kind: TREE_HOLD · Key: sync:abc · Scope: tree\n",
          H + "Kind: TREE_HOLD_RULING · Resolves: sync:abc · Outcome: approve\n", H + "- Kind: OPERATOR_RULING\n"]
probes += [n["body"] for n in json.load(open(sys.argv[2]))]
for b in probes:
    nv = g["is_non_verdict"](g["lines_of"](b)[1:])
    if ("Kind: TREE_HOLD" in b or "Kind:" in b.split("\n")[2]) and b.split("\n")[2].startswith(("Kind:", "Epic")) and not nv:
        sys.exit("a header Kind: read as a verdict: %r" % b[:200])
for b in probes[:7]:
    assert g["is_non_verdict"](g["lines_of"](b)[1:]), b
assert not g["is_non_verdict"](g["lines_of"](H + "Kind: (none — a coherence-verdict entry)\nVerdict ALIGNED\n")[1:])
assert not g["is_non_verdict"](g["lines_of"](H + "Verdict ALIGNED\n- `Kind: TREE_HOLD` entries are posted on the root only\n")[1:])
PY

# Final r1 (D76): the landing PR read is asserted, never a truncated window.
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
for n in $(seq 100 148); do tg_pr epic/kpr-501 epic/kpr-500 "$n" CLOSED 0000000; done
tree_row 4 landing open-pr KPR-501 "final r1: 49 closed landing PRs are a complete read"
tg_pr epic/kpr-501 epic/kpr-500 149 CLOSED 0000000
tree_eval KPR-500
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"more than 49 PRs from epic/kpr-501 into epic/kpr-500"* ]] || \
  th_fail "final r1: a full gh pr list window is a read error: $TREE_RC $TREE_OUT"

# --- it writes nothing ------------------------------------------------------
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending; attempt a1 05:00
cp "$TH_STATE" "$TH_TMP/before.json"; : >"$TH_STATE.log"
twt "$TH_TMP/wt-root" epic/kpr-500
st0="$(git -C "$TH_TMP/wt-root" rev-parse HEAD; git -C "$TH_TMP/wt-root" status --porcelain)"
for e in KPR-500 KPR-501 KPR-1; do tree_eval "$e"; done
tree_run tree-step.sh backstop-due KPR-500 --repo "$TH_REPO"
cmp -s "$TH_STATE" "$TH_TMP/before.json" || th_fail "writes nothing: the Linear state changed"
[[ "$(tmutations)" == 0 ]] || th_fail "writes nothing: a mutation was sent"
[[ "$st0" == "$(git -C "$TH_TMP/wt-root" rev-parse HEAD; git -C "$TH_TMP/wt-root" status --porcelain)" ]] || th_fail "writes nothing: the worktree changed"

# --- an unreadable record is exit 2, never skipped ---------------------------
prog; tcomment KPR-500 "${D}05:00:00.000Z" $'# Landing Attempt\n\nSub-epic: `KPR-501`\n'
tree_eval KPR-500
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"unreadable # Landing Attempt"* ]] || th_fail "unreadable attempt: $TREE_RC $TREE_OUT"

# --- KPR-796 § 1: coherence, the one audit and clear predicate for any epic ----
# Pure: the queue order (oldest mergedAt first, ties by PR number; a landing SHA
# outside the PR list by its record's time) and clean/unclean, over coherence_audit
# with the discovery replaced (no network).
python3 - "$TH_SRC/tree-step.sh" <<'PY' || th_fail "KPR-796 § 1: coherence pure table"
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}; exec(compile(body, sys.argv[1], "exec"), g)
def v(sha, verdict="ALIGNED", at="2026-10-11T09:00:00.000Z", i=[0]):
    i[0] += 1
    return {"id": "n%d" % i[0], "createdAt": at,
            "body": "# Decision Register Entry\n\nChild: K · Merge SHA: %s%s\n\n## Verdict\n\n%s\n"
                    % (sha, " · Resolves Merge SHA: " + sha if verdict == "RULING" else "", verdict)}
T = lambda h: g["ts"]("2026-10-11T%02d:00:00Z" % h)
CASES = [  # (prs (sha, hour|None, number), extra (sha, hour), nodes, clean, unregistered)
    ([], [], [], True, "none"),
    ([("aaa1111", 3, 9), ("bbb2222", 1, 12), ("ccc3333", 1, 4)], [], [], False, "ccc3333,bbb2222,aaa1111"),
    ([("aaa1111", 3, 9), ("bbb2222", 1, 12)], [("ddd4444", 2)], [], False, "bbb2222,ddd4444,aaa1111"),
    ([("aaa1111", 3, 9)], [("aaa1111", 0)], [v("aaa1111")], True, "none"),
    ([("aaa1111", 3, 9), ("bbb2222", 1, 12)], [], [v("aaa1111")], False, "bbb2222"),
    ([("aaa1111", 3, 9)], [], [v("aaa1111", "ALIGNED + GATE1_AMENDMENT")], False, "none"),
    ([("aaa1111", 3, 9)], [], [v("aaa1111", "ALIGNED + GATE1_AMENDMENT"),
                                v("aaa1111", "RULING", "2026-10-11T10:00:00.000Z")], True, "none"),
    # a Kind: entry carrying Merge SHA: never registers it (D99)
    ([("aaa1111", 3, 9)], [], [{"id": "k", "createdAt": "2026-10-11T09:00:00.000Z",
      "body": "# Decision Register Entry\n\nKind: MODE · Merge SHA: aaa1111\n\n## Verdict\n\nALIGNED\n"}], False, "aaa1111"),
]
bad = []
for prs, extra, nodes, clean, unreg in CASES:
    g["merged_child_prs"] = lambda git, epic, prs=prs: [(s, T(h) if h is not None else None, n) for s, h, n in prs]
    facts, info = {}, {}
    got = g["coherence_audit"](None, "KPR-1", nodes, facts, [(s, T(h)) for s, h in extra], info)
    if got != clean or facts["coherence-unregistered"] != unreg or info["merged"] != len(set([p[0] for p in prs] + [e[0] for e in extra])):
        bad.append("%r -> %s %s %s" % (prs, got, facts, info))
if bad:
    sys.exit("\n".join(bad))
PY
coh() {  # <epic> [repo] : tree-step.sh coherence
  tree_run tree-step.sh coherence "$1" --repo "${2:-$TH_REPO}"
}
cohf() { sed -n "s/^fact\.$1=//p" <<<"$TREE_OUT"; }
tree_teardown; tree_setup flat; tree_git
# Binding: a checkout that carries epic/<epic> neither locally nor on origin exits 2, naming the repository
coh KPR-1
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"carries no epic/kpr-1"*"keepur/fixture"* ]] || th_fail "KPR-796 § 1: an unbound checkout exits 2: $TREE_RC $TREE_OUT"
coh KPR-11
[[ "$TREE_RC" == 1 ]] || th_fail "KPR-796 § 1: a ticket is exit 1: $TREE_RC $TREE_OUT"
# a local-only epic/<epic> (the unpublished bootstrap) with zero merges reads clean, vacuously
git -C "$TH_REPO" branch epic/kpr-10
coh KPR-10
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == clean && "$(cohf branch)" == local && "$(cohf label)" == yes \
   && "$(cohf merged)" == 0 && "$(cohf unregistered)" == none && "$(cohf repository)" == keepur/fixture ]] || \
  th_fail "KPR-796 § 1: a local-only branch at zero merges is clean: $TREE_OUT"
# ... and unclean with an unresolved entry
tcomment KPR-10 "${D}01:00:00.000Z" "$(trec verdict child=KPR-11 sha=9999999 verdict='ALIGNED + GATE1_AMENDMENT')"
coh KPR-10
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == unclean && "$(cohf unresolved)" == 9999999 ]] || \
  th_fail "KPR-796 § 1: a local-only branch with an unresolved entry is unclean: $TREE_OUT"
# a published flat epic: clean (its one PR registered), then the queue in mergedAt order
tg_branch epic/kpr-1 main
tg_pr mokie/kpr-5 epic/kpr-1 3 MERGED x abc0000aaaa 2026-10-01T12:00:00Z
coh KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == clean && "$(cohf branch)" == published && "$(cohf label)" == no \
   && "$(cohf merged)" == 1 ]] || th_fail "KPR-796 § 1: a flat epic whose merges are registered is clean: $TREE_OUT"
tg_pr mokie/kpr-2 epic/kpr-1 7 MERGED x 7777777aaaa 2026-10-03T00:00:00Z
tg_pr mokie/kpr-3 epic/kpr-1 6 MERGED x 6666666aaaa 2026-10-02T00:00:00Z
tg_pr mokie/kpr-4 epic/kpr-1 5 MERGED x 5555555aaaa 2026-10-02T00:00:00Z
coh KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == unclean && "$(cohf unregistered)" == 5555555aaaa,6666666aaaa,7777777aaaa \
   && "$(cohf merged)" == 4 && "$(cohf unresolved)" == none ]] || th_fail "KPR-796 § 1: the unregistered queue, oldest first: $TREE_OUT"
# a MODE, CAPACITY_PARK and TREE_HOLD entry carrying Merge SHA: never registers it
for k in MODE CAPACITY_PARK TREE_HOLD; do
  tcomment KPR-1 "${D}02:00:00.000Z" "# Decision Register Entry

Kind: $k · Merge SHA: \`5555555aaaa\`

## Verdict

\`ALIGNED\`"
done
coh KPR-1
[[ "$(cohf unregistered)" == 5555555aaaa,6666666aaaa,7777777aaaa ]] || th_fail "KPR-796 § 1: a Kind: entry never registers a SHA: $TREE_OUT"
# an unreadable entry is exit 2, never clean, until a later readable entry with its Merge SHA supersedes it
tcomment KPR-1 "${D}03:00:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-2` · Merge SHA: `7777777aaaa`\n\n## Session\n\n- Run id: `r1`\n'
coh KPR-1
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"no verdict line"* && "$TREE_OUT" != *clean* ]] || th_fail "KPR-796 § 1: an unreadable entry is exit 2: $TREE_RC $TREE_OUT"
tcomment KPR-1 "${D}04:00:00.000Z" "$(trec verdict child=KPR-2 sha=7777777aaaa)"
tcomment KPR-1 "${D}04:01:00.000Z" "$(trec verdict child=KPR-3 sha=6666666aaaa)"
tcomment KPR-1 "${D}04:02:00.000Z" "$(trec verdict child=KPR-4 sha=5555555aaaa)"
coh KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == clean ]] || th_fail "KPR-796 § 1: the superseding repair reads clean: $TREE_RC $TREE_OUT"
# --- KPR-796 § 1 --merge: the gate's question about the PR about to merge (by URL)
python3 - "$TH_SRC/tree-step.sh" <<'PY' || th_fail "KPR-796 § 1: gate_reasons pure table"
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}; exec(compile(body, sys.argv[1], "exec"), g)
CASES = [  # label clean same base -> reasons
    (True, True, True, "epic/kpr-1", []),
    (False, True, True, "epic/kpr-1", ["unarmed"]),
    (True, False, True, "epic/kpr-1", ["unclean"]),
    (True, True, False, None, ["target-mismatch"]),
    (True, True, True, "epic/kpr-9", ["target-mismatch"]),
    (True, True, True, "main", ["target-mismatch"]),
    (False, False, False, None, ["unarmed", "unclean", "target-mismatch"]),
]
bad = [c for c in CASES if g["gate_reasons"](c[0], c[1], c[2], c[3], "KPR-1") != c[4]]
assert g["PR_URL"].fullmatch("https://github.com/keepur/fixture/pull/7") and not g["PR_URL"].fullmatch("7") \
    and not g["PR_URL"].fullmatch("https://github.com/keepur/fixture/pull/7/files")
sys.exit("\n".join(map(repr, bad)) if bad else 0)
PY
URL=https://github.com/keepur/fixture/pull
mgate() {  # <epic> <pr> : coherence --merge
  tree_run tree-step.sh coherence "$1" --repo "$TH_REPO" --merge --pr "$2"
}
tg_pr mokie/kpr-6 epic/kpr-1 20 OPEN 2020202aaaa
mgate KPR-1 "$URL/20"
[[ "$TREE_RC" == 1 && "$(head -n 2 <<<"$TREE_OUT")" == $'refused\nreason=unarmed' && "$(cohf audit)" == clean \
   && "$(cohf base)" == epic/kpr-1 ]] || th_fail "KPR-796 § 1: a clean audit without the label is unarmed: $TREE_RC $TREE_OUT"
tlabel KPR-1 coherence-pending
mgate KPR-1 "$URL/20"
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == armed && "$TREE_OUT" != *reason=* ]] || th_fail "KPR-796 § 1: label + clean is armed: $TREE_RC $TREE_OUT"
: >"$TH_TMP/gh.calls"
mgate KPR-1 https://github.com/keepur/other/pull/20
[[ "$TREE_RC" == 1 && "$TREE_OUT" == *reason=target-mismatch* && "$(cohf base)" == - ]] || th_fail "KPR-796 § 1: a URL in another repository is target-mismatch: $TREE_RC $TREE_OUT"
! grep -q '"view"' "$TH_TMP/gh.calls" || th_fail "KPR-796 § 1: a PR outside the audited repository is never read: $(cat "$TH_TMP/gh.calls")"
mgate KPR-1 https://ghe.example.com/keepur/fixture/pull/20
[[ "$TREE_RC" == 1 && "$TREE_OUT" == *reason=target-mismatch* ]] || th_fail "KPR-796 § 1: a URL on another host is target-mismatch: $TREE_RC $TREE_OUT"
tg_pr mokie/kpr-6 epic/kpr-99 21 OPEN 2121212aaaa
mgate KPR-1 "$URL/21"
[[ "$TREE_RC" == 1 && "$TREE_OUT" == *reason=target-mismatch* && "$(cohf base)" == epic/kpr-99 ]] || th_fail "KPR-796 § 1: another base is target-mismatch: $TREE_RC $TREE_OUT"
for bad in 20 mokie/kpr-6 '$PR' "$URL/20/files" "$URL/x"; do
  mgate KPR-1 "$bad"
  [[ "$TREE_RC" == 2 && "$TREE_OUT" == *"not a pull-request URL"* ]] || th_fail "KPR-796 § 1: --pr [$bad] is exit 2: $TREE_RC $TREE_OUT"
done
tree_run tree-step.sh coherence KPR-1 --repo "$TH_REPO" --merge
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-796 § 1: --merge without --pr is exit 2: $TREE_RC $TREE_OUT"
# KPR-797 pre-PR r1: --sha reads a SHA's registration as the audit does (the
# close-out's one register reader): a usage error for a non-hex value, and
# registered=no / entry=- for a SHA no verdict entry names.
for bad in xyz 123456 "$(printf 'g%.0s' $(seq 7))"; do
  tree_run tree-step.sh coherence KPR-1 --repo "$TH_REPO" --sha "$bad"
  [[ "$TREE_RC" == 2 ]] || th_fail "KPR-797: --sha [$bad] is exit 2: $TREE_RC $TREE_OUT"
done
tree_run tree-step.sh coherence KPR-1 --repo "$TH_REPO" --sha 0000000000000000000000000000000000000abc
[[ "$TREE_RC" == 0 && "$(cohf registered)" == no && "$(cohf entry)" == - ]] || th_fail "KPR-797: --sha, unregistered: $TREE_RC $TREE_OUT"
tree_run tree-step.sh eval KPR-1 --repo "$TH_REPO" --sha 0000000000000000000000000000000000000abc
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-797: --sha is coherence's alone: $TREE_RC $TREE_OUT"
python3 - "$TH_TMP/prs.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
rows.append({"head": "mokie/kpr-6", "base": "epic/kpr-1", "number": 22, "state": "OPEN", "headRefOid": "x",
             "mergeCommit": None, "url": "https://github.com/keepur/fixture/pull/23"})
json.dump(rows, open(sys.argv[1], "w"))
PY
mgate KPR-1 "$URL/22"
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"not $URL/22"* ]] || th_fail "KPR-796 § 1: an answer naming another PR is exit 2: $TREE_RC $TREE_OUT"
mgate KPR-10 "$URL/20"
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"not published on keepur/fixture"* ]] || th_fail "KPR-796 § 1: --merge on a local-only branch is exit 2: $TREE_RC $TREE_OUT"
tg_pr mokie/kpr-6 epic/kpr-1 24 MERGED x 2424242aaaa 2026-10-04T00:00:00Z
mgate KPR-1 "$URL/20"
[[ "$TREE_RC" == 1 && "$(head -n 2 <<<"$TREE_OUT")" == $'refused\nreason=unclean' && "$(cohf unregistered)" == 2424242aaaa ]] || \
  th_fail "KPR-796 § 1: an unregistered merge refuses the next one: $TREE_RC $TREE_OUT"
# GH_HOST naming another authenticated host never redirects the audit: the
# host is always named (the stub answers a bare OWNER/NAME from GH_HOST's host, empty)
export GH_HOST=ghe.example.com
mgate KPR-1 "$URL/20"
[[ "$TREE_RC" == 1 && "$(head -n 2 <<<"$TREE_OUT")" == $'refused\nreason=unclean' && "$(cohf unregistered)" == 2424242aaaa ]] || \
  th_fail "KPR-796 § 1: GH_HOST elsewhere never reads the audit clean: $TREE_RC $TREE_OUT"
coh KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == unclean ]] || th_fail "KPR-796 § 1: GH_HOST elsewhere, coherence stays unclean: $TREE_RC $TREE_OUT"
unset GH_HOST
tcomment KPR-1 "${D}04:03:00.000Z" "$(trec verdict child=KPR-6 sha=2424242aaaa)"
# every gh read names the audited repository, host included
[[ -s "$TH_TMP/gh.calls" ]] && ! grep -v '"--repo", "github.com/keepur/fixture"' "$TH_TMP/gh.calls" | grep -q . || \
  th_fail "KPR-796 § 1: every gh read names the repository and its host: $(cat "$TH_TMP/gh.calls")"
# a gh failure and a full page are exit 2 (D54: never a smaller set)
touch "$TH_TMP/gh.fail"; coh KPR-1; rm -f "$TH_TMP/gh.fail"
[[ "$TREE_RC" == 2 && "$(head -n 1 <<<"$TREE_OUT")" != clean ]] || th_fail "KPR-796 § 1: a gh failure is exit 2: $TREE_RC $TREE_OUT"
python3 - "$TH_TMP/prs.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
rows += [{"head": "h%d" % n, "base": "epic/kpr-1", "number": 100 + n, "state": "MERGED", "headRefOid": "x",
          "mergeCommit": {"oid": "%040x" % (n + 1)}} for n in range(996)]
json.dump(rows, open(sys.argv[1], "w"))
PY
coh KPR-1
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"more than 999 merged PRs into epic/kpr-1"* ]] || th_fail "KPR-796 § 1: a full page is exit 2: $TREE_RC $TREE_OUT"
# another repository's checkout carries no epic/<epic>: exit 2 naming that repository, never an empty clean
OTHER="$TH_TMP/other"; git init -q "$OTHER"; git -C "$OTHER" remote add origin https://github.com/keepur/other.git
git -C "$OTHER" config "url.$TH_TMP/other-origin.git.insteadOf" https://github.com/keepur/other.git; git init -q --bare "$TH_TMP/other-origin.git"
coh KPR-10 "$OTHER"
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"keepur/other"* ]] || th_fail "KPR-796 § 1: another repository's checkout exits 2: $TREE_RC $TREE_OUT"
# a root's audit covers its # Sub-Epic Landed SHAs, sorted by the record's time
prog
tg_pr epic/kpr-501 epic/kpr-500 40 MERGED x 4040404aaaa 2026-10-11T02:00:00Z
tg_pr mokie/kpr-x epic/kpr-500 41 MERGED x 4141414aaaa 2026-10-11T04:00:00Z
tcomment KPR-500 "${D}03:00:00.000Z" "$(trec landed sub=KPR-502 sha=4242424aaaa)"
coh KPR-500
[[ "$TREE_RC" == 0 && "$(cohf unregistered)" == 4040404aaaa,4242424aaaa,4141414aaaa && "$(cohf merged)" == 3 ]] || \
  th_fail "KPR-796 § 1: a root's queue includes its landing SHAs by record time: $TREE_OUT"

# --- KPR-796 § 2: eval and the gate agree on a root's landing merge ----------
# Row 4 names `merge` only on a clean root audit (the gate's predicate): an
# unregistered merge into the root parks it at row 21 coherence-pending,
# pending-human, in digest's coherence-blocked class; registered and ruled, the
# next pass names apply-coherence-pending, then merge (Rec 3); an unreadable
# root entry is exit 2.
prog; running501; done501; rtl501; tlabel KPR-500 coherence-pending
attempt a1 05:00; passall a1 05
tg_pr epic/kpr-501 epic/kpr-500 7 OPEN "$H501"
tg_pr mokie/oob epic/kpr-500 30 MERGED x 3030303aaaa 2026-10-11T06:00:00Z
tree_row 21 none coherence-pending KPR-500 "KPR-796 § 2: an unregistered merge into the root blocks the landing merge"
[[ "$(sed -n 's/^work=//p' <<<"$TREE_OUT")" == pending-human && "$(tree_fact coherence-unregistered)" == 3030303aaaa ]] || \
  th_fail "KPR-796 § 2: the pre-merge block is pending-human with its queue: $TREE_OUT"
tree_run tree-step.sh digest KPR-500 --repo "$TH_REPO"
grep -q $'^coherence-blocked\tKPR-500\tcoherence-pending\t' <<<"$TREE_OUT" || th_fail "KPR-796 § 2: digest lists the pre-merge block: $TREE_OUT"
tcomment KPR-500 "${D}06:10:00.000Z" "$(trec verdict child=oob sha=3030303aaaa verdict='ALIGNED + GATE1_AMENDMENT')"
tree_row 21 none coherence-pending KPR-500 "KPR-796 § 2: an unresolved root entry blocks the landing merge"
tcomment KPR-500 "${D}06:20:00.000Z" $'# Decision Register Entry\n\nChild: `oob` · Merge SHA: `3030303aaaa` · Resolves Merge SHA: `3030303aaaa`\n\n## Verdict\n\n`RULING`\n'
tunlabel KPR-500 coherence-pending  # ruling step 3 clears the label once the audit is clean
tree_row 4 landing apply-coherence-pending KPR-501 "KPR-796 Rec 3: after the ruling's clear, the label first"
tlabel KPR-500 coherence-pending
tree_row 4 landing merge KPR-501 "KPR-796 Rec 3: then the merge"
tcomment KPR-500 "${D}06:30:00.000Z" $'# Decision Register Entry\n\nChild: `oob` · Merge SHA: `3030303aaaa`\n\n## Session\n\n- Run id: `r1`\n'
tree_eval KPR-500
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"no verdict line"* ]] || th_fail "KPR-796 § 2: an unreadable root entry at the merge is exit 2: $TREE_RC $TREE_OUT"

# --- KPR-796 § 3: actionable, guard Step 0's one answer ----------------------
# Pure: one table over every order step and every origin, the ruling map's
# every cell, D62's precedence, the folded step0 exit 2 and the clear re-ask.
python3 - "$TH_SRC/tree-step.sh" <<'PY' || th_fail "KPR-796 § 3: the actionable table"
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}; exec(compile(body, sys.argv[1], "exec"), g)
BASE = {"origin": "guard", "claim": "none", "kind": "flat-epic", "row": "-", "eval": "-", "pending-human": "no",
        "step0": "-", "unregistered": "no", "label": "no", "clean": "yes", "capacity": "no", "broken": "no"}
T = [  # (facts over BASE, answer, step)
    # 1. tree row 2 escalates, for every origin, before anything else
    (dict(kind="root", row="2", eval="escalate", **{"pending-human": "yes"}), "escalate", "escalate"),
    (dict(origin="operator", kind="sub-epic", row="2", eval="escalate", step0="resumable"), "escalate", "escalate"),
    (dict(origin="ruling", claim="-", kind="root", row="2", eval="escalate", step0="active"), "escalate", "escalate"),
    # 3. a dormant epic, operator origin: D62 — pending-human beats resumable
    (dict(origin="operator", step0="resumable", **{"pending-human": "yes"}), "no", "exit"),
    (dict(origin="operator", step0="resumable"), "yes", "acquire"),
    (dict(origin="operator", step0="dormant"), "judge", "acquire"),      # KPR-869 § 4: judge acquires first
    (dict(origin="operator", step0="error"), "no", "stop"),              # KPR-869 B3: a failed step0 read stops
    (dict(origin="operator", step0="dormant", unregistered="yes"), "yes", "acquire"),
    (dict(origin="operator", step0="active", **{"pending-human": "yes"}), "no", "exit"),
    # 4. a root, or a sub-epic off row 27: eval's answer passes through (Rec 2: never filtered to no)
    (dict(kind="root", row="19", eval="yes"), "yes", "acquire"),
    (dict(kind="root", row="9", eval="yes", **{"pending-human": "yes"}), "yes", "acquire"),
    (dict(kind="root", row="18", eval="no"), "no", "exit"),
    (dict(kind="root", row="21", eval="no", unregistered="yes"), "no", "exit"),
    (dict(kind="sub-epic", row="24", eval="yes"), "yes", "acquire"),
    (dict(kind="sub-epic", row="26", eval="no", capacity="yes"), "no", "exit"),
    # 5. a flat epic or a row-27 sub-epic
    (dict(**{"pending-human": "yes"}, unregistered="yes"), "no", "exit"),
    (dict(unregistered="yes"), "yes", "acquire"),
    (dict(kind="sub-epic", row="27", eval="-", unregistered="yes"), "yes", "acquire"),
    (dict(label="yes", clean="yes"), "yes", "acquire"),                  # the stranded-label backstop
    (dict(label="yes", clean="no"), "judge", "acquire"),               # KPR-869 B8: every launchable answer acquires
    (dict(capacity="yes"), "probe", "acquire"),
    (dict(kind="sub-epic", row="27", eval="-", capacity="yes"), "probe", "acquire"),
    (dict(), "judge", "acquire"),
    # another run's fresh claim: no, exit (live driver), whatever else holds
    (dict(claim="other", unregistered="yes"), "no", "exit"),
    (dict(origin="operator", claim="other", step0="resumable"), "no", "exit"),
    # after the acquire (this run's claim): guard on a dormant epic, or a step0 exit 2
    (dict(origin="guard", claim="own", step0="release-no-op", unregistered="yes"), "no", "release-no-op"),
    (dict(origin="guard", claim="own", step0="error", unregistered="yes"), "no", "release-error"),   # A1
    (dict(origin="guard", claim="own", step0="active", unregistered="yes"), "yes", "boot"),
    # operator: the break or dormancy → clear (asked again after a clear exit 2: the same answer)
    (dict(origin="operator", claim="own", step0="active", broken="yes", unregistered="yes"), "yes", "clear"),
    (dict(origin="operator", claim="own", step0="resumable"), "yes", "clear"),
    (dict(origin="operator", claim="own", step0="error", unregistered="yes"), "no", "release-error"),  # A1
    (dict(origin="operator", claim="own", step0="active", unregistered="yes"), "yes", "boot"),
    (dict(origin="guard", claim="own", step0="active", broken="yes", unregistered="yes"), "yes", "boot"),
    # KPR-869 § 4, before the acquire (B4-B9): a guard origin on a dormant or
    # broken epic (the loop break or the legacy hold) answers no and exits,
    # before escalate; it never takes order step 3 (an operator's).
    (dict(step0="release-no-op", unregistered="yes"), "no", "exit"),
    (dict(step0="active", unregistered="yes", **{"break": "loop"}), "no", "exit"),
    (dict(step0="active", unregistered="yes", **{"break": "held"}), "no", "exit"),
    (dict(step0="active", kind="root", row="2", eval="escalate", **{"break": "loop"}), "no", "exit"),
    (dict(step0="active", unregistered="yes", **{"break": "no"}), "yes", "acquire"),
    (dict(step0="error"), "no", "stop"),
    (dict(origin="operator", step0="active", unregistered="yes", **{"break": "loop"}), "yes", "acquire"),
    # after a won acquire (A1-A9), first match; no stop leaves the claim open
    (dict(claim="own", step0="active", unregistered="yes", **{"break": "loop"}), "no", "release-no-op"),   # A2
    (dict(claim="own", step0="active", unregistered="yes", **{"break": "held"}), "no", "release-no-op"),
    (dict(claim="own", step0="active", kind="root", row="2", eval="escalate"), "escalate", "escalate-release"),  # A4
    (dict(origin="operator", claim="own", step0="active", select="escalate"), "escalate", "escalate-release"),
    (dict(claim="own", step0="active", select="no"), "no", "release-no-op"),                        # A5
    (dict(origin="operator", claim="own", step0="active", **{"pending-human": "yes"}), "no", "release-no-op"),
    (dict(claim="own", step0="active", capacity="yes"), "probe", "probe"),                          # A6
    (dict(claim="own", step0="active"), "judge", "judge"),                                          # A7
    (dict(claim="own", step0="active", select="judge"), "judge", "judge"),
    (dict(claim="own", step0="active", select="yes"), "yes", "boot"),                               # A8
    (dict(origin="operator", claim="own", step0="dormant", broken="yes", select="no"), "no", "clear"),  # A3 before A5
    # KPR-797 § 7: step 5 is select --guard's answer; everything before it is unchanged
    (dict(select="yes"), "yes", "acquire"),
    (dict(select="no"), "no", "exit"),
    (dict(select="judge"), "judge", "acquire"),
    (dict(select="escalate", escalate="KPR-9:hotfix"), "escalate", "escalate"),
    (dict(select="yes", **{"pending-human": "yes"}), "no", "exit"),         # pending-human still answers no first
    (dict(select="no", unregistered="yes"), "yes", "acquire"),
    (dict(select="no", label="yes", clean="yes"), "yes", "acquire"),
    (dict(select="yes", capacity="yes"), "probe", "acquire"),
    (dict(kind="sub-epic", row="27", eval="-", select="no"), "no", "exit"),
    (dict(kind="root", row="19", eval="yes", select="no"), "yes", "acquire"),  # step 4 before step 5
    (dict(origin="operator", select="no"), "no", "exit"),                    # an operator start takes the answer
    (dict(origin="operator", step0="dormant", select="no"), "no", "exit"),   # a dormant epic, no open child
]
# the ruling origin's map: every cell (the claim is not read)
for s0 in ("active", "resumable", "dormant", "error"):
    R = dict(origin="ruling", claim="-", step0=s0)
    T.append((dict(R, kind="root", row="2", eval="escalate"), "escalate", "escalate"))
    T.append((dict(R, **{"pending-human": "yes"}), "no", "release"))
    T.append((dict(R, unregistered="yes"), "yes", "register"))
    T.append((dict(R, kind="root", row="19", eval="yes"), "yes", "register"))
    if s0 != "resumable":  # resumable answers yes at order step 3 before probe/judge
        want = "register" if s0 == "active" else "release"
        T.append((dict(R, capacity="yes"), "probe", want))
        T.append((dict(R), "judge", want))
T.append((dict(origin="ruling", claim="-", step0="resumable"), "yes", "register"))
for s0 in ("active", "dormant"):  # KPR-797 § 7: ruling step 4 over select's answers
    R = dict(origin="ruling", claim="-", step0=s0)
    T.append((dict(R, select="escalate"), "escalate", "escalate"))
    T.append((dict(R, select="no"), "no", "release"))
    T.append((dict(R, select="yes"), "yes", "register"))
    T.append((dict(R, select="judge"), "judge", "register" if s0 == "active" else "release"))
bad = []
for over, ans, step in T:
    f = dict(BASE, **over)
    got = g["decide_actionable"](f)[:2]
    if got != (ans, step):
        bad.append("%r -> %r, want %r" % (over, got, (ans, step)))
# a clear exit 2 is asked again: the unchanged state names clear again (D72)
f = dict(BASE, origin="operator", claim="own", step0="dormant", broken="yes")
assert g["decide_actionable"](f)[1] == g["decide_actionable"](dict(f))[1] == "clear"
# KPR-869 create-tests (spec § Testing contract, `actionable-of`): the map's
# properties over a seeded sample of the whole fact space, so no cell the
# table above does not name can break them. Before the acquire every
# launchable answer is `acquire`; `probe` and `judge` name themselves only
# after it; a guard origin never takes step 3 (`clear`) and answers no on a
# dormant or broken epic (exit before the acquire, release-no-op after it);
# after the acquire a no or an escalate always releases, so no stop leaves
# the claim open; and `runner` is no origin at all.
import random
rng = random.Random(869)
SPACE = {"origin": ("guard", "operator", "ruling"), "claim": ("none", "own", "other"),
         "kind": ("flat-epic", "root", "sub-epic"), "row": ("2", "19", "27"), "eval": ("yes", "no", "escalate", "-"),
         "pending-human": ("yes", "no"), "step0": ("active", "resumable", "dormant", "release-no-op", "error", "-"),
         "unregistered": ("yes", "no"), "label": ("yes", "no"), "clean": ("yes", "no"), "capacity": ("yes", "no"),
         "broken": ("yes", "no"), "break": ("loop", "held", "no", "-"), "select": ("yes", "no", "judge", "escalate", "-")}
assert "runner" not in g["ACT_FACTS"]["origin"], "runner is an origin"
LAUNCH = ("yes", "probe", "judge")
for _ in range(20000):
    f = dict(BASE, **{k: rng.choice(v) for k, v in SPACE.items()})
    ans, step, _r = g["decide_actionable"](f)
    tag = repr(f)
    if f["origin"] == "ruling":
        if step not in ("register", "release", "escalate"):
            bad.append("ruling step %s: %s" % (step, tag))
        continue
    if f["claim"] == "other":
        if (ans, step) != ("no", "exit"):
            bad.append("live driver %s %s: %s" % (ans, step, tag))
        continue
    if f["origin"] == "guard" and step == "clear":
        bad.append("guard origin took step 3 (clear): %s" % tag)
    if f["origin"] == "guard" and f["step0"] != "error" and (f["step0"] == "release-no-op" or f["break"] in ("loop", "held")):
        want = ("no", "release-no-op" if f["claim"] == "own" else "exit")
        if (ans, step) != want:
            bad.append("guard on a dormant or broken epic %s %s, want %s: %s" % (ans, step, want, tag))
    if f["claim"] == "none":
        if step not in ("acquire", "exit", "escalate", "stop"):
            bad.append("before the acquire, step %s: %s" % (step, tag))
        if ans in LAUNCH and step != "acquire":
            bad.append("a launchable answer %s before the acquire is %s: %s" % (ans, step, tag))
    else:  # own: after the acquire
        if step in ("acquire", "exit", "stop", "escalate"):
            bad.append("after the acquire, step %s: %s" % (step, tag))
        if ans == "no" and step not in ("release-no-op", "release-error", "clear"):
            bad.append("after the acquire, a no leaves the claim open (%s): %s" % (step, tag))
        if ans == "escalate" and step not in ("escalate-release", "clear"):
            bad.append("after the acquire, an escalate leaves the claim open (%s): %s" % (step, tag))
        if f["origin"] == "operator" and f["step0"] != "error" and (f["broken"] == "yes" or f["step0"] in ("resumable", "dormant")) and step != "clear":
            bad.append("operator after the acquire on a broken or dormant epic: %s: %s" % (step, tag))
        if ans == "probe" and step not in ("probe", "clear"):
            bad.append("probe names itself after the acquire, got %s: %s" % (step, tag))
        if ans == "judge" and step not in ("judge", "clear"):
            bad.append("judge names itself after the acquire, got %s: %s" % (step, tag))
sys.exit("\n".join(bad) if bad else 0)
PY
tree_teardown; tree_setup flat; tree_git
tree_run tree-step.sh actionable-of origin=ruling kind=flat-epic step0=dormant
[[ "$TREE_RC" == 0 && "$(head -n 2 <<<"$TREE_OUT")" == $'actionable=judge\nstep=release' ]] || \
  th_fail "KPR-796 § 3: actionable-of, the pure entry: $TREE_RC $TREE_OUT"
tree_run tree-step.sh actionable-of origin=nobody kind=flat-epic
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-796 § 3: actionable-of refuses an unknown fact: $TREE_RC $TREE_OUT"
tree_run tree-step.sh actionable-of origin=runner kind=flat-epic
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-869 § 4: actionable-of refuses the retired runner origin: $TREE_RC $TREE_OUT"
tree_run tree-step.sh actionable-of origin=guard kind=flat-epic select=escalate escalate=KPR-9:hotfix
[[ "$TREE_RC" == 0 && "$(head -n 3 <<<"$TREE_OUT")" == $'actionable=escalate\nstep=escalate\nreason=select-escalate' \
   && "$(tree_fact escalate)" == KPR-9:hotfix ]] || th_fail "KPR-797 § 7: actionable-of takes select's answer: $TREE_RC $TREE_OUT"
tree_run tree-step.sh actionable-of origin=guard kind=flat-epic select=maybe
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-797 § 7: actionable-of refuses an unknown select answer: $TREE_RC"
# Wiring (three cases, the spec's cap): a flat epic's unregistered merge acquires;
# another run's fresh claim exits reading nothing else (not even the tree: a
# classification error on a claimed root is still no/exit); a root's eval row
# passes through, reading each fact in § 3's order and only where it decides
# (no labels at order step 4; eval's row 2 before the register).
act() { tree_run tree-step.sh actionable "$1" --origin "${2:-guard}" --run runMe --repo "$TH_REPO"; }
act KPR-1 runner
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-869 § 4: actionable refuses the retired runner origin: $TREE_RC $TREE_OUT"
tg_branch epic/kpr-1 main
tg_pr mokie/kpr-2 epic/kpr-1 7 MERGED x 7777777aaaa 2026-10-03T00:00:00Z
act KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 3 <<<"$TREE_OUT")" == $'actionable=yes\nstep=acquire\nreason=unregistered' \
   && "$(tree_fact claim)" == none && "$(tree_fact unregistered)" == yes ]] || th_fail "KPR-796 § 3: a flat epic's unregistered merge: $TREE_RC $TREE_OUT"
tclaim KPR-1 runOther; : >"$TH_TMP/gh.calls"
act KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 2 <<<"$TREE_OUT")" == $'actionable=no\nstep=exit' && "$(tree_fact claim)" == other \
   && "$(tree_fact label)" == - && ! -s "$TH_TMP/gh.calls" ]] || th_fail "KPR-796 § 3: another run's fresh claim reads nothing else: $TREE_RC $TREE_OUT"
prog
act KPR-500
[[ "$TREE_RC" == 0 && "$(tree_fact kind)" == root && "$(tree_fact row)" == 19 && "$(tree_fact label)" == - \
   && "$(head -n 2 <<<"$TREE_OUT")" == $'actionable=yes\nstep=acquire' ]] || th_fail "KPR-796 § 3: a root's eval row passes through: $TREE_RC $TREE_OUT"
tlabel KPR-501 epic-signed-off; tlabel KPR-502 epic-signed-off
act KPR-500
[[ "$TREE_RC" == 0 && "$(head -n 3 <<<"$TREE_OUT")" == $'actionable=escalate\nstep=escalate\nreason=row-2' \
   && "$(tree_fact clean)" == - && "$(tree_fact pending-human)" == - ]] || \
  th_fail "KPR-796 § 3: eval's row 2 answers before the register is read: $TREE_RC $TREE_OUT"
prog; tclaim KPR-500 runOther
tedit "st['issues'].append({'identifier': 'KPR-599', 'parent': 'KPR-500', 'labels': []})"
act KPR-500
[[ "$TREE_RC" == 0 && "$(head -n 3 <<<"$TREE_OUT")" == $'actionable=no\nstep=exit\nreason=live-driver' \
   && "$(tree_fact claim)" == other && "$(tree_fact row)" == - ]] || \
  th_fail "KPR-796 § 3: another run's fresh claim beats a classification error: $TREE_RC $TREE_OUT"

# KPR-797 § 7 wiring: step 5 asks select --guard (gathered from the real
# reads), its exit 2 is actionable's exit 2 (Rec 7), and the probe carries the
# newest CAPACITY_PARK entry's gate.
tree_teardown; tree_setup flat; tree_git
tg_branch epic/kpr-1 main
act KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 3 <<<"$TREE_OUT")" == $'actionable=yes\nstep=acquire\nreason=select-yes' \
   && "$(tree_fact select)" == yes && "$(tree_fact escalate)" == - ]] || th_fail "KPR-797 § 7: step 5 is select's answer: $TREE_RC $TREE_OUT"
tlabel KPR-2 hotfix; tlabel KPR-3 hotfix; tlabel KPR-4 hotfix
act KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 2 <<<"$TREE_OUT")" == $'actionable=escalate\nstep=escalate' \
   && "$(tree_fact escalate)" == KPR-2:hotfix,KPR-3:hotfix,KPR-4:hotfix ]] || th_fail "KPR-797 § 7: a hotfix-only epic escalates: $TREE_RC $TREE_OUT"
cp "$TH_SHIM/epic-step.sh" "$TH_TMP/epic-step.real"
printf '#!/usr/bin/env bash\necho "epic-step: read failed" >&2; exit 2\n' >"$TH_SHIM/epic-step.sh"
act KPR-1
[[ "$TREE_RC" == 2 ]] && ! grep -q '^actionable=' <<<"$TREE_OUT" || th_fail "KPR-797 § 7: select's exit 2 is actionable's (Rec 7): $TREE_RC $TREE_OUT"
# Pre-PR r3: an answer outside select --guard's grammar, on exit 0, is a
# failed read too (revert: a garbled eligible= line read as an answer).
# Pre-PR r30 (finding 1's class): a key named twice (a later `eligible=` or
# `escalate=` line) is outside the grammar too (revert: the first line's
# value read, select=yes).
for garbled in 'eligible=yes' 'eligible=maybe\nescalate=-' 'eligible=yes\nescalate=KPR-2 hotfix' 'garbage' \
    'eligible=yes\nescalate=-\nnext=deliver\neligible=no' 'eligible=no\nescalate=-\nescalate=KPR-2:hotfix' \
    'eligible=yes\nescalate=-\nnext=deliver\nnext=deliver'; do
  printf '#!/usr/bin/env bash\nprintf "%s\\n"\n' "$garbled" >"$TH_SHIM/epic-step.sh"
  act KPR-1
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^actionable=' <<<"$TREE_OUT" || th_fail "pre-PR r3: select answering '$garbled' is a failed read: $TREE_RC $TREE_OUT"
done
cp "$TH_TMP/epic-step.real" "$TH_SHIM/epic-step.sh"
# Pre-PR r3 (§ 7): select's escalate= children ride EVERY step-5 answer as
# fact.escalate=, the probe, the stranded label and the unregistered merge
# included, never only the residue's (revert: escalate=- on each, select unread).
HOT=KPR-2:hotfix,KPR-3:hotfix,KPR-4:hotfix
tlabel KPR-1 pending-capacity
tcomment KPR-1 2026-10-08T00:00:00.000Z $'# Decision Register Entry\n\nKind: CAPACITY_PARK · Gate: `review-final` · Child: `KPR-2`\n'
act KPR-1
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == actionable=probe && "$(tree_fact probe-gate)" == review-final \
   && "$(tree_fact select)" == escalate && "$(tree_fact escalate)" == "$HOT" ]] \
  || th_fail "KPR-797 § 7: the probe carries review-final and the escalate= children (pre-PR r3): $TREE_RC $TREE_OUT"
tcomment KPR-1 2026-10-09T00:00:00.000Z $'# Decision Register Entry\n\nKind: CAPACITY_PARK · Gate: `spec review final` · Child: `KPR-2`\n'
act KPR-1
[[ "$TREE_RC" == 0 && "$(tree_fact probe-gate)" == none ]] || th_fail "KPR-797 § 7: a historical free-form Gate probes without --gate: $TREE_RC $TREE_OUT"
# Pre-PR r3: the capacity read, garbled on exit 0, is a failed read (revert: probe-gate=none).
cp "$TH_SHIM/register-kind.sh" "$TH_SHIM/register-kind.sh.real"
for garbled in 'garbage' 'newest-gate=review-final\npark=x' ''; do
  printf '#!/usr/bin/env bash\n[[ "$1" == capacity ]] && { printf "%s\\n"; exit 0; }\nexec /bin/bash "$0.real" "$@"\n' "$garbled" >"$TH_SHIM/register-kind.sh"
  act KPR-1
  [[ "$TREE_RC" == 2 ]] && ! grep -q '^actionable=' <<<"$TREE_OUT" || th_fail "pre-PR r3: capacity answering '$garbled' is a failed read: $TREE_RC $TREE_OUT"
done
mv "$TH_SHIM/register-kind.sh.real" "$TH_SHIM/register-kind.sh"
tunlabel KPR-1 pending-capacity
tlabel KPR-1 coherence-pending
act KPR-1
[[ "$TREE_RC" == 0 && "$(sed -n 3p <<<"$TREE_OUT")" == reason=stranded-label && "$(tree_fact escalate)" == "$HOT" ]] \
  || th_fail "pre-PR r3: the stranded label carries the escalate= children: $TREE_RC $TREE_OUT"
tunlabel KPR-1 coherence-pending
tg_pr mokie/kpr-x epic/kpr-1 8 MERGED x 9999999aaaa 2026-10-03T00:00:00Z
act KPR-1
[[ "$TREE_RC" == 0 && "$(sed -n 3p <<<"$TREE_OUT")" == reason=unregistered && "$(tree_fact escalate)" == "$HOT" ]] \
  || th_fail "pre-PR r3: the unregistered merge carries the escalate= children: $TREE_RC $TREE_OUT"

# --- KPR-796 § 10: the ruling evaluator, a pure table --------------------------
# Every key type x outcome class, each crash prefix resuming at its first
# missing write, resolved and refused. (Wiring: test-tree-landing-handback.sh
# and test-tree-write.sh, four cases.)
python3 - "$TH_SRC/tree-step.sh" <<'PY' || th_fail "KPR-796 § 10: the ruling table"
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}; exec(compile(body, sys.argv[1], "exec"), g)
BASE = {k: "-" for k in g["RULING_FACTS"]}
BASE.update(hold="unresolved", route="ok", corrective="no")
S = lambda w: ("step", w)
T = [
    # resolved and refused come first, whatever the route
    (dict(type="reval", **{"class": "reject"}, hold="resolved"), S("resolved")),
    (dict(type="rootpr", route="refused", hold="resolved"), S("resolved")),
    (dict(type="landing", **{"class": "approve"}, hold="none"), ("refused", "no-hold")),
    (dict(route="not-a-key", hold="-"), ("refused", "not-a-key")),
    (dict(type="rootpr", route="refused"), ("refused", "route")),                 # a rootpr: reject (§ 9)
    (dict(type="sync", route="refused"), ("refused", "route")),                   # an outcome outside the set
    # reval: approve and redirect write nothing; reject cancels, then its event (D130)
    (dict(type="reval", **{"class": "approve"}), S("ruling")),
    (dict(type="reval", **{"class": "redirect"}), S("ruling")),
    (dict(type="reval", **{"class": "reject"}, cancelled="no", event="no"), S("cancel-subepic")),
    (dict(type="reval", **{"class": "reject"}, cancelled="yes", event="no"), S("cancelled-event")),
    (dict(type="reval", **{"class": "reject"}, cancelled="yes", event="yes"), S("ruling")),
    # rootpr: approve nothing; redirect files its corrective whatever --corrective says (D142)
    (dict(type="rootpr", **{"class": "approve"}), S("ruling")),
    (dict(type="rootpr", **{"class": "redirect"}, filed="no"), S("corrective-subepic")),
    (dict(type="rootpr", **{"class": "redirect"}, filed="no", corrective="no"), S("corrective-subepic")),
    (dict(type="rootpr", **{"class": "redirect"}, filed="yes"), S("ruling")),
    # sync: approve and reject nothing; redirect files one only with --corrective yes
    (dict(type="sync", **{"class": "approve"}), S("ruling")),
    (dict(type="sync", **{"class": "reject"}), S("ruling")),
    (dict(type="sync", **{"class": "redirect"}, filed="no"), S("ruling")),
    (dict(type="sync", **{"class": "redirect"}, corrective="yes", filed="no"), S("corrective-subepic")),
    (dict(type="sync", **{"class": "redirect"}, corrective="yes", filed="yes"), S("ruling")),
    # landing: approve: the canonization is the session's, then the RULING
    (dict(type="landing", **{"class": "approve"}), S("ruling")),
]
# landing: reject and redirect alike: the hand-back, each row-3 step through
# the clear, then the RULING (KPR-869 § 6: no mark, no handback-route refusal)
for c in ("reject", "redirect"):
    L = dict(type="landing", **{"class": c})
    T += [(dict(L, handback="no", row3="-"), S("landing-handback")),
          (dict(L, handback="yes", row3="file-corrective"), S("landing-corrective")),
          (dict(L, handback="yes", row3="strip-ready-to-land"), S("strip-ready-to-land")),
          (dict(L, handback="yes", row3="clear-coherence-pending"), S("clear-coherence-pending")),
          (dict(L, handback="yes", row3="none"), S("ruling"))]
bad = []
for over, want in T:
    got = g["decide_ruling"](dict(BASE, **over))
    if got != want:
        bad.append("%r -> %r, want %r" % (over, got, want))
sys.exit("\n".join(bad) if bad else 0)
PY
tree_run tree-step.sh ruling-of type=landing class=reject handback=yes row3=clear-coherence-pending
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == step=clear-coherence-pending && "$TREE_OUT" != *fact.workdir=* && "$TREE_OUT" != *fact.enqueue=* ]] \
  || th_fail "KPR-796 § 10: ruling-of, the pure entry: $TREE_RC $TREE_OUT"
for f in row3=mark-subepic marked=no; do
  tree_run tree-step.sh ruling-of type=landing class=reject handback=yes "$f"
  [[ "$TREE_RC" == 2 ]] || th_fail "KPR-869 § 6: ruling-of refuses the retired fact $f: $TREE_RC $TREE_OUT"
done
tree_run tree-step.sh ruling-of type=rootpr route=refused
[[ "$TREE_RC" == 1 && "$(head -n 2 <<<"$TREE_OUT")" == $'refused\nreason=route' ]] || th_fail "KPR-796 § 10: ruling-of refused: $TREE_RC $TREE_OUT"
# --- KPR-796 § 11: hard stops eval foresees escalate (pure table) ------------
python3 - "$TH_SRC/tree-step.sh" <<'PY' || th_fail "KPR-796 § 11: the escalate table"
import os, sys
src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}; exec(compile(body, sys.argv[1], "exec"), g)
T = [  # (row, step, facts, reason or None)
    (20, "submit", {"last-landing-in-head": "no"}, "last-landing-not-in-head"),
    (20, "submit", {"last-landing-in-head": "yes"}, None),
    (20, "sync", {"last-landing-in-head": "no"}, None),
    (4, "checkout", {"checkout-path-free": "no", "route": "no-worktree"}, "checkout-path-taken"),
    (4, "checkout", {"checkout-path-free": "yes", "route": "no-worktree"}, None),
    (3, "clear-coherence-pending", {"workdir": "none"}, None),        # KPR-869 § 6: no mark, no no-worktree stop
    (15, "strip-ready-to-land", {"workdir": "none"}, None),           # row 15 strips first: never escalated
    (14, "attempt", {"subepic-coherence-clean": "no"}, "subepic-coherence-unclean"),
    (14, "attempt", {"subepic-coherence-clean": "yes"}, None),
]
bad = []
for row, step, f, want in T:
    got = g["escalate_of"](row, step, f)
    act, work = g["actionable_of"](row, step, f), g["work_of"](row, step, f)
    exp = ("escalate", "pending-human") if want else (act, work)
    if got != want or (want and (act, work) != exp):
        bad.append("%r %r %r -> %r %r %r, want %r" % (row, step, f, got, act, work, want))
if g["actionable_of"](2, "-", {}) != "escalate":  # row 2 unchanged
    bad.append("row 2")
# actionable routes eval's escalate without an acquire, for every origin
BASE = {"origin": "guard", "claim": "none", "kind": "root", "row": "14", "eval": "escalate", "pending-human": "no",
        "step0": "-", "unregistered": "no", "label": "no", "clean": "yes", "capacity": "no", "broken": "no"}
for over, want in ((dict(), ("escalate", "escalate")), (dict(origin="operator"), ("escalate", "escalate")),
                   (dict(origin="ruling", claim="-", step0="active"), ("escalate", "escalate")),
                   (dict(kind="sub-epic", row="25"), ("escalate", "escalate"))):
    got = g["decide_actionable"](dict(BASE, **over))[:2]
    if got != want:
        bad.append("actionable %r -> %r" % (over, got))
sys.exit("\n".join(bad) if bad else 0)
PY

tree_run tree-step.sh ruling-of type=bogus
[[ "$TREE_RC" == 2 ]] || th_fail "KPR-796 § 10: ruling-of refuses an unknown fact: $TREE_RC $TREE_OUT"

echo "PASS test-tree-step"
