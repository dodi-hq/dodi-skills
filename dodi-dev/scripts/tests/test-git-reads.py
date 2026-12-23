#!/usr/bin/env python3
"""KPR-799 Task 1: the shared git readers (git_reads.py, spec § 9).

KPR-797's readers moved out of epic_step_gather.py unchanged; this test pins
what the new entry points rely on: a failure names its caller, every list
reader fails closed on an answer outside git's grammar (the status cut short,
a code outside the porcelain alphabet, a rename without its source,
undecodable bytes, the second read's diff and ls-files failing one at a
time), a changed-paths answer missing its terminator is an unknown surface,
the branch-carries-the-ticket rule, and epic_step_gather's names reaching
the shared readers through its own runner (KPR-797's tests patch it).
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import epic_step_gather as gather  # noqa: E402
import git_reads as gr  # noqa: E402

FAILS, COUNT = [], [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


class Fake(gr.Reader):
    """A Reader whose git answers come from <answers>: {subcommand: (rc, bytes)}."""
    def __init__(self, answers):
        super().__init__("deliver-step: verified")
        self.answers, self.calls = answers, []

    def run(self, cmd):
        sub = cmd[3]
        self.calls.append(sub)
        rc, out = self.answers.get(sub, (0, b""))
        return rc, out, ""


def exit_of(fn):
    try:
        return ("ok", fn())
    except gr.Exit as e:
        return ("exit", e.code, e.msg.split(":")[0] + ":" + e.msg.split(":")[1])


# --- the status reader: strengthened (§ 9), each malformed answer exit 2 -----------
for torn in (b"?? .keepur/receipt.json", b" M src/x.ts", b"XY foo\0", b"R  new\0", b"?? \xff\0", b"   x\0",
             b" M a\0\0"):
    check("status %r fails closed" % torn, exit_of(lambda t=torn: Fake({"status": (0, t)}).dirty_paths("/w")),
          ("exit", 2, "deliver-step: verified"))
check("status exit 128", exit_of(lambda: Fake({"status": (128, b"")}).dirty_paths("/w"))[:2], ("exit", 2))
# Controls: well-formed answers read exactly as KPR-797's did.
for whole, want in ((b"", []), (b"?? .keepur/receipt.json\0", []), (b" M src/x.ts\0", ["src/x.ts"]),
                    (b"R  new\0old\0", ["new"]), (b"?? Stra\xc3\x9fe\0", ["Straße"])):
    check("status control %r" % whole, exit_of(lambda w=whole: Fake({"status": (0, w)}).dirty_paths("/w")), ("ok", want))

# --- the second read (pre-PR r32): clean only when diff HEAD and ls-files agree; each failing alone is exit 2 ---
for name, answers in (("diff exit 2", {"diff": (2, b"")}), ("diff torn", {"diff": (1, b"src/x.ts")}),
                      ("diff names with exit 0", {"diff": (0, b"src/x.ts\0")}),
                      ("diff exit 1 naming nothing", {"diff": (1, b"")}),
                      ("ls-files exit 128", {"ls-files": (128, b"")}), ("ls-files torn", {"ls-files": (0, b"a")}),
                      ("ls-files undecodable", {"ls-files": (0, b"\xff\0")})):
    check("second read: %s" % name, exit_of(lambda a=answers: Fake(dict(a, status=(0, b""))).dirty_paths("/w"))[:2],
          ("exit", 2))
f = Fake({"status": (0, b""), "diff": (1, b"src/x.ts\0"), "ls-files": (0, b".keepur/r.json\0new.txt\0")})
check("second read: status missed a record", exit_of(lambda: f.dirty_paths("/w")), ("ok", ["src/x.ts", "new.txt"]))
check("second read runs only on a clean status", Fake({"status": (0, b" M a\0")}).dirty_paths("/w"), ["a"])

# --- the value, predicate and worktree readers ------------------------------------
H = "a" * 40
check("oid", exit_of(lambda: Fake({"rev-parse": (0, (H + "\n").encode())}).oid(".", "HEAD", "rev-parse", "HEAD")),
      ("ok", H))
for bad in ((0, b""), (0, (H[:12] + "\n").encode()), (0, (H + "\n\n").encode()), (128, b"")):
    check("oid %r" % (bad,), exit_of(lambda b=bad: Fake({"rev-parse": b}).oid(".", "HEAD", "rev-parse", "HEAD"))[:2],
          ("exit", 2))
for rc, want in ((0, ("ok", True)), (1, ("ok", False))):
    check("test exit %d" % rc, exit_of(lambda r=rc: Fake({"merge-base": (r, b"")}).test(".", "x", "merge-base")), want)
check("test exit 128", exit_of(lambda: Fake({"merge-base": (128, b"")}).test(".", "x", "merge-base"))[:2], ("exit", 2))
check("has: no such ref", exit_of(lambda: Fake({"rev-parse": (1, b"")}).has(".", "x", "refs/heads/b")), ("ok", False))
check("has: exit 1 with output", exit_of(lambda: Fake({"rev-parse": (1, b"x")}).has(".", "x", "refs/heads/b"))[:2],
      ("exit", 2))
wl = ("worktree /r\0HEAD %s\0branch refs/heads/epic/kpr-1\0\0worktree /w\0HEAD %s\0branch refs/heads/mokie/kpr-2\0\0"
      % (H, H)).encode()
check("worktree_of", exit_of(lambda: Fake({"worktree": (0, wl)}).worktree_of(".", "mokie/kpr-2")), ("ok", "/w"))
check("worktree_of absent", exit_of(lambda: Fake({"worktree": (0, wl)}).worktree_of(".", "mokie/kpr-3")), ("ok", None))
check("worktree list torn", exit_of(lambda: Fake({"worktree": (0, wl[:-1])}).worktree_of(".", "x"))[:2], ("exit", 2))

# --- the changed-paths reader: missing its terminator is unknown ------------------
refs = b"refs/heads/mokie/kpr-3-work\n"
mb = (H + "\n").encode()
for diff, want in ((b"src/x.ts\0", ["src/x.ts"]), (b"src/x.ts", None), (b"src/x.ts\0\0", None), (b"../x\0", None)):
    check("changed_paths %r" % diff, Fake({"for-each-ref": (0, refs), "merge-base": (0, mb), "diff": (0, diff)})
          .changed_paths(".", "KPR-1", "KPR-3"), want)
check("changed_paths: torn branch list", Fake({"for-each-ref": (0, refs[:-1])}).changed_paths(".", "KPR-1", "KPR-3"), None)

# --- the branch-carries-the-ticket rule -----------------------------------------
for branch, want in (("mokie/kpr-3-work", True), ("MOKIE/KPR-3", True), ("kpr-3", True), ("mokie/kpr-30-x", False),
                     ("mokie/xkpr-3", False), ("epic/kpr-3", False), ("mokie/Kpr-3", False), ("a_kpr-3_b", True)):
    check("names_ticket %r" % branch, gr.names_ticket(branch, "KPR-3"), want)

# --- epic_step_gather reaches the shared readers through its own runner ------------
check("one failure type", gather.Exit is gr.Exit, True)
saved = gather.run_bytes
try:
    gather.run_bytes = lambda cmd, cwd=None, env=None: (0, b"XY x\0", "")
    got = exit_of(lambda: gather.dirty_paths("/w"))
    check("gather.dirty_paths routes through gather.run_bytes", got, ("exit", 2, "epic-step: merge"))
finally:
    gather.run_bytes = saved

# --- a real repository: the dirty rule, the receipt cache excluded -----------------
with tempfile.TemporaryDirectory() as d:
    env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

    def git(*a):
        subprocess.run(["git", "-C", d] + list(a), check=True, capture_output=True, env=env)
    git("init", "-q")
    with open(os.path.join(d, "f"), "w") as fh:
        fh.write("x\n")
    git("add", "f")
    git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "x")
    r = gr.Reader("t")
    check("real: clean", r.dirty_paths(d), [])
    os.makedirs(os.path.join(d, ".keepur"))
    with open(os.path.join(d, ".keepur", "receipt.json"), "w") as fh:
        fh.write("{}")
    check("real: receipt cache excluded", r.dirty_paths(d), [])
    with open(os.path.join(d, "f"), "a") as fh:
        fh.write("y\n")
    with open(os.path.join(d, "u"), "w") as fh:
        fh.write("u\n")
    check("real: tracked and untracked", sorted(r.dirty_paths(d)), ["f", "u"])

# --- KPR-799 Task 8: an explicit branch, and both sides of a rename (§ 6) ------------
with tempfile.TemporaryDirectory() as d:
    env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t",
               GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")

    def git(*a):
        return subprocess.run(["git", "-C", d] + list(a), check=True, capture_output=True, text=True, env=env).stdout

    git("init", "-q", "-b", "epic/kpr-1")
    os.makedirs(os.path.join(d, "src"))
    with open(os.path.join(d, "src", "old.ts"), "w") as fh:
        fh.write("the same content, long enough for rename detection to pair it\n" * 5)
    git("add", ".")
    git("commit", "-q", "-m", "base")
    git("checkout", "-q", "-b", "mokie/kpr-3-work")
    git("mv", "src/old.ts", "src/new.ts")
    with open(os.path.join(d, "b.txt"), "w") as fh:
        fh.write("b\n")
    git("add", ".")
    git("commit", "-q", "-m", "rename")
    git("checkout", "-q", "epic/kpr-1")
    git("branch", "mature/kpr-3-spec")  # a second ticket-named branch: by ticket, unknown
    r = gr.Reader("t")
    check("rename: both sides count (by branch)", sorted(r.changed_paths(d, "KPR-1", "KPR-3", "mokie/kpr-3-work") or []),
          ["b.txt", "src/new.ts", "src/old.ts"])
    check("by ticket: two branches name it, unknown", r.changed_paths(d, "KPR-1", "KPR-3"), None)
    check("an explicit branch with no tip: unknown", r.changed_paths(d, "KPR-1", "KPR-3", "mokie/kpr-3-gone"), None)
    git("branch", "-q", "-D", "mature/kpr-3-spec")
    check("by ticket: the one branch, both rename sides", sorted(r.changed_paths(d, "KPR-1", "KPR-3") or []),
          ["b.txt", "src/new.ts", "src/old.ts"])
    check("gather's entry passes the branch", sorted(gather.changed_paths(d, "KPR-1", "KPR-3", "mokie/kpr-3-work") or []),
          ["b.txt", "src/new.ts", "src/old.ts"])

# --- KPR-799 Task 8: lane_source is lane_surface's choice, before widening --------------
import epic_step as es  # noqa: E402
sys.path.insert(0, os.path.join(HERE, "fixtures"))
from epic_step_facts import DEL, T, claim, rti  # noqa: E402
ch = {"id": "KPR-3", "nodes": [rti(T(1), "src/a/**", shared="package.json"), claim(T(2), DEL, run="srid-a")],
      "changed_paths": None}
src = es.lane_source(ch, "deliver", "active")
check("lane_source carries the RTI's clause text", (src or {}).get("names"), ["package.json"])
check("lane_surface unwidened is the source", es.lane_surface(ch, "deliver", "active", {}), src)
check("lane_surface widened keeps the shared flag",
      es.lane_surface(ch, "deliver", "active", {"KPR-3": ["src/z.ts"]}),
      {"patterns": ["src/a/**", "src/z.ts"], "shared": True})

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-git-reads (%d cases)" % COUNT[0])
