#!/usr/bin/env python3
"""Issue-graph fixtures for fake-linear-tree.py (KPR-784).

Usage: tree-fixtures.py <name> <out.json>   writes one named fixture.
       tree-fixtures.py --list              prints the fixture names.

`flat` is the flat-epic regression fixture: the baseline outputs in
epic-tree-baseline/ were captured from the unmodified dispatch-eligible.sh and
watchdog-scan.sh against it (KPR-784, base 48fc0409), and the migrated scripts
must reproduce them byte for byte; the claim-*.out baselines were captured from
the unmodified claim.sh (origin/epic/kpr-772) by tree-harness.sh's
claim_flat_run. The other fixtures are trees.
"""
import json
import sys


def c(cid, at, body):
    return {"id": cid, "createdAt": at, "body": body}


REG = "# Decision Register Entry\n\nChild: `X` · Merge SHA: `abc`\n\n## Verdict\n\n`ALIGNED`"
CHK = "# Lane Checkpoint\n\nTicket: `X`\n\n## Session\n\n- Run id: `r1`"
CLAIM = "# Ticket Claim\n\nTicket: `X`"


def flat():
    return {"issues": [
        {"identifier": "KPR-1", "labels": ["epic-signed-off"], "updatedAt": "2026-10-05T00:00:00.000Z",
         "comments": [c("e1", "2026-10-01T00:00:00.000Z", REG), c("e2", "2026-10-03T00:00:00.000Z", CLAIM)]},
        {"identifier": "KPR-2", "parent": "KPR-1", "labels": ["spec-ready", "ready-to-implement"],
         "comments": [c("a1", "2026-10-02T00:00:00.000Z", CHK)]},
        {"identifier": "KPR-3", "parent": "KPR-1", "labels": ["spec-ready"], "blocks": ["KPR-4"]},
        {"identifier": "KPR-4", "parent": "KPR-1", "labels": ["spec-ready", "ready-to-implement"],
         "comments": [c("b1", "2026-10-04T00:00:00.000Z", CLAIM)]},
        {"identifier": "KPR-5", "parent": "KPR-1", "state": "completed", "stateName": "Done",
         "labels": ["spec-ready", "ready-to-implement"], "blocks": ["KPR-2"]},
        # A second flat epic, coherence-pending and unsigned, with one ticket.
        {"identifier": "KPR-10", "labels": ["coherence-pending"]},
        {"identifier": "KPR-11", "parent": "KPR-10", "labels": ["spec-ready", "ready-to-implement"]},
        # A parentless ticket.
        {"identifier": "KPR-20", "labels": ["spec-ready", "ready-to-implement"]},
    ]}


def tree():
    """Root KPR-100 (epic, signed) -> sub-epics KPR-101 (active), KPR-102 (blocked by 101),
    KPR-103 (blocked by 102) -> tickets."""
    return {"issues": [
        {"identifier": "KPR-100", "labels": ["epic", "epic-signed-off"],
         "comments": [c("r1", "2026-10-01T00:00:00.000Z", REG)]},
        {"identifier": "KPR-101", "parent": "KPR-100", "labels": ["epic", "epic-signed-off"], "blocks": ["KPR-102"],
         "comments": [c("s1", "2026-10-02T00:00:00.000Z", CLAIM)]},
        {"identifier": "KPR-102", "parent": "KPR-100", "labels": ["epic"], "blocks": ["KPR-103"]},
        {"identifier": "KPR-103", "parent": "KPR-100", "labels": ["epic"]},
        {"identifier": "KPR-111", "parent": "KPR-101", "labels": ["spec-ready", "ready-to-implement"],
         "comments": [c("t1", "2026-10-03T00:00:00.000Z", CHK)]},
        {"identifier": "KPR-112", "parent": "KPR-101", "labels": ["spec-ready"]},
        {"identifier": "KPR-121", "parent": "KPR-102", "labels": ["spec-ready", "ready-to-implement"]},
        # An epic under a non-epic parent (the KPR-462-under-KPR-342 shape): a flat epic.
        {"identifier": "KPR-300", "labels": []},
        {"identifier": "KPR-301", "parent": "KPR-300", "labels": ["epic", "epic-signed-off"]},
        {"identifier": "KPR-302", "parent": "KPR-301", "labels": ["spec-ready", "ready-to-implement"]},
    ]}


