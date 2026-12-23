#!/usr/bin/env python3
"""reconcile-step.sh epic's reads (KPR-801 §§ 4, 5, 9 Reads): one evaluated
epic's facts, each through its owning reader, answered by reconcile_step.py.
Read-only: it posts nothing; every write stays the session's.

The epic itself (its kind, labels, state, children page and its one strict
comment read; a root's sub-epics' too) failing to read is exit 2, which
`render` takes as --failed. Every other read is a sub-read: its exit is read
by its owning script's own header. A documented answer (a negative or pending
exit included) is that check's answer; an error exit, an undocumented one, a
signal or an answer outside its grammar is that check's one `script-failure`
row, and the evaluation continues.

Sub-reads (each only where a class needs it): tree-step.sh coherence (the
audited repository, pending rulings), digest and lifecycle (a root);
register-kind.sh mode (relabel, Concurrency, its warning: lines);
capacity-park-scan.sh (a `pending-capacity` epic); epic-step.sh select (the
children's classes; stale-epic's next and judge); claim.sh liveness (an open
foreign claim); a child's `# Child PR Ready` PR and verify-merge.sh;
driver-claim.sh claims, successor.sh dormant and broken, the epic PRs,
verify-merge.sh, check-deploy.sh, await-checks.sh and watchdog-scan.sh (the
asked epic and each live sub-epic under a root: each its own, as its own call
reads them); the issue history (a `blocked` label's add event); the origin
branch list (a flat epic's surviving child branches, at `deployed` only).
With --env none, an asked flat epic or root whose coherence read refuses and
whose own branch is absent (a cleanup removed it) has its epic PRs read on the
checkout's origin for the lineage alone (cleaned_binding: a
confirmation-only retry, KPR-1079 § 2).

`reconcile-step.sh scope`'s reads (KPR-1079 § 1.3) are here too: the
workspace's epic pages and, with --env none, the branch presence; any failed
read is exit 2 with no id printed.
"""
import os
import re
import sys
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import epic_step as es  # noqa: E402
import epic_step_gather as egs  # noqa: E402
import lane_records as lr  # noqa: E402
import reconcile_step as rs  # noqa: E402

Exit = egs.Exit
RK = es.rk
ISSUE_ID = egs.ISSUE_ID

USAGE = ("usage: reconcile-step.sh epic <epic> --repo <checkout> --run <run> --env <environment|none> [--main <branch>] "
         "[--lease <hours>] [--now <ts>] [--park-incomplete <t,...>] [--scope <e,...>]")
FLAGS = ("--repo", "--run", "--env", "--main", "--lease", "--now", "--park-incomplete", "--scope")
# successor.sh broken's three lines, exactly (a repeated or extra field is no answer).
# The loop line names the basis's three ended guard claims, exactly (its
# header: `guard=<id>,<id>,<id>`), and a reset's createdAt reads (pre-PR r4
# self-audit: checked below, a reset time that does not read is no answer).
BROKEN = re.compile(r"(loop) actor=(\S+) (reset=(?:(?:claim|advance):\S+@\S+|none) guard=[A-Za-z0-9._-]+(?:,[A-Za-z0-9._-]+){2})"
                    r"|(held) actor=(\S+) (label=successor-chain-broken)|(no) actor=(\S+) (guard-ended=[0-9]+)")
# driver-claim.sh's `claims` rows' vocabulary is read from its own
# DRIVER_STATES and DRIVER_ORIGINS definitions (one home, pre-PR r3 finding 4):
# never a copy here.
CLAIM_VOCAB_SCRIPT = os.path.join(HERE, "driver-claim.sh")
_VOCAB = {}
CLAIM_ROW = re.compile(r"([A-Za-z0-9._-]+)\t(\S+)\t(\S*)\t(\S+)\t(-?[0-9]+(?:\.[0-9]+)?)\t(\S+)")
# capacity-park-scan.sh's one line, by its header's grammar (age_h=<n|->,
# flaps=<n>@<W>h; pre-PR r3 finding 3: an age that does not read is no answer).
CAP_LINE = re.compile(r"CAPACITY_PARK\t(\S+)\tlabel=(yes|no)\tage_h=(-|[0-9]+(?:\.[0-9]+)?)\tflaps=([0-9]+@[0-9]+h)"
                      r"\tgate=(\S+)\tchild=(\S+)"
                      r"\tband=(none|self-healing|escalating)\tremedy=(capacity|install|both|as-recorded|-)")
# epic-step.sh select's classes= and judge= items (render_select:
# `<id>:<row>:<class>` and `<id>:<reason>`, `-` for none): the id by the one
# tracker-id shape, the row, class and reason by epic_step's own vocabulary
# (CHILD_ROWS, JUDGE_REASONS; pre-PR r4 finding 4: never a copy here).
CLASS_ITEM = re.compile(r"(%s):(C[1-9][0-9]*):([a-z][a-z-]*)" % lr.TRACKER_ID.pattern)
JUDGE_ITEM = re.compile(r"(%s):([a-z][a-z-]*)" % lr.TRACKER_ID.pattern)
# check-deploy.sh's stdout per documented exit: its one echo line, whole
# (pre-PR r4 self-audit: the deployment id GitHub's integer, the SHA hex as
# `git merge-base` took it, the environment the one asked). A set -e abort
# exits 1 with none of them, which is no "not yet deployed".
def deploy_out(rc, env):
    return {0: r"deployed: deployment=[0-9]+ sha=%s environment=%s" % (egs.SHA_ITEM.pattern, re.escape(env)),
            1: r"check-deploy: .+", 4: r"DEPLOY_FAILED: latest production deployment: .+"}[rc]
# watchdog-scan.sh's full-scan lines: EPIC <id> <updatedAt> last_progress=
# <labels>; CHILD <id> <updatedAt> <state> last_progress= <labels>
# <blockers>; GRANDCHILD <sub-epic> <the CHILD columns>. Columns per kind,
# and last_progress's column.
WATCHDOG_COLS = {"EPIC": (5, 3), "CHILD": (7, 4), "GRANDCHILD": (8, 5)}
CHILD_PR_WINDOW = 50
# A warning line on an owning reader's stderr, in its own grammar: the
# register reader's `register-kind: warning: <text>` (capacity-park-scan.sh
# relays register-kind.sh's) or a bare `warning: <text>` (pre-PR r1 finding 4).
WARNING = re.compile(r"(?:register-kind: )?warning: ?(.*)")


