#!/usr/bin/env bash
# KPR-784 — the three call sites on the resolver (spec § 1 Call sites, § 4
# Eligibility, § 10): dispatch-eligible.sh, watchdog-scan.sh and claim.sh.
#
# Regression: over the flat fixture, the migrated dispatch-eligible.sh and
# watchdog-scan.sh reproduce byte for byte the outputs captured from the
# UNMODIFIED scripts before any edit (fixtures/epic-tree-baseline/, base
# 48fc0409; neither script had a test then), --epic-only included; and
# claim.sh reproduces its tier-1 liveness decisions (claim-*.out, captured
# from the unmodified claim.sh at origin/epic/kpr-772 by claim_flat_run).
# One deliberate exception, pinned below (spec § 1; plan review advisory 8):
# an epic under a non-epic parent (KPR-300 -> KPR-301 -> KPR-302) has its own
# driver claim read, not its parentless top's as the pre-edit walk-up did.
# Trees: eligibility on epic-of's signoff and either level's coherence-pending
# and an unresolved `tree` hold on root-of (a `dependent:` hold never blocks a
# ticket; a tree hold never sets or satisfies coherence-pending); the tree
# scan, paged, with landed-in-parent never lacking progress; claim liveness
# from epic-of's driver claim; and one epic-of from all three scripts for a
# ticket under a sub-epic. Offline: fixtures/fake-linear-tree.py.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
for s in dispatch-eligible.sh watchdog-scan.sh claim.sh; do /bin/bash -n "$TH_SRC/$s"; done
trap tree_teardown EXIT
TAB=$'\t'
BASE="$TH_FIX/epic-tree-baseline"

set_labels() {  # $1 issue  $2.. labels
  python3 - "$TH_STATE" "$@" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == sys.argv[2]:
        i["labels"] = sys.argv[3:]
json.dump(st, open(sys.argv[1], "w"))
PY
}
add_comment() {  # $1 issue  $2 createdAt  $3 body
  python3 - "$TH_STATE" "$1" "$2" "$3" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == sys.argv[2]:
        i.setdefault("comments", []).append({"id": "k%d" % sum(len(x.get("comments", [])) for x in st["issues"]),
                                             "createdAt": sys.argv[3], "body": sys.argv[4]})
json.dump(st, open(sys.argv[1], "w"))
PY
}

# --- regression: flat epics against the pre-edit baseline ---------------------
tree_setup flat
for t in KPR-2 KPR-3 KPR-4 KPR-5 KPR-11 KPR-20; do
  tree_run dispatch-eligible.sh "$t"
  got="$(printf '%s\nexit=%s\n' "$TREE_OUT" "$TREE_RC")"
  [[ "$got" == "$(cat "$BASE/dispatch-eligible-$t.out")" ]] || th_fail "flat regression: dispatch-eligible $t
$got
baseline
$(cat "$BASE/dispatch-eligible-$t.out")"
done
for e in KPR-1 KPR-10; do
  for mode in "" --epic-only; do
    tree_run watchdog-scan.sh "$e" $mode
    got="$(printf '%s\nexit=%s\n' "$TREE_OUT" "$TREE_RC")"
    [[ "$got" == "$(cat "$BASE/watchdog-scan-$e$mode.out")" ]] || th_fail "flat regression: watchdog-scan $e $mode
$got
baseline
$(cat "$BASE/watchdog-scan-$e$mode.out")"
  done
done
tree_teardown
# claim.sh's driver-backed (tier 1) liveness under a flat epic: a foreign
# claim past its lease, alive only through the epic's driver claim, against
# the baseline claim_flat_run captured from the unmodified claim.sh.
for sc in "KPR-2 KPR-1" "KPR-2 -" "KPR-4 KPR-10" "KPR-11 KPR-10" "KPR-20 KPR-20"; do
  read -r t live <<<"$sc"
  tree_setup flat
  got="$(claim_flat_run "$t" "$live")"
  [[ "$got" == "$(cat "$BASE/claim-$t-live-$live.out")" ]] || th_fail "flat regression: claim.sh $t (live driver claim on $live)
$got
baseline
$(cat "$BASE/claim-$t-live-$live.out")"
  tree_teardown
done

