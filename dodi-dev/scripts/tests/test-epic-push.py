#!/usr/bin/env python3
"""KPR-798 § 6 — epic-push.sh, against local bare repositories.

The contained case (nothing pushed, the lane fast-forwarded to a tip another
lane advanced); every successful run leaves HEAD at the printed SHA, which
equals the remote tip; rebase and push; a conflict aborts and restores the
worktree and branch, exit 3; a remote that moves between fetch and push
retries, and past the bound gives contended, exit 4; a case only a force push
would satisfy is refused (and the script holds no force); a dirty worktree,
a detached HEAD and a missing remote branch are refused; a missing artifact
(one another lane's push deleted included) is refused before any push; each
printed artifact SHA is the last commit touching that path; a SHA printed by
one run survives a later run.
"""
import os
import re
import stat
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(HERE, "fixtures"))
from mature_step_repo import GIT_ENV, Repo, commit, sh  # noqa: E402

FAILS = []
B = "epic/kpr-1"


def fail(msg):
    FAILS.append(msg)


def run(wt, *artifacts, env=None):
    argv = ["/bin/bash", os.path.join(SRC, "epic-push.sh"), "--worktree", wt, "--remote", "origin", "--branch", B]
    for a in artifacts:
        argv += ["--artifact", a]
    p = subprocess.run(argv, capture_output=True, env=dict(GIT_ENV, **(env or {})))
    out = p.stdout.decode()
    return p.returncode, dict(l.split("=", 1) for l in out.splitlines() if "=" in l), out, p.stderr.decode()


def tip(r):
    return sh(r.origin, "rev-parse", "refs/heads/" + B)


def head(wt):
    return sh(wt, "rev-parse", "HEAD")


def other_lane(r, name="other"):
    path = os.path.join(r.tmp, name)
    if not os.path.isdir(path):
        sh(r.tmp, "clone", "-q", "-b", B, r.origin, path)
    else:
        sh(path, "pull", "-q", "--rebase", "origin", B)
    return path


def postcondition(label, r, rc, ans):
    if rc != 0:
        return fail("%s: exit %d" % (label, rc))
    if not (ans.get("sha") == head(r.lane) == tip(r) == sh(r.lane, "rev-parse", "refs/heads/" + B)):
        fail("%s: HEAD %s, printed %s, remote %s" % (label, head(r.lane), ans.get("sha"), tip(r)))


