#!/usr/bin/env python3
"""epic-step.sh's reads (KPR-797 § 5 Reads, Confirmation): it gathers the
facts `select` decides on, each through its owning script, and hands them to
epic_step.py's pure decision. Read-only: it posts nothing.

  - the epic's kind (epic-tree.sh kind), state and labels (epic-tree.sh labels);
    a sub-epic's root holds (epic-tree.sh root-of, holds);
  - one paged read of the epic's children (state, labels, open blocking
    relations, comments); a child whose comments run past the nested window
    is read to the end by the paged comment reader;
  - the coherence answer (tree-step.sh coherence), MODE and CAPACITY_PARK
    (register-kind.sh mode, capacity);
  - dormancy (successor.sh dormant), only where the decision needs it;
  - an open foreign claim's liveness and a ceiling streak, over the gathered
    comments by lane_records' shared readers (the decision claim.sh classify's),
    with the epic's driver claims (driver-claim.sh status, once) and the
    ceiling child's issue history read only where they decide a class;
  - a resume's changed paths (git), only where its brief names no surface;
  - each named candidate's confirmation (dispatch-eligible.sh).

Any failed or partial read raises Exit(2): never an answer. A subprocess's
answer is validated before it is read: a garbled answer, or an exit its
contract does not name as a negative fact, is a failed read.
"""
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import child_coverage as cov  # noqa: E402  (KPR-800: merge's coverage evaluation, shared)
import epic_step as es  # noqa: E402
import git_reads as gr  # noqa: E402
import lane_records as lr  # noqa: E402
import origin_binding as ob  # noqa: E402  (KPR-801 pre-PR r1: tree-step.sh's audited binding)


Exit = gr.Exit  # KPR-799: one failure type, shared with the git readers (git_reads.py)


def run(cmd, cwd=None, env=None):
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd, env=env)
    return r.returncode, r.stdout, r.stderr


run_bytes = gr.run_bytes  # run(), its stdout left as bytes for the one read gate (pre-PR r17)


def script(name, *args, ok=(0,)):
    """An owning script's answer. Pre-PR r16 (class H): every answer is a
    machine grammar; pre-PR r17, it passes the one read gate whole
    (lane_records.gate_text: strict bytes, no lone surrogate or U+FFFD)
    before any grammar reads it: a replacement character in an id, a label
    or a word stands for a byte the script could not read, so the answer does
    not read (exit 2), never a fact of another spelling. A lookalike spelling
    is simply no token the grammar names (Driver Ruling 9, pre-PR r19)."""
    rc, raw, err = run_bytes(["bash", os.path.join(HERE, name)] + list(args))
    try:
        out = lr.gate_text(raw, "the %s answer" % name)
    except ValueError as e:
        sys.stderr.write(err)
        raise Exit(2, "epic-step: %s %s: %s" % (name, " ".join(args), e))
    if rc not in ok:
        sys.stderr.write(err)
        raise Exit(2, "epic-step: %s %s failed (exit %d)%s" % (name, " ".join(args), rc,
                                                            (": " + out.strip().splitlines()[0]) if out.strip() else ""))
    return rc, out


def gql(query, variables):
    """A Linear read's data, through the one read gate (pre-PR r17,
    lane_records.gate): the whole answer, every node and string, comment
    bodies included, is validated before any reader selects a part of it.
    The answer's bytes as Linear sent them (pre-PR r25, linear-api.sh's
    LINEAR_API_VERBATIM): linear_gql's own $(...) dropped a NUL before this
    read saw the bytes."""
    rc, out, err = run_bytes(["bash", "-c", 'source "$1"; linear_gql "$2" "$3"', "epic-step",
                              os.path.join(HERE, "linear-api.sh"), query, json.dumps(variables)],
                             env=dict(os.environ, LINEAR_API_VERBATIM="1"))
    if rc != 0:
        sys.stderr.write(err)
        raise Exit(2, "epic-step: a Linear read failed")
    try:
        return lr.gate(out, "the Linear answer", legacy="decided")["data"]  # KPR-906: a pinned legacy record on a done child
    except (ValueError, KeyError, TypeError):
        raise Exit(2, "epic-step: an unreadable Linear answer")


def comment_nodes(issue):
    rc, out, err = run_bytes(["bash", "-c", 'source "$1"; source "$2"; linear_issue_comments_strict "$3" "body updatedAt"',
                              "epic-step", os.path.join(HERE, "linear-api.sh"), os.path.join(HERE, "linear-comments.sh"),
                              issue])
    if rc != 0:
        sys.stderr.write(err)
        raise Exit(2, "epic-step: cannot read %s's comments" % issue)
    try:
        nodes = lr.gate(out, "the comment read")["data"]["issue"]["comments"]["nodes"]  # the one read gate (pre-PR r17)
        # Pre-PR r8: a createdAt that does not read is a malformed read (it
        # orders the records and places them in spans), never a dropped record.
        assert isinstance(nodes, list) and all(isinstance(n, dict) and isinstance(n.get("body"), str)
                                               and isinstance(n.get("updatedAt"), str)
                                               and lr.ts(n.get("createdAt")) is not None for n in nodes)
    except (ValueError, KeyError, TypeError, AssertionError):
        raise Exit(2, "epic-step: an unreadable comment read of %s" % issue)
    return nodes


# § 5's one batched read: each child's state, labels, open blocking relations
# and comments (the species the classes need). A child whose comments run past
# the nested window is read to the end by the paged comment reader (the
# batched read does not carry it whole); no other per-child comment read.
#
# Sizing (pre-PR r2, measured 2026-10-16 against the live KPR workspace,
# epic KPR-772: 22 children, 280 comments, 71 labels, 38 inverse relations;
# per child at most 23 comments, 4 labels, 3 relations). Linear rejects a
# query above 10,000 complexity points ("The query is too complex.
# Complexity: N. Maximum allowed complexity: 10000.", observed on a 4-deep
# probe). Its live charge for this shape tracks the objects returned: the
# earlier windows (25/100/100/50) cost x-complexity 454 on KPR-772, 834 with
# every window at 250, and these windows cost 124 per page. Its documented
# static rule (each object 1, each property 0.1, a connection multiplies its
# selection by `first`, default 50) is the bound a fuller epic could meet:
# the earlier windows estimate ~25,900 by it. So the windows are sized under
# the documented rule with half the ceiling to spare (MAX_QUERY_COST; pinned
# by test-epic-step-select.py, and fixtures/fake-linear-tree.py rejects any
# query over the ceiling in the wiring test): 10 children a page, 25 labels
# and 25 relations (past either is a refused partial read, never truncated),
# 50 comments (past it, the paged comment reader).
LINEAR_COMPLEXITY_CEILING = 10000
MAX_QUERY_COST = LINEAR_COMPLEXITY_CEILING // 2
CHILDREN = """query($id: String!, $after: String) { issue(id: $id) { identifier state { type }
  children(first: 10, after: $after) { pageInfo { hasNextPage endCursor }
    nodes { identifier state { type }
      labels(first: 25) { pageInfo { hasNextPage } nodes { name } }
      inverseRelations(first: 25) { pageInfo { hasNextPage } nodes { type issue { identifier state { type } } } }
      comments(first: 50) { pageInfo { hasNextPage } nodes { id createdAt updatedAt body } } } } } }"""
# KPR-1079 (the janitor's archived epics): the same read with archived
# issues included on both issue connections (the children and each child's
# blocking relations). Linear leaves archived issues out of a paged connection
# unless it asks includeArchived, and it archives completed issues, so an
# archived epic's children read short without it. Only the janitor asks for
# it (reconcile_step_gather: archived=True, and RECONCILE_INCLUDE_ARCHIVED=1,
# which it alone sets, for the reads it spawns); the driver's own reads stay
# as they were.
ARCHIVED_ENV = "RECONCILE_INCLUDE_ARCHIVED"
CHILDREN_ARCHIVED = CHILDREN.replace("children(first: 10, after: $after)",
                                     "children(first: 10, after: $after, includeArchived: true)", 1) \
    .replace("inverseRelations(first: 25)", "inverseRelations(first: 25, includeArchived: true)", 1)
assert CHILDREN_ARCHIVED.count("includeArchived: true") == 2


def archived_reads():
    """Whether this process reads archived issues: ARCHIVED_ENV set to
    exactly 1, by the janitor alone (reconcile_step_gather.main), never by
    any driver path."""
    return os.environ.get(ARCHIVED_ENV) == "1"