# --- dispatch eligibility in a tree --------------------------------------------
tree_setup tree
tree_expect 0 "eligible: KPR-111" "ticket under a signed sub-epic of a clean root" dispatch-eligible.sh KPR-111
tree_expect 1 "epic KPR-102 lacks epic-signed-off" "epic-signed-off is read on epic-of, not the root" dispatch-eligible.sh KPR-121
set_labels KPR-100 epic epic-signed-off coherence-pending
tree_expect 1 "root KPR-100 is coherence-pending" "a root-level coherence dispute holds the tree" dispatch-eligible.sh KPR-111
set_labels KPR-100 epic epic-signed-off
set_labels KPR-101 epic epic-signed-off coherence-pending
tree_expect 1 "epic KPR-101 is coherence-pending" "the sub-epic's own coherence-pending" dispatch-eligible.sh KPR-111
tree_expect 0 "eligible: KPR-302" "an epic under a non-epic parent is flat: no root checks" dispatch-eligible.sh KPR-302
tree_teardown

tree_setup holds
tree_expect 1 "root KPR-950 has an unresolved tree hold: sync:2222222" \
  "an unresolved tree hold blocks; the dependent: hold and resolved hold do not; no coherence reason" dispatch-eligible.sh KPR-961
add_comment KPR-950 2026-10-11T00:00:00.000Z $'# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `sync:2222222` · Outcome: `approve`\n'
tree_expect 0 "eligible: KPR-961" "ruled: only a dependent: hold remains, which never blocks a ticket" dispatch-eligible.sh KPR-961
set_labels KPR-950 epic epic-signed-off coherence-pending
tree_expect 1 "root KPR-950 is coherence-pending" "a tree-hold ruling never satisfies coherence-pending" dispatch-eligible.sh KPR-961
tree_teardown

tree_setup shapes
tree_run dispatch-eligible.sh KPR-703
[[ "$TREE_RC" == 2 ]] || th_fail "shape error: dispatch-eligible exit $TREE_RC, want 2: $TREE_OUT"
grep -q '^shape-error: KPR-703 is more than three levels below root KPR-700$' <<<"$TREE_OUT" || th_fail "shape error not named: $TREE_OUT"
tree_teardown

# Labels past the first label page (review r3): every label read is paged, so
# a root's coherence-pending, a sub-epic's signoff or an `epic` label past one
# window still decides eligibility; a label page without pagination metadata
# is a read error (exit 2), never eligible.
pad_labels() {  # $1 issue  $2.. labels appended after 260 filler labels
  python3 - "$TH_STATE" "$@" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == sys.argv[2]:
        i["labels"] = ["filler-%03d" % n for n in range(260)] + sys.argv[3:]
json.dump(st, open(sys.argv[1], "w"))
PY
}
tree_setup tree
pad_labels KPR-100 epic epic-signed-off coherence-pending
tree_expect 1 "root KPR-100 is coherence-pending" "a root's coherence-pending past the first label page" dispatch-eligible.sh KPR-111
pad_labels KPR-100 epic-signed-off coherence-pending epic
pad_labels KPR-101 epic-signed-off epic
tree_expect 1 "root KPR-100 is coherence-pending" "an epic label past the first page: root-of stays the root" dispatch-eligible.sh KPR-111
pad_labels KPR-100 epic epic-signed-off
pad_labels KPR-101 epic
tree_expect 1 "epic KPR-101 lacks epic-signed-off" "epic-of's labels, past the first page, are all read" dispatch-eligible.sh KPR-111
pad_labels KPR-101 epic epic-signed-off
tree_expect 0 "eligible: KPR-111" "padded but clean: eligible" dispatch-eligible.sh KPR-111
tree_teardown
for omit in pageInfo hasNextPage; do
  for on in KPR-100 KPR-101; do
    tree_setup tree
    python3 - "$TH_STATE" "$omit" "$on" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st.update(omit=sys.argv[2], omit_in=["labels"], omit_on=[sys.argv[3]])
json.dump(st, open(sys.argv[1], "w"))
PY
    tree_run dispatch-eligible.sh KPR-111
    [[ "$TREE_RC" == 2 ]] && grep -q "^epic-tree: incomplete labels page on $on: no pageInfo.hasNextPage; refusing a partial read$" <<<"$TREE_OUT" \
      && ! grep -q '^eligible' <<<"$TREE_OUT" || th_fail "dispatch-eligible, no labels $omit on $on: exit $TREE_RC: $TREE_OUT"
    tree_run watchdog-scan.sh KPR-100
    [[ "$TREE_RC" == 2 ]] && grep -q "incomplete labels page on $on: no pageInfo.hasNextPage; refusing a partial read$" <<<"$TREE_OUT" \
      || th_fail "watchdog-scan, no labels $omit on $on: exit $TREE_RC: $TREE_OUT"
    tree_teardown
  done