# 1. Rebase and push: the remote advanced by another lane (a disjoint file), the lane has its own commit.
r = Repo()
try:
    o = other_lane(r)
    theirs = commit(o, "other.md")
    sh(o, "push", "-q", "origin", B)
    rc, ans, out, err = run(r.lane, "plan.md", "spec.md")
    postcondition("rebase and push", r, rc, ans)
    if ans.get("pushed") != "yes" or sh(r.lane, "rev-parse", "HEAD^") != theirs:
        fail("rebase and push: %r (parent %s)" % (ans, sh(r.lane, "rev-parse", "HEAD^")))
    want = "artifact=%s plan.md\nartifact=%s spec.md" % (sh(r.lane, "log", "-1", "--format=%H", "--", "plan.md"),
                                                         sh(r.lane, "log", "-1", "--format=%H", "--", "spec.md"))
    if want not in out or ans["sha"] == sh(r.lane, "log", "-1", "--format=%H", "--", "spec.md"):
        fail("artifact SHAs are not the last commits touching each path: %r" % out)
    first = ans["sha"]
    # 2. Nothing new: pushed=no, already at the tip.
    rc, ans, _, _ = run(r.lane)
    postcondition("up to date", r, rc, ans)
    if ans.get("pushed") != "no" or ans.get("sha") != first:
        fail("up to date: %r" % ans)
    # 3. The contained case: another lane advanced the tip, this lane has nothing new: fast-forwarded.
    o = other_lane(r)
    commit(o, "other2.md")
    sh(o, "push", "-q", "origin", B)
    rc, ans, _, _ = run(r.lane)
    postcondition("contained: fast-forwarded", r, rc, ans)
    if ans.get("pushed") != "no":
        fail("contained: %r" % ans)
    # 4. A SHA printed by one run survives a later run.
    commit(r.lane, "more.md")
    o = other_lane(r)
    commit(o, "other3.md")
    sh(o, "push", "-q", "origin", B)
    rc, ans, _, _ = run(r.lane)
    postcondition("a later run", r, rc, ans)
    if subprocess.run(["git", "merge-base", "--is-ancestor", first, tip(r)], cwd=r.lane).returncode != 0:
        fail("the first printed SHA %s was rewritten by a later run" % first)
    # 5. A conflict: both lanes edit one file.
    commit(r.lane, "spec.md", "lane's spec\n")
    o = other_lane(r)
    commit(o, "spec.md", "other's spec\n")
    sh(o, "push", "-q", "origin", B)
    before, remote_before = head(r.lane), tip(r)
    rc, ans, _, err = run(r.lane)
    if rc != 3 or ans:
        fail("conflict: exit %d %r %s" % (rc, ans, err))
    if head(r.lane) != before or sh(r.lane, "symbolic-ref", "HEAD") != "refs/heads/" + B or tip(r) != remote_before:
        fail("conflict: the worktree or branch was not restored, or the remote moved")
    if sh(r.lane, "status", "--porcelain", "--untracked-files=no") or os.path.isdir(os.path.join(r.lane, ".git", "rebase-merge")):
        fail("conflict: a rebase left in progress or a dirty tree")
    # 6. Cases only a force push would satisfy. A lane that dropped a pushed commit (rewound its branch): the
    # remote keeps it, nothing is pushed, and the lane is fast-forwarded back to the tip.
    sh(r.lane, "reset", "-q", "--hard", "origin/" + B)
    pushed = head(r.lane)
    sh(r.lane, "reset", "-q", "--hard", "HEAD^")
    rc, ans, _, _ = run(r.lane)
    if rc != 0 or ans.get("pushed") != "no" or tip(r) != pushed or head(r.lane) != pushed:
        fail("a rewound lane: exit %d %r, remote %s (was %s)" % (rc, ans, tip(r), pushed))
    # A lane that rewrote a pushed commit: never forced; whatever lands, the pushed history stays under the tip.
    with open(os.path.join(r.lane, "other3.md"), "w") as fh:
        fh.write("rewritten\n")
    sh(r.lane, "commit", "-q", "--amend", "-a", "-m", "rewritten")
    rc, ans, _, _ = run(r.lane)
    if subprocess.run(["git", "merge-base", "--is-ancestor", pushed, tip(r)], cwd=r.lane).returncode != 0:
        fail("a rewritten lane rewrote the remote: exit %d, remote %s (was %s)" % (rc, tip(r), pushed))
    src = open(os.path.join(SRC, "epic_push.py")).read() + open(os.path.join(SRC, "epic-push.sh")).read()
    if re.search(r"--force|\"-f\"|force-with-lease|\"\+%s|\+refs/heads/%s:refs/heads", src):
        fail("the push script names a force push")
    sh(r.lane, "reset", "-q", "--hard", "origin/" + B)
    # 7. Refusals: a dirty worktree, a detached HEAD, a missing remote branch, a missing artifact; nothing pushed.
    # Pre-PR r2 (finding 1): a status answer that lost its one tracked-change record (accidental corruption)
    # never reads as clean alone: the independent second read sees the change; refused, nothing pushed. The lane is at the
    # tip (the already-at-tip path, where a clean read returns success).
    shim = os.path.join(r.tmp, "shim")
    os.makedirs(shim, exist_ok=True)
    real_git = subprocess.run(["/bin/sh", "-c", "command -v git"], capture_output=True, text=True).stdout.strip()
    with open(os.path.join(shim, "git"), "w") as fh:
        fh.write('#!/bin/sh\nfor a in "$@"; do [ "$a" = status ] && { "%s" "$@" >/dev/null; exit $?; }; done\n'
                 'exec "%s" "$@"\n' % (real_git, real_git))
    os.chmod(os.path.join(shim, "git"), 0o755)
    with open(os.path.join(r.lane, "other3.md"), "w") as fh:
        fh.write("dirty at the tip\n")
    remote_before = tip(r)
    rc, ans, _, err = run(r.lane, env={"PATH": shim + os.pathsep + os.environ["PATH"]})
    if rc != 2 or tip(r) != remote_before or "uncommitted tracked change" not in err:
        fail("a status answer missing its dirty record read clean: exit %d %r %s" % (rc, ans, err.strip()[-160:]))
    sh(r.lane, "checkout", "-q", "--", "other3.md")
    commit(r.lane, "x.md")
    with open(os.path.join(r.lane, "x.md"), "w") as fh:
        fh.write("dirty\n")
    remote_before = tip(r)
    rc, ans, _, _ = run(r.lane)
    if rc != 2 or tip(r) != remote_before:
        fail("dirty worktree: exit %d" % rc)
    sh(r.lane, "checkout", "-q", "--", "x.md")
    with open(os.path.join(r.lane, "untracked.txt"), "w") as fh:
        fh.write("untracked is no tracked change\n")
    rc, ans, _, _ = run(r.lane, "missing.md")
    if rc != 2 or tip(r) != remote_before:
        fail("a missing artifact was pushed or not refused: exit %d" % rc)
    sh(r.lane, "checkout", "-q", "--detach")
    rc, _, _, _ = run(r.lane)
    if rc != 2 or tip(r) != remote_before:
        fail("detached HEAD: exit %d" % rc)
    sh(r.lane, "checkout", "-q", B)
    p = subprocess.run(["/bin/bash", os.path.join(SRC, "epic-push.sh"), "--worktree", r.lane, "--remote", "origin",
                        "--branch", "epic/kpr-404"], capture_output=True, env=GIT_ENV)
    if p.returncode != 2 or sh(r.origin, "for-each-ref", "refs/heads/epic/kpr-404"):
        fail("missing remote branch: exit %d, or created" % p.returncode)
    # An artifact another lane's push deleted: the rebased tree lacks it, refused before the push.
    o = other_lane(r)
    sh(o, "rm", "-q", "plan.md")
    sh(o, "commit", "-q", "-m", "delete plan.md")
    sh(o, "push", "-q", "origin", B)
    remote_before = tip(r)
    rc, _, _, _ = run(r.lane, "plan.md")
    if rc != 2 or tip(r) != remote_before:
        fail("an artifact deleted by another lane's push: exit %d" % rc)
    for argv in ([], ["--worktree", r.lane], ["--worktree", r.lane, "--remote", "origin", "--branch", "bad..branch"],
                 ["--worktree", r.lane, "--remote", "origin", "--branch", B, "--artifact", "../x"],
                 ["--worktree", r.lane, "--remote", "origin", "--branch", B, "--force", "yes"]):
        p = subprocess.run(["/bin/bash", os.path.join(SRC, "epic-push.sh")] + argv, capture_output=True, env=GIT_ENV)
        if p.returncode != 2 or b"sha=" in p.stdout:
            fail("usage refused %r: %d" % (argv, p.returncode))
