#!/usr/bin/env bash
# KPR-784 — epic-tree.sh, the issue-tree resolver (spec § 1, § 7 Cursor):
# kinds, epic-of and root-of at every depth, each shape error, dependents from
# blocked-by edges, descendants, trees refusing a second active tree, paging
# past one window, and the revalidation-gap set-difference. Offline: the
# shim-dir pattern over fixtures/fake-linear-tree.py.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/epic-tree.sh"
trap tree_teardown EXIT
TAB=$'\t'

# --- flat epics: epic-of = root-of = the epic; a ticket's epic is its parent --
tree_setup flat
tree_expect 0 flat-epic "flat kind (unlabeled parentless epic)" epic-tree.sh kind KPR-1
tree_expect 0 ticket "flat ticket kind" epic-tree.sh kind KPR-2
tree_expect 0 KPR-1 "flat epic-of epic" epic-tree.sh epic-of KPR-1
tree_expect 0 KPR-1 "flat root-of epic" epic-tree.sh root-of KPR-1
tree_expect 0 KPR-1 "flat epic-of ticket" epic-tree.sh epic-of KPR-2
tree_expect 0 KPR-1 "flat root-of ticket" epic-tree.sh root-of KPR-2
tree_expect 0 KPR-1 "flat epic-of by uuid" epic-tree.sh epic-of uuid-KPR-2
tree_expect 0 "" "flat epic has no sub-epics" epic-tree.sh subepics KPR-1
tree_expect 0 "" "flat epic has no revalidation gap" epic-tree.sh revalidation-gap KPR-1
tree_expect 1 "epic-tree: KPR-2 is a ticket, not an epic" "subepics needs an epic" epic-tree.sh subepics KPR-2
tree_expect 0 "KPR-1${TAB}KPR-1" "trees: one flat epic" epic-tree.sh trees KPR-1
tree_expect 1 "KPR-1${TAB}KPR-1
KPR-10${TAB}KPR-10
more than one active tree: KPR-1 KPR-10" "trees: two flat epics are two trees" epic-tree.sh trees KPR-1 KPR-10
tree_teardown

# --- flat shapes beyond the `epic` label (final r1 issue 2) --------------------
# An epic marked only by a Gate 1 label under a non-epic parent (live: KPR-300,
# KPR-315 under KPR-342) is a flat epic: epic-of = root-of = itself, and
# `trees` keeps two such siblings apart. A ticket under a ticket (live:
# DOD-1771 <- DOD-1693 <- DOD-1688): epic-of is the direct parent ticket.
tree_setup unlabeled
tree_expect 0 flat-epic "epic-signed-off without epic, under a non-epic parent" epic-tree.sh kind KPR-1601
tree_expect 0 KPR-1601 "its epic-of is itself" epic-tree.sh epic-of KPR-1601
tree_expect 0 KPR-1601 "its root-of is itself" epic-tree.sh root-of KPR-1601
tree_expect 0 flat-epic "awaiting-epic-signoff without epic" epic-tree.sh kind KPR-1602
tree_expect 0 KPR-1602 "awaiting-epic-signoff: root-of is itself" epic-tree.sh root-of KPR-1602
tree_expect 0 KPR-1601 "its ticket's epic-of" epic-tree.sh epic-of KPR-1611
tree_expect 0 KPR-1601 "its ticket's root-of stops at the epic" epic-tree.sh root-of KPR-1611
tree_expect 0 flat-epic "their unlabeled parentless parent stays flat" epic-tree.sh kind KPR-1600
tree_expect 0 ticket "an unlabeled parented issue stays a ticket" epic-tree.sh kind KPR-1603
tree_expect 1 "KPR-1601${TAB}KPR-1601
KPR-1602${TAB}KPR-1602
more than one active tree: KPR-1601 KPR-1602" "trees: two Gate-1-labeled siblings are two trees" epic-tree.sh trees KPR-1601 KPR-1602
tree_expect 0 ticket "a ticket under a ticket" epic-tree.sh kind KPR-1622
tree_expect 0 KPR-1621 "a ticket under a ticket: epic-of is the parent ticket" epic-tree.sh epic-of KPR-1622
tree_expect 0 KPR-1620 "a ticket under a ticket: root-of is the epic above" epic-tree.sh root-of KPR-1622
tree_teardown