done
# The watchdog's own full-scan reads (resolver-free rows): a GRANDCHILD's
# labels and blocking relations, past their first windows; a missing label
# pageInfo on a row (the resolver, reading it first, refuses too) and a
# missing relation pageInfo (the scan's own read) are both named exit 2.
tree_setup tree
pad_labels KPR-112 spec-ready landed-in-parent
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for n in range(120):
    st["issues"].append({"identifier": "KPR-%d" % (2000 + n), "labels": [], "blocks": ["KPR-112"]})
json.dump(st, open(sys.argv[1], "w"))
PY
tree_run watchdog-scan.sh KPR-100
row="$(grep "^GRANDCHILD${TAB}KPR-101${TAB}KPR-112${TAB}" <<<"$TREE_OUT" || true)"
[[ "$TREE_RC" == 0 ]] && grep -q "${TAB}last_progress=landed-in-parent${TAB}" <<<"$row" \
  && [[ "$(awk -F'\t' '{ print $NF }' <<<"$row" | tr ',' '\n' | wc -l | tr -d ' ')" == 120 ]] \
  || th_fail "watchdog: a row's landed-in-parent and 120 blockers past their first windows: exit $TREE_RC: $row"
tree_teardown
tree_setup tree
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st.update(omit="pageInfo", omit_in=["labels", "inverseRelations"], omit_on=["KPR-112"])
json.dump(st, open(sys.argv[1], "w"))
PY
tree_run watchdog-scan.sh KPR-100
[[ "$TREE_RC" == 2 ]] && grep -q 'incomplete labels page on KPR-112: no pageInfo.hasNextPage; refusing a partial read$' <<<"$TREE_OUT" \
  && ! grep -q '^GRANDCHILD' <<<"$TREE_OUT" || th_fail "watchdog: a row's label page without pageInfo: exit $TREE_RC: $TREE_OUT"
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st.update(omit_in=["inverseRelations"])
json.dump(st, open(sys.argv[1], "w"))
PY
tree_run watchdog-scan.sh KPR-100
[[ "$TREE_RC" == 2 ]] && grep -q '^watchdog-scan: incomplete inverseRelations page on KPR-112: no pageInfo.hasNextPage; refusing a partial read$' <<<"$TREE_OUT" \
  || th_fail "watchdog: a row's relation page without pageInfo: exit $TREE_RC: $TREE_OUT"
tree_teardown

# --- the watchdog's tree scan ---------------------------------------------------
tree_setup tree
tree_run watchdog-scan.sh KPR-100
[[ "$TREE_RC" == 0 ]] || th_fail "tree scan: exit $TREE_RC: $TREE_OUT"
want="EPIC${TAB}KPR-100${TAB}2026-10-01T00:00:00.000Z${TAB}last_progress=2026-10-01T00:00:00.000Z${TAB}epic,epic-signed-off
CHILD${TAB}KPR-101${TAB}2026-10-01T00:00:00.000Z${TAB}started:started${TAB}last_progress=-${TAB}epic,epic-signed-off${TAB}-
GRANDCHILD${TAB}KPR-101${TAB}KPR-111${TAB}2026-10-01T00:00:00.000Z${TAB}started:started${TAB}last_progress=2026-10-03T00:00:00.000Z${TAB}ready-to-implement,spec-ready${TAB}-
GRANDCHILD${TAB}KPR-101${TAB}KPR-112${TAB}2026-10-01T00:00:00.000Z${TAB}started:started${TAB}last_progress=-${TAB}spec-ready${TAB}-
CHILD${TAB}KPR-102${TAB}2026-10-01T00:00:00.000Z${TAB}started:started${TAB}last_progress=-${TAB}epic${TAB}KPR-101
GRANDCHILD${TAB}KPR-102${TAB}KPR-121${TAB}2026-10-01T00:00:00.000Z${TAB}started:started${TAB}last_progress=-${TAB}ready-to-implement,spec-ready${TAB}-
CHILD${TAB}KPR-103${TAB}2026-10-01T00:00:00.000Z${TAB}started:started${TAB}last_progress=-${TAB}epic${TAB}KPR-102"
[[ "$TREE_OUT" == "$want" ]] || th_fail "tree scan:
$TREE_OUT
want
$want"
tree_expect 0 "EPIC${TAB}KPR-101${TAB}2026-10-01T00:00:00.000Z${TAB}last_progress=-${TAB}epic,epic-signed-off" \
  "--epic-only is unchanged for a sub-epic" watchdog-scan.sh KPR-101 --epic-only