def wide():
    """A root whose sub-epic holds 130 tickets: every read must page past one 100-item window."""
    issues = [
        {"identifier": "KPR-400", "labels": ["epic", "epic-signed-off"]},
        {"identifier": "KPR-401", "parent": "KPR-400", "labels": ["epic", "epic-signed-off"]},
    ]
    for n in range(130):
        issues.append({"identifier": "KPR-%d" % (1000 + n), "parent": "KPR-401", "labels": ["spec-ready"],
                       "comments": [c("w%d" % n, "2026-10-0%dT00:00:00.000Z" % (1 + n % 9), CLAIM)]})
    return {"issues": issues}


def shapes():
    """Shape errors: a root with a non-epic child; an epic under a sub-epic; depth > 3."""
    return {"issues": [
        # Root with a non-epic child.
        {"identifier": "KPR-500", "labels": ["epic"]},
        {"identifier": "KPR-501", "parent": "KPR-500", "labels": ["epic"]},
        {"identifier": "KPR-502", "parent": "KPR-500", "labels": []},
        # An epic under a sub-epic.
        {"identifier": "KPR-600", "labels": ["epic"]},
        {"identifier": "KPR-601", "parent": "KPR-600", "labels": ["epic"]},
        {"identifier": "KPR-602", "parent": "KPR-601", "labels": ["epic"]},
        # Depth > 3: root -> sub -> ticket -> sub-issue.
        {"identifier": "KPR-700", "labels": ["epic"]},
        {"identifier": "KPR-701", "parent": "KPR-700", "labels": ["epic"]},
        {"identifier": "KPR-702", "parent": "KPR-701", "labels": []},
        {"identifier": "KPR-703", "parent": "KPR-702", "labels": []},
        # Depth > 3 where the fourth level carries `epic`: still a node of the tree, never a flat epic.
        {"identifier": "KPR-710", "labels": ["epic"]},
        {"identifier": "KPR-711", "parent": "KPR-710", "labels": ["epic"]},
        {"identifier": "KPR-712", "parent": "KPR-711", "labels": []},
        {"identifier": "KPR-713", "parent": "KPR-712", "labels": ["epic"]},
        # A dependency cycle between sub-epics.
        {"identifier": "KPR-800", "labels": ["epic"]},
        {"identifier": "KPR-801", "parent": "KPR-800", "labels": ["epic"], "blocks": ["KPR-802"]},
        {"identifier": "KPR-802", "parent": "KPR-800", "labels": ["epic"], "blocks": ["KPR-801"]},
    ]}


def landed(sub, sha, deps):
    return ("# Sub-Epic Landed\n\nSub-epic: `%s` · Root: `KPR-900`\n\n## Event\n\n- Landing merge SHA: `%s`\n"
            "- Attempt: `a1`\n- Dependents: `%s`\n" % (sub, sha, deps))


def cancelled(sub, deps):
    return ("# Sub-Epic Cancelled\n\nSub-epic: `%s` · Root: `KPR-900`\n\n## Event\n\n- Ruling key: `reval:%s:%s`\n"
            "- Dependents: `%s`\n" % (sub, sub, deps, deps))


def reval(dep, up, event):
    return ("# Revalidation\n\nDependent: `%s` · Upstream: `%s`\n\n## Pair\n\n- Event: `%s`\n- Verdict: `HOLDS`\n"
            % (dep, up, event))


def events():
    """Root KPR-900: KPR-901 landed (dependents 902, 903); KPR-904 cancelled (dependent 903).
    902 revalidated against the landing; 903 only against the cancellation: one open pair."""
    return {"issues": [
        {"identifier": "KPR-900", "labels": ["epic", "epic-signed-off"], "comments": [
            c("v1", "2026-10-02T00:00:00.000Z", landed("KPR-901", "abc1234", "KPR-902, KPR-903")),
            c("v2", "2026-10-03T00:00:00.000Z", cancelled("KPR-904", "KPR-903")),
            # A verdict entry quoting the landed header below its first line is not an event.
            c("v3", "2026-10-04T00:00:00.000Z", "# Decision Register Entry\n\n# Sub-Epic Landed\n- Landing merge SHA: `fff0000`\n- Sub-epic: `KPR-902`\n- Dependents: `KPR-903`")]},
        {"identifier": "KPR-901", "parent": "KPR-900", "labels": ["epic", "epic-signed-off", "landed-in-parent"],
         "blocks": ["KPR-902", "KPR-903"]},
        {"identifier": "KPR-902", "parent": "KPR-900", "labels": ["epic"], "comments": [
            c("x1", "2026-10-02T01:00:00.000Z", reval("KPR-902", "KPR-901", "landed:abc1234"))]},
        {"identifier": "KPR-903", "parent": "KPR-900", "labels": ["epic"], "comments": [
            c("y1", "2026-10-03T01:00:00.000Z", reval("KPR-903", "KPR-904", "cancelled:KPR-904")),
            # Wrong upstream: does not close the landing pair.
            c("y2", "2026-10-03T02:00:00.000Z", reval("KPR-903", "KPR-999", "landed:abc1234"))]},
        {"identifier": "KPR-904", "parent": "KPR-900", "state": "canceled", "labels": ["epic"], "blocks": ["KPR-903"]},
    ]}


