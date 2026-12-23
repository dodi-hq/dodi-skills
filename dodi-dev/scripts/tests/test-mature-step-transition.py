#!/usr/bin/env python3
"""KPR-798 § 3 — mature-step.sh transition: writes, order and exit.

Every row T1-T11 (T10: an unknown transition or input, exit 2); the arming
label is the last write in T2, T4 and T11; T5 writes everything T4 writes
except the arming label; T11 arms nothing outside G2's condition,
`indeterminate` included; `needs-capable-delivery` comes before the gate
comment; T7 keeps `spec-ready`; each exit word is accepted by KPR-797's
release-claim.sh mapping (its own case statement, run); `entry` and T11
evaluate the gate record the same way: T11 arms on exactly the facts that
reach G2.
pre-PR r1 fix 2: `--completing yes` (entry's `complete`) finishes T2 and T5
without their gate comment, the arming label still last; no other
transition takes it.
"""
import itertools
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
sys.path.insert(0, os.path.join(HERE, "fixtures"))
import mature_step as ms  # noqa: E402
from mature_step_repo import NOW, Repo, T, flags_of  # noqa: E402

FAILS = []
SR, RTI = "spec-ready", "ready-to-implement"
ARMING = {"T2": "+spec-ready", "T4": "+ready-to-implement", "T11": "+ready-to-implement"}


def tr(name, **f):
    try:
        return ms.transition(name, {("--" + k.replace("_", "-")): v for k, v in f.items()}, now=NOW)
    except ValueError as e:
        return {"row": "exit2", "why": str(e)[:60]}


def expect(label, got, **want):
    bad = {k: (got.get(k), v) for k, v in want.items() if got.get(k) != v}
    if bad:
        FAILS.append("%s: %r" % (label, bad))


