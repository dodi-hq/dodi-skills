#!/usr/bin/env python3
"""KPR-801 § 1 — epic-pr's gather against real git (temporary repositories with
a bare origin): dirty tracked, dirty untracked, untracked only inside
`.keepur/`, a merge in progress, origin ahead of a clean HEAD (X5
fast-forward to fact.origin), a diverged HEAD (X5 stop), origin's main not in
HEAD (X6), unpushed fix commits (X12), a worktree on another branch (X0),
origin's main missing (exit 2), the --record-file placement (Adv 2), the
flat make-up read (a malformed record warns; a refused page exits 2), and a
root's facts from tree-step.sh root-pr. The tracker-facing readers are stubbed.
"""
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
from contextlib import redirect_stderr

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import epic_step_gather as g  # noqa: E402
import register_kind as rk  # noqa: E402

FAILS = []
COUNT = [0]
TMP = tempfile.mkdtemp(prefix="epic-pr-git-")
ENV = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t",
           GIT_COMMITTER_EMAIL="t@t", GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1")


def sh(cwd, *args):
    r = subprocess.run(["git", "-C", cwd] + list(args), capture_output=True, text=True, env=ENV)
    if r.returncode != 0 and args[0] not in ("merge",):
        raise SystemExit("git %s failed in %s: %s" % (" ".join(args), cwd, r.stderr))
    return r.stdout.strip()


def commit(cwd, name, text):
    with open(os.path.join(cwd, name), "w") as fh:
        fh.write(text)
    sh(cwd, "add", name)
    sh(cwd, "commit", "-q", "-m", name)
    return sh(cwd, "rev-parse", "HEAD")


def fresh(name):
    """A bare origin with main and epic/kpr-7, a seeding clone, and the epic
    worktree clone on epic/kpr-7 (with .gitignore ignoring *.log)."""
    root = os.path.join(TMP, name)
    origin, seed, wt = (os.path.join(root, x) for x in ("origin.git", "seed", "wt"))
    os.makedirs(root)
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", origin], check=True, env=ENV)
    subprocess.run(["git", "clone", "-q", origin, seed], check=True, env=ENV, capture_output=True)
    sh(seed, "checkout", "-q", "-b", "main")
    commit(seed, ".gitignore", "*.log\n")
    commit(seed, "a.txt", "a\n")
    sh(seed, "push", "-q", "origin", "main")
    sh(seed, "checkout", "-q", "-b", "epic/kpr-7")
    commit(seed, "b.txt", "b\n")
    sh(seed, "push", "-q", "origin", "epic/kpr-7")
    subprocess.run(["git", "clone", "-q", "-b", "epic/kpr-7", origin, wt], check=True, env=ENV, capture_output=True)
    return seed, wt


COHERENCE = ("clean\nfact.label=no\nfact.repository=o/r\nfact.branch=published\nfact.merged=1\n"
             "fact.unregistered=none\nfact.unresolved=none\n")
STATE = {}


def stub_script(name, *args, ok=(0,)):
    sub = args[0] if args else ""
    if name == "epic-tree.sh" and sub == "kind":
        return 0, STATE.get("kind", "flat-epic") + "\n"
    if name == "epic-tree.sh" and sub == "labels":
        return 0, "epic\nepic-signed-off\n"
    if name == "tree-step.sh" and sub == "coherence":
        return 0, COHERENCE
    if name == "successor.sh" and sub == "dormant":
        return STATE.get("dormant_ans") or (1, "active actor=%s readiness=none resumption=none\n" % args[1])
    if name == "tree-step.sh" and sub == "root-pr":
        STATE["root_pr_head"] = args[args.index("--head") + 1]
        return 0, STATE["root_pr"]
    raise AssertionError("unstubbed script %s %r" % (name, args))


MK = lambda keys: rk.epic_makeup_body("KPR-7", "a" * 40, keys, "review-executor: x · findings https://e.test/1")
OB = lambda i, k: {"id": "ob%d" % i, "createdAt": "2026-10-01T00:00:0%dZ" % i, "updatedAt": "x",
                   "body": "# Decision Register Entry\n\nKind: `FABLE_MAKEUP` · Gate: `spec-review` · Merge SHA: `%s`" % k}