# KPR-796 § 12: the re-scan probe. Own-run and bookkeeping writes by the
# automation key do not count; a foreign run's progress write, a human comment
# and a history event each do; a read failure exits 2. The EPIC line stays.
probe() { tree_run watchdog-scan.sh KPR-101 --epic-only --since 2026-10-05T00:00:00Z --exclude-run runMe; }
pc() {  # <createdAt> <body> [user]
  python3 - "$TH_STATE" "$@" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
i = next(x for x in st["issues"] if x["identifier"] == "KPR-101")
c = {"id": "pc%d" % len(i["comments"]), "createdAt": sys.argv[2], "body": sys.argv[3]}
if len(sys.argv) > 4:
    c["user"] = {"id": sys.argv[4]}
i["comments"].append(c)
json.dump(st, open(sys.argv[1], "w"))
PY
}
probe
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "EPIC${TAB}KPR-101${TAB}"*$'\nexternal=no\nreason=none' ]] || th_fail "probe: nothing after since: $TREE_RC $TREE_OUT"
# the key from the keys file alone (no exported key, no hint): the epic names the
# workspace for the identity read, which carries no identifier (the real
# linear-api.sh behind the curl stub, so the key is resolved as in a session)
tree_real_helper
printf 'LINEAR_KPR_API_KEY=file-fake-key\n' >"$TH_TMP/linear.env"
set +e
TREE_OUT="$(PATH="$TH_TMP/bin:$PATH" KPR_LINEAR_ENV_FILE="$TH_TMP/linear.env" \
  env -u LINEAR_API_KEY -u LINEAR_KEY_FOR -u LINEAR_KPR_API_KEY -u LINEAR_DODI_API_KEY \
  /bin/bash "$TH_SHIM/watchdog-scan.sh" KPR-101 --epic-only --since 2026-10-05T00:00:00Z --exclude-run runMe 2>&1)"; TREE_RC=$?
set -e
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "EPIC${TAB}KPR-101${TAB}"*$'\nexternal=no\nreason=none' ]] || \
  th_fail "probe: a keys-file session resolves its workspace from the epic: $TREE_RC $TREE_OUT"
pc 2026-10-04T00:00:00.000Z $'# Lane Checkpoint\n\nRun: runOther' usr-human           # before since
pc 2026-10-06T00:00:00.000Z $'# Lane Checkpoint\n\nRun id: `runMe`'                 # own run
pc 2026-10-06T01:00:00.000Z $'# Driver Claim\n\nRun: runOther'                      # bookkeeping
probe
[[ "$TREE_RC" == 0 && "$(tail -n 2 <<<"$TREE_OUT")" == $'external=no\nreason=none' ]] || th_fail "probe: own and bookkeeping writes count: $TREE_OUT"
pc 2026-10-07T00:00:00.000Z $'# Lane Checkpoint\n\nRun id: `runOther`'
probe
[[ "$(tail -n 2 <<<"$TREE_OUT")" == $'external=yes\nreason=automation-comment@2026-10-07T00:00:00.000Z' ]] || th_fail "probe: a foreign run's progress write: $TREE_OUT"
pc 2026-10-06T12:00:00.000Z 'looks good' usr-human
probe
[[ "$(tail -n 2 <<<"$TREE_OUT")" == $'external=yes\nreason=human-comment@2026-10-06T12:00:00.000Z' ]] || th_fail "probe: a human comment, first: $TREE_OUT"
tedit "iss['KPR-101']['history'] = [{'createdAt': '2026-10-06T06:00:00.000Z'}]"
probe
[[ "$(tail -n 2 <<<"$TREE_OUT")" == $'external=yes\nreason=history@2026-10-06T06:00:00.000Z' ]] || th_fail "probe: a history event, first: $TREE_OUT"
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st["fail"] = ["history"]; json.dump(st, open(sys.argv[1], "w"))
PY
probe
[[ "$TREE_RC" == 2 ]] || th_fail "probe: a read failure exits 2: $TREE_RC $TREE_OUT"
tree_run watchdog-scan.sh KPR-101 --since 2026-10-05T00:00:00Z --exclude-run runMe
[[ "$TREE_RC" == 2 ]] || th_fail "probe: --since needs --epic-only: $TREE_RC"
tree_teardown

