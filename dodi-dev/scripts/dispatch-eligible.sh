#!/usr/bin/env bash
# The dispatch-eligibility query for a child ticket:
#   readiness labels present ∧ no open blocking issues ∧ epic-of carries
#   epic-signed-off ∧ neither epic-of nor root-of is coherence-pending
#   ∧ no unresolved `tree` hold on root-of.
#
# epic-of and root-of come from epic-tree.sh (KPR-774 § 1, § 4): epic-of is
# the ticket's direct parent; root-of is the tree's root, or the epic itself
# for a flat epic, so a flat epic's ticket is judged exactly as before (its
# epic's labels only; no register read). The root-level checks run only when
# root-of is a root. Under a root, a root-level
# coherence dispute or an unresolved `tree` hold holds every canon consumer in
# the tree. A `dependent:<sub-epic>` hold only blocks that sub-epic's start
# (the root driver's concern), never a ticket. A tree hold is not a coherence
# verdict: it never sets, clears or satisfies `coherence-pending`.
#
# Two confirmation forms (KPR-797 § 5), each opt-in; without either flag the
# predicate and every existing caller are unchanged:
#   --lane mature        the same predicate without the readiness requirement
#                        (no readiness labels, no open-blocker check: a mature
#                        lane runs beside open blockers); epic-signed-off, the
#                        coherence hold and a tree hold are still checked.
#   --scope no-new-canon the canon's deliver exception under the coherence hold
#                        (state-transitions.md's `coherence-pending` row): it
#                        waives exactly the coherence-pending checks on epic-of
#                        and root-of. Readiness, open blockers, signoff and a
#                        tree hold are still checked; when it waived a reason,
#                        the answer is `eligible: <ticket> scope=no-new-canon`.
#                        Refused with --lane mature (exit 2): a mature lane is
#                        not exempt.
#
# Usage: dispatch-eligible.sh <ticket-id> [--lane mature] [--scope no-new-canon]
# Exit: 0 eligible; 1 not eligible (reasons on stdout, one per line); 2 error
#       (including a tree shape error, printed on stdout: escalate, never guess).
set -euo pipefail
source "$(dirname "$0")/linear-api.sh"
TREE="$(dirname "$0")/epic-tree.sh"

usage="usage: dispatch-eligible.sh <ticket-id> [--lane mature] [--scope no-new-canon]"
# A missing or empty ticket is a usage error, exit 2 (KPR-797 pre-PR r27, the
# identity sweep): `${1:?}` exited 1, the documented "not eligible".
[[ -n "${1:-}" ]] || { echo "dispatch-eligible: $usage" >&2; exit 2; }
ticket="$1"
shift
lane=""; scope=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --lane) [[ "${2:-}" == mature ]] || { echo "dispatch-eligible: --lane takes mature; $usage" >&2; exit 2; }
            lane=mature; shift 2 ;;
    --scope) [[ "${2:-}" == no-new-canon ]] || { echo "dispatch-eligible: --scope takes no-new-canon; $usage" >&2; exit 2; }
             scope=no-new-canon; shift 2 ;;
    *) echo "dispatch-eligible: unknown argument $1; $usage" >&2; exit 2 ;;
  esac
done
if [[ -n "$lane" && -n "$scope" ]]; then
  echo "dispatch-eligible: refused: --scope no-new-canon is the deliver exception; a mature lane is not exempt (--lane mature)" >&2
  exit 2
fi

# KPR-1079: an archived blocker too only under the janitor's
# RECONCILE_INCLUDE_ARCHIVED=1 (its select reaches here); every other caller
# sends the query it always sent (epic-tree.sh's ARCHIVED).
inv_args="first: 250"
[[ "${RECONCILE_INCLUDE_ARCHIVED:-}" != 1 ]] || inv_args="first: 250, includeArchived: true"
# The answer's bytes as sent (pre-PR r25, finding 1's class): a NUL is refused
# in the capture's pipe (lane_records.py relay), before $(...) could drop it.
resp="$(LINEAR_API_VERBATIM=1 linear_gql 'query($id: String!) {
  issue(id: $id) {
    identifier
    labels(first: 250) { pageInfo { hasNextPage } nodes { name } }
    inverseRelations('"$inv_args"') { pageInfo { hasNextPage } nodes { type issue { identifier state { type } } } }
  }
}' "{\"id\": \"$ticket\"}" | python3 "$(dirname "$0")/lane_records.py" relay "the issue read")" \
  || { echo "dispatch-eligible: cannot read $ticket" >&2; exit 2; }