R = Repo()
try:
    expect("T1", tr("draft-complete"), row="T1", writes=["push:spec", "comment:# Spec Reviewing"], exit="none",
           next="spec-review round 1")
    expect("T2", tr("spec-clean", needs_human_spec="no"), row="T2", writes=["push", "comment:# Spec Ready", "+spec-ready"],
           exit="none", next="write-plan")
    expect("T2 needs-human-spec: the per-child signoff stop", tr("spec-clean", needs_human_spec="yes"), row="T2",
           writes=["push", "comment:# Spec Ready", "+spec-ready"], exit="awaiting-human", next="signoff")
    expect("T3", tr("plan-written"), row="T3", writes=["push:plan"], exit="none", next="plan-review round 1")
    T4C = ["push", "+needs-capable-delivery", "comment:# Ready To Implement", "+ready-to-implement"]
    expect("T4 a capable chunk", tr("plan-clean", chunk_tier=["standard", "capable"]), row="T4", writes=T4C, exit="Advance")
    expect("T4 standard chunks", tr("plan-clean", chunk_tier=["standard", "standard"]), row="T4",
           writes=["push", "comment:# Ready To Implement", "+ready-to-implement"], exit="Advance")
    expect("T5", tr("plan-clean-blocked", chunk_tier=["capable"]), row="T5", writes=T4C[:-1],
           withhold=["ready-to-implement"], exit="blocked-dependency")
    expect("T6", tr("spec-escalated"), row="T6", writes=["push", "comment:# Workflow Demotion"], withhold=["spec-ready"],
           keep=[], exit="QUESTIONS_FOR_HUMAN")
    expect("T7 keeps spec-ready", tr("plan-escalated"), row="T7", writes=["push", "comment:# Workflow Demotion"],
           withhold=["ready-to-implement"], keep=["spec-ready"], exit="QUESTIONS_FOR_HUMAN")
    expect("T8 the questions only, no push", tr("drafter-questions"), row="T8", writes=["comment:questions"],
           exit="QUESTIONS_FOR_HUMAN")
    expect("T9 spec invalidated", tr("demotion", spec_invalidated="yes"), row="T9",
           writes=["push", "comment:# Workflow Demotion", "-ready-to-implement", "-spec-ready"], exit="demote-to-spec")
    expect("T9 spec stands", tr("demotion", spec_invalidated="no"), row="T9",
           writes=["push", "comment:# Workflow Demotion", "-ready-to-implement"], keep=["spec-ready"], exit="demote-to-spec")
    # pre-PR r1 fix 2: the completion forms (entry's `complete`, G1 / G2) keep the posted gate comment and emit
    # only the remaining writes, the arming label still last; `--completing no` is the full transition.
    for nhs, ex in (("no", "none"), ("yes", "awaiting-human")):
        expect("T2 completing (G1), needs-human-spec %s" % nhs, tr("spec-clean", needs_human_spec=nhs, completing="yes"),
               row="T2", writes=["push", "+spec-ready"], exit=ex)
        expect("T2 --completing no is T2", tr("spec-clean", needs_human_spec=nhs, completing="no"),
               writes=["push", "comment:# Spec Ready", "+spec-ready"], exit=ex)
    expect("T5 completing (G2, the dependency unresolved)", tr("plan-clean-blocked", chunk_tier=["capable"], completing="yes"),
           row="T5", writes=["push", "+needs-capable-delivery"], withhold=["ready-to-implement"], exit="blocked-dependency")
    expect("T5 completing, standard chunks", tr("plan-clean-blocked", chunk_tier=["standard"], completing="yes"),
           writes=["push"], withhold=["ready-to-implement"])
    for name, kw in (("spec-clean", {"needs_human_spec": "no"}), ("plan-clean-blocked", {"chunk_tier": ["capable"]})):
        a = tr(name, completing="yes", **kw)
        if any(w.startswith("comment:") for w in a.get("writes", ["comment:?"])):
            FAILS.append("%s completing reposts a comment: %r" % (name, a))
    for label, got in (("completing on T4 (G2 finishes with T11 or T5)", tr("plan-clean", chunk_tier=["capable"],
                                                                             completing="yes")),
                       ("completing on T1", tr("draft-complete", completing="yes")),
                       ("a malformed completing", tr("spec-clean", needs_human_spec="no", completing="Yes"))):
        expect("T10 %s" % label, got, row="exit2")

    # T10: an unknown transition or input.
    for label, got in (("unknown transition", tr("plan-approved")), ("a T-id is no name", tr("T4")),
                       ("an input T1 does not take", tr("draft-complete", chunk_tier=["capable"])),
                       ("T4 without its tiers", tr("plan-clean")), ("T4 a tier outside the vocabulary",
                                                                    tr("plan-clean", chunk_tier=["frontier"])),
                       ("T2 without its input", tr("spec-clean")), ("T2 a malformed input", tr("spec-clean", needs_human_spec="Yes")),
                       ("T9 without its input", tr("demotion")), ("T11 without --by", tr("arm", labels=SR))):
        expect("T10 %s" % label, got, row="exit2")

    # The arming label is the last write; needs-capable-delivery precedes the gate comment; the push comes first
    # except in T8 and T11; T5 is T4 without its arming label.
    t4 = tr("plan-clean", chunk_tier=["capable"])
    t5 = tr("plan-clean-blocked", chunk_tier=["capable"])
    for row, a in (("T2", tr("spec-clean", needs_human_spec="no")), ("T2", tr("spec-clean", needs_human_spec="yes")),
                   ("T4", t4)):
        if a["writes"][-1] != ARMING[row] or [w for w in a["writes"] if w.startswith("+")][-1] != ARMING[row]:
            FAILS.append("%s: the arming label is not the last write: %r" % (row, a["writes"]))
    if t5["writes"] != t4["writes"][:-1] or "+ready-to-implement" in t5["writes"]:
        FAILS.append("T5 is not T4 without its arming label: %r %r" % (t5["writes"], t4["writes"]))
    if t4["writes"].index("+needs-capable-delivery") > t4["writes"].index("comment:# Ready To Implement"):
        FAILS.append("needs-capable-delivery after the gate comment")
    for name in ms.TRANSITIONS:
        if name in ("drafter-questions", "arm"):
            continue
        a = tr(name, chunk_tier=["standard"]) if name.startswith("plan-clean") else \
            tr(name, needs_human_spec="no") if name == "spec-clean" else \
            tr(name, spec_invalidated="no") if name == "demotion" else tr(name)
        if not a["writes"][0].startswith("push"):
            FAILS.append("%s: the first write is not the push: %r" % (name, a["writes"]))

    # T11: arms only on G2's condition; entry and T11 evaluate the gate record the same way.
    PLAN = {"--record": "plan", "--record-at": T(10), "--record-sha": R.pushed, "--brief-at": T(5), "--verdict-at": "none",
            "--claim-at": T(9), "--claim-exit": "open", "--held-at": "none", "--repo": R.lane, "--remote": "origin",
            "--branch": "epic/kpr-1"}
    VARIANTS = {
        "interrupted": {},
        "ended": {"claim_exit": "blocked-dependency", "claim_exited_at": T(11)},
        "indeterminate: released-no-op": {"claim_exit": "released-no-op", "claim_exited_at": T(11)},
        "indeterminate: unknown verdict": {"verdict_at": "unknown"},
        "indeterminate: SHA not on the branch": {"record_sha": R.local},
        "indeterminate: failed fetch": {"branch": "epic/kpr-404"},
        "indeterminate: compacted, window unknown": {"claim_at": "none", "claim_exit": None, "held_at": T(9),
                                                    "window_start": "unknown"},
        "none: a newer brief": {"brief_at": T(12)},
        "none: no record (parked before this change)": {"record": "none", "record_at": None, "record_sha": None},
        "spec record": {"record": "spec"},
        "interrupted under a compacted claim": {"claim_at": "none", "claim_exit": None, "held_at": T(9),
                                                "window_start": T(12)},
    }
    LABELS = {"spec-ready": [SR], "armed": [SR, RTI], "none": [], "spec-ready, needs-human-spec": [SR, "needs-human-spec"]}
    # Every variant under spec-ready, by the lane; the other label sets on the arming variants; each other writer on
    # an arming and an indeterminate variant (each evaluation may fetch, and the CI loop's time is KPR-914's).
    CASES = [(v, "spec-ready", "lane") for v in VARIANTS] + [
        (v, l, "lane") for v, l in itertools.product(("interrupted", "ended"), ("armed", "none", "spec-ready, needs-human-spec"))] + [
        (v, "spec-ready", by) for v, by in itertools.product(("interrupted", "indeterminate: released-no-op"), ("driver", "janitor"))]
    for vname, lname, by in CASES:
        kw, labels = VARIANTS[vname], LABELS[lname]
        f = flags_of(PLAN, kw)
        a = ms.transition("arm", dict(f, **{"--labels": ",".join(labels), "--by": by}), now=NOW)
        e = ms.entry("needs-plan", labels, ms.read_facts(f), "no", ms.git_target(f), now=NOW)
        armed = a["armed"] == "yes"
        if armed != (e["row"] == "G2"):
            FAILS.append("T11 %s / %s: armed=%s but entry row %s" % (vname, lname, a["armed"], e["row"]))
        if armed:
            expect("T11 arms %s / %s by %s" % (vname, lname, by), a, writes=["comment:dependency-status",
                                                                             "+ready-to-implement"],
                   exit="Advance" if by == "lane" else "none")
        else:
            expect("T11 arms nothing: %s / %s by %s" % (vname, lname, by), a, writes=[], exit="none",
                   next="report: an escalation comment" if by == "janitor" else "report to the session")
        want_arm = vname in ("interrupted", "ended", "interrupted under a compacted claim") and lname.startswith("spec-ready")
        if armed != want_arm:
            FAILS.append("T11 %s / %s: armed=%s, want %s" % (vname, lname, armed, want_arm))

    # Every exit word is accepted by release-claim.sh's own mapping (its case statement, run as written).
    src = open(os.path.join(SRC, "release-claim.sh")).read()
    case = src[src.index('case "$(tr \'[:upper:]\' \'[:lower:]\' <<<"$exit_state")" in'):]
    case = case[:case.index("\nesac\n") + 6]
    words = {a["exit"] for a in (tr("spec-clean", needs_human_spec="yes"), t4, t5, tr("spec-escalated"), tr("plan-escalated"),
                                 tr("drafter-questions"), tr("demotion", spec_invalidated="yes"))}
    words.add(ms.transition("arm", dict(PLAN, **{"--labels": SR, "--by": "lane"}), now=NOW)["exit"])
    for w in sorted(words):
        p = subprocess.run(["/bin/bash", "-c", 'exit_state="$1"\n' + case + '\nprintf "%s" "$exit_state"', "map", w],
                           capture_output=True, text=True)
        if p.returncode != 0 or p.stdout not in ("completed", "demoted", "awaiting-human", "blocked-dependency"):
            FAILS.append("exit word %s not accepted by release-claim.sh: %d %r %r" % (w, p.returncode, p.stdout, p.stderr))
    if words != {"awaiting-human", "Advance", "blocked-dependency", "QUESTIONS_FOR_HUMAN", "demote-to-spec"}:
        FAILS.append("exit words: %r" % sorted(words))

    # --- the CLI ------------------------------------------------------------------------
    def cli(*argv):
        p = subprocess.run(["/bin/bash", os.path.join(SRC, "mature-step.sh"), "transition"] + list(argv), capture_output=True)
        return p.returncode, p.stdout.decode("utf-8", "replace")

    rc, out = cli("plan-clean", "--chunk-tier", "standard", "--chunk-tier", "capable")
    if (rc, out) != (0, "row=T4\nwrite=push\nwrite=+needs-capable-delivery\nwrite=comment:# Ready To Implement\n"
                        "write=+ready-to-implement\nwithhold=-\nkeep=-\nexit=Advance\nnext=-\narmed=-\ngate-record=-\n"):
        FAILS.append("cli T4: %d %r" % (rc, out))
    rc, out = cli("spec-clean", "--needs-human-spec", "no", "--completing", "yes")
    if (rc, out) != (0, "row=T2\nwrite=push\nwrite=+spec-ready\nwithhold=-\nkeep=-\nexit=none\nnext=write-plan\n"
                        "armed=-\ngate-record=-\n"):
        FAILS.append("cli T2 completing: %d %r" % (rc, out))
    rc, out = cli("arm", "--labels", SR, "--by", "janitor", *[x for kv in PLAN.items() for x in kv])
    if rc != 0 or "armed=yes" not in out or "gate-record=K4 plan:interrupted" not in out or "exit=none" not in out:
        FAILS.append("cli T11: %d %r" % (rc, out))
    for argv in (("plan-approved",), (), ("plan-clean", "--chunk-tier", "capable", "--by", "lane"),
                 ("arm", "--labels", SR, "--by", "operator")):
        rc, out = cli(*argv)
        if rc != 2 or "row=" in out:
            FAILS.append("cli refuses %r: %d %r" % (argv, rc, out))
finally:
    R.close()

if FAILS:
    print("FAIL test-mature-step-transition (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-mature-step-transition")
