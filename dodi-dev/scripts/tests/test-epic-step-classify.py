#!/usr/bin/env python3
"""KPR-797 § 5 — the child classifier, table-driven, pure.

Every row of the child table (C1–C27) in first-match order: each row has a
case that fits it alone, and the rows a case also fits below its own are
named in the label (the first match wins). Covers each lane-ready row's
newest-claim and label conditions, a takeover-released lane claim with and
without a marker in its span, `awaiting-human` ended by a later claim of
either lane, each waiting mature child, each readiness strip, a demotion that
postdates its lane claim's exit, and the historical off-vocabulary forms.
"""
import os
import sys
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import epic_step as es  # noqa: E402

NOW = datetime(2026, 10, 16, tzinfo=timezone.utc)
RUN = "srid-me"
FAILS = []
_n = [0]


def T(day, hour=0):
    return "2026-10-%02dT%02d:00:00.000Z" % (day, hour)


def node(at, body):
    _n[0] += 1
    return {"id": "n%d" % _n[0], "createdAt": at, "body": body}


def claim(at, action, run="srid-old", exit_state=None, exited=None):
    ex = "<open>" if exit_state is None else exit_state
    body = ("# Ticket Claim\n\nTicket: `KPR-9`\n\n## Claim\n\n- Session run id: `%s`\n- Action: `%s`\n\n"
            "## Exit\n\n- Exit state: `%s`\n- Exited at: `%s`\n" % (run, action, ex, exited or "<pending>"))
    return node(at, body)


def chk(at):
    return node(at, "# Lane Checkpoint\n\nTicket: `KPR-9` · Boundary: `testing`\n\n## Session\n\n- Run id: `srid-old`\n")


def spec_reviewing(at):
    return node(at, "# Spec Reviewing\n\nTicket: `KPR-9`\n\nTransition: `→ spec-reviewing`\n")


def demotion(at, target):
    return node(at, "# Workflow Demotion\n\nTicket: `KPR-9`\n\n## Current State\n\n`x`\n\n## Demotion Target\n\n`%s`\n" % target)


def human(at):
    return node(at, "Answered: go with option B.")


BOTH = ["spec-ready", "ready-to-implement"]
DEL, MAT = "deliver-ticket", "mature-ticket"


def child(labels=(), nodes=(), state="started", blockers=(), at_ceiling=False, capacity_parked=False, cid="KPR-9"):
    return {"id": cid, "state": state, "labels": list(labels), "open_blockers": list(blockers), "nodes": list(nodes),
            "at_ceiling": at_ceiling, "capacity_parked": capacity_parked}


ALIVE = {}  # claim node id -> liveness, filled per case


def live(n):
    ALIVE[n["id"]] = True
    return n