# --- tree membership reads `epic` only (final r2 issue A) --------------------
# A Gate 1 label marks an epic for the flat answers alone; it never makes a root
# or a sub-epic, and inside a tree it is read like an unlabeled issue.
tree_setup gate1
# (a) The DOD-766 shape: two flat epics, their tickets on their direct parent.
tree_expect 0 flat-epic "(a) a Gate-1-only epic with a Gate-1-only child is no root" epic-tree.sh kind KPR-1701
tree_expect 0 KPR-1701 "(a) its root-of is itself" epic-tree.sh root-of KPR-1701
tree_expect 0 flat-epic "(a) the Gate-1-only child epic is no sub-epic" epic-tree.sh kind KPR-1702
tree_expect 0 KPR-1702 "(a) the child epic's epic-of is itself" epic-tree.sh epic-of KPR-1702
tree_expect 0 KPR-1702 "(a) the child epic's root-of is itself" epic-tree.sh root-of KPR-1702
tree_expect 0 KPR-1701 "(a) a ticket of the upper epic" epic-tree.sh epic-of KPR-1703
tree_expect 0 KPR-1701 "(a) its root-of" epic-tree.sh root-of KPR-1703
tree_expect 0 KPR-1702 "(a) a ticket of the lower epic" epic-tree.sh epic-of KPR-1704
tree_expect 0 KPR-1702 "(a) its root-of stops at its own epic" epic-tree.sh root-of KPR-1704
tree_expect 0 "" "(a) a Gate-1-only epic has no sub-epics" epic-tree.sh subepics KPR-1701
tree_expect 1 "KPR-1701${TAB}KPR-1701
KPR-1702${TAB}KPR-1702
more than one active tree: KPR-1701 KPR-1702" "(a) trees: two flat epics, never one tree" epic-tree.sh trees KPR-1701 KPR-1702
# (b) An `epic` root's Gate-1-only child is a non-epic child: a shape error.
tree_expect 3 "shape-error: non-epic child KPR-1722 of root KPR-1720" "(b) the root" epic-tree.sh kind KPR-1720
tree_expect 3 "shape-error: non-epic child KPR-1722 of root KPR-1720" "(b) the Gate-1-only child" epic-tree.sh kind KPR-1722
tree_expect 3 "shape-error: non-epic child KPR-1722 of root KPR-1720" "(b) its sound sibling" epic-tree.sh epic-of KPR-1721
# Under a sub-epic, a Gate-1-only issue is the sub-epic's ticket, never an epic.
tree_expect 0 ticket "(b) Gate-1-only under a sub-epic is a ticket" epic-tree.sh kind KPR-1732
tree_expect 0 KPR-1731 "(b) its epic-of is the sub-epic" epic-tree.sh epic-of KPR-1732
tree_expect 0 KPR-1730 "(b) its root-of is the root" epic-tree.sh root-of KPR-1732
# (c) A Gate-1-only epic under an `epic` FLAT epic: outside any tree, so a flat
# epic of its own driving its tickets (advisory 8); the parent stays flat.
tree_expect 0 flat-epic "(c) the epic-labeled parent stays flat" epic-tree.sh kind KPR-1750
tree_expect 0 flat-epic "(c) the Gate-1-only child is a flat epic" epic-tree.sh kind KPR-1751
tree_expect 0 KPR-1751 "(c) its root-of is itself" epic-tree.sh root-of KPR-1751
tree_expect 0 KPR-1751 "(c) its ticket's epic-of" epic-tree.sh epic-of KPR-1752
tree_expect 0 KPR-1751 "(c) its ticket's root-of" epic-tree.sh root-of KPR-1752
tree_expect 0 KPR-1750 "(c) the parent's own ticket" epic-tree.sh epic-of KPR-1753
tree_expect 1 "KPR-1750${TAB}KPR-1750
KPR-1751${TAB}KPR-1751
more than one active tree: KPR-1750 KPR-1751" "(c) trees: two flat epics, never one tree" epic-tree.sh trees KPR-1750 KPR-1751
# No `epic` label anywhere on the chain (every dodi epic): no children read.
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st["fail"] = ["children"]; json.dump(st, open(sys.argv[1], "w"))
PY
tree_expect 0 flat-epic "(a) no children scan resolves a Gate-1-only epic" epic-tree.sh kind KPR-1701
tree_expect 0 KPR-1702 "(a) no children scan resolves its ticket" epic-tree.sh epic-of KPR-1704
tree_teardown

