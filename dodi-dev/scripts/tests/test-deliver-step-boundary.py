#!/usr/bin/env python3
"""KPR-799 § 3 — deliver-step.sh boundary, writes, order and exit.

Every row on both executors; the resume marker is the last lane write in
every row, and `# Child PR Ready` precedes the ready-for-child-pr checkpoint;
the manual seam's park names `cause: refresh`; driver= names widen only with
--commits yes; countability matches lane_records.countable; each exit word is
accepted by KPR-797's release-claim.sh mapping (RESUMABLE by clean park, its
only writer). Adv 5: the `# Child PR Ready` the boundary names, written with
the receipt-cache path as Coverage record's first token, is the record
epic-step.sh merge's evaluation finds, and it answers reuse (coverage
current), not renew.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import deliver_step as ds  # noqa: E402
import epic_step_gather as gather  # noqa: E402
import lane_records as lr  # noqa: E402

FAILS, COUNT = [], [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def ask(name, executor, commits=None, renewed=None):
    argv = [name, "--executor", executor]
    if commits is not None:
        argv += ["--commits", commits]
    if renewed is not None:
        argv += ["--renewed", renewed]
    try:
        return dict(l.split("=", 1) for l in ds.boundary_cli(argv, {}))
    except ValueError as e:
        return {"exit": "usage", "why": str(e)}


def variants(name, executor):
    c = ("yes", "no") if executor == "driver" and name in ds._WIDENS else (None,)
    r = ("yes", "no") if name == ds.EXIT_BOUNDARY else (None,)
    return [(x, y) for x in c for y in r]


SHIM = tempfile.mkdtemp()


def release_claim_accepts(word):
    """release-claim.sh's exit-word mapping, run with every Linear call
    stubbed to fail (nothing is read or written): the mapping runs before
    any read, so a word it accepts reaches the stub and one it refuses never
    does."""
    if not os.path.exists(os.path.join(SHIM, "release-claim.sh")):
        for f in ("release-claim.sh", "linear-comments.sh"):
            with open(os.path.join(SRC, f)) as src, open(os.path.join(SHIM, f), "w") as dst:
                dst.write(src.read())
        with open(os.path.join(SHIM, "linear-api.sh"), "w") as fh:
            fh.write('linear_gql() { echo "stub-linear-reached" >&2; return 9; }\n')
    r = subprocess.run(["bash", os.path.join(SHIM, "release-claim.sh"), "KPR-0", word, "--session", "x"],
                       capture_output=True, text=True)
    return "refused" not in r.stderr and "stub-linear-reached" in r.stderr


check("release-claim shim: RESUMABLE is refused (clean park's only)", release_claim_accepts("RESUMABLE"), False)
MARKER = {b: "checkpoint:" + b for b in lr.DELIVER_SEAMS}
MARKER[ds.EXIT_BOUNDARY] = "claim:" + ds.EXIT_BOUNDARY
for name in ds.BOUNDARIES:
    for executor in ds.EXECUTORS:
        for commits, renewed in variants(name, executor):
            tag = "%s/%s/%s/%s" % (name, executor, commits, renewed)
            a = ask(name, executor, commits, renewed)
            writes = a["writes"].split(",")
            check("%s: the resume marker is the last write" % tag, writes[-1].split("[")[0], MARKER[name])
            check("%s: countable is lane_records'" % tag, a["countable"],
                  "-" if name == ds.EXIT_BOUNDARY else ("yes" if lr.countable(name) else "no"))
            check("%s: widen only with --commits yes" % tag, "widen" in a["driver"].split(","), commits == "yes")
            check("%s: requires names its checks" % tag, bool(a["requires"]) and a["requires"] != "-", True)
            if executor == "manual":
                check("%s: a manual lane runs no driver step" % tag, a["driver"], "-")
            if ds.CHILD_PR_READY in writes:
                check("%s: # Child PR Ready precedes the marker" % tag, writes.index(ds.CHILD_PR_READY) < len(writes) - 1,
                      True)
                check("%s: the locator form is named" % tag, "first token" in a["locator"], True)
            # Each exit word: RESUMABLE (clean park's, with a cause the counter
            # reads) or a word release-claim.sh's mapping accepts.
            if a["exit"] == "RESUMABLE":
                check("%s: the park's cause is clean park's" % tag, a["cause"] in lr.CAUSES, True)
            elif a["exit"] != "-":
                check("%s: release-claim.sh accepts %s" % (tag, a["exit"]), release_claim_accepts(a["exit"]), True)

# --- the rows, as spec § 3 states them ---------------------------------------------
check("implementing", (ask("implementing", "driver")["writes"], ask("implementing", "driver")["driver"],
                       ask("implementing", "driver")["then"]),
      ("checkpoint:implementing[branch+worktree+plan]", "-", "continue"))
for b in ("implementation-reviewing", "testing", "verifying"):
    check("%s manual" % b, (ask(b, "manual")["driver"], ask(b, "manual")["then"]), ("-", "continue"))
    check("%s driver" % b, (ask(b, "driver", "yes")["driver"], ask(b, "driver", "yes")["then"]),
          ("widen,brief,trigger", "trigger"))
    check("%s driver, no commits" % b, ask(b, "driver", "no")["driver"], "brief,trigger")
m = ask("ready-for-child-pr", "manual")
check("the manual seam parks with cause refresh", (m["then"], m["exit"], m["cause"]), ("park", "RESUMABLE", "refresh"))
check("the seam's writes", m["writes"], "child-pr-ready[Child branch+Coverage record],checkpoint:ready-for-child-pr")
d = ask("ready-for-child-pr", "driver", "yes")
check("the driver seam", (d["driver"], d["then"], d["cause"]), ("widen,brief:head-sha,trigger", "trigger", "-"))
check("the seam requires verified=yes", "verified:yes-at-head" in d["requires"].split(","), True)
check("child-pr-reviewing driver", ask("child-pr-reviewing", "driver")["driver"], "brief,trigger")
check("child-pr-reviewing manual", ask("child-pr-reviewing", "manual")["then"], "continue")
for ex in ds.EXECUTORS:
    check("exit, renewed (%s)" % ex, ask(ds.EXIT_BOUNDARY, ex, renewed="yes")["writes"],
          "child-pr-ready[Child branch+Coverage record],claim:ready-to-merge-child")
    check("exit, not renewed (%s)" % ex, ask(ds.EXIT_BOUNDARY, ex, renewed="no")["writes"], "claim:ready-to-merge-child")
    check("exit reports (%s)" % ex, ask(ds.EXIT_BOUNDARY, ex, renewed="no")["then"], "report")

# --- KPR-800 § 8: the two placeholders name coverage's reuse ------------------------
for ex in ds.EXECUTORS:
    check("child-pr-reviewing requires the read-back's reuse (%s)" % ex, ask("child-pr-reviewing", ex)["requires"],
          "pr-open-at-approved-identity,coverage:reuse")
    for rn in ("yes", "no"):
        check("the exit requires coverage's reuse (%s, renewed %s)" % (ex, rn),
              ask(ds.EXIT_BOUNDARY, ex, renewed=rn)["requires"], "coverage:reuse,verified:local-ci-current")

# --- usage --------------------------------------------------------------------------
for args in (("pickup", "manual"), ("verifying", "operator"), ("Verifying", "manual"), ("verifying", "driver"),
             ("verifying", "manual", "yes"), ("implementing", "driver", "yes"), (ds.EXIT_BOUNDARY, "manual"),
             ("verifying", "manual", None, "yes"), ("verifying", "driver", "maybe")):
    check("usage %r" % (args,), ask(*args).get("exit"), "usage")
r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "boundary", "verifying"], capture_output=True, text=True)
check("no --executor exits 2", r.returncode, 2)

# --- Adv 5: the record the boundary names is the one merge finds, and it reuses -------
with tempfile.TemporaryDirectory() as wt:
    os.makedirs(os.path.join(wt, ".keepur"))
    CTX, CH, EH = "a" * 64, "c" * 40, "e" * 40
    ident = {"repo": "keepur/fixture", "child_ref": "mokie/kpr-2", "child_head": CH, "epic_ref": "epic/kpr-1",
             "epic_head": EH, "context_sha256": CTX}
    with open(os.path.join(wt, ".keepur", "review.json"), "w") as fh:
        json.dump({"schema": 1, "identity": ident, "correctness": "Approved",
                   "coherence": {"verdict": "ALIGNED", "flags": []},
                   "executor": {"tier": "Frontier", "policy": "hard", "qualified": True, "model": "opus", "effort": "high",
                                "evidence": "e"},
                   "verification": {"head": CH, "status": "passed", "local_ci_head": CH, "evidence": "v"}}, fh)
    # The record as the locator form names it: the receipt-cache path first, the freshness result after.
    body = ("# Child PR Ready\n\nTicket: `KPR-2`\n\n## Branches\n\n- Child branch: `mokie/kpr-2`\n- Epic branch: "
            "`epic/kpr-1`\n\n## Evidence\n\n- Coverage record: `.keepur/review.json` (current at %s)\n" % CH[:12])
    saved = {k: getattr(gather, k) for k in ("coherence_answer", "git", "git_oid", "git_test", "worktree_of",
                                             "dirty_paths", "comment_nodes")}
    try:
        gather.coherence_answer = lambda out, merge=False: ("clean", {"fact.audit": "clean",
                                                                       "fact.repository": "keepur/fixture",
                                                                       "fact.label": "yes"})
        gather.git = lambda repo, *a, whole=False: (0, "")
        gather.git_oid = lambda repo, what, *a: EH if "epic/kpr-1" in a[-1] else CH
        gather.git_test = lambda repo, what, *a: True
        gather.worktree_of = lambda repo, h: wt
        gather.dirty_paths = lambda w: []
        for locator_body, want in ((body, ("current", True)),
                                   (body.replace("`.keepur/review.json` (current at %s)" % CH[:12],
                                                 "`<durable record locator and live freshness-check result>`"),
                                    ("-", False))):
            gather.comment_nodes = lambda t, b=locator_body: [{"body": b, "createdAt": "2026-10-12T00:00:00Z",
                                                               "updatedAt": "2026-10-12T00:00:00Z"}]
            facts, lines = {"context": CTX}, []
            gather.pre_merge("KPR-1", "KPR-2", "epic/kpr-1", "mokie/kpr-2", CH, wt, False, facts, lines, "")
            got = dict(l.split("=", 1) for l in lines)
            check("Adv 5: merge over the boundary's record (%s)" % want[0],
                  (got.get("fact.check", "-"), facts["coverage"], gather.es.merge_of(dict(facts, merged=False)) != "renew"),
                  (want[0], want[1], want[1]))
    finally:
        for k, v in saved.items():
            setattr(gather, k, v)

shutil.rmtree(SHIM, ignore_errors=True)
if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-deliver-step-boundary (%d cases)" % COUNT[0])
