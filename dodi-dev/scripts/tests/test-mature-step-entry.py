#!/usr/bin/env python3
"""KPR-798 § 4 — mature-step.sh entry, where a mature lane starts.

Every row (E0, G1-G4, E1-E9), first match in table order, with each row's
tally; `complete` comes with no round to dispatch; with gate record `none`
and a current brief no input reaches a G row; the brief stale from a newer
other claim (open, and each exit word), from a newer transition record, from
either with no brief, and from an unknown or equal time; a park's claim,
created before its brief, leaves it current; a spec-review crash with no park
since T1, a plan-review crash after a needs-plan park and a crash after a
mid-gate park each answer judge, never draft, write-plan or a kept tally; a
stale brief whose newest activity is a demoted claim re-routes by its labels
(E1, E2 or E7), tally reset; a session that compacted under its claim after
review rounds that left no record answers judge (never E3 with a kept
tally), and one that compacted after its gate comment answers complete.
Adv 1: with a held claim and an unknown window start, a fresh lane (seam
none, no record) answers judge, and a brief newer than the held claim whose
seam is outside the mature set still exits 2 at E0.
pre-PR r1 fix 1: with the record `none` or `other`, every unknown fact (the
verdict, the claim's exit or exit time, a held claim's window start) answers
judge, never an E row's start or kept tally.
"""
import itertools
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
sys.path.insert(0, os.path.join(HERE, "fixtures"))
import lane_records as lr  # noqa: E402
import mature_step as ms  # noqa: E402
from mature_step_repo import NOW, Repo, T, flags_of  # noqa: E402

FAILS = []
SR, RTI, NHS = "spec-ready", "ready-to-implement", "needs-human-spec"
# A parked lane: its claim (created at 2) closed RESUMABLE at 3, its brief posted at 3.5; no record since.
PARKED = {"--record": "none", "--brief-at": T(3.5), "--verdict-at": "none", "--claim-at": T(2),
          "--claim-exit": "RESUMABLE", "--claim-exited-at": T(3), "--held-at": "none"}
FRESH = {"--record": "none", "--brief-at": "none", "--verdict-at": "none", "--claim-at": "none", "--held-at": "none"}
R = Repo()


def ask(seam, labels, base, signed_off=None, **kw):
    try:
        a = ms.entry(seam, labels, ms.read_facts(flags_of(base, kw)), signed_off, R.git, now=NOW)
        return (a["row"], a["start"], a["tally"], a["finish"])
    except ValueError as e:
        return ("exit2", "E0" if str(e).startswith("E0:") else str(e)[:50])


def expect(label, got, want):
    if got[:len(want)] != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


