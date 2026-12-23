#!/usr/bin/env python3
"""KPR-800 § 1 — review-step.sh coverage's gather against real git (a bare
origin, the epic worktree, the child worktree), the tracker-facing owning
scripts and the PR reader stubbed, child-review-gate.py check real.

The short real-git set: unpushed and pushed, diverged, dirty with and
without only the receipt cache, the epic ahead, a detached child worktree, a
--worktree that is not the one listed on its branch, a child branch that
does not carry the ticket, a --repo on another epic. Adv 1: an origin child
head cleanly absent answers push at pre-open, never exit 2, and pre-open
never reads the PR. The move: merge (epic_step_gather.pre_merge) and
coverage agree on one receipt over one identity.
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
import epic_step_gather as esg  # noqa: E402
import review_step_gather as rsg  # noqa: E402

FAILS, COUNT = [], [0]
ENV = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t",
           GIT_AUTHOR_EMAIL="t@e", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@e")
os.environ.update({k: ENV[k] for k in ("GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM", "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL",
                                       "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL")})


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def git(*a, cwd=None):
    r = subprocess.run(["git"] + list(a), cwd=cwd, capture_output=True, text=True, env=ENV)
    if r.returncode != 0:
        raise RuntimeError("git %s: %s" % (" ".join(a), r.stderr))
    return r.stdout.strip()


T = os.path.realpath(tempfile.mkdtemp())
ORIGIN, REPO, WT = os.path.join(T, "origin.git"), os.path.join(T, "repo"), os.path.join(T, "wt")
git("init", "-q", "--bare", "-b", "main", ORIGIN)
git("clone", "-q", ORIGIN, REPO)
git("checkout", "-q", "-b", "epic/kpr-1", cwd=REPO)
git("commit", "-q", "--allow-empty", "-m", "epic", cwd=REPO)
git("push", "-q", "origin", "epic/kpr-1", cwd=REPO)
git("worktree", "add", "-q", "-b", "mokie/kpr-2-work", WT, "origin/epic/kpr-1", cwd=REPO)
with open(os.path.join(WT, "a.txt"), "w") as fh:
    fh.write("child\n")
git("add", "a.txt", cwd=WT)
git("commit", "-q", "-m", "child", cwd=WT)
CTX, PR = "c" * 64, "https://github.com/keepur/fixture/pull/7"
CHILD = "mokie/kpr-2-work"


def heads():
    return git("rev-parse", "HEAD", cwd=WT), git("rev-parse", "refs/remotes/origin/epic/kpr-1", cwd=REPO)


def write_receipt():
    ch, eh = heads()
    os.makedirs(os.path.join(WT, ".keepur"), exist_ok=True)
    rec = {"schema": 1, "identity": {"repo": "keepur/fixture", "child_ref": CHILD, "child_head": ch,
                                     "epic_ref": "epic/kpr-1", "epic_head": eh, "context_sha256": CTX},
           "correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []},
           "executor": {"tier": "Frontier", "policy": "hard", "qualified": True, "model": "opus", "effort": "high",
                        "evidence": "e"},
           "verification": {"head": ch, "status": "passed", "local_ci_head": ch, "evidence": "v"}}
    with open(os.path.join(WT, ".keepur", "review.json"), "w") as fh:
        json.dump(rec, fh)


# tree-step.sh coherence's own lines, in its print order (pre-PR r4: the answer is read whole, as printed).
AUDIT = ("clean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=%s\nfact.unregistered=none\n"
         "fact.unresolved=none\nfact.merged=1\n")
MERGE_AUDIT = ("refused\nreason=unarmed\nfact.audit=clean\nfact.pr=" + PR + "\nfact.base=epic/kpr-1\n"
               "fact.repository=keepur/fixture\nfact.branch=published\nfact.label=%s\nfact.unregistered=none\n"
               "fact.unresolved=none\nfact.merged=1\n")
STATE = {"epic_of": "KPR-1", "label": "no", "pr_head": None, "gh_calls": 0}


def script(name, *args, ok=(0,)):
    key = (name,) + args
    if key == ("epic-tree.sh", "epic-of", "KPR-2"):
        return 0, STATE["epic_of"] + "\n"
    if key == ("epic-tree.sh", "root-of", "KPR-2"):
        return 0, "KPR-1\n"
    if key == ("tree-step.sh", "coherence", "KPR-1", "--repo", REPO):
        return 0, STATE.get("audit") or AUDIT % STATE["label"]
    if key == ("tree-step.sh", "coherence", "KPR-1", "--repo", REPO, "--merge", "--pr", PR):
        return 1, MERGE_AUDIT % STATE["label"]
    raise AssertionError("unexpected owning-script call %r" % (key,))


def run_bytes(cmd, cwd=None, env=None):
    if cmd[:3] == ["gh", "pr", "view"]:
        STATE["gh_calls"] += 1
        return 0, json.dumps({"state": "OPEN", "headRefName": CHILD, "headRefOid": STATE["pr_head"] or heads()[0],
                              "baseRefName": "epic/kpr-1", "number": 7}).encode(), ""
    return esg.run_bytes(cmd, cwd=cwd, env=env)


def readers():
    rd = rsg.Readers("review-step: coverage")
    rd.script, rd.run_bytes = script, run_bytes
    return rd


def cov(stage="pre-open", wt=WT, extra=(), context=CTX):
    argv = ["KPR-2", "--stage", stage, "--repo", REPO, "--worktree", wt, "--receipt", ".keepur/review.json"]
    if stage == "child-pr":
        argv += ["--pr", PR]
    if context:
        argv += ["--context", context]
    try:
        out = rsg.coverage(argv + list(extra), readers())
        return 0, dict(l.split("=", 1) for l in out.splitlines() if "=" in l and not l.startswith("review-reuse:")), out
    except rsg.Exit as e:
        return e.code, {}, e.msg


try:
    write_receipt()
    # Adv 1: unpushed, origin's child head cleanly absent: push, never exit 2; the PR is never read.
    code, a, _ = cov()
    check("unpushed: push at pre-open", (code, a.get("answer"), a.get("fact.origin")), (0, "push", "-"))
    check("pre-open never reads the PR (V5 never asked)", STATE["gh_calls"], 0)
    git("push", "-q", "origin", CHILD, cwd=WT)
    code, a, _ = cov()
    check("pushed, nothing moved: open", (code, a.get("answer"), a.get("fact.check")), (0, "open", "current"))
    check("only the receipt cache is untracked: clean", "fact.dirty" in a, False)
    code, a, out = cov("child-pr")
    check("child-pr: the read-back reuses", (code, a.get("answer")), (0, "reuse"))
    check("child-pr: the review-reuse: line", "review-reuse: child-pr source=.keepur/review.json child=%s" % heads()[0]
          in out, True)
    STATE["pr_head"] = "f" * 40
    check("child-pr: a lagging PR head is exit 2 (V5)", cov("child-pr")[0], 2)
    STATE["pr_head"] = None
    # The move: merge and coverage agree on one receipt over one identity.
    body = ("# Child PR Ready\n\nTicket: `KPR-2`\n\n- Child branch: `%s`\n\n- Coverage record: `.keepur/review.json`\n"
            % CHILD)
    saved = esg.comment_nodes
    try:
        esg.comment_nodes = lambda t: [{"body": body, "createdAt": "2026-10-12T00:00:00Z",
                                        "updatedAt": "2026-10-12T00:00:00Z"}]
        for ctx, want in ((CTX, ("reuse", True)), ("d" * 64, ("renew", False))):
            facts, lines = {"context": ctx}, []
            esg.pre_merge("KPR-1", "KPR-2", "epic/kpr-1", CHILD, heads()[0], REPO, False, facts, lines,
                          MERGE_AUDIT.replace("fact.label=%s", "fact.label=yes"))
            check("merge and coverage agree (context %s…)" % ctx[:4],
                  (cov("child-pr", context=ctx)[1].get("answer"), facts["coverage"]), want)
    finally:
        esg.comment_nodes = saved
    # Context moved over a complete receipt: delta, ci reuse.
    code, a, _ = cov(context="d" * 64)
    check("context moved: renew delta, ci reuse", [a.get(k) for k in ("answer", "renewal", "ci", "fact.changed")],
          ["renew", "delta", "reuse", "context_sha256"])
    check("no --context: context", cov(context=None)[1].get("answer"), "context")
    # KPR-800 pre-PR r3 (Issue 1): the live check's failed read (the helper's OSError, printed and exit 2 as
    # its refusal is) with a passing self-check answered renew delta ci=reuse. It is exit 2 for coverage;
    # merge's legacy rule (any failure renews) is unchanged over the same fault.
    calls = []

    def faulty_run(cmd, cwd=None, env=None):
        if cmd[1:2] == [os.path.join(SRC, "child-review-gate.py")]:
            calls.append(cmd[2])
            if len(calls) == 1:
                return 2, "", "child-review gate: [Errno 5] Input/output error: %r\n" % cmd[3]
        return esg.run(cmd, cwd=cwd, env=env)

    rd = readers()
    rd.run = faulty_run
    argv = ["KPR-2", "--stage", "child-pr", "--repo", REPO, "--worktree", WT, "--receipt", ".keepur/review.json",
            "--pr", PR, "--context", "d" * 64]
    try:
        got = (0, rsg.coverage(argv, rd))
    except rsg.Exit as e:
        got = (e.code, e.msg)
    check("r3: the live check's I/O failure, the self-check passing: exit 2, never renew delta", got[0], 2)
    check("r3: ... the self-check is never asked after the failed read", calls, ["check"])
    saved_run, saved_nodes = esg.run, esg.comment_nodes
    try:
        esg.comment_nodes = lambda t: [{"body": body, "createdAt": "2026-10-12T00:00:00Z",
                                        "updatedAt": "2026-10-12T00:00:00Z"}]
        merged = {}
        for fault in (False, True):
            del calls[:]
            esg.run = faulty_run if fault else saved_run
            facts, lines = {"context": CTX}, []
            esg.pre_merge("KPR-1", "KPR-2", "epic/kpr-1", CHILD, heads()[0], REPO, False, facts, lines,
                          MERGE_AUDIT.replace("fact.label=%s", "fact.label=yes"))
            merged[fault] = (facts["coverage"], [l for l in lines if l.startswith("fact.check")])
    finally:
        esg.run, esg.comment_nodes = saved_run, saved_nodes
    check("r3: merge, the clean check: coverage current", merged[False],
          (True, ["fact.check-mode=frontier", "fact.check=current"]))
    check("r3: merge keeps its legacy rule over the same fault: renews, naming the helper's line",
          (merged[True][0], merged[True][1][1:] and merged[True][1][1].startswith("fact.check=child-review gate: [Errno 5]")),
          (False, True))
    # coherence-pending on the epic: hold (the lane's barrier), audit clean.
    STATE["label"] = "yes"
    check("coherence-pending on the epic: hold", cov()[1].get("fact.hold"), "epic-pending")
    STATE["label"] = "no"
    # Dirty: a tracked change.
    with open(os.path.join(WT, "a.txt"), "a") as fh:
        fh.write("more\n")
    code, a, _ = cov()
    check("dirty: a tracked change", (a.get("answer"), a.get("fact.dirty")), ("dirty", "a.txt"))
    git("checkout", "-q", "--", "a.txt", cwd=WT)
    # Unpushed commit on a pushed branch: origin behind: push.
    git("commit", "-q", "--allow-empty", "-m", "more", cwd=WT)
    check("origin behind the local HEAD: push", cov()[1].get("answer"), "push")
    git("push", "-q", "origin", CHILD, cwd=WT)
    check("pushed again: the receipt's head moved: renew delta, ci rerun",
          [cov()[1].get(k) for k in ("answer", "renewal", "ci", "fact.changed")],
          ["renew", "delta", "rerun", "child_head"])
    write_receipt()
    # Diverged: another writer pushed.
    other = os.path.join(T, "other")
    git("clone", "-q", "-b", CHILD, ORIGIN, other)
    git("commit", "-q", "--allow-empty", "-m", "foreign", cwd=other)
    git("push", "-q", "origin", CHILD, cwd=other)
    code, _, msg = cov()
    check("diverged: exit 1 naming it", (code, "diverged" in msg), (1, True))
    check("a --worktree that is not the one listed on its branch: exit 1", cov(wt=other)[0], 1)
    git("push", "-q", "--force", "origin", "%s:%s" % (heads()[0], CHILD), cwd=WT)
    check("back in step: open", cov()[1].get("answer"), "open")
    # The epic ahead: sync.
    git("commit", "-q", "--allow-empty", "-m", "epic moves", cwd=REPO)
    git("push", "-q", "origin", "epic/kpr-1", cwd=REPO)
    check("the epic ahead: sync", cov()[1].get("answer"), "sync")
    git("reset", "-q", "--hard", "HEAD~1", cwd=REPO)
    git("push", "-q", "--force", "origin", "epic/kpr-1", cwd=REPO)
    check("the epic back: open", cov()[1].get("answer"), "open")
    # A child branch that does not carry the ticket.
    wt3 = os.path.join(T, "wt3")
    git("worktree", "add", "-q", "-b", "mokie/feature", wt3, "origin/epic/kpr-1", cwd=REPO)
    code, _, msg = cov(wt=wt3)
    check("a branch not carrying the ticket: exit 1", (code, "does not carry" in msg), (1, True))
    # A detached child worktree.
    git("checkout", "-q", "--detach", cwd=WT)
    code, _, msg = cov()
    check("a detached child worktree: exit 1", (code, "detached" in msg), (1, True))
    git("checkout", "-q", CHILD, cwd=WT)
    # A --repo on another epic.
    STATE["epic_of"] = "KPR-9"
    check("a --repo on another epic: exit 1", cov()[0], 1)
    STATE["epic_of"] = "KPR-1"
    # --repo not an epic worktree; usage.
    for argv in (["KPR-2", "--stage", "pre-open", "--repo", WT, "--worktree", WT, "--receipt", "r"],
                 ["KPR-2", "--stage", "pre-open", "--repo", REPO, "--worktree", WT, "--receipt", "r", "--pr", PR],
                 ["KPR-2", "--stage", "child-pr", "--repo", REPO, "--worktree", WT, "--receipt", "r"],
                 ["KPR-2", "--stage", "open", "--repo", REPO, "--worktree", WT, "--receipt", "r"]):
        try:
            rsg.coverage(argv, readers())
            got = 0
        except rsg.Exit as e:
            got = e.code
        check("exit 2: %s" % " ".join(argv[1:3] + argv[-2:]), got, 2)
    # KPR-800 pre-PR r4: the pre-open audit and the child worktree's branch, read whole (as printed).
    whole = AUDIT % "no"
    for label, audit in (("cut inside its last line", whole[:-2]), ("its last line lost", whole[:whole.index("fact.merged")]),
                         ("an unknown line", whole + "fact.extra=1\n")):
        STATE["audit"] = audit
        check("r4: a pre-open audit answer %s: exit 2" % label, cov()[0], 2)
    STATE["audit"] = None

    class CutSymref(rsg.Readers):
        def git(self, repo, *args, whole=False):
            rc, out = super().git(repo, *args, whole=whole)
            if args[:1] == ("symbolic-ref",) and out.endswith("\n"):
                out = out[:-2]  # `refs/heads/mokie/kpr-` cut from `refs/heads/mokie/kpr-2`
            return rc, out

    rd = CutSymref("review-step: coverage")
    rd.script, rd.run_bytes = script, run_bytes
    try:
        rsg.coverage(["KPR-2", "--stage", "pre-open", "--repo", REPO, "--worktree", WT, "--receipt",
                      ".keepur/review.json", "--context", CTX], rd)
        got = 0
    except rsg.Exit as e:
        got = e.code
    check("r4: a cut symbolic-ref answer: exit 2, never another branch (exit 1)", got, 2)
finally:
    shutil.rmtree(T, ignore_errors=True)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-review-step-coverage-git (%d cases)" % COUNT[0])
