#!/usr/bin/env python3
"""KPR-800 § 5 — review-loop.sh's code gates and its gate-ledger: line.

Each code gate's profile row by row (C1-C8); --reopen legal only for
child-pr, at and below the cap; a demotion close; ledger for clean,
escalated and directed closes, with an open sequence, a code-gate advisory
count and post-implementation each exiting 2; a child-pr sequence closed,
reopened by a hand-back and closed again (the second line repeats the
first's pairs and adds the new rounds); Adv 2, a hand-supplied ledger-tier
(an explicit-mode round) closing a sequence; Rec 6, an unrecoverable
history on a code gate and under ledger exiting 2 while the artifact gates'
answer is unchanged.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import review_loop as rl  # noqa: E402

FAILS, COUNT = [], [0]
E, F = "early", "final"
RO = rl.REOPEN


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def r(seat, issues, tier="opus@high", adv=None):
    d = {"seat": seat, "issues": issues, "ledger-tier": tier}
    if adv is not None:
        d["advisories"] = adv
    return d


def step(gate, events, **kw):
    try:
        a = rl.answer(gate, [e if e is RO else r(*e) for e in events], **kw)
        return (a["answer"], a.get("round"), ",".join(a["seats"]) if "seats" in a else None, a["row"])
    except rl.Unreadable:
        return "exit2"


def led(gate, events, **kw):
    try:
        return rl.ledger(gate, [e if e is RO else (e if isinstance(e, dict) else r(*e)) for e in events], **kw)
    except rl.Unreadable:
        return "exit2"


# --- pre-pr and focused-re-review: early, any clean round closes, cap 5 -------------------------------------
for g in ("pre-pr", "focused-re-review"):
    check("%s C1" % g, step(g, []), ("review", 1, "early", "C1"))
    check("%s C2 clean round 1" % g, step(g, [(E, 0)]), ("close", None, None, "C2"))
    check("%s C4 issues" % g, step(g, [(E, 2)]), ("revise", 2, "early", "C4"))
    check("%s C4 issues at round 4" % g, step(g, [(E, 1)] * 4), ("revise", 5, "early", "C4"))
    check("%s C5 issues at the cap" % g, step(g, [(E, 1)] * 5), ("escalate", None, None, "C5"))
    check("%s C2 clean at the cap" % g, step(g, [(E, 1)] * 4 + [(E, 0)]), ("close", None, None, "C2"))
    check("%s: a final-seated round is not offered" % g, step(g, [(F, 1)]), "exit2")
    check("%s: a round after a close" % g, step(g, [(E, 0), (E, 0)]), "exit2")
    check("%s: more rounds than the cap" % g, step(g, [(E, 1)] * 6), "exit2")
    check("%s: --reopen is child-pr's" % g, step(g, [(E, 0), RO]), "exit2")
# --- child-pr: final, any clean round closes, --reopen counted toward the cap --------------------------------
g = "child-pr"
check("child-pr C1", step(g, []), ("review", 1, "final", "C1"))
check("child-pr C2", step(g, [(F, 0)]), ("close", None, None, "C2"))
check("child-pr C4", step(g, [(F, 3)]), ("revise", 2, "final", "C4"))
check("child-pr C5", step(g, [(F, 1)] * 5), ("escalate", None, None, "C5"))
check("child-pr: an early round is not offered", step(g, [(E, 0)]), "exit2")
check("child-pr C6 a reopen below the cap", step(g, [(F, 1), (F, 0), RO]), ("review", 3, "final", "C6"))
check("child-pr: a renewal after a reopen closes", step(g, [(F, 1), (F, 0), RO, (F, 0)]), ("close", None, None, "C2"))
check("child-pr C6 a reopen at round 4", step(g, [(F, 1)] * 3 + [(F, 0), RO]), ("review", 5, "final", "C6"))
check("child-pr C7 a reopen at the cap", step(g, [(F, 1)] * 4 + [(F, 0), RO]), ("escalate", None, None, "C7"))
check("child-pr: a round after a reopen at the cap", step(g, [(F, 1)] * 4 + [(F, 0), RO, (F, 0)]), "exit2")
check("child-pr: a reopen of an open sequence", step(g, [(F, 1), RO]), "exit2")
check("child-pr: a reopen before any round", step(g, [RO]), "exit2")
check("child-pr: a round after a close, no reopen", step(g, [(F, 0), (F, 0)]), "exit2")
# --- post-implementation: early,final until a final round runs, then final; a clean final closes -------------
g = "post-implementation"
check("post-impl C1", step(g, []), ("review", 1, "early,final", "C1"))
check("post-impl C3 a clean early round", step(g, [(E, 0)]), ("review", 2, "final", "C3"))
check("post-impl C2 a clean final round", step(g, [(F, 0)]), ("close", None, None, "C2"))
check("post-impl C4 issues, no final yet", step(g, [(E, 2)]), ("revise", 2, "early,final", "C4"))
check("post-impl C4 after a final: final only", step(g, [(F, 2)]), ("revise", 2, "final", "C4"))
check("post-impl C4 the cap round is final-seated", step(g, [(E, 1)] * 4), ("revise", 5, "final", "C4"))
check("post-impl C5", step(g, [(E, 1)] * 4 + [(F, 1)]), ("escalate", None, None, "C5"))
check("post-impl: a cap round early-seated with no final", step(g, [(E, 1)] * 5), "exit2")
check("post-impl: an early round after a final", step(g, [(F, 1), (E, 0)]), "exit2")
check("post-impl: a fix after the final needs another final", step(g, [(F, 1), (F, 0)]), ("close", None, None, "C2"))
# --- demotion, directed, unrecoverable ----------------------------------------------------------------------
check("C8 a demotion closes escalated at its count", step("pre-pr", [(E, 2), (E, 1)], demoted=True),
      ("escalate", None, None, "C8"))
check("C8 a demotion on the cap round (already C5): escalate", step("pre-pr", [(E, 1)] * 5, demoted=True),
      ("escalate", None, None, "C8"))
check("C8 a demotion of a reopen at the cap (already C7): escalate",
      step("child-pr", [(F, 1)] * 4 + [(F, 0), RO], demoted=True), ("escalate", None, None, "C8"))
check("ledger: a demotion on the cap round", led("pre-pr", [(E, 1)] * 5, demoted=True),
      "gate-ledger: pre-pr rounds=5 findings=1/0,1/0,1/0,1/0,1/0 outcome=escalated final=opus@high")
check("a demotion of a closed sequence", step("pre-pr", [(E, 0)], demoted=True), "exit2")
check("--demoted is the code gates'", step("plan-review", [(E, 1)], demoted=True), "exit2")
check("--reopen is the code gates'", step("plan-review", [(F, 0), RO]), "exit2")
check("directed on a code gate: its own cap", step("pre-pr", [(E, 1), (E, 1)], cap=2, directed="d-1"),
      ("escalate", None, None, "C5"))
check("directed until-clean on a code gate", step("child-pr", [(F, 1)] * 7, cap=None, directed="d-1"),
      ("revise", 8, "final", "C4"))
for g in rl.CODE_GATES:
    check("unrecoverable on %s: exit 2 (Rec 6)" % g, step(g, [], unrecoverable=True), "exit2")
check("unrecoverable on an artifact gate: unchanged", step("spec-review", [], unrecoverable=True),
      ("review", None, "final", "R1"))
# --- ledger -------------------------------------------------------------------------------------------------
check("ledger: a clean pre-pr close",
      led("pre-pr", [(E, 2, "opus@high"), (E, 0, "opus@high")]),
      "gate-ledger: pre-pr rounds=2 findings=2/0,0/0 outcome=clean final=opus@high")
check("ledger: an escalated child-pr close at the cap",
      led("child-pr", [(F, 1, "fable@high")] * 4 + [(F, 2, "opus@high")]),
      "gate-ledger: child-pr rounds=5 findings=1/0,1/0,1/0,1/0,2/0 outcome=escalated final=opus@high")
check("ledger: a demotion close", led("focused-re-review", [(E, 3)], demoted=True),
      "gate-ledger: focused-re-review rounds=1 findings=3/0 outcome=escalated final=opus@high")
check("ledger: an artifact gate, advisories counted",
      led("spec-review", [r(E, 4, "opus@high", 2), r(E, 1, "opus@high", 1), r(F, 0, "fable@high", 1)]),
      "gate-ledger: spec-review rounds=3 findings=4/2,1/1,0/1 outcome=clean final=fable@high")
check("ledger: a directed close counts only its own rounds",
      led("plan-review", [r(F, 1, "fable@high", 0), r(F, 0, "fable@high", 0)], cap=None, directed="d-1"),
      "gate-ledger: plan-review rounds=2 findings=1/0,0/0 outcome=clean final=fable@high")
first = led("child-pr", [(F, 2, "fable@high"), (F, 0, "fable@high")])
second = led("child-pr", [(F, 2, "fable@high"), (F, 0, "fable@high"), RO, (F, 1, "fable@xhigh"), (F, 0, "fable@xhigh")])
check("ledger: a child-pr close", first, "gate-ledger: child-pr rounds=2 findings=2/0,0/0 outcome=clean final=fable@high")
check("ledger: the reopened close repeats the first's pairs and adds the new rounds", second,
      "gate-ledger: child-pr rounds=4 findings=2/0,0/0,1/0,0/0 outcome=clean final=fable@xhigh")
# Adv 2: an explicit-mode round's record, its ledger-tier supplied by hand, closes the sequence.
check("Adv 2: a hand-supplied ledger-tier is the line's final=",
      led("child-pr", [(F, 0, "astra@xhigh")]), "gate-ledger: child-pr rounds=1 findings=0/0 outcome=clean final=astra@xhigh")
for label, gate, events, kw in (
        ("an open sequence", "pre-pr", [(E, 1)], {}),
        ("a code-gate advisory count", "pre-pr", [r(E, 0, "opus@high", 1)], {}),
        ("post-implementation", "post-implementation", [(F, 0)], {}),
        ("brainstorm", "brainstorm", [r(F, 0, "fable@high", 0)], {}),
        ("an artifact round without advisories", "spec-review", [(F, 0)], {}),
        ("the closing round without its tier", "pre-pr", [{"seat": E, "issues": 0}], {}),
        ("no round (a reopen alone)", "child-pr", [], {}),
        ("an unrecoverable code-gate history", "child-pr", [(F, 0)], {"unrecoverable": True}),
        ("an unrecoverable artifact history (Rec 6)", "spec-review", [r(F, 0, "fable@high", 0)], {"unrecoverable": True})):
    check("ledger exit 2: %s" % label, led(gate, events, **kw), "exit2")
check("a code-gate advisory count of zero reads", led("pre-pr", [r(E, 0, "opus@high", 0)]),
      "gate-ledger: pre-pr rounds=1 findings=0/0 outcome=clean final=opus@high")
# --- the CLI ------------------------------------------------------------------------------------------------


def cli(*argv):
    p = subprocess.run(["/bin/bash", os.path.join(SRC, "review-loop.sh")] + list(argv), capture_output=True, text=True)
    return p.returncode, p.stdout.strip()


# --- epic-integration (KPR-801 § 3): early, cap 5, judgment precedes the cap, --reopen after a close --------
g = "epic-integration"


def j(issues, judgment):
    return {"seat": E, "issues": issues, "judgment": judgment}


def stepj(events, **kw):
    try:
        a = rl.answer(g, [e if (e is RO or isinstance(e, dict)) else r(*e) for e in events], **kw)
        return (a["answer"], a.get("round"), ",".join(a["seats"]) if "seats" in a else None, a["row"])
    except rl.Unreadable:
        return "exit2"


check("epic-integration C1", stepj([]), ("review", 1, "early", "C1"))
check("epic-integration clean closes", stepj([(E, 0)]), ("close", None, None, "C2"))
check("epic-integration clean, judgment=0", stepj([j(0, 0)]), ("close", None, None, "C2"))
check("epic-integration mechanical-only revises", stepj([j(2, 0)]), ("revise", 2, "early", "C4"))
check("epic-integration judgment-only stops", stepj([j(1, 1)]), ("stop", None, None, "E1"))
check("epic-integration mixed stops", stepj([j(3, 1)]), ("stop", None, None, "E1"))
check("epic-integration mechanical at the cap escalates", stepj([(E, 1)] * 5), ("escalate", None, None, "C5"))
check("epic-integration judgment at the cap stops", stepj([(E, 1)] * 4 + [j(2, 1)]), ("stop", None, None, "E1"))
check("epic-integration clean at the cap closes", stepj([(E, 1)] * 4 + [(E, 0)]), ("close", None, None, "C2"))
check("epic-integration a restart continuing the count", stepj([(E, 1), (E, 1)]), ("revise", 3, "early", "C4"))
check("epic-integration reopen below the cap", stepj([(E, 1), (E, 0), RO]), ("review", 3, "early", "C6"))
check("epic-integration reopened rounds count on", stepj([(E, 1), (E, 0), RO, (E, 1)]), ("revise", 4, "early", "C4"))
check("epic-integration reopen at the cap escalates", stepj([(E, 1)] * 4 + [(E, 0), RO]), ("escalate", None, None, "C7"))
check("epic-integration a round after a close without --reopen", stepj([(E, 0), (E, 0)]), "exit2")
check("epic-integration a round after a stop", stepj([j(1, 1), (E, 0)]), "exit2")
check("epic-integration a reopen after a stop", stepj([j(1, 1), RO]), "exit2")
check("epic-integration a final seat is not offered", stepj([(F, 0)]), "exit2")
check("epic-integration judgment above the Issues", stepj([j(1, 2)]), "exit2")
for other in ("pre-pr", "child-pr", "spec-review"):
    try:
        rl.answer(other, [{"seat": F if other != "pre-pr" else E, "issues": 1, "judgment": 1}])
        got = "answer"
    except rl.Unreadable:
        got = "exit2"
    check("a judgment count on %s" % other, got, "exit2")
for other in ("pre-pr", "focused-re-review", "post-implementation"):
    check("--reopen is child-pr's or epic-integration's (%s)" % other, step(other, [(F if other == "post-implementation" else E, 0), RO]), "exit2")
check("ledger refuses epic-integration", led(g, [(E, 0)]), "exit2")
check("cli: epic-integration judgment stops",
      cli("epic-integration", "--round", "seat=early,issues=2,judgment=1")[1].splitlines()[:1], ["answer=stop"])
check("cli: ledger epic-integration exit 2", cli("ledger", "epic-integration", "--round", "seat=early,issues=0,ledger-tier=opus@high")[0], 2)
check("cli: child-pr reopened", cli("child-pr", "--round", "seat=final,issues=0", "--reopen")[1].splitlines()[:2],
      ["answer=review", "round=2"])
check("cli: ledger", cli("ledger", "child-pr", "--round", "seat=final,issues=1,ledger-tier=fable@high", "--round",
                         "seat=final,issues=0,ledger-tier=fable@high"),
      (0, "gate-ledger: child-pr rounds=2 findings=1/0,0/0 outcome=clean final=fable@high"))
check("cli: demoted", cli("pre-pr", "--round", "seat=early,issues=1", "--demoted")[1].splitlines()[:1], ["answer=escalate"])
for argv in (("ledger", "pre-pr", "--round", "seat=early,issues=1,ledger-tier=opus@high"),
             ("ledger", "pre-pr", "--round", "seat=early,issues=0,ledger-tier=Opus@high"),
             ("ledger", "pre-pr", "--round", "seat=early,issues=0,ledger-tier=opus@hi"),
             ("child-pr", "--history", "unrecoverable"),
             ("pre-pr", "--round", "seat=early,issues=0", "--demoted", "--demoted")):
    check("cli exit 2: %r" % (argv,), cli(*argv)[0], 2)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-review-loop-code-gates (%d cases)" % COUNT[0])