def read_children(epic, archived=None):
    """The epic's state and its children, paged; a page or nested connection
    without its pagination facts, or one past its window, is a partial read
    (labels, relations), or (comments) marked for the paged reader.
    <archived>: archived children too (CHILDREN_ARCHIVED; the janitor's);
    None (every driver caller): the janitor's environment alone decides
    (archived_reads), so a driver read sends CHILDREN as it always did."""
    if archived is None:
        archived = archived_reads()
    after, out, state, seen = None, [], None, set()
    for _ in range(200):
        d = gql(CHILDREN_ARCHIVED if archived else CHILDREN, {"id": epic, "after": after})
        try:
            lr.machine(d, "the children page")  # the whole page, every comment's machine positions (pre-PR r17, r18)
            iss = d["issue"]
            lr.tracker_id(iss["identifier"], "the epic's identifier")  # pre-PR r20
            state = iss["state"]["type"]
            conn = iss["children"]
            info = conn["pageInfo"]
            more = info["hasNextPage"]
            assert isinstance(more, bool)
            assert state in STATE_TYPES and isinstance(conn["nodes"], list)
            for n in conn["nodes"]:
                for k in ("labels", "inverseRelations"):
                    if n[k]["pageInfo"]["hasNextPage"] is not False:
                        raise Exit(2, "epic-step: %s's %s past one page; refusing a partial read" % (n["identifier"], k))
                # Every fact a class is read from has its type (pre-PR r4): a
                # null state, label or relation is a partial read, never a
                # child of no state or an unnamed blocker.
                # Pre-PR r20 (finding 1): every identifier by its shape
                # (lane_records.TRACKER_ID; the gate holds it too), the
                # relations' included, before the `blocks` filter below: a
                # blocker `KPR-2?` matched no child and fell out of the edges.
                lr.tracker_id(n["identifier"], "a child's identifier")
                assert n["state"]["type"] in STATE_TYPES
                # Pre-PR r10: each node list is a list (`{}` and `""` iterate
                # as nothing: no labels, no blockers), never read by iteration.
                assert isinstance(n["labels"]["nodes"], list) and isinstance(n["inverseRelations"]["nodes"], list)
                assert all(isinstance(l["name"], str) and l["name"] for l in n["labels"]["nodes"])
                assert all(isinstance(r["type"], str) and lr.tracker_id(r["issue"]["identifier"], "a relation's identifier")
                           and r["issue"]["state"]["type"] in STATE_TYPES
                           for r in n["inverseRelations"]["nodes"])
                # Pre-PR r16 (class H): no fact holds U+FFFD (a `blocked` label
                # or a `blocks` relation spelled with one read as none); since
                # pre-PR r17 the whole page passes the gate (above, and gql's
                # one read gate): no lone surrogate anywhere, and no U+FFFD at
                # a machine position (r18: every label, state, relation type
                # and id, and every comment's header line and deciding fields;
                # r19, Ruling 9: any other valid Unicode reads everywhere, a
                # spelling that is not a token being no such token).
                cm = n["comments"]
                more_comments = cm["pageInfo"]["hasNextPage"]
                assert isinstance(more_comments, bool) and isinstance(cm["nodes"], list)
                assert all(isinstance(c, dict) and isinstance(c.get("id"), str) and lr.ts(c.get("createdAt")) is not None
                           and isinstance(c.get("updatedAt"), str) and isinstance(c.get("body"), str) for c in cm["nodes"])
                out.append({"id": n["identifier"], "state": n["state"]["type"],
                            "labels": [l["name"] for l in n["labels"]["nodes"]],
                            "relations": [(r["issue"]["identifier"], r["issue"]["state"]["type"])
                                          for r in n["inverseRelations"]["nodes"] if r["type"] == "blocks"],
                            "comments": None if more_comments else cm["nodes"]})
        except (KeyError, TypeError, AssertionError, ValueError):
            raise Exit(2, "epic-step: an incomplete children page on %s; refusing a partial read" % epic)
        if not more:
            return state, out
        after = info.get("endCursor")
        if not after or after in seen:
            raise Exit(2, "epic-step: an invalid children cursor on %s" % epic)
        seen.add(after)
    raise Exit(2, "epic-step: runaway children paging on %s" % epic)


def label_lines(issue, out):
    """epic-tree.sh labels' answer: one name per line, sorted and unique
    (empty = none); any other shape is a failed read. Pre-PR r23 (finding
    2's class): a name is any non-empty text holding no LF, the answer's
    delimiter; a tab, a CR or surrounding whitespace is the name's own (an
    unrelated valid label failed the read), matched exactly."""
    names = out.split("\n")
    if names and names[-1] == "":
        names.pop()
    if not all(names) or names != sorted(set(names)):
        raise Exit(2, "epic-step: an unreadable epic-tree.sh labels answer for %s: %r" % (issue, out[:200]))
    return names


def kv(text, what, repeatable=()):
    """An owning script's `key=value` answer as {key: value}, by the one
    reader (lane_records.kv_answer): each key once, a key in <repeatable> a
    list. Pre-PR r30 (finding 1): a repeated singleton key is a failed read
    (exit 2), never the last line's value; a dict built line by line read a
    MODE answer holding an active fault pair and a later `faults=none` as no
    fault in force, and select filled both lanes of the pair."""
    try:
        return lr.kv_answer(text, what, repeatable)
    except ValueError as e:
        raise Exit(2, "epic-step: an unreadable %s: %s" % (what, e))


def changed_paths(repo, epic, ticket, branch=None):
    """The lane's changed paths against its merge-base with the epic branch,
    both sides of a rename, at both tips of the one branch naming the ticket
    (or of <branch>), or None (an unknown surface): the shared reader's
    (git_reads.Reader.changed_paths, KPR-799 §§ 6, 9)."""
    return _READS.changed_paths(repo, epic, ticket, branch)


# The labels that make an issue drive its own tickets (epic-tree.sh epic-of):
# such a child's epic-of is itself, not this epic, so its liveness is claim.sh's.
EPIC_LABELS = ("epic", "epic-signed-off", "awaiting-epic-signoff")
LEASE_HOURS = 2  # claim.sh's default lease, as `claim.sh liveness` judged it


# Linear's workflow state types, the closed vocabulary every state read keys
# on (pre-PR r9): lane_records' one definition, shared with the read gate's
# legacy skip (KPR-906).
STATE_TYPES = lr.STATE_TYPES

# The exact answers the gather parses (pre-PR r3: an exit-0 answer outside its
# grammar is a failed read, exit 2, never a fact).
LIVENESS = re.compile(r"liveness=(none|closed|own|alive|claimable) claim=(\S+)")
DRIVER_FRESH = re.compile(r"fresh open driver claim exists: ([^\t\n]+\t[^\t\n]+\t[^\t\n]+\t-?[0-9]+(?:\.[0-9]+)?)")
DRIVER_NONE = "no fresh open driver claim"
DORMANCY = re.compile(r"(dormant|active) actor=(\S+) readiness=(\S+) resumption=(\S+)")
# A relayed tracker identifier is read by its shape, exactly (pre-PR r20,
# finding 1: lane_records.TRACKER_ID): never upper-cased or stripped.
TID = lr.TRACKER_ID.pattern
ELIGIBLE = re.compile(r"eligible: (%s)( scope=no-new-canon)?" % TID)
REFUSAL = re.compile(r"missing label: \S+|open blocker: {0}|no parent epic|epic {0} lacks epic-signed-off"
                     r"|(?:epic|root) {0} is coherence-pending|root {0} has an unresolved tree hold: \S+".format(TID))
SHA_ITEM = re.compile(r"[0-9a-f]{7,40}")
FAULT = re.compile(r"[^:,\s]+:%s\+%s@\S+" % (TID, TID))
CAPACITY_LINE = re.compile(r"park=(\S+) gate=(\S+) child=(\S+) run=(\S+) id=(\S+)")
HOLD_SCOPE = re.compile(r"tree|dependent:%s" % TID)


def driver_status(epic):
    """driver-claim.sh status, by its exact grammar: exit 0 one line naming the
    fresh open claim's row (returned), exit 1 its one negative line (None);
    anything else, or either answer garbled, is a failed read."""
    rc, out = script("driver-claim.sh", "status", epic, ok=(0, 1))
    text = out.strip()
    if rc == 0:
        m = DRIVER_FRESH.fullmatch(text)
        if m:
            return m.group(1)
    elif text == DRIVER_NONE:
        return None
    raise Exit(2, "epic-step: an unreadable driver-claim.sh status answer for %s (exit %d): %r" % (epic, rc, text[:200]))


def liveness(epic, c, nodes, run, now, driver):
    """An open foreign claim's liveness (claim.sh's hierarchy) over the
    gathered comments (pre-PR r2 § 5 request budget: never a second comment
    read): the newest claim's facts and tier 2 by lane_records' shared
    readers, tier 1 from the epic's driver claims (read once per select), and
    the decision by claim.sh classify, the one pure tier rule. A child that
    drives its own tickets (an epic label) is read by claim.sh liveness."""
    if any(l in EPIC_LABELS for l in c["labels"]):
        _, live = script("claim.sh", "liveness", c["id"], run)
        m = LIVENESS.fullmatch(live.strip())
        if not m or "\n" in live.strip():
            raise Exit(2, "epic-step: an unreadable claim.sh liveness answer for %s: %r" % (c["id"], live.strip()))
        return m.group(1) == "alive"
    try:
        fact = lr.newest_claim_facts(nodes, now)
        if fact["state"] != "open":
            return False
        csrid = fact["run"]
        tier1 = tier2 = "no"
        if csrid:
            if "status" not in driver:
                driver["status"] = driver_status(epic)
            # claim.sh's own tier-1 test: the run id appears in the fresh claim's row
            tier1 = "yes" if driver["status"] is not None and csrid in driver["status"] else "no"
            if tier1 == "no":
                tier2 = "yes" if lr.tier2_alive(nodes, csrid, LEASE_HOURS, now) else "no"
    except ValueError as e:
        raise Exit(2, "epic-step: an unreadable claim on %s: %s" % (c["id"], e))
    _, out = script("claim.sh", "classify", "open", csrid, run, "%.3f" % fact["age_h"], str(LEASE_HOURS), tier1, tier2)
    if out.strip() not in ("alive", "claimable"):
        raise Exit(2, "epic-step: an unreadable claim.sh classify answer for %s: %r" % (c["id"], out.strip()))
    return out.strip() == "alive"


