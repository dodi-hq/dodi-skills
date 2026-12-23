#!/usr/bin/env python3
"""KPR-801 § 6 — epic-step.sh graph: the in-epic blocked-by graph's cycles and
external blockers. Pure (`graph-of`): acyclic, one cycle, two disjoint cycles,
a self-edge, external blockers; the gather over a stubbed children page, and
its partial-read refusal (exit 2).
"""
import io
import json
import os
import subprocess
import sys
from contextlib import redirect_stderr

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import epic_step as es  # noqa: E402
import epic_step_gather as g  # noqa: E402

FAILS, COUNT = [], [0]


def check(label, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


def gr(edges):
    return es.render_graph(es.graph_of([{"id": k, "blockers": v} for k, v in edges.items()]))


check("acyclic", gr({"KPR-1": [], "KPR-2": ["KPR-1"], "KPR-3": ["KPR-1", "KPR-2"]}), "graph=acyclic\n")
check("one cycle", gr({"KPR-1": ["KPR-3"], "KPR-2": ["KPR-1"], "KPR-3": ["KPR-2"], "KPR-4": ["KPR-1"]}),
      "graph=cycle\ncycle=KPR-1,KPR-2,KPR-3\n")
check("two disjoint cycles, ids ascending (numeric)",
      gr({"KPR-10": ["KPR-9"], "KPR-9": ["KPR-10"], "KPR-2": ["KPR-3"], "KPR-3": ["KPR-2"], "KPR-5": []}),
      "graph=cycle\ncycle=KPR-2,KPR-3\ncycle=KPR-9,KPR-10\n")
check("a self-edge", gr({"KPR-1": ["KPR-1"], "KPR-2": ["KPR-1"]}), "graph=cycle\ncycle=KPR-1\n")
check("external blockers", gr({"KPR-1": ["DOD-7", "KPR-2"], "KPR-2": [], "KPR-3": ["KPR-99"]}),
      "graph=acyclic\nexternal=KPR-1:DOD-7\nexternal=KPR-3:KPR-99\n")
check("a cycle beside external blockers", gr({"KPR-1": ["KPR-2", "X-1"], "KPR-2": ["KPR-1"]}),
      "graph=cycle\ncycle=KPR-1,KPR-2\nexternal=KPR-1:X-1\n")
check("empty", gr({}), "graph=acyclic\n")
# A long chain does not recurse (iterative).
chain = {"KPR-%d" % i: ["KPR-%d" % (i - 1)] if i else ["KPR-2999"] for i in range(3000)}
check("a 3000-long cycle", gr(chain).split("\n")[0], "graph=cycle")


def cli(payload):
    r = subprocess.run(["bash", os.path.join(SRC, "epic-step.sh"), "graph-of"], input=payload, capture_output=True, text=True)
    return r.returncode, r.stdout


check("cli graph-of", cli(json.dumps({"children": [{"id": "KPR-1", "blockers": ["KPR-1"]}]})), (0, "graph=cycle\ncycle=KPR-1\n"))
check("cli graph-of unreadable", cli(json.dumps({"children": [{"id": 1}]}))[0], 2)

# --- the gather: the children page alone ------------------------------------------------------


def page(nodes, more_labels=False):
    return {"issue": {"identifier": "KPR-10", "state": {"type": "started"}, "children": {
        "pageInfo": {"hasNextPage": False, "endCursor": None},
        "nodes": [{"identifier": i, "state": {"type": "started"},
                   "labels": {"pageInfo": {"hasNextPage": more_labels}, "nodes": []},
                   "inverseRelations": {"pageInfo": {"hasNextPage": False}, "nodes": [
                       {"type": t, "issue": {"identifier": b, "state": {"type": "started"}}} for t, b in rel]},
                   "comments": {"pageInfo": {"hasNextPage": False}, "nodes": []}} for i, rel in nodes]}}}


def ask(d):
    g.gql = lambda q, v: d
    out, err = io.StringIO(), io.StringIO()
    saved = sys.stdout
    sys.stdout = out
    try:
        with redirect_stderr(err):
            rc = g.main(["graph", "KPR-10", "--repo", "/nonexistent"])
    finally:
        sys.stdout = saved
    return rc, out.getvalue()


check("gather: a cycle and an external blocker, non-blocks relations ignored",
      ask(page([("KPR-11", [("blocks", "KPR-12"), ("related", "KPR-13")]), ("KPR-12", [("blocks", "KPR-11")]),
                ("KPR-13", [("blocks", "DOD-1")])])),
      (0, "graph=cycle\ncycle=KPR-11,KPR-12\nexternal=KPR-13:DOD-1\n"))
check("gather: a partial read is refused", ask(page([("KPR-11", [])], more_labels=True))[0], 2)
check("gather: usage", g.main(["graph", "KPR-10"]), 2)

if FAILS:
    print("\n".join("FAIL " + x for x in FAILS))
    sys.exit(1)
print("PASS test-epic-step-graph (%d cases)" % COUNT[0])
