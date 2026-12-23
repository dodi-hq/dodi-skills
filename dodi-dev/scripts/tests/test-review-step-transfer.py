#!/usr/bin/env python3
"""KPR-800 § 3 — review-step.sh transfer: the post-merge transfer proof.

Every row T0-T9 over real git, with a squash fixture (one parent) and a
merge-commit fixture; the identity sources (a PR into another branch and a
PR not verified as merged each exit 1; a # Child PR Ready naming another
branch than the PR's head ref leaves no locator); a receipt that passes the
read gate with identity and passing verdicts but no executor or verification
answers audit reason=not-approved; a manual-exception receipt with and
without --manual; the manual publication (the template's entry keeping the
receipt's executor record answers entry=ok, the same entry rewritten to a
Frontier executor entry=mismatch field=executor); the entry checked against
the real tree-step.sh read-entry over the template's verdict shape.
The tracker-facing owning scripts, gh and verify-merge.sh are stubbed.
"""
import copy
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
import child_coverage as cov  # noqa: E402

FAILS, COUNT = [], [0]
for k, v in (("GIT_CONFIG_GLOBAL", os.devnull), ("GIT_CONFIG_NOSYSTEM", "1"), ("GIT_AUTHOR_NAME", "t"),
             ("GIT_AUTHOR_EMAIL", "t@e"), ("GIT_COMMITTER_NAME", "t"), ("GIT_COMMITTER_EMAIL", "t@e")):
    os.environ[k] = v


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def git(*a, cwd=None):
    r = subprocess.run(["git"] + list(a), cwd=cwd, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("git %s: %s" % (" ".join(a), r.stderr))
    return r.stdout.strip()


T = os.path.realpath(tempfile.mkdtemp())
ORIGIN, REPO, WT = os.path.join(T, "origin.git"), os.path.join(T, "repo"), os.path.join(T, "wt")
CHILD, CTX, PR = "mokie/kpr-2", "a" * 64, "https://github.com/keepur/fixture/pull/7"
git("init", "-q", "--bare", "-b", "main", ORIGIN)
git("clone", "-q", ORIGIN, REPO)
git("checkout", "-q", "-b", "epic/kpr-1", cwd=REPO)
git("commit", "-q", "--allow-empty", "-m", "epic", cwd=REPO)
git("push", "-q", "origin", "epic/kpr-1", cwd=REPO)
E0 = git("rev-parse", "HEAD", cwd=REPO)
git("worktree", "add", "-q", "-b", CHILD, WT, E0, cwd=REPO)
with open(os.path.join(WT, "a.txt"), "w") as fh:
    fh.write("child\n")
git("add", "a.txt", cwd=WT)
git("commit", "-q", "-m", "child", cwd=WT)
git("push", "-q", "origin", CHILD, cwd=WT)
C = git("rev-parse", "HEAD", cwd=WT)
CT = git("rev-parse", C + "^{tree}", cwd=REPO)
# The merged results: a squash (one parent, the child's tree), a merge commit, a squash over a moved
# epic (another first parent), and a squash whose tree is not the child's.
git("commit", "-q", "--allow-empty", "-m", "epic moved", cwd=REPO)
E1 = git("rev-parse", "HEAD", cwd=REPO)
SQUASH = git("commit-tree", CT, "-p", E0, "-m", "squash", cwd=REPO)
MERGE = git("commit-tree", CT, "-p", E0, "-p", C, "-m", "merge", cwd=REPO)
MOVED = git("commit-tree", CT, "-p", E1, "-m", "squash over a moved epic", cwd=REPO)
OTHER_TREE = git("commit-tree", git("rev-parse", E0 + "^{tree}", cwd=REPO), "-p", E0, "-m", "squash, wrong tree", cwd=REPO)

IDENT = {"repo": "keepur/fixture", "child_ref": CHILD, "child_head": C, "epic_ref": "epic/kpr-1", "epic_head": E0,
         "context_sha256": CTX}
RECEIPT = {"schema": 1, "identity": IDENT, "correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []},
           "executor": {"tier": "Frontier", "policy": "hard", "qualified": True, "model": "opus", "effort": "xhigh",
                        "evidence": "e"},
           "verification": {"head": C, "status": "passed", "local_ci_head": C, "evidence": "v"}}
MANUAL = copy.deepcopy(RECEIPT)
MANUAL["executor"] = {"tier": "Capable", "policy": "operator-choice", "qualified": False, "model": "opus", "effort": "high",
                      "evidence": "e"}
MANUAL["operator_choice"] = {"kind": "manual-lane-session", "identity": IDENT, "executor": "opus@high",
                             "direction_ref": "d", "frontier_exhaustion_ref": "x"}
LINE = "review-executor: child-pr/2 runtime=claude-code pool=claude model=opus effort=xhigh source=dispatch"

S = {"epic_of": "KPR-1", "base": "epic/kpr-1", "verify": (0, SQUASH), "ready_branch": CHILD, "ready": True}
# tree-step.sh coherence --merge's own lines, in its print order (pre-PR r4: read whole, as printed).
AUDIT = ("refused\nreason=unarmed\nfact.audit=clean\nfact.pr=" + PR + "\nfact.base=epic/kpr-1\n"
         "fact.repository=keepur/fixture\nfact.branch=published\nfact.label=yes\nfact.unregistered=%s\n"
         "fact.unresolved=none\nfact.merged=1\n")


def script(name, *args, ok=(0,)):
    key = (name,) + args
    if key == ("epic-tree.sh", "epic-of", "KPR-2"):
        return 0, S["epic_of"] + "\n"
    if key[:2] == ("tree-step.sh", "coherence"):
        if S.get("audit") is not None:  # pre-PR r3: a torn or garbled merge-gate answer
            return 1, S["audit"]
        if S["base"] != "epic/kpr-1":
            return 1, AUDIT.replace("reason=unarmed", "reason=target-mismatch").replace(
                "fact.base=epic/kpr-1", "fact.base=" + S["base"]) % "none"
        return 1, AUDIT % "none"
    raise AssertionError("unexpected owning-script call %r" % (key,))


def read_entry(path):
    if S.get("between") == "remove":  # the entry removed after the gated read
        os.remove(path)
    elif S.get("between") == "rewrite":  # the entry rewritten after the gated read
        with open(path, "w") as fh:
            fh.write("# Lane Checkpoint\n\nnot a register entry\n")
    elif S.get("between") == "transient":  # the reader's own I/O failure, the bytes unchanged
        return 2, "", "tree-step: cannot read %s: [Errno 5] Input/output error\n" % path
    elif S.get("between") == "crash":  # the reader's unexpected-shape exit 2, the bytes unchanged
        return 2, "", "tree-step: unreadable answer (KeyError: 'verdict')\n"
    elif S.get("between") == "noise":  # the mismatch's stderr with stdout beside it: not its answer
        return 2, "kind=verdict\n", rsg.NOT_AN_ENTRY % path
    elif S.get("between") is not None and S["between"].startswith("torn:"):  # pre-PR r3: exit 0, a torn answer
        return 0, S["between"][len("torn:"):], ""
    return rsg.read_entry(path)  # the real register reader


def run(cmd, cwd=None, env=None):
    if cmd[:2] == ["bash", os.path.join(rsg.HERE, "verify-merge.sh")]:
        rc, sha = S["verify"]
        # The script's own exit-1 line (verify-merge.sh), or the case's (pre-PR r3).
        err = S.get("verify_err")
        if err is None:
            err = ("verify-merge: PR %s state=OPEN mergeCommit=none \u2014 NOT verified\n" % PR if rc == 1
                   else "verify-merge: gh pr view %s failed \u2014 NOT verified (error)\n" % PR)
        return rc, (sha + "\n") if rc == 0 else "", "" if rc == 0 else err
    if S.get("check_fault") and cmd[1:2] == [os.path.join(rsg.HERE, "child-review-gate.py")]:
        # pre-PR r3: the helper's own failed read (its OSError, printed and exit 2 as a refusal is)
        return 2, "", "child-review gate: [Errno 5] Input/output error: %r\n" % cmd[3]
    return esg.run(cmd, cwd=cwd, env=env)


def run_bytes(cmd, cwd=None, env=None):
    if cmd[:2] == ["bash", "-c"] and S.get("commit_cut"):  # lib-git-refs.sh commit_of_hex, its LF lost
        rc, out, err = esg.run_bytes(cmd, cwd=cwd, env=env)
        return rc, out[:-1], err
    if cmd[:3] == ["gh", "pr", "view"]:
        return 0, json.dumps({"state": "MERGED", "headRefName": CHILD, "headRefOid": C,
                              "baseRefName": S.get("gh_base", S["base"]), "number": 7}).encode(), ""
    return esg.run_bytes(cmd, cwd=cwd, env=env)


def comments(ticket):
    if not S["ready"]:
        return []
    body = ("# Child PR Ready\n\nTicket: `KPR-2`\n\n- Child branch: `%s`\n\n- Coverage record: `.keepur/review.json`\n"
            % S["ready_branch"])
    return [{"body": body, "createdAt": "2026-10-12T00:00:00Z", "updatedAt": "2026-10-12T00:00:00Z"}]


def readers():
    rd = rsg.Readers("review-step: transfer")
    rd.script, rd.run, rd.run_bytes, rd.comment_nodes, rd.read_entry = script, run, run_bytes, comments, read_entry
    return rd


def put(rec=None, raw=None):
    os.makedirs(os.path.join(WT, ".keepur"), exist_ok=True)
    with open(os.path.join(WT, ".keepur", "review.json"), "wb") as fh:
        fh.write(raw if raw is not None else json.dumps(rec).encode())


def entry(merge=None, verdict="ALIGNED", line=LINE, child_head=C, drop=()):
    body = ("# Decision Register Entry\n\nChild: `KPR-2` · Merge SHA: `%s`\n\n## Session\n\n- Run id: `srid-1`\n"
            "- Review executor for a coherence verdict: `%s`\n\n## Verdict\n\n%s\n\n## Decisions Recorded\n\n"
            "- Reviewed child head `%s` over epic head `%s`, context `%s`.\n\n## Affected Children\n\n- none\n\n"
            "## Supersedes\n\n- none\n\n## Canon Summary\n\nUpdated: no\n"
            % (merge or S["verify"][1], line, verdict, child_head, E0, CTX))
    for d in drop:
        body = body.replace(d, "")
    p = os.path.join(T, "entry.md")
    with open(p, "w") as fh:
        fh.write(body)
    return p


def ask(*extra):
    try:
        out = rsg.transfer(["KPR-2", "--repo", REPO, "--pr", PR] + list(extra), readers())
        return 0, dict(l.split("=", 1) for l in out.splitlines())
    except rsg.Exit as e:
        return e.code, e.msg


def _code(fn):
    try:
        fn()
        return 0
    except rsg.Exit as e:
        return e.code


def proven(a):
    return a[1].get("transfer") if a[0] == 0 else "exit %d" % a[0]


try:
    put(RECEIPT)
    # T7: the squash fixture and the merge-commit fixture.
    for label, sha in (("squash", SQUASH), ("merge commit", MERGE)):
        S["verify"] = (0, sha)
        code, a = ask()
        check("T7 %s: proven" % label, (code, a.get("transfer") if code == 0 else a), (0, "proven"))
        check("T7 %s: the facts the entry copies" % label,
              [a.get(k) for k in ("fact.merge-sha", "fact.verdict", "fact.child-head", "fact.epic-head", "fact.context",
                                  "fact.receipt", "fact.executor-model", "fact.executor-effort", "fact.executor-tier",
                                  "fact.executor-policy", "fact.executor-qualified")],
              [sha, "ALIGNED", C, E0, CTX, ".keepur/review.json", "opus", "xhigh", "Frontier", "hard", "yes"])
        code, a = ask("--entry", entry())
        check("T9 %s: entry=ok" % label, (code, a.get("transfer"), a.get("entry")) if code == 0 else a,
              (0, "proven", "ok"))
    S["verify"] = (0, SQUASH[:12])
    check("T7: an abbreviated merge SHA is resolved to its full id", ask()[1].get("fact.merge-sha"), SQUASH)
    S["verify"] = (0, SQUASH)
    # T5, T6.
    S["verify"] = (0, MOVED)
    check("T5: a squash whose epic moved under it: audit parent", ask()[1], {"transfer": "audit", "reason": "parent"})
    S["verify"] = (0, OTHER_TREE)
    check("T6: the merge's tree is not the child head's: audit tree", ask()[1], {"transfer": "audit", "reason": "tree"})
    S["verify"] = (0, SQUASH)
    # T1 and the identity sources.
    S["verify"] = (1, None)
    check("T1: a PR not verified as merged: exit 1", ask()[0], 1)
    S["verify"] = (2, None)
    check("T0: verify-merge.sh's error: exit 2", ask()[0], 2)
    S["verify"] = (0, SQUASH)
    S["base"] = "main"
    check("T1: a PR into another branch: exit 1", ask()[0], 1)
    S["base"] = "epic/kpr-1"
    S["epic_of"] = "KPR-9"
    check("T1: the ticket not under the --repo worktree's epic: exit 1", ask()[0], 1)
    S["epic_of"] = "KPR-1"
    # T2.
    S["ready_branch"] = "mokie/kpr-3"
    check("T2: a # Child PR Ready naming another branch leaves no locator",
          ask()[1], {"transfer": "audit", "reason": "no-receipt"})
    S["ready_branch"], S["ready"] = CHILD, False
    check("T2: no # Child PR Ready", ask()[1], {"transfer": "audit", "reason": "no-receipt"})
    S["ready"] = True
    put(raw=b'{"schema": 1, "identity": "\\udcff"}')
    check("T2: a receipt the read gate refuses", ask()[1], {"transfer": "audit", "reason": "receipt-unreadable"})
    os.unlink(os.path.join(WT, ".keepur", "review.json"))
    check("T2: no file at the locator", ask()[1], {"transfer": "audit", "reason": "no-receipt"})
    # T3.
    put(dict(RECEIPT, identity=dict(IDENT, child_ref="mokie/kpr-3")))
    check("T3: another child ref: audit wrong-target", ask()[1], {"transfer": "audit", "reason": "wrong-target"})
    put(dict(RECEIPT, identity=dict(IDENT, repo="keepur/other")))
    check("T3: another repo: audit wrong-target", ask()[1], {"transfer": "audit", "reason": "wrong-target"})
    # T4: admission is the self-check.
    bare = {k: v for k, v in RECEIPT.items() if k not in ("executor", "verification")}
    put(bare)
    check("T4: identity and verdicts but no executor or verification: not-approved",
          ask()[1], {"transfer": "audit", "reason": "not-approved"})
    put(dict(RECEIPT, identity={"repo": "keepur/fixture"}))
    check("T4: an incomplete identity: not-approved", ask()[1], {"transfer": "audit", "reason": "not-approved"})
    put(dict(RECEIPT, coherence={"verdict": "ALIGNED", "flags": ["gate1"]}))
    check("T4: a flagged receipt: not-approved", ask()[1], {"transfer": "audit", "reason": "not-approved"})
    # The manual exception: proves only under --manual, its entry keeping the Capable operator-choice record.
    put(MANUAL)
    check("manual exception without --manual: not-approved", ask()[1], {"transfer": "audit", "reason": "not-approved"})
    code, a = ask("--manual")
    check("manual exception under --manual: proven, the Capable operator-choice record",
          (proven((code, a)), a.get("fact.executor-tier"), a.get("fact.executor-policy"), a.get("fact.executor-qualified")),
          ("proven", "Capable", "operator-choice", "no"))
    manual_line = "review-executor: child-pr/2 runtime=claude-code pool=claude model=opus effort=high source=dispatch"
    code, a = ask("--manual", "--entry", entry(line=manual_line))
    check("the manual publication: the template entry keeping the executor record: entry=ok",
          (code, a.get("entry") if code == 0 else a), (0, "ok"))
    frontier = "review-executor: child-pr/2 runtime=claude-code pool=claude model=fable effort=xhigh source=dispatch"
    check("the manual publication restated as Frontier: entry=mismatch field=executor",
          ask("--manual", "--entry", entry(line=frontier)), (1, "entry=mismatch field=executor"))
    # T8: the composed entry, against the real register reader.
    put(RECEIPT)
    for label, kw, field in (("a short merge SHA", {"merge": SQUASH[:12]}, "merge"),
                             ("another verdict", {"verdict": "MATERIAL_DRIFT"}, "verdict"),
                             ("a flagged verdict", {"verdict": "ALIGNED + GATE1_AMENDMENT"}, "flag"),
                             ("a verdict the reader cannot read", {"verdict": "pending the review"}, "kind"),
                             ("no child head", {"child_head": "0" * 40}, "child-head"),
                             ("no context hash", {"drop": ("context `%s`" % CTX,)}, "context"),
                             ("another model", {"line": LINE.replace("model=opus", "model=sonnet")}, "executor"),
                             ("no executor line", {"drop": (LINE,)}, "executor")):
        check("T8: %s: entry=mismatch field=%s" % (label, field), ask("--entry", entry(**kw)),
              (1, "entry=mismatch field=%s" % field))
    other = os.path.join(T, "not-an-entry.md")
    with open(other, "w") as fh:
        fh.write("# Lane Checkpoint\n\nnot a register entry\n")
    check("T8: a file the register reader does not read as an entry", ask("--entry", other),
          (1, "entry=mismatch field=kind"))
    # An entry removed or rewritten after its gated read is a failed read (exit 2), never field=kind; so is
    # any reader exit 2 that is not its kind-mismatch answer, over unchanged bytes (pre-PR r2).
    for between, label in (("remove", "removed after its gated read"), ("rewrite", "rewritten after its gated read"),
                           ("transient", "a transient reader I/O failure, the bytes unchanged"),
                           ("crash", "the reader's unexpected-shape exit 2, the bytes unchanged"),
                           ("noise", "the mismatch's stderr beside a stdout answer")):
        S["between"] = between
        got = ask("--entry", entry())
        S["between"] = None
        check("T8: %s: exit 2, never field=kind" % label, got[0], 2)
    # --- KPR-800 pre-PR r3: a failed or partial read is exit 2, never an answer --------------------
    put(RECEIPT)
    S["verify"] = (0, SQUASH)
    # Issue 1: the self-check's failed read (the helper's OSError, exit 2 like its refusal) is exit 2, never
    # audit not-approved; a refusal it really prints still admits nothing (not-approved).
    S["check_fault"] = True
    check("r3: the self-check's I/O failure: exit 2, never not-approved", ask()[0], 2)
    S["check_fault"] = False
    put(dict(RECEIPT, coherence={"verdict": [], "flags": []}))  # the real helper's TypeError: a refusal
    check("r3: a list as coherence.verdict (the helper's unhashable refusal): not-approved", ask()[1],
          {"transfer": "audit", "reason": "not-approved"})
    put(RECEIPT)
    # verify-merge.sh's exit 1 is "not merged" only by its own line.
    S["verify"] = (1, None)
    S["verify_err"] = "verify-merge: merge commit abc1234 not reachable on origin/epic/kpr-1 \u2014 NOT verified\n"
    check("r3: verify-merge.sh's not-reachable line: exit 1 (T1)", ask()[0], 1)
    for label, err in (("no line (bash's own set -e exit 1)", ""),
                       ("another last line", "verify-merge: PR x state=OPEN mergeCommit=none \u2014 NOT verified\n"
                                             "lib-git-refs.sh: line 3: oops\n"),
                       ("an unterminated line", "verify-merge: PR x state=OPEN mergeCommit=none \u2014 NOT verified")):
        S["verify_err"] = err
        check("r3: verify-merge.sh exit 1 with %s: exit 2" % label, ask()[0], 2)
    S["verify"], S["verify_err"] = (0, SQUASH), None
    # The merge gate's answer is validated whole before a target-mismatch is relayed (exit 1 only over a whole answer).
    torn = "refused\nreason=target-mismatch\n"
    S["audit"] = torn
    check("r3: a torn merge-gate answer naming target-mismatch: exit 2, never exit 1", ask()[0], 2)
    for label, audit in (("an unknown reason", AUDIT.replace("reason=unarmed", "reason=not-armed") % "none"),
                         ("a repeated reason", (AUDIT % "none").replace("reason=unarmed\n", "reason=unarmed\n" * 2)),
                         ("armed beside a reason", (AUDIT % "none").replace("refused\n", "armed\n", 1)),
                         ("refused with no reason", (AUDIT % "none").replace("reason=unarmed\n", ""))):
        S["audit"] = audit
        check("r3: a merge-gate answer with %s: exit 2" % label, ask()[0], 2)
    S["audit"] = AUDIT.replace("reason=unarmed", "reason=target-mismatch") % "none"
    check("r3: a whole target-mismatch answer: exit 1 (T1)", ask()[0], 1)
    # merge's own order (merge_legacy, byte-identical): the torn answer's target-mismatch is still relayed.
    try:
        cov.bind_pr(readers(), "KPR-1", "epic/kpr-1", REPO, PR, "7", "epic-step: merge", merge_legacy=False)
        got = 0
    except rsg.Exit as e:
        got = e.code
    S["audit"] = torn
    try:
        cov.bind_pr(readers(), "KPR-1", "epic/kpr-1", REPO, PR, "7", "epic-step: merge", merge_legacy=True)
        legacy = 0
    except rsg.Exit as e:
        legacy = e.code
    check("r3: merge_legacy keeps KPR-797's order (whole: 1; torn: 1)", (got, legacy), (1, 1))
    S["audit"] = None
    # A stat failure at the receipt path is a failed read, never "no receipt" (merge_legacy: isfile's rule).
    os.chmod(os.path.join(WT, ".keepur"), 0)
    try:
        code = ask()[0]
        legacy = cov.contained(WT, ".keepur/review.json", merge_legacy=True)
    finally:
        os.chmod(os.path.join(WT, ".keepur"), 0o755)
    check("r3: an unreadable receipt directory: exit 2, never audit no-receipt", code, 2)
    check("r3: merge_legacy reads the same path as no receipt (KPR-797's rule)", legacy, None)
    # Issue 3: read-entry's exit-0 answer is read whole, by its shape; partial output is exit 2.
    V = "kind=verdict\nverdict=ALIGNED\nflagged=no\nchild=KPR-2\nmerge=%s\ntranscript=-\n" % SQUASH
    for label, out in (("kind=verdict alone (the reviewer's torn answer)", "kind=verdict\n"),
                       ("the transcript line cut", V[:V.index("transcript=")]),
                       ("no final line feed", V[:-1]),
                       ("a repeated line", V + "transcript=-\n"),
                       ("lines out of order", V.replace("verdict=ALIGNED\nflagged=no", "flagged=no\nverdict=ALIGNED")),
                       ("a verdict outside the register's words", V.replace("ALIGNED", "aligned")),
                       ("flagged neither yes nor no", V.replace("flagged=no", "flagged=")),
                       ("an empty merge", V.replace("merge=%s" % SQUASH, "merge=")),
                       ("non-verdict with more", "kind=non-verdict\nverdict=ALIGNED\n"),
                       ("empty", "")):
        S["between"] = "torn:" + out
        got = ask("--entry", entry())
        S["between"] = None
        check("r3: read-entry exit 0, %s: exit 2, never a mismatch" % label, got[0], 2)
    S["between"] = "torn:" + V
    got = ask("--entry", entry())
    S["between"] = "torn:" + V.replace("transcript=-", "transcript=")  # an empty transcript value is the reader's form
    got_empty = ask("--entry", entry())
    S["between"] = "torn:kind=non-verdict\n"
    got_nv = ask("--entry", entry())
    S["between"] = None
    check("r3: read-entry's whole verdict answer: entry=ok", got[1].get("entry") if got[0] == 0 else got, "ok")
    check("r3: an empty transcript= value reads", got_empty[1].get("entry") if got_empty[0] == 0 else got_empty, "ok")
    check("r3: a whole non-verdict answer: entry=mismatch field=kind", got_nv, (1, "entry=mismatch field=kind"))
    # --- KPR-800 pre-PR r4 ---------------------------------------------------------------------------
    # Issue 4: verify-merge.sh's exit-1 line is "not merged" only when every field it embeds is in the form the
    # script emits: the PR as asked, its state vocabulary, mergeCommit none or 7-40 hex, the target as asked.
    S["verify"] = (1, None)
    for label, err in (("state=OPN", "verify-merge: PR %s state=OPN mergeCommit=none \u2014 NOT verified\n" % PR),
                       ("an empty state", "verify-merge: PR %s state= mergeCommit=none \u2014 NOT verified\n" % PR),
                       ("mergeCommit=torn", "verify-merge: PR %s state=CLOSED mergeCommit=torn \u2014 NOT verified\n" % PR),
                       ("an empty mergeCommit", "verify-merge: PR %s state=OPEN mergeCommit= \u2014 NOT verified\n" % PR),
                       ("MERGED beside a merge commit (the script verifies that)",
                        "verify-merge: PR %s state=MERGED mergeCommit=%s \u2014 NOT verified\n" % (PR, SQUASH)),
                       ("a 6-hex merge commit", "verify-merge: PR %s state=CLOSED mergeCommit=abc123 \u2014 NOT verified\n"
                        % PR),
                       ("another PR", "verify-merge: PR %s8 state=OPEN mergeCommit=none \u2014 NOT verified\n" % PR),
                       ("an unreachable torn SHA",
                        "verify-merge: merge commit torn not reachable on origin/epic/kpr-1 \u2014 NOT verified\n"),
                       ("another target", "verify-merge: merge commit abc1234 not reachable on origin/main \u2014 NOT "
                                          "verified\n")):
        S["verify_err"] = err
        check("r4: verify-merge.sh exit 1 with %s: exit 2, never not merged" % label, ask()[0], 2)
    for label, err in (("CLOSED with its merge commit", "verify-merge: PR %s state=CLOSED mergeCommit=%s \u2014 NOT "
                                                        "verified\n" % (PR, SQUASH)),
                       ("MERGED with none", "verify-merge: PR %s state=MERGED mergeCommit=none \u2014 NOT verified\n" % PR),
                       ("fetch noise before the not-reachable line",
                        "From origin\nverify-merge: merge commit %s not reachable on origin/epic/kpr-1 \u2014 NOT "
                        "verified\n" % SQUASH)):
        S["verify_err"] = err
        check("r4: verify-merge.sh's own exit-1 line, %s: exit 1 (T1)" % label, ask()[0], 1)
    S["verify"], S["verify_err"] = (0, SQUASH), None
    # commit_of_hex's whole line (its print: the id and its LF); without its LF it is exit 2.
    S["commit_cut"] = True
    check("r4: commit_of_hex's answer without its LF: exit 2", ask()[0], 2)
    S["commit_cut"] = False
    check("r4: commit_of_hex's whole answer: proven", proven(ask()), "proven")
    # Issue 5: the PR reader validates the base ref as it validates the head ref (git's ref-name rules) for the
    # new consumers: exit 2, never an exit-1 "another base"; merge keeps KPR-797's type check (exit 1).
    for label, base in (("an empty base", ""), ("a whitespace-tainted base", "epic/kpr-1 "),
                        ("a git-invalid base", "child.lock"), ("a base holding a LF", "epic/kpr-1\n")):
        S["gh_base"] = base
        new = ask()[0]
        try:
            cov.bind_pr(readers(), "KPR-1", "epic/kpr-1", REPO, PR, "7", "epic-step: merge", merge_legacy=True)
            legacy = 0
        except rsg.Exit as e:
            legacy = e.code
        check("r4: the PR reader's %s: exit 2 (merge_legacy: exit 1, KPR-797's)" % label, (new, legacy), (2, 1))
    S["gh_base"] = "main"
    check("r4: a well-formed other base is still exit 1 (T1)", ask()[0], 1)
    S.pop("gh_base")
    # Issue 1's class: the merge gate's answer is read whole, in tree-step.sh's own lines and order.
    whole = AUDIT % "none"
    for label, audit in (("cut inside its last line", whole[:-3]), ("its final LF lost", whole[:-1]),
                         ("its last line lost", whole[:whole.index("fact.merged=")]),
                         ("fact.pr another PR", whole.replace("fact.pr=" + PR, "fact.pr=" + PR + "8")),
                         ("fact.base no branch", whole.replace("fact.base=epic/kpr-1", "fact.base=child.lock")),
                         ("a reason after the facts", whole.replace("reason=unarmed\n", "") + "reason=unarmed\n"),
                         ("an unknown line", whole.replace("fact.merged=1\n", "fact.merged=1\nfact.extra=1\n")),
                         ("two facts swapped", whole.replace("fact.branch=published\nfact.label=yes",
                                                             "fact.label=yes\nfact.branch=published"))):
        S["audit"] = audit
        check("r4: a merge-gate answer %s: exit 2" % label, ask()[0], 2)
    S["audit"] = whole.replace("fact.base=epic/kpr-1", "fact.base=-")
    check("r4: fact.base=- (a PR of another repository, never read) still reads", ask()[1].get("transfer"), "proven")
    S["audit"] = None
    # The epic-of answer and the --repo worktree's branch, whole (the LF required): a cut id is exit 2, never
    # exit 1 "another epic"; merge keeps KPR-797's tracker_line (the LF optional).
    saved_script = script

    def cut_epic_of(name, *args, ok=(0,)):
        if (name,) + args == ("epic-tree.sh", "epic-of", "KPR-2"):
            return 0, "KPR-1"
        return saved_script(name, *args, ok=ok)

    rd = readers()
    rd.script = cut_epic_of
    try:
        rsg.transfer(["KPR-2", "--repo", REPO, "--pr", PR], rd)
        got = 0
    except rsg.Exit as e:
        got = e.code
    check("r4: an epic-of answer without its LF: exit 2", got, 2)
    try:
        cov.ticket_under(rd, "KPR-2", "KPR-1", "epic-step: merge", merge_legacy=True)
        legacy = 0
    except rsg.Exit as e:
        legacy = e.code
    check("r4: merge_legacy reads the same answer (KPR-797's tracker_line)", legacy, 0)

    class CutGit(rsg.Readers):
        def __init__(self, cut):
            super().__init__("review-step: transfer")
            self.cut = cut

        def git(self, repo, *args, whole=False):
            rc, out = super().git(repo, *args, whole=whole)
            if args[:1] == (self.cut,) and out.endswith("\n"):
                out = out[:-2]  # one character and the LF lost
            return rc, out

    for cut, label in (("rev-parse", "the --repo branch or an object id cut"),):
        rd = CutGit(cut)
        rd.script, rd.run, rd.run_bytes, rd.comment_nodes, rd.read_entry = script, run, run_bytes, comments, read_entry
        try:
            rsg.transfer(["KPR-2", "--repo", REPO, "--pr", PR], rd)
            got = 0
        except rsg.Exit as e:
            got = e.code
        check("r4: %s: exit 2" % label, got, 2)
    check("r4: Readers.git_oid over a torn id: exit 2",
          _code(lambda: CutGit("rev-parse").git_oid(REPO, "HEAD", "rev-parse", "--verify", "HEAD")), 2)
    check("r4: Readers.git_oid over a whole id", rsg.Readers("w").git_oid(REPO, "HEAD", "rev-parse", "--verify", "HEAD"),
          git("rev-parse", "HEAD", cwd=REPO))
    # T0: usage, a removed worktree.
    for argv in (["KPR-2", "--repo", REPO], ["KPR-2", "--repo", REPO, "--pr", "not-a-url"],
                 ["KPR-2", "--repo", WT, "--pr", PR]):
        try:
            rsg.transfer(argv, readers())
            got = 0
        except rsg.Exit as e:
            got = e.code
        check("T0: exit 2 for %r" % argv[1:], got, 2)
    git("worktree", "remove", "--force", WT, cwd=REPO)
    check("T2: a worktree removed by hand leaves no locator root", ask()[1], {"transfer": "audit", "reason": "no-receipt"})
finally:
    shutil.rmtree(T, ignore_errors=True)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-review-step-transfer (%d cases)" % COUNT[0])