def at_ceiling(ticket, nodes, ceiling):
    """The retry ceiling over the gathered comments (lane_records.attempts_of,
    claim.sh attempts' own reading). The history (the blocked label's
    removals, which can only lower the streak) is read only at the ceiling,
    or (pre-PR r9) when the streak does not read without it: an undecidable
    attempt behind the newest removal is one the streak never reaches. A
    streak that still does not read raises ValueError (exit 2)."""
    try:
        if not lr.attempts_of(nodes, [], ceiling)["at_ceiling"]:
            return False
    except ValueError:
        pass  # undecidable without the history's cutoff: read it, then decide
    return lr.attempts_of(nodes, lr.blocked_removals_of(read_history(ticket)), ceiling)["at_ceiling"]


def gather(epic, opts):
    """The facts select decides on, except dormancy and confirmations (asked
    by the decision loop)."""
    rc, out = script("epic-tree.sh", "kind", epic)
    kind = out.strip()
    if kind == "ticket":
        raise Exit(1, "epic-step: %s is a ticket, not an epic" % epic)
    if kind not in ("flat-epic", "root", "sub-epic"):
        raise Exit(2, "epic-step: unreadable kind %r for %s" % (kind, epic))
    f = {"run": opts["run"], "epic": {"id": epic, "kind": kind}, "surfaces": opts["surfaces"],
         "park_incomplete": opts["park"], "confirm": {}, "alive": {}}
    if kind == "root":  # the tree phase owns every tree row: nothing else is read
        return f
    _, labels = script("epic-tree.sh", "labels", epic)
    f["epic"]["labels"] = label_lines(epic, labels)
    state, children = read_children(epic)
    f["epic"]["state"] = state
    if kind == "sub-epic":
        _, root = script("epic-tree.sh", "root-of", epic)
        try:
            root = lr.tracker_line(root, "the root-of answer")  # pre-PR r20: exactly, never stripped
        except ValueError:
            raise Exit(2, "epic-step: an unreadable epic-tree.sh root-of answer for %s: %r" % (epic, root[:200]))
        _, holds = script("epic-tree.sh", "holds", root)
        rows = [l.split("\t") for l in holds.splitlines() if l]
        if any(len(r) != 2 or not re.fullmatch(r"\S+", r[0]) or not HOLD_SCOPE.fullmatch(r[1]) for r in rows):
            raise Exit(2, "epic-step: an unreadable epic-tree.sh holds answer for %s" % root)
        f["tree_holds"] = own_holds(rows, epic)
    rc, out = script("tree-step.sh", "coherence", epic, "--repo", opts["repo"])
    first, c = coherence_answer(out)
    # The audited repository (owner/name, the checkout's origin, validated by
    # coherence_answer): a mature lane's artifact URLs resolve against it
    # (epic_step.url_paths, pre-PR r11).
    f["repository"] = c["fact.repository"]
    f["coherence"] = {"clean": first == "clean",
                      "unregistered": [x for x in c["fact.unregistered"].split(",") if x and x != "none"],
                      "unresolved": [x for x in c["fact.unresolved"].split(",") if x and x != "none"]}
    _, mode = script("register-kind.sh", "mode", epic)
    m = kv(mode, "register-kind.sh mode answer for %s" % epic)
    faults = (m.get("faults") or "").split(",")
    if m.get("mode") not in ("sprint", "waterfall") or not re.fullmatch(r"[1-9][0-9]*", m.get("concurrency") or "") \
            or not m.get("faults") or (faults != ["none"] and not all(FAULT.fullmatch(x) and lr.ts(x.rsplit("@", 1)[1])
                                                                      for x in faults)) \
            or any("=" not in l for l in mode.splitlines() if l.strip()):
        raise Exit(2, "epic-step: an unreadable register-kind.sh mode answer for %s: %r" % (epic, mode[:200]))
    # KPR-1034: held= and order= (canonical ids, or none), each exactly once:
    # an answer without one, or one that does not read, is a failed read
    # (exit 2), never an empty hold.
    lists = {}
    for key in ("held", "order"):
        v = m.get(key)
        if v is None or (v != "none" and not re.fullmatch(r"%s(?:,%s)*" % (TID, TID), v)):
            raise Exit(2, "epic-step: an unreadable register-kind.sh mode answer for %s: %s=%r"
                       % (epic, key, "<absent>" if v is None else v[:200]))
        lists[key] = [] if v == "none" else v.split(",")
    f["mode"] = {"mode": m["mode"], "concurrency": int(m["concurrency"]),
                 "faults": [x for x in m["faults"].split(",") if x and x != "none"],
                 "held": lists["held"], "order": lists["order"]}
    _, cap = script("register-kind.sh", "capacity", epic)
    f["capacity"] = capacity_rows(epic, cap)
    ids = {c["id"] for c in children}
    f["edges"] = {c["id"]: [b for b, _ in c["relations"] if b in ids] for c in children}
    now = datetime.now(timezone.utc)
    driver = {}  # the epic's driver claims, read once (liveness's tier 1)
    out_children = []
    for c in children:
        ch = {"id": c["id"], "state": c["state"], "labels": c["labels"], "nodes": [], "at_ceiling": False,
              "open_blockers": [b for b, st in c["relations"] if st not in es.DONE_STATES], "changed_paths": None}
        if c["state"] in es.DONE_STATES or "landed-in-parent" in c["labels"]:
            out_children.append(ch)
            continue
        ch["nodes"] = c["comments"] if c["comments"] is not None else comment_nodes(c["id"])
        rec = es.child_records(ch["nodes"])
        claims = rec["claims"]
        if claims and claims[-1]["open"] and claims[-1]["run"] != opts["run"]:
            f["alive"][claims[-1]["id"]] = liveness(epic, c, ch["nodes"], opts["run"], now, driver)
        lane = rec["lane_claims"]
        if lane and lane[-1]["open"] and lane[-1]["run"] != opts["run"] and lane[-1] is not claims[-1]:
            f["alive"][lane[-1]["id"]] = True  # not the newest claim: never read as a crash
        # The retry ceiling over the gathered comments (lane_records.attempts_of,
        # claim.sh attempts' own reading); the history (the blocked label's
        # removals, which can only lower the streak) is read only at the ceiling.
        ch["at_ceiling"] = at_ceiling(c["id"], ch["nodes"], opts["ceiling"])
        cls = es.classify(dict(ch, capacity_parked=False), opts["run"], now, opts["park"], f["alive"])
        # A resume (either lane kind) or a reservation with no brief surface is
        # rebuilt from its changed paths (§ 5; epic_step.lane_surface's table).
        kind = {"resumable-deliver": "deliver", "resumable-mature": "mature"}.get(cls["class"])
        if cls["class"] == "park-incomplete":
            kind = "mature" if cls["claim"]["action"] == "mature-ticket" else "deliver"
        if kind and es.brief_surface(ch["nodes"], kind, now) is None:
            ch["changed_paths"] = changed_paths(opts["repo"], epic, c["id"])
        out_children.append(ch)
    f["children"] = out_children
    return f


def decide(epic, f, guard):
    """The decision loop: dormancy and each named candidate's confirmation are
    read only when the pure decision asks for them."""
    while True:
        try:
            return es.render_select(es.select_of(f), guard)
        except es.Need as e:
            if e.args[0] == "dormant":
                # exit 0 dormant, 1 active (the documented negative fact),
                # each printing its own word; anything else is a failed read
                rc, out = script("successor.sh", "dormant", epic, ok=(0, 1))
                m = DORMANCY.fullmatch(out.strip())
                if not m or m.group(1) != ("dormant" if rc == 0 else "active") or m.group(2) != epic:
                    raise Exit(2, "epic-step: an unreadable successor.sh dormant answer for %s: %r" % (epic, out.strip()))
                f["dormant"] = "dormant" if rc == 0 else "active"
            else:
                _, t, form = e.args
                flags = {"plain": [], "mature": ["--lane", "mature"], "scope": ["--scope", "no-new-canon"]}[form]
                # exit 0 eligible, 1 a refusal with its reasons (the documented
                # negative fact); an exit 1 naming no reason is a failed read
                rc, out = script("dispatch-eligible.sh", t, *flags, ok=(0, 1))
                reasons = [l for l in out.splitlines() if l.strip()]
                if rc == 1 and not reasons:
                    raise Exit(2, "epic-step: dispatch-eligible.sh refused %s naming no reason" % t)
                # exit 0: its one `eligible: <ticket>` line (scope only for
                # --scope); exit 1: only its own reason lines
                # Pre-PR r20: the line exactly (its final newline aside), never
                # stripped: `eligible: KPR-2 ` relays no identifier.
                m = ELIGIBLE.fullmatch(out[:-1] if out.endswith("\n") else out) if rc == 0 else None
                if (rc == 0 and not (m and m.group(1) == t and (not m.group(2) or form == "scope"))) \
                        or (rc == 1 and not all(REFUSAL.fullmatch(r) for r in reasons)):
                    raise Exit(2, "epic-step: an unreadable dispatch-eligible.sh answer for %s (exit %d): %r"
                               % (t, rc, out.strip()[:200]))
                f["confirm"]["%s:%s" % (t, form)] = (rc == 0, reasons if rc else [])


HISTORY = """query($id: String!, $after: String) { issue(id: $id) {
  history(first: 50, after: $after) { pageInfo { hasNextPage endCursor }
    nodes { id createdAt addedLabels { name } removedLabels { name } } } } }"""


