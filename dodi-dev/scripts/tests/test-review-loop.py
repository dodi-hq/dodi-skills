#!/usr/bin/env python3
"""KPR-798 § 1 — review-loop.sh's stop rule, table-driven.

Every row R1-R8 on each gate (brainstorm's cap of two included); a directed
sequence with a count and with until-clean; the impossible histories refused;
chunk sequences independent; and the CLI's wiring (exit 2, never an answer,
for every unreadable input). Revert checks: a clean early round read as a
close (the final-round reading), a cap round seated early, an escalation read
as a revision.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import review_loop as rl  # noqa: E402

FAILS = []
E, F = "early", "final"


def r(seat, issues):
    return {"seat": seat, "issues": issues}


def expect(label, gate, rounds, want, cap=None, directed=None):
    try:
        a = rl.answer(gate, [r(*x) for x in rounds], cap, directed)
        got = (a["answer"], a.get("round"), ",".join(a["seats"]) if "seats" in a else None, a.get("last"), a["row"])
    except rl.Unreadable:
        got = "exit2"
    if got != want:
        FAILS.append("%s [%s %r]: got %r want %r" % (label, gate, rounds, got, want))


for gate, cap in (("spec-review", 3), ("plan-review", 3), ("brainstorm", 2)):
    expect("R1 n=0", gate, [], ("review", 1, "early,final", False, "R1"))
    expect("R2 a clean final round closes", gate, [(F, 0)], ("close", None, None, None, "R2"))
    expect("R2 clean after an earlier final", gate, [(F, 2), (E, 0)], ("close", None, None, None, "R2"))
    # R3: a clean early round with no final before it is reviewed again, final-seated, no revision
    # (revert: close on any clean round).
    expect("R3 a clean early round", gate, [(E, 0)], ("review", 2, "final", cap == 2, "R3"))
    if cap == 3:
        expect("R3 clean early at round 2", gate, [(E, 1), (E, 0)], ("review", 3, "final", True, "R3"))
        expect("R4 issues at round 1", gate, [(E, 3)], ("revise", 2, "early,final", False, "R4"))
        expect("R4 issues at round 2, no final: the cap round is final", gate, [(E, 3), (E, 1)],
               ("revise", 3, "final", True, "R4"))
        expect("R4 issues at round 2 after a final: either seat", gate, [(F, 3), (E, 1)],
               ("revise", 3, "early,final", True, "R4"))
        expect("R5 issues at the cap", gate, [(E, 3), (E, 1), (F, 1)], ("escalate", None, None, None, "R5"))
        expect("R2 a clean final cap round", gate, [(E, 3), (E, 1), (F, 0)], ("close", None, None, None, "R2"))
        expect("R7 a cap round early-seated with no final", gate, [(E, 3), (E, 1), (E, 0)], "exit2")
        expect("R7 more rounds than the cap", gate, [(E, 1), (E, 1), (F, 1), (F, 0)], "exit2")
    else:
        expect("R4 issues at round 1: brainstorm's cap round is final", gate, [(E, 3)],
               ("revise", 2, "final", True, "R4"))
        expect("R4 brainstorm, a final round 1: either seat", gate, [(F, 3)], ("revise", 2, "early,final", True, "R4"))
        expect("R5 issues at brainstorm's cap", gate, [(E, 3), (F, 1)], ("escalate", None, None, None, "R5"))
        expect("R7 brainstorm round 2 early with no final", gate, [(E, 3), (E, 1)], "exit2")
        expect("R7 more rounds than brainstorm's cap", gate, [(F, 1), (E, 1), (F, 0)], "exit2")
    expect("R7 a round after a close", gate, [(F, 0), (E, 0)], "exit2")
    expect("R7 an early round where only final was allowed (after a clean early round)", gate, [(E, 0), (E, 0)], "exit2")

# R8: an unknown gate.
expect("R8 an unknown gate", "code-review", [], "exit2")

# Directed sequences: their own rounds, from one, under the direction's cap.
expect("directed cap 1: round 1 is final", "spec-review", [], ("review", 1, "final", True, "R1"), cap=1, directed="c-1")
expect("directed cap 1: issues escalate", "spec-review", [(F, 2)], ("escalate", None, None, None, "R5"), cap=1, directed="c-1")
expect("directed cap 2: issues revise to a final cap round", "plan-review", [(E, 2)], ("revise", 2, "final", True, "R4"),
       cap=2, directed="c-1")
expect("directed cap 5: past the gate's own cap", "spec-review", [(E, 1), (E, 1), (F, 1)],
       ("revise", 4, "early,final", False, "R4"), cap=5, directed="c-1")
expect("directed until-clean: issues revise, no cap", "spec-review", [(E, 1)] * 6, ("revise", 7, "early,final", False, "R6"),
       cap=None, directed="c-1")
expect("directed until-clean: a clean early round is reviewed final", "spec-review", [(E, 1), (E, 0)],
       ("review", 3, "final", False, "R3"), cap=None, directed="c-1")
expect("directed until-clean: closes after a final", "spec-review", [(E, 1), (F, 0)], ("close", None, None, None, "R2"),
       cap=None, directed="c-1")

# An unrecoverable tally (spec § Edge cases, "A gate resumed mid-sequence"): treated as one round short
# of the cap, so the next round is the last and final-seated, Issues on it escalate, a clean one closes.
# The rounds passed are only those run since the recovery; no round count is invented (round=None).
def expect_unrec(label, gate, rounds, want, cap=None, directed=None):
    try:
        a = rl.answer(gate, [r(*x) for x in rounds], cap, directed, unrecoverable=True)
        got = (a["answer"], a.get("round"), ",".join(a["seats"]) if "seats" in a else None, a.get("last"), a["row"],
               a["cap"], a["history"])
    except (rl.Unreadable, TypeError, KeyError):
        got = "exit2"
    if got != want:
        FAILS.append("unrecoverable %s [%s %r]: got %r want %r" % (label, gate, rounds, got, want))


for gate, cap in (("spec-review", 3), ("plan-review", 3), ("brainstorm", 2)):
    expect_unrec("next round last, final", gate, [], ("review", None, "final", True, "R1", cap, "unrecoverable"))
    expect_unrec("issues on it escalate", gate, [(F, 2)], ("escalate", None, None, None, "R5", cap, "unrecoverable"))
    expect_unrec("clean closes", gate, [(F, 0)], ("close", None, None, None, "R2", cap, "unrecoverable"))
    expect_unrec("an early-seated last round is impossible", gate, [(E, 0)], "exit2")
    expect_unrec("never past the cap: no second round", gate, [(F, 1), (F, 0)], "exit2")
# Directed: a count cap is one round short of its cap too; until-clean has no cap to fall short of, so it
# fails toward the human (one final round, Issues escalate) instead of revising unbounded.
expect_unrec("directed cap 4", "spec-review", [], ("review", None, "final", True, "R1", 4, "unrecoverable"),
             cap=4, directed="c-1")
expect_unrec("directed cap 4, issues", "spec-review", [(F, 1)], ("escalate", None, None, None, "R5", 4, "unrecoverable"),
             cap=4, directed="c-1")
expect_unrec("directed until-clean", "plan-review", [], ("review", None, "final", True, "R1", None, "unrecoverable"),
             cap=None, directed="c-1")
expect_unrec("directed until-clean, issues escalate", "plan-review", [(F, 3)],
             ("escalate", None, None, None, "R5", None, "unrecoverable"), cap=None, directed="c-1")
expect_unrec("directed until-clean, clean closes", "brainstorm", [(F, 0)],
             ("close", None, None, None, "R2", None, "unrecoverable"), cap=None, directed="c-1")

# Chunk sequences are independent: each chunk asks alone, one chunk's history never moves another's answer.
a = rl.answer("plan-review", [r(E, 2), r(E, 1), r(F, 1)])
b = rl.answer("plan-review", [r(F, 0)])
if (a["answer"], b["answer"]) != ("escalate", "close"):
    FAILS.append("chunks independent: %s %s" % (a["answer"], b["answer"]))

# Round records: named fields, unknown fields refused until their owner adds them. KPR-800 § 5 added two:
# advisories= and ledger-tier= (the row that refused advisories= until then now reads it).
for text, ok in (("seat=early,issues=0", True), ("issues=2,seat=final", True), ("seat=early", False),
                 ("seat=early,issues=0,advisories=2", True), ("seat=early,issues=0,ledger-tier=fable@high", True),
                 ("seat=early,issues=0,verdict=2", False), ("seat=Early,issues=0", False),
                 ("seat=early,issues=-1", False), ("seat=early,issues=01", False), ("seat=early,issues=٢", False),
                 ("seat=early,seat=final,issues=0", False), ("seat=early,issues", False), ("", False)):
    try:
        rl.read_round(text)
        got = True
    except rl.Unreadable:
        got = False
    if got != ok:
        FAILS.append("read_round %r: got %s want %s" % (text, got, ok))


# --- the CLI ---------------------------------------------------------------------------
def cli(*argv):
    p = subprocess.run(["/bin/bash", os.path.join(SRC, "review-loop.sh")] + list(argv), capture_output=True)
    return p.returncode, p.stdout.decode("utf-8", "replace")


rc, out = cli("spec-review", "--round", "seat=early,issues=0")
if rc != 0 or out.splitlines()[:4] != ["answer=review", "round=2", "seats=final", "last=no"] or "directed=-" not in out:
    FAILS.append("cli R3: %d %r" % (rc, out))
rc, out = cli("plan-review", "--round", "seat=early,issues=1", "--round", "seat=early,issues=1", "--round",
              "seat=final,issues=2")
if rc != 0 or not out.startswith("answer=escalate\nround=-\nseats=-\nlast=-\n"):
    FAILS.append("cli escalate: %d %r" % (rc, out))
rc, out = cli("brainstorm", "--directed", "c-9", "--cap", "until-clean", "--round", "seat=final,issues=0")
if rc != 0 or "answer=close" not in out or "cap=until-clean" not in out or "directed=c-9" not in out:
    FAILS.append("cli directed: %d %r" % (rc, out))
rc, out = cli("spec-review", "--history", "unrecoverable")
if rc != 0 or out.splitlines()[:4] != ["answer=review", "round=-", "seats=final", "last=yes"] or "cap=3" not in out \
        or "history=unrecoverable" not in out:
    FAILS.append("cli unrecoverable: %d %r" % (rc, out))
rc, out = cli("brainstorm", "--history", "unrecoverable", "--round", "seat=final,issues=1")
if rc != 0 or not out.startswith("answer=escalate\n") or "history=unrecoverable" not in out:
    FAILS.append("cli unrecoverable escalate: %d %r" % (rc, out))
rc, out = cli("spec-review", "--directed", "c-2", "--cap", "until-clean", "--history", "unrecoverable", "--round",
              "seat=final,issues=0")
if rc != 0 or not out.startswith("answer=close\n") or "cap=until-clean" not in out:
    FAILS.append("cli unrecoverable directed: %d %r" % (rc, out))
rc, out = cli("spec-review", "--round", "seat=early,issues=1")
if rc != 0 or "history=kept" not in out:
    FAILS.append("cli kept history: %d %r" % (rc, out))
for argv in ((), ("spec",), ("spec-review", "--history"), ("spec-review", "--history", "kept"),
             ("spec-review", "--history", "Unrecoverable"), ("spec-review", "--history", "unrecoverable", "--history",
                                                             "unrecoverable"), ("spec-review", "--round"), ("spec-review", "--round", "seat=mid,issues=0"),
             ("spec-review", "--directed", "c-1"), ("spec-review", "--cap", "2"),
             ("spec-review", "--directed", "c 1", "--cap", "2"), ("spec-review", "--directed", "c-1", "--cap", "0"),
             ("spec-review", "--directed", "c-1", "--cap", "two"), ("spec-review", "--bogus", "x"),
             ("spec-review", "--round", "seat=final,issues=0", "--round", "seat=early,issues=0"),
             ("spec-review", "--round", "seat=early,issues=0�")):
    rc, out = cli(*argv)
    if rc != 2 or "answer=" in out:
        FAILS.append("cli refuses %r: %d %r" % (argv, rc, out))

if FAILS:
    print("FAIL test-review-loop (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-review-loop")