# (label, child, park_incomplete, want row, want class, want reason)
CASES = [
    ("C1 completed", child(BOTH, state="completed"), "C1", "done", None),
    ("C1 canceled", child([], state="canceled"), "C1", "done", None),
    ("C1 landed-in-parent (also hotfix: first match)", child(["landed-in-parent", "hotfix"]), "C1", "done", None),
    ("C2 hotfix with a live claim (also C4)", child(["hotfix"], [live(claim(T(15), DEL))]), "C2", "hotfix", None),
    ("C3 ready-to-land", child(["ready-to-land"] + BOTH), "C3", "unknown", "tree-label"),
    ("C4 a live foreign claim of any action", child(BOTH, [claim(T(10), DEL, exit_state="completed", exited=T(11)),
                                                          live(claim(T(15), "merge-child"))]), "C4", "in-flight", None),
    ("C4 a live foreign off-vocabulary claim (also C10)", child(BOTH, [live(claim(T(15), "deliver"))]),
     "C4", "in-flight", None),
    ("C5 own open lane claim, park-incomplete", child(BOTH, [claim(T(15), DEL, run=RUN)]), "C5", "park-incomplete", None),
    ("C6 own open lane claim (also blocked: first match)", child(BOTH + ["blocked"], [claim(T(15), MAT, run=RUN)]),
     "C6", "active", None),
    ("C7 blocked (also at the ceiling)", child(BOTH + ["blocked"], [claim(T(10), DEL, exit_state="blocked", exited=T(11))],
                                               at_ceiling=True), "C7", "blocked", None),
    ("C8 ceiling (also capacity-parked)", child(BOTH, [claim(T(10), DEL, exit_state="blocked", exited=T(11))],
                                               at_ceiling=True, capacity_parked=True), "C8", "ceiling", None),
    ("C9 capacity-parked", child(BOTH, [claim(T(10), DEL, exit_state="RESUMABLE", exited=T(11))], capacity_parked=True),
     "C9", "capacity-parked", None),
    ("C10 newest lane claim's exit off-vocabulary (merged)",
     child(BOTH, [claim(T(10), DEL, exit_state="merged", exited=T(11))]), "C10", "off-vocabulary", "off-vocabulary"),
    ("C10 historical `deliver` claim closed ready-to-merge-child, no lane claim",
     child(BOTH, [claim(T(10), "deliver", exit_state="ready-to-merge-child", exited=T(11))]),
     "C10", "off-vocabulary", "off-vocabulary"),
    ("C10 a newer non-lane claim with an off-vocabulary exit (advanced)",
     child(BOTH, [claim(T(10), DEL, exit_state="completed", exited=T(11)),
                  claim(T(12), "merge-child", exit_state="advanced", exited=T(12, 1))]),
     "C10", "off-vocabulary", "off-vocabulary"),
    ("C10 a newer demotion with an off-vocabulary target",
     child([], [claim(T(10), MAT, exit_state="demoted", exited=T(11)), demotion(T(12), "spec-lane")]),
     "C10", "off-vocabulary", "off-vocabulary"),
    ("C10 a historical `Advance` exit stays off-vocabulary",
     child(BOTH, [claim(T(10), MAT, exit_state="Advance", exited=T(11))]), "C10", "off-vocabulary", "off-vocabulary"),
    ("C11 lane closed awaiting-human, no reply",
     child(["spec-ready"], [claim(T(10), MAT, exit_state="awaiting-human", exited=T(11))]), "C11", "awaiting-human", None),
    ("C11 demotion to awaiting-human-spec, no later lane claim",
     child([], [claim(T(10), MAT, exit_state="demoted", exited=T(11)), demotion(T(10, 5), "awaiting-human-spec")]),
     "C11", "awaiting-human", None),
    ("C12 awaiting-human with a human reply after it",
     child(["spec-ready"], [claim(T(10), MAT, exit_state="awaiting-human", exited=T(11)), human(T(12))]),
     "C12", "unknown", "human-replied"),
    ("awaiting-human ended by a later mature claim",
     child([], [claim(T(10), MAT, exit_state="awaiting-human", exited=T(11)),
                claim(T(12), MAT, exit_state="RESUMABLE", exited=T(13))]), "C18", "resumable-mature", None),
    ("awaiting-human ended by a later deliver claim",
     child(BOTH, [claim(T(10), MAT, exit_state="awaiting-human", exited=T(11)),
                  claim(T(12), DEL, exit_state="RESUMABLE", exited=T(13))]), "C16", "resumable-deliver", None),
    ("C13 open blocker with both labels (also C22 without it)", child(BOTH, blockers=["KPR-8"]), "C13", "waiting", None),
    ("C13 mature closed blocked-dependency, blocker open (never mature-ready)",
     child(["spec-ready"], [claim(T(10), MAT, exit_state="blocked-dependency", exited=T(11))], blockers=["KPR-8"]),
     "C13", "waiting", None),
    ("C14 a demotion after the lane claim's span ended",
     child(BOTH, [claim(T(10), DEL, exit_state="RESUMABLE", exited=T(11)), demotion(T(12), "needs-spec")]),
     "C14", "unknown", "demotion-unspanned"),
    ("C15 deliver completed, both labels", child(BOTH, [claim(T(10), DEL, exit_state="completed", exited=T(11))]),
     "C15", "ready-to-merge", None),
    ("C16 deliver RESUMABLE, both labels", child(BOTH, [claim(T(10), DEL, exit_state="RESUMABLE", exited=T(11))]),
     "C16", "resumable-deliver", None),
    ("C16 deliver open and claimable (a crashed lane)", child(BOTH, [claim(T(10), DEL)]), "C16", "resumable-deliver", None),
    ("C16 takeover-released with a marker in its span (revert: read as new work)",
     child(BOTH, [claim(T(10), DEL, exit_state="released-no-op", exited=T(12)), chk(T(11))]),
     "C16", "resumable-deliver", None),
    ("C22 takeover-released with no marker in its span (a marker outside it)",
     child(BOTH, [chk(T(9)), claim(T(10), DEL, exit_state="released-no-op", exited=T(12))]),
     "C22", "deliver-ready", None),
    ("C17 merge-awaiting child stripped", child(["spec-ready"], [claim(T(10), DEL, exit_state="completed", exited=T(11))]),
     "C17", "unknown", "readiness-stripped"),
    ("C17 parked deliver lane stripped", child(["spec-ready"], [claim(T(10), DEL, exit_state="RESUMABLE", exited=T(11))]),
     "C17", "unknown", "readiness-stripped"),
    ("C17 crashed deliver lane stripped", child(["spec-ready"], [claim(T(10), DEL)]),
     "C17", "unknown", "readiness-stripped"),
    ("C18 mature RESUMABLE, whatever its labels", child([], [claim(T(10), MAT, exit_state="RESUMABLE", exited=T(11))]),
     "C18", "resumable-mature", None),
    ("C18 mature crashed", child(["spec-ready"], [claim(T(10), MAT)]), "C18", "resumable-mature", None),
    ("C18 mature takeover-released with a gate comment in its span",
     child([], [claim(T(10), MAT, exit_state="released-no-op", exited=T(12)), spec_reviewing(T(11))]),
     "C18", "resumable-mature", None),
    ("C19 mature completed, both labels", child(BOTH, [claim(T(10), MAT, exit_state="completed", exited=T(11))]),
     "C19", "deliver-ready", None),
    ("C19 mature blocked-dependency, blocker cleared, label applied",
     child(BOTH, [claim(T(10), MAT, exit_state="blocked-dependency", exited=T(11))]), "C19", "deliver-ready", None),
    ("C20 completed mature claim stripped", child(["spec-ready"], [claim(T(10), MAT, exit_state="completed", exited=T(11))]),
     "C20", "unknown", "readiness-stripped"),
    ("C21 blocked-dependency, blocker terminal, label not yet applied",
     child(["spec-ready"], [claim(T(10), MAT, exit_state="blocked-dependency", exited=T(11))]),
     "C21", "unknown", "dependency-cleared"),
    ("C22 no lane claim, both labels", child(BOTH), "C22", "deliver-ready", None),
    ("C23 needs-human-spec past spec-ready (also C24)", child(["needs-human-spec", "spec-ready"]),
     "C23", "unknown", "signoff-unread"),
    ("C23 needs-human-spec past spec-ready, lane closed completed (never mature)",
     child(["needs-human-spec", "spec-ready"], [claim(T(10), MAT, exit_state="completed", exited=T(11))]),
     "C20", "unknown", "readiness-stripped"),
    ("C24 no lane claim, no labels", child([]), "C24", "mature-ready", None),
    ("C24 a strip after a lane released with no progress",
     child(["spec-ready"], [claim(T(10), DEL, exit_state="released-no-op", exited=T(11))]), "C24", "mature-ready", None),
    ("C24 demoted with its demotion to needs-plan in its span",
     child(["spec-ready"], [claim(T(10), MAT, exit_state="demoted", exited=T(12)), demotion(T(11), "needs-plan")]),
     "C24", "mature-ready", None),
    ("C25 demoted with no demotion", child([], [claim(T(10), MAT, exit_state="demoted", exited=T(11))]),
     "C25", "unknown", "demotion-unread"),
    ("C25 demoted, ready-to-implement still present",
     child(BOTH, [claim(T(10), DEL, exit_state="demoted", exited=T(12)), demotion(T(11), "needs-spec")]),
     "C25", "unknown", "demotion-unread"),
    ("C26 closed blocked without the label", child(BOTH, [claim(T(10), DEL, exit_state="blocked", exited=T(11))]),
     "C26", "unknown", "blocked-unlabelled"),
    ("C27 anything else (deliver closed blocked-dependency, no blocker)",
     child(BOTH, [claim(T(10), DEL, exit_state="blocked-dependency", exited=T(11))]), "C27", "unknown", "unclassified"),
]