def history_labels(e, k):
    """One history event's added or removed labels (pre-PR r5): the field
    must be present; GraphQL's null is the schema's "no label changed on this
    side" (an empty list); a list must hold only named labels. An omitted
    field or a malformed element is a partial read (AssertionError: exit 2),
    never an empty list."""
    if k not in e:
        raise AssertionError("history event %s without %s" % (e.get("id"), k))
    v = e[k]
    if v is None:
        return []
    assert isinstance(v, list) and all(isinstance(l, dict) and isinstance(l.get("name"), str) and l["name"] for l in v)
    return v


def read_history(ticket):
    """The issue history's label events, paged; a page without its pagination
    facts is a partial read."""
    after, out, seen = None, [], set()
    for _ in range(200):
        d = gql(HISTORY, {"id": ticket, "after": after})
        try:
            lr.machine(d, "the history page")  # the whole page (pre-PR r16; the one read gate's rule since r17)
            h = d["issue"]["history"]
            info, nodes = h["pageInfo"], h["nodes"]
            more = info["hasNextPage"]
            assert isinstance(more, bool) and isinstance(nodes, list)
            for e in nodes:
                assert isinstance(e, dict) and isinstance(e.get("id"), str) and e["id"] \
                    and lr.ts(e.get("createdAt")) is not None
                out.append({"id": e["id"], "createdAt": e["createdAt"], "addedLabels": history_labels(e, "addedLabels"),
                            "removedLabels": history_labels(e, "removedLabels")})
        except (KeyError, TypeError, AssertionError, ValueError):
            raise Exit(2, "epic-step: an incomplete history page on %s; refusing a partial read" % ticket)
        if not more:
            return out
        after = info.get("endCursor")
        if not after or after in seen:
            raise Exit(2, "epic-step: an invalid history cursor on %s" % ticket)
        seen.add(after)
    raise Exit(2, "epic-step: runaway history paging on %s" % ticket)


ADOPT_USAGE = ("usage: epic-step.sh adopt <ticket> --lane deliver|mature --run <run> "
               "[--session <id> | --window-start <ts>]")


def adopt(argv):
    """§ 8 adopt: the lane's whole trail on the ticket, read; the pure test
    decides. A failed or partial read of the comments, or (mature) of the
    history, is exit 2, never own."""
    if not argv or argv[0].startswith("-"):
        raise Exit(2, ADOPT_USAGE)
    ticket, rest = argv[0], argv[1:]
    o = {}
    i = 0
    while i < len(rest):
        if rest[i] not in ("--lane", "--run", "--session", "--window-start") or i + 1 >= len(rest):
            raise Exit(2, ADOPT_USAGE)
        o[rest[i]] = rest[i + 1]
        i += 2
    # Pre-PR r31 (finding 2's class): the run and session are ids by the one
    # id rule (ids_ok), never a non-empty check.
    if o.get("--lane") not in es.LANE_SKILL or not ids_ok(o, "--run", "--session") \
            or ("--session" in o and "--window-start" in o):
        raise Exit(2, ADOPT_USAGE)
    _, kind = script("epic-tree.sh", "kind", ticket)
    if kind.strip() not in ("ticket", "flat-epic", "root", "sub-epic"):
        raise Exit(2, "epic-step: adopt: unreadable kind %r for %s" % (kind.strip(), ticket))
    if kind.strip() != "ticket":
        raise Exit(1, "epic-step: adopt: %s is not a ticket (%s)" % (ticket, kind.strip()))
    window = o.get("--window-start")
    if "--session" in o:
        # exit 0 a window start, 3 none found (the documented negative fact:
        # adopted); a garbled start is a failed read, never an unknown window
        rc, out = script("context-size.sh", "--window-start", o["--session"], ok=(0, 3))
        window = out.strip() if rc == 0 else None
        if rc == 0 and lr.ts(window) is None:
            raise Exit(2, "epic-step: adopt: an unreadable context-size.sh window start %r" % window)
    nodes = comment_nodes(ticket)
    history = read_history(ticket) if o["--lane"] == "mature" else []
    answer, reasons, trail = es.adopt_of(nodes, history, o["--lane"], o["--run"], window)
    lines = ["adopt=%s" % answer] + ["reason=%s" % r for r in reasons]
    lines.append("window-start=%s" % (window or "-"))
    lines.append("trail=%s" % (",".join("%s:%s:%s" % (k, rid, r or "-") for k, rid, _, r in trail) or "-"))
    return "\n".join(lines)


def ids_ok(o, required, optional=None):
    """Pre-PR r31 (finding 2's class): <o>'s <required> value, and its
    <optional> one when given, each one id by the one id rule
    (lane_records.well_formed_id): an empty, padded or whitespace id, or one
    holding a control or format character, is a usage error, never a
    truthiness check that passes it on as evidence."""
    return lr.well_formed_id(o.get(required, "")) and (optional is None or optional not in o
                                                       or lr.well_formed_id(o[optional]))


MERGE_USAGE = ("usage: epic-step.sh merge <ticket> --repo <epic worktree> --pr <url> --run <run> "
               "[--context <sha256>] [--manual] [--routed <entry-id>]")
PR_URL = cov.PR_URL
# ASCII digits only (pre-PR r16, class H): `\d` also matches every script's
# decimal digits, so `KPR-` + U+0661 read as a ticket id that names no child
# (a --park-incomplete reservation that binds nothing). An argument's ticket id
# only (typed in any ASCII case, read upper-cased); an identifier a Linear
# answer or an owning script relays is lane_records.TRACKER_ID's (pre-PR r20).
ISSUE_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*-[0-9]+")
OID = gr.OID
RECEIPT_CACHE = gr.RECEIPT_CACHE


def gh_env():
    """gh's environment for a URL-bound read: GH_REPO can never redirect it."""
    return {k: v for k, v in os.environ.items() if k != "GH_REPO"}


# KPR-799 § 9: the git readers live in git_reads.py, shared with
# deliver-step.sh, pickup-child.sh and `widen`. These names are this module's
# entry to them: each runs git through this module's run_bytes and git (so a
# caller that routes either routes every reader), its failures naming
# `epic-step: merge`.
class _Reads(gr.Reader):
    def run(self, cmd):
        return run_bytes(cmd)

    def git(self, repo, *args, whole=False):
        return git(repo, *args, whole=whole)


_READS = _Reads("epic-step: merge")
# KPR-800 § 8: the shared coverage evaluation (child_coverage) takes its
# readers from its caller: this module, its names looked up at each call, so
# a test's patch of git, git_oid, comment_nodes, ... reaches every read.
READERS = sys.modules[__name__]


def git(repo, *args, whole=False):
    return gr.Reader.git(_READS, repo, *args, whole=whole)


def git_read(repo, what, *args, whole=False):
    return _READS.read(repo, what, *args, whole=whole)


def git_oid(repo, what, *args):
    return _READS.oid(repo, what, *args)


def git_has(repo, what, ref):
    return _READS.has(repo, what, ref)


def git_test(repo, what, *args):
    return _READS.test(repo, what, *args)


def own_holds(rows, epic):
    """The root's hold rows [key, scope] that hold <epic>: every `tree` hold and
    its own `dependent:<epic>`. Ticket ids compare canonical (pre-PR r7): a
    hold's Scope reads `dependent:kpr-5` as well as `dependent:KPR-5`."""
    return [r for r in rows if r[1] == "tree" or r[1].upper() == "DEPENDENT:%s" % epic.upper()]


def capacity_rows(epic, cap):
    """register-kind.sh capacity's answer, by its grammar: `park=` lines
    (each field a word or -), then exactly one `newest-gate=` line, last."""
    lines = [l for l in cap.splitlines() if l.strip()]
    if not lines or not re.fullmatch(r"newest-gate=\S+", lines[-1]):
        raise Exit(2, "epic-step: an unreadable register-kind.sh capacity answer for %s (no final newest-gate)" % epic)
    rows = []
    for l in lines[:-1]:
        m = CAPACITY_LINE.fullmatch(l)
        # Pre-PR r31 (finding 2's class): the child, run and entry ids by the
        # one id rule (lane_records.well_formed_id), never a bare \S+ that
        # passes a control or format character on as a capacity key.
        if not m or not all(lr.well_formed_id(m.group(g)) for g in (3, 4, 5)):
            raise Exit(2, "epic-step: an unreadable register-kind.sh capacity line for %s: %r" % (epic, l))
        rows.append({"child": m.group(3), "run": m.group(4)})
    return rows


def coherence_answer(out, merge=False):
    """tree-step.sh coherence's answer, validated by its grammar: a garbled
    answer is a failed read, never an unclean audit or an unset label. The
    queue is `none` or merge SHAs, the unresolved list `none` or SHAs (or -
    for an entry without one), and the audit word agrees with both (clean is
    exactly an empty queue and nothing unresolved)."""
    first = out.split("\n", 1)[0].strip()
    # Pre-PR r30: each fact once (kv); only the merge gate's `reason=` lines
    # repeat, one per refused precondition.
    c = kv(out, "tree-step.sh coherence answer", ("reason",) if merge else ())

    def items(k, extra=()):
        v = c.get(k)
        if v is None:
            return None
        xs = v.split(",")
        if xs == ["none"]:
            return []
        return xs if all(SHA_ITEM.fullmatch(x) or x in extra for x in xs) else None

    unreg, unres = items("fact.unregistered"), items("fact.unresolved", ("-",))
    audit = c.get("fact.audit") if merge else first
    ok = first in (("armed", "refused") if merge else ("clean", "unclean")) \
        and c.get("fact.label") in ("yes", "no") and re.fullmatch(r"[^/\s]+/[^/\s]+", c.get("fact.repository") or "") \
        and lr.well_formed_id(c["fact.repository"]) \
        and c.get("fact.branch") in ("local", "published") and re.fullmatch(r"[0-9]+", c.get("fact.merged") or "") \
        and unreg is not None and unres is not None and audit in ("clean", "unclean") \
        and (audit == "clean") == (not unreg and not unres)
    if not ok:
        raise Exit(2, "epic-step: an unreadable tree-step.sh coherence answer: %r" % out[:200])
    return first, c