def entry(header, body=""):
    return "# Decision Register Entry\n\n%s\n\n## Session\n\n- Run id: `r1`\n%s" % (header, body)


def holds():
    """Root KPR-950's register: tree holds, their rulings, and entries that must never read as either.
    KPR-951 is the active sub-epic (signed, ticket KPR-961); KPR-952 is held by a dependent: hold."""
    T = "2026-10-0%dT00:00:00.000Z"
    return {"issues": [
        {"identifier": "KPR-950", "labels": ["epic", "epic-signed-off"], "comments": [
            # A coherence verdict (no Kind:) that quotes the hold template below its header.
            c("h1", T % 1, entry("Child: `KPR-961` · Merge SHA: `abc1234`",
                                 "\n## Decisions Recorded\n\n- Kind: TREE_HOLD · Key: `sync:1111111` · Scope: `tree`\n")),
            c("h2", T % 2, entry("Kind: MODE · Epic: `KPR-950` · Seam: `x`", "- Concurrency: 2\n")),
            c("h3", T % 2, entry("Kind: CAPACITY_PARK · Gate: `g` · Child: `KPR-961`")),
            # Unresolved tree hold.
            c("h4", T % 3, entry("Kind: TREE_HOLD · Key: `sync:2222222` · Scope: `tree`", "\n## Held Route\n\n- approve: apply\n")),
            # A dependent hold, unresolved.
            c("h5", T % 4, entry("- `Kind: TREE_HOLD` · Key: `reval:abc1234:KPR-952` · Scope: `dependent:KPR-952`")),
            # A resolved hold and its ruling.
            c("h6", T % 5, entry("Kind: TREE_HOLD · Key: `landing:KPR-951:3333333` · Scope: `tree`")),
            c("h7", T % 6, entry("Kind: TREE_HOLD_RULING · Resolves: `landing:KPR-951:3333333` · Outcome: `approve`")),
            # A verdict entry quoting a ruling resolves nothing.
            c("h8", T % 7, entry("Child: `KPR-961` · Merge SHA: `def5678`",
                                 "\nKind: TREE_HOLD_RULING · Resolves: `sync:2222222`\n")),
            # A merge-SHA RULING (today's shape) is not a tree-hold ruling.
            c("h9", T % 8, entry("Child: `KPR-961` · Merge SHA: `abc1234`", "\n## Ruling\n\n- Resolves Merge SHA: `abc1234`\n")),
            # A repeated hold key keeps its first scope.
            c("h10", T % 9, entry("Kind: TREE_HOLD · Key: `sync:2222222` · Scope: `dependent:KPR-952`")),
        ]},
        {"identifier": "KPR-951", "parent": "KPR-950", "labels": ["epic", "epic-signed-off"], "blocks": ["KPR-952"]},
        {"identifier": "KPR-952", "parent": "KPR-950", "labels": ["epic"]},
        {"identifier": "KPR-961", "parent": "KPR-951", "labels": ["spec-ready", "ready-to-implement"]},
    ]}