# --- a tree: root -> sub-epics -> tickets -------------------------------------
tree_setup tree
tree_expect 0 root "root kind" epic-tree.sh kind KPR-100
tree_expect 0 sub-epic "sub-epic kind" epic-tree.sh kind KPR-101
tree_expect 0 ticket "tree ticket kind" epic-tree.sh kind KPR-111
tree_expect 0 KPR-100 "root epic-of" epic-tree.sh epic-of KPR-100
tree_expect 0 KPR-100 "root root-of" epic-tree.sh root-of KPR-100
tree_expect 0 KPR-101 "sub-epic epic-of" epic-tree.sh epic-of KPR-101
tree_expect 0 KPR-100 "sub-epic root-of" epic-tree.sh root-of KPR-101
tree_expect 0 KPR-101 "ticket epic-of is its sub-epic" epic-tree.sh epic-of KPR-111
tree_expect 0 KPR-100 "ticket root-of is the root" epic-tree.sh root-of KPR-111
tree_expect 0 KPR-102 "ticket under the second sub-epic" epic-tree.sh epic-of KPR-121
# The KPR-462-under-KPR-342 shape: an epic under a non-epic parent outside any
# labeled tree is a flat epic, its own root — the walk-to-the-parentless-top it replaces was the bug.
tree_expect 0 flat-epic "epic under a non-epic parent" epic-tree.sh kind KPR-301
tree_expect 0 KPR-301 "its ticket's root-of stops at the epic" epic-tree.sh root-of KPR-302
tree_expect 0 KPR-301 "its ticket's epic-of" epic-tree.sh epic-of KPR-302
tree_expect 0 "KPR-101${TAB}started${TAB}epic,epic-signed-off${TAB}-
KPR-102${TAB}started${TAB}epic${TAB}KPR-101
KPR-103${TAB}started${TAB}epic${TAB}KPR-102" "subepics in dependency order" epic-tree.sh subepics KPR-100
tree_expect 0 "KPR-102" "dependents from blocked-by edges" epic-tree.sh dependents KPR-101
tree_expect 0 "KPR-103" "dependents of the middle sub-epic" epic-tree.sh dependents KPR-102
tree_expect 0 "" "the last sub-epic has no dependents" epic-tree.sh dependents KPR-103
tree_expect 0 "KPR-101${TAB}KPR-100${TAB}started
KPR-102${TAB}KPR-100${TAB}started
KPR-103${TAB}KPR-100${TAB}started
KPR-111${TAB}KPR-101${TAB}started
KPR-112${TAB}KPR-101${TAB}started
KPR-121${TAB}KPR-102${TAB}started" "descendants, breadth first" epic-tree.sh descendants KPR-100
# KPR-785: --labels adds each descendant's labels from the same read.
tree_expect 0 "KPR-101${TAB}KPR-100${TAB}started${TAB}epic,epic-signed-off
KPR-102${TAB}KPR-100${TAB}started${TAB}epic
KPR-103${TAB}KPR-100${TAB}started${TAB}epic
KPR-111${TAB}KPR-101${TAB}started${TAB}ready-to-implement,spec-ready
KPR-112${TAB}KPR-101${TAB}started${TAB}spec-ready
KPR-121${TAB}KPR-102${TAB}started${TAB}ready-to-implement,spec-ready" "descendants --labels" epic-tree.sh descendants KPR-100 --labels
tree_expect 2 "usage: epic-tree.sh kind|epic-of|root-of|subepics|dependents|descendants [--labels]|holds [--all]|labels|revalidation-gap|ready-records <issue> | trees <epic>... | key <text> | route <key> [<outcome>] | outcome <key> <outcome>" \
  "an option belongs to its own action" epic-tree.sh kind KPR-100 --labels
tree_expect 0 "KPR-100${TAB}KPR-101" "trees: a root's active sub-epic is one tree" epic-tree.sh trees KPR-101
tree_expect 0 "KPR-100${TAB}KPR-100,KPR-101" "trees: root plus its sub-epic" epic-tree.sh trees KPR-100 KPR-101
# KPR-785 (KPR-784 advisory 1 / D75): a completed legacy epic whose shape is
# malformed (live: KPR-386 still signed off, KPR-409 a stray `epic` child) is
# not active: trees leaves it out instead of failing every guard run.
python3 - "$TH_STATE" <<'PY2'
import json, sys
st = json.load(open(sys.argv[1]))
st["issues"] += [{"identifier": "KPR-386", "labels": ["epic", "epic-signed-off"], "state": "completed"},
                 {"identifier": "KPR-409", "parent": "KPR-386", "labels": ["epic"], "state": "completed"},
                 {"identifier": "KPR-410", "parent": "KPR-386", "labels": [], "state": "completed"},
                 {"identifier": "KPR-387", "labels": ["epic-signed-off"], "state": "canceled"}]
json.dump(st, open(sys.argv[1], "w"))
PY2
tree_expect 3 "shape-error: non-epic child KPR-410 of root KPR-386" "the legacy shape itself is malformed" epic-tree.sh kind KPR-386
tree_expect 0 "KPR-100${TAB}KPR-100,KPR-101" "trees: a completed malformed epic is left out" epic-tree.sh trees KPR-100 KPR-386 KPR-101 KPR-387
tree_expect 0 "" "trees: only terminal epics: no active tree" epic-tree.sh trees KPR-386
tree_expect 1 "KPR-100${TAB}KPR-101
KPR-301${TAB}KPR-301
more than one active tree: KPR-100 KPR-301" "trees refuses a second active tree" epic-tree.sh trees KPR-101 KPR-301
# Two active sub-epics (§ 5: signed off, not landed-in-parent).
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == "KPR-102":
        i["labels"] = ["epic", "epic-signed-off"]
