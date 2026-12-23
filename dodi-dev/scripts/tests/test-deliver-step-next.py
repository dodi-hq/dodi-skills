#!/usr/bin/env python3
"""KPR-799 § 2 — deliver-step.sh next, where a resumed lane starts.

Every row N0-N13, first match in table order; an open PR beside each
checkpoint before ready-for-child-pr answers judge; the stale-checkpoint
comparison (before, after and equal times, and armed-at none); every phase
under --hold yes with its wait (Adv 4: pickup waits now); malformed tokens and
unreadable times exit 2, while unknown answers judge.
"""
import itertools
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import deliver_step as ds  # noqa: E402

FAILS, COUNT = [], [0]
ARMED, BEFORE, AFTER = "2026-10-02T00:00:00Z", "2026-10-01T00:00:00Z", "2026-10-03T00:00:00Z"


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def ask(checkpoint, at=None, armed=ARMED, pr="none", hold="no"):
    argv = ["next", "--checkpoint", checkpoint, "--armed-at", armed, "--pr", pr, "--hold", hold]
    if at is not None:
        argv += ["--checkpoint-at", at]
    try:
        out = ds.next_cli(argv[1:], {})
    except ValueError as e:
        return ("exit", str(e)[:40])
    a = dict(l.split("=", 1) for l in out)
    return a["phase"], a["post"], a["wait"], a["owed"], a["row"]


def row(checkpoint, at=None, **kw):
    r = ask(checkpoint, at, **kw)
    return r if r[0] == "exit" else (r[0], r[4])


# --- every row, its table order -------------------------------------------------
check("N0 unknown checkpoint", row("unknown"), ("judge", "N0"))
check("N0 unknown checkpoint-at", row("verifying", "unknown"), ("judge", "N0"))
check("N0 unknown armed-at", row("verifying", AFTER, armed="unknown"), ("judge", "N0"))
check("N0 unknown pr", row("verifying", AFTER, pr="unknown"), ("judge", "N0"))
check("N0 unknown hold", row("verifying", AFTER, hold="unknown"), ("judge", "N0"))
check("N0 equal times", row("verifying", ARMED), ("judge", "N0"))
check("N0 precedes N1 (unknown with merged)", row("unknown", pr="merged"), ("judge", "N0"))
check("N1 merged", row("verifying", AFTER, pr="merged"), ("merged", "N1"))
check("N1 merged, no checkpoint", row("none", pr="merged"), ("merged", "N1"))
check("N2 closed", row("ready-for-child-pr", AFTER, pr="closed"), ("judge", "N2"))
check("N3 open, no checkpoint", row("none", pr="open"), ("judge", "N3"))
check("N3 open, an earlier attempt's checkpoint", row("child-pr-reviewing", BEFORE, pr="open"), ("judge", "N3"))
for cp in ("implementing", "implementation-reviewing", "testing", "verifying", "quality-gating"):
    check("N3 open beside %s" % cp, row(cp, AFTER, pr="open"), ("judge", "N3"))
check("N4 no checkpoint", row("none"), ("pickup", "N4"))
check("N4 an earlier attempt's checkpoint", row("verifying", BEFORE), ("pickup", "N4"))
check("N5", row("implementing", AFTER), ("implement", "N5"))
check("N6", row("implementation-reviewing", AFTER), ("pre-pr-review", "N6"))
check("N7", row("testing", AFTER), ("create-tests", "N7"))
check("N8", row("verifying", AFTER), ("verify", "N8"))
check("N9", ask("quality-gating", AFTER), ("verify", "-", "none", "local-ci", "N9"))
check("N10", row("ready-for-child-pr", AFTER), ("open", "N10"))
check("N11", ask("ready-for-child-pr", AFTER, pr="open"), ("child-pr-review", "child-pr-reviewing", "none", "-", "N11"))
check("N12", ask("child-pr-reviewing", AFTER, pr="open"), ("child-pr-review", "-", "none", "-", "N12"))
check("N13", row("child-pr-reviewing", AFTER), ("judge", "N13"))

# --- the stale-checkpoint comparison --------------------------------------------
for at, want in ((BEFORE, ("pickup", "N4")), (ARMED, ("judge", "N0")), (AFTER, ("verify", "N8"))):
    check("stale comparison at %s" % at, row("verifying", at), want)
