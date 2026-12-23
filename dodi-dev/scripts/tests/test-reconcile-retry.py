#!/usr/bin/env python3
"""KPR-1079 § 2 — a confirmation-only retry proves lineage after cleanup
(directed pre-PR round 1). A run whose cleanup removed every line, the epic's
own branch last, and whose confirmation then failed to post leaves the retry
to a later run. tree-step.sh coherence binds a checkout only while it carries
the epic's branch, so the retry's coherence read refuses; the janitor then
reads the epic PRs on the checkout's origin and proves the same lineage there
(dormant, the newest epic PR from epic/<id> into main merged, verify-merge.sh
confirming its merge SHA on main), never the branch's absence alone.

Offline, through the real readers: the real tree-step.sh (coherence,
lifecycle, digest), epic-tree.sh, verify-merge.sh, the epic PR list, the
origin binding and the branch presence, over a real bare origin and checkout
(its GitHub origin redirected by url.insteadOf, the harnesses' `git`
stand-in answering `remote get-url origin`), a `gh` stub answering from a PR
table, and a `curl` stub answering Linear from fixtures/fake-linear-tree.py.
Only the janitor's other sub-reads (mode, broken, driver claims, watchdog,
dormancy, completedAt) are stubbed, as test-reconcile-step.py stubs them.
"""
import io
import json
import os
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
GH_URL = "https://github.com/keepur/fixture.git"
PR7, PR9 = "https://github.com/keepur/fixture/pull/7", "https://github.com/keepur/fixture/pull/9"