def unread_claim(at, action, run=RUN):
    """A claim whose `Exit state:` field does not read at all (pre-PR r1)."""
    return node(at, "# Ticket Claim\n\nTicket: `KPR-9`\n\n## Claim\n\n- Session run id: `%s`\n- Action: `%s`\n" % (run, action))


# Pre-PR r1: one claim-state rule (lane_records.claim_state). A claim whose
# Exit state does not read is closed with an off-vocabulary exit: never
# `active` (revert: open, C6), always residue.
CASES += [
    ("pre-PR r1: own lane claim with no Exit state is off-vocabulary, never active (revert: C6)",
     child(BOTH, [unread_claim(T(15), DEL)]), "C10", "off-vocabulary", "off-vocabulary"),
    ("pre-PR r1: foreign lane claim with no Exit state is off-vocabulary, never a crashed resume",
     child(BOTH, [unread_claim(T(15), MAT, run="srid-old")]), "C10", "off-vocabulary", "off-vocabulary"),
    ("pre-PR r1: a newer non-lane claim with no Exit state is off-vocabulary",
     child(BOTH, [claim(T(10), DEL, exit_state="completed", exited=T(11)), unread_claim(T(12), "merge-child")]),
     "C10", "off-vocabulary", "off-vocabulary"),
    ("pre-PR r1: an <open> Exit state written without backticks reads open (own: C6)",
     child(BOTH, [node(T(15), "# Ticket Claim\n\n- Session run id: %s\n- Action: deliver-ticket\nExit state: <open>\n" % RUN)]),
     "C6", "active", None),
]
# Pre-PR r8: a takeover-released lane claim whose `Exited at` does not read,
# with a lane marker after its creation: progress is undecidable, so neither a
# resume nor new work, the residue (revert: the marker fell out of the span
# and the crashed lane read as new work, C22 / C24).
CASES += [
    ("pre-PR r8: released-no-op, Exited at unreadable, a checkpoint after it (revert: C22)",
     child(BOTH, [claim(T(10), DEL, exit_state="released-no-op"), chk(T(11))]), "C27", "unknown", "unclassified"),
    ("pre-PR r8: released-no-op mature, Exited at unreadable, a gate comment after it (revert: C24)",
     child([], [claim(T(10), MAT, exit_state="released-no-op"), spec_reviewing(T(11))]), "C27", "unknown", "unclassified"),
    ("pre-PR r8: released-no-op, Exited at unreadable, no marker after it: new work",
     child(BOTH, [chk(T(9)), claim(T(10), DEL, exit_state="released-no-op")]), "C22", "deliver-ready", None),
]
PARK = {"C5 own open lane claim, park-incomplete": ["KPR-9"]}