json.dump(st, open(sys.argv[1], "w"))
PY
tree_expect 1 "KPR-100${TAB}KPR-101,KPR-102
tree KPR-100 has 2 active sub-epics: KPR-101 KPR-102" "trees refuses two active sub-epics" epic-tree.sh trees KPR-101 KPR-102
tree_teardown

# --- shape errors: named, exit 3 ----------------------------------------------
tree_setup shapes
tree_expect 3 "shape-error: non-epic child KPR-502 of root KPR-500" "root with a non-epic child" epic-tree.sh kind KPR-500
tree_expect 3 "shape-error: non-epic child KPR-502 of root KPR-500" "the non-epic child itself" epic-tree.sh epic-of KPR-502
tree_expect 3 "shape-error: non-epic child KPR-502 of root KPR-500" "a sub-epic of that root" epic-tree.sh root-of KPR-501
tree_expect 3 "shape-error: epic KPR-602 under sub-epic KPR-601" "epic under a sub-epic" epic-tree.sh kind KPR-602
tree_expect 3 "shape-error: KPR-703 is more than three levels below root KPR-700" "depth > 3" epic-tree.sh epic-of KPR-703
# The whole tree is validated from any query point: the root, a sound sub-epic
# or a sound ticket of a malformed tree gets the shape error, never an answer.
tree_expect 3 "shape-error: epic KPR-602 under sub-epic KPR-601" "the root of a tree with an epic under a sub-epic" epic-tree.sh kind KPR-600
tree_expect 3 "shape-error: epic KPR-602 under sub-epic KPR-601" "descendants of that root" epic-tree.sh descendants KPR-600
tree_expect 3 "shape-error: KPR-703 is more than three levels below root KPR-700" "the root of a too-deep tree" epic-tree.sh kind KPR-700
tree_expect 3 "shape-error: KPR-703 is more than three levels below root KPR-700" "descendants of a too-deep tree" epic-tree.sh descendants KPR-700
tree_expect 3 "shape-error: KPR-703 is more than three levels below root KPR-700" "a depth-3 ticket of a too-deep tree" epic-tree.sh epic-of KPR-702
tree_expect 3 "shape-error: non-epic child KPR-502 of root KPR-500" "descendants of a root with a non-epic child" epic-tree.sh descendants KPR-500
# An `epic` label on the fourth level does not make it a flat epic of its own.
tree_expect 3 "shape-error: KPR-713 is more than three levels below root KPR-710" "an epic-labeled fourth level" epic-tree.sh kind KPR-713
tree_expect 3 "shape-error: KPR-713 is more than three levels below root KPR-710" "its root" epic-tree.sh kind KPR-710
tree_expect 3 "shape-error: dependency cycle among sub-epics of KPR-800: KPR-801, KPR-802" "dependency cycle" epic-tree.sh subepics KPR-800
tree_teardown

# --- paging past one window ---------------------------------------------------
tree_setup wide
tree_run epic-tree.sh descendants KPR-400
[[ "$TREE_RC" == 0 ]] || th_fail "wide descendants: exit $TREE_RC: $TREE_OUT"
[[ "$(wc -l <<<"$TREE_OUT" | tr -d ' ')" == 131 ]] || th_fail "wide descendants: want 131 rows (1 sub-epic + 130 tickets), got $(wc -l <<<"$TREE_OUT")"
grep -q "^KPR-1129${TAB}KPR-401" <<<"$TREE_OUT" || th_fail "wide descendants: the 130th ticket (past the 100 window) is missing"
tree_expect 0 KPR-401 "a ticket past the first window resolves" epic-tree.sh epic-of KPR-1129
[[ "$(grep -c 'issue' "$TH_STATE.log")" -gt 0 ]] || th_fail "wide: the fake saw no reads"
tree_teardown
# A page without pagination metadata is incomplete: a named read error, never 101 rows.
for omit in pageInfo hasNextPage; do
  tree_setup wide
  python3 - "$TH_STATE" "$omit" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st.update(omit=sys.argv[2], omit_in=["children"]); json.dump(st, open(sys.argv[1], "w"))
PY
  tree_run epic-tree.sh descendants KPR-400
  [[ "$TREE_RC" == 2 ]] || th_fail "no $omit: exit $TREE_RC, want 2: $TREE_OUT"
  grep -q '^epic-tree: incomplete children page on KPR-[0-9]*: no pageInfo.hasNextPage; refusing a partial read$' <<<"$TREE_OUT" \
    || th_fail "no $omit: not named: $TREE_OUT"
  tree_teardown
done