def merge(argv):
    """§ 8 merge: the close-out's next step, read-only."""
    if not argv or argv[0].startswith("-"):
        raise Exit(2, MERGE_USAGE)
    ticket, rest = argv[0], argv[1:]
    o, manual, i = {}, False, 0
    while i < len(rest):
        if rest[i] == "--manual":
            manual, i = True, i + 1
            continue
        if rest[i] not in ("--repo", "--pr", "--run", "--context", "--routed") or i + 1 >= len(rest):
            raise Exit(2, MERGE_USAGE)
        o[rest[i]] = rest[i + 1]
        i += 2
    # Pre-PR r31 (finding 2's class): --run and --routed by the one id rule
    # (ids_ok): --routed decides `route` against the registration's entry.
    if not all(o.get(k) for k in ("--repo", "--pr")) or not ids_ok(o, "--run", "--routed"):
        raise Exit(2, MERGE_USAGE)
    m = PR_URL.match(o["--pr"])
    if not m:
        raise Exit(2, "epic-step: merge: --pr must be a pull-request URL")
    number = m.group(3)
    if "--context" in o and not re.fullmatch(r"[0-9a-f]{64}", o["--context"]):
        raise Exit(2, "epic-step: merge: --context must be a sha256 (64 lowercase hex)")
    repo = o["--repo"]
    # KPR-800 § 8: the identity reads and the PR's binding are the shared
    # evaluation's (child_coverage), over this module's readers.
    # KPR-800 pre-PR r4: KPR-797's reads, byte-identical (merge_legacy).
    branch, epic = cov.epic_of_repo(READERS, repo, "epic-step: merge", merge_legacy=True)
    cov.ticket_under(READERS, ticket, epic, "epic-step: merge", merge_legacy=True)
    audit, pr = cov.bind_pr(READERS, epic, branch, repo, o["--pr"], number, "epic-step: merge",
                            merge_legacy=True)  # KPR-800 pre-PR r3: KPR-797's order, byte-identical
    head_ref, head_oid, base_ref, state = pr["head_ref"], pr["head_oid"], pr["base_ref"], pr["state"]
    facts = {"context": o.get("--context"), "routed": o.get("--routed")}
    lines = ["fact.pr-head=%s" % head_oid]
    # The phase, from verify-merge.sh first (Rec 2), by the audited URL. Its
    # exit 1 (not merged) is a negative fact only beside an OPEN PR; its
    # exit 2, or any other, is a failed read.
    rc, vout, verr = run(["bash", os.path.join(HERE, "verify-merge.sh"), o["--pr"], base_ref, repo], env=gh_env())
    if rc == 0:
        sha = vout.strip()  # its one stdout line: the merge commit SHA
        if not re.fullmatch(r"[0-9a-f]{7,40}", sha):
            raise Exit(2, "epic-step: merge: an unreadable verify-merge.sh answer: %r" % vout.strip()[:200])
        facts["merged"] = True
        lines.append("fact.merge-sha=%s" % sha)
        post_merge(epic, ticket, head_ref, repo, o["--pr"], sha, facts, lines)
    elif rc == 1 and state == "OPEN":
        facts["merged"] = False
        pre_merge(epic, ticket, branch, head_ref, head_oid, repo, manual, facts, lines, audit)
    else:
        sys.stderr.write(verr)
        raise Exit(2, "epic-step: merge: %s is %s and its merge is not verified (verify-merge.sh exit %d)"
                   % (o["--pr"], state, rc))
    step = es.merge_of(facts)
    return "\n".join(["step=%s" % step, "fact.phase=%s" % ("post-merge" if facts["merged"] else "pre-merge"),
                      "fact.epic=%s" % epic, "fact.pr=%s" % o["--pr"], "fact.child-ref=%s" % head_ref] + lines)


def post_merge(epic, ticket, head_ref, repo, url, sha, facts, lines):
    """The post-merge facts. Registration is the coherence audit's own reading
    (tree-step.sh coherence --sha), never a second register reader."""
    _, reg = script("tree-step.sh", "coherence", epic, "--repo", repo, "--sha", sha)
    _, r = coherence_answer(reg)  # each fact once (pre-PR r30), the registration's two included
    # The entry is one id (pre-PR r31, finding 2: lane_records.ident, its
    # spelling kept exactly), or `-` beside registered=no: a truthiness check
    # read `fact.entry=   ` or `fact.entry=e 9` as an entry, and a matching
    # --routed answered step=done.
    entry = r.get("fact.entry")
    if r.get("fact.registered") not in ("yes", "no") or entry is None \
            or (r["fact.registered"] == "yes") != (entry != "-") or not (entry == "-" or lr.well_formed_id(entry)):
        raise Exit(2, "epic-step: merge: an unreadable registration answer for %s: %r" % (sha, reg[:200]))
    facts["registered"] = r["fact.registered"] == "yes"
    facts["entry"] = r["fact.entry"] if facts["registered"] else None
    lines.append("fact.entry=%s" % (facts["entry"] or "-"))
    # Read whole by git's grammar (lane_records.ls_remote, pre-PR r28): with
    # --exit-code, exit 2 is "no such branch" and exit 0 answers its rows,
    # each LF-terminated `<oid> TAB <full ref>` with every member present and
    # the ref a name git can hold (r24: LF-framed, a ref holding NEL or
    # U+2028 kept whole; r27: torn rows refused). An empty answer at exit 0,
    # a row missing its oid or a malformed ref (r28, finding 3: a row naming
    # `child.lock` read as "child gone", the probe answered done) is a
    # failed read, never a branch gone.
    rc, remote = git(repo, "ls-remote", "--exit-code", "--heads", "origin", "refs/heads/%s" % head_ref, whole=True)
    try:
        refs = lr.ls_remote(remote, rc)
    except ValueError as e:
        raise Exit(2, "epic-step: merge: an unreadable ls-remote answer for %s: %s" % (head_ref, e))
    on_origin = any(x[1] == "refs/heads/%s" % head_ref for x in refs)
    local = git_has(repo, "the local %s" % head_ref, "refs/heads/%s" % head_ref)
    facts["branch_present"] = on_origin or local
    wt = worktree_of(repo, head_ref)
    facts["worktree_present"] = wt is not None
    lines += ["fact.branch=%s" % ("present" if facts["branch_present"] else "gone"),
              "fact.worktree=%s" % (wt or "gone")]
    if wt:
        # The worktree's cleanliness now, never a pre-merge reading (pre-PR
        # r2): a crash can leave new edits or files behind. `cleanup` still
        # names cleanup-branch.sh, which re-reads it at the moment of its
        # forced removal and refuses a dirty worktree; these facts say why.
        dirty = dirty_paths(wt)
        lines.append("fact.worktree-clean=%s" % ("no" if dirty else "yes"))
        if dirty:
            lines.append("fact.dirty=%s" % ",".join(dirty[:20]))
    d = gql('query($id: String!) { issue(id: $id) { state { type } } }', {"id": ticket})
    try:
        st = d["issue"]["state"]["type"]  # a closed vocabulary: no spelling with U+FFFD reads
        assert st in STATE_TYPES
    except (KeyError, TypeError, AssertionError):
        raise Exit(2, "epic-step: merge: cannot read %s's state" % ticket)
    facts["child_done"] = st == "completed"
    facts["done_comment"] = es.done_comment_of(comment_nodes(ticket), sha, url)
    # `record`'s two writes, in order (pre-PR r5): the done comment first,
    # then the child done, so a crash between them leaves the child open and
    # this step still `record` (never a done child selection reads as
    # finished without its evidence). `posted` once done_comment_of reads it;
    # until then, the line to post as is.
    lines.append("fact.child=%s" % ("done" if facts["child_done"] else "open"))
    lines.append("fact.done-comment=%s" % ("posted" if facts["done_comment"] else "Merge SHA: %s · PR: %s" % (sha, url)))


def worktree_of(repo, head_ref):
    """The worktree registered on refs/heads/<head_ref>, or None: the shared
    reader's (git_reads.Reader.worktree_of, KPR-799 § 9)."""
    return _READS.worktree_of(repo, head_ref)


def dirty_paths(wt):
    """The child worktree's changes by KPR-797's dirty rule: the shared
    reader's (git_reads.Reader.dirty_paths, KPR-799 § 9)."""
    return _READS.dirty_paths(wt)