rows_seen = set()
for label, ch, row, cls, reason in CASES:
    got = es.classify(ch, RUN, NOW, PARK.get(label, []), ALIVE)
    rows_seen.add(got["row"])
    if (got["row"], got["class"], got["reason"]) != (row, cls, reason):
        FAILS.append("%s: got %s/%s/%s want %s/%s/%s" % (label, got["row"], got["class"], got["reason"], row, cls, reason))

# Pre-PR r8: a comment whose createdAt does not read is a failed read
# (ValueError, the CLI's exit 2), never a record dropped from its span: a
# marker (revert: the crashed lane read as new work, C22), a newer demotion
# (revert: the awaiting-human-spec stop skipped, C24) and a human reply
# (revert: still awaiting-human, C11).
for label, ch in [
        ("a checkpoint", child(BOTH, [claim(T(10), DEL, exit_state="released-no-op", exited=T(12)), chk("")])),
        ("a demotion", child([], [claim(T(10), MAT, exit_state="released-no-op", exited=T(11)),
                                  dict(demotion(T(12), "awaiting-human-spec"), createdAt="soon")])),
        ("a reply", child(["spec-ready"], [claim(T(10), MAT, exit_state="awaiting-human", exited=T(11)),
                                            {"id": "h", "body": "Answered: go with option B."}])),
        ("the lane claim", child(BOTH, [dict(claim(T(10), DEL, exit_state="RESUMABLE", exited=T(11)), createdAt="")]))]:
    try:
        got = es.classify(ch, RUN, NOW, [], ALIVE)
        FAILS.append("pre-PR r8: an unreadable createdAt on %s classified %s/%s, want ValueError" % (label, got["row"], got["class"]))
    except ValueError:
        pass