tree_setup events
tree_run watchdog-scan.sh KPR-900
grep -q "^CHILD${TAB}KPR-901${TAB}.*${TAB}last_progress=landed-in-parent${TAB}" <<<"$TREE_OUT" \
  || th_fail "a landed-in-parent sub-epic must never read as lacking progress: $TREE_OUT"
grep -q "^CHILD${TAB}KPR-902${TAB}.*${TAB}last_progress=2026-10-02T01:00:00.000Z${TAB}" <<<"$TREE_OUT" \
  || th_fail "a # Revalidation record is progress: $TREE_OUT"
tree_teardown

tree_setup wide
tree_run watchdog-scan.sh KPR-400
[[ "$TREE_RC" == 0 ]] || th_fail "wide scan: exit $TREE_RC: $TREE_OUT"
[[ "$(grep -c "^GRANDCHILD${TAB}KPR-401${TAB}" <<<"$TREE_OUT")" == 130 ]] || th_fail "wide scan: want 130 GRANDCHILD rows past the 100 window"
tree_teardown

# Progress behind 100 newer bookkeeping comments is found past the window; a
# comments page without an explicit hasNextPage is a named read error, never a
# completed window (which would read last_progress=- and exit 0).
tree_setup window
tree_run watchdog-scan.sh KPR-1500
[[ "$TREE_RC" == 0 ]] && grep -q "^CHILD${TAB}KPR-1501${TAB}.*${TAB}last_progress=2026-09-01T00:00:00.000Z${TAB}" <<<"$TREE_OUT" \
  || th_fail "window scan: progress past the newest 100 comments: exit $TREE_RC: $TREE_OUT"
tree_teardown
for omit in pageInfo hasNextPage; do
  tree_setup window
  python3 - "$TH_STATE" "$omit" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st.update(omit=sys.argv[2], omit_in=["comments"], omit_on=["KPR-1501"])
json.dump(st, open(sys.argv[1], "w"))
PY
  tree_run watchdog-scan.sh KPR-1500
  [[ "$TREE_RC" == 2 ]] || th_fail "window scan, no comments $omit: exit $TREE_RC, want 2: $TREE_OUT"
  grep -q '^watchdog-scan: incomplete comments page on KPR-1501: no pageInfo.hasNextPage; refusing a partial read$' <<<"$TREE_OUT" \
    || th_fail "window scan, no comments $omit: not named: $TREE_OUT"
  ! grep -q "^CHILD${TAB}KPR-1501${TAB}" <<<"$TREE_OUT" || th_fail "window scan, no comments $omit: printed a partial-read row: $TREE_OUT"
  tree_teardown
done

tree_setup shapes
tree_run watchdog-scan.sh KPR-500
[[ "$TREE_RC" == 2 ]] && grep -q '^shape-error: non-epic child KPR-502 of root KPR-500$' <<<"$TREE_OUT" \
  || th_fail "watchdog shape error: exit $TREE_RC: $TREE_OUT"
tree_teardown

