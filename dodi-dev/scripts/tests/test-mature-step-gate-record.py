#!/usr/bin/env python3
"""KPR-798 § 4 — the gate record, its fetch against a local bare repository.

Every row K1-K6, with `interrupted` and `ended` for each kind; `indeterminate`
from each fact `unknown` in turn, from equal compared times, from a failed
fetch and from a SHA outside the fetched tip; the held-claim window rule:
only a claim the caller holds and created after its window start is
excluded (a caller holding none reads its own run's T5 claim, K5), a held
claim created at or before the window start, or held with the window start
unknown, reads as the newest other claim, open; Adv 2: a held claim created
at or before the window start beside a newer foreign claim selects the
foreign claim, so a gate record posted under the held claim lies outside
that claim's span and is `indeterminate` (K6). Revert checks: an excluded
held claim read as the newest, a record outside the span read as
interrupted, a failed fetch read as in the tip.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
sys.path.insert(0, os.path.join(HERE, "fixtures"))
import mature_step as ms  # noqa: E402
from mature_step_repo import NOW, Repo, T, flags_of  # noqa: E402

FAILS = []
R = Repo()
try:
    PUSHED, LOCAL, GIT = R.pushed, R.local, R.git

    def facts(**kw):
        """Flags in, the read facts: a clean interrupted spec record by default
        (record at 10 under an open claim created at 9; brief at 5; no verdict;
        no held claim)."""
        return ms.read_facts(flags_of({"--record": "spec", "--record-at": T(10), "--record-sha": PUSHED,
                                       "--brief-at": T(5), "--verdict-at": "none", "--claim-at": T(9),
                                       "--claim-exit": "open", "--held-at": "none"}, kw))

    def expect(label, want, git=GIT, **kw):
        try:
            row, ans = ms.gate_record(facts(**kw), now=NOW, **git)
            got = (row, ms.record_word(ans))
        except ValueError as e:
            got = ("exit2", str(e)[:60])
        if got[:len(want)] != want:
            FAILS.append("%s: got %r want %r" % (label, got, want))

    # K1
    expect("K1 other", ("K1", "none"), record="other", record_sha=None)
    expect("K1 none", ("K1", "none"), record="none", record_at=None, record_sha=None)
    # K4 / K5, each kind
    expect("K4 spec interrupted, open claim", ("K4", "spec:interrupted"))
    expect("K4 plan interrupted, open claim", ("K4", "plan:interrupted"), record="plan")
    expect("K4 plan interrupted, RESUMABLE claim", ("K4", "plan:interrupted"), record="plan", claim_exit="RESUMABLE",
           claim_exited_at=T(11))
    expect("K4 abbreviated cited SHA", ("K4", "spec:interrupted"), record_sha=PUSHED[:10])
    expect("K5 spec ended (awaiting-human, T2's signoff stop)", ("K5", "spec:ended"), claim_exit="awaiting-human",
           claim_exited_at=T(11))
    expect("K5 plan ended (blocked-dependency, T5)", ("K5", "plan:ended"), record="plan", claim_exit="blocked-dependency",
           claim_exited_at=T(11))
    # K3
    expect("K3 a newer brief (a park)", ("K3", "none"), brief_at=T(12))
    expect("K3 a newer verdict (readiness withdrawn)", ("K3", "none"), verdict_at=T(12))
    # K2: each fact unknown in turn, and equal compared times
    for k in ("record", "record_at", "record_sha", "brief_at", "verdict_at", "claim_at", "claim_exit"):
        expect("K2 %s unknown" % k, ("K2", "indeterminate"), **{k: "unknown"})
    expect("K2 claim_exited_at unknown", ("K2", "indeterminate"), claim_exit="RESUMABLE", claim_exited_at="unknown")
    expect("K2 held_at unknown", ("K2", "indeterminate"), held_at="unknown", window_start=T(1))
    expect("K2 window_start unknown", ("K2", "indeterminate"), held_at=T(9), window_start="unknown")
    expect("K2 brief time equals the record's", ("K2", "indeterminate"), brief_at=T(10))
    expect("K2 verdict time equals the record's", ("K2", "indeterminate"), verdict_at=T(10))
    # K6
    expect("K6 SHA outside the fetched tip (revert: in the tip)", ("K6", "indeterminate"), record_sha=LOCAL)
    expect("K6 a SHA no commit holds", ("K6", "indeterminate"), record_sha="ab" * 20)
    expect("K6 failed fetch: no such remote branch", ("K6", "indeterminate"), git=dict(GIT, branch="epic/kpr-404"))
    expect("K6 failed fetch: no such remote", ("K6", "indeterminate"), git=dict(GIT, remote="upstream"))
    expect("K6 no claim", ("K6", "indeterminate"), claim_at="none", claim_exit=None)
    expect("K6 record before the claim's span", ("K6", "indeterminate"), claim_at=T(11))
    expect("K6 record after the claim exited (revert: interrupted)", ("K6", "indeterminate"), claim_exit="RESUMABLE",
           claim_exited_at=T(9.5))
    for ex in ("completed", "released-no-op", "demoted", "blocked"):
        expect("K6 claim exit %s" % ex, ("K6", "indeterminate"), claim_exit=ex, claim_exited_at=T(11))
    expect("K6 spec record, claim blocked-dependency", ("K6", "indeterminate"), claim_exit="blocked-dependency",
           claim_exited_at=T(11))
    expect("K6 plan record, claim awaiting-human", ("K6", "indeterminate"), record="plan", claim_exit="awaiting-human",
           claim_exited_at=T(11))
    # The held-claim window rule.
    expect("held, none other: a T11 by a caller holding none reads its own run's T5 claim (K5)", ("K5", "plan:ended"),
           record="plan", claim_exit="blocked-dependency", claim_exited_at=T(11), held_at="none")
    expect("held after the window start is excluded (revert: read as the newest, interrupted)", ("K6", "indeterminate"),
           claim_at=T(2), claim_exit="RESUMABLE", claim_exited_at=T(3), held_at=T(9), window_start=T(8))
    expect("held at the window start counts as another's, open", ("K4", "spec:interrupted"), claim_at=T(2),
           claim_exit="RESUMABLE", claim_exited_at=T(3), held_at=T(9), window_start=T(9))
    expect("held before the window start (compacted after the gate comment): interrupted", ("K4", "spec:interrupted"),
           claim_at="none", claim_exit=None, held_at=T(9), window_start=T(11))
    expect("held and other created at one instant", ("K2", "indeterminate"), claim_at=T(9), claim_exit="RESUMABLE",
           claim_exited_at=T(9.5), held_at=T(9), window_start=T(11))
    # Adv 2: a held claim created at or before the window start beside a newer foreign claim (a lease lapsed during a
    # long compaction): the foreign claim is the newest other claim; the record, posted under the held claim, lies
    # outside its span.
    expect("Adv 2: a newer foreign claim beside a pre-window held claim", ("K6", "indeterminate"),
           held_at=T(9), window_start=T(12), claim_at=T(11), claim_exit="open")
    expect("Adv 2 control: the held claim alone reads interrupted", ("K4", "spec:interrupted"),
           held_at=T(9), window_start=T(12), claim_at="none", claim_exit=None)
    # The fetch needs its repository, remote and branch, named explicitly.
    expect("K4 path with no repository is a usage error", ("exit2",), git={})
    expect("K1 needs no repository", ("K1", "none"), git={}, record="other", record_sha=None)

    # Facts that do not read are exit 2, never unknown.
    for label, kw in (("a kind outside the vocabulary", {"record": "Spec"}),
                      ("a time that does not read", {"record_at": "yesterday"}),
                      ("a SHA that is no hex name", {"record_sha": "HEAD"}),
                      ("an exit outside the vocabulary", {"claim_exit": "resumable"}),
                      ("a missing exit time", {"claim_exit": "RESUMABLE", "claim_exited_at": None}),
                      ("a missing window start", {"held_at": T(9)}),
                      ("a missing brief fact", {"brief_at": None}),
                      ("a brief of none spelled otherwise", {"brief_at": "None"})):
        try:
            facts(**kw)
            FAILS.append("refuse %s: read" % label)
        except ValueError:
            pass
finally:
    R.close()

if FAILS:
    print("FAIL test-mature-step-gate-record (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-mature-step-gate-record")
