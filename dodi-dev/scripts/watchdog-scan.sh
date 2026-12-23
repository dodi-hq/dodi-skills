#!/usr/bin/env bash
# Stalled-epic watchdog data gatherer, SPECIES-AWARE. Activity = progress-species
# writes only (lane checkpoints, register entries, progress artifacts) — NOT bare
# updatedAt, which the design's own timer writes (driver-claim refresh, heartbeat
# mirror) keep permanently fresh, masking the 3-day watchdog forever.
#
# Usage: watchdog-scan.sh <epic-id> [--epic-only [--since <ISO time> --exclude-run <session-run-id>]]
#   --epic-only: report epic-level activity only (the drive-loop per-iteration
#                probe scope), skipping the children read. Unchanged by KPR-784.
#   --since, --exclude-run (KPR-796 § 12, with --epic-only only, both given):
#                the drive loop's re-scan probe adds, after the EPIC line,
#                `external=yes|no` and `reason=` (the first event that counts,
#                `<kind>@<createdAt>`, or none). After <since>, a comment by
#                the automation key counts unless it is bookkeeping species or
#                its body carries <session-run-id> (every plugin session writes
#                as the same key, so the run id in the body is "self"); a
#                comment by any other user always counts (human-comment); any
#                issue-history event counts (history: labels and state changes
#                carry no body to attribute). Every list is paged; a read
#                failure exits 2, which the loop reads as external=yes.
# The full scan reads the tree (KPR-774 § 1, § 10), paged past any one window:
# for a flat epic (or a sub-epic) its children as CHILD lines; for a root
# (epic-tree.sh kind) its sub-epics as CHILD lines, each followed by its own
# children as GRANDCHILD lines (`GRANDCHILD <sub-epic> <the CHILD columns>`).
# An issue carrying `landed-in-parent` is not open work: its progress column
# reads `last_progress=landed-in-parent`, never a missing-progress `-`.
# A tree shape error stops the scan (exit 2, the named error on stdout).
# Comment reads: the connection is newest-first, so comments(first: 100) is the
# newest 100 (last: 100 would be the OLDEST 100); a full-scan issue with more
# than 100 comments is re-read in full through linear-comments.sh.
# last_progress takes the max createdAt, so read order does not matter.
# Labels (which carry landed-in-parent) and blocking relations are paged the
# same way, past their first window. A full-scan comments, children, labels
# or inverseRelations page without an explicit boolean pageInfo.hasNextPage is
# a read error (exit 2, named), never a last page.
# Exit: 0 digest printed; 2 error.
set -euo pipefail
source "$(dirname "$0")/linear-api.sh"
source "$(dirname "$0")/comment-species.sh"