def pre_merge(epic, ticket, branch, head_ref, head_oid, repo, manual, facts, lines, out):
    """The pre-merge facts, each read only once every earlier step holds
    (<out>: tree-step.sh coherence's answer, read once). The child identity is
    the PR's own head (headRefOid): the audited child branch must be at it, so
    coverage is never checked for a head other than the one that merges."""
    c = coherence_answer(out, merge=True)[1]  # each fact once (pre-PR r30): the answer merge read
    facts["clean"] = c.get("fact.audit") == "clean"
    repository = c["fact.repository"]
    label = c.get("fact.label") == "yes"
    if not facts["clean"]:
        return
    epic_head, branch_head = cov.origin_heads(READERS, repo, branch, head_ref, "epic-step: merge")
    cov.pr_head(head_oid, branch_head, head_ref, "epic-step: merge")
    child_head = head_oid
    lines += ["fact.epic-head=%s" % epic_head, "fact.child-head=%s" % child_head]
    facts["current"] = cov.contains(READERS, repo, head_ref, epic_head, child_head)
    wt = worktree_of(repo, head_ref)
    clean = False
    dirty = []
    if wt:
        dirty = dirty_paths(wt)
        clean = not dirty and git_oid(wt, "%s's HEAD" % wt, "rev-parse", "--verify", "HEAD") == child_head
    facts["worktree_clean"] = clean
    lines += ["fact.current=%s" % ("yes" if facts["current"] else "no"), "fact.worktree=%s" % (wt or "missing"),
              "fact.worktree-clean=%s" % ("yes" if clean else "no")]
    if dirty:
        lines.append("fact.dirty=%s" % ",".join(dirty[:20]))
    if not (facts["current"] and clean) or not facts.get("context"):
        return
    # Coverage: child-review-gate.py check, once, against the receipt the lane
    # recorded, with the current state from the live repo, steps 1-2's proven
    # conditions and the caller's --context (never the receipt's own hash).
    # The locator is the newest # Child PR Ready's, only when that record
    # names this PR's child branch, and only a relative path that stays inside
    # the child worktree; anything else is a missing locator (renew).
    receipt = cov.contained(wt, cov.locate(READERS, ticket, head_ref), merge_legacy=True)  # KPR-797's isfile rule
    lines.append("fact.receipt=%s" % (receipt or "-"))
    facts["coverage"] = False
    if receipt:
        # Pre-PR r18 (finding 1): the receipt is read once, its bytes through
        # the one read gate, and child-review-gate.py check reads those same
        # bytes (a copy), never the file again. A receipt that fails the gate
        # is the receipt's failure: renew (§ 8 step 3: any failure renews),
        # with no check run; the gate's failure once fell through to the
        # check over the ungated file, which accepted an escaped lone
        # surrogate in executor.model and answered merge. An I/O error is a
        # failed read (exit 2), never a renewal.
        raw = cov.read_receipt(receipt, "epic-step: merge")
        try:
            rec = cov.gate_receipt(raw)
        except ValueError as e:
            sys.stderr.write("epic-step: merge: the receipt %s does not read (%s); renew\n" % (receipt, e))
            lines.append("fact.check=the receipt does not read")
            return
        manual_mode = cov.manual_check(rec, manual)
        ok, why = cov.check(READERS, raw, cov.identity_of(repository, head_ref, child_head, branch, epic_head,
                                                          facts["context"]), manual_mode, "epic-step: merge",
                           merge_legacy=True)  # § 8 step 3: any failure renews (KPR-797, byte-identical)
        facts["coverage"] = ok
        lines.append("fact.check-mode=%s" % ("manual-operator-choice" if manual_mode else "frontier"))
        lines.append("fact.check=%s" % ("current" if ok else why))
    if facts["coverage"]:
        facts["label"] = label


USAGE = ("usage: epic-step.sh select <epic> --run <run> --repo <epic worktree> [--park-incomplete <t,...>] "
         "[--surface <t>=<globs>]... [--ceiling <n>] [--guard]")


def parse(argv):
    if not argv or argv[0].startswith("-"):
        raise Exit(2, USAGE)
    epic, rest = argv[0], argv[1:]
    opts = {"run": None, "repo": None, "park": [], "surfaces": {}, "ceiling": 3, "guard": False}
    i = 0
    while i < len(rest):
        a = rest[i]
        if a == "--guard":
            opts["guard"] = True
            i += 1
            continue
        if i + 1 >= len(rest):
            raise Exit(2, USAGE)
        v = rest[i + 1]
        if a == "--run":
            opts["run"] = v
        elif a == "--repo":
            opts["repo"] = v
        elif a == "--park-incomplete":
            # Canonical ticket ids (pre-PR r7); a name that is not a ticket id
            # is a usage error (pre-PR r11), never a reservation that binds no
            # child.
            ts = [t.strip() for t in v.split(",") if t.strip()]
            if not all(ISSUE_ID.fullmatch(t) for t in ts):
                raise Exit(2, "epic-step: --park-incomplete names a ticket that is not a ticket id: %r" % v)
            opts["park"] = [t.upper() for t in ts]
        elif a == "--surface":
            t, _, g = v.partition("=")
            t = t.strip()
            if not t or not g:
                raise Exit(2, USAGE)
            if not ISSUE_ID.fullmatch(t):
                raise Exit(2, "epic-step: --surface names a ticket that is not a ticket id: %r" % v)
            opts["surfaces"].setdefault(t.upper(), []).extend(x for x in re.split(r"[,\s]+", g) if x)
        elif a == "--ceiling":
            if not re.fullmatch(r"[1-9][0-9]{0,2}", v):
                raise Exit(2, "epic-step: --ceiling <positive integer>")
            opts["ceiling"] = int(v)
        else:
            raise Exit(2, USAGE)
        i += 2
    if not lr.well_formed_id(opts["run"] or "") or not opts["repo"]:  # pre-PR r31: the one id rule
        raise Exit(2, USAGE)
    return epic, opts


WIDEN_USAGE = ("usage: epic-step.sh widen <ticket> --run <run> --repo <epic worktree> --branch <child branch> "
               "[--park-incomplete <t,...>] [--surface <t>=<globs>]... [--ceiling <n>]")


def widen(argv):
    """KPR-799 § 6 widen: select's gather (the same code), the lane's own
    changed paths at both tips of --branch and every other active lane's by
    its ticket (git_reads, both rename sides), then epic_step.widen_of.
    Read-only. The epic is resolved as merge resolves it: the epic
    worktree's branch, and the ticket's epic-of must name it (else exit 1)."""
    if not argv or argv[0].startswith("-") or not ISSUE_ID.fullmatch(argv[0]):
        raise Exit(2, WIDEN_USAGE)
    ticket, rest, branch, keep, i = argv[0].upper(), argv[1:], None, [], 0
    while i < len(rest):
        if rest[i] == "--guard":
            raise Exit(2, WIDEN_USAGE)
        if rest[i] == "--branch":
            if i + 1 >= len(rest) or branch is not None:
                raise Exit(2, WIDEN_USAGE)
            branch, i = rest[i + 1], i + 2
            continue
        keep.append(rest[i])
        i += 1
    if branch is None or not lr.is_ref_name("refs/heads/" + branch, full=True):
        raise Exit(2, WIDEN_USAGE)
    _, opts = parse([ticket] + keep)
    repo = opts["repo"]
    # merge's own rule (child_coverage), unchanged: KPR-797's reads (merge_legacy, KPR-800 pre-PR r4)
    _, epic = cov.epic_of_repo(READERS, repo, "epic-step: widen", merge_legacy=True)
    cov.ticket_under(READERS, ticket, epic, "epic-step: widen", merge_legacy=True)
    f = gather(epic, opts)
    if f["epic"]["kind"] == "root":
        raise Exit(1, "epic-step: widen: %s is a root epic: its lanes are its sub-epics'" % epic)
    f["ticket"] = ticket
    now = datetime.now(timezone.utc)
    children = es.classified(f, now)
    try:
        es.own_lane(children, ticket, opts["run"])  # an active deliver lane of the run, before any git read
    except es.NotActive as e:
        raise Exit(1, "epic-step: widen: %s" % e)
    own = changed_paths(repo, epic, ticket, branch)
    if own is None:
        raise Exit(2, "epic-step: widen: %s's changed paths do not read" % branch)
    f["own_paths"] = own
    f["changed"] = {ch["id"]: changed_paths(repo, epic, ch["id"]) for ch, c in children
                    if c["class"] == "active" and ch["id"] != ticket}
    f["now"] = now.isoformat()
    return es.render_widen(es.widen_of(f))


# --- epic-pr (KPR-801 § 1): the attempt state machine's gather -------------------

EPIC_PR_USAGE = ("usage: epic-step.sh epic-pr <epic> --repo <epic or root worktree> --run <run> [--main <branch>] "
                 "[--swept <sha>] [--reviewed <sha>] [--makeup-clean <sha> --makeup-keys <keys> --makeup-evidence <line>] "
                 "[--regressed <sha>] [--record-file <path>]")
EPIC_PR_FLAGS = ("--repo", "--run", "--main", "--swept", "--reviewed", "--makeup-clean", "--makeup-keys",
                 "--makeup-evidence", "--regressed", "--record-file")
PR_WINDOW = 50
RK = es.rk


def flag_values(argv, valued, usage):
    """<argv>'s valued flags, each once with a value; anything else is a usage
    error (exit 2)."""
    o, i = {}, 0
    while i < len(argv):
        a = argv[i]
        if a in valued and a not in o and i + 1 < len(argv):
            o[a], i = argv[i + 1], i + 2
        else:
            raise Exit(2, usage)
    return o


def dormancy(epic):
    """successor.sh dormant, by its exact grammar: exit 0 dormant, 1 active
    (the documented negative fact); (dormant?, resumption createdAt|None)."""
    rc, out = script("successor.sh", "dormant", epic, ok=(0, 1))
    # KPR-801 final r1: the framing read exactly, never normalized: one line
    # ending in one LF (the producer's print), so a trailing space, a blank
    # line or a missing LF is a failed read (exit 2), not an answer.
    m = DORMANCY.fullmatch(out[:-1]) if out.endswith("\n") else None
    if not m or m.group(1) != ("dormant" if rc == 0 else "active") or m.group(2) != epic:
        raise Exit(2, "epic-step: an unreadable successor.sh dormant answer for %s: %r" % (epic, out))
    # Both times by its header (`<createdAt|none>`; pre-PR r4 self-audit: the
    # readiness too, never any token).
    res = m.group(4)
    if any(v != "none" and lr.ts(v) is None for v in (m.group(3), res)):
        raise Exit(2, "epic-step: an unreadable successor.sh dormant time for %s: %r" % (epic, out))
    return rc == 0, (None if res == "none" else res)