class Ctx:
    def __init__(self, o):
        self.repo, self.run, self.env = o["--repo"], o["--run"], o["--env"]
        self.main = o.get("--main", "main")
        self.lease = o.get("--lease")
        self.park = o.get("park", [])


def sub(u, check, name, *args, ok=(0,)):
    """One sub-read: (rc, stdout) for an answer its header documents, else
    None with one failure recorded on <u> (the evaluation continues).
    `warning:` lines on its stderr are kept as the unit's warnings."""
    rc, raw, err = egs.run_bytes(["bash", os.path.join(HERE, name)] + list(args))
    errt = err.decode("utf-8", "replace") if isinstance(err, bytes) else (err or "")
    for l in errt.splitlines():
        w = WARNING.fullmatch(l) if name in ("register-kind.sh", "capacity-park-scan.sh") else None
        if w:
            u.setdefault("warnings", []).append({"source": name, "text": w.group(1).strip() or "-"})
    try:
        out = lr.gate_text(raw, "the %s answer" % name)
    except ValueError:
        return fail(u, check, "an unreadable answer")
    if rc not in ok:
        return fail(u, check, "exit %d" % rc if rc >= 0 else "signal %d" % -rc)
    return rc, out


def fail(u, check, detail):
    u.setdefault("failures", []).append({"check": check, "detail": detail})
    return None


def guarded(u, check, fn, *args):
    """A reader of epic_step_gather's that raises Exit on a failed read: its
    failure is this check's row, never the evaluation's."""
    try:
        return fn(*args)
    except Exit as e:
        fail(u, check, "a failed read (exit %d)" % e.code)  # fixed: the answer is never echoed
        return None


def kv(text, what):
    try:
        return lr.kv_answer(text, what, ())
    except ValueError:
        return None


def history_since(u, issue, label):
    h = guarded(u, "history:" + issue, egs.read_history, issue)
    return es.since_label(h, label) if h is not None else "-"


def read_unit(eid, kind, ctx, top):
    """One evaluated epic's facts (reconcile_step's unit)."""
    _, labels = egs.script("epic-tree.sh", "labels", eid)
    u = {"id": eid, "kind": kind, "labels": egs.label_lines(eid, labels), "lease": ctx.lease,
         "park_incomplete": ctx.park}
    # Archived children too (KPR-1079): an archived epic in scope (§ 1.3) has
    # its completed children archived as well, and every one of them counts
    # (its records name the branches § 2 cleans and confirms).
    u["state"], children = egs.read_children(eid, archived=True)
    u["all_children"] = children
    nodes = egs.comment_nodes(eid)
    sig = [n for n in nodes if lr.is_species(n.get("body"), rs.SIGNOFF)]
    if sig:
        u["gate1_key"] = lr.by_created(sig)[-1].get("id") or "-"
    u["gate1_since"] = es.since(rs.header_times(nodes, rs.SIGNOFF))
    u["ready_since"] = es.since(rs.header_times(nodes, rs.READY_HEADER))
    u["confirmations"] = rs.header_times(nodes, rs.CONFIRMATION)
    if kind == "flat-epic":  # § 2's record reader: a malformed record is a warning row
        RK.epic_makeup_consumed(nodes, eid, lambda w: u.setdefault("warnings", []).append(
            {"source": "epic-pr-makeup", "text": w}))
    if "blocked" in u["labels"]:
        u["blocked_since"] = history_since(u, eid, "blocked")
    co = sub(u, "coherence", "tree-step.sh", "coherence", eid, "--repo", ctx.repo)
    c = guarded(u, "coherence", egs.coherence_answer, co[1]) if co else None
    # The PR reads name the audited HOST/OWNER/NAME (tree-step.sh's binding,
    # pre-PR r1 finding 5); a binding that does not read is its own row.
    u["repository"] = guarded(u, "repository", egs.bound_repository, ctx.repo, c[1]["fact.repository"]) if c else None
    if c:
        # A `-` entry (an unresolved entry with no Merge SHA) is kept: its row
        # asks for the ruling (pre-PR r1 finding 8).
        u["unresolved"] = [(s, rs.entry_since(nodes, s) if s != "-" else "-")
                           for s in c[1]["fact.unresolved"].split(",") if s != "none"]
        u["coherence_label"] = c[1]["fact.label"]
    elif top and ctx.env == rs.NO_ENV and kind in ("flat-epic", "root"):
        cleaned_binding(u, ctx)
    m = sub(u, "mode", "register-kind.sh", "mode", eid)
    mk = kv(m[1], "mode") if m else None
    if m and not (mk and mk.get("mode") in ("sprint", "waterfall") and mk.get("mode-from") in ("entry", "label", "default")
                  and re.fullmatch(r"[1-9][0-9]*", mk.get("concurrency") or "")):
        fail(u, "mode", "an unreadable answer")
        mk = None
    if mk:
        u["mode"] = {"mode": mk["mode"], "from": mk["mode-from"], "concurrency": int(mk["concurrency"])}
    if "pending-capacity" in u["labels"]:
        read_capacity(u, eid)
    if kind == "root":
        u["children"] = []
        if top:
            td = sub(u, "tree-digest", "tree-step.sh", "digest", eid, "--repo", ctx.repo, "--main", ctx.main)
            if td:
                lines = [l for l in td[1].split("\n") if l]
                # Each row whole (tree-step.sh digest's grammar: five
                # non-empty fields, its since an ISO time or `-`; pre-PR r3
                # finding 3): a row render would refuse is this check's row.
                if all(len(l.split("\t")) == 5 and l.split("\t")[0] in rs.TREE_CLASSES and all(l.split("\t"))
                       and (l.split("\t")[3] == "-" or lr.ts(l.split("\t")[3]) is not None) for l in lines):
                    u["tree_digest"] = lines
                else:
                    fail(u, "tree-digest", "an unreadable answer")
        return u, [ch for ch in children if ch["state"] != "canceled" and "landed-in-parent" not in ch["labels"]]
    read_children_facts(u, eid, children, ctx)
    return u, []