# --- claim liveness from epic-of's driver claim -------------------------------
# A foreign open claim past its lease is alive only through tier 1: the driver
# claim on epic-of. Under a root, that is the sub-epic's claim, never the root's.
claim_setup() {
  tree_setup tree
  cat >"$TH_SHIM/driver-claim.sh" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$TH_TMP/driver-claim.calls"
[[ "\$1" == status && -f "$TH_TMP/live-\$2" ]] && { cat "$TH_TMP/live-\$2"; exit 0; }
echo "no fresh open driver claim"; exit 1
STUB
  chmod +x "$TH_SHIM/driver-claim.sh"
  add_comment KPR-111 2026-10-01T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-111`\n\n## Claim\n\n- Session run id: `sridF`\n\n## Exit\n\n- Exit state: `<open>`\n'
}
claim_setup
printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n' >"$TH_TMP/live-KPR-100"
tree_run claim.sh KPR-111 deliver-ticket sridMe 2
[[ "$TREE_RC" == 0 ]] || th_fail "the root's driver claim must not keep a sub-epic ticket's claim alive: exit $TREE_RC: $TREE_OUT"
grep -qx 'status KPR-101' "$TH_TMP/driver-claim.calls" || th_fail "tier 1 must read epic-of's (KPR-101) driver claim: $(cat "$TH_TMP/driver-claim.calls")"
tree_teardown
claim_setup
printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n' >"$TH_TMP/live-KPR-101"
tree_run claim.sh KPR-111 deliver-ticket sridMe 2
[[ "$TREE_RC" == 3 ]] || th_fail "the sub-epic's driver claim keeps the ticket's claim alive: exit $TREE_RC: $TREE_OUT"
tree_teardown
# The deliberate exception to the flat baseline (plan review advisory 8; spec
# § 1: epic-of is the direct parent, a flat epic's root-of is itself): for
# KPR-300 (unlabeled, parentless) -> KPR-301 (epic) -> KPR-302, the pre-edit
# claim.sh walked to the parentless top and read KPR-300's driver claim; the
# resolver reads KPR-301's, the epic that drives KPR-302 (the KPR-462-under-
# KPR-342 shape is the bug the resolver fixes, not behaviour to preserve).
legacy_setup() {
  claim_setup
  add_comment KPR-302 2026-10-01T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-302`\n\n## Claim\n\n- Session run id: `sridF`\n\n## Exit\n\n- Exit state: `<open>`\n'
}
legacy_setup
printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n' >"$TH_TMP/live-KPR-301"
tree_run claim.sh KPR-302 deliver-ticket sridMe 2
[[ "$TREE_RC" == 3 ]] || th_fail "advisory 8: KPR-301's driver claim keeps KPR-302's claim alive: exit $TREE_RC: $TREE_OUT"
[[ "$(cat "$TH_TMP/driver-claim.calls")" == "status KPR-301" ]] \
  || th_fail "advisory 8: tier 1 must read KPR-301 alone: $(cat "$TH_TMP/driver-claim.calls")"
tree_teardown
legacy_setup
printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n' >"$TH_TMP/live-KPR-300"
tree_run claim.sh KPR-302 deliver-ticket sridMe 2
[[ "$TREE_RC" == 0 ]] || th_fail "advisory 8: a driver claim on KPR-300 alone must not keep KPR-302's claim alive: exit $TREE_RC: $TREE_OUT"
tree_teardown