finally:
    r.close()

# 8. A remote that moves between fetch and push: retried; past the bound, contended.
HOOK = """#!/bin/sh
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX
n=$(cat "%(counter)s" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "%(counter)s"
if [ "$n" -le "%(moves)d" ]; then
  cd "%(other)s" && echo "$n" >> moved.txt && git add moved.txt && git commit -qm "move $n" && git push -q origin %(b)s
fi
exit 0
"""
for moves, want in ((1, 0), (99, 4)):
    r = Repo()
    try:
        o = other_lane(r)
        counter = os.path.join(r.tmp, "count")
        hook = os.path.join(r.lane, ".git", "hooks", "pre-push")
        with open(hook, "w") as fh:
            fh.write(HOOK % {"counter": counter, "moves": moves, "other": o, "b": B})
        os.chmod(hook, os.stat(hook).st_mode | stat.S_IXUSR)
        rc, ans, _, err = run(r.lane, "plan.md")
        n = int(open(counter).read().strip())
        if want == 0:
            postcondition("moved once: retried", r, rc, ans)
            if n != 2 or "moved.txt" not in sh(r.lane, "ls-tree", "--name-only", "HEAD"):
                fail("moved once: %d pushes, or the move was not rebased onto" % n)
        elif rc != 4 or n != 3:
            fail("contended: exit %d after %d attempts (%s)" % (rc, n, err.strip()[-120:]))
    finally:
        r.close()

if FAILS:
    print("FAIL test-epic-push (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-epic-push")