def cleaned_binding(u, ctx):
    """KPR-1079 § 2 (directed pre-PR r1): a confirmation-only retry. tree-step.sh
    coherence binds a checkout only while it carries the epic's branch, so
    once a run's cleanup removed it, every later coherence read refuses and
    the retry could never prove lineage again. Where the epic's own branch is
    absent here (no local ref, no origin ref, no worktree: the presence read
    merge-final's `cleaned` lines use), the epic PR read is bound to the
    checkout's origin instead (egs.audited_repo, the binding bound_repository
    holds coherence's to), for the lineage alone: absence proves nothing by
    itself. Only a lineage proven there (dormant, the newest epic PR from
    epic/<id> into main on that repository merged, verify-merge.sh confirming
    its merge SHA on this checkout's main) retires the coherence row
    (read_top); otherwise the row stands as before. The driver's coherence
    read is unchanged: this is the janitor's read alone."""
    pres = guarded(u, "branches", branch_presence, ctx.repo)
    if pres is None or rs.epic_branch(u["id"]) in pres:
        return
    u["lineage_repository"] = guarded(u, "repository", egs.audited_repo, ctx.repo)


def read_capacity(u, eid):
    cap = sub(u, "capacity-park-scan", "capacity-park-scan.sh", eid)
    if not cap:
        return
    m = CAP_LINE.fullmatch(cap[1].rstrip("\n"))
    if not m or m.group(1) != eid:
        fail(u, "capacity-park-scan", "an unreadable answer")
        return
    age = m.group(3)
    since = "-"  # age_h=- (a park with no recorded provenance): its header's own `-`
    if age != "-":
        since = es.since((datetime.now(timezone.utc) - timedelta(hours=float(age))).isoformat())
    u["capacity"] = {"band": m.group(7), "remedy": m.group(8), "gate": m.group(5), "child": m.group(6), "since": since}


def read_children_facts(u, eid, children, ctx):
    live = [c for c in children if c["state"] not in es.DONE_STATES and "landed-in-parent" not in c["labels"]]
    u["children"], classes = [], {}
    if live:
        args = ["select", eid, "--run", ctx.run, "--repo", ctx.repo]
        if ctx.park:
            args += ["--park-incomplete", ",".join(ctx.park)]
        s = sub(u, "select", "epic-step.sh", *args)
        sk = kv(s[1], "select") if s else None
        # Pre-PR r3 finding 3: the answer by render_select's grammar, every
        # classes= item whole; one that does not read is the select row,
        # never a child silently without a row.
        items = select_classes(sk, {c["id"] for c in children})
        if s and items is None:
            fail(u, "select", "an unreadable answer")
            sk = None
        if sk:
            u["diagnosis"] = {"next": sk["next"], "judge": sk["judge"]}
            for m in items:
                classes[m.group(1)] = m.group(2)
    for c in live:
        ch = {"id": c["id"], "state": c["state"], "labels": c["labels"], "row": classes.get(c["id"])}
        nodes = c["comments"] if c["comments"] is not None else guarded(u, "comments:" + c["id"], egs.comment_nodes, c["id"])
        if nodes is None:
            u["children"].append(ch)
            continue
        try:
            ch["open_lane_claims"] = rs.open_lane_claims(nodes)
            ch["wait"] = rs.wait_of(nodes) if ch["row"] == "C11" else None
            foreign = rs.newest_foreign_open(nodes, ctx.run)
            branch = rs.child_branch(nodes)
        except ValueError as e:
            fail(u, "records:" + c["id"], "unreadable records")
            u["children"].append(ch)
            continue
        if ch["row"] == "C7":
            ch["blocked_since"] = history_since(u, c["id"], "blocked")
        if foreign:
            args = ["liveness", c["id"], ctx.run] + ([ctx.lease] if ctx.lease else [])
            lv = sub(u, "liveness:" + c["id"], "claim.sh", *args)
            m = egs.LIVENESS.fullmatch(lv[1].strip()) if lv else None
            if lv and not m:
                fail(u, "liveness:" + c["id"], "an unreadable answer")
            elif m and m.group(1) == "claimable" and m.group(2) == foreign:
                u.setdefault("dead_claims", []).append((c["id"], foreign))
        if branch and u.get("repository"):
            ch["child_pr"] = read_child_pr(u, c["id"], branch, eid, ctx)
        u["children"].append(ch)


def select_classes(sk, ids):
    """select's answer by render_select's grammar: `next=` one of select_of's
    answers (epic_step.SELECT_NEXT), `judge=` and `classes=` `-` or items
    in epic_step's vocabulary (JUDGE_REASONS; CHILD_ROWS, each row with its
    one class), each classes= item naming one of the epic's children
    (<ids>) once. The classes= matches, or None when any part does not read
    (pre-PR r4 finding 4: an item classify never answers, such as
    `C111:awaiting-human`, is the select row, never a child without one)."""
    if not sk or not all(k in sk for k in ("next", "judge", "classes")) or sk["next"] not in es.SELECT_NEXT:
        return None
    judge = [] if sk["judge"] == "-" else [JUDGE_ITEM.fullmatch(x) for x in sk["judge"].split(",")]
    if not all(m and m.group(2) in es.JUDGE_REASONS for m in judge):
        return None
    items = [] if sk["classes"] == "-" else [CLASS_ITEM.fullmatch(x) for x in sk["classes"].split(",")]
    if not all(m and es.CHILD_ROWS.get(m.group(2)) == m.group(3) and m.group(1) in ids for m in items):
        return None
    if len({m.group(1) for m in items}) != len(items):
        return None
    return items


def read_child_pr(u, ticket, branch, eid, ctx):
    """The newest PR whose head is the child branch and whose base is the epic
    branch; a merged one is confirmed by verify-merge.sh (its SHA)."""
    base = "epic/" + lr.ascii_lower(eid)
    rc, raw, _ = egs.run_bytes(["gh", "pr", "list", "--repo", u["repository"], "--head", branch, "--base", base,
                                "--state", "all", "--limit", str(CHILD_PR_WINDOW), "--json", "url,state,createdAt"],
                               env=egs.gh_env())
    try:
        assert rc == 0
        rows = lr.gate(raw, "the gh answer")
        assert isinstance(rows, list) and len(rows) < CHILD_PR_WINDOW
        assert all(egs.bound_pr_url(r["url"], u["repository"]) and r["state"] in ("OPEN", "CLOSED", "MERGED")
                   and lr.ts(r["createdAt"]) is not None for r in rows)
    except (AssertionError, ValueError, KeyError, TypeError):
        return fail(u, "child-pr:" + ticket, "an unreadable or failed PR read")
    if not rows:
        return None
    pr = max(rows, key=lambda r: lr.ts(r["createdAt"]))
    out = {"url": pr["url"], "state": pr["state"]}
    if pr["state"] == "MERGED":
        sha = merge_sha(u, "verify-merge:" + ticket, pr["url"], base, ctx.repo)
        if sha:
            out["sha"] = sha
    return out