def audited_repo(repo):
    """HOST/OWNER/NAME of the checkout <repo>'s origin: tree-step.sh's own
    audited binding (origin_binding.gh_repo: `git remote get-url origin`, an
    SSH alias resolved, *.github.com read as github.com; one host reader,
    which test-origin-host-parity.sh holds to hook-gate2-guard.sh's).
    KPR-801 pre-PR r1 (finding 5): a list read naming only OWNER/NAME is
    resolved by gh against GH_HOST, so a session whose GH_HOST names another
    authenticated host read that host's same-named repository. A checkout
    with no GitHub origin is a failed read (exit 2)."""
    try:
        return ob.gh_repo(repo)
    except ob.Unbound as e:
        raise Exit(2, "epic-step: %s" % e)


def bound_repository(repo, audited_name):
    """audited_repo(<repo>), which must name the OWNER/NAME tree-step.sh
    coherence audited (its fact.repository): one checkout, one repository."""
    bound = audited_repo(repo)
    if bound.split("/", 1)[1].lower() != (audited_name or "").lower():
        raise Exit(2, "epic-step: %s's origin %s is not the audited repository %s" % (repo, bound, audited_name))
    return bound


def bound_pr_url(url, bound):
    """Whether a PR URL a list read answered names the audited repository
    <bound> (HOST/OWNER/NAME): origin_binding's comparison."""
    return ob.bound_pr_url(url, bound, PR_URL)


# gh's MergeableState (GraphQL PullRequest.mergeable): the three answers it reports.
MERGEABLE = ("MERGEABLE", "CONFLICTING", "UNKNOWN")


def epic_prs(repository, epic, main_branch):
    """§ 9's epic-PR read: every PR whose head is epic/<id lowercased> and whose
    base is <main> on the audited repository <repository> (HOST/OWNER/NAME,
    audited_repo), with its state, head, times and mergeability; a full
    window, a PR of another repository, head or base, or a field that does
    not read is a failed read (exit 2), never no PR."""
    head = "epic/" + lr.ascii_lower(epic)
    rc, raw, err = run_bytes(["gh", "pr", "list", "--repo", repository, "--head", head, "--base", main_branch,
                              "--state", "all", "--limit", str(PR_WINDOW), "--json",
                              "url,state,headRefName,baseRefName,headRefOid,createdAt,closedAt,mergeable"],
                             env=gh_env())
    if rc != 0:
        sys.stderr.write(err.decode("utf-8", "replace") if isinstance(err, bytes) else err)
        raise Exit(2, "epic-step: cannot read %s's epic PRs" % epic)
    try:
        rows = lr.gate(raw, "the gh answer")
        assert isinstance(rows, list) and len(rows) < PR_WINDOW
        out = []
        for r in rows:
            assert bound_pr_url(r["url"], repository) and r["state"] in ("OPEN", "CLOSED", "MERGED")
            assert r["headRefName"] == head and r["baseRefName"] == main_branch and OID.fullmatch(r["headRefOid"])
            assert lr.ts(r["createdAt"]) is not None
            assert r["state"] == "OPEN" or lr.ts(r.get("closedAt")) is not None
            # Pre-PR r2 (finding 3): mergeability is one of GitHub's answers,
            # UNKNOWN (still computing) included; a missing or other value is
            # a failed read, never a PR that is not conflicted.
            assert r["mergeable"] in MERGEABLE
            out.append({"url": r["url"], "state": r["state"], "head": r["headRefOid"], "created": r["createdAt"],
                        "closed": r.get("closedAt") or None, "mergeable": r["mergeable"]})
    except (ValueError, KeyError, TypeError, AssertionError):
        raise Exit(2, "epic-step: an unreadable epic PR read for %s" % epic)
    return out


def merge_in_progress(repo):
    return git_has(repo, "MERGE_HEAD", "MERGE_HEAD")


def epic_git(repo, epic, main_branch, shas):
    """§ 1's git facts, after `git fetch origin` (tree-step.sh's reading): the
    branch, HEAD, the dirty rule (KPR-797's, untracked counted, .keepur/ and
    ignored files excepted, a merge in progress included), origin's epic
    branch and its ancestry either way, whether origin's main is in HEAD, the
    merge base, and for each attested SHA whether it is in HEAD's history."""
    rc, _ = git(repo, "fetch", "--quiet", "origin")
    if rc != 0:
        raise Exit(2, "epic-step: git fetch origin failed in %s" % repo)
    rc, ref = git(repo, "symbolic-ref", "-q", "HEAD")
    if rc not in (0, 1):
        raise Exit(2, "epic-step: cannot read %s's branch" % repo)
    branch = ref[len("refs/heads/"):] if rc == 0 and ref.startswith("refs/heads/") else None
    head = git_oid(repo, "HEAD", "rev-parse", "--verify", "HEAD^{commit}")
    g = {"head": head, "dirty": bool(dirty_paths(repo)) or merge_in_progress(repo)}
    oref = "refs/remotes/origin/epic/" + lr.ascii_lower(epic)
    g["origin"] = git_oid(repo, "origin's epic branch", "rev-parse", "--verify", oref + "^{commit}") \
        if git_has(repo, "origin's epic branch", oref) else None
    if g["origin"]:
        g["origin_in_head"] = git_test(repo, "the origin ancestry", "merge-base", "--is-ancestor", g["origin"], head)
        g["head_in_origin"] = git_test(repo, "the origin ancestry", "merge-base", "--is-ancestor", head, g["origin"])
    mref = "refs/remotes/origin/" + main_branch
    if not git_has(repo, "origin's " + main_branch, mref):
        raise Exit(2, "epic-step: origin's %s is not in %s after a fetch" % (main_branch, repo))
    g["main_in_head"] = git_test(repo, "origin's main in HEAD", "merge-base", "--is-ancestor", mref, head)
    g["base"] = git_oid(repo, "the merge base", "merge-base", mref, head)
    g["in_head"] = {}
    for sha in shas:
        if git_test(repo, "an attested commit", "cat-file", "-e", sha + "^{commit}"):
            g["in_head"][sha] = git_test(repo, "an attested commit", "merge-base", "--is-ancestor", sha, head)
        else:
            g["in_head"][sha] = False
    return branch, g


ROOTPR_RULED = re.compile(r"(rootpr:[0-9a-f]{7,40})=(.*\S.*)")


def rootpr_outcome(key, outcome):
    """A ruled rootpr: hold's outcome class (approve or redirect) by
    epic-tree.sh outcome, the one outcome grammar; None outside the set."""
    rc, raw, _ = run_bytes(["bash", os.path.join(HERE, "epic-tree.sh"), "outcome", key, outcome])
    try:
        out = lr.gate_text(raw, "the epic-tree.sh outcome answer")
    except ValueError:
        return None
    return out.strip() if rc == 0 else None


def root_pr_facts(epic, repo, main_branch, head):
    """tree-step.sh root-pr <root> --head <HEAD>, asked on every call: its
    reasons and the facts epic-pr reads (range, landings, cancelled, the
    open make-up keys)."""
    _, out = script("tree-step.sh", "root-pr", epic, "--repo", repo, "--main", main_branch, "--head", head)
    lines = out.splitlines()
    bad = lambda why: Exit(2, "epic-step: an unreadable tree-step.sh root-pr answer for %s (%s): %r"
                           % (epic, why, out[:200]))
    if not lines or lines[0] not in ("ready", "refused"):
        raise bad("its first line")
    c = kv("\n".join(lines[1:]), "tree-step.sh root-pr answer for %s" % epic, ("reason",))
    reasons = c.get("reason") or []
    if (lines[0] == "refused") != bool(reasons) or len(set(reasons)) != len(reasons) or not all(reasons):
        raise bad("its reasons")
    # KPR-801 pre-PR r1 (finding 1): the answer is read whole, by root-pr's
    # own fact list (tree-step.sh's header), never defaulted: a missing or
    # garbled fact is a failed read (exit 2), never an empty make-up set or
    # range=- that lets a later step pass unverified. Only a `shape:` refusal
    # (root-pr's Shape path prints no facts) may omit them; X3 stops on it.
    shaped = any(r.startswith("shape:") for r in reasons)
    names = ("fact.row", "fact.head", "fact.root-head", "fact.delta-range", "fact.landings", "fact.cancelled",
             "fact.makeup-open", "fact.coherence-clean", "fact.rootpr-ruled")
    if shaped and not any(k in c for k in names):
        return {"reasons": reasons, "range": "-", "landings": [], "cancelled": [], "makeup_open": [], "ruled": []}

    def items(k, item):
        v = c.get(k)
        if v is None:
            raise bad("no %s" % k)
        xs = [] if v == "none" else v.split(",")
        if not all(item.fullmatch(x) for x in xs):
            raise bad(k)
        return xs
    if any(k not in c for k in names) or not OID.fullmatch(c["fact.head"]) or c["fact.head"] != head \
            or not OID.fullmatch(c["fact.root-head"]) or c["fact.coherence-clean"] not in ("yes", "no") \
            or not re.fullmatch(r"[0-9]+ \S+ \S+", c["fact.row"]):  # its `<row> <action> <step>` (r4 self-audit)
        raise bad("its facts")
    rng = re.fullmatch(r"([0-9a-f]{7,40}|-)\.\.([0-9a-f]{40})", c["fact.delta-range"])
    if not rng or rng.group(2) != head:
        raise bad("fact.delta-range")
    makeup_open = items("fact.makeup-open", RK.MAKEUP_KEY)
    if ("makeup-open" in reasons) != bool(makeup_open):
        raise bad("makeup-open against its reason")
    if rng.group(1) == "-" and not [r for r in reasons if r != "makeup-open"]:
        raise bad("no landing range on an answer with no other refusal")
    # Pre-PR r2 (finding 2): each `<key>=<outcome>` item is read by the
    # owning grammar, never a narrower one: the key by root-pr's rootpr: key
    # form, the outcome by epic-tree.sh outcome (the one outcome grammar,
    # KPR-796 § 9), so a redirect scope holding `;` (redirect:KPR-21;KPR-22)
    # reads. Items split only where `; ` starts the next rootpr: key.
    ruled = c["fact.rootpr-ruled"]
    ruled = [] if ruled == "none" else re.split(r"; (?=rootpr:[0-9a-f]{7,40}=)", ruled)
    for x in ruled:
        m = ROOTPR_RULED.fullmatch(x)
        if not m or rootpr_outcome(m.group(1), m.group(2)) not in ("approve", "redirect"):
            raise bad("fact.rootpr-ruled")
    return {"reasons": reasons, "range": c["fact.delta-range"],
            "landings": items("fact.landings", re.compile(lr.TRACKER_ID.pattern + r"@[0-9a-f]{7,40}", re.ASCII)),
            "cancelled": items("fact.cancelled", lr.TRACKER_ID), "makeup_open": makeup_open, "ruled": ruled}