# The ticket's facts by their shape (KPR-797 pre-PR r4): a page that is not
# the whole set (a blocker past the first page would read as none), or an
# answer of another shape, is a failed read (exit 2), never a refusal or an
# eligible answer. Pre-PR r16 (class H): the answer is read strictly
# (lane_records.loads and sound): the environment hands python an invalid
# UTF-8 byte as a lone surrogate, which json.loads accepts, so `blocks` with an
# FF byte was no `blocks` and an open blocker read as none (eligible). A byte
# that is no UTF-8, a lone surrogate or U+FFFD in any string is a failed read.
DE_DIR="$(cd "$(dirname "$0")" && pwd)"
ticket_id="$(RESP="$resp" DE_DIR="$DE_DIR" python3 -c '
import json, os, sys
sys.path.insert(0, os.environ["DE_DIR"])
import lane_records as lr
try:
    i = lr.gate(os.environ["RESP"], "the issue read")["data"]["issue"]  # the one read gate (pre-PR r17)
    lr.tracker_id(i["identifier"], "the issue identifier")  # pre-PR r20: by its shape (the gate holds it too)
    for conn in (i["labels"], i["inverseRelations"]):
        assert conn["pageInfo"]["hasNextPage"] is False and isinstance(conn["nodes"], list)
    assert all(isinstance(l["name"], str) for l in i["labels"]["nodes"])
    assert all(isinstance(r["type"], str) and lr.tracker_id(r["issue"]["identifier"], "a relation identifier")
               and isinstance(r["issue"]["state"]["type"], str) for r in i["inverseRelations"]["nodes"])
except (ValueError, KeyError, TypeError, AssertionError):
    sys.exit(2)
print(i["identifier"])')" || { echo "dispatch-eligible: an unreadable or partial read of $ticket" >&2; exit 2; }

# The resolver: a shape error (exit 3) or a read error is a hard stop, never
# a guess — the resolver's own line (the named shape error) is passed through.
# An exit-0 answer is read by its grammar (KPR-797 pre-PR r5): epic-of and
# root-of one issue id, kind one of its four words; labels and holds are read
# by their line grammar below. Anything else is a failed read (exit 2), never
# a flat epic or an absent hold. Pre-PR r20 (finding 1): the parent relation's
# identifier by lane_records.TRACKER_ID, exactly in ASCII (in python: a bash
# bracket range may follow the locale's collation), so ` KPR-1`, `kpr-1` and
# `KPR-1?` are no epic.
tree_read() {  # $1 epic-of|root-of|kind|labels|holds  $2 issue; sets TREE_ANSWER
  local rc=0
  # Its bytes as sent (pre-PR r25): a NUL is refused in the capture's pipe
  # (lane_records.py relay), never dropped (`KPR-1` NUL `2` read as `KPR-12`).
  TREE_ANSWER="$(bash "$TREE" "$1" "$2" | python3 "$DE_DIR/lane_records.py" relay "the epic-tree.sh $1 answer")" || rc=$?
  if (( rc != 0 )); then
    [[ -n "$TREE_ANSWER" ]] && printf '%s\n' "$TREE_ANSWER"
    echo "dispatch-eligible: epic-tree.sh $1 $2 failed (exit $rc)" >&2
    exit 2
  fi
  local ok=1
  case "$1" in
    epic-of|root-of) DE_DIR="$DE_DIR" python3 -c 'import os, sys
sys.path.insert(0, os.environ["DE_DIR"])
import lane_records as lr
try:
    lr.tracker_id(lr.gate_text(sys.argv[1], "the answer"))
except ValueError:
    sys.exit(1)' "$TREE_ANSWER" 2>/dev/null || ok="" ;;
    kind) [[ "$TREE_ANSWER" =~ ^(flat-epic|root|sub-epic|ticket)$ ]] || ok="" ;;
  esac
  if [[ -z "$ok" ]]; then
    echo "dispatch-eligible: an unreadable epic-tree.sh $1 answer for $2: '$TREE_ANSWER'" >&2
    exit 2
  fi
}
tree_read epic-of "$ticket"; epic="$TREE_ANSWER"
tree_read root-of "$ticket"; root="$TREE_ANSWER"