# Labels are paged too (review r3): an `epic` label past the first label
# window (250) still makes a root a root and a sub-epic a sub-epic; root-of
# never falls back to the sub-epic, so the root checks are never bypassed.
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
pad_labels KPR-100 epic epic-signed-off
pad_labels KPR-101 epic epic-signed-off
tree_expect 0 root "an epic label past the first label page: still a root" epic-tree.sh kind KPR-100
tree_expect 0 sub-epic "a sub-epic's epic label past the first page (node read)" epic-tree.sh kind KPR-101
tree_expect 0 KPR-100 "root-of a ticket under a padded sub-epic is the root" epic-tree.sh root-of KPR-111
tree_expect 0 KPR-101 "epic-of that ticket" epic-tree.sh epic-of KPR-111
tree_expect 0 "KPR-101${TAB}started${TAB}epic,epic-signed-off,$(printf 'filler-%03d,' $(seq 0 259) | sed 's/,$//')${TAB}-
KPR-102${TAB}started${TAB}epic${TAB}KPR-101
KPR-103${TAB}started${TAB}epic${TAB}KPR-102" "subepics reads a child row's labels past the first page" epic-tree.sh subepics KPR-100
tree_run epic-tree.sh labels KPR-100
[[ "$TREE_RC" == 0 && "$(wc -l <<<"$TREE_OUT" | tr -d ' ')" == 262 ]] && grep -qx epic <<<"$TREE_OUT" \
  || th_fail "labels: want all 262 labels, epic among them: exit $TREE_RC, $(wc -l <<<"$TREE_OUT") lines"
tree_teardown
tree_setup tree
tree_expect 0 "epic
epic-signed-off" "labels: sorted, one per line" epic-tree.sh labels KPR-100
tree_expect 0 "" "labels: none is empty" epic-tree.sh labels KPR-300
tree_teardown
# A label page without pagination metadata is a named read error (exit 2),
# never a short label set: on the queried node and on a child row.
for omit in pageInfo hasNextPage; do
  for on in KPR-100 KPR-101; do
    tree_setup tree
    python3 - "$TH_STATE" "$omit" "$on" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st.update(omit=sys.argv[2], omit_in=["labels"], omit_on=[sys.argv[3]])
json.dump(st, open(sys.argv[1], "w"))
PY
    tree_expect 2 "epic-tree: incomplete labels page on $on: no pageInfo.hasNextPage; refusing a partial read" \
      "no labels $omit on $on" epic-tree.sh root-of KPR-111
    tree_teardown
  done
done

# --- the revalidation gap (set-difference) ------------------------------------
tree_setup events
tree_expect 0 "landed:abc1234${TAB}KPR-901${TAB}KPR-903" "one lost fan-out: the landing pair on KPR-903" epic-tree.sh revalidation-gap KPR-900
# A cancellation pair is an event too: drop its closing # Revalidation and it
# opens in the gap beside the landing pair; the gap lists it.
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == "KPR-903":
        i["comments"] = [c for c in i["comments"] if "Event: `cancelled:KPR-904`" not in c["body"]]
json.dump(st, open(sys.argv[1], "w"))
PY
tree_run epic-tree.sh revalidation-gap KPR-900
[[ "$TREE_RC" == 0 ]] || th_fail "open cancellation pair: exit $TREE_RC: $TREE_OUT"
grep -qx "cancelled:KPR-904${TAB}KPR-904${TAB}KPR-903" <<<"$TREE_OUT" || th_fail "an unclosed cancellation pair must be in the gap: $TREE_OUT"
grep -qx "landed:abc1234${TAB}KPR-901${TAB}KPR-903" <<<"$TREE_OUT" || th_fail "the landing pair stays open too: $TREE_OUT"
tree_teardown
tree_setup events
tree_expect 0 "landed:abc1234${TAB}KPR-901${TAB}KPR-903" "the closed cancellation pair is not in the gap" epic-tree.sh revalidation-gap KPR-900
# Close the open pair: the gap empties.
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == "KPR-903":
        i["comments"].append({"id": "y3", "createdAt": "2026-10-05T00:00:00.000Z",
                              "body": "# Revalidation\n\nDependent: `KPR-903` · Upstream: `KPR-901`\n\n## Pair\n\n- Event: `landed:abc1234`\n- Verdict: `STALE`\n"})
json.dump(st, open(sys.argv[1], "w"))
PY
tree_expect 0 "" "every pair closed: an empty gap" epic-tree.sh revalidation-gap KPR-900
# An unreadable event record fails closed (exit 2), never an empty gap.
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st["issues"][0]["comments"].append({"id": "v9", "createdAt": "2026-10-06T00:00:00.000Z",
                                    "body": "# Sub-Epic Landed\n\nSub-epic: `KPR-902`\n\n- Dependents: `KPR-903`\n"})
json.dump(st, open(sys.argv[1], "w"))
PY
tree_run epic-tree.sh revalidation-gap KPR-900
[[ "$TREE_RC" == 2 ]] || th_fail "unreadable landed record: exit $TREE_RC, want 2: $TREE_OUT"
grep -q 'unreadable # Sub-Epic Landed v9' <<<"$TREE_OUT" || th_fail "unreadable landed record not named: $TREE_OUT"
tree_teardown