try:
    # A gate comment posted at 10 under a claim created at 9 (open), the newest brief at 5 (before the claim).
    REC = dict(PARKED, **{"--record-at": T(10), "--record-sha": R.pushed, "--brief-at": T(5), "--claim-at": T(9),
                          "--claim-exit": "open"})
    REC.pop("--claim-exited-at")
    SPEC_REC, PLAN_REC = dict(REC, **{"--record": "spec"}), dict(REC, **{"--record": "plan"})

    # --- E0 ---------------------------------------------------------------------------
    for seam in ("implementing", "verifying", "child-pr-reviewing"):
        expect("E0 current brief, deliver seam %s" % seam, ask(seam, [], PARKED), ("exit2", "E0"))
    expect("E0 before G1 (any gate record)", ask("implementing", [], SPEC_REC, brief_at=T(11)), ("exit2", "E0"))
    expect("not E0: a stale brief's deliver seam is G4", ask("implementing", [], PARKED, claim_at=T(4)), ("G4", "judge"))

    # --- G rows -----------------------------------------------------------------------
    expect("G1 spec interrupted, unarmed", ask("needs-spec", [], SPEC_REC), ("G1", "complete", "-", "T2"))
    expect("G1 not with spec-ready (G3 needs ended): G4", ask("needs-spec", [SR], SPEC_REC), ("G4", "judge"))
    expect("G2 plan interrupted", ask("needs-plan", [SR], PLAN_REC), ("G2", "complete", "-", "T11|T5"))
    expect("G2 plan ended (a T5 ticket re-entered)",
           ask("needs-plan", [SR], PLAN_REC, claim_exit="blocked-dependency", claim_exited_at=T(11)),
           ("G2", "complete", "-", "T11|T5"))
    expect("G2 not once armed: G4", ask("needs-plan", [SR, RTI], PLAN_REC), ("G4", "judge"))
    ENDED = dict(SPEC_REC, **{"--claim-exit": "awaiting-human", "--claim-exited-at": T(11)})
    expect("G3 spec ended, write-plan", ask("needs-plan", [SR], ENDED), ("G3", "write-plan", "reset"))
    expect("G3 needs-human-spec, no signoff", ask("needs-plan", [SR, NHS], ENDED, "no"), ("G3", "signoff", "reset"))
    expect("G3 needs-human-spec, signed off", ask("needs-plan", [SR, NHS], ENDED, "yes"), ("G3", "write-plan", "reset"))
    expect("G3 needs-human-spec, signoff unsaid", ask("needs-plan", [SR, NHS], ENDED), ("exit2",))
    expect("G4 indeterminate (a released-no-op takeover)",
           ask("needs-plan", [SR], PLAN_REC, claim_exit="released-no-op", claim_exited_at=T(11)), ("G4", "judge"))
    expect("G4 indeterminate (an unknown fact)", ask("needs-plan", [SR], PLAN_REC, verdict_at="unknown"), ("G4", "judge"))
    expect("G4 spec interrupted with spec-ready", ask("spec-reviewing", [SR], SPEC_REC), ("G4", "judge"))
    # `complete` comes with no round to dispatch: its tally is `-` (G1, G2 above).

    # --- E rows over a current (parked) brief ------------------------------------------
    expect("E1 needs-spec", ask("needs-spec", [], PARKED), ("E1", "draft", "reset"))
    expect("E1 fresh lane", ask("none", [], FRESH), ("E1", "draft", "reset"))
    expect("E2 fresh lane with spec-ready", ask("none", [SR], FRESH), ("E2", "write-plan", "reset"))
    expect("E2 signoff", ask("none", [SR, NHS], FRESH, "no"), ("E2", "signoff", "reset"))
    expect("E3 spec-reviewing resumes, tally kept", ask("spec-reviewing", [], PARKED), ("E3", "spec-review", "kept"))
    expect("E4 needs-plan", ask("needs-plan", [SR], PARKED), ("E4", "write-plan", "reset"))
    expect("E4 signoff", ask("needs-plan", [SR, NHS], PARKED, "no"), ("E4", "signoff", "reset"))
    expect("E5 plan-reviewing resumes, tally kept", ask("plan-reviewing", [SR], PARKED), ("E5", "plan-review", "kept"))
    expect("E6 needs-plan, spec-ready stripped", ask("needs-plan", [], PARKED), ("E6", "spec-revision", "reset"))
    expect("E6 plan-reviewing, spec-ready stripped", ask("plan-reviewing", [], PARKED), ("E6", "spec-revision", "reset"))
    for seam in ("none", "needs-spec", "spec-reviewing", "needs-plan", "plan-reviewing", "ready-to-implement"):
        expect("E7 armed, seam %s" % seam, ask(seam, [SR, RTI], PARKED if seam != "none" else FRESH), ("E7", "judge"))
    expect("E7 armed without spec-ready", ask("needs-plan", [RTI], PARKED), ("E7", "judge"))
    expect("E8 needs-spec with spec-ready", ask("needs-spec", [SR], PARKED), ("E8", "judge"))
    expect("E8 spec-reviewing with spec-ready", ask("spec-reviewing", [SR], PARKED), ("E8", "judge"))
    expect("E9 ready-to-implement seam, unarmed", ask("ready-to-implement", [SR], PARKED), ("E9", "judge"))
    expect("E9 ready-to-implement seam, no labels", ask("ready-to-implement", [], PARKED), ("E9", "judge"))

    # With gate record none and a current brief, no input reaches a G row.
    for seam, labels in itertools.product(lr.MATURE_SEAMS + ("none",), itertools.product((0, 1), repeat=3)):
        ls = [l for l, on in zip((SR, RTI, NHS), labels) if on]
        for base in (PARKED, FRESH) if seam == "none" else (PARKED,):
            got = ask(seam, ls, base, "no")
            if not got[0].startswith("E"):
                FAILS.append("current brief, record none, %s %s: reached %r" % (seam, ls, got))
            if got[1] == "complete":
                FAILS.append("complete without a gate record: %s %s" % (seam, ls))

    # --- the current brief --------------------------------------------------------------
    expect("a park's claim, created before its brief, leaves it current", ask("spec-reviewing", [], PARKED),
           ("E3", "spec-review", "kept"))
    for ex in ("open",) + lr.EXITS:
        kw = {"claim_at": T(4), "claim_exit": ex}
        kw["claim_exited_at"] = None if ex == "open" else T(4.5)
        want = ("E1", "draft", "reset") if ex == "demoted" else ("G4", "judge")  # a demotion re-routes by its labels
        expect("stale: a newer other claim, %s" % ex, ask("spec-reviewing", [], PARKED, **kw), want)
    expect("stale: a newer transition record", ask("spec-reviewing", [], PARKED, record="other", record_at=T(4)),
           ("G4", "judge"))
    expect("stale: a claim and no brief", ask("none", [], FRESH, claim_at=T(4), claim_exit="RESUMABLE",
                                              claim_exited_at=T(5)), ("G4", "judge"))
    expect("stale: a record and no brief", ask("none", [], FRESH, record="other", record_at=T(4)), ("G4", "judge"))
    expect("stale: an unknown brief time", ask("spec-reviewing", [], PARKED, brief_at="unknown"), ("G4", "judge"))
    expect("stale: an unknown claim time", ask("spec-reviewing", [], PARKED, claim_at="unknown"), ("G4", "judge"))
    expect("stale: a claim at the brief's time", ask("spec-reviewing", [], PARKED, claim_at=T(3.5)), ("G4", "judge"))
    expect("stale: a record at the brief's time", ask("spec-reviewing", [], PARKED, record="other", record_at=T(3.5)),
           ("G4", "judge"))

    # Crashes: no gate record governs, the crashed claim is newer than the newest brief.
    expect("a spec-review crash with no park since T1 (claim open, # Spec Reviewing after the brief)",
           ask("needs-spec", [], PARKED, claim_at=T(4), claim_exit="open", record="other", record_at=T(5)),
           ("G4", "judge"))
    expect("a plan-review crash after a needs-plan park (T3 and the rounds leave no marker)",
           ask("needs-plan", [SR], PARKED, claim_at=T(4), claim_exit="released-no-op", claim_exited_at=T(8)),
           ("G4", "judge"))
    expect("a crash after a mid-gate park", ask("plan-reviewing", [SR], PARKED, claim_at=T(4), claim_exit="open"),
           ("G4", "judge"))
    expect("a crash with no brief at all", ask("none", [], FRESH, claim_at=T(4), claim_exit="open"), ("G4", "judge"))

    # Demotion re-route (C24): the labels choose, tally reset.
    DEM = {"claim_at": T(4), "claim_exit": "demoted", "claim_exited_at": T(6), "record": "other", "record_at": T(5)}
    expect("demoted: E1 by labels", ask("plan-reviewing", [], PARKED, **DEM), ("E1", "draft", "reset"))
    expect("demoted: E2 by labels", ask("plan-reviewing", [SR], PARKED, **DEM), ("E2", "write-plan", "reset"))
    expect("demoted: E7 by labels", ask("plan-reviewing", [SR, RTI], PARKED, **DEM), ("E7", "judge"))
    expect("demoted, then a newer transition record: judge", ask("plan-reviewing", [SR], PARKED, **dict(DEM, record_at=T(7))),
           ("G4", "judge"))
    expect("demoted, record time unknown: judge", ask("plan-reviewing", [SR], PARKED, **dict(DEM, record_at="unknown")),
           ("G4", "judge"))

    # Compaction under the held claim.
    expect("compacted under its claim after review rounds that left no record: judge (never E3 kept)",
           ask("spec-reviewing", [], PARKED, held_at=T(4), window_start=T(8)), ("G4", "judge"))
    expect("control: the claim acquired in this window leaves the parked brief current",
           ask("spec-reviewing", [], PARKED, held_at=T(9), window_start=T(8)), ("E3", "spec-review", "kept"))
    expect("compacted after its gate comment: complete",
           ask("needs-spec", [], SPEC_REC, claim_at="none", claim_exit=None, held_at=T(9), window_start=T(12)),
           ("G1", "complete", "-", "T2"))

    # Adv 2: a held claim created at or before the window start beside a newer foreign claim (a lease lapsed during
    # a long compaction): the foreign claim is the newest other claim, the gate record posted under the held claim
    # lies outside its span (K6, indeterminate), and entry answers judge.
    ADV2 = dict(SPEC_REC, **{"--claim-at": T(11), "--claim-exit": "open", "--held-at": T(9), "--window-start": T(12)})
    a = ms.entry("needs-spec", [], ms.read_facts(ADV2), None, R.git, now=NOW)
    expect("Adv 2: a newer foreign claim beside a pre-window held claim: K6, judge",
           (a["row"], a["start"], a["gate-row"], a["gate-record"]), ("G4", "judge", "K6", "indeterminate"))

    # Adv 1.
    expect("Adv 1: held claim, unknown window, a fresh lane answers judge",
           ask("none", [], FRESH, held_at=T(9), window_start="unknown"), ("G4", "judge"))
    expect("Adv 1: a brief newer than the held claim, seam outside the mature set, exits 2 at E0",
           ask("implementing", [], dict(FRESH, **{"--brief-at": T(10)}), held_at=T(9), window_start="unknown"),
           ("exit2", "E0"))
    expect("Adv 1: a gate comment under the held claim, unknown window: judge (K2)",
           ask("needs-spec", [], SPEC_REC, claim_at="none", claim_exit=None, held_at=T(9), window_start="unknown"),
           ("G4", "judge"))

    # pre-PR r1 fix 1: every unknown fact fails toward judge, with the record none or other too (G4,
    # "every fact the session could not read"), never an E row's start or kept tally.
    OTHER = dict(PARKED, **{"--record": "other", "--record-at": T(1)})  # an older other record: the brief stays current
    for name, base in (("none", PARKED), ("other", OTHER)):
        for seam, labels, row in (("spec-reviewing", [], "E3"), ("plan-reviewing", [SR], "E5"), ("needs-spec", [], "E1")):
            expect("control: record %s, %s reads %s" % (name, seam, row), ask(seam, labels, base)[:1], (row,))
            for kw in ({"verdict_at": "unknown"}, {"claim_exit": "unknown", "claim_exited_at": None},
                       {"claim_exited_at": "unknown"}, {"held_at": T(1), "window_start": "unknown"}):
                expect("record %s, %s, unknown %s: judge" % (name, seam, sorted(kw)), ask(seam, labels, base, **kw),
                       ("G4", "judge"))
    for kw in ({"verdict_at": "unknown"}, {"held_at": T(1), "window_start": "unknown"}):
        expect("fresh lane, unknown %s: judge" % sorted(kw), ask("none", [], FRESH, **kw), ("G4", "judge"))
    expect("demoted re-route with an unknown verdict: judge", ask("plan-reviewing", [SR], PARKED,
                                                                   **dict(DEM, verdict_at="unknown")), ("G4", "judge"))

    # Inputs that do not read.
    expect("a seam outside the vocabulary", ask("spec-ready", [], PARKED), ("exit2",))
    expect("a seam in another case", ask("Needs-Plan", [SR], PARKED), ("exit2",))

    # --- the CLI ------------------------------------------------------------------------
    def cli(*argv):
        p = subprocess.run(["/bin/bash", os.path.join(SRC, "mature-step.sh"), "entry"] + list(argv), capture_output=True)
        return p.returncode, p.stdout.decode("utf-8", "replace")

    def argv_of(base, **kw):
        return [x for k, v in flags_of(base, kw).items() for x in (k, v)]

    rc, out = cli("--seam", "plan-reviewing", "--labels", "spec-ready,Straße", *argv_of(PARKED))
    expect("cli E5", (rc, out), (0, "start=plan-review\ntally=kept\nrow=E5\nfinish=-\ngate-record=none\ngate-row=K1\n"
                                    "brief=current\n"))
    rc, out = cli("--seam", "needs-spec", "--labels", "", "--repo", R.lane, "--remote", "origin", "--branch", "epic/kpr-1",
                  *argv_of(SPEC_REC))
    expect("cli G1 through the fetch", (rc, out), (0, "start=complete\ntally=-\nrow=G1\nfinish=T2\n"
                                                     "gate-record=spec:interrupted\ngate-row=K4\nbrief=stale\n"))
    for argv in (["--seam", "implementing", "--labels", ""] + argv_of(PARKED),
                 ["--seam", "needs-spec", "--labels", ""] + argv_of(SPEC_REC),  # K4 reached with no repository
                 ["--seam", "needs-spec"] + argv_of(PARKED),
                 ["--seam", "needs-spec", "--labels", "", "--signed-off", "maybe"] + argv_of(PARKED),
                 ["--seam", "needs-spec", "--labels", "", "--branch", "bad..name"] + argv_of(PARKED)):
        rc, out = cli(*argv)
        if rc != 2 or "start=" in out:
            FAILS.append("cli refuses %r: %d %r" % (argv[:6], rc, out))
finally:
    R.close()

if FAILS:
    print("FAIL test-mature-step-entry (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-mature-step-entry")