def flat_makeup(epic, children):
    """§ 2: a flat epic's obligations (the epic and its direct children, the
    one make-up read, an unreadable obligation exit 2) and its consumed keys
    (its `# Epic PR Make-up` records; a malformed one warns and consumes
    nothing) over the epic's one strict comment read."""
    enodes = comment_nodes(epic)
    obligations = []
    for iss, nodes in [(epic, enodes)] + [(c["id"], c["comments"] if c["comments"] is not None else comment_nodes(c["id"]))
                                          for c in children]:
        try:
            for _, gk in RK.makeup_obligations(nodes):
                k = "%s@%s" % gk
                if k not in obligations:
                    obligations.append(k)
        except RK.Unreadable as e:
            raise Exit(2, "epic-step: %s (on %s)" % (e, iss))
    consumed = RK.epic_makeup_consumed(enodes, epic, lambda w: sys.stderr.write(w + "\n"))
    return {"obligations": obligations, "consumed": consumed}


def epic_pr(argv):
    """epic-step.sh epic-pr: § 1's facts, each through its owning reader, and
    the answer through epic_step.epic_pr_of."""
    if not argv or argv[0].startswith("--"):
        raise Exit(2, EPIC_PR_USAGE)
    epic, o = argv[0], flag_values(argv[1:], EPIC_PR_FLAGS, EPIC_PR_USAGE)
    if not ISSUE_ID.fullmatch(epic) or "--repo" not in o or not ids_ok(o, "--run"):
        raise Exit(2, EPIC_PR_USAGE)
    repo, main_branch = o["--repo"], o.get("--main", "main")
    att = {k: o.get("--" + k.replace("_", "-")) for k in ("swept", "reviewed", "makeup_clean", "makeup_keys",
                                                         "makeup_evidence", "regressed")}
    try:
        es.attestations(att)  # usage errors before any read
    except ValueError as e:
        raise Exit(2, "epic-step: %s" % e)
    rec = o.get("--record-file")
    if rec is not None:
        # Adv 2: the body never lands untracked inside the worktree (the next
        # ask's X4); under its .keepur/ receipt cache it is not dirt.
        top, path = os.path.realpath(repo), os.path.realpath(rec)
        if (path == top or path.startswith(top + os.sep)) and not path.startswith(os.path.join(top, ".keepur") + os.sep):
            raise Exit(2, "epic-step: --record-file must be outside the worktree (or under its .keepur/): %s" % rec)
    f = {"attest": {k: v for k, v in att.items() if v is not None},
         "record_file": rec}
    _, out = script("epic-tree.sh", "kind", epic)
    kind = out.strip()
    if kind not in ("ticket", "flat-epic", "root", "sub-epic"):
        raise Exit(2, "epic-step: unreadable kind %r for %s" % (kind, epic))
    f["epic"] = {"id": epic, "kind": kind}
    if kind in ("ticket", "sub-epic"):
        raise Exit(1, "epic-step: %s is a %s: only a flat epic or a root opens an epic PR" % (epic, kind))
    shas = sorted({v for k, v in f["attest"].items() if k in es.ATTESTATIONS})
    f["branch"], f["git"] = epic_git(repo, epic, main_branch, shas)
    if f["branch"] != "epic/" + lr.ascii_lower(epic):
        raise Exit(1, "epic-step: %s is on %r, not epic/%s" % (repo, f["branch"], lr.ascii_lower(epic)))
    _, co = script("tree-step.sh", "coherence", epic, "--repo", repo)
    first, c = coherence_answer(co)
    f["dormant"], f["resumption"] = dormancy(epic)
    if kind == "flat-epic":
        _, labels = script("epic-tree.sh", "labels", epic)
        f["epic"]["labels"] = label_lines(epic, labels)
        state, children = read_children(epic)
        f["epic"]["state"] = state
        f["children"] = [{"id": ch["id"], "state": ch["state"]} for ch in children]
        f["coherence"] = {"clean": first == "clean",
                          "unregistered": [x for x in c["fact.unregistered"].split(",") if x and x != "none"],
                          "unresolved": [x for x in c["fact.unresolved"].split(",") if x and x != "none"]}
        f["makeup"] = flat_makeup(epic, children)
    else:
        f["root_pr"] = root_pr_facts(epic, repo, main_branch, f["git"]["head"])
    f["prs"] = epic_prs(bound_repository(repo, c["fact.repository"]), epic, main_branch)
    try:
        a = es.epic_pr_of(f)
    except es.Refused as e:
        raise Exit(1, "epic-step: %s" % e)
    except ValueError as e:
        raise Exit(2, "epic-step: %s" % e)
    es.write_record(a, rec)
    return es.render_epic_pr(a)


GRAPH_USAGE = "usage: epic-step.sh graph <epic> --repo <checkout>"


def graph(argv):
    """epic-step.sh graph (KPR-801 § 6): the children page alone (relations
    included; a partial read is exit 2), answered by epic_step.graph_of."""
    if not argv or argv[0].startswith("--"):
        raise Exit(2, GRAPH_USAGE)
    epic, o = argv[0], flag_values(argv[1:], ("--repo",), GRAPH_USAGE)
    if not ISSUE_ID.fullmatch(epic) or "--repo" not in o:
        raise Exit(2, GRAPH_USAGE)
    _, children = read_children(epic)
    return es.render_graph(es.graph_of([{"id": c["id"], "blockers": [b for b, _ in c["relations"]]} for c in children]))


def main(argv):
    try:
        # Strictly decoded (pre-PR r16, class H): sys.argv holds an invalid
        # byte as a lone surrogate, a run id or a pattern of another spelling;
        # and an argument holding U+FFFD (the adapter's spelling of a lone
        # surrogate) is refused too: a run id spelled with one reads this
        # run's own lane as another's.
        argv = lr.gate_args(argv)  # the one read gate (pre-PR r17)
        # Pre-PR r18 (finding 2's class): a run or session id is one token
        # (claim.sh's grammar), or a usage error: `srid-1 ` read every own
        # record as another session's. Pre-PR r31 (finding 2's class): by
        # the one id rule (lane_records.well_formed_id), --routed's entry id
        # too: `[^\s`]+` let a control or format character through, and
        # --routed was read by its presence alone.
        for flag, v in zip(argv, argv[1:]):
            if flag in ("--run", "--session", "--routed") and not lr.well_formed_id(v):
                raise Exit(2, "epic-step: %s must be one id (no whitespace, backtick, control or format character, "
                              "or U+FFFD): %r" % (flag, v))
        if argv[:1] == ["adopt"]:
            print(adopt(argv[1:]))
            return 0
        if argv[:1] == ["merge"]:
            print(merge(argv[1:]))
            return 0
        if argv[:1] == ["widen"]:
            print(widen(argv[1:]))
            return 0
        if argv[:1] == ["graph"]:
            sys.stdout.write(graph(argv[1:]))
            return 0
        if argv[:1] == ["epic-pr"]:
            sys.stdout.write(epic_pr(argv[1:]))
            return 0
        if argv[:1] != ["select"]:
            raise Exit(2, USAGE)
        epic, opts = parse(argv[1:])
        print(decide(epic, gather(epic, opts), opts["guard"]))
        return 0
    except Exit as e:
        if e.msg:
            print(e.msg, file=sys.stderr)
        return e.code
    except Exception as e:  # noqa: BLE001
        # Pre-PR r4: an unforeseen failure is a failed read (exit 2), never
        # the interpreter's exit 1, which reads as the documented negative
        # fact (a ticket, a PR not under the epic).
        print("epic-step: a failed read: %r" % (e,), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