# epic-of's and root-of's labels come from the resolver's paged label read
# (epic-tree.sh labels), never a fixed window: a coherence-pending or
# epic-signed-off label past one page is still read, and a page without
# pagination metadata is a read error (exit 2), never an absent label.
has_epic=""; epic_labels=""; root_kind=""; root_labels=""; holds=""
if [[ "$epic" != "$ticket_id" ]]; then
  has_epic=1
  tree_read labels "$epic"; epic_labels="$TREE_ANSWER"
  # Root-level checks apply only under a real root (an epic with sub-epics);
  # a sub-issue's top ancestor in a flat epic is not one.
  if [[ "$root" != "$epic" ]]; then
    tree_read kind "$root"
    if [[ "$TREE_ANSWER" == root ]]; then
      root_kind=root
      tree_read labels "$root"; root_labels="$TREE_ANSWER"
      tree_read holds "$root"; holds="$TREE_ANSWER"
    fi
  fi
fi

# The decision. Every fact is read strictly (pre-PR r16, class H: the answer
# above, and each epic-tree.sh answer handed through the environment); an
# unforeseen failure is exit 2, never python's exit 1, which reads as the
# documented "not eligible".
RESP="$resp" LANE="$lane" SCOPE="$scope" HAS_EPIC="$has_epic" EPIC="$epic" EPIC_LABELS="$epic_labels" ROOT_KIND="$root_kind" ROOT="$root" \
  ROOT_LABELS="$root_labels" HOLDS="$holds" DE_DIR="$DE_DIR" python3 <<'PY'
import json, os, re, sys
sys.path.insert(0, os.environ["DE_DIR"])
try:
    import lane_records as lr
    issue = lr.gate(os.environ["RESP"], "the issue read")["data"]["issue"]  # the one read gate (pre-PR r17)
    env = {k: lr.gate_env(k) for k in ("LANE", "SCOPE", "HAS_EPIC", "EPIC", "EPIC_LABELS", "ROOT_KIND",
                                       "ROOT", "ROOT_LABELS", "HOLDS")}
except Exception as e:  # noqa: BLE001
    print("dispatch-eligible: an unreadable fact: %r" % (e,), file=sys.stderr)
    sys.exit(2)
def unreadable(what, text):
    print("dispatch-eligible: an unreadable epic-tree.sh %s answer: %r" % (what, text[:200]), file=sys.stderr)
    sys.exit(2)
def label_lines(what, text):
    # epic-tree.sh labels: one name per line, sorted and unique (empty: none).
    # Pre-PR r23 (finding 2's class): a name is any non-empty text holding no
    # LF, the answer's delimiter; a tab, a CR or surrounding whitespace is the
    # name's own (an unrelated valid label failed the read), matched exactly.
    names = text.split("\n") if text else []
    if not all(names) or names != sorted(set(names)):
        unreadable(what, text)
    return set(names)
reasons = []
waived = []  # --scope no-new-canon: the coherence-pending reasons it waived
mature = env["LANE"] == "mature"
no_new_canon = env["SCOPE"] == "no-new-canon"
labels = {l["name"] for l in issue["labels"]["nodes"]}
if not mature:  # the readiness requirement: labels and open blockers
    for required in ("spec-ready", "ready-to-implement"):
        if required not in labels:
            reasons.append(f"missing label: {required}")
    blockers = [r["issue"]["identifier"] for r in issue["inverseRelations"]["nodes"]
                if r["type"] == "blocks" and r["issue"]["state"]["type"] not in ("completed", "canceled")]
    for b in blockers:
        reasons.append(f"open blocker: {b}")
if not env["HAS_EPIC"]:
    reasons.append("no parent epic")
else:
    epic = env["EPIC"]
    epic_labels = label_lines("labels", env["EPIC_LABELS"])
    if "epic-signed-off" not in epic_labels:
        reasons.append(f"epic {epic} lacks epic-signed-off")
    if "coherence-pending" in epic_labels:
        (waived if no_new_canon else reasons).append(f"epic {epic} is coherence-pending")
    if env["ROOT_KIND"] == "root":
        root = env["ROOT"]
        if "coherence-pending" in label_lines("labels", env["ROOT_LABELS"]):
            (waived if no_new_canon else reasons).append(f"root {root} is coherence-pending")
        # epic-tree.sh holds: `<key>TAB<tree | dependent:<sub-epic>>` lines
        # (pre-PR r20: the sub-epic a tracker identifier, ASCII; `\d` took
        # every script's digits)
        holds = env["HOLDS"]
        for line in (holds.split("\n") if holds else []):
            m = re.fullmatch(r"(\S+)\t(tree|dependent:%s)" % lr.TRACKER_ID.pattern, line)
            if not m:
                unreadable("holds", holds)
            key, scope = m.groups()
            if scope == "tree":
                reasons.append(f"root {root} has an unresolved tree hold: {key}")
if reasons:
    print("\n".join(reasons))
    sys.exit(1)
print(f"eligible: {issue['identifier']}" + (" scope=no-new-canon" if waived else ""))
PY