REAL_COMMENT_NODES, REAL_RUN_BYTES, REAL_EPIC_PRS = g.comment_nodes, g.run_bytes, g.epic_prs
g.script = stub_script
g.read_children = lambda epic: ("started", [{"id": "KPR-8", "state": "completed", "labels": [], "relations": [],
                                             "comments": STATE.get("child_comments", [])}])
g.comment_nodes = lambda issue: STATE.get("epic_comments", [])
g.epic_prs = lambda repository, epic, main: STATE.setdefault("pr_reads", []).append(repository) or list(STATE.get("prs", []))
REAL_AUDITED = g.audited_repo
g.audited_repo = lambda repo: "github.com/o/r"  # the fixtures' origins are local paths (the binding's own cases below)


def ask(wt, *extra):
    """(exit, stdout, stderr) of epic-step.sh epic-pr KPR-7 in-process."""
    out, err = io.StringIO(), io.StringIO()
    saved = sys.stdout
    sys.stdout = out
    try:
        with redirect_stderr(err):
            rc = g.main(["epic-pr", "KPR-7", "--repo", wt, "--run", "r1"] + list(extra))
    finally:
        sys.stdout = saved
    return rc, out.getvalue(), err.getvalue()


def check(label, got, rc, step=None, has=()):
    COUNT[0] += 1
    grc, out, err = got
    first = out.split("\n", 1)[0]
    if grc != rc or (step and first != "step=" + step) or any(h not in out for h in has):
        FAILS.append("%s: exit %d %r (stderr %r), want exit %d step=%s %r" % (label, grc, out, err[-300:], rc, step, has))


def full(wt):
    h = sh(wt, "rev-parse", "HEAD")
    return ["--swept", h, "--reviewed", h, "--regressed", h]


