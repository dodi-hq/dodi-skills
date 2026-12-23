#!/usr/bin/env python3
"""KPR-799 § 5 — pickup-child.sh, against local bare repositories.

Creation from origin's tip, the manifest initialised; an empty existing
branch reused and moved to the tip (local, origin, both, and with a clean
registered worktree); a work-bearing branch refused on either tip, nothing
written; a dirty worktree on the existing branch (a tracked change, an
untracked file) refused worktree-dirty, its files untouched; a failure
injected while reusing leaves the branch at its prior tip, its worktree as
found; each git read failing or garbled, one at a time (a stubbed git: the
tips, the ref list, the worktree list, the status and its second read, the
ancestry predicate, ls-remote), exits 2 with nothing written; another
ticket-named branch reported; a non-ticket name, an `epic/` name and a
nested worktree path refused; a dispatch-eligible.sh refusal (stubbed)
refused with its reasons; a failure after the branch was created leaves no
branch or worktree; a write that lands and then answers non-UTF-8 (merge,
update-ref creating or moving, worktree add) is undone (pre-PR r1); a clean
registered worktree nested in the repository refused, and the primary
checkout on the child branch (pre-PR r2); it never pushes.
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
FAILS, COUNT = [], [0]
TMP = os.path.realpath(tempfile.mkdtemp())
REAL_GIT = shutil.which("git")
ENV = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
           GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t", REAL_GIT=REAL_GIT)
T, EPIC, BRANCH = "KPR-5", "epic/kpr-1", "mokie/kpr-5-the-child"


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


# --- the scripts, with dispatch-eligible.sh stubbed (STUB_ELIGIBLE) ------------------
SHIM = os.path.join(TMP, "scripts")
os.makedirs(SHIM)
for f in os.listdir(SRC):
    if f.endswith((".sh", ".py")):
        shutil.copy2(os.path.join(SRC, f), os.path.join(SHIM, f))
with open(os.path.join(SHIM, "dispatch-eligible.sh"), "w") as fh:
    fh.write('case "${STUB_ELIGIBLE:-yes}" in\n'
             '  yes) echo "eligible: $1" ;;\n'
             '  refuse) echo "missing label: ready-to-implement"; echo "open blocker: KPR-4"; exit 1 ;;\n'
             '  scope) echo "eligible: $1 scope=no-new-canon" ;;\n'
             '  *) echo "garbled"; exit 3 ;;\n'
             'esac\n')

# A stubbed git: STUB=<key>[:garble|:after][@<n>] fails (exit 128, nothing),
# garbles, or runs and then answers non-UTF-8 (after) the n-th call matching
# <key> (every call without @n); any other call is the real git's.
BIN = os.path.join(TMP, "bin")
os.makedirs(BIN)
with open(os.path.join(BIN, "git"), "w") as fh:
    fh.write(r'''#!/usr/bin/env python3
import os, sys
a = sys.argv[1:]
rest = a[2:] if a[:1] == ["-C"] else a
sub = rest[0] if rest else ""
key = {"worktree": "worktree-" + (rest[1] if len(rest) > 1 else ""), "rev-parse": "rev-parse-" + (
    "has" if "-q" in rest else "head" if rest[-1] == "HEAD" else "tip")}.get(sub, sub)
stub = os.environ.get("STUB", "")
if stub:
    rule, _, nth = stub.partition("@")
    want, _, mode = rule.partition(":")
    if want == key:
        n = os.path.join(os.environ["STUB_DIR"], key)
        k = int(open(n).read()) + 1 if os.path.exists(n) else 1
        open(n, "w").write(str(k))
        if not nth or int(nth) == k:
            if mode == "after":  # the write lands, then its answer does not read (pre-PR r1, finding 1)
                import subprocess
                rc = subprocess.run([os.environ["REAL_GIT"]] + a, stdout=subprocess.DEVNULL).returncode
                sys.stdout.buffer.write(b"\xff\n")
                sys.exit(rc)
            if mode == "garble":
                sys.stdout.buffer.write({"ls-remote": b"%s\trefs/heads/x" % (b"a" * 40), "for-each-ref": b"refs/heads/a",
                                         "worktree-list": b"worktree /x\0", "status": b"XY a\0",
                                         "rev-parse-tip": b"zz\n", "rev-parse-has": b"x\n", "rev-parse-head": b"zz\n",
                                         "diff": b"a", "ls-files": b"a"}.get(key, b"\xff"))
                sys.exit(0)
            sys.exit(128)
os.execv(os.environ["REAL_GIT"], ["git"] + a)
''')
os.chmod(os.path.join(BIN, "git"), 0o755)


def g(repo, *a):
    return subprocess.run(["git", "-C", repo] + list(a), check=True, capture_output=True, text=True, env=ENV).stdout.strip()


def fresh(name):
    """A bare origin with the epic branch two commits deep, and a clone `repo` on it."""
    d = os.path.join(TMP, name)
    os.makedirs(d)
    origin, repo = os.path.join(d, "origin.git"), os.path.join(d, "repo")
    subprocess.run(["git", "init", "-q", "--bare", origin], check=True, env=ENV)
    subprocess.run(["git", "init", "-q", "-b", EPIC, repo], check=True, env=ENV)
    with open(os.path.join(repo, "a.txt"), "w") as fh:
        fh.write("a\n")
    g(repo, "add", "a.txt")
    g(repo, "commit", "-q", "-m", "one")
    old = g(repo, "rev-parse", "HEAD")
    g(repo, "commit", "-q", "--allow-empty", "-m", "two")
    g(repo, "remote", "add", "origin", origin)
    g(repo, "push", "-q", "origin", EPIC)
    return d, origin, repo, old, g(repo, "rev-parse", "HEAD")


def state(origin, repo):
    """Everything a pickup may write, but remote-tracking refs (the fetch's)."""
    return (g(repo, "for-each-ref", "--format=%(refname) %(objectname)", "refs/heads"),
            g(repo, "worktree", "list", "--porcelain"), g(origin, "for-each-ref", "--format=%(refname) %(objectname)"))


def pick(repo, *extra, stub=None, eligible="yes", branch=BRANCH, ticket=T):
    env = dict(ENV, STUB_ELIGIBLE=eligible)
    if stub:
        env.update(STUB=stub, STUB_DIR=tempfile.mkdtemp(dir=TMP), PATH=BIN + os.pathsep + env["PATH"])
    r = subprocess.run(["bash", os.path.join(SHIM, "pickup-child.sh"), ticket, "--repo", repo, "--epic-branch", EPIC,
                        "--branch", branch, "--run", "srid-1"] + list(extra), capture_output=True, text=True, env=env)
    lines = r.stdout.splitlines()
    return r.returncode, {l.split("=", 1)[0]: l.split("=", 1)[1] for l in lines if "=" in l and not l.startswith("reason=")}, \
        [l[len("reason="):] for l in lines if l.startswith("reason=")], r.stderr


# --- creation from origin's tip -------------------------------------------------------
d, origin, repo, old, tip = fresh("create")
# The epic advances on origin only: the pickup branches from origin's tip, never the local one.
other = os.path.join(d, "pusher")
subprocess.run(["git", "clone", "-q", "-b", EPIC, origin, other], check=True, env=ENV)
g(other, "commit", "-q", "--allow-empty", "-m", "three")
g(other, "push", "-q", "origin", EPIC)
tip = g(other, "rev-parse", "HEAD")
before_origin = state(origin, repo)[2]
rc, a, why, err = pick(repo)
wt = os.path.join(d, "repo-kpr-5")
check("create: exit 0", (rc, why), (0, []))
check("create: the answer", (a.get("branch"), a.get("worktree"), a.get("base"), a.get("reused"), a.get("other-branch")),
      (BRANCH, wt, tip, "no", "-"))
check("create: the manifest", (a.get("manifest"), os.path.isfile(a.get("manifest", ""))),
      (os.path.join(wt, ".keepur", "dispatch-manifest-srid-1.jsonl"), True))
check("create: the worktree is clean at base", (g(wt, "rev-parse", "HEAD"), g(wt, "status", "--porcelain")), (tip, ""))
check("create: on the branch", g(wt, "symbolic-ref", "HEAD"), "refs/heads/" + BRANCH)
check("create: never pushes", state(origin, repo)[2], before_origin)
rc, a, why, _ = pick(repo)
check("again: the clean registered worktree at base is reused", (rc, a.get("reused"), a.get("worktree")), (0, "yes", wt))

# --- an empty existing branch reused, moved to the tip ------------------------------
for where in ("local", "origin", "both"):
    d, origin, repo, old, tip = fresh("reuse-" + where)
    g(repo, "branch", BRANCH, old)
    if where in ("origin", "both"):
        g(repo, "push", "-q", "origin", BRANCH)
    if where == "origin":
        g(repo, "branch", "-q", "-D", BRANCH)
    before_origin = state(origin, repo)[2]
    rc, a, why, err = pick(repo)
    wt = os.path.join(d, "repo-kpr-5")
    check("reuse %s: exit 0" % where, (rc, why, err[-200:] if rc else ""), (0, [], ""))
    check("reuse %s: reused, at the tip" % where, (a.get("reused"), a.get("base"), g(wt, "rev-parse", "HEAD")),
          ("yes", tip, tip))
    check("reuse %s: never pushes" % where, state(origin, repo)[2], before_origin)
d, origin, repo, old, tip = fresh("reuse-wt")
wt = os.path.join(d, "repo-kpr-5")
g(repo, "branch", BRANCH, old)
g(repo, "worktree", "add", "-q", wt, BRANCH)
rc, a, why, _ = pick(repo)
check("reuse with its clean worktree: moved to the tip", (rc, a.get("reused"), g(wt, "rev-parse", "HEAD")), (0, "yes", tip))

# --- a work-bearing branch refused on either tip, nothing written ------------------------
for where in ("local", "origin"):
    d, origin, repo, old, tip = fresh("work-" + where)
    g(repo, "checkout", "-q", "-b", BRANCH)
    g(repo, "commit", "-q", "--allow-empty", "-m", "work")
    if where == "origin":
        g(repo, "push", "-q", "origin", BRANCH)
        g(repo, "reset", "-q", "--hard", tip)
    g(repo, "checkout", "-q", EPIC)
    before = state(origin, repo)
    rc, a, why, _ = pick(repo)
    check("work on %s: refused branch-has-work" % where, (rc, [w.split(":")[0] for w in why]), (1, ["branch-has-work"]))
    check("work on %s: nothing written" % where, (state(origin, repo), os.path.exists(os.path.join(d, "repo-kpr-5"))),
          (before, False))

# --- a dirty worktree on the existing branch: refused, untouched ---------------------
for kind in ("tracked", "untracked"):
    d, origin, repo, old, tip = fresh("dirty-" + kind)
    wt = os.path.join(d, "repo-kpr-5")
    g(repo, "branch", BRANCH, old)
    g(repo, "worktree", "add", "-q", wt, BRANCH)
    target = os.path.join(wt, "a.txt" if kind == "tracked" else "scratch.txt")
    with open(target, "a") as fh:
        fh.write("wip\n")
    want = open(target).read()
    before = state(origin, repo)
    rc, a, why, _ = pick(repo)
    check("dirty %s: refused worktree-dirty" % kind, (rc, [w.split(":")[0] for w in why]), (1, ["worktree-dirty"]))
    check("dirty %s: untouched" % kind, (open(target).read(), state(origin, repo), g(wt, "rev-parse", "HEAD")),
          (want, before, old))

# --- a failure injected while reusing: the branch at its prior tip, its worktree as found -
d, origin, repo, old, tip = fresh("fail-reuse")
g(repo, "branch", BRANCH, old)
before = state(origin, repo)
rc, a, why, _ = pick(repo, stub="worktree-add")
check("reuse, worktree add fails: exit 2, the branch restored", (rc, state(origin, repo),
                                                                 os.path.exists(os.path.join(d, "repo-kpr-5"))),
      (2, before, False))
d, origin, repo, old, tip = fresh("fail-reuse-wt")
wt = os.path.join(d, "repo-kpr-5")
g(repo, "branch", BRANCH, old)
g(repo, "worktree", "add", "-q", wt, BRANCH)
before = state(origin, repo)
rc, a, why, _ = pick(repo, stub="rev-parse-head@1")  # the postcondition's HEAD read, after the move
check("reuse in its worktree, the postcondition fails: exit 2", rc, 2)
check("... the branch and worktree as found", (state(origin, repo), g(wt, "rev-parse", "HEAD"), g(wt, "status", "--porcelain"),
                                               os.path.exists(os.path.join(wt, ".keepur"))), (before, old, "", False))

# --- a failure after the branch was created leaves no branch or worktree --------------
d, origin, repo, old, tip = fresh("fail-create")
before = state(origin, repo)
for stub in ("worktree-add", "rev-parse-head"):
    rc, a, why, _ = pick(repo, stub=stub)
    check("create, %s fails: exit 2, nothing left" % stub, (rc, state(origin, repo),
                                                           os.path.exists(os.path.join(d, "repo-kpr-5"))), (2, before, False))

# --- pre-PR r1 (finding 1): a write that lands, then its answer does not read: undone ----
d, origin, repo, old, tip = fresh("after-merge")
wt = os.path.join(d, "repo-kpr-5")
g(repo, "branch", BRANCH, old)
g(repo, "worktree", "add", "-q", wt, BRANCH)
before = state(origin, repo)
rc, a, why, err = pick(repo, stub="merge:after@1")
check("merge lands, its answer unreadable: exit 2, the branch and worktree restored",
      (rc, state(origin, repo), g(wt, "rev-parse", "HEAD"), g(wt, "status", "--porcelain")), (2, before, old, ""))
check("... no undo reported failed", "could not undo" in err, False)
for name, prior in (("update-ref (create)", None), ("update-ref (move)", "old")):
    d, origin, repo, old, tip = fresh("after-" + name.split()[1].strip("()"))
    if prior:
        g(repo, "branch", BRANCH, old)
    before = state(origin, repo)
    rc, a, why, err = pick(repo, stub="update-ref:after@1")
    check("%s lands, its answer unreadable: exit 2, nothing left" % name,
          (rc, state(origin, repo), os.path.exists(os.path.join(d, "repo-kpr-5")), "could not undo" in err),
          (2, before, False, False))
d, origin, repo, old, tip = fresh("after-wt")
before = state(origin, repo)
rc, a, why, err = pick(repo, stub="worktree-add:after@1")
check("worktree add lands, its answer unreadable: exit 2, no branch or worktree left",
      (rc, state(origin, repo), os.path.exists(os.path.join(d, "repo-kpr-5")), "could not undo" in err),
      (2, before, False, False))

# --- each git read failing or garbled, one at a time: exit 2, nothing written ----------
d, origin, repo, old, tip = fresh("reads")
wt0 = os.path.join(d, "repo-kpr-5")
g(repo, "branch", BRANCH, old)
g(repo, "push", "-q", "origin", BRANCH)
g(repo, "worktree", "add", "-q", wt0, BRANCH)
before = state(origin, repo)
for stub in ("ls-remote", "ls-remote:garble", "fetch", "rev-parse-tip", "rev-parse-tip:garble", "rev-parse-has",
             "rev-parse-has:garble", "for-each-ref", "for-each-ref:garble", "worktree-list", "worktree-list:garble",
             "merge-base", "status", "status:garble", "diff", "diff:garble", "ls-files", "ls-files:garble"):
    rc, a, why, _ = pick(repo, stub=stub)
    check("read %s: exit 2, nothing written" % stub, (rc, a, why, state(origin, repo), g(wt0, "rev-parse", "HEAD")),
          (2, {}, [], before, old))
rc, a, why, _ = pick(repo)
check("reads: the control picks up", (rc, a.get("reused"), g(wt0, "rev-parse", "HEAD")), (0, "yes", tip))

# Pre-PR r1 (finding 2): a registered, clean worktree nested inside the repository is refused too.
d, origin, repo, old, tip = fresh("nested-registered")
nested = os.path.join(repo, "nested")
g(repo, "branch", BRANCH, old)
g(repo, "worktree", "add", "-q", nested, BRANCH)
before = state(origin, repo)
rc, a, why, _ = pick(repo, "--worktree", nested)
check("a registered worktree nested in the repository: refused worktree-nested",
      (rc, [w.split(":")[0] for w in why], state(origin, repo), g(nested, "rev-parse", "HEAD"),
       os.path.exists(os.path.join(nested, ".keepur"))), (1, ["worktree-nested"], before, old, False))

# Pre-PR r2 (finding 2): the primary checkout on the child branch, named as
# --worktree, is no child worktree: refused, never advanced, no manifest.
d, origin, repo, old, tip = fresh("primary")
g(repo, "checkout", "-q", "-b", BRANCH, old)
before = state(origin, repo)
rc, a, why, _ = pick(repo, "--worktree", repo)
check("the primary checkout on the child branch: refused worktree-nested",
      (rc, [w.split(":")[0] for w in why], state(origin, repo), g(repo, "rev-parse", "HEAD"),
       os.path.exists(os.path.join(repo, ".keepur"))), (1, ["worktree-nested"], before, old, False))

# --- names, nesting, other branches, readiness --------------------------------------
d, origin, repo, old, tip = fresh("names")
before = state(origin, repo)
for name, branch, extra in (("a non-ticket name", "mokie/the-child", ()), ("another ticket's name", "mokie/kpr-6-x", ()),
                            ("an epic/ name", "epic/kpr-5-x", ()), ("main", "main", ()),
                            ("upper case", "Mokie/kpr-5-x", ()), ("no user", "kpr-5-x", ()),
                            ("a nested worktree", BRANCH, ("--worktree", os.path.join(repo, "kpr-5"))),
                            ("an existing path", BRANCH, ("--worktree", d))):
    rc, a, why, _ = pick(repo, *extra, branch=branch)
    check("%s: refused" % name, (rc, bool(why), state(origin, repo)), (1, True, before))
rc, a, why, _ = pick(repo, eligible="refuse")
check("a dispatch-eligible.sh refusal: its reasons", (rc, why),
      (1, ["not-eligible: missing label: ready-to-implement", "not-eligible: open blocker: KPR-4"]))
check("a scoped answer is no plain eligibility", pick(repo, eligible="scope")[0], 2)
check("a garbled eligibility answer exits 2", pick(repo, eligible="garbled")[0], 2)
check("readiness and names write nothing", state(origin, repo), before)
g(repo, "branch", "mature/kpr-5-spec", old)
rc, a, why, _ = pick(repo)
check("another ticket-named branch reported", (rc, a.get("other-branch")), (0, "mature/kpr-5-spec"))
check("a relative --worktree exits 2", pick(repo, "--worktree", "rel")[0], 2)
r = subprocess.run(["bash", os.path.join(SHIM, "pickup-child.sh"), T, "--repo", repo, "--epic-branch", "epic/kpr-9",
                    "--branch", BRANCH, "--run", "srid-1"], capture_output=True, text=True, env=dict(ENV))
check("an epic branch origin does not hold: refused", r.returncode, 1)

shutil.rmtree(TMP, ignore_errors=True)
if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-pickup-child (%d cases)" % COUNT[0])
