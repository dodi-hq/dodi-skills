#!/usr/bin/env python3
"""KPR-1079 §§ 1.3, 2 — the janitor reads an archived tree whole, through the
real tree readers. Linear leaves an archived issue out of every issue
connection (children, relations, inverseRelations) unless that connection asks
`includeArchived: true`, and it archives completed issues, so a completed
root whose sub-epics are all archived read as a flat epic and its merge-final
lost every sub-epic and ticket branch (pre-PR r5).

Offline: the real scripts in place, the real linear-api.sh, and a `curl` stub
first on PATH answering from fixtures/fake-linear-tree.py (its `archived`
mark models Linear's default); every query sent is logged whole. Only the
janitor's non-tree sub-reads (coherence, mode, digest, broken, claims, merge
proof, the PR list, the branch presence) are stubbed, by argv, as
test-reconcile-step.py stubs them.

The driver's reads are pinned beside it: with RECONCILE_INCLUDE_ARCHIVED unset
(every driver path) each sends no includeArchived and reads what it always
read; only the janitor's process sets it.
"""
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
FAKE = os.path.join(HERE, "fixtures", "fake-linear-tree.py")
sys.path.insert(0, SRC)
import git_reads as gr  # noqa: E402
import reconcile_step as rs  # noqa: E402
import reconcile_step_gather as g  # noqa: E402

FAILS, COUNT = [], [0]
NOW = datetime(2026, 12, 20, 12, 0, tzinfo=timezone.utc)
SHA = "a" * 40
SHA20, SHA30 = "2" * 40, "3" * 40
PR = "https://github.com/keepur/fixture/pull/7"
ENV = "RECONCILE_INCLUDE_ARCHIVED"