def merge_sha(u, check, pr, target, repo):
    """verify-merge.sh's answer by its header: exit 0 prints the merge commit
    SHA (its one line: the hex it accepts and echoes, 7 to 40 digits,
    egs.SHA_ITEM; pre-PR r4 finding 2), 1 is not merged (None, no row). An
    exit-0 answer that is not exactly one such line, an empty or non-hex one
    included, is the check's row (pre-PR r3 finding 3), never "not merged"."""
    v = sub(u, check, "verify-merge.sh", pr, target, repo, ok=(0, 1))
    if not v or v[0] != 0:
        return None
    if not (v[1].endswith("\n") and egs.SHA_ITEM.fullmatch(v[1][:-1])):
        return fail(u, check, "an unreadable answer")
    return v[1][:-1]


def read_top(u, ctx, kind):
    """The asked epic's own sub-reads: dormancy, breaks, the epic PRs, merge
    and deploy, PR health and the driver claims."""
    eid = u["id"]
    d = guarded(u, "dormant", egs.dormancy, eid)
    u["dormant"] = d[0] if d else None
    b = sub(u, "broken", "successor.sh", "broken", eid, ok=(0, 1))
    m = BROKEN.fullmatch(b[1][:-1] if b and b[1].endswith("\n") else (b[1] if b else ""))
    g3 = [x for x in (m.groups() if m else ()) if x is not None]
    reset = re.match(r"reset=(?:\S+@(\S+)|none) ", g3[2]) if m and g3[0] == "loop" else None
    if b and (not m or g3[1] != eid or (b[0] == 0) != (g3[0] != "no")
              or (g3[0] == "loop" and reset.group(1) is not None and lr.ts(reset.group(1)) is None)):
        fail(u, "broken", "an unreadable answer")
        m = None
    if m:
        br = {"kind": g3[0]}
        if br["kind"] == "loop":
            r = re.fullmatch(r"reset=(?:\S+@(\S+)|none) guard=(\S+)", g3[2])
            br["basis"] = (r.group(1), r.group(2).split(",")) if r else None  # since: loop_since, below
        elif br["kind"] == "held":
            br["since"] = history_since(u, eid, "successor-chain-broken")
        elif "guard-loop-broken" in u["labels"]:
            br["label_since"] = history_since(u, eid, "guard-loop-broken")
        u["broken"] = br
    # cleaned_binding's origin binding (no coherence answer) reads the epic
    # PRs for the lineage alone: no open PR is taken from it.
    bound = u.get("repository") or u.get("lineage_repository")
    if bound:
        prs = guarded(u, "epic-prs", egs.epic_prs, bound, eid, ctx.main)
        if prs is not None:
            u["newest_pr"] = es._newest_pr(prs)
            opened = [p for p in prs if p["state"] == "OPEN"]
            u["open_pr"] = opened[0] if opened and u.get("repository") else None
    pr = u.get("newest_pr")
    u["env"] = ctx.env
    if ctx.env == rs.NO_ENV and u.get("state") == "completed":
        # KPR-1079 § 2: the completed epic's window (merge-final's window-ends).
        u["completed_at"] = guarded(u, "completed-at", completed_at, eid)
    if u.get("dormant") and pr and pr["state"] == "MERGED":
        sha = merge_sha(u, "verify-merge", pr["url"], ctx.main, ctx.repo)
        u["merge_sha"] = sha
        if sha and ctx.env == rs.NO_ENV:
            # KPR-1079 § 2: no deployment is read where the workspace has none.
            u["issues"], u["branches"] = issue_lines(u, ctx, kind, sha)
        elif sha:
            dep = sub(u, "check-deploy", "check-deploy.sh", sha, ctx.env, ctx.repo, ok=(0, 1, 4))
            first = dep[1][:-1] if dep and dep[1].endswith("\n") else ""
            if dep and not re.fullmatch(deploy_out(dep[0], ctx.env), first):
                fail(u, "check-deploy", "an unreadable answer")  # pre-PR r3 finding 3
                dep = None
            if dep:
                u["deploy"] = {0: "deployed", 1: "pending", 4: "failed"}[dep[0]]
                u["deploy_evidence"] = "check-deploy=%s" % first[:160]
            u["issues"], u["branches"] = issue_lines(u, ctx, kind, sha)
    if u.get("lineage_repository") and rs._lineage(u):
        # cleaned_binding: lineage proven on the origin binding, so the
        # coherence refusal is the cleaned branch's, never a failed read.
        u["failures"] = [x for x in u.get("failures") or [] if x["check"] != "coherence"]
    if ctx.env == rs.NO_ENV and u.get("state") == "completed" and not rs._lineage(u):
        # KPR-1079 § 1.3: whether the epic's own branch keeps it in scope
        # (the unprovable-branch row); a failed read is its branches row.
        pres = guarded(u, "branches", branch_presence, ctx.repo)
        u["branch_present"] = None if pres is None else rs.epic_branch(eid) in pres
    opr = u.get("open_pr")
    if opr:
        # KPR-1009: the checks read names the PR by its URL, which epic_prs
        # already bound to the audited repository; a bare number is gh's
        # inference (GH_REPO or the checkout).
        ch = sub(u, "await-checks", "await-checks.sh", opr["url"], ctx.repo, "0", ok=(0, 1, 3))
        if ch and ch[0] in (0, 1) and not checks_read(ch[0], ch[1]):
            fail(u, "await-checks", "an unreadable answer")  # pre-PR r3 finding 3
            ch = None
        if ch:
            u["checks"] = {0: "pass", 1: "fail", 3: "pending"}[ch[0]]
    read_driver_claims(u)
    if u.get("broken") and u["broken"]["kind"] == "loop":
        u["broken"]["since"] = loop_since(u["broken"].pop("basis", None), u["driver_claims"])


# await-checks.sh's buckets: gh pr checks' bucket vocabulary as its header
# names it (exit 0 "pass/skipping", exit 1 "fail/cancel") and its pending wait.
AWAIT_BUCKETS = ("pass", "skipping", "fail", "cancel", "pending")