try:
    seed, wt = fresh("clean")
    check("clean, origin = HEAD: docs-sync", ask(wt), 0, "docs-sync")
    check("all attested, no PR: open", ask(wt, *full(wt)), 0, "open")
    # dirty tracked / untracked / .keepur only / ignored
    with open(os.path.join(wt, "b.txt"), "a") as fh:
        fh.write("x\n")
    check("dirty tracked", ask(wt, *full(wt)), 0, "stop", ["reason=dirty"])
    sh(wt, "checkout", "-q", "--", "b.txt")
    with open(os.path.join(wt, "scratch.txt"), "w") as fh:
        fh.write("x\n")
    check("dirty untracked", ask(wt, *full(wt)), 0, "stop", ["reason=dirty"])
    os.remove(os.path.join(wt, "scratch.txt"))
    os.makedirs(os.path.join(wt, ".keepur"))
    with open(os.path.join(wt, ".keepur", "receipt.json"), "w") as fh:
        fh.write("{}")
    with open(os.path.join(wt, "debug.log"), "w") as fh:
        fh.write("x")
    check("untracked only inside .keepur/ and ignored files: not dirty", ask(wt, *full(wt)), 0, "open")
    # Adv 2: a record file inside the worktree is refused; under .keepur/ or outside it is not, and leaves X4 unanswered.
    check("--record-file inside the worktree", ask(wt, "--record-file", os.path.join(wt, "rec.md")), 2)
    check("--record-file under .keepur/", ask(wt, "--record-file", os.path.join(wt, ".keepur", "rec.md")), 0, "docs-sync")
    # Unpushed fix commits: X12.
    commit(wt, "fix.txt", "fix\n")
    check("unpushed fix commits: push", ask(wt, *full(wt)), 0, "push")
    check("an abbreviated attestation", ask(wt, "--reviewed", sh(wt, "rev-parse", "--short", "HEAD")), 2)
    # Origin ahead of a clean HEAD: fast-forward to exactly fact.origin.
    seed, wt = fresh("behind")
    tip = commit(seed, "c.txt", "c\n")
    sh(seed, "push", "-q", "origin", "epic/kpr-7")
    check("origin ahead: fast-forward", ask(wt), 0, "fast-forward", ["fact.origin=%s\n" % tip])
    # Diverged: its own commit while origin moved.
    commit(wt, "own.txt", "own\n")
    check("diverged", ask(wt), 0, "stop", ["reason=diverged"])
    # Origin's main not in HEAD: sync (before any --swept).
    seed, wt = fresh("sync")
    sh(seed, "checkout", "-q", "main")
    commit(seed, "m.txt", "m\n")
    sh(seed, "push", "-q", "origin", "main")
    check("origin's main not in HEAD: sync", ask(wt), 0, "sync")
    # A merge in progress (a conflicted sync).
    with open(os.path.join(wt, "m.txt"), "w") as fh:
        fh.write("other\n")
    sh(wt, "add", "m.txt")
    sh(wt, "commit", "-q", "-m", "conflict")
    sh(wt, "fetch", "-q", "origin")
    sh(wt, "merge", "-q", "origin/main")
    check("a merge in progress", ask(wt), 0, "stop", ["reason=dirty"])
    # Another branch: X0.
    seed, wt = fresh("other")
    sh(wt, "checkout", "-q", "-b", "other")
    check("a worktree on another branch", ask(wt), 1)
    # Origin's main missing.
    check("origin's main missing", ask(wt, "--main", "trunk"), 2)
    # The flat make-up read: an obligation on the child, consumed by a record;
    # a malformed record warns and consumes nothing; the X10 body is written.
    seed, wt = fresh("makeup")
    STATE["child_comments"] = [OB(1, "abc1234")]
    check("an open obligation on a child: makeup", ask(wt, *full(wt)), 0, "makeup",
          ["fact.makeup-open=spec-review@abc1234\n"])
    # An obligation on the epic itself, and a two-Kind entry still counted (D156).
    keep = STATE["child_comments"], STATE.get("epic_comments")
    STATE["child_comments"] = []
    STATE["epic_comments"] = [OB(2, "def5678")]
    check("an open obligation on the epic itself: makeup", ask(wt, *full(wt)), 0, "makeup",
          ["fact.makeup-open=spec-review@def5678\n"])
    STATE["epic_comments"] = []
    STATE["child_comments"] = [dict(OB(3, "9abcdef"), body=OB(3, "9abcdef")["body"].replace("Kind: `FABLE_MAKEUP`",
                                                                                         "Kind: `MODE` · Kind: `FABLE_MAKEUP`"))]
    check("a two-Kind entry on a child is still an obligation (D156)", ask(wt, *full(wt)), 0, "makeup",
          ["fact.makeup-open=spec-review@9abcdef\n"])
    STATE["child_comments"], restore = keep[0], keep[1]
    if restore is None:
        STATE.pop("epic_comments", None)
    else:
        STATE["epic_comments"] = restore
    rec = os.path.join(TMP, "rec.md")
    h = sh(wt, "rev-parse", "HEAD")
    got = ask(wt, *(full(wt) + ["--makeup-clean", h, "--makeup-keys", "spec-review@abc1234", "--makeup-evidence",
                                "review-executor: x · findings https://e.test/1", "--record-file", rec]))
    check("makeup-record writes the body", got, 0, "makeup-record")
    COUNT[0] += 1
    with open(rec) as fh:
        if rk.epic_makeup_consumed([{"id": "r", "body": fh.read()}], "KPR-7") != ["spec-review@abc1234"]:
            FAILS.append("the written body reads back as its Consumed: set")
    check("Adv 2: the record outside the worktree leaves X4 unanswered", ask(wt, *full(wt)), 0, "makeup")
    STATE["epic_comments"] = [{"id": "r1", "createdAt": "2026-10-02T00:00:00Z", "updatedAt": "x",
                               "body": MK(["spec-review@abc1234"])}]
    check("a posted record consumes it", ask(wt, *full(wt)), 0, "open", ["fact.makeup-open=none\n"])
    STATE["epic_comments"] = [{"id": "r1", "createdAt": "2026-10-02T00:00:00Z", "updatedAt": "x",
                               "body": MK(["spec-review@abc1234"]).replace("Epic: `KPR-7`", "Epic: `KPR-9`")}]
    got = ask(wt, *full(wt))
    check("a malformed record consumes nothing", got, 0, "makeup")
    COUNT[0] += 1
    if "warning: # Epic PR Make-up r1" not in got[2]:
        FAILS.append("a malformed record warns: %r" % got[2])
    # A page the gate refuses (a lone surrogate in any comment): exit 2, no warning path.
    g.comment_nodes = REAL_COMMENT_NODES
    page = (b'{"data":{"issue":{"comments":{"pageInfo":{"hasNextPage":false},"nodes":[{"id":"c1",'
            b'"createdAt":"2026-10-01T00:00:00Z","updatedAt":"x","body":"note \\udcff"}]}}}}')
    g.run_bytes = lambda cmd, cwd=None, env=None: (0, page, b"") if "linear_issue_comments_strict" in " ".join(cmd) \
        else REAL_RUN_BYTES(cmd, cwd, env)
    clean_page = page.replace(b" \\udcff", b"")
    pages = [clean_page]
    g.run_bytes = lambda cmd, cwd=None, env=None: (0, pages[0], b"") if "linear_issue_comments_strict" in " ".join(cmd) \
        else REAL_RUN_BYTES(cmd, cwd, env)
    check("the same page without the surrogate reads (the control)", ask(wt, *full(wt)), 0, "makeup")
    pages[0] = page
    got = ask(wt, *full(wt))
    check("a refused page: exit 2", got, 2)
    COUNT[0] += 1
    if "warning:" in got[2]:
        FAILS.append("a refused page has no warning path: %r" % got[2])
    # A root: the facts come from root-pr --head HEAD on every call.
    g.comment_nodes, g.run_bytes = (lambda issue: []), REAL_RUN_BYTES
    STATE.clear()
    STATE["kind"] = "root"
    seed, wt = fresh("root")
    rh = sh(wt, "rev-parse", "HEAD")

    def root_pr(first="refused", reasons=("makeup-open",), drop=(), **over):
        """root-pr's whole answer in its own order (tree-step.sh's header)."""
        facts = [("row", "20 root-epic-pr submit"), ("head", rh), ("root-head", rh), ("coherence-clean", "yes"),
                 ("makeup-open", "g@KPR-1"), ("delta-range", "%s..%s" % ("0" * 40, rh)),
                 ("landings", "KPR-20@%s" % ("5" * 40)), ("cancelled", "none"),
                 ("rootpr-ruled", "rootpr:%s=approve" % ("6" * 40))]
        facts = [(k, over.get(k.replace("-", "_"), v)) for k, v in facts if k not in drop]
        return "\n".join([first] + ["reason=" + r for r in reasons] + ["fact.%s=%s" % kv for kv in facts]) + "\n"
    STATE["root_pr"] = root_pr()
    check("root: makeup-open alone, the round owed", ask(wt, *full(wt)), 0, "makeup",
          ["fact.kind=root\n", "fact.landings=KPR-20@%s\n" % ("5" * 40), "fact.makeup-open=g@KPR-1\n",
           "fact.rootpr-ruled=rootpr:%s=approve\n" % ("6" * 40)])
    COUNT[0] += 1
    if STATE.get("root_pr_head") != rh:
        FAILS.append("root-pr is asked with --head HEAD")
    COUNT[0] += 1
    if STATE.get("pr_reads", [None])[-1] != "github.com/o/r":
        FAILS.append("the root's epic PRs are read on the audited HOST/OWNER/NAME: %r" % STATE.get("pr_reads"))
    STATE["root_pr"] = root_pr("ready", (), makeup_open="none", rootpr_ruled="none")
    check("root: ready, all attested: open, ruled none", ask(wt, *full(wt)), 0, "open",
          ["fact.rootpr-ruled=none\n", "fact.range=%s..%s\n" % ("0" * 40, rh)])
    # Pre-PR r2 finding 2: the ruled holds are read by epic-tree.sh outcome
    # (the owning grammar): a redirect scope holding `;` reads and passes
    # through whole; a rootpr: outcome outside its set (reject) does not.
    ruled2 = "rootpr:%s=approve; rootpr:%s=redirect:KPR-21;KPR-22" % ("6" * 40, "7" * 40)
    STATE["root_pr"] = root_pr("ready", (), makeup_open="none", rootpr_ruled=ruled2)
    check("root: a redirect scope holding `;` reads (epic-tree.sh's grammar)", ask(wt, *full(wt)), 0, "open",
          ["fact.rootpr-ruled=%s\n" % ruled2])
    STATE["root_pr"] = root_pr("ready", (), makeup_open="none", rootpr_ruled="rootpr:%s=redirect:a; b" % ("6" * 40))
    check("root: a redirect scope holding `; ` reads whole", ask(wt, *full(wt)), 0, "open",
          ["fact.rootpr-ruled=rootpr:%s=redirect:a; b\n" % ("6" * 40)])
    for label, ruled in (("a rootpr: reject (no reject route)", "rootpr:%s=reject" % ("6" * 40)),
                         ("a blank redirect scope", "rootpr:%s=redirect: " % ("6" * 40)),
                         ("a key of another type", "sync:%s=approve" % ("6" * 40))):
        STATE["root_pr"] = root_pr("ready", (), makeup_open="none", rootpr_ruled=ruled)
        check("root-pr ruled %s: exit 2" % label, ask(wt, *full(wt)), 2)
    STATE["root_pr"] = root_pr(reasons=("head-not-on-root",), makeup_open="none")
    check("root: a terminal refusal", ask(wt), 0, "stop", ["reason=head-not-on-root\n", "fact.terminal=yes\n"])
    STATE["root_pr"] = "refused\nreason=shape:a torn tree\n"
    check("root: a shape refusal (root-pr prints no facts) stops", ask(wt), 0, "stop", ["reason=shape:a torn tree\n"])
    # Pre-PR r1 finding 1: root-pr's answer is read whole; a missing or
    # garbled fact is a failed read (exit 2), never an empty make-up set.
    for label, ans in (("ready alone", "ready\n"),
                       ("no fact.makeup-open", root_pr("ready", (), drop=("makeup-open",))),
                       ("no fact.rootpr-ruled", root_pr("ready", (), makeup_open="none", drop=("rootpr-ruled",))),
                       ("no fact.delta-range", root_pr("ready", (), makeup_open="none", drop=("delta-range",))),
                       ("a range of another head", root_pr("ready", (), makeup_open="none",
                                                           delta_range="%s..%s" % ("0" * 40, "7" * 40))),
                       ("fact.head not HEAD", root_pr("ready", (), makeup_open="none", head="7" * 40)),
                       ("makeup-open set with no reason", root_pr("ready", ())),
                       ("a reason with makeup-open none", root_pr(makeup_open="none")),
                       ("a make-up key outside the grammar", root_pr(makeup_open="g@")),
                       ("a ready answer with no landing range", root_pr("ready", (), makeup_open="none",
                                                                        delta_range="-..%s" % rh)),
                       ("a garbled ruled hold", root_pr("ready", (), makeup_open="none", rootpr_ruled="approve")),
                       ("refused with no reason", root_pr("refused", (), makeup_open="none")),
                       # Pre-PR r4 self-audit: fact.row by its `<row> <action> <step>` shape.
                       ("a garbled fact.row", root_pr("ready", (), makeup_open="none", row="soon")),
                       ("a landing SHA outside the width", root_pr("ready", (), makeup_open="none",
                                                                  landings="KPR-20@" + "5" * 6))):
        STATE["root_pr"] = ans
        check("root-pr %s: exit 2" % label, ask(wt, *full(wt)), 2)
    # Pre-PR r4 self-audit: successor.sh dormant's line by its header, both
    # times `<createdAt|none>`: a readiness that does not read is exit 2.
    T = "2026-10-01T00:00:00Z"
    for label, ans, want in (("dormant, readiness a time", (0, "dormant actor=KPR-7 readiness=%s resumption=none\n" % T),
                              (True, None)),
                             ("active, both times", (1, "active actor=KPR-7 readiness=%s resumption=%s\n" % (T, T)),
                              (False, T)),
                             ("a readiness that is no time", (0, "dormant actor=KPR-7 readiness=soon resumption=none\n"),
                              2),
                             ("a resumption that is no time", (1, "active actor=KPR-7 readiness=%s resumption=x\n" % T),
                              2),
                             ("the word against the exit", (1, "dormant actor=KPR-7 readiness=none resumption=none\n"),
                              2),
                             # KPR-801 final r1: the framing exactly, never stripped.
                             ("a trailing space before the LF", (0, "dormant actor=KPR-7 readiness=%s resumption=none \n" % T),
                              2),
                             ("a leading blank line", (0, "\ndormant actor=KPR-7 readiness=%s resumption=none\n" % T), 2),
                             ("no final LF", (0, "dormant actor=KPR-7 readiness=%s resumption=none" % T), 2),
                             ("two final LFs", (1, "active actor=KPR-7 readiness=none resumption=none\n\n"), 2),
                             ("an exact dormant line", (0, "dormant actor=KPR-7 readiness=%s resumption=none\n" % T),
                              (True, None)),
                             ("an exact active line", (1, "active actor=KPR-7 readiness=none resumption=none\n"),
                              (False, None))):
        STATE["dormant_ans"] = ans
        COUNT[0] += 1
        try:
            got = g.dormancy("KPR-7")
        except g.Exit as e:
            got = e.code
        if got != want:
            FAILS.append("dormancy %s: got %r want %r" % (label, got, want))
    STATE.pop("dormant_ans")
    STATE["kind"] = "sub-epic"
    check("a sub-epic: exit 1", ask(wt), 1)
    # Pre-PR r1 finding 5: the binding is tree-step.sh's own (HOST/OWNER/NAME
    # from origin), and the list read names it, so GH_HOST never redirects it.
    co = os.path.join(TMP, "bind")
    subprocess.run(["git", "init", "-q", co], check=True, env=ENV)
    sh(co, "remote", "add", "origin", "https://Enterprise.example/o/r.git")
    COUNT[0] += 1
    if REAL_AUDITED(co) != "enterprise.example/o/r":
        FAILS.append("the audited binding reads an enterprise origin: %r" % REAL_AUDITED(co))
    nob = os.path.join(TMP, "nobind")
    subprocess.run(["git", "init", "-q", nob], check=True, env=ENV)
    COUNT[0] += 1
    try:
        REAL_AUDITED(nob)
        FAILS.append("a checkout with no GitHub origin binds")
    except g.Exit as e:
        if e.code != 2:
            FAILS.append("no origin: exit %d" % e.code)
    g.audited_repo = REAL_AUDITED
    COUNT[0] += 1
    try:
        g.bound_repository(co, "other/name")
        FAILS.append("an origin of another repository than the audited one binds")
    except g.Exit as e:
        if e.code != 2:
            FAILS.append("another repository: exit %d" % e.code)
    seen = []
    row = {"url": "https://enterprise.example/o/r/pull/3", "state": "OPEN", "headRefName": "epic/kpr-7",
           "baseRefName": "main", "headRefOid": "a" * 40, "createdAt": "2026-10-01T00:00:00Z", "closedAt": None,
           "mergeable": "MERGEABLE"}
    g.run_bytes = lambda cmd, cwd=None, env=None: (seen.append((cmd, env)) or (0, json.dumps(seen_rows[0]).encode(), b""))
    seen_rows = [[row]]
    os.environ["GH_HOST"] = "other.example"
    try:
        got = REAL_EPIC_PRS("enterprise.example/o/r", "KPR-7", "main")
    finally:
        os.environ.pop("GH_HOST", None)
    COUNT[0] += 1
    if [p["url"] for p in got] != [row["url"]] or seen[0][0][seen[0][0].index("--repo") + 1] != "enterprise.example/o/r":
        FAILS.append("the epic PR read names HOST/OWNER/NAME: %r" % (seen,))
    seen_rows[0] = [dict(row, url="https://other.example/o/r/pull/3")]
    COUNT[0] += 1
    try:
        REAL_EPIC_PRS("enterprise.example/o/r", "KPR-7", "main")
        FAILS.append("a PR of another host is read as the epic's")
    except g.Exit as e:
        if e.code != 2:
            FAILS.append("another host's PR: exit %d" % e.code)
    # Pre-PR r2 finding 3: mergeability is required and read by gh's answers;
    # UNKNOWN (still computing) is one of them, never a failure.
    for m in ("CONFLICTING", "UNKNOWN"):
        seen_rows[0] = [dict(row, mergeable=m)]
        COUNT[0] += 1
        if [p["mergeable"] for p in REAL_EPIC_PRS("enterprise.example/o/r", "KPR-7", "main")] != [m]:
            FAILS.append("mergeable %s reads as itself" % m)
    for label, bad in (("missing", None), ("null", "null"), ("lowercase", "conflicting"), ("blank", "")):
        r = dict(row)
        if bad is None:
            del r["mergeable"]
        else:
            r["mergeable"] = None if bad == "null" else bad
        seen_rows[0] = [r]
        COUNT[0] += 1
        try:
            REAL_EPIC_PRS("enterprise.example/o/r", "KPR-7", "main")
            FAILS.append("a %s mergeable reads as an epic PR" % label)
        except g.Exit as e:
            if e.code != 2:
                FAILS.append("a %s mergeable: exit %d" % (label, e.code))
    g.run_bytes = REAL_RUN_BYTES
finally:
    shutil.rmtree(TMP, ignore_errors=True)

if FAILS:
    print("\n".join("FAIL " + x for x in FAILS))
    sys.exit(1)
print("PASS test-epic-step-epic-pr-git (%d cases)" % COUNT[0])