def check(label, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


def ago(h):
    return (NOW - timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def c(cid, at, body):
    return {"id": cid, "createdAt": at, "body": body}


def landed(sub, sha):
    return ("# Sub-Epic Landed\n\nSub-epic: `%s` · Root: `KPR-10`\n\n## Event\n\n- Landing merge SHA: `%s`\n"
            "- Attempt: `a1`\n- Dependents: `none`\n" % (sub, sha))


def ready(child, branch):
    return "# Child PR Ready\n\nChild: `%s`\n\nChild branch: `%s`\n" % (child, branch)


def entry(header):
    return "# Decision Register Entry\n\n%s\n\n## Session\n\n- Run id: `r1`\n" % header


# The archived nested tree: completed root KPR-10, both sub-epics landed and
# archived, their tickets archived (KPR-22 alone not yet). KPR-50/51/52: a
# live flat epic whose ticket is blocked by an archived, still-open issue.
# KPR-60/61: a live root with an unresolved rootpr: hold (tree-step.sh ruling
# reaches child_descriptions).
STATE = {"issues": [
    {"identifier": "KPR-10", "labels": ["epic", "epic-signed-off"], "state": "completed", "archived": True,
     "comments": [c("l20", ago(60), landed("KPR-20", SHA20)), c("l30", ago(55), landed("KPR-30", SHA30))]},
    {"identifier": "KPR-20", "parent": "KPR-10", "labels": ["epic", "landed-in-parent"], "state": "completed",
     "archived": True, "blocks": ["KPR-30"]},
    {"identifier": "KPR-30", "parent": "KPR-10", "labels": ["epic", "landed-in-parent"], "state": "completed",
     "archived": True},
    {"identifier": "KPR-21", "parent": "KPR-20", "state": "completed", "archived": True,
     "comments": [c("r21", ago(90), ready("KPR-21", "mokie/kpr-21-alpha"))]},
    {"identifier": "KPR-22", "parent": "KPR-20", "state": "completed",
     "comments": [c("r22", ago(85), ready("KPR-22", "mokie/kpr-22-gamma"))]},
    {"identifier": "KPR-31", "parent": "KPR-30", "state": "completed", "archived": True,
     "comments": [c("r31", ago(80), ready("KPR-31", "mokie/kpr-31-beta"))]},
    {"identifier": "KPR-50", "labels": ["epic", "epic-signed-off"]},
    {"identifier": "KPR-51", "parent": "KPR-50", "labels": ["spec-ready", "ready-to-implement"]},
    {"identifier": "KPR-52", "parent": "KPR-50", "state": "started", "archived": True, "blocks": ["KPR-51"]},
    {"identifier": "KPR-60", "labels": ["epic", "epic-signed-off"],
     "comments": [c("h1", ago(10), entry("Kind: TREE_HOLD · Key: `rootpr:abcdef1` · Scope: `tree`"))]},
    {"identifier": "KPR-61", "parent": "KPR-60", "labels": ["epic"]},
    {"identifier": "KPR-62", "parent": "KPR-60", "labels": ["epic"], "archived": True},
]}

TMP = tempfile.mkdtemp(prefix="reconcile-archived-")
STATE_PATH = os.path.join(TMP, "linear.json")
QUERIES = os.path.join(TMP, "queries.jsonl")
with open(STATE_PATH, "w") as f:
    json.dump(STATE, f)
os.makedirs(os.path.join(TMP, "bin"))
CURL = os.path.join(TMP, "bin", "curl")
with open(CURL, "w") as f:
    f.write("""#!/usr/bin/env python3
import json, subprocess, sys
a = sys.argv[1:]
if "https://api.linear.app/graphql" not in a or "--data" not in a:
    sys.exit("curl stub: unexpected call %%r" %% a)
p = json.loads(a[a.index("--data") + 1])
with open(%r, "a") as f:
    f.write(json.dumps(p["query"]) + "\\n")
r = subprocess.run(["python3", %r, %r, p["query"], json.dumps(p.get("variables") or {})], capture_output=True, text=True)
sys.stdout.write(r.stdout)
sys.stderr.write(r.stderr)
sys.exit(0 if r.returncode == 0 else 22)
""" % (QUERIES, FAKE, STATE_PATH))
os.chmod(CURL, 0o755)
# Offline: the stub first on PATH, a fake key (never a keys-file read), and no
# workspace hint or archived switch inherited from the caller.
os.environ["PATH"] = os.path.join(TMP, "bin") + os.pathsep + os.environ["PATH"]
os.environ["LINEAR_API_KEY"] = "offline-fake-key"
for k in ("LINEAR_KEY_FOR", ENV, "LINEAR_API_VERBATIM"):
    os.environ.pop(k, None)


def queries():
    """Every query sent since the last call (and clears the log)."""
    if not os.path.exists(QUERIES):
        return []
    with open(QUERIES) as f:
        out = [json.loads(l) for l in f if l.strip()]
    os.remove(QUERIES)
    return out


ISSUE_CONN = re.compile(r"\b(children|relations|inverseRelations)\(([^)]*)\)")


def issue_conns(qs):
    """Every issue connection's argument list in <qs>: (name, args)."""
    return [m.groups() for q in qs for m in ISSUE_CONN.finditer(q)]


def archived_args(qs):
    return sorted({"includeArchived: true" in a for _, a in issue_conns(qs)})


def run(script, *args, env=None):
    e = dict(os.environ)
    e.pop(ENV, None)
    e.update(env or {})
    r = subprocess.run(["/bin/bash", os.path.join(SRC, script)] + list(args), capture_output=True, text=True, env=e)
    return r.returncode, r.stdout


JANITOR = {ENV: "1"}

# --- the driver's reads: unchanged (no includeArchived) ------------------------------
queries()
check("driver: epic-tree.sh kind reads the archived root as before (its archived sub-epics absent)",
      run("epic-tree.sh", "kind", "KPR-10"), (0, "flat-epic\n"))
check("driver: epic-tree.sh descendants as before", run("epic-tree.sh", "descendants", "KPR-10"), (0, ""))
check("driver: epic-tree.sh subepics on a live root, its archived sub-epic absent as before",
      run("epic-tree.sh", "subepics", "KPR-60"), (0, "KPR-61\tstarted\tepic\t-\n"))
q = queries()
check("driver: every epic-tree.sh issue connection sends no includeArchived",
      (bool(issue_conns(q)), archived_args(q)), (True, [False]))
check("driver: epic-tree.sh's reads read no includeArchived anywhere", any("includeArchived" in x for x in q), False)
rc, out = run("watchdog-scan.sh", "KPR-10")
q = queries()
check("driver: watchdog-scan.sh full scan as before (no CHILD line) and no includeArchived",
      (rc, [l.split("\t")[0] for l in out.splitlines()], any("includeArchived" in x for x in q)), (0, ["EPIC"], False))
rc, out = run("dispatch-eligible.sh", "KPR-51")
q = queries()
check("driver: dispatch-eligible.sh as before (its archived blocker absent) and no includeArchived",
      (rc, out, any("includeArchived" in x for x in q)), (0, "eligible: KPR-51\n", False))
run("tree-step.sh", "ruling", "KPR-60", "--key", "rootpr:abcdef1", "--outcome", "redirect:x", "--run", "srid-d")
q = queries()
check("driver: tree-step.sh ruling reads its root's child descriptions with no includeArchived",
      ([a for n, a in issue_conns([x for x in q if "description" in x]) if n == "children"],
       any("includeArchived" in x for x in q)), (["first: 50, after: $after"], False))
saved_gql, seen = g.egs.gql, []
g.egs.gql = lambda q, v: seen.append(q) or saved_gql(q, v)
try:
    st, kids = g.egs.read_children("KPR-10")
finally:
    g.egs.gql = saved_gql
check("driver: epic_step_gather.read_children's default sends CHILDREN, its archived children absent",
      (seen == [g.egs.CHILDREN], [k["id"] for k in kids]), (True, []))
queries()

# --- the same readers under the janitor's switch ---------------------------------------
check("janitor: epic-tree.sh kind resolves the archived tree as a root",
      run("epic-tree.sh", "kind", "KPR-10", env=JANITOR), (0, "root\n"))
check("janitor: epic-tree.sh descendants: the archived sub-epics and tickets, breadth first",
      run("epic-tree.sh", "descendants", "KPR-10", env=JANITOR),
      (0, "KPR-20\tKPR-10\tcompleted\nKPR-30\tKPR-10\tcompleted\nKPR-21\tKPR-20\tcompleted\n"
          "KPR-22\tKPR-20\tcompleted\nKPR-31\tKPR-30\tcompleted\n"))
check("janitor: epic-tree.sh subepics reads the archived sub-epics and their archived blocking relation",
      run("epic-tree.sh", "subepics", "KPR-10", env=JANITOR),
      (0, "KPR-20\tcompleted\tepic,landed-in-parent\t-\nKPR-30\tcompleted\tepic,landed-in-parent\tKPR-20\n"))
check("janitor: epic-tree.sh dependents through the archived relation",
      run("epic-tree.sh", "dependents", "KPR-20", env=JANITOR), (0, "KPR-30\n"))
q = queries()
check("janitor: every epic-tree.sh issue connection asks includeArchived", archived_args(q), [True])
rc, out = run("watchdog-scan.sh", "KPR-10", env=JANITOR)
q = queries()
check("janitor: watchdog-scan.sh reads the archived sub-epics and their tickets",
      (rc, [l.split("\t")[0] + ":" + l.split("\t")[1 + l.startswith("GRANDCHILD")] for l in out.splitlines()]),
      (0, ["EPIC:KPR-10", "CHILD:KPR-20", "GRANDCHILD:KPR-21", "GRANDCHILD:KPR-22", "CHILD:KPR-30", "GRANDCHILD:KPR-31"]))
check("janitor: watchdog-scan.sh's issue connections ask includeArchived", archived_args(q), [True])
rc, out = run("dispatch-eligible.sh", "KPR-51", env=JANITOR)
check("janitor: dispatch-eligible.sh sees the archived open blocker", (rc, out), (1, "open blocker: KPR-52\n"))
queries()
run("tree-step.sh", "ruling", "KPR-60", "--key", "rootpr:abcdef1", "--outcome", "redirect:x", "--run", "srid-d", env=JANITOR)
q = queries()
check("janitor: tree-step.sh's child descriptions ask includeArchived",
      [a for n, a in issue_conns([x for x in q if "description" in x]) if n == "children"],
      ["first: 50, after: $after, includeArchived: true"])
os.environ[ENV] = "1"
try:
    st, kids = g.egs.read_children("KPR-10")
finally:
    del os.environ[ENV]
check("janitor: read_children's default under the switch reads the archived children", [k["id"] for k in kids],
      ["KPR-20", "KPR-30"])
queries()

# --- the janitor's evaluation of the archived nested tree (--env none) ------------------
COH = ("clean\nfact.label=no\nfact.repository=keepur/fixture\nfact.branch=published\nfact.merged=1\n"
       "fact.unregistered=none\nfact.unresolved=none\n")
STUBS = {"tree-step.sh coherence": (0, COH), "tree-step.sh digest": (0, ""),
         "register-kind.sh mode": (0, "mode=sprint\nmode-from=default\nconcurrency=2\n"),
         "successor.sh broken": (1, "no actor=KPR-10 guard-ended=0\n"), "driver-claim.sh claims": (0, ""),
         "verify-merge.sh %s main" % PR: (0, SHA + "\n")}
# The tree reads go through for real: epic-tree.sh, tree-step.sh lifecycle,
# watchdog-scan.sh and every Linear read (bash -c over linear-api.sh).
REAL = ("epic-tree.sh", "tree-step.sh lifecycle", "watchdog-scan.sh")
MERGED = {"url": PR, "state": "MERGED", "created": ago(50), "closed": ago(40), "head": SHA}
CALLS = []


def run_bytes(cmd, cwd=None, env=None):
    key = " ".join([os.path.basename(cmd[1])] + cmd[2:]) if cmd[0] == "bash" and cmd[1] != "-c" else " ".join(cmd)
    CALLS.append(key)
    if cmd[:2] == ["bash", "-c"] or key.startswith(REAL):
        return gr.run_bytes(cmd, cwd=cwd, env=env)
    for k in sorted(STUBS, key=len, reverse=True):
        if key.startswith(k):
            rc, out = STUBS[k]
            return rc, out.encode(), b""
    return 2, b"", b"no stub: " + key.encode()


def janitor(present):
    saved = {k: getattr(g.egs, k) for k in ("run_bytes", "dormancy", "epic_prs", "bound_repository")}
    saved_g = (g.branch_names, g.worktree_branches, g.completed_at)
    g.egs.run_bytes = run_bytes
    g.egs.dormancy = lambda e: (True, None)
    g.egs.epic_prs = lambda r, e, m: [MERGED] if e == "KPR-10" else []
    g.egs.bound_repository = lambda repo, name: "github.com/" + name
    g.branch_names, g.worktree_branches = (lambda repo: list(present)), (lambda repo: [])
    g.completed_at = lambda e: ago(24)
    del CALLS[:]
    out, err = io.StringIO(), io.StringIO()
    try:
        with redirect_stdout(out), redirect_stderr(err):
            rc = g.main(["epic", "KPR-10", "--repo", "/r", "--run", "srid-j", "--env", "none", "--now", NOW.isoformat()])
    finally:
        for k, v in saved.items():
            setattr(g.egs, k, v)
        g.branch_names, g.worktree_branches, g.completed_at = saved_g
    return rc, out.getvalue().splitlines(), err.getvalue()


rc, out, err = janitor(["main", "mokie/kpr-21-alpha", "epic/kpr-30", "epic/kpr-10"])
q = queries()
check("janitor: the archived nested tree evaluates with no failure", (rc, [l for l in out if "script-failure" in l], err),
      (0, [], ""))
check("janitor: merged and merge-final (the archived root is resolved nested, never flat)",
      [l.split("\t")[1] for l in out if l.startswith("finding")], ["merged", "merge-final"])
check("janitor: lifecycle ran on it as a root (a flat epic never reaches it)",
      any(k.startswith("tree-step.sh lifecycle KPR-10") for k in CALLS), True)
BRANCHES = ["branch\tmokie/kpr-21-alpha\tmain\t" + SHA,
            "branch\tmokie/kpr-22-gamma\tmain\t%s\tcleaned" % SHA,
            "branch\tmokie/kpr-31-beta\tmain\t%s\tcleaned" % SHA,
            "branch\tepic/kpr-20\tepic/kpr-10\t%s\tcleaned" % SHA20,
            "branch\tepic/kpr-30\tepic/kpr-10\t" + SHA30,
            "branch\tepic/kpr-10\tmain\t" + SHA]
check("janitor: merge-final's lines: each ticket's recorded branch, each sub-epic's retained branch, the root's last",
      [l for l in out if l.startswith("branch")], BRANCHES)
check("janitor: every descendant moves, the root last",
      [l for l in out if l.startswith("issue")],
      ["issue\tKPR-20", "issue\tKPR-30", "issue\tKPR-21", "issue\tKPR-22", "issue\tKPR-31", "issue\tKPR-10"])
check("janitor: every issue connection it sent asks includeArchived", (bool(issue_conns(q)), archived_args(q)),
      (True, [True]))
check("janitor: the switch is its own process's alone (unset again after the evaluation)", ENV in os.environ, False)
names = "mokie/kpr-21-alpha, mokie/kpr-22-gamma, mokie/kpr-31-beta, epic/kpr-20, epic/kpr-30, epic/kpr-10"
done = rs.render_cli(["--run", "srid-j", "--now", NOW.isoformat(), "--unconfirmed", "KPR-10:epic/kpr-10"],
                     "\n".join(out) + "\n")
check("janitor: the failed confirmation's hand-over names every ticket and sub-epic branch",
      "(branches removed: %s)" % names in done, True)
rc, out, err = janitor(["main"])
queries()
check("janitor: a retry with every branch gone still names them all, `cleaned`",
      [l.split("\t")[1] + ":" + l.split("\t")[-1] for l in out if l.startswith("branch")],
      [b.split("\t")[1] + ":cleaned" for b in BRANCHES])
# A ticket's present branch that no record names: no line, its row (§ 4),
# as a flat epic's child's.
rc, out, err = janitor(["main", "mokie/kpr-31-other", "epic/kpr-10"])
queries()
check("janitor: a ticket's unrecorded present branch is no line and its unprovable-branch row names it",
      ("branch\tmokie/kpr-31-other" in "\n".join(out),
       [l.split("\t")[1:4] for l in out if l.startswith("digest\tunprovable-branch")]),
      (False, [["unprovable-branch", "KPR-10", "mokie/kpr-31-other"]]))
# KPR-1111: a ticket's unrecorded branch beside the root's own branch holds
# the root's whole merge-final (its tickets' and sub-epics' lines wait with
# it); its row still names the branch, every run. Once either is gone the
# finding prints as before.
ROW = [["unprovable-branch", "KPR-10", "mokie/kpr-31-other"]]
held_present = ["main", "mokie/kpr-21-alpha", "mokie/kpr-31-other", "epic/kpr-30", "epic/kpr-10"]
rc, out, err = janitor(held_present)
queries()
check("KPR-1111 root held: merged still, no merge-final and no branch line, the ticket's row names its branch",
      (rc, [l.split("\t")[1] for l in out if l.startswith("finding")], [l for l in out if l.startswith("branch")],
       [l.split("\t")[1:4] for l in out if l.startswith("digest\tunprovable-branch")]),
      (0, ["merged"], [], ROW))
rc, again, err = janitor(held_present)
queries()
check("KPR-1111 root held: the same answer on a repeat run", again, out)
rc, out, err = janitor([b for b in held_present if b != "mokie/kpr-31-other"])
queries()
check("KPR-1111 root lifted (the ticket's branch removed): merge-final's lines as before, no row",
      ([l.split("\t")[1] for l in out if l.startswith("finding")], [l for l in out if l.startswith("branch")],
       [l for l in out if l.startswith("digest\tunprovable-branch")]),
      (["merged", "merge-final"], BRANCHES, []))
rc, out, err = janitor([b for b in held_present if b != "epic/kpr-10"])
queries()
check("KPR-1111 root's own branch gone: merge-final as before, its line `cleaned`, beside the ticket's row",
      ([l.split("\t")[1] for l in out if l.startswith("finding")], [l for l in out if l.startswith("branch")][-1],
       [l.split("\t")[1:4] for l in out if l.startswith("digest\tunprovable-branch")]),
      (["merged", "merge-final"], "branch\tepic/kpr-10\tmain\t%s\tcleaned" % SHA, ROW))

# --- no driver path sets the switch -----------------------------------------------------
# Code that sets it: a shell assignment, export or env prefix, an environ
# item or a dict/keyword entry naming it (comment lines aside).
SETS = (r"^\s*(export\s+)?%(n)s=", r"[;&|(]\s*%(n)s=", r"\benv\s.*\b%(n)s=",
        r"environ\[[^]]*(ARCHIVED_ENV|%(n)s)[^]]*\]\s*=[^=]", r"\b%(n)s\s*=\s*[\"']?1", r"[\"']%(n)s[\"']\s*:")
setters = []
for root, dirs, files in os.walk(os.path.dirname(SRC)):
    dirs[:] = [d for d in dirs if d not in ("tests", "__pycache__", "node_modules")]
    for fn in files:
        p = os.path.join(root, fn)
        try:
            text = open(p, encoding="utf-8").read()
        except (UnicodeDecodeError, OSError):
            continue
        for n, l in enumerate(text.splitlines(), 1):
            if l.strip().startswith("#") or ENV not in l and "ARCHIVED_ENV" not in l:
                continue
            if any(re.search(x % {"n": ENV}, l) for x in SETS):
                setters.append("%s:%d" % (os.path.relpath(p, os.path.dirname(SRC)), n))
check("the switch is set (and restored) in one file alone, the janitor's own process (reconcile_step_gather.main)",
      sorted({s.split(":")[0] for s in setters}), ["scripts/reconcile_step_gather.py"])

shutil.rmtree(TMP, ignore_errors=True)
if FAILS:
    for f in FAILS:
        print("FAIL " + f)
    print("FAIL test-reconcile-archived (%d of %d)" % (len(FAILS), COUNT[0]))
    sys.exit(1)
print("PASS test-reconcile-archived (%d checks)" % COUNT[0])