def checks_read(rc, out):
    """await-checks.sh's exit 0 and 1 print the `gh pr checks --json
    name,state,bucket` list: 1 holds a fail or cancel bucket, 0 none, and no
    pending one. A set -e abort inside it exits 1 with no list, which is no
    failed check. Each row is exactly those three strings, its bucket in
    AWAIT_BUCKETS (pre-PR r4 finding 4: an unknown bucket is no answer)."""
    try:
        rows = lr.gate(out, "the await-checks answer")
        assert isinstance(rows, list) and all(isinstance(r, dict) and set(r) == {"name", "state", "bucket"}
                                              and all(isinstance(v, str) for v in r.values())
                                              and r["bucket"] in AWAIT_BUCKETS for r in rows)
    except (AssertionError, ValueError):
        return False
    failed = any(r["bucket"] in ("fail", "cancel") for r in rows)
    return failed if rc == 1 else not failed and not any(r["bucket"] == "pending" for r in rows)


def claim_vocab():
    """driver-claim.sh's DRIVER_STATES and DRIVER_ORIGINS, read from their one
    definition line each (the owning script's own words, never a copy).
    ValueError when either is not defined exactly once."""
    if not _VOCAB:
        with open(CLAIM_VOCAB_SCRIPT, encoding="utf-8") as fh:
            src = fh.read().splitlines()
        for name in ("DRIVER_STATES", "DRIVER_ORIGINS"):
            found = [m.group(1) for m in (re.fullmatch(r'%s="([a-z][a-z -]*)"' % name, l) for l in src) if m]
            if len(found) != 1:
                raise ValueError("driver-claim.sh defines %s %d times" % (name, len(found)))
            _VOCAB[name] = frozenset(found[0].split())
    return _VOCAB["DRIVER_STATES"], _VOCAB["DRIVER_ORIGINS"]


def read_driver_claims(u):
    """<u>'s own driver claims (driver-claim.sh claims <u>): a root's and each
    sub-epic's alike, since a sub-epic's driver owns its children's lanes
    (claim.sh: the epic that drives a ticket is its direct parent; pre-PR r3
    finding 1). Sets driver_claims (None when the read failed) and
    driver_fresh: None when the claims did not read (ownership unknown: no
    close-out is authorized, pre-PR r1 finding 3), else whether a fresh one
    stands."""
    dc = sub(u, "driver-claims", "driver-claim.sh", "claims", u["id"])
    u["driver_claims"] = None
    if dc:
        try:
            states, origins = claim_vocab()
        except (OSError, ValueError):
            states = origins = None
            fail(u, "driver-claims", "driver-claim.sh's vocabulary does not read")
        rows = [] if states is not None else None
        for l in dc[1].split("\n") if rows is not None else ():
            if not l:
                continue
            # Pre-PR r2 (finding 1): the row read by driver-claim.sh's own
            # grammar (_claim_rows): a
            # createdAt that reads, a state in its exit-state vocabulary and an
            # origin in its origin vocabulary. A `?` the reader printed for a
            # field that does not read is a failed read (driver_fresh None:
            # ownership unknown), never a closed claim.
            mm = CLAIM_ROW.fullmatch(l)
            if not mm or ".." in mm.group(1) or lr.ts(mm.group(2)) is None \
                    or mm.group(4) not in states or mm.group(6) not in origins:
                fail(u, "driver-claims", "an unreadable answer")
                rows = None
                break
            rows.append({"id": mm.group(1), "created": mm.group(2), "run": mm.group(3), "state": mm.group(4)})
        u["driver_claims"] = rows
    claims = u["driver_claims"]
    u["driver_fresh"] = None if claims is None else any(c["state"] == "open" for c in claims)


def loop_since(basis, claims):
    """A loop break's `since` (§ 5): the newest time in its basis (the reset
    and the three ended guard claims after it, the claims' createdAt from
    driver-claim.sh claims), never the reset alone, which can be days older
    than the break (pre-PR r1 minor 2). `-` when any part does not read."""
    if basis is None or claims is None:
        return "-"
    reset, guards = basis
    created = {c["id"]: c["created"] for c in claims}
    if any(g not in created for g in guards):
        return "-"
    times = [created[g] for g in guards] + ([reset] if reset else [])
    if any(lr.ts(t) is None for t in times):
        return "-"
    return es.since(times)


def issue_lines(u, ctx, kind, sha):
    """The merged/deployed finding's `issue` and `branch` lines in the order
    the session acts: the children first and the epic last; the epic's own
    branch last (a root: lifecycle's descendants, then the root, Adv 7)."""
    eid = u["id"]
    own = ("epic/" + lr.ascii_lower(eid), ctx.main, sha)
    if kind == "root":
        lc = sub(u, "lifecycle", "tree-step.sh", "lifecycle", eid)
        if not lc:
            return None, None  # pre-PR r1 finding 2: no finding over an unread move set
        # tree-step.sh lifecycle's rows exactly (pre-PR r4 finding 2): an
        # issue id; a retained branch `epic/<sub lowercased>`, based on the
        # root's branch, at its landing merge SHA in tree-step.sh's own SHA
        # width (7 to 40 hex, egs.SHA_ITEM: `aaaa1111aaaa` reads).
        rows = [l.split("\t") for l in lc[1].split("\n") if l]
        if not rows or not all((r[0] == "issue" and len(r) == 2 and lr.TRACKER_ID.fullmatch(r[1]))
                               or (r[0] == "branch" and len(r) == 4 and re.fullmatch(r"epic/[a-z][a-z0-9]*-[0-9]+", r[1])
                                   and r[2] == own[0] and egs.SHA_ITEM.fullmatch(r[3]))
                               for r in rows):
            fail(u, "lifecycle", "an unreadable answer")
            return None, None
        issues = [r[1] for r in rows if r[0] == "issue" and r[1] != eid] + [eid]
        lines = [tuple(r[1:]) for r in rows if r[0] == "branch"] + [own]
        if ctx.env != rs.NO_ENV:
            return issues, lines
        # KPR-1079 § 2 (a nested tree, as a flat epic's children): the
        # tickets' recorded branches first, each sub-epic's retained branch,
        # then the root's own. The tickets are the grandchildren lifecycle
        # moves (none of a cancelled sub-epic), read archived too; a failed
        # read is its row, and no merge-final prints over a partial set.
        moved = set(issues)
        tickets = []
        for s in u.get("all_children") or []:
            if s["id"] not in moved:
                continue
            got = guarded(u, "children:" + s["id"], egs.read_children, s["id"], True)
            if got is None:
                return issues, None
            tickets += [k for k in got[1] if k["id"] in moved]
        present = guarded(u, "branches", branch_presence, ctx.repo)
        if present is None:
            return issues, None
        recorded = recorded_lines(u, tickets, ctx, own[0], present)
        if recorded is None:
            return issues, None
        return issues, merge_final_lines(u, ctx, [(b, ctx.main, sha) for b in recorded] + lines, present)
    issues = [c["id"] for c in u.get("all_children") or [] if c["state"] != "canceled"] + [eid]
    if u.get("deploy") != "deployed" and ctx.env != rs.NO_ENV:
        return issues, []
    names = guarded(u, "branches", branch_presence if ctx.env == rs.NO_ENV else branch_names, ctx.repo)
    if names is None:
        return issues, None  # pre-PR r1 finding 2: deployed needs its cleanup lines
    if ctx.env == rs.NO_ENV:
        surviving = recorded_lines(u, u.get("all_children") or [], ctx, own[0], names)
        if surviving is None:
            return issues, None
    else:
        kids = [c["id"] for c in u.get("all_children") or [] if c["state"] != "canceled"]
        surviving = sorted(b for b in names if not b.startswith("mature/") and any(egs.gr.names_ticket(b, k) for k in kids))
    lines = [(b, ctx.main, sha) for b in surviving] + [own]
    return issues, (merge_final_lines(u, ctx, lines, names) if ctx.env == rs.NO_ENV else lines)


