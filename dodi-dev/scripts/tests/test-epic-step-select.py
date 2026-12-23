#!/usr/bin/env python3
"""KPR-797 § 5 — selection (`select-of`), table-driven, pure.

Every epic-level path-table row that `select` answers (1, 3-20; row 2 is the
tree phase's, before `select`, and is pinned in test-tree-step-select.sh), the
kind and stop order (each stop alone and two together), rows 0 and 2 under
each stop, `nothing-merged`, and every row's `--guard` answer; every priority
row in sprint and waterfall with the waterfall gate; the coherence hold
(`scope=no-new-canon`, fill suspended but bounded: Rec 4); `block` for an
unlabeled ceiling child alone and under the hold; each confirmation form; the
precedence none > judge > escalate > none; the hotfix cases; a refused
confirmation joining the residue with the next candidate still named; a
deliver resume under a tree hold gated without a confirmation call; a row-27
sub-epic whose root is coherence-pending (Rec 5); dormancy read before every
answer; the fill's greed, pair conflicts, park-incomplete reservations and the
excess; and the fail-toward-`judge` catch-all over every residue reason.
"""
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
sys.path.insert(0, os.path.join(HERE, "fixtures"))
import epic_step as es  # noqa: E402
from epic_step_facts import (BOTH, DEL, MAT, RUN, T, brief, child, chk, claim, demotion, epic, facts,  # noqa: E402
                             gate, human, node, rti, spec_ready)

FAILS = []
COUNT = [0]


def select(f, refuse=(), guard=False):
    """select_of with the gatherer's loop: each confirmation asked is answered
    (refused for the tickets in <refuse>) and recorded."""
    asked = []
    while True:
        try:
            a = es.select_of(f)
            break
        except es.Need as e:
            if e.args[0] != "confirm":
                raise
            _, t, form = e.args
            asked.append("%s:%s" % (t, form))
            f["confirm"]["%s:%s" % (t, form)] = (False, ["epic KPR-0 is coherence-pending"]) if t in refuse else (True, [])
    lines = dict(l.split("=", 1) for l in es.render_select(a, guard).splitlines())
    lines["asked"] = ",".join(asked) or "-"
    return lines


def expect(label, f, refuse=(), **want):
    COUNT[0] += 1
    got = select(f, refuse)
    for k, v in want.items():
        k = k.replace("_", "-")
        if got.get(k) != v:
            FAILS.append("%s: %s=%r want %r\n    %s" % (label, k, got.get(k), v, got))
    return got


GUARD = {"clear-label": "yes", "block": "yes", "coherence-review": "yes", "merge": "yes", "epic-pr": "yes",
         "tree": "yes", "resume": "yes", "deliver": "yes", "mature": "yes", "judge": "judge", "escalate": "escalate",
         "none": "no"}
GUARD_SEEN = set()


def expect_guard(label, f, refuse=(), **want):
    got = expect(label, f, refuse, **want)
    g = select(json.loads(json.dumps(f, default=list)), refuse, guard=True)
    GUARD_SEEN.add(got["next"])
    if g.get("eligible") != GUARD[got["next"]]:
        FAILS.append("%s: --guard eligible=%r for next=%s" % (label, g.get("eligible"), got["next"]))
    if g.get("escalate") != got["escalate"]:
        FAILS.append("%s: --guard escalate=%r want %r" % (label, g.get("escalate"), got["escalate"]))


ready = lambda cid, **kw: child(cid, BOTH, [rti(T(1), "src/%s/**" % cid.lower())], **kw)  # noqa: E731
merged = lambda cid: child(cid, BOTH, [claim(T(2), DEL, exit_state="completed", exited=T(3), ticket=cid)], state="completed")  # noqa: E731
to_merge = lambda cid, d=3: child(cid, BOTH, [rti(T(1)), claim(T(2), DEL, exit_state="completed", exited=T(d), ticket=cid)])  # noqa: E731
parked = lambda cid, lane=DEL, labels=BOTH: child(cid, labels, [rti(T(1), "src/%s/**" % cid.lower()),  # noqa: E731
                                                                claim(T(2), lane, exit_state="RESUMABLE", exited=T(3), ticket=cid),
                                                                brief(T(3), lane="mature" if lane == MAT else "deliver",
                                                                      surface="src/%s/** · Shared files: none" % cid.lower(), ticket=cid)])
unknown = lambda cid: child(cid, BOTH, [claim(T(2), DEL, exit_state="merged", exited=T(3), ticket=cid)])  # noqa: E731
hotfix = lambda cid: child(cid, ["hotfix"])  # noqa: E731
ceiling = lambda cid: child(cid, BOTH, [claim(T(2), DEL, exit_state="blocked", exited=T(3), ticket=cid)], at_ceiling=True)  # noqa: E731
active = lambda cid, lane=DEL, labels=BOTH: child(cid, labels, [rti(T(1), "src/%s/**" % cid.lower()), claim(T(4), lane, run=RUN, ticket=cid)])  # noqa: E731
mature_ready = lambda cid: child(cid, [])  # noqa: E731

# --- the epic-level path table ----------------------------------------------------
expect_guard("row 1: a root answers tree", facts([ready("KPR-2")], epic(["epic", "epic-signed-off"], kind="root"),
                                                 dormant=None), next="tree")
expect_guard("row 3: a row-27 sub-epic by its children", facts([ready("KPR-2")], epic(kind="sub-epic")),
             next="deliver", ticket="KPR-2")
expect_guard("row 3: a row-27 sub-epic all done answers tree", facts([merged("KPR-2")], epic(kind="sub-epic")), next="tree")
for st in ("completed", "canceled"):
    expect_guard("row 4: terminal (%s)" % st, facts([ready("KPR-2")], epic(state=st), dormant=None),
                 next="none", stop="terminal", fill="-")
expect_guard("row 4: terminal (landed-in-parent)", facts([merged("KPR-2")], epic(["epic-signed-off", "landed-in-parent"]),
                                                         dormant=None), next="none", stop="terminal")
for lab in ([], ["awaiting-epic-signoff"], ["epic-unassessed"]):
    expect_guard("row 5: Gate 1 unsigned %s, a ready child never judge" % lab, facts([ready("KPR-2")], epic(lab), dormant=None),
                 next="none", stop="gate1", judge="-")
expect_guard("row 6: signed, active: by child class", facts([ready("KPR-2")]), next="deliver", ticket="KPR-2", stop="-")
expect_guard("row 7: unregistered merge -> coherence-review; fill names a deliver resume under the scope",
             facts([parked("KPR-2"), ready("KPR-3")], epic(["epic-signed-off", "coherence-pending"]), clean=False,
                   unregistered=["abc1234"]),
             next="coherence-review", fill="KPR-2:resume:scope=no-new-canon", hold="coherence-pending", asked="KPR-2:scope")
expect_guard("row 8: stranded label -> clear-label", facts([ready("KPR-2")], epic(["epic-signed-off", "coherence-pending"])),
             next="clear-label")
expect_guard("row 9: pending-human: a ceiling child -> block", facts([ceiling("KPR-2")], clean=False, unresolved=["e7"]),
             next="block", ticket="KPR-2", hold="pending-human")
expect_guard("row 9: pending-human: a deliver resume under the scope",
             facts([parked("KPR-2"), ready("KPR-3"), mature_ready("KPR-4")], clean=False, unresolved=["e7"]),
             next="resume", ticket="KPR-2", scope="no-new-canon", fill="KPR-2:resume:scope=no-new-canon", hold="pending-human")
expect_guard("row 9: pending-human: residue -> judge", facts([unknown("KPR-2"), ready("KPR-3")], clean=False, unresolved=["e7"]),
             next="judge", judge="KPR-2:off-vocabulary")
expect_guard("row 9: pending-human: a ready child -> none, never judge (revert)",
             facts([ready("KPR-2"), mature_ready("KPR-3"), hotfix("KPR-4")], clean=False, unresolved=["e7"]),
             next="none", hold="pending-human", judge="-", escalate="KPR-4:hotfix")
expect_guard("row 10: pending-capacity is no eligibility condition",
             facts([ready("KPR-2")], epic(["epic-signed-off", "pending-capacity"])), next="deliver", ticket="KPR-2")
expect_guard("row 11: successor-chain-broken has no eligibility effect",
             facts([ready("KPR-2")], epic(["epic-signed-off", "successor-chain-broken"])), next="deliver")
expect_guard("row 12: the epic blocked -> none", facts([ready("KPR-2"), to_merge("KPR-3")], epic(["epic-signed-off", "blocked"]),
                                                     dormant=None), next="none", stop="blocked", fill="-")
expect_guard("row 12: blocked, an unregistered merge still -> coherence-review",
             facts([ready("KPR-2")], epic(["epic-signed-off", "blocked"]), clean=False, unregistered=["abc"], dormant=None),
             next="coherence-review", stop="blocked")
for row in (13, 14, 15):
    expect_guard("row %d: dormant -> none (never judge or escalate)" % row,
                 facts([unknown("KPR-2"), hotfix("KPR-3"), merged("KPR-4")], dormant="dormant"),
                 next="none", stop="dormant", judge="KPR-2:off-vocabulary", escalate="KPR-3:hotfix")
expect_guard("row 13: dormant, a stranded label -> clear-label",
             facts([merged("KPR-2")], epic(["epic-signed-off", "coherence-pending"]), dormant="dormant"),
             next="clear-label", stop="dormant")
expect_guard("row 16: resumed (a trusted resumption) -> epic-pr, a new attempt", facts([merged("KPR-2")], dormant="resumable"),
             next="epic-pr")
expect_guard("row 17: a tree hold gates a deliver resume without a confirmation call",
             facts([parked("KPR-2"), ready("KPR-3")], epic(kind="sub-epic"), tree_holds=[["sync:2222222", "tree"]]),
             next="none", hold="pending-human", fill="-", asked="-")
expect_guard("row 17: a tree hold: block only", facts([ceiling("KPR-2"), ready("KPR-3")], epic(kind="sub-epic"),
                                                    tree_holds=[["sync:2222222", "tree"]]), next="block", ticket="KPR-2")
expect_guard("row 17: a tree hold with residue -> judge", facts([unknown("KPR-2")], epic(kind="sub-epic"),
                                                              tree_holds=[["sync:2222222", "tree"]]), next="judge")
expect_guard("row 18: only hotfix children -> escalate (revert: answering no)", facts([hotfix("KPR-2"), merged("KPR-3")]),
             next="escalate", escalate="KPR-2:hotfix")
expect_guard("row 18: hotfix under a stop -> none", facts([hotfix("KPR-2")], epic([]), dormant=None), next="none", stop="gate1")
expect_guard("row 19: all done, one completed -> epic-pr", facts([merged("KPR-2"), child("KPR-3", state="canceled")]),
             next="epic-pr")
expect_guard("row 20: no child -> judge nothing-merged", facts([]), next="judge", judge="KPR-1:nothing-merged")
expect_guard("row 20: every child canceled -> judge nothing-merged", facts([child("KPR-2", state="canceled")]),
             next="judge", judge="KPR-1:nothing-merged")
# Pre-PR r3: row 19 needs a child in state completed, and a label never stands
# in for it. The reviewer's repro: a flat epic whose only child is canceled
# and carries landed-in-parent (revert: next=epic-pr).
expect_guard("row 20: every child canceled, one carrying landed-in-parent -> judge nothing-merged (revert)",
             facts([child("KPR-2", ["landed-in-parent"], state="canceled")]), next="judge", judge="KPR-1:nothing-merged")
expect_guard("row 20: a landed-in-parent child not completed is done but merged nothing -> judge nothing-merged",
             facts([child("KPR-2", ["landed-in-parent"]), child("KPR-3", state="canceled")]),
             next="judge", judge="KPR-1:nothing-merged")
expect_guard("row 19: a completed child beside a canceled landed-in-parent one -> epic-pr",
             facts([merged("KPR-2"), child("KPR-3", ["landed-in-parent"], state="canceled")]), next="epic-pr")
# Pre-PR r3, the sibling substitution: rows 0 and 1 read the audit's own
# predicate (every merge registered, nothing unresolved), never the `clean`
# word alone, so an unresolved entry or an unregistered merge beside a `clean`
# fact never merges or clears the label (revert: next=merge / clear-label).
expect_guard("row 9: clean with an unresolved entry never merges (revert: merge)",
             facts([to_merge("KPR-2")], clean=True, unresolved=["e7"]), next="none", hold="pending-human")
expect_guard("row 7: clean with an unregistered merge -> coherence-review, never merge (revert: merge)",
             facts([to_merge("KPR-2")], clean=True, unregistered=["abc1234"]), next="coherence-review")
expect_guard("row 9: the label set, clean with an unresolved entry never clears it (revert: clear-label)",
             facts([ready("KPR-2")], epic(["epic-signed-off", "coherence-pending"]), clean=True, unresolved=["e7"]),
             next="none", hold="pending-human")

# The kind and stop order, two stops together, rows 0 and 2 under each stop.
expect("stop order: terminal before gate1", facts([], epic([], state="completed"), dormant=None), stop="terminal")
expect("stop order: gate1 before blocked", facts([], epic(["blocked"]), dormant=None), stop="gate1")
expect("stop order: blocked before dormant (dormant not read)", facts([], epic(["epic-signed-off", "blocked"]), dormant=None),
       stop="blocked")
expect("kind before stop: a terminal root answers tree", facts([], epic(["epic"], kind="root", state="completed"), dormant=None),
       next="tree")
for name, ep, dm in (("terminal", epic(state="completed"), None), ("gate1", epic([]), None),
                     ("blocked", epic(["epic-signed-off", "blocked"]), None), ("dormant", epic(), "dormant")):
    expect("row 0 under %s: block (revert: a stop gating row 0)" % name, facts([ceiling("KPR-2")], ep, dormant=dm),
           next="block", stop=name)
    lab = epic(ep["labels"] + ["coherence-pending"], state=ep["state"])
    expect("row 0 under %s: clear-label" % name, facts([ready("KPR-2")], lab, dormant=dm), next="clear-label", stop=name)
    expect("row 2 under %s: coherence-review (revert: a stop gating row 2)" % name,
           facts([to_merge("KPR-2")], ep, clean=False, unregistered=["abc"], dormant=dm), next="coherence-review", stop=name)
    expect("%s never answers epic-pr or a lane (revert)" % name, facts([merged("KPR-2"), ready("KPR-3"), parked("KPR-4")], ep,
                                                                       dormant=dm), next="none", fill="-")
try:
    es.select_of(facts([ready("KPR-2")], dormant=None))
    FAILS.append("dormancy not read before a lane answer")
except es.Need as e:
    if e.args != ("dormant",):
        FAILS.append("dormancy: Need %r" % (e.args,))
try:
    es.select_of(facts([], dormant=None))
    FAILS.append("dormancy not read before judge")
except es.Need:
    pass

# --- the priority rows ---------------------------------------------------------------
expect("row 0 before row 1: a ceiling child before a merge", facts([to_merge("KPR-2"), ceiling("KPR-3")]),
       next="block", ticket="KPR-3")
expect("row 0: an unlabeled ceiling child as the only open child -> block (revert: no)", facts([ceiling("KPR-2")]),
       next="block", ticket="KPR-2")
expect("row 0: block under the coherence hold", facts([ceiling("KPR-2")], epic(["epic-signed-off", "coherence-pending"]),
                                                      clean=False, unregistered=["abc"]), next="block")
expect("row 1: oldest-ready first", facts([to_merge("KPR-2", d=9), to_merge("KPR-3", d=4)]), next="merge", ticket="KPR-3")
expect("row 1: merge only on a clean audit", facts([to_merge("KPR-2")], clean=False, unregistered=["abc"]),
       next="coherence-review")
expect("row 1 before row 2", facts([to_merge("KPR-2")], clean=True, unregistered=[]), next="merge")
expect("row 2: halted while an entry is unresolved", facts([to_merge("KPR-2")], clean=False, unregistered=["abc"],
                                                            unresolved=["e7"]), next="none", hold="pending-human")
expect("row 4 before row 5 (waterfall: a resume ahead of mature work)",
       facts([mature_ready("KPR-2"), parked("KPR-3")], mode="waterfall", concurrency=1), next="resume", ticket="KPR-3")
expect("sprint: deliver, then mature", facts([mature_ready("KPR-2"), ready("KPR-3")], concurrency=1), next="deliver",
       ticket="KPR-3")
expect("waterfall: mature, then deliver", facts([ready("KPR-2"), mature_ready("KPR-3")], mode="waterfall"),
       next="mature", ticket="KPR-3", fill="KPR-3:mature")
expect("waterfall gate open: deliver once every unblocked open child carries ready-to-implement",
       facts([ready("KPR-2"), child("KPR-3", BOTH, blockers=["KPR-2"])],
             mode="waterfall", concurrency=1),
       next="deliver", ticket="KPR-2")
expect("waterfall gate shut: a deliver candidate waits (revert)",
       facts([ready("KPR-2"), mature_ready("KPR-3"), mature_ready("KPR-4")], mode="waterfall", concurrency=1),
       next="mature", ticket="KPR-3", fill="KPR-3:mature")
expect("waterfall gate shut with nothing else: none", facts([ready("KPR-2"), active("KPR-3", MAT, ["spec-ready"])], mode="waterfall"),
       next="none", judge="-")
expect("Linear order within a kind", facts([ready("KPR-3"), ready("KPR-2")], concurrency=1), ticket="KPR-3")

# Confirmation forms.
expect("plain confirmation for a deliver candidate", facts([ready("KPR-2")]), asked="KPR-2:plain")
expect("--lane mature for a mature candidate", facts([mature_ready("KPR-2")]), asked="KPR-2:mature")
expect("--lane mature for a mature resume", facts([parked("KPR-2", MAT, [])]), next="resume", asked="KPR-2:mature")
expect("plain for a deliver resume outside the hold", facts([parked("KPR-2")]), asked="KPR-2:plain", scope="-")
expect("mature resumes wait under the coherence hold (revert)", facts([parked("KPR-2", MAT, [])],
       epic(["epic-signed-off", "coherence-pending"]), clean=False, unregistered=["abc"]), fill="-", asked="-")
expect("a refused confirmation joins the residue; the next candidate is named",
       facts([ready("KPR-2"), ready("KPR-3")]), refuse=("KPR-2",), next="deliver", ticket="KPR-3",
       judge="KPR-2:refused", refused="KPR-2:epic KPR-0 is coherence-pending")
expect("a refused confirmation alone -> judge, never none (revert)", facts([ready("KPR-2")]), refuse=("KPR-2",),
       next="judge", judge="KPR-2:refused")
expect("Rec 5: a row-27 sub-epic whose root is coherence-pending -> judge=<t>:refused",
       facts([ready("KPR-2")], epic(kind="sub-epic")), refuse=("KPR-2",), next="judge", judge="KPR-2:refused")

# Rec 4: a deliver resume under the hold still respects Concurrency and the pair test.
expect("Rec 4: the hold's fill is bounded by Concurrency",
       facts([active("KPR-2"), parked("KPR-3"), parked("KPR-4")], epic(["epic-signed-off", "coherence-pending"]),
             concurrency=2, clean=False, unregistered=["abc"]), fill="KPR-3:resume:scope=no-new-canon")
expect("Rec 4: the hold's fill respects the pair test",
       facts([active("KPR-2"), parked("KPR-3")], epic(["epic-signed-off", "coherence-pending"]), clean=False,
             unregistered=["abc"], edges={"KPR-3": ["KPR-2"]}), fill="-", asked="-")

# The fill: greed, pair conflicts, reservations, excess.
expect("fill: greedy up to Concurrency minus active",
       facts([active("KPR-2"), ready("KPR-3"), ready("KPR-4"), ready("KPR-5")], concurrency=3),
       fill="KPR-3:deliver,KPR-4:deliver", next="deliver", ticket="KPR-3", active="KPR-2")
expect("fill: a dependency path holds a candidate back",
       facts([active("KPR-2"), ready("KPR-3"), ready("KPR-4")], concurrency=3, edges={"KPR-3": ["KPR-2"]}),
       fill="KPR-4:deliver")
expect("fill: an overlapping surface holds a candidate back",
       facts([active("KPR-2"), child("KPR-3", BOTH, [rti(T(1), "src/kpr-2/x.ts")])], concurrency=3), fill="-", next="none")
expect("fill: a park-incomplete lane reserves its surface",
       facts([child("KPR-2", BOTH, [rti(T(1), "src/kpr-2/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2"),
                                    brief(T(5), run=RUN, surface="src/kpr-2/** · Shared files: none", ticket="KPR-2")]),
              child("KPR-3", BOTH, [rti(T(1), "src/kpr-2/y/**")]), ready("KPR-4")], park_incomplete=["KPR-2"]),
       fill="KPR-4:deliver", active="-")
expect("fill: a fault in force holds the pair back",
       facts([active("KPR-2"), ready("KPR-3")], faults=["e9:KPR-2+KPR-3@2026-10-05T00:00:00Z"]), fill="-",
       faults="e9:KPR-2+KPR-3")
# Pre-PR r7: ticket ids compare canonical. A fault recorded `kpr-2 + KPR-3`
# holds the KPR-2/KPR-3 pair (revert: the pair filled), and a CAPACITY_PARK
# naming `kpr-2` parks KPR-2 (revert: it resumed).
expect("fill: a lower-case fault pair holds the pair back",
       facts([active("KPR-2"), ready("KPR-3")], faults=["e9:kpr-2+KPR-3@2026-10-05T00:00:00Z"]), fill="-",
       faults="e9:KPR-2+KPR-3")
expect("a lower-case CAPACITY_PARK child parks that child",
       facts([child("KPR-2", BOTH, [claim(T(10), DEL, run=RUN, exit_state="RESUMABLE", exited=T(11), ticket="KPR-2")])],
             capacity=[{"child": "kpr-2", "run": RUN}]),
       capacity_parked="KPR-2")
# (pre-PR r1: the mature candidate names its artifacts, repository paths; with
# none named its surface is unknown, below; pre-PR r3: with only its spec
# named, too, since its plan is still forthcoming)
both_named = lambda t, spec="docs/specs/%s.md", plan="docs/plans/%s.md": [  # noqa: E731
    spec_ready(T(2), ticket=t), gate(T(3), "Ready To Implement", spec % t.lower(), plan % t.lower(), ticket=t)]
