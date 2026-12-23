#!/usr/bin/env python3
"""KPR-799 § 4 — deliver-step.sh verified, against a local repository.

All current: yes; each of dirty (tracked, untracked, and a receipt-cache file
excluded), missing, stale, failed and 75; an extra group ignored; several
--plan operands requiring their union; a malformed digest argument exits 2;
each git read failing, one at a time, through a stubbed git (HEAD, the
status, a status entry outside the porcelain grammar, the status cut short,
the second read's diff HEAD and ls-files --others) exits 2 with no verified=
line, and so does a HEAD that moves during the read.
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
FAILS, COUNT = [], [0]
TMP = tempfile.mkdtemp()
ENV = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
           GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
REAL_GIT = shutil.which("git")


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def git(*a):
    return subprocess.run(["git", "-C", WT] + list(a), check=True, capture_output=True, text=True, env=ENV).stdout.strip()


WT = os.path.join(TMP, "wt")
os.makedirs(WT)
git("init", "-q")
with open(os.path.join(WT, "f.txt"), "w") as fh:
    fh.write("x\n")
git("add", "f.txt")
git("commit", "-q", "-m", "one")
HEAD = git("rev-parse", "HEAD")
OLD = "0" * 40


def plan(name, text):
    p = os.path.join(TMP, name)
    with open(p, "w") as fh:
        fh.write(text)
    return p


def contract(unit, integ, e2e):
    return ("# Plan\n\n## Testing Contract\n\n### Required Test Groups\n\n- Unit: `%s`\n- Integration: `%s`\n"
            "- E2E: `%s`\n" % (unit, integ, e2e))


P_UNIT = plan("unit.md", contract("required", "not-required", "not-required"))
P_INTEG = plan("integ.md", contract("not-required", "required", "not-required"))

# A stubbed git on PATH: STUB names the one read it fails or garbles; any
# other call is the real git's.
BIN = os.path.join(TMP, "bin")
os.makedirs(BIN)
with open(os.path.join(BIN, "git"), "w") as fh:
    fh.write('''#!/usr/bin/env python3
import os, subprocess, sys
a, stub = sys.argv[1:], os.environ.get("STUB", "")
sub = a[2] if len(a) > 2 and a[0] == "-C" else (a[0] if a else "")
out = lambda b, rc=0: (sys.stdout.buffer.write(b), sys.exit(rc))
if sub == "rev-parse" and "HEAD" in a:
    if stub == "head-fail":
        out(b"", 128)
    if stub == "head-garbled":
        out(b"not-a-sha\\n")
    if stub == "head-moves":
        n = os.path.join(os.environ["STUB_DIR"], "n")
        k = int(open(n).read()) if os.path.exists(n) else 0
        open(n, "w").write(str(k + 1))
        if k:
            out(b"%s\\n" % (b"1" * 40))
if sub == "status":
    for name, ans in (("status-fail", (b"", 128)), ("status-torn", (b"?? new.txt", 0)), ("status-code", (b"XY f.txt\\0", 0)),
                      ("status-rename", (b"R  new.txt\\0", 0)), ("status-bytes", (b"?? \\xff\\0", 0)),
                      ("status-empty", (b"", 0))):
        if stub == name:
            out(*ans)
if sub == "diff" and stub == "diff-fail":
    out(b"", 129)
if sub == "diff" and stub == "diff-torn":
    out(b"f.txt", 1)
if sub == "ls-files" and stub == "lsfiles-fail":
    out(b"", 128)
if sub == "ls-files" and stub == "lsfiles-torn":
    out(b"new.txt", 0)
os.execv(os.environ["REAL_GIT"], ["git"] + a)
''')
os.chmod(os.path.join(BIN, "git"), 0o755)


def ask(*argv, stub=None):
    env = dict(ENV, REAL_GIT=REAL_GIT)
    if stub:
        d = tempfile.mkdtemp(dir=TMP)
        env.update(STUB=stub, STUB_DIR=d, PATH=BIN + os.pathsep + env["PATH"])
    r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "verified", "--worktree", WT] + list(argv),
                       capture_output=True, text=True, env=env)
    return r.returncode, {l.split("=", 1)[0]: l.split("=", 1)[1] for l in r.stdout.splitlines() if "=" in l}


def answer(*argv, stub=None):
    rc, a = ask(*argv, stub=stub)
    return rc, a.get("verified"), a.get("dirty"), a.get("missing"), a.get("stale"), a.get("failed"), a.get("lock")


ALL = ("--plan", P_UNIT, "--digest", "unit=%s:0" % HEAD, "--local-ci", "%s:0,0" % HEAD)
check("all current: yes", answer(*ALL), (0, "yes", "-", "-", "-", "-", "-"))
check("required names the groups and local-ci", ask(*ALL)[1].get("required"), "unit,local-ci")
check("head names the tree", ask(*ALL)[1].get("head"), HEAD)

# --- dirty: tracked, untracked, the receipt cache excluded ---------------------------
os.makedirs(os.path.join(WT, ".keepur"))
with open(os.path.join(WT, ".keepur", "review.json"), "w") as fh:
    fh.write("{}")
check("the receipt cache is no dirt", answer(*ALL)[1], "yes")
with open(os.path.join(WT, "new.txt"), "w") as fh:
    fh.write("u\n")
check("an untracked file: dirty", answer(*ALL)[:3], (0, "no", "new.txt"))
os.remove(os.path.join(WT, "new.txt"))
with open(os.path.join(WT, "f.txt"), "a") as fh:
    fh.write("y\n")
check("a tracked change: dirty", answer(*ALL)[:3], (0, "no", "f.txt"))
git("checkout", "-q", "--", "f.txt")
check("clean again", answer(*ALL)[1], "yes")

# --- missing, stale, failed, 75 ------------------------------------------------------
check("missing: no unit digest", answer("--plan", P_UNIT, "--local-ci", "%s:0" % HEAD)[1:4], ("no", "-", "unit"))
check("missing: no local-ci", answer("--plan", P_UNIT, "--digest", "unit=%s:0" % HEAD)[1:4], ("no", "-", "local-ci"))
check("stale: unit at an older head", answer("--plan", P_UNIT, "--digest", "unit=%s:0" % OLD,
                                             "--local-ci", "%s:0" % HEAD)[1:5], ("no", "-", "-", "unit"))
check("stale: local-ci", answer("--plan", P_UNIT, "--digest", "unit=%s:0" % HEAD, "--local-ci", "%s:0" % OLD)[4],
      "local-ci")
check("failed: a non-zero exit", answer("--plan", P_UNIT, "--digest", "unit=%s:0,1" % HEAD,
                                        "--local-ci", "%s:0" % HEAD)[1:6], ("no", "-", "-", "-", "unit"))
check("75: the lock, never a failure", answer("--plan", P_UNIT, "--digest", "unit=%s:75" % HEAD,
                                              "--local-ci", "%s:0" % HEAD)[1:], ("no", "-", "-", "-", "-", "unit"))
check("an extra group is ignored", answer(*(ALL + ("--digest", "e2e=%s:1" % OLD)))[1], "yes")
check("several plans: their union", answer("--plan", P_UNIT, "--plan", P_INTEG, "--digest", "unit=%s:0" % HEAD,
                                           "--local-ci", "%s:0" % HEAD)[1:4], ("no", "-", "integration"))
check("several plans: all present", answer("--plan", P_UNIT, "--plan", P_INTEG, "--digest", "unit=%s:0" % HEAD,
                                           "--digest", "integration=%s:0" % HEAD, "--local-ci", "%s:0" % HEAD)[1], "yes")

# --- malformed arguments exit 2 --------------------------------------------------
for argv in (("--plan", P_UNIT, "--digest", "unit=%s" % HEAD), ("--plan", P_UNIT, "--digest", "unit=%s:" % HEAD),
             ("--plan", P_UNIT, "--digest", "unit=%s:0" % HEAD[:12]), ("--plan", P_UNIT, "--digest", "Unit=%s:0" % HEAD),
             ("--plan", P_UNIT, "--digest", "smoke=%s:0" % HEAD), ("--plan", P_UNIT, "--digest", "unit=%s:256" % HEAD),
             ("--plan", P_UNIT, "--digest", "unit=%s:-1" % HEAD), ("--plan", P_UNIT, "--digest", "unit=%s:0" % HEAD,
                                                                   "--digest", "unit=%s:0" % HEAD),
             ("--plan", P_UNIT, "--local-ci", "%s:0 " % HEAD), ("--digest", "unit=%s:0" % HEAD),
             ("--plan", os.path.join(TMP, "absent.md"), "--digest", "unit=%s:0" % HEAD)):
    check("malformed %r exits 2" % (argv,), ask(*argv), (2, {}))
r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "verified", "--worktree", "wt", "--plan", P_UNIT],
                   capture_output=True, text=True)
check("a relative worktree exits 2", r.returncode, 2)

# --- each git read failing, one at a time: exit 2, no verified= line -------------------
check("the stub passes through", answer(*ALL, stub="none")[1], "yes")
for stub in ("head-fail", "head-garbled", "head-moves", "status-fail", "status-torn", "status-code", "status-rename",
             "status-bytes", "diff-fail", "diff-torn", "lsfiles-fail", "lsfiles-torn"):
    check("git %s: exit 2, no answer" % stub, ask(*ALL, stub=stub), (2, {}))
# The status missing a record (an empty answer) is caught by the second read.
with open(os.path.join(WT, "new.txt"), "w") as fh:
    fh.write("u\n")
check("an empty status over a dirty tree: the second read finds it", answer(*ALL, stub="status-empty")[:3],
      (0, "no", "new.txt"))
os.remove(os.path.join(WT, "new.txt"))

shutil.rmtree(TMP, ignore_errors=True)
if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-deliver-step-verified (%d cases)" % COUNT[0])