def recorded_lines(u, children, ctx, own, names):
    """--env none's child branches (a flat epic's children, a root's
    tickets), sorted; None when a record does not read (its row).
    KPR-1079 pre-PR r1 (finding 2): a retry names every child branch,
    whichever run removed it, so the branch set is durable: every `Child
    branch:` each child recorded (an absent one becomes a `cleaned` line). A
    record that does not read is its row, and no merge-final prints over a
    partial set. Pre-PR r2 (findings 1 and 2): every record, not the newest
    alone (a child with two branches has both named), and each one only by
    the ownership rule (owned_branch). Pre-PR r3 (finding 1): the lines are
    the recorded branches alone, so a retry lists every one a run may have
    removed. A present branch (<names>) named for a child with no record
    could not be named once removed: it is never a line, and its
    unprovable-branch row asks a person to decide on it (§ 4). KPR-1111:
    beside the epic's own branch it holds merge-final (reconcile_step.findings),
    so the row repeats every run while the epic is in scope, which past its 14
    days means while the epic's own branch is present; once the epic has left
    scope (⚠ A1), such a branch is a person's."""
    kids = [c["id"] for c in children if c["state"] != "canceled"]
    surviving = sorted(b for b in names if not b.startswith("mature/") and any(egs.gr.names_ticket(b, k) for k in kids))
    recorded = recorded_branches(u, children, ctx, own)
    if recorded is None:
        return None
    u["unrecorded_branches"] = [[b, next(k for k in kids if egs.gr.names_ticket(b, k))]
                                for b in surviving if b not in recorded]
    return sorted(recorded)


def owned_branch(b, child, ctx, own):
    """Whether recorded branch name <b> may become a cleanup line for <child>
    (KPR-1079 pre-PR r2, finding 1): a name git can hold, naming <child> by
    the rule the present branches pass (git_reads.names_ticket, never an
    `epic/` one), never a `mature/` branch, a full ref path (`refs/...`:
    absent as a branch, it would read `cleaned`), the base (<ctx.main>) or
    the epic's own branch (<own>). cleanup-branch.sh proves a branch's tips are
    in the merge, never whose the branch is: `main` against base `main`
    proves, so a record naming it would delete the base."""
    return lr.is_ref_name(b) and not b.startswith(("mature/", "refs/")) and b not in (ctx.main, own) \
        and egs.gr.names_ticket(b, child)


def recorded_branches(u, children, ctx, own):
    """Every `Child branch:` each non-canceled child recorded in any of its
    `# Child PR Ready` comments (not the newest alone: a child re-submitted
    from a new branch keeps both, pre-PR r2 finding 2), each kept only when
    owned_branch holds for that child; a name failing it is dropped (no
    branch the sweep would clean: never a line, never a row). None when a
    child's comments or records do not read (that child's row)."""
    out = set()
    for c in children:
        if c["state"] == "canceled":
            continue
        nodes = c["comments"] if c.get("comments") is not None else guarded(u, "comments:" + c["id"], egs.comment_nodes, c["id"])
        if nodes is None:
            return None
        try:
            names = [lr.id_field(n.get("body"), "Child branch") for n in lr.by_created(nodes)
                     if lr.is_species(n.get("body"), "# Child PR Ready")]
        except ValueError:
            return fail(u, "records:" + c["id"], "unreadable records")
        out |= {b for b in names if b and owned_branch(b, c["id"], ctx, own)}
    return out


def merge_final_lines(u, ctx, lines, present=None):
    """merge-final's branch lines (KPR-1079 § 2): a listed branch with no
    local ref, no origin ref and no worktree is already cleaned, and its line
    says so (`cleaned`), so a retry counts it as done and never hands it to
    cleanup-branch.sh, which refuses an absent branch for its other callers.
    None when the presence read fails (its `branches` row: no merge-final)."""
    if present is None:
        present = guarded(u, "branches", branch_presence, ctx.repo)
        if present is None:
            return None
    return [b if b[0] in present else b + ("cleaned",) for b in lines]


COMPLETED_AT = "query($id: String!) { issue(id: $id) { identifier completedAt } }"


def completed_at(eid):
    """The epic's completedAt (an ISO time), or exit 2 when it does not read."""
    d = egs.gql(COMPLETED_AT, {"id": eid})
    try:
        v = d["issue"]["completedAt"]
        assert lr.ts(v) is not None
    except (KeyError, TypeError, AssertionError):
        raise Exit(2, "reconcile-step: %s's completedAt does not read" % eid)
    return v


def branch_names(repo):
    rc, _ = egs.git(repo, "fetch", "--quiet", "--prune", "origin")
    if rc != 0:
        raise Exit(2, "git fetch origin failed")
    refs = egs._READS.branches(repo)
    if refs is None:
        raise Exit(2, "the branch list does not read")
    # Local and origin branches alike (pre-PR r1 finding 7): once GitHub
    # deletes a merged branch, its local branch and worktree survive, and the
    # naming rule (git_reads.names_ticket) still finds them.
    return sorted({b for b in refs.values() if b != "HEAD"})