# The bound brief behind a parked lane whose `Exited at` does not read is
# undecidable: the lane's surface is unknown (ineligible), never the rebuild's
# narrower one (revert: the brief fell out of the span, the rebuild was used).
BRIEF = ("# Continuation Brief\n\n- Ticket / lane: `KPR-9 / deliver`\n- Session run id: `srid-old`\n"
         "- Predicted surface: `src/wide/** · Shared files: none`\n")
RTI = "# Ready To Implement\n\nTicket: `KPR-9`\n\n- Predicted Surface: `src/a/**` · Shared files: `none`\n"
for label, exited, want in [("readable", T(12), ["src/wide/**"]), ("unreadable", None, None)]:
    ch = dict(child(BOTH, [node(T(1), RTI), claim(T(10), DEL, exit_state="RESUMABLE", exited=exited), node(T(11), BRIEF)]),
              changed_paths=["src/a/x.ts"])
    s_ = es.lane_surface(ch, "deliver", "resume", {}, NOW)
    got = s_["patterns"] if s_ else None
    if got != want:
        FAILS.append("pre-PR r8: a resume surface with the parked claim's Exited at %s: got %r want %r" % (label, got, want))
# The pure CLI: a given `now` that does not read is exit 2 (never the clock).
import subprocess  # noqa: E402
# Pre-PR r11 (class E): a present `now: null` is given and does not read, never
# absent (revert: it read as no now, so the clock).
for sub, facts in [("classify-of", {"run": RUN, "now": "soon", "children": []}),
                   ("adopt-of", {"nodes": [], "lane": "deliver", "run": RUN, "now": "soon"}),
                   ("classify-of", {"run": RUN, "now": None, "children": []}),
                   ("adopt-of", {"nodes": [], "lane": "deliver", "run": RUN, "now": None})]:
    r = subprocess.run(["python3", os.path.join(os.path.dirname(HERE), "epic_step.py"), sub], input=__import__("json").dumps(facts),
                       capture_output=True, text=True)
    if r.returncode != 2 or r.stdout:
        FAILS.append("pre-PR r8: %s with an unreadable now: exit %d %r" % (sub, r.returncode, r.stdout))

missing = sorted({"C%d" % i for i in range(1, 28)} - rows_seen, key=lambda r: int(r[1:]))
if missing:
    FAILS.append("child table rows without a case: %s" % ", ".join(missing))

if FAILS:
    print("\n".join("FAIL " + f for f in FAILS))
    sys.exit(1)
print("PASS test-epic-step-classify (%d cases, rows C1-C27)" % len(CASES))