# --- tree holds: keys, scopes, resolution, header-line discrimination ---------
tree_setup holds
tree_expect 0 "sync:2222222${TAB}tree
reval:abc1234:KPR-952${TAB}dependent:KPR-952" "unresolved holds: header-line only, ruling resolves, first scope wins" epic-tree.sh holds KPR-950
tree_expect 1 "epic-tree: KPR-961 is a ticket, not an epic" "holds needs an epic" epic-tree.sh holds KPR-961
# KPR-785: --all lists every hold RECORD (resolved, re-posted keys included)
# with its createdAt, resolution by key as above.
# KPR-786: and the resolving ruling's outcome (- when unresolved).
tree_expect 0 "sync:2222222${TAB}tree${TAB}2026-10-03T00:00:00.000Z${TAB}unresolved${TAB}-
reval:abc1234:KPR-952${TAB}dependent:KPR-952${TAB}2026-10-04T00:00:00.000Z${TAB}unresolved${TAB}-
landing:KPR-951:3333333${TAB}tree${TAB}2026-10-05T00:00:00.000Z${TAB}resolved${TAB}approve
sync:2222222${TAB}dependent:KPR-952${TAB}2026-10-09T00:00:00.000Z${TAB}unresolved${TAB}-" "holds --all: every record" epic-tree.sh holds KPR-950 --all
add_entry() {  # $1 header line
  python3 - "$TH_STATE" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st["issues"][0]["comments"].append({"id": "hx%d" % len(st["issues"][0]["comments"]), "createdAt": "2026-10-10T00:00:00.000Z",
                                    "body": "# Decision Register Entry\n\n%s\n" % sys.argv[2]})
json.dump(st, open(sys.argv[1], "w"))
PY
}
add_entry 'Kind: TREE_HOLD_RULING · Resolves: `sync:2222222` · Outcome: `reject`'
tree_expect 0 "reval:abc1234:KPR-952${TAB}dependent:KPR-952" "a ruling resolves its key" epic-tree.sh holds KPR-950
tree_run epic-tree.sh holds KPR-950 --all
[[ "$TREE_RC" == 0 && "$(grep -c "^sync:2222222${TAB}.*${TAB}resolved${TAB}reject\$" <<<"$TREE_OUT")" == 2 ]] \
  || th_fail "holds --all: a ruling's outcome names every record of its key: $TREE_OUT"
# Unreadable holds and rulings fail closed (exit 2, naming the entry).
for bad in 'Kind: TREE_HOLD · Key: `sync:zz` · Scope: `tree`' 'Kind: TREE_HOLD · Key: `sync:4444444` · Scope: `everything`' \
           'Kind: TREE_HOLD (pending) · Key: `sync:4444444`' 'Kind: TREE_HOLD_RULING · Resolves: `abc1234`'; do
  tree_setup holds
  add_entry "$bad"
  tree_run epic-tree.sh holds KPR-950
  [[ "$TREE_RC" == 2 ]] || th_fail "unreadable entry '$bad': exit $TREE_RC, want 2: $TREE_OUT"
  grep -q 'unreadable TREE_HOLD' <<<"$TREE_OUT" || th_fail "unreadable entry '$bad' not named: $TREE_OUT"
  tree_teardown
done
# --- KPR-796 § 9: the one outcome grammar (pure table; no Linear read) --------
# landing:, reval:, sync: accept approve, reject, redirect:<scope>; rootpr:
# accepts approve and redirect:<scope> (D142). Exact, case-sensitive, blanks
# around ignored, a redirect names a non-blank scope. `outcome` prints the
# class; `route <key> <outcome>` refuses outside the set for every key type.
# Revert check: `route` reverted to rootpr:-only fails the reject/blank rows
# for reval:, sync: and landing:.
tree_setup holds
for k in landing:KPR-951:3333333 reval:abc1234:KPR-952 reval:KPR-904:KPR-903 sync:2222222 rootpr:abcdef0; do
  t="${k%%:*}"
  if [[ "$t" == rootpr ]]; then set_="approve or redirect:<scope>"; else set_="approve, reject or redirect:<scope>"; fi
  # <outcome>|<class, or - for refused>
  for row in "approve|approve" " approve |approve" "reject|reject" "redirect:x|redirect" "redirect: fix it|redirect" \
             "redirect:|-" "redirect:  |-" "Approve|-" "approved|-" "REJECT|-" "redirect|-" "|-" "free text|-" "approve|reject|-"; do
    o="${row%|*}"; want="${row##*|}"
    [[ "$t" == rootpr && "$want" == reject ]] && want=-
    [[ "$row" == "approve|reject|-" ]] && o="approve|reject"
    if [[ "$want" == - ]]; then
      tree_expect 1 "epic-tree: a $t: hold resolves only on $set_ (got '$o'); refusing to resolve $k: it stays pending until a ruling in that set" \
        "grammar: $k [$o] refused" epic-tree.sh outcome "$k" "$o"
      tree_run epic-tree.sh route "$k" "$o"
      [[ "$TREE_RC" == 1 && "$TREE_OUT" == *"refusing to resolve $k"* ]] || th_fail "grammar: route $k [$o]: exit $TREE_RC, want 1: $TREE_OUT"
    else
      tree_expect 0 "$want" "grammar: $k [$o] is $want" epic-tree.sh outcome "$k" "$o"
      tree_expect 0 "$t" "grammar: route $k [$o]" epic-tree.sh route "$k" "$o"
    fi
  done
  tree_expect 0 "$t" "grammar: route $k without an outcome checks only the landed route" epic-tree.sh route "$k"