def read_watchdog(u):
    w = sub(u, "watchdog", "watchdog-scan.sh", u["id"])
    if not w:
        return
    # Pre-PR r3 finding 3: every line by watchdog-scan.sh's grammar, one
    # EPIC line naming this epic, each last_progress a time, `-` or
    # `landed-in-parent`. A line or time that does not read is the watchdog
    # row, never missing progress (a false stale-epic or wedged-driver).
    stamps, landed, epics = [], False, 0
    for l in w[1].split("\n"):
        if not l:
            continue
        p = l.split("\t")
        cols, at = WATCHDOG_COLS.get(p[0], (None, None))
        prog = p[at][len("last_progress="):] if cols == len(p) and p[at].startswith("last_progress=") else None
        # Pre-PR r4 self-audit: the issue ids (a GRANDCHILD's sub-epic too)
        # and the updatedAt column, by watchdog-scan.sh's own print lines.
        if prog is None or not (prog in ("-", "landed-in-parent") or lr.ts(prog) is not None) \
                or not all(lr.TRACKER_ID.fullmatch(x) for x in p[1:2 + (p[0] == "GRANDCHILD")]) \
                or lr.ts(p[2 + (p[0] == "GRANDCHILD")]) is None \
                or (p[0] == "EPIC" and p[1] != u["id"]):
            fail(u, "watchdog", "an unreadable answer")
            return
        epics += p[0] == "EPIC"
        if prog == "landed-in-parent":
            landed = landed or p[0] == "EPIC"
        elif prog != "-":
            stamps.append(prog)
    if epics != 1:
        fail(u, "watchdog", "an unreadable answer")
        return
    u["watchdog"] = {"last": es.since(stamps) if stamps else None, "landed": landed}


def diagnosis(u, children):
    d = dict(u.get("diagnosis") or {})
    ids = {c["id"] for c in children}
    g = es.graph_of([{"id": c["id"], "blockers": [b for b, _ in c["relations"] if b in ids]} for c in children])
    d["cycles"] = "|".join(",".join(c) for c in g["cycles"]) or "none"
    d["claims"] = ",".join(sorted({c["run"] for ch in u.get("children") or [] for c in ch.get("open_lane_claims") or []})) or "none"
    d["coherence"] = u.get("coherence_label", "-")
    d["pr"] = (u.get("newest_pr") or {}).get("state", "none")
    u["diagnosis"] = d


def parse(argv):
    if not argv or argv[0].startswith("--") or not ISSUE_ID.fullmatch(argv[0]):
        raise Exit(2, USAGE)
    epic, o = argv[0].upper(), egs.flag_values(argv[1:], FLAGS, USAGE)
    if not all(k in o for k in ("--repo", "--run", "--env")) or not lr.well_formed_id(o["--run"]) \
            or not re.fullmatch(r"[A-Za-z0-9._-]+", o["--env"]):
        raise Exit(2, USAGE)
    if "--lease" in o and not re.fullmatch(r"[1-9][0-9]{0,2}", o["--lease"]):
        raise Exit(2, "reconcile-step: --lease <hours>")
    if "--now" in o and lr.ts(o["--now"]) is None:
        raise Exit(2, "reconcile-step: --now <ISO time>")
    for flag, key in (("--park-incomplete", "park"), ("--scope", "scope")):
        ts = [t.strip() for t in o.get(flag, "").split(",") if t.strip()] if flag in o else []
        if flag in o and (not ts or not all(ISSUE_ID.fullmatch(t) for t in ts)):
            raise Exit(2, "reconcile-step: %s names an issue that is not an issue id: %r" % (flag, o[flag]))
        o[key] = [t.upper() for t in ts]
    return epic, o


def epic(argv):
    eid, o = parse(argv)
    ctx = Ctx(o)
    _, out = egs.script("epic-tree.sh", "kind", eid)
    kind = out.strip()
    if kind not in ("ticket", "flat-epic", "root", "sub-epic"):
        raise Exit(2, "reconcile-step: unreadable kind %r for %s" % (kind, eid))
    if kind == "ticket":
        raise Exit(1, "reconcile-step: %s is a ticket, not an epic" % eid)
    if kind == "sub-epic" and o["scope"]:
        _, root = egs.script("epic-tree.sh", "root-of", eid)
        root = lr.tracker_line(root, "the root-of answer")
        if root in o["scope"]:
            return "covered=%s\n" % root  # Adv 5: its rows are its root's evaluation's
    top, subs = read_unit(eid, kind, ctx, True)
    read_top(top, ctx, kind)
    units = [top]
    # Pre-PR r4 finding 3: each live sub-epic's evaluation carries every
    # per-epic check its own call would run (that call answers
    # covered=<root> under --scope): read_top's dormancy, break predicate,
    # epic PRs, merge and deploy, PR health and its own driver claims (its
    # driver owns its children, pre-PR r3 finding 1), then its watchdog and
    # diagnosis below, never only the root's.
    for s in subs:
        su, _ = read_unit(s["id"], "sub-epic", ctx, False)
        read_top(su, ctx, "sub-epic")
        units.append(su)
    now = lr.ts(o["--now"]) if "--now" in o else datetime.now(timezone.utc)
    own = {x["id"]: rs.digest_rows(x, now) for x in units}
    for x in units:
        # The asked epic's human-wait exemption reads the whole evaluation's
        # rows (a root's tree included); a sub-epic's, its own rows, as its
        # own call reads them.
        xrows = [r for y in units for r in own[y["id"]]] if x is top else own[x["id"]]
        if x["driver_fresh"] or not rs._human_wait(xrows):
            read_watchdog(x)
            if not rs._human_wait(xrows):
                diagnosis(x, x["all_children"] if x["kind"] != "root" else [])
    f = {"now": now.isoformat(), "top": eid, "units": units}
    return "".join(l + "\n" for l in rs.epic_of(f))


# --- scope (KPR-1079 § 1.3) ---------------------------------------------------------