expect("fill: the mature exception beside its spec-ready upstream",
       facts([active("KPR-2"), child("KPR-3", [], both_named("KPR-3"))], edges={"KPR-3": ["KPR-2"]}),
       fill="KPR-3:mature")
expect("fill: the same exception with only the spec named: unknown, held (pre-PR r3)",
       facts([active("KPR-2"), child("KPR-3", [], [spec_ready(T(2), ticket="KPR-3")])], edges={"KPR-3": ["KPR-2"]}),
       fill="-", next="none")
# Pre-PR r1: a mature lane's surface is the repository paths its gate comments
# name; with none named it is unknown (ineligible), never an invented
# `@artifacts/<ticket>/` pattern disjoint from every repository path (revert).
docs_lane = child("KPR-2", BOTH, [rti(T(1), "dev-skills/docs/specs/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2")])
expect("fill: a mature candidate naming no artifact beside a deliver lane over the specs directory (revert)",
       facts([docs_lane, mature_ready("KPR-3")]), fill="-", next="none")
expect("fill: a mature candidate whose named spec overlaps the deliver lane",
       facts([docs_lane, child("KPR-3", [], [node(T(2), "# Spec Reviewing\n\nTicket: `KPR-3`\n\n## Spec Artifact\n\n"
                                                     "- Spec: `dev-skills/docs/specs/2026-10-16-kpr-3-design.md`\n")])]),
       fill="-", next="none")
expect("fill: a mature candidate whose named spec and plan are outside the deliver lane",
       facts([docs_lane, child("KPR-3", [], both_named("KPR-3", "services/x/docs/specs/%s.md",
                                                       "services/x/docs/plans/%s.md"))]),
       fill="KPR-3:mature")
expect("fill: ... with only its spec named, its forthcoming plan is unknown (pre-PR r3)",
       facts([docs_lane, child("KPR-3", [], [gate(T(2), "Spec Reviewing", "services/x/docs/specs/kpr-3.md", ticket="KPR-3")])]),
       fill="-", next="none")
# Pre-PR r3, the reviewer's repro: a needs-plan candidate naming only its spec
# beside an active deliver lane over the plans directory it will write into.
# Revert (the named spec read as the whole surface): fill=KPR-3:mature.
plans_lane = child("KPR-2", BOTH, [rti(T(1), "dev-skills/docs/plans/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2")])
expect("fill: a needs-plan candidate naming only its spec beside a lane over the plans directory (revert)",
       facts([plans_lane, child("KPR-3", ["spec-ready"], [
           gate(T(2), "Spec Ready", "dev-skills/docs/specs/2026-10-16-kpr-3-design.md", ticket="KPR-3")])]),
       fill="-", next="none")
expect("fill: ... and once its plan is named outside the lane, eligible",
       facts([plans_lane, child("KPR-3", ["spec-ready"], both_named("KPR-3", "dev-skills/docs/specs/%s.md",
                                                                    "services/x/docs/plans/%s.md"))]),
       fill="KPR-3:mature")
# Pre-PR r11, the reviewer's repro: a spec URL naming a file in THIS
# repository (the audited one, coherence's fact.repository) plus a local plan
# path, beside a deliver lane over the specs directory. The URL is that file's
# path, so the pair is held (revert: the URL counted as named but added no
# path, the surface was the plan alone, and fill=KPR-3:mature dispatched a
# lane against the spec file).
SPEC_URL = "https://github.com/keepur/fixture/blob/main/dev-skills/docs/specs/2026-10-16-kpr-3-design.md"
url_named = lambda spec: [spec_ready(T(2), ticket="KPR-3"),  # noqa: E731
                          gate(T(3), "Ready To Implement", spec, "services/x/docs/plans/kpr-3.md", ticket="KPR-3")]
expect("fill r11: a spec URL naming a file inside the deliver lane holds the pair (revert)",
       facts([docs_lane, child("KPR-3", [], url_named(SPEC_URL))]), fill="-", next="none")
expect("fill r11: ... the same through raw.githubusercontent.com",
       facts([docs_lane, child("KPR-3", [], url_named(
           "https://raw.githubusercontent.com/Keepur/Fixture/epic/kpr-1/dev-skills/docs/specs/kpr-3.md"))]),
       fill="-", next="none")
expect("fill r11: a spec URL of another repository is outside it: eligible",
       facts([docs_lane, child("KPR-3", [], url_named(
           "https://github.com/keepur/other/blob/main/dev-skills/docs/specs/kpr-3.md"))]), fill="KPR-3:mature")
expect("fill r11: a spec URL with no audited repository in the facts: unknown, held",
       facts([docs_lane, child("KPR-3", [], url_named("https://linear.app/doc/x"))], repository=None),
       fill="-", next="none")
expect("fill r11: a spec URL naming this repository in a form that does not resolve: unknown, held",
       facts([docs_lane, child("KPR-3", [], url_named("https://github.com/keepur/fixture/pull/12/files"))]),
       fill="-", next="none")
# Pre-PR r14 (class G), the reviewer's repro: an artifact spelled another way
# than the deliver lane's surface (a `file:` URL, a single-slash `https:/`,
# `//`, `./`, another case, backslashes) names the same file, so the pair is
# held: a spelling with one canonical form overlaps by it, any other is an
# unknown surface (revert: URLs were recognized only by `://` and paths
# compared as raw strings, so each spelling here was a literal pattern
# disjoint from the deliver lane and fill=KPR-3:mature dispatched beside it).
for alias in ("file:///Users/x/repo/dev-skills/docs/specs/kpr-3.md", "file:dev-skills/docs/specs/kpr-3.md",
              "https:/github.com/keepur/fixture/blob/main/dev-skills/docs/specs/kpr-3.md",
              "dev-skills//docs/specs/kpr-3.md", "dev-skills/./docs/specs/kpr-3.md", "./dev-skills/docs/specs/kpr-3.md",
              "Dev-Skills/docs/specs/kpr-3.md", "dev-skills\\docs\\specs\\kpr-3.md",
              "dev-skills/x/../docs/specs/kpr-3.md", "~/repo/dev-skills/docs/specs/kpr-3.md"):
    expect("fill r14: a spec spelled %s beside the deliver lane over its directory is held" % alias,
           facts([docs_lane, child("KPR-3", [], url_named(alias))]), fill="-", next="none")
# ... and the other direction: the deliver lane's Predicted Surface spelled
# another way than the mature lane's artifacts.
for alias in ("dev-skills//docs/specs/**", "dev-skills/./docs/specs/**", "Dev-Skills/docs/specs/**",
              "dev-skills/x/../docs/specs/**", "/Users/x/repo/dev-skills/docs/specs/**", "file:dev-skills/docs/specs/**"):
    lane_alias = child("KPR-2", BOTH, [rti(T(1), alias), claim(T(4), DEL, run=RUN, ticket="KPR-2")])
    expect("fill r14: a deliver lane over %s beside a spec in that directory is held" % alias,
           facts([lane_alias, child("KPR-3", [], url_named("dev-skills/docs/specs/kpr-3.md"))]), fill="-", next="none")
expect("fill r14: control, a spec outside the deliver lane's directory still pairs",
       facts([docs_lane, child("KPR-3", [], url_named("dev-skills//docs/plans/kpr-3.md"))]), fill="KPR-3:mature")
# Pre-PR r15 (class H), the reviewer's repro: `src/e*/**` matches `src/e` +
# U+0301 + `/file.ts` (a decomposed e-acute), so the two deliver candidates
# never fill side by side; nor beside the composed spelling, whose
# decomposition begins `src/e` (revert: r14's NFC fold composed the mark and
# fill=KPR-2:deliver,KPR-3:deliver dispatched both).
for other in ("src/é/file.ts", "src/é/file.ts"):
    expect("fill r15: a deliver lane over src/e*/** beside one over %s is held" % ascii(other),
           facts([child("KPR-2", BOTH, [rti(T(1), "src/e*/**")]), child("KPR-3", BOTH, [rti(T(1), other)])]),
           fill="KPR-2:deliver")
expect("fill r15: control, src/e*/** beside src/f/file.ts fills both",
       facts([child("KPR-2", BOTH, [rti(T(1), "src/e*/**")]), child("KPR-3", BOTH, [rti(T(1), "src/f/file.ts")])]),
       fill="KPR-2:deliver,KPR-3:deliver")
# Pre-PR r16 (class H), the reviewer's repro: a Predicted Surface quoted as a
# double-backtick code span, ``src/a`b/**``, names `src/a`b/**`, the path the
# active lane's --surface holds with its backtick, so the pair is held
# (revert: every backtick was removed, the candidate read `src/ab/**`, and
# fill=KPR-3:deliver dispatched beside the lane). A quoting the reader cannot
# undo exactly (a lone or escaped backtick) is an unknown surface.
bt_lane = child("KPR-2", BOTH, [rti(T(1), "src/kpr-2/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2")])


def bt_ready(value):
    return child("KPR-3", BOTH, [node(T(2), "# Ready To Implement\n\nTicket: `KPR-3`\n\n## Review Evidence\n\n"
                                           "- Predicted Surface: %s · Shared files: `none`\n" % value)])


for value in ("``src/a`b/**``", "`` src/a`b/** ``", "```src/a`b/**```", "`src/a`b/**`", "src/a`b/**", "src/a\\`b/**"):
    expect("fill r16: a deliver candidate over %s beside a lane widened by src/a`b/** is held" % value,
           facts([bt_lane, bt_ready(value)], surfaces={"KPR-2": ["src/a`b/**"]}), fill="-", next="none")
expect("fill r16: control, a candidate over `src/x/**` beside that lane fills",
       facts([bt_lane, bt_ready("`src/x/**`")], surfaces={"KPR-2": ["src/a`b/**"]}), fill="KPR-3:deliver")
# ... and the mature lane: its spec named as ``docs/a`b.md`` is the file
# `docs/a`b.md` the deliver lane's --surface holds (revert: `docs/ab.md`, and
# fill=KPR-3:mature dispatched beside it).
bt_named = lambda spec: [spec_ready(T(2), ticket="KPR-3"),  # noqa: E731
                         node(T(3), "# Ready To Implement\n\nTicket: `KPR-3`\n\n## Artifacts\n\n- Spec: %s\n"
                                    "- Plan: `services/x/docs/plans/kpr-3.md`\n" % spec)]
for spec in ("``docs/a`b.md``", "`docs/a`b.md`", "docs/a`b.md"):
    expect("fill r16: a mature candidate naming %s beside a deliver lane widened by docs/a`b.md is held" % spec,
           facts([bt_lane, child("KPR-3", [], bt_named(spec))], surfaces={"KPR-2": ["docs/a`b.md"]}), fill="-", next="none")
# ... and an active lane's bound brief: its `Predicted surface:` value is read
# once (lane_records.field reads the code spans; parse_surface takes the value
# as read), so ``src/a`b/**`` reserves `src/a`b/**` against a candidate the
# driver widened by `src/a`b/x` (revert: the brief read `src/ab/**` and
# fill=KPR-3:deliver dispatched beside it).
bt_brief_lane = child("KPR-2", BOTH, [rti(T(1), "src/kpr-2/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2"),
                                      brief(T(5), surface="`src/a`b/**`` · Shared files: `none", ticket="KPR-2")])
expect("fill r16: an active lane's brief over ``src/a`b/**`` holds a candidate widened by src/a`b/x",
       facts([bt_brief_lane, bt_ready("`src/z/**`")], surfaces={"KPR-3": ["src/a`b/x"]}), fill="-", next="none")
expect("fill r16: control, that brief beside a candidate widened by src/c/x fills",
       facts([bt_brief_lane, bt_ready("`src/z/**`")], surfaces={"KPR-3": ["src/c/x"]}), fill="KPR-3:deliver")
expect("fill r16: control, a mature candidate naming `docs/c.md` beside that lane fills",
       facts([bt_lane, child("KPR-3", [], bt_named("`docs/c.md`"))], surfaces={"KPR-2": ["docs/a`b.md"]}),
       fill="KPR-3:mature")
expect("fill: a mature candidate naming an absolute path has an unknown surface",
       facts([active("KPR-2"), child("KPR-3", [], [node(T(2), "# Spec Ready\n\nTicket: `KPR-3`\n\n- Spec: `/tmp/kpr-3.md`\n")])]),
       fill="-", next="none")
expect("fill: an active mature lane naming no artifact holds a ready deliver candidate back",
       facts([active("KPR-2", MAT, ["spec-ready"]), ready("KPR-3")]), fill="-", next="none")
expect("fill: no room at Concurrency", facts([active("KPR-2"), active("KPR-3"), ready("KPR-4")]), fill="-", next="none")
expect("excess: the lower-priority lane after a lowering (sprint: mature first out)",
       facts([active("KPR-2", MAT), active("KPR-3", DEL)], concurrency=1), excess="KPR-2", fill="-")
expect("excess: waterfall ranks mature over deliver",
       facts([active("KPR-2", MAT), active("KPR-3", DEL)], mode="waterfall", concurrency=1), excess="KPR-3")

# Pre-PR r2: the dependency exception belongs to the path's downstream end.
# The reviewer's repro: KPR-2 ready to deliver, downstream of an active mature
# lane KPR-4 (no upstreams of its own) through the completed KPR-3. Revert:
# KPR-4's vacuous exception let fill=KPR-2:deliver.
mat_lane = child("KPR-4", ["spec-ready"], both_named("KPR-4") + [claim(T(4), MAT, run=RUN, ticket="KPR-4")])
expect("fill: a downstream deliver never runs beside its upstream mature lane, through a completed intermediate (revert)",
       facts([ready("KPR-2"), merged("KPR-3"), mat_lane], edges={"KPR-2": ["KPR-3"], "KPR-3": ["KPR-4"]}),
       fill="-", next="none")
expect("fill: the same deliver with no path runs beside the mature lane",
       facts([ready("KPR-2"), merged("KPR-3"), mat_lane]), fill="KPR-2:deliver")
expect("fill: a downstream mature candidate beside its upstream mature lane, the done intermediate not spec-ready",
       facts([child("KPR-2", ["spec-ready"], [spec_ready(T(2), ticket="KPR-2")]), dict(merged("KPR-3"), labels=[]),
              mat_lane], edges={"KPR-2": ["KPR-3"], "KPR-3": ["KPR-4"]}), fill="-")  # KPR-3 lacks spec-ready: held
expect("fill: ... and with the completed intermediate spec-ready, eligible",
       facts([child("KPR-2", ["spec-ready"], both_named("KPR-2")),
              merged("KPR-3"), mat_lane], edges={"KPR-2": ["KPR-3"], "KPR-3": ["KPR-4"]}),
       fill="KPR-2:mature")

# Pre-PR r2: a mature resume takes its brief's reservation, never only the
# artifacts named so far. The reviewer's repro: the brief reserves the spec
# and plan directories, the gate comment names only the spec; an active lane
# over the plan directory holds the resume back (revert: next=resume).
plan_lane = child("KPR-2", BOTH, [rti(T(1), "docs/plans/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2")])
mat_resume = child("KPR-3", ["spec-ready"], [
    node(T(1), "# Spec Reviewing\n\nTicket: `KPR-3`\n\n- Spec: `docs/specs/kpr-3.md`\n"),
    claim(T(2), MAT, exit_state="RESUMABLE", exited=T(3), ticket="KPR-3"),
    brief(T(3), lane="mature", surface="docs/specs/kpr-3.md, docs/plans/** · Shared files: none", ticket="KPR-3")])
expect("fill: a mature resume's brief reservation holds it beside a lane over its plan directory (revert)",
       facts([plan_lane, mat_resume]), fill="-", next="none")
expect("fill: the same mature resume beside a lane elsewhere",
       facts([child("KPR-2", BOTH, [rti(T(1), "src/x/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2")]), mat_resume]),
       fill="KPR-3:resume")