def check(label, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


def ago(h):
    return (NOW - timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def c(cid, at, body):
    return {"id": cid, "createdAt": at, "body": body}


def ready(child, branch):
    return "# Child PR Ready\n\nChild: `%s`\n\nChild branch: `%s`\n" % (child, branch)


TMP = tempfile.mkdtemp(prefix="reconcile-retry-")
BIN = os.path.join(TMP, "bin")
os.makedirs(BIN)
STATE_PATH, PRS = os.path.join(TMP, "linear.json"), os.path.join(TMP, "prs.json")
GENV = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t",
            GIT_COMMITTER_EMAIL="t@t", GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")


def git(*a):
    r = subprocess.run(["git"] + list(a), check=True, capture_output=True, text=True, env=GENV)
    return r.stdout.strip()


# --- the repository: a bare origin, a scratch clone for history, the checkout ---------
ORIGIN, WORK, REPO = (os.path.join(TMP, x) for x in ("origin.git", "work", "repo"))
git("init", "-q", "--bare", "-b", "main", ORIGIN)
git("init", "-q", "-b", "main", WORK)
git("-C", WORK, "remote", "add", "origin", ORIGIN)


def commit(branch, msg, start=None):
    if start:
        git("-C", WORK, "checkout", "-q", "-B", branch, start)
    else:
        git("-C", WORK, "checkout", "-q", branch)
    git("-C", WORK, "commit", "-q", "--allow-empty", "-m", msg)
    return git("-C", WORK, "rev-parse", "HEAD")


def merge(into, branch):
    git("-C", WORK, "checkout", "-q", into)
    git("-C", WORK, "merge", "-q", "--no-ff", "-m", "merge %s" % branch, branch)
    return git("-C", WORK, "rev-parse", "HEAD")


git("-C", WORK, "commit", "-q", "--allow-empty", "-m", "init")
# The flat epic KPR-10: two children, merged into main by PR #7.
E10 = commit("epic/kpr-10", "kpr-10 spec", "main")
commit("mokie/kpr-11", "kpr-11 work", "epic/kpr-10")
commit("mokie/kpr-12", "kpr-12 work", "epic/kpr-10")
merge("epic/kpr-10", "mokie/kpr-11")
merge("epic/kpr-10", "mokie/kpr-12")
E10 = git("-C", WORK, "rev-parse", "epic/kpr-10")
M10 = merge("main", "epic/kpr-10")
# The nested root KPR-40: sub-epic KPR-41 (ticket KPR-42) landed, the root merged by PR #9.
commit("epic/kpr-40", "kpr-40 spec", "main")
commit("epic/kpr-41", "kpr-41 spec", "epic/kpr-40")
commit("mokie/kpr-42", "kpr-42 work", "epic/kpr-41")
merge("epic/kpr-41", "mokie/kpr-42")
L41 = merge("epic/kpr-40", "epic/kpr-41")
E40 = git("-C", WORK, "rev-parse", "epic/kpr-40")
M40 = merge("main", "epic/kpr-40")
# A commit on a side branch, never on main (a merge SHA that does not prove).
SIDE = commit("other", "side work", "main")
FLAT = ["epic/kpr-10", "mokie/kpr-11", "mokie/kpr-12"]
NESTED = ["epic/kpr-40", "epic/kpr-41", "mokie/kpr-42"]
git("-C", WORK, "push", "-q", "origin", "main", "other", *FLAT, *NESTED)
git("clone", "-q", ORIGIN, REPO)
git("-C", REPO, "remote", "set-url", "origin", GH_URL)
git("-C", REPO, "config", "url.%s.insteadOf" % ORIGIN, GH_URL)
shutil.copy(os.path.join(HERE, "fixtures", "git-configured-origin.sh"), os.path.join(BIN, "git"))
os.chmod(os.path.join(BIN, "git"), 0o755)


def delete(*branches):
    git("-C", WORK, "push", "-q", "origin", "--delete", *branches)


def restore(*branches):
    git("-C", WORK, "push", "-q", "origin", *branches)


# --- gh: the PR table (pr list, pr view), each field as gh answers it --------------------
def pr(number, head, base, state, head_oid, merge_oid, created, closed):
    return {"number": number, "url": "https://github.com/keepur/fixture/pull/%d" % number, "headRefName": head,
            "baseRefName": base, "state": state, "headRefOid": head_oid,
            "mergeCommit": {"oid": merge_oid} if merge_oid else None, "createdAt": created, "closedAt": closed,
            "mergedAt": closed if state == "MERGED" else None, "mergeable": "UNKNOWN"}


PR_ROWS = [pr(7, "epic/kpr-10", "main", "MERGED", E10, M10, ago(50), ago(40)),
           pr(9, "epic/kpr-40", "main", "MERGED", E40, M40, ago(50), ago(40))]


def prs(rows):
    with open(PRS, "w") as f:
        json.dump(rows, f)


prs(PR_ROWS)
with open(os.path.join(BIN, "gh"), "w") as f:
    f.write("""#!/usr/bin/env python3
import json, sys
a = sys.argv[1:]
rows = json.load(open(%r))
opt = lambda k: a[a.index(k) + 1] if k in a else None
if a[:2] == ["pr", "view"]:
    n = int(a[2].rstrip("/").rsplit("/", 1)[-1])
    got = [p for p in rows if p["number"] == n]
    if not got:
        sys.exit("gh stub: no PR %%s" %% a[2])
    print(json.dumps({k: got[0][k] for k in (opt("--json") or "state,mergeCommit").split(",")}))
    sys.exit(0)
if a[:2] != ["pr", "list"]:
    sys.exit("gh stub: unexpected %%r" %% a)
st = (opt("--state") or "open").upper()
got = [p for p in rows if (opt("--head") is None or p["headRefName"] == opt("--head"))
       and p["baseRefName"] == opt("--base") and st in ("ALL", p["state"])]
print(json.dumps([{k: p[k] for k in opt("--json").split(",")} for p in got]))
""" % PRS)
os.chmod(os.path.join(BIN, "gh"), 0o755)

# --- Linear: curl answered by the fake ---------------------------------------------------
LANDED = ("# Sub-Epic Landed\n\nSub-epic: `KPR-41` · Root: `KPR-40`\n\n## Event\n\n- Landing merge SHA: `%s`\n"
          "- Attempt: `a1`\n- Dependents: `none`\n" % L41)
STATE = {"issues": [
    {"identifier": "KPR-10", "labels": ["epic", "epic-signed-off"], "state": "completed"},
    {"identifier": "KPR-11", "parent": "KPR-10", "state": "completed", "comments": [c("r11", ago(60), ready("KPR-11", "mokie/kpr-11"))]},
    {"identifier": "KPR-12", "parent": "KPR-10", "state": "completed", "comments": [c("r12", ago(59), ready("KPR-12", "mokie/kpr-12"))]},
    {"identifier": "KPR-40", "labels": ["epic", "epic-signed-off"], "state": "completed",
     "comments": [c("l41", ago(55), LANDED)]},
    {"identifier": "KPR-41", "parent": "KPR-40", "labels": ["epic", "landed-in-parent"], "state": "completed"},
    {"identifier": "KPR-42", "parent": "KPR-41", "state": "completed", "comments": [c("r42", ago(60), ready("KPR-42", "mokie/kpr-42"))]},
]}


def linear(confirm=None):
    st = json.loads(json.dumps(STATE))
    if confirm:
        next(i for i in st["issues"] if i["identifier"] == confirm)["comments"] = \
            [c("cf", ago(30), "# Deploy Confirmation\n\nmerge confirmed")]
    with open(STATE_PATH, "w") as f:
        json.dump(st, f)


linear()
with open(os.path.join(BIN, "curl"), "w") as f:
    f.write("""#!/usr/bin/env python3
import json, subprocess, sys
a = sys.argv[1:]
if "https://api.linear.app/graphql" not in a or "--data" not in a:
    sys.exit("curl stub: unexpected call %%r" %% a)
p = json.loads(a[a.index("--data") + 1])
r = subprocess.run(["python3", %r, %r, p["query"], json.dumps(p.get("variables") or {})], capture_output=True, text=True)
sys.stdout.write(r.stdout)
sys.stderr.write(r.stderr)
sys.exit(0 if r.returncode == 0 else 22)
""" % (FAKE, STATE_PATH))
os.chmod(os.path.join(BIN, "curl"), 0o755)
os.environ["PATH"] = BIN + os.pathsep + os.environ["PATH"]
os.environ["LINEAR_API_KEY"] = "offline-fake-key"
for k in ("LINEAR_KEY_FOR", "RECONCILE_INCLUDE_ARCHIVED", "LINEAR_API_VERBATIM", "GH_REPO", "GH_HOST"):
    os.environ.pop(k, None)
os.environ.update({k: GENV[k] for k in ("GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME",
                                        "GIT_COMMITTER_EMAIL", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM")})

# --- the janitor's evaluation: every read real but these ----------------------------------
STUBS = {"register-kind.sh mode": (0, "mode=sprint\nmode-from=default\nconcurrency=2\n"),
         "successor.sh broken KPR-10": (1, "no actor=KPR-10 guard-ended=0\n"),
         "successor.sh broken KPR-40": (1, "no actor=KPR-40 guard-ended=0\n"),
         "driver-claim.sh claims": (0, ""),
         "watchdog-scan.sh KPR-10": (0, "EPIC\tKPR-10\t%s\tlast_progress=%s\t-\n" % (ago(1), ago(1))),
         "watchdog-scan.sh KPR-40": (0, "EPIC\tKPR-40\t%s\tlast_progress=%s\t-\n" % (ago(1), ago(1)))}
CALLS = []


def run_bytes(cmd, cwd=None, env=None):
    key = " ".join([os.path.basename(cmd[1])] + cmd[2:]) if cmd[0] == "bash" and cmd[1] != "-c" else " ".join(cmd)
    CALLS.append(key)
    for k in sorted(STUBS, key=len, reverse=True):
        if key.startswith(k):
            rc, out = STUBS[k]
            return rc, out.encode(), b""
    return gr.run_bytes(cmd, cwd=cwd, env=env)


def janitor(epic="KPR-10", dormant=True, completed=ago(24), env="none"):
    saved = {k: getattr(g.egs, k) for k in ("run_bytes", "dormancy")}
    saved_c = g.completed_at
    g.egs.run_bytes = run_bytes
    g.egs.dormancy = lambda e: (dormant, None)
    g.completed_at = lambda e: completed
    del CALLS[:]
    out, err = io.StringIO(), io.StringIO()
    try:
        with redirect_stdout(out), redirect_stderr(err):
            rc = g.main(["epic", epic, "--repo", REPO, "--run", "srid-j", "--env", env, "--now", NOW.isoformat()])
    finally:
        for k, v in saved.items():
            setattr(g.egs, k, v)
        g.completed_at = saved_c
    return rc, out.getvalue().splitlines(), err.getvalue()


def findings(out):
    return [l.split("\t")[1] for l in out if l.startswith("finding")]


def branches(out):
    return [l.split("\t")[1] + (":cleaned" if l.endswith("\tcleaned") else "") for l in out if l.startswith("branch")]


def failed(out):
    return [l.split("\t")[3] for l in out if l.startswith("digest\tscript-failure")]


def render(out, *argv):
    """The run's comment, or the refusal's text (no merge-final to hand over)."""
    try:
        return rs.render_cli(["--run", "srid-j", "--now", NOW.isoformat()] + list(argv), "\n".join(out) + "\n")
    except ValueError as e:
        return "refused: %s" % e


def coherence(epic):
    r = subprocess.run(["/bin/bash", os.path.join(SRC, "tree-step.sh"), "coherence", epic, "--repo", REPO],
                       capture_output=True, text=True)
    return r.returncode, r.stdout, r.stderr


try:
    # --- a flat epic -------------------------------------------------------------------
    rc, out, err = janitor()
    check("flat, every branch present: the real coherence read binds; merged and merge-final, no failure row",
          (rc, findings(out), failed(out)), (0, ["merged", "merge-final"], []))
    check("flat, every branch present: the children's branches, the epic's own last, none cleaned",
          branches(out), ["mokie/kpr-11", "mokie/kpr-12", "epic/kpr-10"])

    delete("mokie/kpr-11", "mokie/kpr-12")
    rc, out, err = janitor()
    check("flat, cleanup stopped partway (the epic's own branch left): coherence still binds, merge-final names both cleaned",
          (rc, findings(out), failed(out), branches(out)),
          (0, ["merged", "merge-final"], [], ["mokie/kpr-11:cleaned", "mokie/kpr-12:cleaned", "epic/kpr-10"]))

    delete("epic/kpr-10")
    # The driver's read is unchanged: tree-step.sh coherence still refuses a
    # checkout that carries no epic/kpr-10.
    crc, cout, cerr = coherence("KPR-10")
    check("driver: tree-step.sh coherence refuses the cleaned checkout as before (exit 2, nothing on stdout)",
          (crc, cout, "carries no epic/kpr-10" in cerr), (2, "", True))
    rc, out, err = janitor()
    check("retry after a full cleanup (within the 14 days): merged and merge-final, no failure row",
          (rc, findings(out), failed(out)), (0, ["merged", "merge-final"], []))
    check("retry after a full cleanup: every line named and `cleaned` (the confirmation alone owed)",
          branches(out), ["mokie/kpr-11:cleaned", "mokie/kpr-12:cleaned", "epic/kpr-10:cleaned"])
    check("retry after a full cleanup: merge-final names the merged PR and its merge SHA on main",
          [l.split("\t")[4].split()[:2] for l in out if l.startswith("finding\tmerge-final")],
          [["pr=" + PR7, "merge=" + M10]])
    check("retry after a full cleanup: the lineage was proven through the real verify-merge.sh on main",
          any(k.startswith("verify-merge.sh %s main" % PR7) for k in CALLS), True)
    within = render(out, "--unconfirmed", "KPR-10:epic/kpr-10")
    check("retry, its confirmation failing again: the hand-over names every branch and is retried within the window",
          ("(branches removed: mokie/kpr-11, mokie/kpr-12, epic/kpr-10)" in within,
           "later runs retry it until %s" % ago(24 - 14 * 24).replace(".000Z", "Z") in within), (True, True))
    rc, out, err = janitor(completed=ago(20 * 24))
    past = render(out, "--unconfirmed", "KPR-10:epic/kpr-10")
    check("past its 14 days: the run still proves lineage, and the hand-over is a person's now",
          (findings(out), failed(out), past.endswith("KPR-10 is past its 14 days, so no later run sees it: a person "
                                                     "posts it from this comment now\n")),
          (["merged", "merge-final"], [], True))
    linear(confirm="KPR-10")
    rc, out, err = janitor()
    check("retry once the confirmation posted after the merge: nothing more (it confirms once), no failure row",
          (rc, findings(out), failed(out)), (0, [], []))
    linear()

    # A retry whose lineage no longer proves prints no merge-final, and the
    # coherence row stands as before.
    prs([dict(PR_ROWS[0], mergeCommit={"oid": SIDE}), PR_ROWS[1]])
    rc, out, err = janitor()
    check("retry, the merge SHA not on main: no merged, no merge-final; the coherence row stands",
          (rc, findings(out), failed(out)), (0, [], ["coherence"]))
    prs([dict(PR_ROWS[0], state="CLOSED", mergeCommit=None), PR_ROWS[1]])
    rc, out, err = janitor()
    check("retry, the newest epic PR not merged: no merge-final; the coherence row stands",
          (rc, findings(out), failed(out)), (0, [], ["coherence"]))
    prs([])
    rc, out, err = janitor()
    check("retry, no epic PR on the origin: no merge-final; the coherence row stands",
          (rc, findings(out), failed(out)), (0, [], ["coherence"]))
    prs(PR_ROWS)
    rc, out, err = janitor(dormant=False)
    check("retry, the epic not dormant: no merge-final; the coherence row stands",
          (rc, findings(out), failed(out)), (0, [], ["coherence"]))
    rc, out, err = janitor(env="production")
    check("an environment named: no origin-bound read, the coherence row as before, no finding",
          (rc, findings(out), failed(out)), (0, [], ["coherence"]))
    restore("epic/kpr-10")
    rc, out, err = janitor()
    check("the epic's branch present again: coherence binds as before (no origin-bound read needed)",
          (findings(out), failed(out), branches(out)),
          (["merged", "merge-final"], [], ["mokie/kpr-11:cleaned", "mokie/kpr-12:cleaned", "epic/kpr-10"]))

    # --- a nested root ----------------------------------------------------------------
    rc, out, err = janitor("KPR-40")
    check("root, every branch present: merged and merge-final, no failure row",
          (rc, findings(out), failed(out), err), (0, ["merged", "merge-final"], [], ""))
    check("root, every branch present: the ticket's, the sub-epic's retained, the root's last",
          branches(out), ["mokie/kpr-42", "epic/kpr-41", "epic/kpr-40"])
    delete("mokie/kpr-42", "epic/kpr-41")
    rc, out, err = janitor("KPR-40")
    check("root, cleanup stopped partway (every sub-epic branch gone, the root's left): merge-final, no failure row",
          (rc, findings(out), failed(out), branches(out)),
          (0, ["merged", "merge-final"], [], ["mokie/kpr-42:cleaned", "epic/kpr-41:cleaned", "epic/kpr-40"]))
    delete("epic/kpr-40")
    rc, out, err = janitor("KPR-40")
    check("root, retry after a full cleanup: merged and merge-final, every line `cleaned`, no failure row",
          (rc, findings(out), failed(out), branches(out)),
          (0, ["merged", "merge-final"], [], ["mokie/kpr-42:cleaned", "epic/kpr-41:cleaned", "epic/kpr-40:cleaned"]))
    check("root, retry: the hand-over names every branch",
          "(branches removed: mokie/kpr-42, epic/kpr-41, epic/kpr-40)"
          in render(out, "--unconfirmed", "KPR-40:epic/kpr-40"), True)
    prs([PR_ROWS[0], dict(PR_ROWS[1], mergeCommit={"oid": SIDE})])
    rc, out, err = janitor("KPR-40")
    check("root, retry, the merge SHA not on main: no merge-final; the coherence row stands",
          (rc, findings(out), failed(out)), (0, [], ["coherence"]))
    prs(PR_ROWS)
finally:
    shutil.rmtree(TMP, ignore_errors=True)

if FAILS:
    for f in FAILS:
        print("FAIL " + f)
    print("FAIL test-reconcile-retry (%d of %d)" % (len(FAILS), COUNT[0]))
    sys.exit(1)
print("PASS test-reconcile-retry (%d checks)" % COUNT[0])
