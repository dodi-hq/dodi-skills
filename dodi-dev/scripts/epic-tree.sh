#!/usr/bin/env bash
# The issue-tree resolver and the tree's reads (KPR-774 nested sub-epics, § 1).
# Read-only: it never writes to Linear. Every list read is paged (no fixed
# 100-item window), and every answer is shape-checked first.
#
# Usage:
#   epic-tree.sh kind <issue>          flat-epic | root | sub-epic | ticket
#   epic-tree.sh epic-of <issue>       the epic that drives it: itself for an
#                                      epic, the direct parent for a ticket
#   epic-tree.sh root-of <issue>       the top ancestor: the root for a tree,
#                                      the epic itself for a flat epic
#   epic-tree.sh subepics <epic>       a root's sub-epics in dependency order,
#                                      one per line: <id> TAB <state type> TAB
#                                      <labels, comma-separated or -> TAB
#                                      <blocking sibling ids or -> (none for a
#                                      flat epic)
#   epic-tree.sh dependents <sub-epic> its direct dependents: the siblings it
#                                      blocks, one id per line
#   epic-tree.sh descendants <issue> [--labels]
#                                      every descendant, breadth first, one per
#                                      line: <id> TAB <parent id> TAB <state type>
#                                      (with --labels, a fourth column: its
#                                      labels, comma-separated, or -)
#   epic-tree.sh trees <epic>...       groups signed-off epics by root-of, one
#                                      line per tree: <root> TAB <epics, comma-
#                                      separated>; exit 1, naming them, when they
#                                      form more than one active tree or a tree
#                                      holds two active sub-epics (signed off,
#                                      not landed-in-parent). A completed or
#                                      canceled epic is not active: it is read
#                                      (state only, no shape check) and left
#                                      out, so one dead legacy shape never fails
#                                      every guard run (KPR-785)
#   epic-tree.sh holds <epic>         the unresolved tree holds on a root's
#                                      register (§ 4), oldest first, one per
#                                      line: <key> TAB <scope> (tree |
#                                      dependent:<sub-epic>). Empty = none.
#                                      With --all: every hold RECORD, resolved
#                                      or not and a re-posted key included,
#                                      oldest first: <key> TAB <scope> TAB
#                                      <createdAt> TAB resolved|unresolved TAB
#                                      <outcome> (resolution by key, as above;
#                                      the outcome is the first resolving
#                                      ruling's Outcome:, - when unresolved).
#   epic-tree.sh key <text>            validates the tree-hold key grammar:
#                                      prints <type> TAB <fields...> (landing
#                                      <sub-epic> <candidate-sha>; reval
#                                      <landing-merge-sha|cancelled sub-epic>
#                                      <dependent>; sync <main-sha>; rootpr
#                                      <head-sha>); exit 1 when it is not a
#                                      tree-hold key (a bare merge SHA is not).
#   epic-tree.sh route <key> [<outcome>]
#                                      whether a tree-hold key's held route has
#                                      landed (§ 4 Resolution): prints its type,
#                                      exit 0; exit 1, naming the producer, when
#                                      it has not (a ruling must not resolve the
#                                      hold); exit 2 when <key> is not a key.
#                                      With the ruling's <outcome>: exit 1 too,
#                                      naming the key type's set, for any
#                                      outcome outside it (the one outcome
#                                      grammar below; KPR-796 § 9), for every
#                                      key type.
#   epic-tree.sh outcome <key> <outcome>
#                                      the outcome's class in the one grammar:
#                                      approve, reject or redirect; exit 1,
#                                      naming the key type's set, when the
#                                      outcome is outside it; exit 2 when <key>
#                                      is not a key. Callers read the class,
#                                      never the outcome text.
#   epic-tree.sh labels <issue>        every label on the issue, paged, sorted,
#                                      one per line (empty = none); no shape
#                                      check. The call sites' label read
#                                      (dispatch-eligible.sh), so no caller
#                                      reads a fixed label window of its own.
#   epic-tree.sh revalidation-gap <epic>
#                                      the open revalidation pairs (§ 7 Cursor):
#                                      every (event, dependent) pair that a
#                                      `# Sub-Epic Landed` or `# Sub-Epic
#                                      Cancelled` record on the root lists and no
#                                      `# Revalidation` record on that dependent
#                                      closes, oldest event first, one per line:
#                                      <event> TAB <upstream sub-epic> TAB
#                                      <dependent>, where <event> is
#                                      landed:<landing merge sha> or
#                                      cancelled:<sub-epic>. Empty = no gap.
#   epic-tree.sh ready-records <sub-epic>
#                                      the `# Ready To Land` records of the
#                                      sub-epic's CURRENT landing cycle, oldest
#                                      first: <createdAt> TAB <head sha>. A
#                                      cycle closes at a `# Landing Hand-back`
#                                      on its root naming the sub-epic: a record
#                                      posted at or before the newest one is
#                                      never reused (a hand-back whose corrective
#                                      leaves the head unchanged still needs a
#                                      new record). The one definition
#                                      tree-step.sh (row 24) and tree-write.sh
#                                      (ready-to-land, its label) share. Exit 1
#                                      when <sub-epic> is not a sub-epic.
#
# Shape (spec § 1). Tree membership reads the `epic` label only. An issue
# carrying it is an epic; one whose parent is not `epic`-labeled (or that has
# no parent) is top-level: a ROOT when it has an `epic`-labeled child, else a
# FLAT EPIC. An `epic` issue whose parent is a top-level epic is a SUB-EPIC.
# An issue carrying an epic-lifecycle Gate 1 label (`epic-signed-off`,
# `awaiting-epic-signoff`: only an epic carries them) but not `epic` is an
# epic for the flat answers only: outside a tree it is a FLAT EPIC (epic-of =
# root-of = itself, its tickets' epic-of is it), and it never makes a root or
# a sub-epic; inside a tree (its nearest `epic` ancestor is a root or a
# sub-epic) it is read like any unlabeled issue, so as a root's child it is a
# shape error. An unlabeled issue with no parent is read as a flat epic (an
# epic need not carry the label); any other issue with a parent is a TICKET,
# whose epic is its direct parent, as dispatch eligibility has always read it.
# For a flat epic, epic-of = root-of = the epic. A ticket's root-of is the
# root of the tree its epic belongs to; outside a tree it is the nearest
# ancestor carrying `epic` or a Gate 1 label, else the parentless top of its
# chain. An `epic` issue under a non-epic parent is top-level only outside a
# tree; one below a tree's ticket is a node of that tree, held to its depth
# limit.
# Flat compatibility: a flat epic's callers answer as before, except:
#  - an epic under a non-epic parent (spec § 1; plan review advisory 8) drives
#    its own tickets, so claim.sh's tier 1 reads that epic's driver claim, not
#    the parentless top's the old walk-up read. That includes an epic marked
#    only by a Gate 1 label (live: KPR-300, KPR-315 under KPR-342; DOD-843
#    under DOD-766 under DOD-571), and one under an `epic`-labeled flat epic:
#    a flat epic, epic-of = root-of = itself, and `trees` keeps two such
#    epics apart, never one tree;
#  - a ticket under a ticket (live: DOD-1771 <- DOD-1693 <- DOD-1688): epic-of
#    is the direct parent ticket, so claim.sh's tier 1 reads that ticket's
#    driver claim where the old walk-up read the parentless top's. Harmless:
#    dispatch-eligible.sh refuses such a ticket (its "epic" lacks
#    epic-signed-off), unchanged, so no driver claims one.
# Shape errors (exit 3, named on stdout as `shape-error: ...`): a root with a
# non-epic child; an epic under a sub-epic; an issue more than three levels
# below a root (root, sub-epic, ticket); a dependency cycle between sub-epics.
# Every answer about a member of a tree validates that whole tree first, from
# whichever issue is queried (the cycle check is subepics'). Every list read,
# labels included (an `epic` label past one window must not make a root read
# as flat), is paged; a page without pagination metadata is a read error
# (exit 2), never a last page.
# Callers treat a shape error as a hard stop and escalate; they never guess.
# Archived issues (KPR-1079): Linear leaves them out of an issue connection
# unless it asks includeArchived; with RECONCILE_INCLUDE_ARCHIVED set to 1 (the
# janitor's process alone) children and both relation sides ask it, so an
# archived tree resolves as it did live. Unset, every query is unchanged.
#
# Records (templates/ticket-comments): a record is identified by its first
# non-empty line; its fields are read, backticks stripped, from any line or
# ` · ` segment of one that starts with `<Field>:`, first occurrence. A landed
# or cancelled record missing its sub-epic, SHA or dependents is unreadable:
# exit 2 naming it, never a silently empty gap. A `# Revalidation` closes a
# pair only when its Event and Upstream both match.
#
# Tree holds (spec § 4). A hold is a `# Decision Register Entry` whose header
# line (the first non-empty line after the title) is
#   Kind: TREE_HOLD · Key: <key> · Scope: <tree | dependent:<sub-epic>>
# and its resolution is an entry whose header line is
#   Kind: TREE_HOLD_RULING · Resolves: <key> [· Outcome: ...]
# (backticks and a leading bullet tolerated; Key, Scope and Resolves are read
# from that header line only). A hold is unresolved until a ruling resolving
# its key exists; holds are de-duplicated by key, first scope wins. A ruling
# resolves its key only when its Outcome: is in that key type's set (the one
# outcome grammar, KPR-796 § 9): landing:, reval: and sync: accept approve,
# reject and redirect:<scope>; rootpr: accepts approve and redirect:<scope>
# (D142: no reject route). A match is exact and case-sensitive, surrounding
# blanks ignored, and a redirect names a non-blank scope. A RULING with no
# outcome, or any other, stays on the register (append-only) and resolves
# nothing; the first resolving RULING wins (D131). The grammar lives here
# alone: tree-step.sh and tree-write.sh read a resolved hold's class from
# `outcome`, never matching the outcome text themselves. Both are
# recognised by the header line alone, never by an anywhere-match: an entry
# that only quotes either below its header is neither, and a coherence verdict
# (no `Kind:`) or a MODE / CAPACITY_PARK / FABLE_MAKEUP entry is never read as
# one. Neither ever counts toward the coherence set-difference or the
# `coherence-pending` clear predicate: their header `Kind:` line already
# excludes them there. A header that opens `Kind: TREE_HOLD` or
# `Kind: TREE_HOLD_RULING` but cannot be read (no valid key or scope) is
# exit 2, naming the entry: an unreadable hold is never dropped.
#
# Exit: 0 answer printed; 1 a negative answer (trees: more than one active
# tree; an epic was required; key: not a tree-hold key; route: not landed, or
# an outcome outside the key type's set; outcome: outside the set); 2 read error or
# unreadable record; 3 shape error.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