check("armed-at none: every checkpoint current", row("verifying", BEFORE, armed="none"), ("verify", "N8"))
check("armed-at none, no checkpoint", row("none", armed="none"), ("pickup", "N4"))
check("offsets compare as times", row("verifying", "2026-10-02T01:00:00+02:00"), ("pickup", "N4"))

# --- the hold ---------------------------------------------------------------------
HELD = {("none", None, "none"): ("pickup", "now"), ("implementing", AFTER, "none"): ("implement", "none"),
        ("implementation-reviewing", AFTER, "none"): ("pre-pr-review", "none"),
        ("testing", AFTER, "none"): ("create-tests", "none"), ("verifying", AFTER, "none"): ("verify", "before-final"),
        ("quality-gating", AFTER, "none"): ("verify", "before-final"),
        ("ready-for-child-pr", AFTER, "none"): ("open", "now"),
        ("ready-for-child-pr", AFTER, "open"): ("child-pr-review", "now"),
        ("child-pr-reviewing", AFTER, "open"): ("child-pr-review", "now"),
        ("verifying", AFTER, "merged"): ("merged", "none"), ("child-pr-reviewing", AFTER, "none"): ("judge", "none")}
for (cp, at, pr), (phase, wait) in HELD.items():
    r = ask(cp, at, pr=pr, hold="yes")
    check("hold %s/%s" % (cp, pr), (r[0], r[2]), (phase, wait))
    check("no hold %s/%s waits none" % (cp, pr), ask(cp, at, pr=pr, hold="no")[2], "none")
check("every phase has a hold wait", set(ds.HOLD_WAIT), {"implement", "pre-pr-review", "create-tests", "verify", "open",
                                                          "child-pr-review", "pickup", "merged", "judge"})

# --- every combination answers exactly one row ----------------------------------
for cp, at, armed, pr, hold in itertools.product(ds.CHECKPOINTS + ("none",), (BEFORE, AFTER), (ARMED, "none"),
                                                 ds.PR_STATES, ("yes", "no")):
    r = ask(cp, None if cp == "none" else at, armed=armed, pr=pr, hold=hold)
    check("total %s %s %s %s" % (cp, at, pr, hold), r[0] != "exit" and r[4].startswith("N"), True)

# --- malformed input exits 2 ------------------------------------------------------
for argv in (["--checkpoint", "verifiying", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
             ["--checkpoint", "Verifying", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
             ["--checkpoint", "verifying", "--checkpoint-at", "yesterday", "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
             ["--checkpoint", "verifying", "--checkpoint-at", AFTER, "--armed-at", "soon", "--pr", "none", "--hold", "no"],
             ["--checkpoint", "verifying", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "draft", "--hold", "no"],
             ["--checkpoint", "verifying", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "none", "--hold", "maybe"],
             ["--checkpoint", "verifying", "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
             ["--checkpoint", "none", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
             ["--checkpoint", "verifying", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "none"],
             ["--checkpoint", "needs-spec", "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
             ["--checkpoint", "verifying", "--checkpoint-at", AFTER, "--armed-at", "none", "--armed-at", ARMED,
              "--pr", "none", "--hold", "no"]):
    r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "next"] + argv, capture_output=True, text=True)
    check("malformed %r exits 2" % (argv,), (r.returncode, r.stdout), (2, ""))
r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "next", "--checkpoint", "verifying", "--checkpoint-at",
                    "2026-10-03T00:00:00Z�", "--armed-at", ARMED, "--pr", "none", "--hold", "no"],
                   capture_output=True, text=True)
check("U+FFFD in a time exits 2", r.returncode, 2)
r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "next", "--checkpoint", "ready-for-child-pr",
                    "--checkpoint-at", AFTER, "--armed-at", ARMED, "--pr", "open", "--hold", "no"],
                   capture_output=True, text=True)
check("cli answer", (r.returncode, r.stdout), (0, "phase=child-pr-review\npost=child-pr-reviewing\nwait=none\nowed=-\nrow=N11\n"))

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-deliver-step-next (%d cases)" % COUNT[0])