USAGE="usage: watchdog-scan.sh <epic-id> [--epic-only [--since <ISO time> --exclude-run <session-run-id>]]"
epic="${1:?$USAGE}"; shift
# The epic names the workspace when the key comes from the keys file
# (linear-api.sh, KPR-842): the probe's identity read carries no identifier.
[[ -n "${LINEAR_KEY_FOR:-}" || ! "$epic" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || export LINEAR_KEY_FOR="$epic"
epic_only=""; since=""; exclude_run=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --epic-only) epic_only=1; shift ;;
    --since) [[ $# -ge 2 ]] || { echo "$USAGE" >&2; exit 2; }; since="$2"; shift 2 ;;
    --exclude-run) [[ $# -ge 2 ]] || { echo "$USAGE" >&2; exit 2; }; exclude_run="$2"; shift 2 ;;
    *) echo "$USAGE" >&2; exit 2 ;;
  esac
done
if [[ -n "$since$exclude_run" ]] && [[ -z "$epic_only" || -z "$since" || -z "$exclude_run" ]]; then
  echo "$USAGE" >&2; exit 2
fi

# The re-scan probe (KPR-796 § 12): own and bookkeeping writes do not count;
# foreign, human and history events do. Heredoc in a function (bash 3.2).
_probe() {
  SCAN_DIR="$(dirname "$0")" EPIC="$epic" SINCE="$since" RUN_ID="$exclude_run" python3 <<'PY'
import json, os, subprocess, sys
from datetime import datetime
d = os.environ["SCAN_DIR"]
API, COMMENTS, SPECIES = (os.path.join(d, f) for f in ("linear-api.sh", "linear-comments.sh", "comment-species.sh"))
def fail(msg):
    print("watchdog-scan: " + msg, file=sys.stderr)
    sys.exit(2)
# An answer of an unexpected shape is a read error (exit 2: external=yes), never a traceback's exit 1.
sys.excepthook = lambda t, e, tb: fail("unreadable answer (%s: %s)" % (t.__name__, e))
def fits(v, spec):
    """The expected JSON shape: a type, (spec, None) nullable, {field: spec}, or [spec]."""
    if isinstance(spec, tuple):
        return v is None or fits(v, spec[0])
    if isinstance(spec, dict):
        return isinstance(v, dict) and all(k in v and fits(v[k], s) for k, s in spec.items())
    if isinstance(spec, list):
        return isinstance(v, list) and all(fits(x, spec[0]) for x in v)
    return isinstance(v, spec)
def shaped(v, spec, what):
    if not fits(v, spec):
        fail("%s answered an unexpected shape; refusing to read it as no external change" % what)
    return v
def when(s):
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        fail("unreadable time %r" % s)
def sh(script, *args):
    r = subprocess.run(["bash", "-c", script, "watchdog-scan"] + list(args), capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        fail("Linear read failed")
    try:
        data = json.loads(r.stdout)["data"]
    except (ValueError, KeyError, TypeError):
        fail("malformed Linear response")
    return shaped(data, dict, "Linear")
def gql(q, v):
    return sh('source "$1"; linear_gql "$2" "$3"', API, q, json.dumps(v))
since, run_id, epic = when(os.environ["SINCE"]), os.environ["RUN_ID"], os.environ["EPIC"]
me = shaped(gql("query { viewer { id } }", {}).get("viewer"), {"id": str}, "the automation identity")["id"]
if not me:
    fail("cannot read the automation identity")
events = []
nodes = shaped(sh('source "$1"; source "$2"; shift 2; linear_issue_comments "$@"', API, COMMENTS, epic, "body user { id }")
               .get("issue"), {"comments": {"nodes": [{"id": str, "createdAt": str, "body": str,
                                                       "user": ({"id": str}, None)}]}},
               "the comments of %s" % epic)["comments"]["nodes"]
for c in nodes:
    at = when(c.get("createdAt"))
    if at <= since:
        continue
    body = c.get("body") or ""
    if (c.get("user") or {}).get("id") != me:
        events.append((at, "human-comment", c["createdAt"]))
    elif run_id not in body and subprocess.run(["bash", SPECIES], input=body, capture_output=True,
                                               text=True).stdout.strip() != "bookkeeping":
        events.append((at, "automation-comment", c["createdAt"]))
q = ("query($id: String!, $after: String) { issue(id: $id) { history(first: 50, after: $after) "
     "{ pageInfo { hasNextPage endCursor } nodes { createdAt } } } }")
after, seen = None, set()
for _ in range(500):
    conn = shaped(gql(q, {"id": epic, "after": after}).get("issue"),
                  {"history": {"nodes": [{"createdAt": str}], "pageInfo": {"hasNextPage": bool}}},
                  "the history page on %s" % epic)["history"]
    for h in conn["nodes"]:
        at = when(h.get("createdAt"))
        if at > since:
            events.append((at, "history", h["createdAt"]))
    if not conn["pageInfo"]["hasNextPage"]:
        break
    after = conn["pageInfo"].get("endCursor")
    if not isinstance(after, str) or not after or after in seen:
        fail("invalid or repeated history cursor on %s" % epic)
    seen.add(after)
else:
    fail("more than 500 history pages on %s; refusing a partial read" % epic)
events.sort()
print("external=%s" % ("yes" if events else "no"))
print("reason=%s" % ("%s@%s" % events[0][1:] if events else "none"))
PY
}

# The full scan: paged reads of the epic and its children (and, for a root,
# its sub-epics' children), then one digest. Heredoc in a function, never in
# $(...) (bash 3.2).
_full_scan() {  # $1 the epic's kind
  SCAN_DIR="$(dirname "$0")" EPIC="$epic" KIND="$1" python3 <<'PY'
import json, os, subprocess, sys
d = os.environ["SCAN_DIR"]
API, COMMENTS, SPECIES = (os.path.join(d, f) for f in ("linear-api.sh", "linear-comments.sh", "comment-species.sh"))

def fail(msg):
    print("watchdog-scan: " + msg, file=sys.stderr)
    sys.exit(2)

# An answer of an unexpected shape is a read error (exit 2), never a traceback's exit 1.
sys.excepthook = lambda t, e, tb: fail("unreadable answer (%s: %s)" % (t.__name__, e))

def gql(query, variables):
    # A neutral $0, never the helper's path: linear-api.sh's run-directly
    # guard (BASH_SOURCE[0] == $0) would otherwise answer every query twice.
    r = subprocess.run(["bash", "-c", 'source "$1"; linear_gql "$2" "$3"', "watchdog-scan", API, query, json.dumps(variables)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        fail("Linear read failed")
    try:
        return json.loads(r.stdout)["data"]
    except (ValueError, KeyError, TypeError):
        fail("malformed Linear response")

LABELS = "labels(first: 250) { pageInfo { hasNextPage endCursor } nodes { name } }"
BLOCKERS = "type issue { identifier state { type } }"
# KPR-1079: archived issues too (children and blocking relations) only under
# the janitor's RECONCILE_INCLUDE_ARCHIVED=1; every other caller sends the
# query it always sent (epic-tree.sh's ARCHIVED).
ARCHIVED = os.environ.get("RECONCILE_INCLUDE_ARCHIVED") == "1"
ISSUE_CONNECTIONS = ("children", "inverseRelations")
def archived_arg(field):
    return ", includeArchived: true" if ARCHIVED and field in ISSUE_CONNECTIONS else ""
FIELDS = ("identifier updatedAt state { name type } %s "
          "comments(first: 100) { pageInfo { hasNextPage } nodes { createdAt body } } "
          "inverseRelations(first: 100%s) { pageInfo { hasNextPage endCursor } nodes { %s } }"
          % (LABELS, archived_arg("inverseRelations"), BLOCKERS))

def has_next(conn, what, ref):
    """A connection's explicit hasNextPage. No pagination metadata is an
    incomplete answer, never a last page (epic-tree.sh's paging convention)."""
    if not isinstance(conn, dict) or not isinstance(conn.get("nodes"), list):
        fail("malformed %s page on %s" % (what, ref))
    info = conn.get("pageInfo")
    if not isinstance(info, dict) or not isinstance(info.get("hasNextPage"), bool):
        fail("incomplete %s page on %s: no pageInfo.hasNextPage; refusing a partial read" % (what, ref))
    return info["hasNextPage"]

def all_comments(issue):
    """The newest-100 window, or every comment when the window is not all of them."""
    conn = issue.get("comments")
    if not has_next(conn, "comments", issue["identifier"]):
        return conn["nodes"]
    r = subprocess.run(["bash", "-c", 'source "$1"; source "$2"; shift 2; linear_issue_comments "$@"', "watchdog-scan",
                        API, COMMENTS, issue["identifier"], "body"], capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        fail("cannot read the comments of %s" % issue["identifier"])
    try:
        return json.loads(r.stdout)["data"]["issue"]["comments"]["nodes"]
    except (ValueError, KeyError, TypeError):
        fail("malformed comments response for %s" % issue["identifier"])

def paged(ref, field, selection, conn=None, first=50):
    """Every node of an issue's connection. `conn` is a first window already
    read inside another query (a row's labels or blocking relations): it is
    held to the same has_next test and continued from its endCursor."""
    q = ("query($id: String!, $after: String) { issue(id: $id) { %s(first: %d, after: $after%s) "
         "{ pageInfo { hasNextPage endCursor } nodes { %s } } } }" % (field, first, archived_arg(field), selection))
    out, after, seen = [], None, set()
    for _ in range(500):
        if conn is None:
            conn = (gql(q, {"id": ref, "after": after}).get("issue") or {}).get(field)
        more = has_next(conn, field, ref)
        out.extend(conn["nodes"])
        if not more:
            return out
        after = conn["pageInfo"].get("endCursor")
        if not isinstance(after, str) or not after or after in seen:
            fail("invalid or repeated %s cursor on %s" % (field, ref))
        seen.add(after)
        conn = None
    fail("more than 500 %s pages on %s; refusing a partial read" % (field, ref))

def children(ref):
    return paged(ref, "children", FIELDS)

def label_names(issue):
    return {l["name"] for l in paged(issue["identifier"], "labels", "name", issue.get("labels"), 100)}

def species(body):
    return subprocess.run(["bash", SPECIES], input=body, capture_output=True, text=True).stdout.strip()

def last_progress(issue, names):
    if "landed-in-parent" in names:
        return "landed-in-parent"
    ts = None
    for c in all_comments(issue):
        if species(c["body"]) == "progress":
            if ts is None or c["createdAt"] > ts:
                ts = c["createdAt"]
    return ts or "-"

def row(c):
    names = label_names(c)
    labels = ",".join(sorted(names)) or "-"
    rel = paged(c["identifier"], "inverseRelations", BLOCKERS, c.get("inverseRelations"), 100)
    blockers = ",".join(r["issue"]["identifier"] for r in rel
                        if r["type"] == "blocks" and r["issue"]["state"]["type"] not in ("completed","canceled")) or "-"
    return f"{c['identifier']}\t{c['updatedAt']}\t{c['state']['type']}:{c['state']['name']}\tlast_progress={last_progress(c, names)}\t{labels}\t{blockers}"

epic = gql("query($id: String!) { issue(id: $id) { identifier updatedAt %s "
           "comments(first: 100) { pageInfo { hasNextPage } nodes { createdAt body } } } }" % LABELS,
           {"id": os.environ["EPIC"]})["issue"]
names = label_names(epic)
print(f"EPIC\t{epic['identifier']}\t{epic['updatedAt']}\tlast_progress={last_progress(epic, names)}\t{','.join(sorted(names)) or '-'}")
for c in children(epic["identifier"]):
    print("CHILD\t" + row(c))
    if os.environ["KIND"] == "root":
        for g in children(c["identifier"]):
            print(f"GRANDCHILD\t{c['identifier']}\t" + row(g))
PY
}

if [[ -z "$epic_only" ]]; then
  rc=0; kind="$(bash "$(dirname "$0")/epic-tree.sh" kind "$epic")" || rc=$?
  if (( rc != 0 )); then
    [[ -n "$kind" ]] && printf '%s\n' "$kind"
    echo "watchdog-scan: epic-tree.sh kind $epic failed (exit $rc)" >&2
    exit 2
  fi
  _full_scan "$kind"
  exit 0
fi

resp="$(linear_gql 'query($id: String!) {
  issue(id: $id) { identifier updatedAt labels { nodes { name } }
    comments(first: 100) { nodes { createdAt body } } }
}' "{\"id\": \"$epic\"}")"

SPECIES_SH="$(dirname "$0")/comment-species.sh" RESP="$resp" EPIC_ONLY="${epic_only:-}" python3 <<'PY'
import json, os, subprocess, sys
def _unreadable(t, e, tb):
    print("watchdog-scan: unreadable answer (%s: %s)" % (t.__name__, e), file=sys.stderr)
    sys.exit(2)
sys.excepthook = _unreadable  # a wrong shape is exit 2, never a traceback's exit 1
species_sh = os.environ["SPECIES_SH"]
def species(body):
    return subprocess.run(["bash", species_sh], input=body, capture_output=True, text=True).stdout.strip()
def last_progress(comments):
    ts = None
    for c in comments:
        if species(c["body"]) == "progress":
            if ts is None or c["createdAt"] > ts:
                ts = c["createdAt"]
    return ts or "-"

epic = json.loads(os.environ["RESP"])["data"]["issue"]
epic_labels = ",".join(sorted(l["name"] for l in epic["labels"]["nodes"])) or "-"
epic_prog = last_progress(epic.get("comments", {}).get("nodes", []))
print(f"EPIC\t{epic['identifier']}\t{epic['updatedAt']}\tlast_progress={epic_prog}\t{epic_labels}")
PY
[[ -z "$since" ]] || _probe