# The lane-surface table: every lane kind's source, the most conservative § 5
# allows (unknown = None, ineligible beside any lane).
SPEC_RV = lambda t, path: node(T(1), "# Spec Reviewing\n\nTicket: `%s`\n\n- Spec: `%s`\n" % (t, path))  # noqa: E731
S = lambda *p, shared=False: {"patterns": list(p), "shared": shared}  # noqa: E731
# KPR-798: a surface the reader's parse passes through untouched carries its additive names key (none here).
SPX = lambda *p: dict(S(*p), names=[])  # noqa: E731
# The attempt a brief speaks for (pre-PR r4): parked RESUMABLE at T(2)-T(3),
# resumed by this run at T(4).
MPARK = claim(T(2), MAT, exit_state="RESUMABLE", exited=T(3), ticket="KPR-3")
DPARK = claim(T(2), DEL, exit_state="RESUMABLE", exited=T(3), ticket="KPR-3")
MRUN = claim(T(4), MAT, run=RUN, ticket="KPR-3")
DRUN = claim(T(4), DEL, run=RUN, ticket="KPR-3")
SURFACE_TABLE = [
    # label, child, kind, role, widen, want
    ("fresh mature, no artifact named", child("KPR-3"), "mature", "mature", {}, None),
    ("fresh mature, only the spec named: unknown (pre-PR r3; revert: the spec alone)",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md")]), "mature", "mature", {}, None),
    ("fresh mature, a non-repository path", child("KPR-3", [], [SPEC_RV("KPR-3", "/tmp/a.md")]), "mature", "mature", {},
     None),
    ("mature resume with a brief: brief UNION artifacts",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md"), MPARK, brief(T(3), lane="mature", surface="docs/plans/** · Shared files: none")]),
     "mature", "resume", {}, S("docs/plans/**", "docs/specs/a.md")),
    ("mature resume with a brief, no artifact named: the brief",
     child("KPR-3", [], [MPARK, brief(T(3), lane="mature", surface="docs/plans/** · Shared files: none")]), "mature", "resume", {},
     S("docs/plans/**")),
    ("mature resume with a brief, a non-repository artifact: unknown",
     child("KPR-3", [], [SPEC_RV("KPR-3", "~/a.md"), MPARK, brief(T(3), lane="mature", surface="docs/plans/** · Shared files: none")]),
     "mature", "resume", {}, None),
    ("mature resume, no brief surface, no rebuild: unknown (never the artifacts alone)",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md"), MPARK, brief(T(3), lane="mature")]), "mature", "resume", {},
     None),
    ("mature resume, no brief surface, a rebuild: rebuild UNION artifacts",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md"), rti(T(2), "docs/plans/**")], changed_paths=["docs/x.md"]),
     "mature", "resume", {}, S("docs/plans/**", "docs/x.md", "docs/specs/a.md")),
    ("active mature with a brief: artifacts UNION brief",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md"), MPARK, brief(T(3), lane="mature", surface="docs/plans/** · Shared files: none"),
                         MRUN]),
     "mature", "active", {}, S("docs/plans/**", "docs/specs/a.md")),
    ("active mature, only the spec named, no brief: unknown (pre-PR r3)",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md")]), "mature", "active", {}, None),
    ("active mature, neither: unknown", child("KPR-3"), "mature", "active", {}, None),
    ("deliver: the Predicted Surface, widened", child("KPR-3", BOTH, [rti(T(1), "src/a/**")]), "deliver", "deliver",
     {"KPR-3": ["src/b/**"]}, S("src/a/**", "src/b/**")),
    ("deliver, no Predicted Surface: unknown", child("KPR-3", BOTH), "deliver", "deliver", {}, None),
    ("deliver resume with a brief: the brief, widened",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, brief(T(3), surface="src/c/** · Shared files: none")]), "deliver", "resume",
     {"KPR-3": ["src/d/**"]}, S("src/c/**", "src/d/**")),
    ("deliver resume, no brief surface: the rebuild",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, brief(T(3))], changed_paths=["src/e.ts"]), "deliver", "resume", {},
     S("src/a/**", "src/e.ts")),
    ("deliver resume, the rebuild incomplete: unknown",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, brief(T(3))]), "deliver", "resume", {}, None),
    ("active deliver, a brief: the brief",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, brief(T(3), surface="src/c/** · Shared files: none"), DRUN]),
     "deliver", "active", {}, SPX("src/c/**")),
    ("active deliver, no brief: the Predicted Surface", child("KPR-3", BOTH, [rti(T(1), "src/a/**")]), "deliver", "active",
     {}, SPX("src/a/**")),
    ("unknown source: a lane with nothing recorded", child("KPR-3"), "deliver", "active", {}, None),
]
# Pre-PR r3: every mature phase x the artifacts named so far, for each role
# with no brief surface (a brief's reservation is the resume rule's, above).
# A mature lane's own surface is its spec AND plan paths (§ 5); the part named
# so far never stands for the whole. Each answer is written out.
#   phase                      named        mature   active   resume (no brief, no rebuild)
#   needs-spec                 none         unknown  unknown  unknown
#   needs-spec                 spec         unknown  unknown  unknown
#   spec-reviewing             spec         unknown  unknown  unknown
#   needs-plan (spec-ready)    spec         unknown  unknown  unknown
#   needs-plan                 spec (URL)   unknown  unknown  unknown
#   demoted after RTI          spec+plan    S+P      S+P      unknown
#   demoted after RTI          spec(URL)+P  P        P        unknown
#   demoted after RTI          spec+plan(URL) S      S        unknown
#   demoted after RTI          both URLs    unknown  unknown  unknown
SP, PP = "docs/specs/kpr-3.md", "docs/plans/kpr-3.md"
URL = "https://linear.app/doc/x"
PHASES = [
    ("needs-spec", [], [], None),
    ("needs-spec", [], [gate(T(1), "Spec Reviewing", SP, ticket="KPR-3")], None),
    ("spec-reviewing", [], [gate(T(1), "Spec Reviewing", SP, ticket="KPR-3")], None),
    ("needs-plan", ["spec-ready"], [gate(T(1), "Spec Ready", SP, ticket="KPR-3")], None),
    ("needs-plan, a URL spec", ["spec-ready"], [gate(T(1), "Spec Ready", URL, ticket="KPR-3")], None),
    ("demoted after RTI", ["spec-ready"], [gate(T(1), "Spec Ready", SP, ticket="KPR-3"),
                                           gate(T(2), "Ready To Implement", SP, PP, ticket="KPR-3")], S(SP, PP)),
    ("demoted after RTI, a URL spec", ["spec-ready"], [gate(T(2), "Ready To Implement", URL, PP, ticket="KPR-3")], S(PP)),
    ("demoted after RTI, a URL plan", ["spec-ready"], [gate(T(2), "Ready To Implement", SP, URL, ticket="KPR-3")], S(SP)),
    ("demoted after RTI, both URLs", ["spec-ready"], [gate(T(2), "Ready To Implement", URL, URL, ticket="KPR-3")], None),
]
for phase, labels, nodes, want in PHASES:
    for role, w in (("mature", want), ("active", want), ("resume", None)):
        SURFACE_TABLE.append(("mature phase %s, role %s" % (phase, role), child("KPR-3", labels, nodes), "mature", role,
                              {}, w))
# Pre-PR r4: a brief speaks only for its own lane's current attempt. Each row
# fails against the newest-brief reading (revert: the stale brief's surface).
MBRIEF = brief(T(3), lane="mature", surface="docs/specs/kpr-3.md, docs/plans/kpr-3.md · Shared files: none", ticket="KPR-3")
MDONE = claim(T(2), MAT, exit_state="completed", exited=T(3), ticket="KPR-3")
SURFACE_TABLE += [
    ("r4: active deliver behind an earlier mature brief: the Predicted Surface",
     child("KPR-3", BOTH, [MDONE, MBRIEF, rti(T(3), "src/shared/**"), DRUN]), "deliver", "active", {}, SPX("src/shared/**")),
    ("r4: active deliver behind a mature brief its parked attempt resumed: still the Predicted Surface",
     child("KPR-3", BOTH, [MPARK, MBRIEF, rti(T(3), "src/shared/**"), DRUN]), "deliver", "active", {}, SPX("src/shared/**")),
    ("r4: deliver resume whose newest brief is the mature lane's: the rebuild",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, MBRIEF], changed_paths=["src/e.ts"]), "deliver", "resume", {},
     S("src/a/**", "src/e.ts")),
    ("r4: deliver resume, a between-lanes brief: no brief surface (the rebuild)",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, brief(T(3), lane="between-lanes", surface="src/z/** · Shared files: none")],
           changed_paths=["src/e.ts"]), "deliver", "resume", {}, S("src/a/**", "src/e.ts")),
    ("r4: deliver resume, a brief with no readable lane: no brief surface (unknown without a rebuild)",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), DPARK, node(T(3), "# Continuation Brief\n\nPredicted surface: `src/z/** · Shared files: none`\n")]),
     "deliver", "resume", {}, None),
    ("r4: deliver resume, the brief inside no claim's span: no brief surface",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), brief(T(1), surface="src/z/** · Shared files: none"), DPARK], changed_paths=["src/e.ts"]),
     "deliver", "resume", {}, S("src/a/**", "src/e.ts")),
    ("r4: active deliver, an earlier attempt's brief beyond a mature lane: the Predicted Surface",
     child("KPR-3", BOTH, [claim(T(1), DEL, exit_state="RESUMABLE", exited=T(2), ticket="KPR-3"),
                           brief(T(2), surface="src/old/** · Shared files: none"), MPARK, rti(T(3), "src/a/**"), DRUN]),
     "deliver", "active", {}, SPX("src/a/**")),
    ("r4: active deliver, a completed attempt's brief: never resumed, the Predicted Surface",
     child("KPR-3", BOTH, [rti(T(1), "src/a/**"), claim(T(2), DEL, exit_state="completed", exited=T(3), ticket="KPR-3"),
                           brief(T(3), surface="src/old/** · Shared files: none"), DRUN]), "deliver", "active", {}, SPX("src/a/**")),
    ("r4: mature resume whose newest brief is a deliver one: never that reservation (unknown)",
     child("KPR-3", [], [SPEC_RV("KPR-3", "docs/specs/a.md"), MPARK, brief(T(3), surface="src/z/** · Shared files: none")]),
     "mature", "resume", {}, None),
]
# The reviewer's repro through the fill: an active deliver lane over
# src/shared/** whose newest brief is its earlier mature lane's never lets a
# deliver lane onto src/shared/** (revert: fill=KPR-4:deliver).
expect("fill r4: an active deliver lane keeps its surface behind an earlier mature brief",
       facts([child("KPR-2", BOTH, [claim(T(2), MAT, exit_state="completed", exited=T(3), ticket="KPR-2"),
                                    brief(T(3), lane="mature", surface="docs/specs/kpr-2.md, docs/plans/kpr-2.md · Shared files: none",
                                          ticket="KPR-2"),
                                    rti(T(3), "src/shared/**", ticket="KPR-2"), claim(T(4), DEL, run=RUN, ticket="KPR-2")]),
              child("KPR-4", BOTH, [rti(T(1), "src/shared/**", ticket="KPR-4")])]), fill="-", active="KPR-2")
for label, ch, kind, role, w, want in SURFACE_TABLE:
    COUNT[0] += 1
    got = es.lane_surface(ch, kind, role, w, repository="keepur/fixture")
    if got != want:
        FAILS.append("surface table: %s: got %r want %r" % (label, got, want))

# Pre-PR r11: a URL artifact against the audited repository (owner/name). A URL
# naming a file of THIS repository resolves to its path (every reading of the
# ref/path split, since a ref may hold `/`: the true path is always among
# them); one shown to be outside it (its text names no path in it) adds no
# path; any other URL makes the surface unknown (None): never a name counted
# and dropped. Each "unknown" row and each resolving row fails against the r10
# reader, which dropped every URL.
REPO = "keepur/fixture"
URL_TABLE = [
    ("a blob URL of this repository", "https://github.com/keepur/fixture/blob/main/docs/specs/a.md", REPO,
     ["docs/specs/a.md", "specs/a.md", "a.md"]),
    ("... at a ref holding a slash", "https://github.com/keepur/fixture/blob/epic/kpr-1/docs/a.md", REPO,
     ["kpr-1/docs/a.md", "docs/a.md", "a.md"]),
    ("... with a line anchor and a query", "https://github.com/keepur/fixture/blob/main/docs/a.md?plain=1#L3-L9", REPO,
     ["docs/a.md", "a.md"]),
    ("... owner/name in another case, the name with .git", "https://www.GitHub.com/Keepur/Fixture.git/blob/0123abc/x/y.md",
     REPO, ["x/y.md", "y.md"]),
    ("a tree URL of this repository (a directory)", "https://github.com/keepur/fixture/tree/main/docs/specs", REPO,
     ["docs/specs", "specs"]),
    ("a raw URL of this repository", "https://github.com/keepur/fixture/raw/main/docs/a.md", REPO, ["docs/a.md", "a.md"]),
    ("raw.githubusercontent.com", "https://raw.githubusercontent.com/keepur/fixture/main/docs/a.md", REPO,
     ["docs/a.md", "a.md"]),
    ("a GitHub Enterprise host, same owner/name", "https://ghe.example.com/keepur/fixture/blob/main/docs/a.md", REPO,
     ["docs/a.md", "a.md"]),
    ("another repository on github.com: outside", "https://github.com/keepur/other/blob/main/docs/a.md", REPO, []),
    ("another owner: outside", "https://github.com/someone/fixture/blob/main/docs/a.md", REPO, []),
    ("a Linear document: outside", "https://linear.app/keepur/document/spec-x-123", REPO, []),
    ("a Google document: outside", "https://docs.google.com/document/d/abc/edit", REPO, []),
    ("this repository's root: unknown", "https://github.com/keepur/fixture", REPO, None),
    ("a ref with no path: unknown", "https://github.com/keepur/fixture/blob/main", REPO, None),
    ("a pull request's files: unknown", "https://github.com/keepur/fixture/pull/12/files", REPO, None),
    ("a GitLab-style blob of this name: unknown", "https://gitlab.com/keepur/fixture/-/blob/main/docs/a.md", REPO, None),
    ("this repository mid-path (a code browser): unknown",
     "https://sourcegraph.com/github.com/keepur/fixture/-/blob/docs/a.md", REPO, None),
    ("this repository named in the query: unknown", "https://example.com/view?repo=keepur/fixture&path=docs/a.md", REPO,
     None),
    ("this repository percent-encoded: unknown", "https://example.com/r/keepur%2Ffixture/a.md", REPO, None),
    ("its GitHub Pages site: unknown", "https://keepur.github.io/fixture/specs/a.html", REPO, None),
    ("a path climbing out of the repository: unknown", "https://github.com/keepur/fixture/blob/main/../x.md", REPO, None),
    ("a non-http scheme: unknown", "file:///Users/x/fixture/docs/a.md", REPO, None),
    ("an ssh remote: unknown", "ssh://git@github.com/keepur/fixture.git", REPO, None),
    ("no audited repository: unknown", "https://linear.app/keepur/document/spec-x-123", None, None),
    ("an unreadable audited repository: unknown", "https://linear.app/keepur/document/spec-x-123", "keepur", None),
    # Pre-PR r15 (class H): percent-decoded strictly. An encoding that is no
    # UTF-8 does not read (revert: unquote's replacement placed the path
    # `docs/\ufffd.md`, a spelling no file has); a valid one still decodes.
    ("r15 a path percent-encoding no UTF-8: unknown", "https://github.com/keepur/fixture/blob/main/docs/%FF.md", REPO, None),
    ("r15 ... in the query: unknown", "https://github.com/keepur/fixture/blob/main/docs/a.md?x=%C3", REPO, None),
    ("r15 a valid percent-encoding decodes", "https://github.com/keepur/fixture/blob/main/docs/caf%C3%A9.md", REPO,
     ["docs/caf\u00e9.md", "caf\u00e9.md"]),
]
for label, url, repo, want in URL_TABLE:
    COUNT[0] += 1
    got = es.url_paths(url, repo)
    if got != want:
        FAILS.append("r11 url_paths: %s: got %r want %r" % (label, got, want))
# ... and through the surface: a URL spec and a local plan, the role mature.
URL_RTI = [gate(T(2), "Ready To Implement", "https://github.com/keepur/fixture/blob/main/docs/specs/kpr-3.md", PP,
                ticket="KPR-3")]
for label, repo, want in (
        ("this repository's URL resolves", REPO, S("docs/specs/kpr-3.md", "specs/kpr-3.md", "kpr-3.md", PP)),
        ("no audited repository: unknown", None, None)):
    COUNT[0] += 1
    got = es.lane_surface(child("KPR-3", ["spec-ready"], URL_RTI), "mature", "mature", {}, repository=repo)
    if got != want:
        FAILS.append("r11 surface: %s: got %r want %r" % (label, got, want))

# none / judge / escalate precedence, and the hotfix cases.
expect("hotfix beside eligible work: that work, with escalate=", facts([hotfix("KPR-2"), ready("KPR-3")]),
       next="deliver", escalate="KPR-2:hotfix")
expect("hotfix beside an unknown child: judge, with escalate=", facts([hotfix("KPR-2"), unknown("KPR-3")]),
       next="judge", escalate="KPR-2:hotfix", judge="KPR-3:off-vocabulary")
expect("hotfix with a live claim is still hotfix",
       facts([child("KPR-2", ["hotfix"], [claim(T(15), DEL, ticket="KPR-2")])], alive={}), next="escalate")
expect("judge before escalate before none", facts([unknown("KPR-2"), hotfix("KPR-3")]), next="judge")
LIVE = claim(T(15), DEL)
expect("none: every child owned", facts([child("KPR-2", BOTH, [LIVE]), child("KPR-3", BOTH + ["blocked"]),
                                         child("KPR-4", BOTH, blockers=["KPR-9"])],
                                        alive={LIVE["id"]: True}), next="none", judge="-")

# The catch-all: every residue reason answers judge, never none or a dispatch.
RESIDUE = {
    "tree-label": child("KPR-2", ["ready-to-land"]),
    "off-vocabulary": unknown("KPR-2"),
    "human-replied": child("KPR-2", ["spec-ready"], [claim(T(2), MAT, exit_state="awaiting-human", exited=T(3)), human(T(4))]),
    "demotion-unspanned": child("KPR-2", BOTH, [claim(T(2), DEL, exit_state="RESUMABLE", exited=T(3)), demotion(T(4), "needs-spec")]),
    "readiness-stripped": child("KPR-2", ["spec-ready"], [claim(T(2), DEL, exit_state="RESUMABLE", exited=T(3))]),
    "dependency-cleared": child("KPR-2", ["spec-ready"], [claim(T(2), MAT, exit_state="blocked-dependency", exited=T(3))]),
    "signoff-unread": child("KPR-2", ["needs-human-spec", "spec-ready"]),
    "demotion-unread": child("KPR-2", [], [claim(T(2), MAT, exit_state="demoted", exited=T(3))]),
    "blocked-unlabelled": child("KPR-2", BOTH, [claim(T(2), DEL, exit_state="blocked", exited=T(3))]),
    "unclassified": child("KPR-2", BOTH, [claim(T(2), DEL, exit_state="blocked-dependency", exited=T(3))]),
}
for reason, ch in RESIDUE.items():
    expect("catch-all: %s -> judge (revert: an unknown child answering no)" % reason, facts([ch, merged("KPR-3")]),
           next="judge", judge="KPR-2:%s" % reason, fill="-")
for name, ch in (("parked deliver lane", parked("KPR-2", DEL, ["spec-ready"])),
                 ("crashed lane", child("KPR-2", ["spec-ready"], [claim(T(2), DEL)])),
                 ("merge-awaiting child", child("KPR-2", ["spec-ready"], [claim(T(2), DEL, exit_state="completed", exited=T(3))])),
                 ("completed mature claim", child("KPR-2", ["spec-ready"], [claim(T(2), MAT, exit_state="completed", exited=T(3))]))):
    expect("readiness strip: a %s -> judge, never none, a lane, resume or merge" % name, facts([ch]),
           next="judge", judge="KPR-2:readiness-stripped", fill="-")
expect("readiness strip with no lane claim -> mature", facts([child("KPR-2", ["spec-ready"])]), next="mature")
expect("readiness strip after a no-progress release -> mature",
       facts([child("KPR-2", ["spec-ready"], [claim(T(2), DEL, exit_state="released-no-op", exited=T(3))])]), next="mature")
expect("readiness strip on a parked mature lane -> resume", facts([parked("KPR-2", MAT, ["spec-ready"])]), next="resume")
expect("a takeover-released lane with progress is a resume, not new work (revert)",
       facts([child("KPR-2", BOTH, [rti(T(1)), claim(T(2), DEL, exit_state="released-no-op", exited=T(4)), chk(T(3))])]),
       next="resume", ticket="KPR-2")
expect("blocked-dependency with an open blocker is never mature (revert)",
       facts([child("KPR-2", ["spec-ready"], [claim(T(2), MAT, exit_state="blocked-dependency", exited=T(3))], blockers=["KPR-9"])]),
       next="none", fill="-")
expect("awaiting-human is never mature (revert)",
       facts([child("KPR-2", ["spec-ready"], [claim(T(2), MAT, exit_state="awaiting-human", exited=T(3))])]), next="none")

# Every guard answer is mapped.
for label, f in (("block", facts([ceiling("KPR-2")])), ("merge", facts([to_merge("KPR-2")])),
                 ("resume", facts([parked("KPR-2")])), ("mature", facts([mature_ready("KPR-2")])),
                 ("clear-label", facts([], epic(["epic-signed-off", "coherence-pending"]))),
                 ("coherence-review", facts([], clean=False, unregistered=["abc"]))):
    expect_guard("guard maps %s" % label, f, next=label)
if set(GUARD) - GUARD_SEEN:
    FAILS.append("--guard answers never exercised: %s" % sorted(set(GUARD) - GUARD_SEEN))

# Pre-PR r2: the batched children read is held under half Linear's complexity
# ceiling by its documented rule (fake-linear-tree.py's query_cost), so a
# fuller epic than KPR-772 is never refused (revert: the 25/100/100/50
# windows cost ~25,900).
import importlib.util  # noqa: E402
import epic_step_gather as gather  # noqa: E402


def full_refs(refs):
    """A fake `for-each-ref --format=%(refname)` answer: each non-empty line
    of a branch list as refs/heads/<name> (pre-PR r32: changed_paths reads
    full ref names)."""
    import re as _re
    return _re.sub(r"(?m)^(?=.)", "refs/heads/", refs)


_REAL_GQL = gather.gql  # the real reader (pre-PR r16 tests; the tables below replace it)
_spec = importlib.util.spec_from_file_location("flt", os.path.join(HERE, "fixtures", "fake-linear-tree.py"))
flt = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(flt)
for name, q in (("children", gather.CHILDREN), ("history", gather.HISTORY)):
    COUNT[0] += 1
    cost = flt.query_cost(flt.Parser(flt.tokens(q), {"id": "KPR-1", "after": None}).document()[1])
    if not cost <= gather.MAX_QUERY_COST <= gather.LINEAR_COMPLEXITY_CEILING // 2:
        FAILS.append("the %s read costs %.1f by Linear's documented rule, over %d" % (name, cost, gather.MAX_QUERY_COST))

# Pre-PR r7: the gatherer canonicalizes the ticket ids it parses — a root's
# `dependent:kpr-5` hold holds sub-epic KPR-5, and --surface / --park-incomplete
# keys match the tracker's ids (revert: the hold dropped, the keys never matched).
COUNT[0] += 1
rows = [["k1", "tree"], ["k2", "dependent:kpr-5"], ["k3", "dependent:KPR-6"]]
if gather.own_holds(rows, "KPR-5") != [["k1", "tree"], ["k2", "dependent:kpr-5"]]:
    FAILS.append("own_holds: a lower-case dependent scope must hold its sub-epic: %r" % (gather.own_holds(rows, "KPR-5"),))
COUNT[0] += 1
_, o = gather.parse(["KPR-1", "--run", "r", "--repo", ".", "--surface", "kpr-2=src/**", "--park-incomplete", "kpr-3,KPR-4"])
if o["surfaces"] != {"KPR-2": ["src/**"]} or o["park"] != ["KPR-3", "KPR-4"]:
    FAILS.append("parse: --surface and --park-incomplete keys must be canonical ticket ids: %r" % (o,))
# Pre-PR r11 (finding 1's class: a name dropped in a form the reader does not
# take): a --surface or --park-incomplete ticket that is not a ticket id is a
# usage error (exit 2), never a name that silently binds no child (revert: the
# widening or the reservation was dropped, so the lane read narrower).
for flag, value in (("--surface", "KPR 2=src/**"), ("--surface", "kpr2=src/**"), ("--surface", "src/**"),
                    ("--park-incomplete", "KPR-3;KPR-4"), ("--park-incomplete", "KPR-3 KPR-4"),
                    ("--park-incomplete", "https://linear.app/x/issue/KPR-3")):
    COUNT[0] += 1
    try:
        gather.parse(["KPR-1", "--run", "r", "--repo", ".", flag, value])
        FAILS.append("r11 parse: %s %r must be a usage error" % (flag, value))
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r11 parse: %s %r: exit %d" % (flag, value, e.code))
COUNT[0] += 1
_, o = gather.parse(["KPR-1", "--run", "r", "--repo", ".", "--park-incomplete", "KPR-3, kpr-4", "--surface", " KPR-2=src/**"])
if o["park"] != ["KPR-3", "KPR-4"] or o["surfaces"] != {"KPR-2": ["src/**"]}:
    FAILS.append("r11 parse: blanks around a ticket id still read: %r" % (o,))

# Pre-PR r9: row 1's oldest-ready order is the completed claim's `Exited at`.
# One that does not read beside another ready child is a failed read (exit 2;
# revert: its creation stood in for it and merged it first); a lone ready
# child needs no order and merges.
unread_exit = lambda cid: child(cid, BOTH, [rti(T(1)), claim(T(2), DEL, exit_state="completed", exited="soon", ticket=cid)])  # noqa: E731
COUNT[0] += 1
try:
    a = select(facts([to_merge("KPR-2", d=9), unread_exit("KPR-3")]))
    FAILS.append("r9 oldest-ready over an unreadable Exited at must be a failed read: %r" % (a,))
except ValueError:
    pass
expect("r9 a lone ready child with an unreadable Exited at merges", facts([unread_exit("KPR-3")]), next="merge", ticket="KPR-3")
# ... and the readable order is by instant, never by string (revert: the
# `.500Z` exit sorted before the earlier `Z` one).
half = lambda cid, at: child(cid, BOTH, [rti(T(1)), claim(T(2), DEL, exit_state="completed", exited=at, ticket=cid)])  # noqa: E731
expect("r9 oldest-ready by instant", facts([half("KPR-2", "2026-10-04T00:00:00.500Z"), half("KPR-3", "2026-10-04T00:00:00Z")]),
       next="merge", ticket="KPR-3")
# The newest Ready To Implement is the newest instant, and one whose
# createdAt does not read is a failed read (revert: it sorted first, unread).
COUNT[0] += 1
rtis = [rti("2026-10-04T00:00:00.500Z", "src/b/**"), rti("2026-10-04T00:00:00Z", "src/a/**")]
if (es.rti_surface(rtis) or {}).get("patterns") != ["src/b/**"]:
    FAILS.append("r9 the newest Ready To Implement by instant: %r" % (es.rti_surface(rtis),))
COUNT[0] += 1
try:
    es.rti_surface([rti("soon", "src/b/**"), rti(T(1), "src/a/**")])
    FAILS.append("r9 a Ready To Implement whose createdAt does not read must be a failed read")
except ValueError:
    pass

# KPR-905: rti_surface over real Ready To Implement bodies (§ Problem). A
# surface reads `shared=false` only from an explicit `none`/`-` clause on its
# line; a clause carried on a following sub-bullet is no clause (revert:
# KPR-830's line read `shared=false`, the fail-open the field check missed).
def rti_body(text):
    return node(T(1), "# Ready To Implement\n\nTicket: `KPR-9`\n\n## Review Evidence\n\n%s\n- Routing substitutions: none\n" % text)


RTI_BODIES = [
    ("KPR-830 (the clause on the next sub-bullet) is unknown",
     "- Predicted Surface (the union over the final rounds): `services/widget/src/**`, `services/widget/schemas/**`, "
     "`services/widget/apps/operator/**`, `services/widget/*.md`, `dev-skills/**`.\n"
     "  - Shared files: the reason registry, the store and dispatch type contracts, the operator policy, and the plugin "
     "and marketplace metadata.\n  - Shared-file flag: yes.", None),
    ("KPR-831 (`. Shared files:`) reads shared",
     "- Predicted Surface: `services/widget/{apps/deployer,src,scripts,schemas,config,conformance,docs}/**`, "
     "`services/widget/*.{json,md,ts}`, `.github/{scripts,workflows}/**`. Shared files: package manifests/lockfiles, "
     "auth configuration, schemas, conformance fixtures, CI maps.",
     {"patterns": ["services/widget/{apps/deployer", "src", "scripts", "schemas", "config", "conformance", "docs}/**",
                   "services/widget/*.{json", "md", "ts}", ".github/{scripts", "workflows}/**"], "shared": True, "names": ["package manifests/lockfiles, auth configuration, schemas, conformance fixtures, CI maps."]}),
    ("KPR-664 (`. Shared files: none.`) reads unshared",
     "- Predicted Surface: `services/hive/src/deployment/**` (including `testing/` and its `*.test.ts`) and "
     "`services/hive/docs/epics/kpr-462/kpr-463-operations.md`. Shared files: none.",
     {"patterns": ["services/hive/src/deployment/**", "services/hive/docs/epics/kpr-462/kpr-463-operations.md"],
      "shared": False, "names": []}),
]
# KPR-905 § 1: the line's bullet is optional and its label may be bold, the
# colon inside or outside (revert: these real lines read unknown and never
# paired). The label still opens its line, and a value carried on following
# lines is empty: unknown.
RTI_BODIES += [
    ("KPR-889 (`- **…:**`, `. Shared files:`) reads shared",
     "- **Predicted Surface:** `services/hive/**`, `services/beekeeper/**`, `services/widget/**`, `solutions/dodi/**`. "
     "Shared files: the Dodi plugin manifest; Hive's server catalog, runner, Lane B inventory and grant validation; "
     "posture and CLAUDE docs; and KPR-890's tier mapping if 890 has landed.",
     {"patterns": ["services/hive/**", "services/beekeeper/**", "services/widget/**", "solutions/dodi/**"], "shared": True, "names": ["the Dodi plugin manifest; Hive's server catalog, runner, Lane B inventory and grant validation; posture and CLAUDE docs; and KPR-890's tier mapping if 890 has landed."]}),
    ("KPR-832 (unbulleted bold) reads shared",
     "**Predicted Surface:** `services/widget/apps/operator/**`, `services/widget/src/**`, "
     "`services/widget/config/auth/**`, `services/widget/conformance/mcp/**`, `services/widget/docs/**`. Shared files: "
     "the operator manifests, lockfiles and policy schema; the key-roles config; the conformance JSON if it is extended.",
     {"patterns": ["services/widget/apps/operator/**", "services/widget/src/**", "services/widget/config/auth/**",
                   "services/widget/conformance/mcp/**", "services/widget/docs/**"], "shared": True, "names": ["the operator manifests, lockfiles and policy schema; the key-roles config; the conformance JSON if it is extended."]}),
    ("KPR-891 (`possibly <pattern>`) reads shared, the hedged pattern included",
     "- **Predicted Surface:** `services/hive/src/**`, `services/hive/{setup,scripts,docs}/**`, `services/hive/*.md`, "
     "possibly `services/hive/package*.json`. Shared files: boot wiring, config and type contracts, Slack scope "
     "declarations, the setup manifest, the boot-order guard, and the package manifests and lockfile if a dependency is added.",
     {"patterns": ["services/hive/src/**", "services/hive/{setup", "scripts", "docs}/**", "services/hive/*.md",
                   "services/hive/package*.json"], "shared": True, "names": ["boot wiring, config and type contracts, Slack scope declarations, the setup manifest, the boot-order guard, and the package manifests and lockfile if a dependency is added."]}),
    ("KPR-717 (`* **…:**`, `· shared files:`) reads shared",
     "* **Predicted Surface:** `services/widget/src/projection/**`, `services/widget/CLAUDE.md`, "
     "`services/widget/src/worker/*linear*.test.ts`, `services/widget/src/daemon-*.test.ts` · shared files: "
     "`services/widget/CLAUDE.md`",
     {"patterns": ["services/widget/src/projection/**", "services/widget/CLAUDE.md",
                   "services/widget/src/worker/*linear*.test.ts", "services/widget/src/daemon-*.test.ts"], "shared": True, "names": ["services/widget/CLAUDE.md"]}),
    ("KPR-662 (bold, `· shared files: none`) reads unshared",
     "- **Predicted Surface:** `services/hive/src/deployment/**`, `services/hive/docs/epics/kpr-462/**` · shared files: none",
     {"patterns": ["services/hive/src/deployment/**", "services/hive/docs/epics/kpr-462/**"], "shared": False, "names": []}),
    ("KPR-735 (unbulleted plain, `· shared:`) reads shared",
     "Predicted Surface: services/widget/src/**, services/widget/apps/operator/src/**, services/widget/schemas/mcp/**, "
     "services/widget/conformance/mcp/**, services/widget/docs/specs/** · shared: MCP schemas, conformance fixtures, "
     "MCP surface spec.",
     {"patterns": ["services/widget/src/**", "services/widget/apps/operator/src/**", "services/widget/schemas/mcp/**",
                   "services/widget/conformance/mcp/**", "services/widget/docs/specs/**"], "shared": True, "names": ["MCP schemas, conformance fixtures, MCP surface spec."]}),
    ("KPR-726 (`· shared file:`) reads shared",
     "* **Predicted Surface:** `services/widget/src/projection/**`, `services/widget/CLAUDE.md` · shared file: "
     "`services/widget/CLAUDE.md`",
     {"patterns": ["services/widget/src/projection/**", "services/widget/CLAUDE.md"], "shared": True, "names": ["services/widget/CLAUDE.md"]}),
    ("KPR-548's noted bold label with a template value reads",
     "**Predicted Surface (union):** `services/widget/src/router/**` · Shared files: `none`",
     {"patterns": ["services/widget/src/router/**"], "shared": False, "names": []}),
    ("the colon outside the bold reads", "**Predicted Surface**: `src/a/**` · Shared files: `none`",
     {"patterns": ["src/a/**"], "shared": False, "names": []}),
    ("KPR-674 (`Shared-file flag:`) is unknown",
     "- **Predicted Surface:** `services/widget/src/fsm/**` (`lane-literal.test.ts`, `digest-validators.ts`) and "
     "`services/widget/src/worker/**` (new `validator-site-cause.ts`, `rejection-line.ts` and its test, "
     "`worker-manager.ts`, and possibly its test). Shared-file flag: no. Hotspot: `src/worker/worker-manager.ts`, so "
     "this lane is serialized against KPR-673's deliver lane if that lane edits it.", None),
    ("KPR-715 (a mid-line label) is unknown",
     "- Delivery tier: `standard` (no needs-capable-delivery). Predicted Surface: "
     "`services/widget/schemas/reason-registry.json`, `src/registry/registry.test.ts`, the KPR-704 spec.", None),
    ("KPR-673 (an empty bold value, the globs on sub-bullets) is unknown",
     "- **Predicted Surface:**\n  - `services/widget/src/{fsm,worker,scheduler}/**`\n"
     "  - `services/widget/src/store/**` (tests only)\n  - `services/widget/conformance/**` · Shared files: none", None),
]
# Pre-PR r1: only a parenthesized note stands between the label and its
# colon, so an earlier prose line that opens with the label's words is no
# label and the genuine field decides (revert: the prose line's example read
# `shared=false` and the lane paired beside a shared one).
RTI_BODIES += [
    ("earlier prose opening with the label's words never decides",
     "Predicted Surface examples use this notation: `src/example/**` · Shared files: none\n"
     "- Predicted Surface (from the plan reviewer; the union over chunks' final rounds): `src/a/**` · Shared files: "
     "`package.json`", {"patterns": ["src/a/**"], "shared": True, "names": ["package.json"]}),
    ("... nor earlier bold prose",
     "**Predicted Surface example:** `src/example/**` · Shared files: none\n"
     "**Predicted Surface:** `src/a/**`. Shared files: the lockfile.", {"patterns": ["src/a/**"], "shared": True, "names": ["the lockfile."]}),
]
for label, text, want in RTI_BODIES:
    COUNT[0] += 1
    got = es.rti_surface([rti_body(text)])
    if got != want:
        FAILS.append("KPR-905 rti_surface: %s: got %r want %r" % (label, got, want))

# Pre-PR r9 (finding 1): a resume's brief surface keeps its shared files, so a
# resume and an active lane that both declare shared files never pair
# (revert: the brief's ` · Shared files:` segment was cut and the resume
# filled beside the active lane).
sh_active = child("KPR-2", BOTH, [rti(T(1), "src/kpr-2/**", shared="package.json"), claim(T(4), DEL, run=RUN, ticket="KPR-2")])
sh_resume = child("KPR-3", BOTH, [rti(T(1), "src/kpr-3/**"), claim(T(2), DEL, exit_state="RESUMABLE", exited=T(3), ticket="KPR-3"),
                                  brief(T(3), surface="src/kpr-3/** · Shared files: package.json", ticket="KPR-3")])
expect("r9 a resume sharing files with an active lane never fills", facts([sh_active, sh_resume]), fill="-", next="none",
       asked="-")
nosh_resume = child("KPR-3", BOTH, [rti(T(1), "src/kpr-3/**"), claim(T(2), DEL, exit_state="RESUMABLE", exited=T(3), ticket="KPR-3"),
                                    brief(T(3), surface="src/kpr-3/** · Shared files: none", ticket="KPR-3")])
expect("r9 ... and without shared files it fills", facts([sh_active, nosh_resume]), fill="KPR-3:resume", next="resume")

# Pre-PR r9: the gatherer's ceiling reads the history when the streak does not
# read without it (an undecidable attempt behind an unblock is never reached;
# revert: exit 2 before the history was read), and is a failed read when it
# still does not read; a decidable streak below the ceiling reads no history.
def cause_nodes(cause):  # a RESUMABLE attempt that crossed no seam (implementing is never countable)
    return [claim(T(1, 1), DEL, exit_state="RESUMABLE", exited=T(1, 3), ticket="KPR-5"),
            brief(T(1, 2), seam="implementing", cause=cause, ticket="KPR-5")]
reads = []
def history_of(removals):
    def read(ticket):
        reads.append(ticket)
        return [{"id": "h1", "createdAt": at, "addedLabels": [], "removedLabels": [{"name": "blocked"}]} for at in removals]
    return read
for label, nodes, removals, want, want_reads in (
        ("undecidable, unblocked after it", cause_nodes("stallled"), [T(2)], False, 1),
        ("decidable below the ceiling", cause_nodes("stalled"), [], False, 0)):
    COUNT[0] += 1
    reads[:] = []
    gather.read_history = history_of(removals)
    got = gather.at_ceiling("KPR-5", nodes, 3)
    if (got, len(reads)) != (want, want_reads):
        FAILS.append("r9 at_ceiling %s: got %r after %d history reads" % (label, got, len(reads)))
COUNT[0] += 1
gather.read_history = history_of([])
try:
    gather.at_ceiling("KPR-5", cause_nodes("stallled"), 3)
    FAILS.append("r9 at_ceiling over an undecidable attempt the streak reaches must be a failed read")
except ValueError:
    pass
# Linear's state types are a closed vocabulary: a type outside it is a partial
# read (revert: a child read as open work, a blocker as open, an epic live);
# `duplicate` is read as Linear answers it.
def children_page(child_state="started", epic_state="started", rel_state="completed"):
    return lambda q, v: {"issue": {"identifier": "KPR-1", "state": {"type": epic_state}, "children": {
        "pageInfo": {"hasNextPage": False, "endCursor": None},
        "nodes": [{"identifier": "KPR-2", "state": {"type": child_state},
                   "labels": {"pageInfo": {"hasNextPage": False}, "nodes": []},
                   "inverseRelations": {"pageInfo": {"hasNextPage": False},
                                        "nodes": [{"type": "blocks", "issue": {"identifier": "KPR-3", "state": {"type": rel_state}}}]},
                   "comments": {"pageInfo": {"hasNextPage": False}, "nodes": []}}]}}}
for kw in ({"child_state": "garbled"}, {"epic_state": "Completed"}, {"rel_state": ""}, {"child_state": None}):
    COUNT[0] += 1
    gather.gql = children_page(**kw)
    try:
        gather.read_children("KPR-1")
        FAILS.append("r9 read_children with %r must be a partial read" % (kw,))
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r9 read_children with %r: exit %d" % (kw, e.code))
COUNT[0] += 1
gather.gql = children_page(child_state="duplicate", rel_state="duplicate")
if gather.read_children("KPR-1")[1][0]["state"] != "duplicate":
    FAILS.append("r9 read_children: a duplicate child reads as Linear answers it")
# Pre-PR r10 (class E): a child's label and relation node lists are read by
# their shape. A list that is not a list (`{}` and `""` iterate as nothing), or
# an element that is not an object, is a partial read (revert: no labels and
# no blockers, so a blocked child read as dispatchable work).
def children_with(field, value):
    def page(q, v):
        d = children_page()(q, v)
        d["issue"]["children"]["nodes"][0][field]["nodes"] = value
        return d
    return page
for field, value in (("labels", {}), ("labels", ""), ("labels", None), ("labels", ["blocked"]),
                     ("labels", [{"name": ""}]), ("labels", [{"name": None}]),
                     ("inverseRelations", {}), ("inverseRelations", ""), ("inverseRelations", ["blocks"])):
    COUNT[0] += 1
    gather.gql = children_with(field, value)
    try:
        gather.read_children("KPR-1")
        FAILS.append("r10 read_children with %s.nodes=%r must be a partial read" % (field, value))
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r10 read_children with %s.nodes=%r: exit %d" % (field, value, e.code))
COUNT[0] += 1
gather.gql = children_with("labels", [{"name": "blocked"}])
if gather.read_children("KPR-1")[1][0]["labels"] != ["blocked"]:
    FAILS.append("r10 read_children: a readable label list still reads")
# Pre-PR r11: the gatherer hands select the audited repository (coherence's
# fact.repository), which a mature lane's artifact URLs resolve against
# (revert: no repository fact, so every artifact URL was dropped).
COHERENCE = ("clean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=none\n"
             "fact.unresolved=none\nfact.merged=0\n")
ANSWERS = {("epic-tree.sh", "kind"): "flat-epic\n", ("epic-tree.sh", "labels"): "epic-signed-off\n",
           ("tree-step.sh", "coherence"): COHERENCE, ("register-kind.sh", "mode"): "mode=sprint\nconcurrency=2\nfaults=none\nheld=none\norder=none\n",
           ("register-kind.sh", "capacity"): "newest-gate=-\n"}
saved = (gather.script, gather.read_children)
gather.script = lambda name, *args, ok=(0,): (0, ANSWERS[(name, args[0])])
gather.read_children = lambda epic: ("started", [])
COUNT[0] += 1
try:
    got = gather.gather("KPR-1", {"run": RUN, "repo": ".", "surfaces": {}, "park": [], "ceiling": 3}).get("repository")
    if got != "keepur/fixture":
        FAILS.append("r11 gather: the audited repository is not a select fact: %r" % (got,))
finally:
    gather.script, gather.read_children = saved
# A bound brief whose `Ticket / lane:` is present but names no lane, or whose
# `Predicted surface:` is present but does not parse, is an unknown surface,
# never the narrower Ready To Implement one (revert: the brief was skipped as
# laneless, or its surface read absent, and a candidate filled beside it); a
# brief with no lane field at all is laneless (legacy) and falls back.
def active_with(b):
    return child("KPR-2", BOTH, [rti(T(1), "src/kpr-2/**"), claim(T(4), DEL, run=RUN, ticket="KPR-2"), b])
for label, b in (("an unreadable lane", brief(T(5), lane="delivr", surface="src/** · Shared files: none", ticket="KPR-2")),
                 ("a surface that does not parse", brief(T(5), surface="n/a", ticket="KPR-2"))):
    expect("r9 an active lane's bound brief with %s holds the fill" % label, facts([active_with(b), ready("KPR-3")]),
           fill="-", asked="-")
legacy = node(T(5), "# Continuation Brief\n\nEpic: `KPR-1` · Session run id: `%s` · Exit: `RESUMABLE`\n\nPredicted surface: `src/** · Shared files: none`\n" % RUN)
expect("r9 a laneless (legacy) brief still falls back", facts([active_with(legacy), ready("KPR-3")]), fill="KPR-3:deliver")

# The pure CLI: exit 2 on a missing fact, an answer otherwise.
cli = lambda f, *a: subprocess.run([sys.executable, os.path.join(SRC, "epic_step.py"), "select-of"] + list(a),  # noqa: E731
                                   input=json.dumps(f), capture_output=True, text=True)
r = cli(facts([ready("KPR-2")]))
if r.returncode != 2 or r.stdout or "missing fact confirm KPR-2 plain" not in r.stderr:
    FAILS.append("select-of: an unconfirmed candidate must exit 2: %r" % (r,))
f = facts([ready("KPR-2")])
f["confirm"]["KPR-2:plain"] = [True, []]
r = cli(f, "--guard")
if r.returncode != 0 or not r.stdout.startswith("eligible=yes\nescalate=-\nnext=deliver\nticket=KPR-2\n"):
    FAILS.append("select-of --guard: %r" % (r,))

# Pre-PR r16 (class H), the gatherer's reads. Every Linear answer is read
# strictly (a JSON escape naming a lone surrogate is a failed read, exit 2),
# and a fact the classes decide on spelled with U+FFFD is no fact: a `blocked`
# label or a `blocks` relation spelled with one read as none (revert: the
# child read as unblocked, dispatchable work).
def r16_exit(label, thunk):
    COUNT[0] += 1
    try:
        thunk()
        FAILS.append("r16 %s must be a failed read (exit 2)" % label)
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r16 %s: exit %d" % (label, e.code))


def children_r16(edit):
    def page(q, v):
        d = children_page()(q, v)
        edit(d["issue"]["children"]["nodes"][0])
        return d
    return page


saved_gql = gather.gql
try:
    for label, edit in (
            ("read_children: a label spelled with U+FFFD", lambda n: n["labels"].update(nodes=[{"name": "blocked\ufffd"}])),
            ("read_children: a relation type spelled with U+FFFD",
             lambda n: n["inverseRelations"]["nodes"][0].update(type="blocks\ufffd")),
            ("read_children: a blocker id spelled with U+FFFD",
             lambda n: n["inverseRelations"]["nodes"][0]["issue"].update(identifier="KPR-3\ufffd")),
            ("read_children: a claim whose header holds U+FFFD",
             lambda n: n["comments"].update(nodes=[{"id": "c1", "createdAt": T(1), "updatedAt": T(1),
                                                    "body": "# Ticket Cl\ufffdim\n\n- Exit state: `<open>`\n"}]))):
        gather.gql = children_r16(edit)
        r16_exit(label, lambda: gather.read_children("KPR-1"))
    # Pre-PR r17 (the one read gate, the whole page): a deciding field's value
    # holding U+FFFD is a failed read, wherever the page holds it; so (pre-PR
    # r19, the one id rule) is an id span holding whitespace.
    for label, body in (("a deciding field value holding U+FFFD", "# Lane Checkpoint\n\n- Run id: `r\ufffd1`\n"),
                        ("r19: a checkpoint's run span holding whitespace", "# Lane Checkpoint\n\n- Run id: `r1 `\n"),
                        ("r19: a claim's run span holding whitespace", "# Ticket Claim\n\n- Session run id: ` r1`\n")):
        gather.gql = children_r16(lambda n, body=body: n["comments"].update(
            nodes=[{"id": "c1", "createdAt": T(1), "updatedAt": T(1), "body": body}]))
        r16_exit("r17 read_children: %s" % label, lambda: gather.read_children("KPR-1"))
    # Driver Ruling 9 (pre-PR r19): a header or a deciding field key in a
    # lookalike spelling is no such header or key, read as prose (r17/r18
    # asserted a failed read; changed: the page reads, the comment kept whole).
    for body in ("# Ticket Cl\u0430im\n\n- Exit state: `<open>`\n", "# Ticket Claim\n\n- Exit st\u0430te: `<open>`\n"):
        gather.gql = children_r16(lambda n, body=body: n["comments"].update(
            nodes=[{"id": "c1", "createdAt": T(1), "updatedAt": T(1), "body": body}]))
        COUNT[0] += 1
        try:
            got = gather.read_children("KPR-1")[1][0]["comments"][0]["body"]
        except BaseException as e:  # noqa: BLE001
            got = repr(e)
        if got != body:
            FAILS.append("r19 read_children: a lookalike spelling %r reads as prose (got %r)" % (body, got[:120]))
    # Pre-PR r18 (finding 3, r17's prose rule overturned): prose holds any
    # valid Unicode, U+FFFD included: a word in one script, a Turkish, Greek,
    # mathematical or ligature word, a mixed-script word.
    for body in ("# Lane Checkpoint\n\nprose, caf\u00e9", "# Lane Checkpoint\n\nprose with \ufffd in it",
                 "# Lane Checkpoint\n\nthe p\u0430rk is done", "# Lane Checkpoint\n\n\u00e7al\u0131\u015ft\u0131r \u03b1x \ufb02ag",
                 "Thanks, the \u00e7al\u0131\u015ft\u0131r run worked (\U0001d44e\U0001d465)."):
        gather.gql = children_r16(lambda n, body=body: n["comments"].update(
            nodes=[{"id": "c1", "createdAt": T(1), "updatedAt": T(1), "body": body}]))
        COUNT[0] += 1
        try:
            got = gather.read_children("KPR-1")[1][0]["comments"][0]["body"]
        except BaseException as e:  # noqa: BLE001
            got = repr(e)
        if got != body:
            FAILS.append("r18 read_children: prose %r reads (got %r)" % (body, got[:120]))
finally:
    gather.gql = saved_gql
saved_run, saved_run_bytes = gather.run, gather.run_bytes
try:
    for label, out in (("gql: a lone-surrogate escape", b'{"data": {"issue": {"identifier": "KPR-2\\udcff"}}}'),
                       ("gql: an escaped high surrogate", b'{"data": {"issue": {"identifier": "KPR-2\\ud800"}}}'),
                       ("gql: U+FFFD in a comment's header line (r17; r18: as a header candidate)",
                        '{"data": {"issue": {"body": "# Ticket Cl\ufffdim"}}}'.encode()),
                       ("gql: a raw FF byte (r17)", b'{"data": {"issue": {"identifier": "KPR-2\xff"}}}')):
        gather.run_bytes = lambda cmd, cwd=None, env=None, out=out: (0, out, "")
        r16_exit(label, lambda: _REAL_GQL("query", {}))
    for label, out in (("script: an owning script's answer holding U+FFFD",
                        "park=2026-10-01T00:00:00Z gate=g child=KPR-7\ufffd run=r id=i\nnewest-gate=g\n".encode()),
                       ("script: an answer holding an FF byte (r17)",
                        b"park=2026-10-01T00:00:00Z gate=g child=KPR-7\xff run=r id=i\nnewest-gate=g\n")):
        gather.run_bytes = lambda cmd, cwd=None, env=None, out=out: (0, out, "")
        r16_exit(label, lambda: gather.script("register-kind.sh", "capacity", "KPR-1"))
    # Driver Ruling 9 (pre-PR r19): an answer holding a lookalike letter is
    # text; the gate passes it whole and the answer's own grammar reads `\u212aPR-7`
    # as no ticket id (r17 asserted a failed read at the gate; changed).
    out = "park=2026-10-01T00:00:00Z gate=g child=\u212aPR-7 run=r id=i\nnewest-gate=g\n"
    gather.run_bytes = lambda cmd, cwd=None, env=None, out=out: (0, out.encode(), "")
    COUNT[0] += 1
    if gather.script("register-kind.sh", "capacity", "KPR-1") != (0, out):
        FAILS.append("r19 script: an answer holding a lookalike letter passes the gate as written")
    gather.run_bytes = saved_run_bytes
    # changed_paths names the branch by its ticket with ASCII letters folded
    # only: str.lower() folds U+212A KELVIN SIGN into `k`, so a lookalike
    # branch was read as the lane's (revert: its paths, not unknown).
    def git_fake(cmd, cwd=None, env=None, refs="mokie/\u212aPR-3-work\n"):
        if "for-each-ref" in cmd:
            return 0, full_refs(refs), ""
        if "merge-base" in cmd:
            return 0, "a" * 40 + "\n", ""
        return 0, "src/x.ts\0", ""
    gather.run = git_fake
    gather.run_bytes = lambda cmd, cwd=None, env=None: tuple(x.encode() if isinstance(x, str) and i == 1 else x
                                                              for i, x in enumerate(git_fake(cmd, cwd, env)))
    COUNT[0] += 1
    if gather.changed_paths(".", "KPR-1", "KPR-3") is not None:
        FAILS.append("r16 changed_paths: a branch named with U+212A is no branch of KPR-3")
    # control: the lane's own branch still reads its paths
    gather.run_bytes = lambda cmd, cwd=None, env=None: tuple(
        x.encode() if isinstance(x, str) and i == 1 else x
        for i, x in enumerate(git_fake(cmd, cwd, env, refs="mokie/kpr-3-work\n")))
    gather.run = lambda cmd, cwd=None, env=None: git_fake(cmd, cwd, env, refs="mokie/kpr-3-work\n")
    COUNT[0] += 1
    if gather.changed_paths(".", "KPR-1", "KPR-3") != ["src/x.ts"]:
        FAILS.append("r17 changed_paths control: the lane's branch reads its paths: %r"
                     % (gather.changed_paths(".", "KPR-1", "KPR-3"),))
finally:
    gather.run, gather.run_bytes = saved_run, saved_run_bytes
# Ticket ids are ASCII (ISSUE_ID): `\d` also took every script's decimal
# digits, so `KPR-` + U+0661 was a --park-incomplete reservation that binds no
# child (revert: accepted); an argument holding U+FFFD is refused (main).
for flag, value in (("--park-incomplete", "KPR-\u0661"), ("--surface", "KPR-\u0663=src/**")):
    r16_exit("parse: %s %r" % (flag, value), lambda: gather.parse(["KPR-1", "--run", "r", "--repo", ".", flag, value]))
for run_id, why in ((b"srid\xff", b"not UTF-8"), ("srid\ufffd".encode(), b"U+FFFD")):
    COUNT[0] += 1
    r = subprocess.run(["python3", os.path.join(SRC, "epic_step_gather.py"), "select", "KPR-1", "--run", run_id, "--repo", "."],
                       capture_output=True)
    if r.returncode != 2 or r.stdout or why not in r.stderr:
        FAILS.append("r16 main: --run %r is refused before any read (exit 2): %r" % (run_id, r))
# The pure CLI reads its facts strictly too (revert: the FF byte held as a
# lone surrogate, the pattern read unknown and the pair answered, exit 0).
COUNT[0] += 1
pair = b'{"a": {"ticket": "KPR-A", "kind": "deliver", "surface": {"patterns": ["src/a\xff/"], "shared": false}}, ' \
       b'"b": {"ticket": "KPR-B", "kind": "deliver", "surface": {"patterns": ["src/b/"], "shared": false}}}'
r = subprocess.run(["python3", os.path.join(SRC, "epic_step.py"), "pair-of"], input=pair, capture_output=True)
if r.returncode != 2 or r.stdout:
    FAILS.append("r16 pair-of over an undecodable fact must be exit 2: %r" % (r,))

# Pre-PR r20 (finding 2), the reviewer's repro: KPR-3's older spec and plan
# are named outside KPR-2's deliver surface; a newer `# Spec Ready` names a
# spec inside it with its key spelled with U+FFFD. That line could be the
# naming line, so the mature lane's surface does not read (unknown, held):
# revert, it was prose, the new spec was omitted and both lanes filled.
r20_named = both_named("KPR-3", "services/x/docs/specs/%s.md", "services/x/docs/plans/%s.md")
expect("fill r20 control: both lanes fill while the mature lane's artifacts lie outside the deliver surface",
       facts([ready("KPR-2"), child("KPR-3", [], r20_named)]), fill="KPR-2:deliver,KPR-3:mature")
expect("fill r20 control: a newer spec named inside the deliver surface holds the pair",
       facts([ready("KPR-2"), child("KPR-3", [], r20_named + [node(T(4), "# Spec Ready\n\nTicket: `KPR-3`\n\n"
                                                                    "- Spec: `src/kpr-2/new-spec.md`\n")])]),
       fill="KPR-2:deliver")
for line in ("- Sp\ufffdc: `src/kpr-2/new-spec.md`", "- Spe\ufffd: `src/kpr-2/new-spec.md`",
             "- \ufffdpec: `src/kpr-2/new-spec.md`", "- S\ufffdec: `src/kpr-2/new-spec.md`",
             "- Spec\ufffd `src/kpr-2/new-spec.md`", "\ufffd Spec: `src/kpr-2/new-spec.md`",
             "-\ufffdSpec: `src/kpr-2/new-spec.md`", "- Sp\ufffd\ufffdc: `src/kpr-2/new-spec.md`",
             "- sp\ufffdc: `src/kpr-2/new-spec.md`", "- **Sp\ufffdc:** `src/kpr-2/new-spec.md`",
             "1. Sp\ufffdc: `src/kpr-2/new-spec.md`", "- Pl\ufffdn: `src/kpr-2/new-plan.md`",
             "Sp\ufffdc: src/kpr-2/new-spec.md"):
    for head in ("Spec Ready", "Spec Reviewing", "Ready To Implement"):
        expect("fill r20: a newer %s naming line %r is unknown, held" % (head, line),
               facts([ready("KPR-2"), child("KPR-3", [], r20_named + [node(T(4), "# %s\n\nTicket: `KPR-3`\n\n%s\n"
                                                                            % (head, line))])]),
               fill="KPR-2:deliver")
# ... while a line whose U+FFFD is not at a naming key position is prose (or a
# key that names no artifact), and valid Unicode in a key is no naming key
# (Ruling 9): both lanes fill.
for line in ("- Spec review: `Approved \ufffd`", "The spec moved, caf\ufffd.", "- Sp\u00e9c: `src/kpr-2/new-spec.md`",
             "- Specs\ufffd are listed below", "Note \ufffd: see the plan"):
    expect("fill r20 control: %r is no naming line" % line,
           facts([ready("KPR-2"), child("KPR-3", [], r20_named + [node(T(4), "# Spec Ready\n\nTicket: `KPR-3`\n\n%s\n"
                                                                        % line)])]),
           fill="KPR-2:deliver,KPR-3:mature")

# Pre-PR r20 (finding 1): a tracker identifier Linear answers is read by its
# shape (lane_records.TRACKER_ID), in every relation, before any reader filters
# or matches one. The reviewer's repro: KPR-3 blocked by `KPR-2?` read whole,
# matched no child, and fell out of the dependency graph, so selection paired
# KPR-3's lane beside its upstream (revert: the page read, the edge dropped).
# Every malformed shape, in a blocker, in a relation of another type, in a
# child and in the epic itself, is a failed read (exit 2).
R20_IDS = (("a trailing ?", "KPR-2?"), ("a trailing space", "KPR-2 "), ("a leading space", " KPR-2"),
           ("lower case", "kpr-2"), ("a lower-case letter", "KPr-2"), ("an Arabic-Indic digit", "KPR-\u0662"),
           ("a fullwidth digit", "KPR-\uff12"), ("a no-break space", "KPR-2\u00a0"), ("no number", "KPR-"),
           ("U+FFFD", "KPR-2\ufffd"))


def r20_page(where, value):
    def page(q, v):
        d = children_page()(q, v)
        kids = d["issue"]["children"]["nodes"]
        kids.append(json.loads(json.dumps(kids[0])))
        kids[1]["identifier"] = "KPR-3"
        rel = {"blocks": kids[1]["inverseRelations"]["nodes"][0],
               "related": {"type": "related", "issue": {"identifier": "KPR-4", "state": {"type": "started"}}}}
        kids[1]["inverseRelations"]["nodes"] = [{"type": "blocks", "issue": {"identifier": "KPR-2", "state": {"type": "started"}}},
                                               rel["related"]]
        if where == "blocker":
            kids[1]["inverseRelations"]["nodes"][0]["issue"]["identifier"] = value
        elif where == "related issue":
            kids[1]["inverseRelations"]["nodes"][1]["issue"]["identifier"] = value
        elif where == "child":
            kids[1]["identifier"] = value
        else:
            d["issue"]["identifier"] = value
        return d
    return page


def r20_exit(label, thunk):
    COUNT[0] += 1
    try:
        thunk()
        FAILS.append("r20 %s must be a failed read (exit 2)" % label)
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r20 %s: exit %d" % (label, e.code))


saved_gql = gather.gql
try:
    gather.gql = r20_page("blocker", "KPR-2")
    COUNT[0] += 1
    got = gather.read_children("KPR-1")[1]
    if [c["relations"] for c in got] != [[("KPR-3", "completed")], [("KPR-2", "started")]]:
        FAILS.append("r20 read_children control: the well-formed page reads its blocker: %r" % ([c["relations"] for c in got],))
    for where in ("blocker", "related issue", "child", "epic"):
        for label, value in R20_IDS:
            gather.gql = r20_page(where, value)
            r20_exit("read_children: the %s's identifier with %s (%r)" % (where, label, value),
                     lambda: gather.read_children("KPR-1"))
    # The gate itself, so every gated reader holds it: an identifier anywhere
    # in a Linear answer.
    for label, value in R20_IDS:
        COUNT[0] += 1
        try:
            gather.lr.gate(json.dumps({"data": {"issue": {"parent": {"identifier": value}}}}), "the answer")
            FAILS.append("r20 gate: a parent identifier with %s (%r) must be a failed read" % (label, value))
        except ValueError:
            pass
finally:
    gather.gql = saved_gql


# The owning scripts' answers that relay a tracker identifier (a parent
# relation: epic-tree.sh root-of; a tree hold's dependent sub-epic; the fault
# pairs; dispatch-eligible.sh's eligible line) are read exactly, never
# stripped or upper-cased (revert: ` KPR-1 ` and `kpr-1` read as KPR-1).
def r20_gather(edit):
    answers = dict(ANSWERS)
    answers.update({("epic-tree.sh", "kind"): "sub-epic\n", ("epic-tree.sh", "root-of"): "KPR-9\n",
                    ("epic-tree.sh", "holds"): "h1\tdependent:KPR-1\n"})
    edit(answers)
    saved = (gather.script, gather.read_children)
    gather.script = lambda name, *args, ok=(0,): (0, answers[(name, args[0])])
    gather.read_children = lambda epic: ("started", [])
    try:
        return gather.gather("KPR-1", {"run": RUN, "repo": ".", "surfaces": {}, "park": [], "ceiling": 3})
    finally:
        gather.script, gather.read_children = saved


COUNT[0] += 1
try:
    if r20_gather(lambda a: None).get("tree_holds") is None:
        FAILS.append("r20 gather control: a sub-epic's holds read")
except gather.Exit as e:
    FAILS.append("r20 gather control: the well-formed answers read (got exit %d: %s)" % (e.code, e.msg))
for label, value in R20_IDS:
    r20_exit("gather: a root-of answer with %s" % label,
             lambda value=value: r20_gather(lambda a: a.update({("epic-tree.sh", "root-of"): value.replace("2", "9") + "\n"})))
    r20_exit("gather: a dependent hold with %s" % label,
             lambda value=value: r20_gather(lambda a: a.update({("epic-tree.sh", "holds"): "h1\tdependent:%s\n" % value})))
    r20_exit("gather: a fault pair with %s" % label,
             lambda value=value: r20_gather(lambda a: a.update({("register-kind.sh", "mode"): (
                 "mode=sprint\nconcurrency=2\nfaults=e1:%s+KPR-3@2026-10-01T00:00:00Z\nheld=none\norder=none\n" % value)})))
saved_script = gather.script
try:
    for label, value in R20_IDS:
        gather.script = lambda name, *args, ok=(0,), value=value: (0, "eligible: %s\n" % value)
        f = facts([ready("KPR-2")])
        r20_exit("decide: an eligible answer with %s" % label, lambda f=f: gather.decide("KPR-1", f, False))
    gather.script = lambda name, *args, ok=(0,): (0, "eligible: KPR-2\n")
    COUNT[0] += 1
    if "next=deliver" not in gather.decide("KPR-1", facts([ready("KPR-2")]), False):
        FAILS.append("r20 decide control: the well-formed eligible answer confirms")
finally:
    gather.script = saved_script

# Pre-PR r23 (finding 2's class): epic-tree.sh labels' answer is one name per
# LF line; a tab, a CR, a comma or surrounding whitespace is the name's own,
# matched exactly (revert: Exit 2 for an unrelated valid label). An unsorted
# answer, a repeated name or a blank line inside still does not read.
for extra in ("Stra\u00dfe, API", "API\tv2", " padded ", "cr\rlabel", "x\u2028y"):
    COUNT[0] += 1
    names = sorted(["epic", "epic-signed-off", extra])
    try:
        got = gather.label_lines("KPR-1", "\n".join(names) + "\n")
    except gather.Exit as e:
        got = "Exit %s" % e.code
    if got != names:
        FAILS.append("r23 label_lines: a label %r: got %r, want %r" % (extra, got, names))
for bad in ("b\na\n", "a\na\n", "a\n\nb\n"):
    COUNT[0] += 1
    try:
        gather.label_lines("KPR-1", bad)
        FAILS.append("r23 label_lines: %r must not read" % bad)
    except gather.Exit:
        pass

# --- Pre-PR r24, the tool-output sweep (finding 2's class): git's answers are
# read as git frames them, every ref and path verbatim ---------------------------
# (a) changed_paths framed for-each-ref's refs with str.split(), which also
# cuts at NEL, U+2028 and NBSP (a ref may hold any of them, never a LF): an
# unrelated branch `x` + U+2028 + `kpr-3` gave a piece `kpr-3`, a second
# branch of the ticket, so the surface read unknown (revert: None).
saved_run, saved_run_bytes = gather.run, gather.run_bytes
try:
    for unrelated in ("x kpr-3", "x\x85kpr-3", "x kpr-3", "a b"):
        refs = "%s\nmokie/kpr-3-work\n" % unrelated
        gather.run = lambda cmd, cwd=None, env=None, refs=refs: git_fake(cmd, cwd, env, refs=refs)
        gather.run_bytes = lambda cmd, cwd=None, env=None, refs=refs: tuple(
            x.encode() if isinstance(x, str) and i == 1 else x for i, x in enumerate(git_fake(cmd, cwd, env, refs=refs)))
        COUNT[0] += 1
        got = gather.changed_paths(".", "KPR-1", "KPR-3")
        if got != ["src/x.ts"]:
            FAILS.append("r24 changed_paths: an unrelated branch %r beside the lane's: %r" % (unrelated, got))
    # (b) git() stripped every Unicode whitespace off an answer: the epic
    # worktree's branch `epic/kpr-10` + U+2028 read as `epic/kpr-10` (revert:
    # the stripped name). Only the final line feed is git's framing.
    for tail in (" ", "\x85", " ", " "):
        gather.run_bytes = lambda cmd, cwd=None, env=None, tail=tail: (0, ("epic/kpr-10%s\n" % tail).encode(), "")
        gather.run = lambda cmd, cwd=None, env=None, tail=tail: (0, "epic/kpr-10%s\n" % tail, "")
        COUNT[0] += 1
        if gather.git(".", "rev-parse", "--abbrev-ref", "HEAD") != (0, "epic/kpr-10" + tail):
            FAILS.append("r24 git: an answer ending %r was trimmed: %r" % (tail, gather.git(".", "rev-parse")))
    gather.run_bytes = lambda cmd, cwd=None, env=None: (0, b"epic/kpr-10\xff\n", "")
    gather.run = lambda cmd, cwd=None, env=None: (0, b"epic/kpr-10\xff\n".decode("utf-8", "surrogateescape"), "")
    COUNT[0] += 1
    try:
        gather.git(".", "rev-parse", "--abbrev-ref", "HEAD")
        FAILS.append("r24 git: an answer that is no UTF-8 read")
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r24 git: an answer that is no UTF-8: exit %s" % e.code)
finally:
    gather.run, gather.run_bytes = saved_run, saved_run_bytes
# (c) post_merge framed ls-remote's rows with str.splitlines, so the child
# branch's own name holding NEL or U+2028 cut its row in two: a failed read
# (revert: Exit 2) where origin holds the branch.
REGISTERED = ("clean\nfact.label=no\nfact.repository=keepur/fixture\nfact.branch=published\nfact.merged=1\n"
              "fact.unregistered=none\nfact.unresolved=none\nfact.registered=yes\nfact.entry=e9\n")
saved = {k: getattr(gather, k) for k in ("script", "git", "git_read", "git_test", "worktree_of", "gql", "comment_nodes")}


def ls_git(ls_rc, ls_out, local=(1, "")):
    """Pre-PR r28: post_merge's git, faked: `ls-remote --exit-code` answers
    (<ls_rc>, <ls_out>) as git writes it (its final LF kept, whole=True), the
    local `rev-parse --verify -q` answers <local>."""
    def fake(repo, *args, whole=False):
        if args[0] == "ls-remote":
            return ls_rc, ls_out
        if args[0] == "rev-parse":
            return local
        raise AssertionError("unexpected git %r" % (args,))
    return fake


try:
    for sep in (" ", "\x85", " ", "\r"):
        head_ref = "mokie/kpr-2%swork" % sep
        gather.script = lambda name, *args, ok=(0,): (0, REGISTERED)
        # The answer as git writes it, its final LF kept (pre-PR r27); since
        # r28 by `ls-remote --exit-code`, through git() (ls_git).
        gather.git = ls_git(0, "%s\trefs/heads/%s\n" % ("a" * 40, head_ref))
        gather.worktree_of = lambda repo, h: None
        gather.gql = lambda q, v: {"issue": {"state": {"type": "started"}}}
        gather.comment_nodes = lambda t: []
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", head_ref, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            if sep == "\r":
                FAILS.append("r27 post_merge: origin's %r (no ref name git can hold) read: %r" % (head_ref, lines))
            elif facts.get("branch_present") is not True or "fact.branch=present" not in lines:
                FAILS.append("r24 post_merge: origin's %r read as gone: %r" % (head_ref, lines))
        except gather.Exit as e:
            # Pre-PR r27 (the git-grammar sweep): a CR is an ASCII control
            # character, which no git ref name holds (check-ref-format), so a
            # row naming one is outside ls-remote's grammar: a failed read
            # (r24: present; changed). NEL, U+2028 and U+2029 still read.
            if sep != "\r":
                FAILS.append("r24 post_merge: origin's %r is a failed read: %s" % (head_ref, e.msg))
finally:
    for k, v in saved.items():
        setattr(gather, k, v)

# --- Pre-PR r27, the git-grammar sweep (finding 2, the KPR-799 reviewer's repro
# first): a git answer framed as records is read whole, every record closed by
# its terminator and in its command's grammar; a torn answer is a failed read
# (exit 2, or an unknown surface), never clean, absent or a shorter list. ------
saved_run, saved_run_bytes = gather.run, gather.run_bytes
try:
    # (a) dirty_paths: `?? .keepur/receipt.json` without its NUL read as a
    # clean worktree (revert: []); likewise a torn tracked path, an empty
    # record, a rename without its source, a code git does not write.
    for torn in (b"?? .keepur/receipt.json", b" M src/x.ts", b"?? a\0 M b", b" M a\0\0", b"R  new\0",
                 b"XY foo\0", b"   x\0", b"?\0", b"?? \0"):
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=torn: (0, o, "")
        gather.run = lambda cmd, cwd=None, env=None, o=torn: (0, o.decode("utf-8", "surrogateescape"), "")
        COUNT[0] += 1
        try:
            got = gather.dirty_paths("/w")
            FAILS.append("r27 dirty_paths: a torn status %r read as %r" % (torn, got))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r27 dirty_paths: a torn status %r: exit %s" % (torn, e.code))
    for whole, want in ((b"", []), (b"?? .keepur/receipt.json\0", []), (b" M src/x.ts\0", ["src/x.ts"]),
                        (b"R  new\0old\0?? .keepur/r\0", ["new"]), (b" R new\0old\0", ["new"]),
                        (b"UU c\0!! i\0", ["c", "i"]), ("?? Stra\u00dfe\u2028x\0".encode(), ["Stra\u00dfe\\u2028x"]),
                        (b"?? a\nb\0", ["a\\nb"])):
        # The status answers; the second read (pre-PR r32) answers clean.
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=whole: (0, o if "status" in cmd else b"", "")
        gather.run = lambda cmd, cwd=None, env=None, o=whole: (0, o.decode("utf-8", "surrogateescape"), "")
        COUNT[0] += 1
        try:
            got = gather.dirty_paths("/w")
        except gather.Exit as e:
            got = "Exit %s: %s" % (e.code, e.msg)
        if got != want:
            FAILS.append("r27 dirty_paths control %r: got %r want %r" % (whole, got, want))
    # (b) worktree_of: a stanza torn after a NUL boundary, a truncated HEAD or
    # an empty branch read as a list without the child's worktree.
    H = "a" * 40
    for torn in ("worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0" % H,
                 "worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0\0worktree /w\0HEAD %s\0" % (H, H),
                 "worktree /r\0HEAD %s\0\0\0" % H, "worktree /r\0HEAD %s\0\0" % H[:12],
                 "worktree /r\0HEAD %s\0branch \0\0" % H, "worktree /r\0HEAD %s\0branch  \0\0" % H,
                 "HEAD %s\0\0" % H, "worktree /r\0\0\0worktree /w\0\0"):
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=torn: (0, o.encode(), "")
        COUNT[0] += 1
        try:
            got = gather.worktree_of(".", "mokie/kpr-2")
            FAILS.append("r27 worktree_of: a torn list %r read as %r" % (torn, got))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r27 worktree_of: a torn list %r: exit %s" % (torn, e.code))
    whole = ("worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0\0worktree /w\0HEAD %s\0branch refs/heads/mokie/kpr-2"
             "\0locked a reason\0\0worktree /d\0HEAD %s\0detached\0\0worktree /b\0bare\0\0" % (H, H, "b" * 64))
    gather.run_bytes = lambda cmd, cwd=None, env=None: (0, whole.encode(), "")
    COUNT[0] += 1
    try:
        got = gather.worktree_of(".", "mokie/kpr-2")
    except gather.Exit as e:
        got = "Exit %s: %s" % (e.code, e.msg)
    if got != "/w":
        FAILS.append("r27 worktree_of control: got %r" % (got,))
    # (c) changed_paths: a torn branch list or a torn changed-path list is an
    # unknown surface (None), never a list missing the lane's branch or path.
    for refs, diff in (("mokie/kpr-3-work", "src/x.ts\0"), ("mokie/kpr-3-work\n\nx\n", "src/x.ts\0"),
                       ("mokie/kpr-3-work\n", "src/x.ts"), ("mokie/kpr-3-work\n", "src/x.ts\0src/y"),
                       ("mokie/kpr-3-work\n", "src/x.ts\0\0")):
        def fake(cmd, cwd=None, env=None, refs=refs, diff=diff):
            if "for-each-ref" in cmd:
                return 0, full_refs(refs), ""
            if "merge-base" in cmd:
                return 0, "a" * 40 + "\n", ""
            return 0, diff, ""
        gather.run = fake
        gather.run_bytes = lambda cmd, cwd=None, env=None, f=fake: tuple(
            x.encode() if isinstance(x, str) and i == 1 else x for i, x in enumerate(f(cmd, cwd, env)))
        COUNT[0] += 1
        got = gather.changed_paths(".", "KPR-1", "KPR-3")
        if got is not None:
            FAILS.append("r27 changed_paths: torn answers (%r, %r) read as %r" % (refs, diff, got))
finally:
    gather.run, gather.run_bytes = saved_run, saved_run_bytes
# (d) post_merge: a torn ls-remote answer (no final LF, an empty or truncated
# ref, an empty row) read as origin holding no such branch (revert: gone).
saved = {k: getattr(gather, k) for k in ("script", "git", "git_read", "git_test", "worktree_of", "gql", "comment_nodes")}
try:
    head_ref = "mokie/kpr-2-work"
    for torn in ("%s\trefs/heads/%s" % ("a" * 40, head_ref), "%s\trefs/heads/mokie/kpr-" % ("a" * 40),
                 "%s\t\n" % ("a" * 40), "%s\t \n" % ("a" * 40), "\n", "%s\n" % ("a" * 40),
                 "%s\trefs/heads/%s\n\n" % ("a" * 40, head_ref)):
        gather.script = lambda name, *args, ok=(0,): (0, REGISTERED)
        gather.git = ls_git(0, torn)
        gather.worktree_of = lambda repo, h: None
        gather.gql = lambda q, v: {"issue": {"state": {"type": "started"}}}
        gather.comment_nodes = lambda t: []
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", head_ref, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            FAILS.append("r27 post_merge: a torn ls-remote answer %r read: %r" % (torn, lines))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r27 post_merge: a torn ls-remote answer %r: exit %s" % (torn, e.code))
    # Pre-PR r28: "no such branch" is ls-remote --exit-code's exit 2 with
    # nothing (r27's control: exit 0 with nothing, now a failed read, below).
    for (ls_rc, whole), want in (((2, ""), "gone"), ((0, "%s\trefs/heads/%s\n" % ("a" * 40, head_ref)), "present")):
        gather.git = ls_git(ls_rc, whole)
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", head_ref, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            got = "present" if "fact.branch=present" in lines else "gone" if "fact.branch=gone" in lines else lines
        except gather.Exit as e:
            got = "Exit %s: %s" % (e.code, e.msg)
        if got != want:
            FAILS.append("r27 post_merge control %r: got %r want %r" % (whole, got, want))
finally:
    for k, v in saved.items():
        setattr(gather, k, v)

# --- Pre-PR r28: a git answer whose records each pass but whose whole is not a
# valid answer of that command is a failed read (exit 2), never a value, a
# miss or "done" (the round-28 reviewer's repros first). ------------------------
H = "a" * 40
saved_run, saved_run_bytes = gather.run, gather.run_bytes
try:
    # (a) finding 2: worktree_of read an incomplete stanza (`worktree /child`
    # NUL `HEAD <oid>` NUL NUL, neither branch nor detached) as no worktree
    # on the child (revert: None, so the post-merge probe answered done);
    # likewise a stanza with neither HEAD nor bare, members out of order or
    # twice, a branch that is no full ref, and a list with no stanza at all.
    for torn in ("worktree /child\0HEAD %s\0\0" % H,
                 "worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0\0worktree /child\0HEAD %s\0\0" % (H, H),
                 "worktree /child\0branch refs/heads/mokie/kpr-2\0\0",
                 "worktree /child\0\0",
                 "worktree /child\0HEAD %s\0locked\0branch refs/heads/mokie/kpr-2\0\0" % H,
                 "worktree /child\0HEAD %s\0branch refs/heads/mokie/kpr-2\0prunable x\0locked\0\0" % H,
                 "worktree /child\0HEAD %s\0HEAD %s\0branch refs/heads/mokie/kpr-2\0\0" % (H, H),
                 "worktree /child\0HEAD %s\0detached\0branch refs/heads/mokie/kpr-2\0\0" % H,
                 "worktree /child\0bare\0HEAD %s\0\0" % H,
                 "worktree /child\0HEAD %s\0branch mokie/kpr-2\0\0" % H,
                 "worktree /child\0HEAD %s\0branch refs/heads/mokie/kpr-2.lock\0\0" % H,
                 "worktree \0HEAD %s\0detached\0\0" % H, ""):
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=torn: (0, o.encode(), "")
        COUNT[0] += 1
        try:
            got = gather.worktree_of(".", "mokie/kpr-2")
            FAILS.append("r28 worktree_of: an incomplete list %r read as %r" % (torn, got))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r28 worktree_of: an incomplete list %r: exit %s" % (torn, e.code))
    # Controls: every member git writes, in its place; a valid non-ASCII
    # branch and path read (Ruling 9).
    for whole, want in (("worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0\0worktree /w\0HEAD %s\0branch "
                         "refs/heads/mokie/kpr-2\0locked\0prunable gitdir file points to non-existent location\0\0"
                         % (H, H), "/w"),
                        ("worktree /r\0bare\0\0worktree /d\0HEAD %s\0detached\0locked a reason\0\0" % H, None),
                        ("worktree /Straße\0HEAD %s\0branch refs/heads/mokie/kpr-2\0\0" % ("0" * 40), "/Straße"),
                        ("worktree /w\0HEAD %s\0branch refs/heads/mokie/kpr-2\0\0" % H, "/w")):
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=whole: (0, o.encode(), "")
        COUNT[0] += 1
        try:
            got = gather.worktree_of(".", "mokie/kpr-2")
        except gather.Exit as e:
            got = "Exit %s: %s" % (e.code, e.msg)
        if got != want:
            FAILS.append("r28 worktree_of control %r: got %r want %r" % (whole, got, want))
    gather.run_bytes = lambda cmd, cwd=None, env=None: (0, ("worktree /w\0HEAD %s\0branch refs/heads/kaße-2\0\0" % H).encode(), "")
    COUNT[0] += 1
    try:
        got = gather.worktree_of(".", "kaße-2")
    except gather.Exit as e:
        got = "Exit %s" % e.code
    if got != "/w":
        FAILS.append("r28 worktree_of control: a valid non-ASCII branch: %r" % (got,))
    # (b) changed_paths: a listed branch git cannot hold is an unknown
    # surface (None), never another branch.
    for bad in ("mokie/kpr-3-work.lock", "mokie/kpr-3-work.", "mokie/kpr-3..work", "mokie//kpr-3-work"):
        def fake(cmd, cwd=None, env=None, refs="%s\nepic/kpr-1\n" % bad):
            if "for-each-ref" in cmd:
                return 0, full_refs(refs), ""
            if "merge-base" in cmd:
                return 0, "a" * 40 + "\n", ""
            return 0, "src/x.ts\0", ""
        gather.run = fake
        gather.run_bytes = lambda cmd, cwd=None, env=None, f=fake: tuple(
            x.encode() if isinstance(x, str) and i == 1 else x for i, x in enumerate(f(cmd, cwd, env)))
        COUNT[0] += 1
        got = gather.changed_paths(".", "KPR-1", "KPR-3")
        if got is not None:
            FAILS.append("r28 changed_paths: a branch list naming %r read as %r" % (bad, got))
finally:
    gather.run, gather.run_bytes = saved_run, saved_run_bytes
# (c) finding 3: post_merge read an ls-remote row naming `child.lock` (no
# ref git can hold) as another branch, so the child read gone (revert:
# fact.branch=gone, and the probe answered done); likewise a trailing `.`,
# `..`, `//`, `@{`, a row missing its oid, an exit 0 with nothing (where
# --exit-code found a row) and an exit 2 with rows.
saved = {k: getattr(gather, k) for k in ("script", "git", "worktree_of", "gql", "comment_nodes")}
try:
    head_ref = "mokie/kpr-2"
    gather.script = lambda name, *args, ok=(0,): (0, REGISTERED)
    gather.worktree_of = lambda repo, h: None
    gather.gql = lambda q, v: {"issue": {"state": {"type": "started"}}}
    gather.comment_nodes = lambda t: []
    for ls_rc, torn in ((0, "%s\trefs/heads/mokie/kpr-2.lock\n" % H), (0, "%s\trefs/heads/mokie/kpr-2.\n" % H),
                        (0, "%s\trefs/heads/mokie/kpr..2\n" % H), (0, "%s\trefs/heads/mokie//kpr-2\n" % H),
                        (0, "%s\trefs/heads/mokie/kpr-2@{1}\n" % H), (0, "%s\tmokie/kpr-2\n" % H),
                        (0, "refs/heads/mokie/kpr-2\n"), (0, "%s\trefs/heads/x/.y\n" % H), (0, ""),
                        (2, "%s\trefs/heads/mokie/kpr-2\n" % H), (128, "")):
        gather.git = ls_git(ls_rc, torn)
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", head_ref, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            FAILS.append("r28 post_merge: an ls-remote answer (exit %s) %r read: %r" % (ls_rc, torn, lines))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r28 post_merge: an ls-remote answer %r: exit %s" % (torn, e.code))
    # The local branch's read answers an object id at exit 0: an empty or
    # torn one is a failed read, never present or gone.
    for local in ((0, ""), (0, "abc"), (1, H), (128, "")):
        gather.git = ls_git(2, "", local)
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", head_ref, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            FAILS.append("r28 post_merge: the local branch answered %r read: %r" % (local, lines))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r28 post_merge: the local branch answered %r: exit %s" % (local, e.code))
    # Controls: a valid non-ASCII branch on origin reads present; the local
    # branch alone reads present.
    for (ls_rc, whole), local, h, want in (((0, "%s\trefs/heads/kaße-2\n" % H), (1, ""), "kaße-2", "present"),
                                           ((2, ""), (0, H), head_ref, "present"), ((2, ""), (1, ""), head_ref, "gone")):
        gather.git = ls_git(ls_rc, whole, local)
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", h, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            got = "present" if "fact.branch=present" in lines else "gone" if "fact.branch=gone" in lines else lines
        except gather.Exit as e:
            got = "Exit %s: %s" % (e.code, e.msg)
        if got != want:
            FAILS.append("r28 post_merge control %r %r: got %r want %r" % (whole, local, got, want))
finally:
    for k, v in saved.items():
        setattr(gather, k, v)
# (d) lane_records' shared validators, by git's own rules (check-ref-format).


def _r27_ref_name(name, full=False):  # a copy before r28 holds ref_name alone (the proof run on b67609fa)
    try:
        return bool(gather.lr.ref_name(name))
    except ValueError:
        return False


is_ref_name = getattr(gather.lr, "is_ref_name", _r27_ref_name)
for name, ok in (("refs/heads/child", True), ("refs/heads/Straße/çal", True), ("refs/heads/x.lockx", True),
                 ("refs/heads/child.lock", False), ("refs/heads/child.", False), ("refs/heads/a..b", False),
                 ("refs/heads//a", False), ("refs/heads/a/", False), ("/refs/heads/a", False), ("refs/heads/.a", False),
                 ("refs/heads/a@{1}", False), ("@", False), ("refs/heads/a b", False), ("refs/heads/a\tb", False),
                 ("refs/heads/a~1", False), ("refs/heads/a^", False), ("refs/heads/a:b", False), ("refs/heads/a?", False),
                 ("refs/heads/a*", False), ("refs/heads/a[", False), ("refs/heads/a\\b", False), ("", False),
                 ("refs/heads/a\x7f", False)):
    COUNT[0] += 1
    if is_ref_name(name, full=True) != ok:
        FAILS.append("r28 is_ref_name(%r): want %s" % (name, ok))
    # The table is git's own answer (check-ref-format), so the rule is git's.
    if name and (subprocess.run(["git", "check-ref-format", name], capture_output=True).returncode == 0) != ok:
        FAILS.append("r28 is_ref_name table: git check-ref-format disagrees on %r" % name)

# --- Pre-PR r29 (finding 1): every git answer a reader decides on passes the
# machine-token gate as well as its command's grammar (one composition:
# lane_records.is_ref_name is the gate and git's ref-name rules; paths are
# lane_records.path). A ref holding U+FFFD (a byte a decode upstream lost)
# passed both r28 validators, matched no branch, and the post-merge probe
# answered fact.branch=gone, fact.worktree=gone, step=done (the round-29
# reviewer's repros first). -------------------------------------------------
FF = "\ufffd"
saved = {k: getattr(gather, k) for k in ("script", "git", "worktree_of", "gql", "comment_nodes")}
try:
    head_ref = "mokie/kpr-2"
    gather.script = lambda name, *args, ok=(0,): (0, REGISTERED)
    gather.worktree_of = lambda repo, h: None
    gather.gql = lambda q, v: {"issue": {"state": {"type": "started"}}}
    gather.comment_nodes = lambda t: []
    for torn in ("%s\trefs/heads/mokie/kpr-%s\n" % (H, FF), "%s\trefs/heads/mokie/kpr%s2\n" % (H, FF),
                 "%s\trefs/heads/%s\n" % (H, FF), "%s\trefs/heads/mokie/kpr-2\n%s\trefs/heads/x%s\n" % (H, H, FF)):
        gather.git = ls_git(0, torn)
        facts, lines = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", head_ref, ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts, lines)
            FAILS.append("r29 post_merge: an ls-remote ref holding U+FFFD %r read: %r" % (torn, lines))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r29 post_merge: an ls-remote ref holding U+FFFD %r: exit %s" % (torn, e.code))
finally:
    for k, v in saved.items():
        setattr(gather, k, v)
saved_run, saved_run_bytes = gather.run, gather.run_bytes
try:
    for torn in ("worktree /w\0HEAD %s\0branch refs/heads/mokie/kpr-%s\0\0" % (H, FF),
                 "worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0\0worktree /w\0HEAD %s\0branch refs/heads/x%s\0\0"
                 % (H, H, FF),
                 "worktree /w%s\0HEAD %s\0branch refs/heads/mokie/kpr-2\0\0" % (FF, H)):
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=torn: (0, o.encode(), "")
        COUNT[0] += 1
        try:
            got = gather.worktree_of(".", "mokie/kpr-2")
            FAILS.append("r29 worktree_of: a list holding U+FFFD %r read as %r" % (torn, got))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r29 worktree_of: a list holding U+FFFD %r: exit %s" % (torn, e.code))
    # The status's paths are paths (lane_records.path): one holding U+FFFD
    # is a failed read, never a dirty or a skipped receipt path.
    for torn in ("?? .keepur/r%s.json\0" % FF, " M src/%s.ts\0" % FF, "R  new.ts\0ol%sd.ts\0" % FF):
        gather.run_bytes = lambda cmd, cwd=None, env=None, o=torn: (0, o.encode(), "")
        COUNT[0] += 1
        try:
            got = gather.dirty_paths("/w")
            FAILS.append("r29 dirty_paths: a status path holding U+FFFD %r read as %r" % (torn, got))
        except gather.Exit as e:
            if e.code != 2:
                FAILS.append("r29 dirty_paths: a status path holding U+FFFD %r: exit %s" % (torn, e.code))
    # changed_paths' merge-base is one object id read whole (one composition:
    # lane_records.oid_answer): a doubled LF, a NUL inside it or bytes that
    # do not decode is an unknown surface (None), never a base.
    for mb in (H + "\n\n", H[:20] + "\0" + H[20:] + "\n", H + "\xff\n", " " + H + "\n"):
        def fake(cmd, cwd=None, env=None, mb=mb):
            if "for-each-ref" in cmd:
                return 0, full_refs("mokie/kpr-3-work\nepic/kpr-1\n"), ""
            if "merge-base" in cmd:
                return 0, mb, ""
            return 0, "src/x.ts\0", ""
        gather.run = fake
        gather.run_bytes = lambda cmd, cwd=None, env=None, f=fake: tuple(
            x.encode("latin-1") if isinstance(x, str) and i == 1 else x for i, x in enumerate(f(cmd, cwd, env)))
        COUNT[0] += 1
        got = gather.changed_paths(".", "KPR-1", "KPR-3")
        if got is not None:
            FAILS.append("r29 changed_paths: a merge-base answering %r read as %r" % (mb, got))
    # Control: the same answers whole read.
    def fake(cmd, cwd=None, env=None):
        if "for-each-ref" in cmd:
            return 0, full_refs("mokie/kpr-3-Straße\nepic/kpr-1\n"), ""
        if "merge-base" in cmd:
            return 0, H + "\n", ""
        return 0, "src/Straße.ts\0", ""
    gather.run = fake
    gather.run_bytes = lambda cmd, cwd=None, env=None: tuple(
        x.encode() if isinstance(x, str) and i == 1 else x for i, x in enumerate(fake(cmd, cwd, env)))
    COUNT[0] += 1
    got = gather.changed_paths(".", "KPR-1", "KPR-3")
    if got != ["src/Straße.ts"]:
        FAILS.append("r29 changed_paths control: got %r" % (got,))
finally:
    gather.run, gather.run_bytes = saved_run, saved_run_bytes
# (b) the shared predicate itself: git's grammar AND the machine-token gate.
for name, ok in (("refs/heads/a" + FF, False), ("refs/heads/" + FF, False), ("refs/heads/a\0b", False),
                 ("refs/heads/a\udcffb", False), ("refs/heads/Straße", True), ("refs/heads/çal/αx", True)):
    COUNT[0] += 1
    if is_ref_name(name, full=True) != ok:
        FAILS.append("r29 is_ref_name(%r): want %s" % (name, ok))

# Pre-PR r30 (finding 1): an owning script's `key=value` answer names each
# singleton key once (lane_records.kv_answer). A dict built line by line kept
# the last of two lines: a MODE answer holding an active fault pair and a
# later `faults=none` read as no fault in force, and select filled both lanes
# of the pair, exit 0. A repeated key is a failed read (exit 2), a clean
# duplicate included; only a declared repeatable key (the merge gate's
# `reason=`) repeats.
def r30_exit(label, thunk):
    COUNT[0] += 1
    try:
        thunk()
        FAILS.append("r30 %s must be a failed read (exit 2)" % label)
    except gather.Exit as e:
        if e.code != 2:
            FAILS.append("r30 %s: exit %d" % (label, e.code))


FAULT_ON = "faults=f1:KPR-2+KPR-3@2026-10-01T00:00:00Z\n"
LISTS = "held=none\norder=none\n"  # KPR-1034: every MODE answer names held= and order=
MODE_OK = "mode=sprint\nconcurrency=2\n" + LISTS + FAULT_ON
for label, mode in (("an active fault pair, then faults=none (the repro)", MODE_OK + "faults=none\n"),
                    ("faults=none, then an active fault pair", "mode=sprint\nconcurrency=2\nfaults=none\n" + LISTS + FAULT_ON),
                    ("faults=none twice (a clean duplicate)", "mode=sprint\nconcurrency=2\nfaults=none\nfaults=none\n" + LISTS),
                    ("two concurrency lines", "mode=sprint\nconcurrency=1\nconcurrency=2\nfaults=none\n" + LISTS),
                    ("two mode lines", "mode=waterfall\nmode=sprint\nconcurrency=2\nfaults=none\n" + LISTS),
                    ("a repeated unread key", "mode=sprint\nmode-from=entry\nmode-from=label\nconcurrency=2\nfaults=none\n" + LISTS)):
    r30_exit("gather: a MODE answer with %s" % label,
             lambda mode=mode: r20_gather(lambda a: a.update({("register-kind.sh", "mode"): mode})))
COUNT[0] += 1
try:
    got = r20_gather(lambda a: a.update({("register-kind.sh", "mode"): MODE_OK}))["mode"]["faults"]
    if got != ["f1:KPR-2+KPR-3@2026-10-01T00:00:00Z"]:
        FAILS.append("r30 gather control: the active fault pair reads: %r" % (got,))
except gather.Exit as e:
    FAILS.append("r30 gather control: a MODE answer naming each key once reads (exit %d: %s)" % (e.code, e.msg))
for label, extra in (("fact.unregistered twice", "fact.unregistered=none\n"),
                     ("another repository", "fact.repository=other/fixture\n"),
                     ("a reason line outside the merge gate", "reason=unclean\nreason=unarmed\n")):
    r30_exit("gather: a coherence answer with %s" % label,
             lambda extra=extra: r20_gather(lambda a: a.update({("tree-step.sh", "coherence"): COHERENCE + extra})))
# The merge gate's `reason=` lines repeat (one per refused precondition);
# every fact beside them is read once.
ARMED = ("refused\nreason=unarmed\nreason=unclean\nfact.audit=unclean\nfact.pr=https://github.com/keepur/fixture/pull/7\n"
         "fact.base=epic/kpr-1\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\n"
         "fact.unregistered=abc1234\nfact.unresolved=none\nfact.merged=1\n")
COUNT[0] += 1
try:
    first, c = gather.coherence_answer(ARMED, merge=True)
    if (first, c.get("reason")) != ("refused", ["unarmed", "unclean"]):
        FAILS.append("r30 coherence_answer control: the merge gate's reasons read: %r" % ((first, c.get("reason")),))
except gather.Exit as e:
    FAILS.append("r30 coherence_answer control: the merge gate's two reasons read (exit %d: %s)" % (e.code, e.msg))
for label, text in (("fact.audit twice", ARMED + "fact.audit=clean\n"),
                    ("fact.unregistered twice", ARMED + "fact.unregistered=none\n")):
    r30_exit("coherence_answer --merge: %s" % label, lambda text=text: gather.coherence_answer(text, merge=True))
# merge(): the target-mismatch refusal (exit 1) is read from the answer read
# once; a repeated fact there is a failed read (exit 2), never a mismatch
# named by either copy.
saved = {k: getattr(gather, k) for k in ("script", "git")}
MISMATCH = ("refused\nreason=target-mismatch\nfact.audit=clean\nfact.pr=https://github.com/other/fixture/pull/7\n"
            "fact.base=-\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=yes\n"
            "fact.unregistered=none\nfact.unresolved=none\nfact.merged=1\n")
try:
    gather.git = lambda repo, *a, whole=False: (0, "epic/kpr-1")
    for label, audit, want in (("control: one repository", MISMATCH, 1),
                               ("two repositories", MISMATCH + "fact.repository=other/fixture\n", 2),
                               ("the label twice", MISMATCH + "fact.label=no\n", 2)):
        answers = {"epic-tree.sh": "KPR-1\n", "tree-step.sh": audit}
        gather.script = lambda name, *args, ok=(0,), answers=answers: (1 if name == "tree-step.sh" else 0, answers[name])
        COUNT[0] += 1
        try:
            gather.merge(["KPR-2", "--repo", ".", "--pr", "https://github.com/other/fixture/pull/7", "--run", RUN])
            FAILS.append("r30 merge: a target-mismatch answer with %s answered a step" % label)
        except gather.Exit as e:
            if e.code != want:
                FAILS.append("r30 merge: a target-mismatch answer with %s: exit %d, want %d (%s)" % (label, e.code, want, e.msg))
    # post_merge: the registration is read from the audit's answer, each fact once.
    gather.git = ls_git(2, "")
    saved.update({k: getattr(gather, k) for k in ("worktree_of", "gql", "comment_nodes", "git_has")})
    gather.worktree_of = lambda repo, h: None
    gather.git_has = lambda repo, what, ref: False
    gather.gql = lambda q, v: {"issue": {"state": {"type": "started"}}}
    gather.comment_nodes = lambda t: []
    for label, reg, ok in (("control", REGISTERED, True), ("fact.entry twice", REGISTERED + "fact.entry=e8\n", False),
                           ("fact.registered twice", REGISTERED + "fact.registered=no\n", False)):
        gather.script = lambda name, *args, ok=(0,), reg=reg: (0, reg)
        facts_, lines_ = {}, []
        COUNT[0] += 1
        try:
            gather.post_merge("KPR-1", "KPR-2", "mokie/kpr-2", ".", "https://github.com/keepur/fixture/pull/7", "b" * 40,
                              facts_, lines_)
            if not ok:
                FAILS.append("r30 post_merge: a registration answer with %s read: %r" % (label, lines_))
            elif "fact.entry=e9" not in lines_:
                FAILS.append("r30 post_merge control: the registration reads: %r" % (lines_,))
        except gather.Exit as e:
            if ok or e.code != 2:
                FAILS.append("r30 post_merge: a registration answer with %s: exit %d (%s)" % (label, e.code, e.msg))
finally:
    for k, v in saved.items():
        setattr(gather, k, v)
# (b) the shared reader itself.
kv_answer = getattr(gather.lr, "kv_answer", None)
COUNT[0] += 1
if kv_answer is None:
    FAILS.append("r30 lane_records.kv_answer: absent (the one reader of a key=value answer)")
else:
    for text, rep, want in (("a=1\nb=2\n", (), {"a": "1", "b": "2"}), ("first\na=x=y\n", (), {"a": "x=y"}),
                            ("reason=p\nreason=q\na=1", ("reason",), {"reason": ["p", "q"], "a": "1"}),
                            ("a=Straße\n", (), {"a": "Straße"}), ("a=1\na=1\n", (), None), ("a=1\nb=2\na=3\n", (), None),
                            ("a=1\nreason=p\na=2", ("reason",), None)):
        COUNT[0] += 1
        try:
            got = kv_answer(text, "the answer", rep)
            if got != want:
                FAILS.append("r30 kv_answer(%r, %r): got %r, want %r" % (text, rep, got, want))
        except ValueError:
            if want is not None:
                FAILS.append("r30 kv_answer(%r, %r) must read" % (text, rep))

# --- Pre-PR r31 (finding 2): an identity read from a key=value fact or an
# argument is one id (lane_records.ident), never a truthiness check. Through
# main(): `fact.entry=   ` or `fact.entry=e 9`, with a matching --routed,
# answered step=done, exit 0. Every post-merge fact stubbed done, so only the
# entry and --routed decide.
import contextlib  # noqa: E402
import io  # noqa: E402
R31_PR = "https://github.com/keepur/fixture/pull/7"
R31_SHA = "b" * 40
R31_AUDIT = ("armed\nfact.audit=clean\nfact.label=yes\nfact.repository=keepur/fixture\nfact.branch=published\n"
             "fact.merged=1\nfact.unregistered=none\nfact.unresolved=none\n")
R31_REG = ("clean\nfact.label=no\nfact.repository=keepur/fixture\nfact.branch=published\nfact.merged=1\n"
           "fact.unregistered=none\nfact.unresolved=none\nfact.registered=%s\nfact.entry=%s\n")
saved = {k: getattr(gather, k) for k in ("script", "git", "run", "run_bytes", "worktree_of", "gql", "comment_nodes")}
saved_dc = gather.es.done_comment_of
r31_err = []
try:
    def r31_git(repo, *args, whole=False):
        if args[:2] == ("rev-parse", "--abbrev-ref"):
            return 0, "epic/kpr-1"
        if args[0] == "ls-remote":
            return 2, ""
        if args[:3] == ("rev-parse", "--verify", "-q"):
            return 1, ""
        raise AssertionError("r31: an unexpected git read %r" % (args,))
    gather.git = r31_git
    gather.run = lambda cmd, cwd=None, env=None: (0, R31_SHA + "\n", "")  # verify-merge.sh: merged
    gather.run_bytes = lambda cmd, cwd=None, env=None: (0, json.dumps(
        {"state": "MERGED", "headRefName": "mokie/kpr-2", "headRefOid": "c" * 40, "baseRefName": "epic/kpr-1",
         "number": 7}).encode(), "")
    gather.worktree_of = lambda repo, h: None
    gather.gql = lambda q, v: {"issue": {"state": {"type": "completed"}}}
    gather.comment_nodes = lambda t: []
    gather.es.done_comment_of = lambda nodes, sha, url: True

    def r31_main(registered, entry, routed, run="srid-me"):
        reg = R31_REG % (registered, entry)
        gather.script = lambda name, *args, ok=(0,), reg=reg: (
            0, {"epic-tree.sh": "KPR-1\n"}.get(name) or (reg if "--sha" in args else R31_AUDIT))
        argv = ["merge", "KPR-2", "--repo", ".", "--pr", R31_PR, "--run", run]
        if routed is not None:
            argv += ["--routed", routed]
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            rc = gather.main(argv)
        return rc, out.getvalue()
    COUNT[0] += 1
    rc, out = r31_main("yes", "e9", "e9")
    if rc != 0 or "step=done" not in out.split("\n")[:1]:
        FAILS.append("r31 merge control: a registered entry e9 routed e9 must answer done: %d %r" % (rc, out))
    for label, registered, entry, routed, run in (
            ("fact.entry=   , --routed '   ' (the repro)", "yes", "   ", "   ", "srid-me"),
            ("fact.entry=e 9, --routed 'e 9' (the repro)", "yes", "e 9", "e 9", "srid-me"),
            ("fact.entry=e\\t9", "yes", "e\t9", "e9", "srid-me"),
            ("fact.entry= e9", "yes", " e9", "e9", "srid-me"),
            ("fact.entry=e9 ", "yes", "e9 ", "e9", "srid-me"),
            ("fact.entry=e`9", "yes", "e`9", "e`9", "srid-me"),
            ("fact.entry=e\\x019", "yes", "e\x019", "e\x019", "srid-me"),
            ("fact.entry= (empty, registered)", "yes", "", "", "srid-me"),
            ("fact.entry=e9 beside registered=no", "no", "e9", "e9", "srid-me"),
            ("--routed 'e9 ' (padded)", "yes", "e9", "e9 ", "srid-me"),
            ("--routed '' (empty)", "yes", "e9", "", "srid-me"),
            ("--run ' ' (whitespace)", "yes", "e9", "e9", " "),
            ("--run 'srid\\x01me' (a control character)", "yes", "e9", "e9", "srid\x01me")):
        COUNT[0] += 1
        rc, out = r31_main(registered, entry, routed, run)
        if rc != 2 or "step=" in out:
            FAILS.append("r31 merge: %s must be a failed read (exit 2), got %d %r" % (label, rc, out))
    # A valid non-ASCII entry id reads (Ruling 9: matched exactly).
    COUNT[0] += 1
    rc, out = r31_main("yes", "eé9", "eé9")
    if rc != 0 or "step=done" not in out.split("\n")[:1]:
        FAILS.append("r31 merge control: a non-ASCII entry id routed exactly must answer done: %d %r" % (rc, out))
    COUNT[0] += 1
    rc, out = r31_main("no", "-", None)
    if rc != 0 or "step=publish" not in out.split("\n")[:1]:
        FAILS.append("r31 merge control: an unregistered SHA must answer publish: %d %r" % (rc, out))
finally:
    for k, v in saved.items():
        setattr(gather, k, v)
    gather.es.done_comment_of = saved_dc
# select and adopt: --run and --session by the one id rule (r31: the main
# loop's `[^\s`]+` let a control or format character through).
for argv in (["select", "KPR-1", "--run", "srid\x01me", "--repo", "."], ["select", "KPR-1", "--run", "srid​me", "--repo", "."],
             ["adopt", "KPR-2", "--lane", "deliver", "--run", "srid\x01me"],
             ["adopt", "KPR-2", "--lane", "deliver", "--run", "srid-me", "--session", "sess\x01"]):
    COUNT[0] += 1
    err = io.StringIO()
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
        rc = gather.main(argv)
    if rc != 2 or "must be one id" not in err.getvalue():
        FAILS.append("r31 main(%r): a malformed id must be a usage error (exit 2), got %d %r" % (argv, rc, err.getvalue()))
# The parsers themselves (a caller past main): select's parse, adopt, merge.
for label, call in (("parse --run 'srid me'", lambda: gather.parse(["KPR-1", "--run", "srid me", "--repo", "."])),
                    ("parse --run 'srid\x01me'", lambda: gather.parse(["KPR-1", "--run", "srid\x01me", "--repo", "."])),
                    ("adopt --run ' '", lambda: gather.adopt(["KPR-2", "--lane", "deliver", "--run", " "])),
                    ("adopt --session 'sess 1'", lambda: gather.adopt(["KPR-2", "--lane", "deliver", "--run", "srid-me",
                                                                       "--session", "sess 1"])),
                    ("merge --run ' '", lambda: gather.merge(["KPR-2", "--repo", ".", "--pr", R31_PR, "--run", " "])),
                    ("merge --routed 'e 9'", lambda: gather.merge(["KPR-2", "--repo", ".", "--pr", R31_PR, "--run", "srid-me",
                                                                   "--routed", "e 9"]))):
    COUNT[0] += 1
    try:
        call()
        FAILS.append("r31 %s: a malformed id must be a usage error" % label)
    except gather.Exit as e:
        if e.code != 2 or "usage" not in e.msg:
            FAILS.append("r31 %s: want a usage error (exit 2), got %d %s" % (label, e.code, e.msg))
# The identities of the gather's other key=value answers, by the one id rule:
# a capacity row's child, run and entry id; the audited repository.
for label, cap in (("a capacity row's run holding a control character", "park=p1 gate=review-final child=KPR-2 run=srid\x01 id=e1\n"),
                   ("a capacity row's child holding a format character", "park=p1 gate=review-final child=KPR-2\u200b run=srid id=e1\n"),
                   ("a capacity row's id holding a backtick", "park=p1 gate=review-final child=KPR-2 run=srid id=e`1\n")):
    r30_exit("r31 capacity_rows: " + label, lambda cap=cap: gather.capacity_rows("KPR-1", cap + "newest-gate=-\n"))
COUNT[0] += 1
try:
    if gather.capacity_rows("KPR-1", "park=p1 gate=review-final child=KPR-2 run=srid-\u00e9 id=e1\nnewest-gate=-\n") \
            != [{"child": "KPR-2", "run": "srid-\u00e9"}]:
        FAILS.append("r31 capacity_rows control: a non-ASCII run id must read exactly")
except gather.Exit as e:
    FAILS.append("r31 capacity_rows control: a non-ASCII run id must read: %s" % e.msg)
r30_exit("r31 coherence_answer: fact.repository holding a control character",
         lambda: gather.coherence_answer(R31_AUDIT.replace("keepur/fixture", "keepur/fix\x01ture"), merge=True))
# changed_paths: every path git diff answers is a repository-relative tree
# path (r31 finding 1's class): `../x`, `/x`, `./x` or `a//x` is an unknown
# surface (None), never a changed path.
saved_rb = gather.run_bytes
try:
    for diff, want in ((b"src/x.ts\0", ["src/x.ts"]), ("src/Stra\u00dfe.ts\0".encode(), ["src/Stra\u00dfe.ts"]),
                       (b"../x.ts\0", None), (b"/x.ts\0", None), (b"./x.ts\0", None), (b"src//x.ts\0", None),
                       (b"src/x.ts\0src/../y\0", None), (b"src/\0", None)):
        def r31_rb(cmd, cwd=None, env=None, diff=diff):
            if "for-each-ref" in cmd:
                return 0, b"refs/heads/mokie/kpr-3-work\n", ""
            if "merge-base" in cmd:
                return 0, b"a" * 40 + b"\n", ""
            return 0, diff, ""
        gather.run_bytes = r31_rb
        COUNT[0] += 1
        got = gather.changed_paths(".", "KPR-1", "KPR-3")
        if got != want:
            FAILS.append("r31 changed_paths over a diff answering %r: got %r, want %r" % (diff, got, want))
finally:
    gather.run_bytes = saved_rb
# Pre-PR r32 (finding 1's sweep): changed_paths reads every ref fully
# qualified. A local branch named `origin/epic/kpr-1` (here at the lane's own
# tip) won `merge-base origin/epic/kpr-1 <lane>` as typed, so the lane's
# merge-base was its own tip and its changed paths read as none (revert: [],
# a surface missing src/x.ts). Real git, a repository of its own.
import tempfile as _tf  # noqa: E402
with _tf.TemporaryDirectory() as r32:
    r32_env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t",
                   GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")

    def r32_git(*a):
        return subprocess.run(["git", "-C", os.path.join(r32, "repo")] + list(a), check=True, capture_output=True,
                              text=True, env=r32_env).stdout.strip()
    subprocess.run(["git", "init", "-q", "--bare", os.path.join(r32, "origin.git")], check=True, env=r32_env)
    subprocess.run(["git", "init", "-q", "-b", "epic/kpr-1", os.path.join(r32, "repo")], check=True, env=r32_env)
    r32_git("commit", "-q", "--allow-empty", "-m", "the epic")
    r32_git("remote", "add", "origin", os.path.join(r32, "origin.git"))
    r32_git("push", "-q", "origin", "epic/kpr-1")
    r32_git("fetch", "-q", "origin")
    r32_git("checkout", "-q", "-b", "mokie/kpr-3-work")
    os.makedirs(os.path.join(r32, "repo", "src"))
    open(os.path.join(r32, "repo", "src", "x.ts"), "w").write("x\n")
    r32_git("add", "src/x.ts")
    r32_git("commit", "-q", "-m", "the lane")
    r32_git("checkout", "-q", "epic/kpr-1")
    COUNT[0] += 1
    got = gather.changed_paths(os.path.join(r32, "repo"), "KPR-1", "KPR-3")
    if got != ["src/x.ts"]:
        FAILS.append("r32 changed_paths control: the lane's surface %r" % (got,))
    r32_git("branch", "origin/epic/kpr-1", "mokie/kpr-3-work")
    COUNT[0] += 1
    got = gather.changed_paths(os.path.join(r32, "repo"), "KPR-1", "KPR-3")
    if got != ["src/x.ts"]:
        FAILS.append("r32 changed_paths: a local branch named origin/epic/kpr-1 answered for origin's: %r" % (got,))
# Pre-PR r32 (finding 4, r31's regression): git lists an untracked nested
# repository as `dir/`; r31's tree-path grammar refused it, so dirty_paths
# answered exit 2 where it answered the path (merge: fact.worktree-clean=no),
# and `.keepur/x/` exit 2 where it was skipped. Real git: a nested
# repository and an untracked directory's file are dirt, `.keepur/x/` none.
with _tf.TemporaryDirectory() as r32w:
    subprocess.run(["git", "init", "-q", r32w], check=True, env=r32_env)
    subprocess.run(["git", "-C", r32w, "commit", "-q", "--allow-empty", "-m", "x"], check=True, env=r32_env)
    for setup, want in (((), []), ((("repo", ".keepur/x"),), []), ((("repo", "nested"),), ["nested/"]),
                        ((("file", "d/e/f"),), ["d/e/f"])):
        for kind, rel in setup:
            if kind == "repo":
                subprocess.run(["git", "init", "-q", os.path.join(r32w, rel)], check=True, env=r32_env)
            else:
                os.makedirs(os.path.dirname(os.path.join(r32w, rel)), exist_ok=True)
                open(os.path.join(r32w, rel), "w").write("f\n")
        COUNT[0] += 1
        try:
            got = gather.dirty_paths(r32w)
        except gather.Exit as e:
            got = "Exit %s: %s" % (e.code, e.msg)
        if got != want:
            FAILS.append("r32 dirty_paths over %r: got %r want %r" % (setup, got, want))
        for kind, rel in setup:
            shutil.rmtree(os.path.join(r32w, rel.split("/")[0]))
# Pre-PR r32 (finding 5): a status answer missing a record never reads as
# clean alone. Status answering clean (here nothing, or the receipt cache)
# beside a second read naming dirt answers the dirt (revert: [], the merge's
# fact.worktree-clean=yes); a failed, torn or self-contradicting second read
# is exit 2; a second read agreeing (the receipt cache alone) is clean.
saved_rb = gather.run_bytes
try:
    for status, diff, others, want in (
            (b"", (0, b""), (0, b"wip.ts\0"), ["wip.ts"]),
            (b"?? .keepur/r.json\0", (1, b"f.txt\0"), (0, b".keepur/r.json\0"), ["f.txt"]),
            (b"", (0, b""), (0, b"nested/\0"), ["nested/"]),
            (b"", (0, b""), (0, b".keepur/r.json\0.keepur/x/\0"), []),
            (b"", (0, b""), (0, b""), []),
            (b"", (128, b""), (0, b""), 2), (b"", (0, b""), (128, b""), 2), (b"", (1, b""), (0, b""), 2),
            (b"", (0, b"f.txt\0"), (0, b""), 2), (b"", (0, b""), (0, b"wip.ts"), 2), (b"", (0, b""), (0, b"../x\0"), 2)):
        def r32_rb(cmd, cwd=None, env=None, status=status, diff=diff, others=others):
            if "status" in cmd:
                return 0, status, ""
            if "diff" in cmd:
                return diff[0], diff[1], ""
            return others[0], others[1], ""
        gather.run_bytes = r32_rb
        COUNT[0] += 1
        try:
            got = gather.dirty_paths("/w")
        except gather.Exit as e:
            got = e.code
        if got != want:
            FAILS.append("r32 dirty_paths: status %r, diff %r, others %r: got %r want %r" % (status, diff, others, got, want))
finally:
    gather.run_bytes = saved_rb
r31_tp = getattr(gather.lr, "tree_path", None)
COUNT[0] += 1
if r31_tp is None:
    FAILS.append("r31 lane_records.tree_path: absent (the one grammar of a git path)")
else:
    for p, absolute, ok in (("src/a.ts", False, True), ("Straße/x", False, True), (".keepur/r.json", False, True),
                            ("a..b/c", False, True), ("../x", False, False), ("/x", False, False), ("./x", False, False),
                            ("a//x", False, False), ("a/", False, False), ("", False, False), ("a/./b", False, False),
                            ("a/../b", False, False), ("x�", False, False), ("/tmp/wt", True, True), ("/", True, True),
                            ("tmp/wt", True, False), ("//tmp", True, False), ("/tmp/../wt", True, False),
                            ("/tmp/wt/", True, False)):
        COUNT[0] += 1
        try:
            r31_tp(p, "a path", absolute=absolute)
            if not ok:
                FAILS.append("r31 tree_path(%r, absolute=%s) must fail" % (p, absolute))
        except ValueError:
            if ok:
                FAILS.append("r31 tree_path(%r, absolute=%s) must read" % (p, absolute))

# --- KPR-906: the gate's legacy opt-in (spec § 1, § 2) -------------------------------
# The seven pinned claim records, verbatim with their real ids (fixtures/
# legacy-pinned-records.json, fetched read-only); the eighth pin, KPR-508's
# register entry, holds no body here and is checked by its id alone. With the opt-in, each is
# removed only when its own carrying node reads a done state; every other
# outcome refuses as today (revert: the record refused the whole answer, or a
# wider rule skipped an edited record, another id, or an active issue's).
import copy  # noqa: E402
import hashlib  # noqa: E402

lr = gather.lr
LEGACY = json.load(open(os.path.join(HERE, "fixtures", "legacy-pinned-records.json")))
GOOD = [{"id": "c-good-1", "createdAt": T(1), "body": "# Ticket Claim\n\n- Session run id: `srid-1`\n- Exit state: `completed`\n"},
        {"id": "c-good-2", "createdAt": T(3), "body": "plain prose, café"}]


def legacy_answer(rec, state="completed", body=None, cid=None, with_state=True):
    pinned = {"id": cid or rec["id"], "createdAt": T(2), "body": rec["body"] if body is None else body}
    issue = {"identifier": rec["issue"], "comments": {"nodes": [GOOD[0], pinned, GOOD[1]]}}
    if with_state:
        issue["state"] = {"type": state}
    return json.dumps({"data": {"issue": issue}}, ensure_ascii=False).encode("utf-8")


def legacy_refuses(label, raw, legacy="decided"):
    COUNT[0] += 1
    try:
        lr.gate(raw, "the answer", legacy=legacy)
        FAILS.append("KPR-906 gate: %s must refuse" % label)
    except ValueError:
        pass


KPR508_PIN = "632c8033-7f73-4a51-ad26-7a2c0a423e36"  # a register entry whose body is held out of the fixture
COUNT[0] += 1
if sorted([r["id"] for r in LEGACY] + [KPR508_PIN]) != sorted(lr.LEGACY_PINS) or len(LEGACY) != 7:
    FAILS.append("KPR-906: the pins are the fixture's seven ids plus KPR-508's: %r" % sorted(lr.LEGACY_PINS))
for rec in LEGACY:
    COUNT[0] += 1
    if hashlib.sha256(rec["body"].encode("utf-8")).hexdigest() != lr.LEGACY_PINS.get(rec["id"]):
        FAILS.append("KPR-906 pin %s: its hash is not the fixture body's" % rec["id"])
    for st in lr.DONE_STATES:
        COUNT[0] += 1
        raw = legacy_answer(rec, st)
        want = json.loads(raw)
        want["data"]["issue"]["comments"]["nodes"] = copy.deepcopy(GOOD)
        try:
            got = lr.gate(raw, "the answer", legacy="decided")
        except ValueError as e:
            got = repr(e)
        if got != want:
            FAILS.append("KPR-906 %s under %s: removed, the rest unchanged (got %r)" % (rec["id"], st, str(got)[:200]))
    for st in ("started", "duplicate", "unstarted", "backlog", "triage"):
        legacy_refuses("%s on a %s issue" % (rec["id"], st), legacy_answer(rec, st))
    edits = [("a trailing space", rec["body"] + " ")]
    if "- Exit state: `" in rec["body"]:
        import re as _re
        edits.append(("reopened to <open>", _re.sub(r"- Exit state: `[^`]*`", "- Exit state: `<open>`", rec["body"])))
    for label, body in edits:
        legacy_refuses("%s with %s" % (rec["id"], label), legacy_answer(rec, body=body))
    legacy_refuses("%s's body under another id" % rec["id"], legacy_answer(rec, cid="0a0a0a0a-0000-4000-8000-000000000000"))
    other = next(r for r in LEGACY if r["id"] != rec["id"])
    legacy_refuses("%s's id with another pinned body" % rec["id"], legacy_answer(rec, body=other["body"]))
    legacy_refuses("%s without the opt-in" % rec["id"], legacy_answer(rec), legacy=None)
    legacy_refuses("%s whose carrying node has no state" % rec["id"], legacy_answer(rec, with_state=False))
    for st in ("Completed", "done", "completed�", "", "completed "):
        legacy_refuses("%s under a state type %r outside the vocabulary" % (rec["id"], st), legacy_answer(rec, st))
# The decided form refuses a state outside the vocabulary or a missing one by
# its own message (never read as done, nor left to the id rule alone).
for raw, want in ((legacy_answer(LEGACY[0], "done"), "outside Linear's vocabulary"),
                  (legacy_answer(LEGACY[0], with_state=False), "state is not in the answer")):
    COUNT[0] += 1
    try:
        lr.gate(raw, "the answer", legacy="decided")
        FAILS.append("KPR-906: %s must refuse" % want)
    except ValueError as e:
        if want not in str(e):
            FAILS.append("KPR-906: %r refuses naming %r" % (str(e), want))
# A page holding a pinned record and an unpinned malformed one refuses, on the latter.
COUNT[0] += 1
d = json.loads(legacy_answer(LEGACY[1]))
d["data"]["issue"]["comments"]["nodes"].append({"id": "c-bad", "createdAt": T(4),
                                                 "body": "# Driver Claim\n\n- Session run id: `drv-[Function: now]-x`\n"})
try:
    lr.gate(json.dumps(d), "the answer", legacy="decided")
    FAILS.append("KPR-906: an unpinned malformed record beside a pinned one must refuse")
except ValueError as e:
    if "c-bad" not in str(e) and "drv-[Function: now]-x" not in str(e):
        FAILS.append("KPR-906: the refusal names the unpinned record: %r" % (str(e),))
# Without the opt-in the gate is today's: a clean answer reads to the same
# document, and a pinned record refuses with the same message.
for raw in (json.dumps({"data": {"issue": {"comments": {"nodes": GOOD}}}}), legacy_answer(LEGACY[6])):
    COUNT[0] += 1
    def today(raw=raw):
        try:
            return lr.machine(lr.loads(raw, "the answer"), "the answer")
        except ValueError as e:
            return repr(e)
    try:
        got = lr.gate(raw, "the answer")
    except ValueError as e:
        got = repr(e)
    if got != today():
        FAILS.append("KPR-906: the gate without the opt-in moved: %r" % (str(got)[:200],))
# The deferred form: every pinned record is handed back, whatever the state,
# and an answer holding none hands back nothing and reads as gate() does.
for rec in LEGACY:
    COUNT[0] += 1
    raw = legacy_answer(rec, with_state=False)
    try:
        doc, held = lr.gate_deferring(raw, "the page")
        ok = [n["id"] for n in doc["data"]["issue"]["comments"]["nodes"]] == ["c-good-1", "c-good-2"] \
            and [n["id"] for n in held] == [rec["id"]] and held[0]["body"] == rec["body"]
    except ValueError as e:
        ok = repr(e)
    if ok is not True:
        FAILS.append("KPR-906 gate_deferring %s: the record handed back, the rest kept (%r)" % (rec["id"], ok))
COUNT[0] += 1
raw = json.dumps({"data": {"issue": {"comments": {"nodes": GOOD}}}})
if lr.gate_deferring(raw, "the page") != (lr.gate(raw, "the page"), []):
    FAILS.append("KPR-906 gate_deferring: an answer with no pinned record reads as gate() and holds nothing")
COUNT[0] += 1
try:
    lr.gate_deferring(legacy_answer(LEGACY[0], body=LEGACY[0]["body"] + " "), "the page")
    FAILS.append("KPR-906 gate_deferring: an edited pinned record is not deferred: it refuses")
except ValueError:
    pass
# Select (KPR-906 § 3): gather's gql opts in, decided by the children page's
# own `state { type }`. Through fixtures/fake-linear-tree.py, an epic whose
# `completed` child carries DOD-1105's cb94311f is selected for; the same
# child `started` exits 2 (revert: the page refused for the done child).
import tempfile  # noqa: E402

FLT = os.path.join(HERE, "fixtures", "fake-linear-tree.py")
CB = next(r for r in LEGACY if r["id"].startswith("cb94311f"))


def flt_select(child_state):
    tmpd = tempfile.mkdtemp(prefix="kpr906-select-")
    state = os.path.join(tmpd, "state.json")
    json.dump({"issues": [
        {"identifier": "KPR-1", "labels": ["epic", "epic-signed-off"], "state": "started"},
        {"identifier": "KPR-2", "parent": "KPR-1", "state": child_state,
         "comments": [{"id": "c-ok", "createdAt": T(1), "body": "plain prose"},
                      {"id": CB["id"], "createdAt": T(2), "body": CB["body"]}]}]}, open(state, "w"))

    def fake_rb(cmd, cwd=None, env=None):
        assert cmd[:2] == ["bash", "-c"] and "linear_gql" in cmd[2], cmd
        r = subprocess.run([sys.executable, FLT, state, cmd[5], cmd[6]], capture_output=True)
        return r.returncode, r.stdout, r.stderr.decode("utf-8", "replace")

    def fake_script(name, *args, ok=(0,)):
        if (name, args[0]) == ("successor.sh", "dormant"):
            return 1, "active actor=KPR-1 readiness=- resumption=-\n"
        return 0, ANSWERS[(name, args[0])]

    saved = (gather.gql, gather.run_bytes, gather.script)
    gather.gql, gather.run_bytes, gather.script = _REAL_GQL, fake_rb, fake_script
    try:
        f = gather.gather("KPR-1", {"run": RUN, "repo": ".", "surfaces": {}, "park": [], "ceiling": 3})
        return 0, gather.decide("KPR-1", f, False), f
    except gather.Exit as e:
        return e.code, e.msg, None
    finally:
        gather.gql, gather.run_bytes, gather.script = saved
        shutil.rmtree(tmpd)


COUNT[0] += 1
rc, out, f = flt_select("completed")
if rc != 0 or "next=" not in out or [c["state"] for c in f["children"]] != ["completed"]:
    FAILS.append("KPR-906 select: an epic whose completed child carries cb94311f is selected for: %r %r" % (rc, out))
for st in ("started", "duplicate"):
    COUNT[0] += 1
    rc, out, _ = flt_select(st)
    if rc != 2 or "an unreadable Linear answer" not in out:
        FAILS.append("KPR-906 select: the child %s must exit 2 with an unreadable Linear answer: %r %r" % (st, rc, out))

# select's done set and state vocabulary are the gate's, never a copy.
COUNT[0] += 1
if es.DONE_STATES is not lr.DONE_STATES or gather.STATE_TYPES is not lr.STATE_TYPES:
    FAILS.append("KPR-906: select's DONE_STATES and STATE_TYPES are lane_records' one definition")

# KPR-801 § 5: the epic-level stop order is one function select_of calls; the
# digest's since markers are one pure helper.
for labels, state, want in ((["epic"], "started", "gate1"),
                            (["epic", "epic-signed-off"], "started", None),
                            (["epic", "epic-signed-off", "blocked"], "started", "blocked"),
                            (["epic", "blocked"], "started", "gate1"),
                            (["epic", "epic-signed-off", "blocked"], "completed", "terminal"),
                            (["epic", "landed-in-parent"], "started", "terminal")):
    COUNT[0] += 1
    if es.epic_stop(labels, state) != want:
        FAILS.append("KPR-801 epic_stop(%r, %r): %r, want %r" % (labels, state, es.epic_stop(labels, state), want))
COUNT[0] += 1
import inspect  # noqa: E402
if "epic_stop(" not in inspect.getsource(es.select_of) or '"epic-signed-off" not in elabels' in inspect.getsource(es.select_of):
    FAILS.append("KPR-801: select_of restates the epic-level stop order")
for got, want in ((es.since("2026-10-01T00:00:00.000Z"), "2026-10-01T00:00:00Z"),
                  (es.since(["2026-10-01T00:00:00Z", "bad", "2026-10-02T01:02:03+00:00"]), "2026-10-02T01:02:03Z"),
                  (es.since(None), "-"), (es.since(["", "x"]), "-"),
                  (es.since_label([{"createdAt": "2026-10-01T00:00:00Z", "addedLabels": [{"name": "blocked"}]},
                                   {"createdAt": "2026-10-05T00:00:00Z", "addedLabels": [{"name": "other"}]},
                                   {"createdAt": "2026-10-02T00:00:00Z", "addedLabels": [{"name": "blocked"}]}],
                                  "blocked"), "2026-10-02T00:00:00Z"),
                  (es.since_label([], "blocked"), "-")):
    COUNT[0] += 1
    if got != want:
        FAILS.append("KPR-801 since: %r, want %r" % (got, want))

# KPR-1034: the MODE register's Held and Order (register-kind.sh mode's held=
# and order=). A held child is never offered, in any role; the waterfall gate
# does not wait on it; Order breaks every tie within a kind.
import epic_step_facts  # noqa: E402  (the module's facts(): the name is rebound above)


def gated(children, held=(), order=(), **kw):
    f = epic_step_facts.facts(children, **kw)
    f["mode"]["held"], f["mode"]["order"] = list(held), list(order)
    return f


expect("KPR-1034 revert: without a hold, Linear order offers the first mature-ready child",
       gated([mature_ready("KPR-2"), mature_ready("KPR-3")], mode="waterfall", concurrency=1),
       next="mature", ticket="KPR-2", held="-")
expect("KPR-1034: a held mature-ready child is never offered (the KPR-894 case)",
       gated([mature_ready("KPR-2"), mature_ready("KPR-3")], held=["KPR-2"], mode="waterfall", concurrency=1),
       next="mature", ticket="KPR-3", fill="KPR-3:mature", held="KPR-2")
expect("KPR-1034: only held children left: none, never the held one",
       gated([mature_ready("KPR-2"), merged("KPR-3")], held=["KPR-2"], mode="waterfall"),
       next="none", ticket="-", fill="-", held="KPR-2")
expect("KPR-1034: a held deliver-ready child is never delivered",
       gated([ready("KPR-2"), ready("KPR-3")], held=["KPR-2"], concurrency=1), next="deliver", ticket="KPR-3", held="KPR-2")
expect("KPR-1034: a held parked lane is never resumed",
       gated([parked("KPR-2"), mature_ready("KPR-3")], held=["KPR-2"], concurrency=1),
       next="mature", ticket="KPR-3", held="KPR-2")
expect("KPR-1034: a held ready-to-merge child is never merged",
       gated([to_merge("KPR-2"), mature_ready("KPR-3")], held=["KPR-2"], concurrency=1),
       next="mature", ticket="KPR-3", held="KPR-2")
expect("KPR-1034: two ready-to-merge children ready at the same time merge in Order",
       gated([to_merge("KPR-2"), to_merge("KPR-3")], order=["KPR-3", "KPR-2"], concurrency=1), next="merge", ticket="KPR-3")
expect("KPR-1034: oldest-ready still outranks Order",
       gated([to_merge("KPR-2", 3), to_merge("KPR-3", 5)], order=["KPR-3", "KPR-2"], concurrency=1), next="merge", ticket="KPR-2")
expect("KPR-1034 revert: the ready-to-merge child merges unheld",
       gated([to_merge("KPR-2"), mature_ready("KPR-3")], concurrency=1), next="merge", ticket="KPR-2")
expect("KPR-1034: the waterfall gate does not wait on a held, unmatured child",
       gated([ready("KPR-2"), mature_ready("KPR-3")], held=["KPR-3"], mode="waterfall", concurrency=1),
       next="deliver", ticket="KPR-2", held="KPR-3")
expect("KPR-1034 revert: unheld, the unmatured child shuts the waterfall gate and matures first",
       gated([ready("KPR-2"), mature_ready("KPR-3")], mode="waterfall", concurrency=1), next="mature", ticket="KPR-3")
expect("KPR-1034: a running lane on a held child is not preempted (it stays active, no excess)",
       gated([active("KPR-2", MAT, []), mature_ready("KPR-3")], held=["KPR-2"], mode="waterfall", concurrency=1),
       next="none", active="KPR-2", excess="-", held="KPR-2")
expect("KPR-1034: a done held child is not listed held",
       gated([merged("KPR-2"), mature_ready("KPR-3")], held=["KPR-2"]), next="mature", ticket="KPR-3", held="-")
expect("KPR-1034: a held id that names no child is ignored",
       gated([mature_ready("KPR-2")], held=["KPR-77"]), next="mature", ticket="KPR-2", held="-")
expect("KPR-1034: ties follow the declared Order (the KPR-1022 case)",
       gated([mature_ready("KPR-2"), mature_ready("KPR-3"), mature_ready("KPR-4")], order=["KPR-4", "KPR-2", "KPR-3"],
             mode="waterfall", concurrency=1), next="mature", ticket="KPR-4")
expect("KPR-1034: the fill follows Order; an unlisted child comes after the listed ones, in Linear order",
       gated([ready("KPR-2"), ready("KPR-3"), ready("KPR-4"), ready("KPR-5")], order=["KPR-5", "KPR-3"], concurrency=4),
       next="deliver", ticket="KPR-5", fill="KPR-5:deliver,KPR-3:deliver,KPR-2:deliver,KPR-4:deliver")
expect("KPR-1034: Order ranks within a kind, never across the mode's kind order",
       gated([ready("KPR-2"), mature_ready("KPR-3"), ready("KPR-4")], order=["KPR-3", "KPR-4", "KPR-2"], concurrency=3),
       next="deliver", ticket="KPR-4", fill="KPR-4:deliver,KPR-2:deliver")
expect("KPR-1034: resumes follow Order too",
       gated([parked("KPR-2"), parked("KPR-3")], order=["KPR-3"], concurrency=1), next="resume", ticket="KPR-3")
expect("KPR-1034: the excess follows Order within a kind",
       gated([active("KPR-2", MAT), active("KPR-3", MAT)], order=["KPR-3", "KPR-2"], mode="waterfall", concurrency=1),
       excess="KPR-2")
expect("KPR-1034: Held and Order together (the KPR-1023 case: 1032 and 1029 held, 1031 next by Order)",
       gated([mature_ready("KPR-29"), merged("KPR-30"), mature_ready("KPR-31"), mature_ready("KPR-32")],
             held=["KPR-32", "KPR-29"], order=["KPR-30", "KPR-31", "KPR-32", "KPR-29"], mode="waterfall", concurrency=1),
       next="mature", ticket="KPR-31", held="KPR-29,KPR-32")
expect("KPR-1034: the hold lifted, Order offers KPR-32 before KPR-29",
       gated([mature_ready("KPR-29"), merged("KPR-30"), merged("KPR-31"), mature_ready("KPR-32")],
             held=["KPR-29"], order=["KPR-30", "KPR-31", "KPR-32", "KPR-29"], mode="waterfall", concurrency=1),
       next="mature", ticket="KPR-32", held="KPR-29")

# KPR-1034: the gatherer reads held= and order= (absent: none); a value that
# does not read is a failed read (exit 2), never an empty hold.
MODE_LISTS = "mode=waterfall\nconcurrency=1\nfaults=none\n"  # held= and order= added per case
COUNT[0] += 1
try:
    got = r20_gather(lambda a: a.update({("register-kind.sh", "mode"): MODE_LISTS + "held=KPR-2,KPR-5\norder=KPR-5,KPR-2\n"}))["mode"]
    if got.get("held") != ["KPR-2", "KPR-5"] or got.get("order") != ["KPR-5", "KPR-2"]:
        FAILS.append("KPR-1034 gather: held= and order= read: %r" % (got,))
    got = r20_gather(lambda a: a.update({("register-kind.sh", "mode"): MODE_LISTS + "held=none\norder=none\n"}))["mode"]
    if got.get("held") != [] or got.get("order") != []:
        FAILS.append("KPR-1034 gather: held=none and order=none read empty: %r" % (got,))
except gather.Exit as e:
    FAILS.append("KPR-1034 gather control: exit %d: %s" % (e.code, e.msg))
for label, extra in (("held= not an id list", "held=KPR-2 until KPR-9\norder=none\n"),
                     ("held= lower-case", "held=kpr-2\norder=none\n"), ("held= empty", "held=\norder=none\n"),
                     ("held= twice", "held=none\nheld=KPR-2\norder=none\n"),
                     ("order= with a trailing comma", "held=none\norder=KPR-2,\n"),
                     ("order= twice", "held=none\norder=none\norder=none\n"),
                     ("no held= (a partial answer)", "order=none\n"), ("no order=", "held=KPR-2\n"),
                     ("neither", "")):
    r30_exit("KPR-1034 gather: a MODE answer with %s" % label,
             lambda extra=extra: r20_gather(lambda a: a.update({("register-kind.sh", "mode"): MODE_LISTS + extra})))

if FAILS:
    print("\n".join("FAIL " + x for x in FAILS))
    sys.exit(1)
print("PASS test-epic-step-select (%d cases)" % COUNT[0])