def window():
    """Flat epic KPR-1500; ticket KPR-1501 has older progress behind 100 newer bookkeeping comments,
    so its progress is only found past the newest-100 comments window."""
    old = [c("p1", "2026-09-01T00:00:00.000Z", CHK)]
    newer = [c("q%d" % n, "2026-10-%02dT%02d:00:00.000Z" % (1 + n // 24, n % 24), CLAIM) for n in range(100)]
    return {"issues": [
        {"identifier": "KPR-1500", "labels": ["epic", "epic-signed-off"]},
        {"identifier": "KPR-1501", "parent": "KPR-1500", "labels": ["spec-ready"], "comments": old + newer},
    ]}


def unlabeled():
    """Final r1 issue 2. KPR-1600 (unlabeled, parentless: the KPR-342 shape) parents two epics
    marked only by a Gate 1 label (the KPR-300/KPR-315 shape), one ticket under each, and an
    unlabeled parented issue (a ticket). KPR-1620 -> KPR-1621 -> KPR-1622: a ticket under a
    ticket (the DOD-1771 <- DOD-1693 <- DOD-1688 shape)."""
    return {"issues": [
        {"identifier": "KPR-1600", "labels": []},
        {"identifier": "KPR-1601", "parent": "KPR-1600", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-1602", "parent": "KPR-1600", "labels": ["awaiting-epic-signoff"]},
        {"identifier": "KPR-1603", "parent": "KPR-1600", "labels": ["spec-ready"]},
        {"identifier": "KPR-1611", "parent": "KPR-1601", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-1612", "parent": "KPR-1602", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-1620", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-1621", "parent": "KPR-1620", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-1622", "parent": "KPR-1621", "labels": ["spec-ready", "ready-to-implement"]},
    ]}


def gate1():
    """Final r2 issue A: tree membership reads the `epic` label only; a Gate 1 label marks an epic
    for the flat answers alone.
    (a) The DOD-766 shape: KPR-1701 (Gate 1 only) under the unlabeled KPR-1700, with a Gate-1-only
        child epic KPR-1702 and tickets under both: two flat epics, never a root.
    (b) An `epic` root KPR-1720 (sub-epic KPR-1721) whose child KPR-1722 carries only a Gate 1
        label: a non-epic child, a shape error. KPR-1730 -> KPR-1731 (`epic` sub-epic) -> KPR-1732
        (Gate 1 only): read as the sub-epic's ticket.
    (c) A Gate-1-only epic KPR-1751 under the `epic`-labeled FLAT epic KPR-1750: outside any tree,
        so a flat epic driving its own ticket KPR-1752; KPR-1753 stays KPR-1750's ticket."""
    return {"issues": [
        {"identifier": "KPR-1700", "labels": []},
        {"identifier": "KPR-1701", "parent": "KPR-1700", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-1702", "parent": "KPR-1701", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-1703", "parent": "KPR-1701", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-1704", "parent": "KPR-1702", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-1720", "labels": ["epic"]},
        {"identifier": "KPR-1721", "parent": "KPR-1720", "labels": ["epic"]},
        {"identifier": "KPR-1722", "parent": "KPR-1720", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-1730", "labels": ["epic"]},
        {"identifier": "KPR-1731", "parent": "KPR-1730", "labels": ["epic"]},
        {"identifier": "KPR-1732", "parent": "KPR-1731", "labels": ["awaiting-epic-signoff"]},
        {"identifier": "KPR-1750", "labels": ["epic", "epic-signed-off"]},
        {"identifier": "KPR-1751", "parent": "KPR-1750", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-1752", "parent": "KPR-1751", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-1753", "parent": "KPR-1750", "labels": ["spec-ready", "ready-to-implement"]},
    ]}


def program():
    """KPR-785: a nested program for tree-step.sh / tree-write.sh. Root KPR-500 (epic,
    signed) -> sub-epics KPR-501 (blocks 502), KPR-502 (blocks 503), KPR-503; tickets KPR-511 and
    KPR-512 under 501, KPR-521 under 502; flat epic KPR-1 with ticket KPR-2. Nothing started:
    no sub-epic signed, no records. The root was picked up (Linear startedAt) at
    2026-10-05T00:00:00Z, the harness's commit date. The fake's clock stamps created comments (from
    2026-10-12T00:00:00Z, +60 s each); fixtures added by a test use earlier or later stamps."""
    return {"viewer": "usr-automation", "clock": 1791763200, "issues": [
        {"identifier": "KPR-500", "labels": ["epic", "epic-signed-off"], "startedAt": "2026-10-05T00:00:00.000Z"},
        {"identifier": "KPR-501", "parent": "KPR-500", "labels": ["epic"], "blocks": ["KPR-502"]},
        {"identifier": "KPR-502", "parent": "KPR-500", "labels": ["epic"], "blocks": ["KPR-503"]},
        {"identifier": "KPR-503", "parent": "KPR-500", "labels": ["epic"]},
        {"identifier": "KPR-511", "parent": "KPR-501", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-512", "parent": "KPR-501", "labels": ["spec-ready", "ready-to-implement"]},
        {"identifier": "KPR-521", "parent": "KPR-502", "labels": ["spec-ready"]},
        {"identifier": "KPR-1", "labels": ["epic-signed-off"]},
        {"identifier": "KPR-2", "parent": "KPR-1", "labels": ["spec-ready"]},
    ]}


FIXTURES = {"program": program, "gate1": gate1, "unlabeled": unlabeled, "window": window, "flat": flat, "tree": tree, "wide": wide, "shapes": shapes, "events": events, "holds": holds}

if __name__ == "__main__":
    if sys.argv[1] == "--list":
        print("\n".join(FIXTURES))
    else:
        with open(sys.argv[2], "w") as f:
            json.dump(FIXTURES[sys.argv[1]](), f)