usage() { echo "usage: epic-tree.sh kind|epic-of|root-of|subepics|dependents|descendants [--labels]|holds [--all]|labels|revalidation-gap|ready-records <issue> | trees <epic>... | key <text> | route <key> [<outcome>] | outcome <key> <outcome>" >&2; exit 2; }

_epic_tree() {
  EPIC_TREE_DIR="$HERE" python3 - "$@" <<'PY'
import json, os, re, subprocess, sys
from datetime import datetime

HERE = os.environ["EPIC_TREE_DIR"]
sys.path.insert(0, HERE)
import lane_records as LR  # noqa: E402  the one comment-header rule (is_species, KPR-797 pre-PR r5)
PAGE_CAP = 500
ID = re.compile(r"[A-Za-z][A-Za-z0-9]*-\d+")


class Exit(Exception):
    def __init__(self, code, msg):
        self.code, self.msg = code, msg


def fail(msg):
    raise Exit(2, "epic-tree: " + msg)


def fits(v, spec):
    """Whether a JSON answer has the expected shape: spec is a type, a tuple
    (spec, None) for a nullable value, a dict {field: spec} for an object
    carrying every field, or [spec] for an array of them (tree-step.sh's)."""
    if isinstance(spec, tuple):
        return v is None or fits(v, spec[0])
    if isinstance(spec, dict):
        return isinstance(v, dict) and all(k in v and fits(v[k], s) for k, s in spec.items())
    if isinstance(spec, list):
        return isinstance(v, list) and all(fits(x, spec[0]) for x in v)
    return isinstance(v, spec)


def shaped(v, spec, what):
    """v when it has the expected shape, else exit 2 (a read error, never an
    empty answer)."""
    if not fits(v, spec):
        fail("%s answered an unexpected shape; refusing to read it as empty" % what)
    return v


# An issue node as NODE_Q and the children rows select it.
NODE = {"identifier": str, "state": {"type": str}, "parent": ({"identifier": str}, None), "labels": dict}


def shape(msg):
    raise Exit(3, "shape-error: " + msg)


def gql(query, variables):
    # $0 is a neutral name, never the helper's path: linear-api.sh runs
    # linear_gql itself when BASH_SOURCE[0] == $0 (its run-directly guard),
    # which would answer every query twice.
    r = subprocess.run(["bash", "-c", 'source "$1"; linear_gql "$2" "$3"', "epic-tree", os.path.join(HERE, "linear-api.sh"),
                        query, json.dumps(variables)], capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        fail("Linear read failed")
    try:
        data = json.loads(r.stdout)["data"]
    except (ValueError, KeyError, TypeError):
        fail("malformed Linear response")
    return shaped(data, dict, "Linear")


# Labels decide every answer (`epic`, and the callers' signoff, coherence and
# landed-in-parent checks), so they are paged like any list: the first window
# rides along with the node read and paged() reads the rest.
LABELS = "labels(first: 250) { pageInfo { hasNextPage endCursor } nodes { name } }"
NODE_Q = ("query($id: String!) { issue(id: $id) { identifier %s "
          "state { type } parent { identifier } } }" % LABELS)
_nodes = {}


def node(ref):
    if ref in _nodes:
        return _nodes[ref]
    iss = gql(NODE_Q, {"id": ref}).get("issue")
    if not iss or (isinstance(iss, dict) and not iss.get("identifier")):
        fail("no issue %s" % ref)
    shaped(iss, NODE, "the issue %s" % ref)
    n = {"id": iss["identifier"], "labels": label_names(iss),
         "state": iss["state"]["type"], "parent": (iss.get("parent") or {}).get("identifier")}
    _nodes[ref] = _nodes[n["id"]] = n
    return n


def label_names(iss):
    return {l["name"] for l in shaped(paged(iss["identifier"], "labels", "name", iss.get("labels")),
                                      [{"name": str}], "the labels of %s" % iss["identifier"])}


# KPR-1079: the janitor's archived reads. Linear leaves archived issues out of
# a paged connection unless it asks includeArchived: true, and it archives
# completed issues, so an archived tree reads short without it (a root whose
# sub-epics are all archived would read as a flat epic). Only the janitor
# (reconcile_step_gather.py, for its own process and the reads it spawns) sets
# RECONCILE_INCLUDE_ARCHIVED=1; every other caller sends exactly the query it
# always sent. The issue connections alone (children and both relation sides);
# labels and comments are never archived with their issue.
ARCHIVED = os.environ.get("RECONCILE_INCLUDE_ARCHIVED") == "1"
ISSUE_CONNECTIONS = ("children", "relations", "inverseRelations")


def paged(ref, field, selection, conn=None):
    """Every node of an issue's connection, past any one window. `conn` is a
    first window already read inside another query (labels on a node or a
    child row): it is held to the same pageInfo test and continued from its
    endCursor."""
    extra = ", includeArchived: true" if ARCHIVED and field in ISSUE_CONNECTIONS else ""
    q = ("query($id: String!, $after: String) { issue(id: $id) { %s(first: 100, after: $after%s) "
         "{ pageInfo { hasNextPage endCursor } nodes { %s } } } }" % (field, extra, selection))
    out, after, seen = [], None, set()
    for _ in range(PAGE_CAP):
        if conn is None:
            conn = (gql(q, {"id": ref, "after": after}).get("issue") or {}).get(field)
        if not isinstance(conn, dict) or not isinstance(conn.get("nodes"), list):
            fail("malformed %s page on %s" % (field, ref))
        # No pagination metadata is an incomplete answer, never a last page.
        info = conn.get("pageInfo")
        if not isinstance(info, dict) or not isinstance(info.get("hasNextPage"), bool):
            fail("incomplete %s page on %s: no pageInfo.hasNextPage; refusing a partial read" % (field, ref))
        out.extend(conn["nodes"])
        if not info["hasNextPage"]:
            return out
        after = info.get("endCursor")
        if not isinstance(after, str) or not after or after in seen:
            fail("invalid or repeated %s cursor on %s" % (field, ref))
        seen.add(after)
        conn = None
    fail("more than %d %s pages on %s; refusing a partial read" % (PAGE_CAP, field, ref))


_kids = {}


def children(ref):
    if ref not in _kids:
        rows = shaped(paged(ref, "children", "identifier %s state { type } parent { identifier }" % LABELS),
                      [NODE], "the children of %s" % ref)
        kids = []
        for k in rows:
            n = {"id": k["identifier"], "labels": label_names(k),
                 "state": k["state"]["type"], "parent": (k.get("parent") or {}).get("identifier") or ref}
            _nodes.setdefault(n["id"], n)
            kids.append(_nodes[n["id"]])
        _kids[ref] = kids
    return _kids[ref]


# Tree membership (spec § 1) reads the `epic` label only, on both ends: the
# root test, the sub-epic test, check_tree's non-epic-child test and the
# tree-ancestor walk. The epic-lifecycle Gate 1 labels
# (epic-orchestrator/state-transitions.md: only an epic carries them) mark an
# epic for the FLAT answers alone: outside a tree such an issue is a flat epic
# that drives its own tickets; it never makes a root or a sub-epic, and inside a
# tree it is read like any unlabeled issue.
GATE1_LABELS = {"epic-signed-off", "awaiting-epic-signoff"}


def is_tree_epic(n):
    return "epic" in n["labels"]


def is_flat_epic_mark(n):
    return is_tree_epic(n) or bool(GATE1_LABELS & n["labels"])


_class = {}


def classify(ref):
    """(kind, epic-of, root-of), shape-checked: whenever the answer lies in a
    tree, the WHOLE tree is validated first (check_tree), whatever the query
    point, so no member of a malformed tree ever gets an answer."""
    n = node(ref)
    if n["id"] in _class:
        return _class[n["id"]]
    if is_tree_epic(n):
        p = node(n["parent"]) if n["parent"] else None
        if p and is_tree_epic(p):
            pkind, _, proot = classify(p["id"])
            if pkind != "root":  # a sub-epic (check_tree names it first) or deeper
                shape("epic %s under sub-epic %s" % (n["id"], p["id"]))
            res = ("sub-epic", n["id"], proot)
        else:
            # An epic under a non-epic parent is top-level only outside a
            # labeled tree (the KPR-462-under-KPR-342 shape): inside one, it is
            # a node of that tree and subject to its depth limit.
            a = nearest_tree_ancestor(n)
            akind, _, aroot = classify(a["id"]) if a else (None, None, None)
            if akind in ("root", "sub-epic"):
                shape("%s is more than three levels below root %s" % (n["id"], aroot))
            if any(is_tree_epic(k) for k in children(n["id"])):
                check_tree(n)
                res = ("root", n["id"], n["id"])
            else:
                res = ("flat-epic", n["id"], n["id"])
    elif is_flat_epic_mark(n) and not in_tree(n):
        # Gate-1-only: a flat epic outside any tree (no children read, so a
        # dodi resolution never scans children unless an `epic` label is met).
        res = ("flat-epic", n["id"], n["id"])
    elif not n["parent"]:
        res = ("flat-epic", n["id"], n["id"])
    else:
        # A ticket: its epic is the direct parent. Walk up to the nearest
        # `epic`-labeled ancestor to place it in a tree (whose classification
        # validates the whole tree, this ticket's depth included).
        chain, cur = [n], n
        while cur["parent"] and not is_tree_epic(cur):
            cur = node(cur["parent"])
            chain.append(cur)
        marked = next((c for c in chain[1:] if is_flat_epic_mark(c)), None)
        kind = classify(cur["id"])[0] if is_tree_epic(cur) else None
        if kind == "root":
            shape("non-epic child %s of root %s" % (chain[-2]["id"], cur["id"]))
        if kind == "sub-epic":
            root = classify(cur["id"])[2]
            if len(chain) - 1 + 2 > 3:
                shape("%s is more than three levels below root %s" % (n["id"], root))
        else:
            # Outside a tree: the nearest epic ancestor (`epic` or Gate 1
            # label), else the parentless top of the chain.
            root = marked["id"] if marked else cur["id"]
        res = ("ticket", n["parent"], root)
    _class[n["id"]] = res
    return res


def nearest_tree_ancestor(n):
    cur = n
    while cur["parent"]:
        cur = node(cur["parent"])
        if is_tree_epic(cur):
            return cur
    return None


def in_tree(n):
    """Whether n sits inside a tree: its nearest `epic`-labeled ancestor is a
    root or a sub-epic (an `epic` flat epic above it is not a tree)."""
    a = nearest_tree_ancestor(n)
    return bool(a) and classify(a["id"])[0] in ("root", "sub-epic")


def check_tree(r):
    """The whole tree under root r: every child of the root is an `epic`-labeled
    sub-epic; no sub-epic has an `epic` child; a sub-epic's tickets have no
    children (root, sub-epic, ticket: three levels). Breadth first, so the
    first error named is the shallowest."""
    subs = children(r["id"])
    for k in subs:
        if not is_tree_epic(k):
            shape("non-epic child %s of root %s" % (k["id"], r["id"]))
    tickets = []
    for s in subs:
        for k in children(s["id"]):
            if is_tree_epic(k):
                shape("epic %s under sub-epic %s" % (k["id"], s["id"]))
            tickets.append(k)
    for t in tickets:
        for k in children(t["id"]):
            shape("%s is more than three levels below root %s" % (k["id"], r["id"]))


def require_epic(ref):
    kind, epic, root = classify(ref)
    if kind == "ticket":
        raise Exit(1, "epic-tree: %s is a ticket, not an epic" % ref)
    return kind, epic, root


def subepics(ref):
    kind, epic, _ = require_epic(ref)
    if kind != "root":
        return []
    subs = children(epic)
    ids = [s["id"] for s in subs]
    blockers = {}
    for s in subs:
        rel = shaped(paged(s["id"], "inverseRelations", "type issue { identifier }"),
                     [{"type": str, "issue": {"identifier": str}}], "the blocking relations of %s" % s["id"])
        blockers[s["id"]] = [r["issue"]["identifier"] for r in rel
                             if r["type"] == "blocks" and r["issue"]["identifier"] in ids]
    order, done = [], set()
    while len(order) < len(subs):
        ready = [s for s in subs if s["id"] not in done and all(b in done for b in blockers[s["id"]])]
        if not ready:
            shape("dependency cycle among sub-epics of %s: %s"
                  % (epic, ", ".join(s["id"] for s in subs if s["id"] not in done)))
        for s in ready:
            order.append(s)
            done.add(s["id"])
    return [(s, blockers[s["id"]]) for s in order]


def dependents(ref):
    kind, epic, root = classify(ref)
    if kind != "sub-epic":
        return []
    siblings = {k["id"] for k in children(root)}
    rel = shaped(paged(epic, "relations", "type relatedIssue { identifier }"),
                 [{"type": str, "relatedIssue": {"identifier": str}}], "the relations of %s" % epic)
    out = []
    for r in rel:
        other = r["relatedIssue"]["identifier"]
        if r["type"] == "blocks" and other in siblings and other not in out:
            out.append(other)
    return out


def descendants(ref, with_labels=False):
    classify(ref)
    out, queue = [], [node(ref)["id"]]
    while queue:
        cur = queue.pop(0)
        for k in children(cur):
            row = (k["id"], cur, k["state"])
            if with_labels:
                row += (",".join(sorted(k["labels"])) or "-",)
            out.append(row)
            queue.append(k["id"])
    return out


def trees(refs):
    groups, order = {}, []
    for ref in refs:
        # Only open epics form trees: a terminal epic is never classified, so a
        # malformed shape left behind under it is not this check's concern.
        if node(ref)["state"] in ("completed", "canceled"):
            continue
        kind, epic, root = classify(ref)
        if root not in groups:
            groups[root] = []
            order.append(root)
        if epic not in groups[root]:
            groups[root].append(epic)
    lines = ["%s\t%s" % (r, ",".join(groups[r])) for r in order]
    problems = []
    if len(order) > 1:
        problems.append("more than one active tree: " + " ".join(order))
    for r in order:
        active = [e for e in groups[r] if classify(e)[0] == "sub-epic" and "landed-in-parent" not in node(e)["labels"]]
        if len(active) > 1:
            problems.append("tree %s has %d active sub-epics: %s" % (r, len(active), " ".join(active)))
    return lines, problems


# --- records ---------------------------------------------------------------

def comments(ref, *headers):
    script = 'source "$1"; source "$2"; shift 2; linear_issue_comments "$@"'
    r = subprocess.run(["bash", "-c", script, "epic-tree", os.path.join(HERE, "linear-api.sh"),
                        os.path.join(HERE, "linear-comments.sh"), ref, "body"] + list(headers),
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        fail("cannot read the comments of %s" % ref)
    try:
        nodes = json.loads(r.stdout)["data"]["issue"]["comments"]["nodes"]
    except (ValueError, KeyError, TypeError):
        fail("malformed comments response for %s" % ref)
    return shaped(nodes, [{"id": str, "createdAt": str, "body": str}], "the comments of %s" % ref)


def lines_of(body):
    return [l for l in (body or "").replace("`", "").splitlines() if l.strip()]


def field(lines, name):
    for l in lines:
        for seg in l.split(" · "):
            m = re.match(r"\s*(?:[-*+]\s+)?" + re.escape(name) + r":\s*(.*?)\s*$", seg)
            if m:
                return m.group(1)
    return None


def id_list(value):
    if value is None:
        return None
    if value.strip().lower() in ("none", "-", ""):
        return []
    items = [v.strip() for v in re.split(r"[,\s]+", value) if v.strip()]
    return items if all(ID.fullmatch(i) for i in items) else None


def events(root):
    out = []
    for c in comments(root, "# Sub-Epic Landed", "# Sub-Epic Cancelled"):
        ls = lines_of(c["body"])
        sub, deps = field(ls, "Sub-epic"), id_list(field(ls, "Dependents"))
        if LR.is_species(c["body"], "# Sub-Epic Landed"):
            sha = field(ls, "Landing merge SHA")
            if not sha or not re.fullmatch(r"[0-9a-f]{7,40}", sha):
                fail("unreadable # Sub-Epic Landed %s on %s: no landing merge SHA" % (c["id"], root))
            key = "landed:" + sha
        else:
            key = "cancelled:" + (sub or "")
        if not sub or not ID.fullmatch(sub) or deps is None:
            fail("unreadable %s %s on %s: want Sub-epic and Dependents" % (ls[0], c["id"], root))
        out.append((key, sub, deps))
    return out


SHA = r"[0-9a-f]{7,40}"
KEY_FORMS = [
    ("landing", re.compile(r"landing:(%s):(%s)" % (ID.pattern, SHA))),
    ("reval", re.compile(r"reval:(%s|%s):(%s)" % (SHA, ID.pattern, ID.pattern))),
    ("sync", re.compile(r"sync:(%s)" % SHA)),
    ("rootpr", re.compile(r"rootpr:(%s)" % SHA)),
]


# Held routes (spec § 4 Resolution): a key type's held route lands with its
# producer (plan § Split): sync: main sync (child 3, landed), landing: landing
# (child 4, landed), reval: revalidation (child 5, landed), rootpr: the root
# epic PR (child 6, landed): every key type's route has landed.
# The change that lands a producer adds its type to HELD_ROUTES. Until then a
# ruling on that type must not resolve the hold: a RULING without the route's
# effects would close the hold with none of them (effects before RULING).
HELD_ROUTES = frozenset({"sync", "landing", "reval", "rootpr"})
PRODUCERS = {"sync": "main sync", "landing": "landing", "reval": "revalidation", "rootpr": "the root epic PR"}
# The one outcome grammar (KPR-796 § 9; D142 for rootpr:): each key type's
# set of ruling outcome classes. An outcome is in the set only on an exact,
# case-sensitive match, surrounding blanks ignored; a redirect names a
# non-blank scope. A rootpr: hold has no reject route (KPR-789, fail closed).
OUTCOMES = {"landing": ("approve", "reject", "redirect"), "reval": ("approve", "reject", "redirect"),
            "sync": ("approve", "reject", "redirect"), "rootpr": ("approve", "redirect")}
REDIRECT = re.compile(r"redirect:.*\S.*")


def outcome_set(kind):
    names = ["redirect:<scope>" if c == "redirect" else c for c in OUTCOMES[kind]]
    return "%s or %s" % (", ".join(names[:-1]), names[-1])


def outcome_class(kind, outcome):
    """The outcome's class in <kind>'s set, else None: the grammar's one reader."""
    o = (outcome or "").strip()
    cls = "redirect" if REDIRECT.fullmatch(o) else o if o in ("approve", "reject") else None
    return cls if cls in OUTCOMES[kind] else None


def classify_outcome(text, outcome):
    parsed = parse_key(text)
    if not parsed:
        fail("%r is not a tree-hold key" % text)
    cls = outcome_class(parsed[0], outcome)
    if not cls:
        raise Exit(1, "epic-tree: a %s: hold resolves only on %s (got %r); refusing to resolve %s: it stays pending "
                   "until a ruling in that set" % (parsed[0], outcome_set(parsed[0]), outcome, text))
    return cls


def route(text, outcome=None):
    parsed = parse_key(text)
    if not parsed:
        fail("%r is not a tree-hold key" % text)
    if parsed[0] not in HELD_ROUTES:
        raise Exit(1, "epic-tree: the %s held route has not landed (it lands with %s); refusing to resolve %s"
                   % (parsed[0], PRODUCERS[parsed[0]], text))
    if outcome is not None:
        classify_outcome(text, outcome)
    return parsed[0]


def parse_key(text):
    for kind, rx in KEY_FORMS:
        m = rx.fullmatch(text or "")
        if m:
            return (kind,) + m.groups()
    return None


HOLD_HEAD = re.compile(r"\s*(?:[-*+]\s+)?Kind:\s*TREE_HOLD\s*(·.*)?")
RULING_HEAD = re.compile(r"\s*(?:[-*+]\s+)?Kind:\s*TREE_HOLD_RULING\s*(·.*)?")
OPENS_HOLD = re.compile(r"\s*(?:[-*+]\s+)?Kind:\s*TREE_HOLD(?![\w-])")
OPENS_RULING = re.compile(r"\s*(?:[-*+]\s+)?Kind:\s*TREE_HOLD_RULING(?![\w-])")


def holds(ref, every=False):
    kind, epic, _ = require_epic(ref)
    found, resolved, records = [], {}, []
    for c in comments(epic, "# Decision Register Entry"):
        ls = lines_of(c["body"])
        if not LR.is_species(c["body"], LR.REGISTER_ENTRY) or len(ls) < 2:
            continue
        head = ls[1]
        if RULING_HEAD.fullmatch(head):
            key = field([head], "Resolves")
            if not parse_key(key):
                fail("unreadable TREE_HOLD_RULING %s on %s: Resolves %r is not a tree-hold key" % (c["id"], epic, key))
            outcome = (field([head], "Outcome") or "").replace("\t", " ")
            cls = outcome_class(parse_key(key)[0], outcome)
            if not cls:
                continue  # outside the key type's set: resolves nothing (route refuses it)
            resolved.setdefault(key, outcome)
        elif OPENS_RULING.match(head):
            fail("unreadable TREE_HOLD_RULING header on %s %s: %r" % (epic, c["id"], head.strip()))
        elif HOLD_HEAD.fullmatch(head):
            key, scope = field([head], "Key"), field([head], "Scope")
            if not parse_key(key):
                fail("unreadable TREE_HOLD %s on %s: Key %r is not a tree-hold key" % (c["id"], epic, key))
            if not (scope == "tree" or re.fullmatch(r"dependent:" + ID.pattern, scope or "")):
                fail("unreadable TREE_HOLD %s on %s: Scope %r is not tree or dependent:<sub-epic>" % (c["id"], epic, scope))
            records.append((key, scope, c["createdAt"]))
            if key not in [k for k, _ in found]:
                found.append((key, scope))
        elif OPENS_HOLD.match(head):
            fail("unreadable TREE_HOLD header on %s %s: %r" % (epic, c["id"], head.strip()))
    if every:
        return [(k, s, at, "resolved" if k in resolved else "unresolved", resolved.get(k, "-")) for k, s, at in records]
    return [(k, s) for k, s in found if k not in resolved]


def revalidation_gap(ref):
    kind, epic, _ = require_epic(ref)
    if kind != "root":
        return []
    gap, closed = [], {}
    for key, sub, deps in events(epic):
        for dep in deps:
            if dep not in closed:
                closed[dep] = set()
                for c in comments(dep, "# Revalidation"):
                    ls = lines_of(c["body"])
                    closed[dep].add((field(ls, "Event"), field(ls, "Upstream")))
            if (key, sub) not in closed[dep]:
                row = (key, sub, dep)
                if row not in gap:
                    gap.append(row)
    return gap


def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def ready_records(ref):
    """The current landing cycle's `# Ready To Land` records on a sub-epic:
    those posted after the newest `# Landing Hand-back` on its root that names
    it. Unreadable records (no Sub-epic, no Head SHA) are exit 2, never skipped."""
    kind, epic, root = classify(ref)
    if kind != "sub-epic":
        raise Exit(1, "epic-tree: %s is a %s, not a sub-epic" % (ref, kind))
    closed = None
    for c in comments(root, "# Landing Hand-back"):
        ls = lines_of(c["body"])
        if not LR.is_species(c["body"], "# Landing Hand-back"):
            continue
        sub = field(ls, "Sub-epic")
        if not sub or not ID.fullmatch(sub):
            fail("unreadable # Landing Hand-back %s on %s: no Sub-epic" % (c["id"], root))
        if sub == epic and (closed is None or ts(c["createdAt"]) > closed):
            closed = ts(c["createdAt"])
    out = []
    for c in comments(epic, "# Ready To Land"):
        ls = lines_of(c["body"])
        if not LR.is_species(c["body"], "# Ready To Land"):
            continue
        head = field(ls, "Head SHA")
        if not head:
            fail("unreadable # Ready To Land %s on %s: no Head SHA" % (c["id"], epic))
        at = ts(c["createdAt"])
        if closed is None or at > closed:
            out.append((at, c["id"], c["createdAt"], head))
    return [(created, head) for _, _, created, head in sorted(out)]


def main(argv):
    if not argv:
        raise Exit(2, "usage")
    cmd, args = argv[0], argv[1:]
    if cmd == "trees":
        if not args:
            raise Exit(2, "usage")
        lines, problems = trees(args)
        print("\n".join(lines))
        if problems:
            print("\n".join(problems))
            raise Exit(1, "")
        return
    if cmd == "route" and len(args) == 2:
        print(route(args[0], args[1]))
        return
    if cmd == "outcome":
        if len(args) != 2:
            raise Exit(2, "usage")
        print(classify_outcome(args[0], args[1]))
        return
    opt = None
    if cmd in ("holds", "descendants") and len(args) == 2 and args[1] == {"holds": "--all", "descendants": "--labels"}[cmd]:
        opt, args = args[1], args[:1]
    if len(args) != 1:
        raise Exit(2, "usage")
    ref = args[0]
    if cmd == "key":
        parsed = parse_key(ref)
        if not parsed:
            raise Exit(1, "epic-tree: %r is not a tree-hold key" % ref)
        print("\t".join(parsed))
        return
    if cmd == "route":
        print(route(ref))
        return
    if cmd == "labels":
        for name in sorted(node(ref)["labels"]):
            print(name)
        return
    if cmd in ("kind", "epic-of", "root-of"):
        kind, epic, root = classify(ref)
        print({"kind": kind, "epic-of": epic, "root-of": root}[cmd])
    elif cmd == "subepics":
        for s, blockers in subepics(ref):
            print("%s\t%s\t%s\t%s" % (s["id"], s["state"], ",".join(sorted(s["labels"])) or "-", ",".join(blockers) or "-"))
    elif cmd == "dependents":
        for d in dependents(ref):
            print(d)
    elif cmd == "descendants":
        for row in descendants(ref, opt == "--labels"):
            print("\t".join(row))
    elif cmd == "holds":
        for row in holds(ref, opt == "--all"):
            print("\t".join(row))
    elif cmd == "revalidation-gap":
        for row in revalidation_gap(ref):
            print("\t".join(row))
    elif cmd == "ready-records":
        for row in ready_records(ref):
            print("\t".join(row))
    else:
        raise Exit(2, "usage")


try:
    main(sys.argv[1:])
except Exit as e:
    if e.msg == "usage":
        print("usage: epic-tree.sh kind|epic-of|root-of|subepics|dependents|descendants [--labels]|holds [--all]|labels|revalidation-gap|ready-records <issue> | trees <epic>... | key <text> | route <key> [<outcome>] | outcome <key> <outcome>", file=sys.stderr)
    elif e.msg:
        print(e.msg, file=sys.stdout if e.code in (1, 3) else sys.stderr)
    sys.exit(e.code)
except Exception as e:  # an answer of an unexpected shape: a read error (exit 2), never exit 1's "no"
    print("epic-tree: unreadable answer (%s: %s)" % (type(e).__name__, e), file=sys.stderr)
    sys.exit(2)
PY
}

[[ $# -ge 1 ]] || usage
# The issue argument names the Linear workspace when the key comes from the
# keys file (linear-api.sh), as driver-claim.sh's does; key, route and outcome never
# reach Linear.
case "$1" in
  key|route|outcome) ;;
  *) [[ -n "${LINEAR_KEY_FOR:-}" || ! "${2:-}" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || export LINEAR_KEY_FOR="$2" ;;
esac
_epic_tree "$@"