SCOPE_USAGE = "usage: reconcile-step.sh scope <workspace> --repo <checkout> --env <environment|none> [--now <ts>]"
SCOPE_FLAGS = ("--repo", "--env", "--now")
TEAM = re.compile(r"[A-Z][A-Z0-9]*", re.ASCII)
# The workspace's Gate 1-marked epics (epic-tree.sh's GATE1_LABELS), not
# canceled, 50 a page. Each epic's labels are read filtered to those two marks
# (pre-PR r3 finding 2: an epic with more than 25 labels in all still reads in
# one window; past it, a refused partial read): under the documented static
# rule, 50 x (1 + 0.3 + 25 x 1.1) = ~1,440 points, under egs.MAX_QUERY_COST.
# Archived epics are read too (pre-PR r4 finding 1): Linear leaves archived
# resources out of a paged answer unless includeArchived is true, and it
# archives completed issues, so an old completed epic whose branch remains
# (the historical backlog, § 1.3) would fall out of scope unread. The read
# only widens what is seen; scope_of's rule decides membership as before.
SCOPE_LABELS = ("epic-signed-off", "awaiting-epic-signoff")
SCOPE_PAGE = """query($team: String!, $labels: [String!], $after: String) {
  issues(first: 50, after: $after, includeArchived: true, filter: { team: { key: { eq: $team } },
         labels: { some: { name: { in: $labels } } }, state: { type: { neq: "canceled" } } }) {
    pageInfo { hasNextPage endCursor }
    nodes { identifier completedAt state { type } labels(first: 25, filter: { name: { in: $labels } }) { pageInfo { hasNextPage } nodes { name } } } } }"""


def scope_epics(team):
    """Every page of the workspace's scope candidates [{id, state, completed}];
    a page, node or cursor that does not read is exit 2 (never a short list)."""
    after, out, seen = None, [], set()
    for _ in range(200):
        d = egs.gql(SCOPE_PAGE, {"team": team, "labels": list(SCOPE_LABELS), "after": after})
        try:
            conn = d["issues"]
            more = conn["pageInfo"]["hasNextPage"]
            assert isinstance(more, bool) and isinstance(conn["nodes"], list)
            for n in conn["nodes"]:
                eid = lr.tracker_id(n["identifier"], "an epic's identifier")
                assert eid.split("-")[0] == team and n["state"]["type"] in lr.STATE_TYPES
                assert n["labels"]["pageInfo"]["hasNextPage"] is False and isinstance(n["labels"]["nodes"], list)
                names = {l["name"] for l in n["labels"]["nodes"]}
                assert names & set(SCOPE_LABELS), "an answer outside its own filter"
                done = n["completedAt"]
                assert done is None or lr.ts(done) is not None
                assert n["state"]["type"] != "completed" or done is not None
                out.append({"id": eid, "state": n["state"]["type"], "completed": done})
        except (KeyError, TypeError, AssertionError, ValueError):
            raise Exit(2, "reconcile-step: scope: an incomplete epic page on %s; refusing a partial list" % team)
        if not more:
            return out
        after = conn["pageInfo"].get("endCursor")
        if not after or after in seen:
            raise Exit(2, "reconcile-step: scope: an invalid epic cursor on %s" % team)
        seen.add(after)
    raise Exit(2, "reconcile-step: scope: runaway epic paging on %s" % team)


def scope(argv):
    if not argv or not TEAM.fullmatch(argv[0]):
        raise Exit(2, SCOPE_USAGE)
    team, o = argv[0], egs.flag_values(argv[1:], SCOPE_FLAGS, SCOPE_USAGE)
    if not all(k in o for k in ("--repo", "--env")) or not re.fullmatch(r"[A-Za-z0-9._-]+", o["--env"]):
        raise Exit(2, SCOPE_USAGE)
    if "--now" in o and lr.ts(o["--now"]) is None:
        raise Exit(2, "reconcile-step: --now <ISO time>")
    now = lr.ts(o["--now"]) if "--now" in o else datetime.now(timezone.utc)
    epics = scope_epics(team)
    # The branch read only where epics finish at merge; it fails closed too.
    branches = branch_presence(o["--repo"]) if o["--env"] == rs.NO_ENV else None
    try:
        ids = rs.scope_of({"now": now.isoformat(), "env": o["--env"], "epics": epics, "branches": branches})
    except ValueError as e:
        raise Exit(2, "reconcile-step: scope: %s" % e)
    return "".join(i + "\n" for i in ids)


def worktree_branches(repo):
    """The branch names git lists a worktree checked out on, by git's grammar
    (lane_records.worktree_list); exit 2 when the list does not read."""
    rc, out = egs.git(repo, "worktree", "list", "--porcelain", "-z", whole=True)
    try:
        assert rc == 0
        stanzas = lr.worktree_list(out)
    except (AssertionError, ValueError):
        raise Exit(2, "the worktree list does not read")
    return sorted(w["branch"][len("refs/heads/"):] for w in stanzas if w["branch"] and w["branch"].startswith("refs/heads/"))


def branch_presence(repo):
    """Every branch present: a local or origin ref (branch_names, after a
    prune), or a worktree checked out on it. Exit 2 when either read fails."""
    return set(branch_names(repo)) | set(worktree_branches(repo))


def main(argv):
    try:
        argv = lr.gate_args(argv)
        # KPR-1079 § 1.3: the janitor reads archived issues (Linear's
        # includeArchived) on every issue connection, its own and those of
        # each read it spawns (epic-tree.sh, tree-step.sh, watchdog-scan.sh,
        # dispatch-eligible.sh, epic_step_gather's children read), so an
        # archived tree reads whole. Set here, for this process alone: no
        # driver path sets it, and every driver read sends what it always sent.
        prior = os.environ.get(egs.ARCHIVED_ENV)
        os.environ[egs.ARCHIVED_ENV] = "1"
        try:
            return answer(argv)
        finally:
            if prior is None:
                del os.environ[egs.ARCHIVED_ENV]
            else:
                os.environ[egs.ARCHIVED_ENV] = prior
    except Exit as e:
        if e.msg:
            print(e.msg, file=sys.stderr)
        return e.code
    except Exception as e:  # noqa: BLE001
        print("reconcile-step: a failed read: %r" % (e,), file=sys.stderr)
        return 2


def answer(argv):
    """scope's or epic's answer, whole before any line prints (a failed read
    prints no line)."""
    if argv[:1] == ["scope"]:
        sys.stdout.write(scope(argv[1:]))
        return 0
    if argv[:1] != ["epic"]:
        raise Exit(2, USAGE)
    sys.stdout.write(epic(argv[1:]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