done
tree_run epic-tree.sh outcome abc1234 approve
[[ "$TREE_RC" == 2 ]] || th_fail "grammar: outcome on a merge SHA: exit $TREE_RC, want 2"
tree_run epic-tree.sh outcome sync:2222222
[[ "$TREE_RC" == 2 ]] || th_fail "grammar: outcome needs an outcome: exit $TREE_RC, want 2"
tree_teardown
# holds: a RULING outside its key type's set resolves nothing; a later
# well-formed one resolves the hold; the first well-formed one wins (D131); a
# rootpr: reject never resolves.
for k in landing:KPR-951:4444444 reval:abc1234:KPR-953 sync:5555555 rootpr:abcdef0; do
  tree_setup holds
  add_entry "Kind: TREE_HOLD · Key: \`$k\` · Scope: \`tree\`"
  for bad in '`Approve`' '`redirect:`' '`redirect:  `' '`free text`' ''; do
    if [[ -n "$bad" ]]; then add_entry "Kind: TREE_HOLD_RULING · Resolves: \`$k\` · Outcome: $bad"
    else add_entry "Kind: TREE_HOLD_RULING · Resolves: \`$k\`"; fi
  done
  [[ "$k" == rootpr:* ]] && add_entry "Kind: TREE_HOLD_RULING · Resolves: \`$k\` · Outcome: \`reject\`"
  tree_run epic-tree.sh holds KPR-950 --all
  [[ "$TREE_RC" == 0 && "$(grep "^$k$TAB" <<<"$TREE_OUT")" == "$k${TAB}tree${TAB}"*"${TAB}unresolved${TAB}-" ]] \
    || th_fail "holds: malformed rulings leave $k unresolved: $TREE_OUT"
  add_entry "Kind: TREE_HOLD_RULING · Resolves: \`$k\` · Outcome: \` redirect:narrow \`"
  add_entry "Kind: TREE_HOLD_RULING · Resolves: \`$k\` · Outcome: \`approve\`"
  tree_run epic-tree.sh holds KPR-950 --all
  [[ "$TREE_RC" == 0 && "$(grep "^$k$TAB" <<<"$TREE_OUT")" == "$k${TAB}tree${TAB}"*"${TAB}resolved${TAB}redirect:narrow" ]] \
    || th_fail "holds: the first well-formed ruling resolves $k and wins: $TREE_OUT"
  tree_teardown
done
# One grammar: the outcome pattern lives in epic-tree.sh alone (§ 9).
# One named exception -- KPR-797 spec § 3: a merge SHA's outcome list is
# origin's; D151's grammar covers tree-hold keys only. Exactly that line of
# successor.sh origin is exempt; any other occurrence, there or anywhere, fails.
merge_sha_line='if outcome in ("approve", "reject", "redirect") or re.fullmatch(r"redirect:\S+", outcome):'
grammar_copies() { # <file|dir>...: occurrences of the outcome pattern, minus the named exception
  grep -rnE 'redirect:\.\*|redirect:\\S' "$@" --include='*.sh' --include='*.py' --include='*.js' \
    | grep -v '/tests/' | grep -v "^$TH_SRC/epic-tree.sh:" \
    | GC_F="$TH_SRC/successor.sh:" GC_L="$merge_sha_line" awk \
        'BEGIN { f = ENVIRON["GC_F"]; l = ENVIRON["GC_L"] }
         index($0, f) == 1 { r = substr($0, length(f) + 1); sub(/^[0-9]+:[ \t]*/, "", r); if (r == l) next } { print }' || true
}
copies="$(grammar_copies "$TH_SRC" "$TH_SRC/../hooks")"
[[ -z "$copies" ]] || th_fail "the outcome grammar is re-parsed outside epic-tree.sh: $copies"
[[ "$(grep -cF "$merge_sha_line" "$TH_SRC/successor.sh")" == 1 ]] \
  || th_fail "the named merge-SHA exception no longer matches exactly one successor.sh line"