# Final r1 issue 2, pinned: an epic marked only by a Gate 1 label under a
# non-epic parent (live: KPR-300, KPR-315 under KPR-342) drives its tickets
# like any flat epic. A ticket under a ticket (live: DOD-1771 <- DOD-1693 <-
# DOD-1688) reads its parent ticket's driver claim at tier 1 (epic-of is the
# direct parent), where the pre-edit walk-up read the parentless top's;
# harmless, because dispatch-eligible.sh refuses it, unchanged.
unlabeled_claim() {  # $1 ticket  $2 issue with the live driver claim  [$3 fixture]
  tree_setup "${3:-unlabeled}"
  cat >"$TH_SHIM/driver-claim.sh" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$TH_TMP/driver-claim.calls"
[[ "\$1" == status && "\$2" == "$2" ]] && { printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n'; exit 0; }
echo "no fresh open driver claim"; exit 1
STUB
  chmod +x "$TH_SHIM/driver-claim.sh"
  add_comment "$1" 2026-10-01T00:00:00.000Z "# Ticket Claim

Ticket: \`$1\`

## Claim

- Session run id: \`sridF\`

## Exit

- Exit state: \`<open>\`
"
  tree_run claim.sh "$1" deliver-ticket sridMe 2
}
unlabeled_claim KPR-1611 KPR-1601
[[ "$TREE_RC" == 3 && "$(cat "$TH_TMP/driver-claim.calls")" == "status KPR-1601" ]] \
  || th_fail "Gate-1-labeled flat epic: tier 1 reads KPR-1601: exit $TREE_RC, calls $(cat "$TH_TMP/driver-claim.calls" 2>/dev/null)"
tree_expect 0 "eligible: KPR-1611" "a ticket under a Gate-1-labeled flat epic is judged on that epic" dispatch-eligible.sh KPR-1611
tree_teardown
unlabeled_claim KPR-1622 KPR-1621
[[ "$TREE_RC" == 3 && "$(cat "$TH_TMP/driver-claim.calls")" == "status KPR-1621" ]] \
  || th_fail "ticket under a ticket: tier 1 reads the parent ticket KPR-1621: exit $TREE_RC, calls $(cat "$TH_TMP/driver-claim.calls" 2>/dev/null)"
tree_expect 1 "epic KPR-1621 lacks epic-signed-off" "a ticket under a ticket is refused, unchanged" dispatch-eligible.sh KPR-1622
tree_teardown
unlabeled_claim KPR-1622 KPR-1620
[[ "$TREE_RC" == 0 ]] || th_fail "ticket under a ticket: the top's driver claim alone no longer keeps it alive: exit $TREE_RC: $TREE_OUT"
tree_teardown

# Final r2 issue A, pinned: tree membership reads `epic` only. (a) The DOD-766
# shape (a Gate-1-only epic under an unlabeled parent, with a Gate-1-only child
# epic): each epic drives its own tickets, nothing is a shape error. (b) An
# `epic` root's Gate-1-only child is a shape error at every call site. (c) A
# Gate-1-only epic under an `epic` flat epic drives its own tickets.
unlabeled_claim KPR-1704 KPR-1702 gate1
[[ "$TREE_RC" == 3 && "$(cat "$TH_TMP/driver-claim.calls")" == "status KPR-1702" ]] \
  || th_fail "(a) Gate-1-only child epic: tier 1 reads KPR-1702: exit $TREE_RC, calls $(cat "$TH_TMP/driver-claim.calls" 2>/dev/null)"
tree_expect 0 "eligible: KPR-1704" "(a) a ticket of the Gate-1-only child epic is judged on it" dispatch-eligible.sh KPR-1704
tree_expect 0 "eligible: KPR-1703" "(a) a ticket of the Gate-1-only parent epic is judged on it" dispatch-eligible.sh KPR-1703
tree_run claim.sh KPR-1722 deliver-ticket sridMe 2
[[ "$TREE_RC" == 2 ]] && grep -q '^shape-error: non-epic child KPR-1722 of root KPR-1720' <<<"$TREE_OUT" \
  || th_fail "(b) claim.sh on a root's Gate-1-only child: exit $TREE_RC: $TREE_OUT"
tree_run dispatch-eligible.sh KPR-1722
[[ "$TREE_RC" == 2 ]] && grep -q '^shape-error: non-epic child KPR-1722 of root KPR-1720' <<<"$TREE_OUT" \
  || th_fail "(b) dispatch-eligible.sh on a root's Gate-1-only child: exit $TREE_RC: $TREE_OUT"
tree_teardown
unlabeled_claim KPR-1752 KPR-1751 gate1
[[ "$TREE_RC" == 3 && "$(cat "$TH_TMP/driver-claim.calls")" == "status KPR-1751" ]] \
  || th_fail "(c) Gate-1-only epic under an epic flat epic: tier 1 reads KPR-1751: exit $TREE_RC, calls $(cat "$TH_TMP/driver-claim.calls" 2>/dev/null)"
tree_expect 0 "eligible: KPR-1752" "(c) its ticket is judged on it" dispatch-eligible.sh KPR-1752
tree_teardown

tree_setup shapes
tree_run claim.sh KPR-703 deliver-ticket sridMe 2
[[ "$TREE_RC" == 2 ]] && grep -q '^shape-error:' <<<"$TREE_OUT" || th_fail "claim.sh on a shape error: exit $TREE_RC: $TREE_OUT"
tree_teardown

# --- integration: one epic-of from all three scripts --------------------------
claim_setup
set_labels KPR-101 epic epic-signed-off coherence-pending
tree_run claim.sh KPR-111 deliver-ticket sridMe 2
claim_epic="$(sed -n 's/^status //p' "$TH_TMP/driver-claim.calls")"
tree_run dispatch-eligible.sh KPR-111
elig_epic="$(sed -n 's/^epic \(KPR-[0-9]*\) is coherence-pending$/\1/p' <<<"$TREE_OUT")"
tree_run watchdog-scan.sh KPR-100
scan_epic="$(awk -F'\t' '$1 == "GRANDCHILD" && $3 == "KPR-111" { print $2 }' <<<"$TREE_OUT")"
[[ "$claim_epic" == KPR-101 && "$elig_epic" == KPR-101 && "$scan_epic" == KPR-101 ]] \
  || th_fail "one epic-of: claim.sh=$claim_epic dispatch-eligible.sh=$elig_epic watchdog-scan.sh=$scan_epic, want KPR-101 from all three"
tree_teardown

echo "tree call-site tests ok"