# Planted copies: the exempt line outside successor.sh, and any other grammar
# copy, still fail (a second copy inside successor.sh fails the count above).
plant_dir="$(mktemp -d)"
printf '%s\n' "$merge_sha_line" > "$plant_dir/other.py"
[[ -n "$(grammar_copies "$plant_dir")" ]] || th_fail "the merge-SHA exception leaks outside successor.sh"
printf 'x = re.fullmatch(r"redirect:\\S+", y)\n' > "$plant_dir/successor.sh"
[[ -n "$(grammar_copies "$plant_dir")" ]] || th_fail "a planted grammar copy is not caught"
rm -rf "$plant_dir"
grep -qE 'redirect:\.\*' "$TH_SRC/epic-tree.sh" || th_fail "the conformance pattern no longer finds epic-tree.sh's own grammar"

# The key grammar (no Linear read).
tree_setup holds
tree_expect 0 "landing${TAB}KPR-951${TAB}3333333" "key: landing" epic-tree.sh key landing:KPR-951:3333333
tree_expect 0 "reval${TAB}abc1234${TAB}KPR-952" "key: reval on a landing" epic-tree.sh key reval:abc1234:KPR-952
tree_expect 0 "reval${TAB}KPR-904${TAB}KPR-903" "key: reval on a cancellation" epic-tree.sh key reval:KPR-904:KPR-903
tree_expect 0 "sync${TAB}2222222" "key: sync" epic-tree.sh key sync:2222222
tree_expect 0 "rootpr${TAB}abcdef0123456789" "key: rootpr" epic-tree.sh key rootpr:abcdef0123456789
tree_expect 1 "epic-tree: 'abc1234' is not a tree-hold key" "key: a bare merge SHA is not a key" epic-tree.sh key abc1234
tree_expect 1 "epic-tree: 'landing:KPR-951' is not a tree-hold key" "key: a truncated key" epic-tree.sh key landing:KPR-951
tree_teardown

# --- ready-records: the current landing cycle (KPR-785 review r6) -------------
# A `# Landing Hand-back` on the root naming the sub-epic closes the cycle: a
# `# Ready To Land` posted at or before it is never current (same head or not);
# a hand-back naming another sub-epic closes nothing.
tree_setup tree
tree_expect 1 "epic-tree: KPR-100 is a root, not a sub-epic" "ready-records: a root" epic-tree.sh ready-records KPR-100
tree_expect 0 "" "ready-records: none" epic-tree.sh ready-records KPR-101
tcomment KPR-101 2026-10-11T01:00:00.000Z "$(trec rtl sub=KPR-101 root=KPR-100 head=aaaa111)"
tree_expect 0 "2026-10-11T01:00:00.000Z${TAB}aaaa111" "ready-records: no hand-back" epic-tree.sh ready-records KPR-101
tcomment KPR-100 2026-10-11T02:00:00.000Z "$(trec handback sub=KPR-102 attempt=a1 cand=bbbb222)"
tree_expect 0 "2026-10-11T01:00:00.000Z${TAB}aaaa111" "ready-records: another sub-epic's hand-back" epic-tree.sh ready-records KPR-101
tcomment KPR-100 2026-10-11T03:00:00.000Z "$(trec handback sub=KPR-101 attempt=a1 cand=aaaa111)"
tree_expect 0 "" "ready-records: the hand-back closes the cycle" epic-tree.sh ready-records KPR-101
tcomment KPR-101 2026-10-11T03:00:00.000Z "$(trec rtl sub=KPR-101 root=KPR-100 head=aaaa111)"
tree_expect 0 "" "ready-records: a record at the hand-back's stamp is not after it" epic-tree.sh ready-records KPR-101
tcomment KPR-101 2026-10-11T04:00:00.000Z "$(trec rtl sub=KPR-101 root=KPR-100 head=aaaa111)"
tree_expect 0 "2026-10-11T04:00:00.000Z${TAB}aaaa111" "ready-records: the new cycle's record, same head" epic-tree.sh ready-records KPR-101
tcomment KPR-100 2026-10-11T05:00:00.000Z $'# Landing Hand-back\n\nAttempt: `a2`\n'
tree_run epic-tree.sh ready-records KPR-101
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"unreadable # Landing Hand-back"* ]] || th_fail "ready-records: an unreadable hand-back: exit $TREE_RC: $TREE_OUT"
tree_teardown

# --- read errors are exit 2, never an answer ----------------------------------
tree_setup tree
python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st["fail"] = ["children"]; json.dump(st, open(sys.argv[1], "w"))
PY
tree_run epic-tree.sh kind KPR-100
[[ "$TREE_RC" == 2 ]] || th_fail "read error: exit $TREE_RC, want 2: $TREE_OUT"
tree_teardown
tree_expect_usage() { set +e; /bin/bash "$TH_SRC/epic-tree.sh" "$@" >/dev/null 2>&1; local rc=$?; set -e; [[ $rc == 2 ]] || th_fail "usage $*: exit $rc"; }
tree_expect_usage
tree_expect_usage bogus KPR-1
tree_expect_usage kind

echo "epic-tree tests ok"
