#!/usr/bin/env python3
"""review-step.sh's gathered answers (KPR-800 §§ 1-3): each reads its facts
lazily, in its rows' order, and asks review_step.py's pure answer, which
names the next fact it needs (review_step.Need) until it answers.

No new tracker reader (spec § 9): the tracker is read only through
epic-tree.sh and tree-step.sh coherence (and, for the merge slot's locator,
the paged comment reader); git through the shared git readers
(git_reads.py); a PR through the PR reader and its binding to the audited
repository and epic branch; a receipt through the one read gate. Every read
that `epic-step.sh merge` also makes is the shared evaluation's
(child_coverage.py), so the lane's stages and the merge slot read one
identity the same way. A failed read raises Exit(2), never an answer.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import child_coverage as cov  # noqa: E402
import epic_step_gather as esg  # noqa: E402  (the owning scripts' answer readers: script, kv, coherence_answer)
import git_reads as gr  # noqa: E402
import lane_records as lr  # noqa: E402
import review_step as rs  # noqa: E402

Exit = gr.Exit
ISSUE_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*-[0-9]+")
SHA256 = re.compile(r"[0-9a-f]{64}")


class Readers:
    """The readers a review-step answer reads through: the shared git readers
    under this answer's name (<who>), and epic_step_gather's owning-script
    answer readers, unchanged. A test routes any of them by replacing the
    attribute on the instance."""

    def __init__(self, who):
        self.who = who
        self._git = gr.Reader(who)
        self.script, self.kv, self.coherence_answer = esg.script, esg.kv, esg.coherence_answer
        self.label_lines, self.comment_nodes = esg.label_lines, esg.comment_nodes
        self.run, self.run_bytes, self.gh_env = esg.run, gr.run_bytes, esg.gh_env
        self.read_entry = read_entry

    def git(self, repo, *args, whole=False):
        return self._git.git(repo, *args, whole=whole)

    def git_oid(self, repo, what, *args):
        """A git read answering one full object id, whole (pre-PR r4): exit 0
        and exactly the id and its LF; anything else is exit 2."""
        rc, out = self.git(repo, *args, whole=True)
        if rc != 0 or not out.endswith("\n") or not gr.OID.fullmatch(out[:-1]):
            raise Exit(2, "%s: an unreadable %s (git %s: exit %d, %r)" % (self.who, what, " ".join(args), rc, out[:200]))
        return out[:-1]

    def git_test(self, repo, what, *args):
        return self._git.test(repo, what, *args)

    def worktree_of(self, repo, head_ref):
        return self._git.worktree_of(repo, head_ref)

    def dirty_paths(self, wt):
        return self._git.dirty_paths(wt)


# tree-step.sh read-entry's exit-2 answers that are facts about the file (a
# kind mismatch), never a failed read: no stdout, and exactly one of these
# stderr lines: the file is no register entry, or the register reader reads it
# as an entry whose verdict does not read (register()'s Unreadable, its id
# `entry`).
NOT_AN_ENTRY = "tree-step: %s is not a # Decision Register Entry\n"
UNREADABLE_VERDICT = re.compile(r"tree-step: unreadable register entry entry: [^\n]* "
                                r"\(no later readable entry with its Merge SHA supersedes it\)\n")


def entry_kind_mismatch(path, rc, out, err):
    """Whether read-entry's answer is a positively identified kind mismatch."""
    return rc == 2 and out == "" and (err == NOT_AN_ENTRY % path or bool(UNREADABLE_VERDICT.fullmatch(err)))


# tree-step.sh read-entry's exit-0 answer, whole (pre-PR r3): exactly
# `kind=non-verdict`, or exactly these six lines in this order, each once, in
# read_entry()'s form (its verdict one of the register's five words, flagged
# yes|no, child and merge never empty: `-` stands for none; the transcript
# any text on its line, empty included). Partial or torn output is a failed
# read (exit 2), never an entry fact a mismatch could name.
ENTRY_KEYS = ("kind", "verdict", "flagged", "child", "merge", "transcript")
ENTRY_VERDICTS = ("ALIGNED", "MINOR_DRIFT", "MATERIAL_DRIFT", "LEGITIMATE_DIVERGENCE", "RULING")


def entry_answer(out):
    """read-entry's exit-0 stdout as its facts, or None (it does not read)."""
    if out == "kind=non-verdict\n":
        return {"kind": "non-verdict"}
    lines = out.split("\n")
    if len(lines) != len(ENTRY_KEYS) + 1 or lines[-1] != "":
        return None
    d = {}
    for k, line in zip(ENTRY_KEYS, lines):
        if not line.startswith(k + "="):
            return None
        d[k] = line[len(k) + 1:]
    if d["kind"] != "verdict" or d["verdict"] not in ENTRY_VERDICTS or d["flagged"] not in ("yes", "no") \
            or not d["child"] or not d["merge"]:
        return None
    return d


# verify-merge.sh's exit 1 ("not merged / not reachable"): no stdout, its last
# stderr line one of the script's two exit-1 lines. An exit 1 without one
# (bash's own `set -e` exit, a sourced helper failing) is a failed read.
# Pre-PR r4: every field the line embeds in the form the script emits it
# (its gh read's own check): the PR as asked; state one of OPEN, CLOSED,
# MERGED (MERGED only with no merge commit, the one way it is not merged);
# mergeCommit `none` or 7-40 lowercase hex (the forms its reader admits, the
# same the exit-0 answer is read by); the target as asked. `state=OPN`, an
# empty state or `mergeCommit=torn` is a failed read (exit 2).
MERGE_SHA = re.compile(r"[0-9a-f]{7,40}")
NOT_MERGED_PR = re.compile(r"verify-merge: PR (.*) state=([A-Z]*) mergeCommit=(\S*) \u2014 NOT verified")
NOT_REACHABLE = re.compile(r"verify-merge: merge commit (\S*) not reachable on origin/(.*) \u2014 NOT verified")


def not_merged(rc, out, err, url, target):
    """Whether verify-merge.sh <url> <target>'s answer is its own exit-1 "not
    merged / not reachable"."""
    if rc != 1 or out != "" or not err.endswith("\n"):
        return False
    last = err[:-1].rsplit("\n", 1)[-1]
    m = NOT_MERGED_PR.fullmatch(last)
    if m:
        state, sha = m.group(2), m.group(3)
        return m.group(1) == url and state in ("OPEN", "CLOSED", "MERGED") \
            and (sha == "none" or (bool(MERGE_SHA.fullmatch(sha)) and state != "MERGED"))
    m = NOT_REACHABLE.fullmatch(last)
    return bool(m) and bool(MERGE_SHA.fullmatch(m.group(1))) and m.group(2) == target


# child-review-gate.py context's refusals of a complete-looking snapshot (its
# require()), each exit 2 with no stdout and exactly this stderr.
CONTEXT_REFUSALS = ("child-review gate: incomplete context snapshot\n", "child-review gate: unknown context input\n")


def read_entry(path):
    """tree-step.sh read-entry <path>'s whole answer (exit, stdout, stderr), its
    stdout through the one read gate (as epic_step_gather.script), its stderr
    kept: the reader's own answer is what tells a kind mismatch from a failed
    read (pre-PR r2)."""
    rc, raw, err = gr.run_bytes(["bash", os.path.join(HERE, "tree-step.sh"), "read-entry", path])
    try:
        out = lr.gate_text(raw, "the tree-step.sh answer")
    except ValueError as e:
        sys.stderr.write(err)
        raise Exit(2, "review-step: tree-step.sh read-entry %s: %s" % (path, e))
    return rc, out, err


COVERAGE_USAGE = ("usage: review-step.sh coverage <ticket> --stage pre-open|child-pr --repo <epic worktree> "
                  "--worktree <child worktree> --receipt <path> [--pr <url>] [--context <sha256>] [--manual]")


def options(argv, valued, flags, usage):
    """<argv>'s flags: each valued one once with a value, each bare one once;
    anything else is a usage error (exit 2)."""
    o, i = {}, 0
    while i < len(argv):
        a = argv[i]
        if a in flags and a not in o:
            o[a], i = True, i + 1
        elif a in valued and a not in o and i + 1 < len(argv):
            o[a], i = argv[i + 1], i + 2
        else:
            raise Exit(2, usage)
    return o


def child_branch(rd, wt, who):
    """The child worktree's own branch, read fully qualified (`git
    symbolic-ref -q HEAD`): its short name, or None for a detached HEAD (exit
    1, nothing); any other answer is a failed read."""
    rc, whole = rd.git(wt, "symbolic-ref", "-q", "HEAD", whole=True)
    if rc == 1 and whole == "":
        return None
    # Pre-PR r4: the whole answer, one LF-terminated line (a cut name is a
    # failed read, never another branch).
    out = whole[:-1] if whole.endswith("\n") else None
    try:
        if rc != 0 or out is None or not out.startswith(gr.LOCAL):
            raise ValueError("git symbolic-ref answered exit %d: %r" % (rc, whole[:200]))
        lr.ref_name(out, "the child worktree's branch", full=True)
    except ValueError as e:
        raise Exit(2, "%s: cannot read the child worktree's branch: %s" % (who, e))
    return out[len(gr.LOCAL):]


def root_pending(rd, ticket, epic, who):
    """coherence-pending on a sub-epic child's root, read as dispatch-eligible.sh
    reads it: root-of <ticket>; only when it is not the epic and epic-tree.sh
    kind answers root for it, its labels. None: no root is read."""
    _, root = rd.script("epic-tree.sh", "root-of", ticket)
    try:
        root = cov.tracker_answer(root, "the root-of answer")  # pre-PR r4: whole, its LF required
    except ValueError:
        raise Exit(2, "%s: an unreadable epic-tree.sh root-of answer for %s: %r" % (who, ticket, root[:200]))
    if root == epic:
        return None
    _, kind = rd.script("epic-tree.sh", "kind", root)
    if kind.strip() not in ("ticket", "flat-epic", "root", "sub-epic") or kind != kind.strip() + "\n":
        raise Exit(2, "%s: an unreadable epic-tree.sh kind answer for %s: %r" % (who, root, kind[:200]))
    if kind.strip() != "root":
        return None
    _, labels = rd.script("epic-tree.sh", "labels", root)
    return "coherence-pending" in root_labels(rd, root, labels, who)


def root_labels(rd, root, labels, who):
    """epic-tree.sh labels <root>'s answer, whole (pre-PR r4): every name
    LF-terminated (the script prints each), sorted and unique
    (epic_step_gather.label_lines), and holding `epic`: epic-tree.sh kind
    answers root only for an issue carrying the `epic` label (tree membership
    reads it alone), and `coherence-pending` sorts before it, so an answer cut
    anywhere before `epic` (`coherence-pendin`, or nothing at all) is a failed
    read (exit 2), never a root without the barrier."""
    if labels and not labels.endswith("\n"):
        raise Exit(2, "%s: an unterminated epic-tree.sh labels answer for %s: %r" % (who, root, labels[-200:]))
    names = rd.label_lines(root, labels)
    if "epic" not in names:
        raise Exit(2, "%s: epic-tree.sh labels for the root %s lacks `epic` (a torn answer): %r" % (who, root, labels[:200]))
    return names


def coverage(argv, rd=None):
    """§ 1: the lane's freshness at pre-open and child-PR."""
    who = "review-step: coverage"
    rd = rd or Readers(who)
    if not argv or not ISSUE_ID.fullmatch(argv[0]):
        raise Exit(2, COVERAGE_USAGE)
    ticket = argv[0].upper()
    o = options(argv[1:], ("--stage", "--repo", "--worktree", "--receipt", "--pr", "--context"), ("--manual",),
                COVERAGE_USAGE)
    stage = o.get("--stage")
    if stage not in rs.STAGES or not all(o.get(k) for k in ("--repo", "--worktree", "--receipt")):
        raise Exit(2, COVERAGE_USAGE)
    # V0: the stage refusals.
    if (stage == "pre-open") == ("--pr" in o):
        raise Exit(2, "%s: --pr is %s at %s" % (who, "refused" if stage == "pre-open" else "required", stage))
    number = None
    if "--pr" in o:
        m = cov.PR_URL.match(o["--pr"])
        if not m:
            raise Exit(2, "%s: --pr must be a pull-request URL" % who)
        number = m.group(3)
    if "--context" in o and not SHA256.fullmatch(o["--context"]):
        raise Exit(2, "%s: --context must be a sha256 (64 lowercase hex)" % who)
    repo, wt, manual = o["--repo"], o["--worktree"], "--manual" in o
    branch, epic = cov.epic_of_repo(rd, repo, who)
    f = {"stage": stage, "ticket": ticket, "epic": epic, "epic_ref": branch, "context": o.get("--context"),
         "pr": {"url": o["--pr"]} if stage == "child-pr" else None, "receipt_path": o["--receipt"]}
    extra = []

    def target():
        cov.ticket_under(rd, ticket, epic, who)  # V1: exit 1 when the ticket is not under the epic
        f["under_epic"] = True
        f["child_ref"] = child_branch(rd, wt, who)
        if f["child_ref"] is None:
            return
        listed = rd.worktree_of(repo, f["child_ref"])
        f["worktree_listed"] = listed is not None and os.path.realpath(listed) == os.path.realpath(wt)
        f["carries_ticket"] = gr.names_ticket(f["child_ref"], ticket)

    def audit():
        # At child-pr, the PR's binding is the merge gate's own question (the
        # shared evaluation's), whose answer carries the audit as fact.audit;
        # at pre-open (no PR), the plain audit's first word (Adv 1).
        if stage == "child-pr":
            text, f["pr"] = cov.bind_pr(rd, epic, branch, repo, o["--pr"], number, who)  # exit 1: another repo or base
            c = rd.coherence_answer(text, merge=True)[1]
            f["audit_clean"] = c["fact.audit"] == "clean"
        else:
            _, text = rd.script("tree-step.sh", "coherence", epic, "--repo", repo)
            try:
                cov.coherence_form(text)  # pre-PR r4: the whole answer, in the script's own lines and order
            except ValueError as e:
                raise Exit(2, "%s: an unreadable tree-step.sh coherence answer: %s" % (who, e))
            first, c = rd.coherence_answer(text)
            f["audit_clean"] = first == "clean"
        f["pending_epic"] = c.get("fact.label") == "yes"
        f["repository"] = c["fact.repository"]

    def root():
        f["pending_root"] = root_pending(rd, ticket, epic, who)

    def heads():
        e_head, o_head = cov.origin_heads(rd, repo, branch, f["child_ref"], who, child_absent_ok=True)
        local = rd.git_oid(wt, "%s's HEAD" % wt, "rev-parse", "--verify", "HEAD")
        f.update(epic_head=e_head, origin=o_head, local=local)
        if o_head is None:
            f["origin_relation"] = "absent"
        elif o_head == local:
            f["origin_relation"] = "equal"
        elif rd.git_test(repo, "whether origin's %s is behind its local HEAD" % f["child_ref"],
                         "merge-base", "--is-ancestor", o_head, local):
            f["origin_relation"] = "behind"
        else:
            f["origin_relation"] = "diverged"

    def dirty():
        d = rd.dirty_paths(wt)
        f["dirty"] = bool(d)
        if d:
            extra.append("fact.dirty=%s" % ",".join(d[:20]))

    def contained():
        f["epic_contained"] = cov.contains(rd, repo, f["child_ref"], f["epic_head"], f["local"])

    def receipt():
        path = cov.contained(wt, o["--receipt"], who)
        live = cov.identity_of(f["repository"], f["child_ref"], f["local"], branch, f["epic_head"], f["context"])
        rf = cov.receipt_facts(rd, path, live, manual, who)
        f.update({k: rf.get(k) for k in ("receipt", "receipt_identity", "verdict", "check", "self_check")})
        if rf["receipt"] == "unreadable":
            sys.stderr.write("%s: the receipt %s does not read (%s); renew\n" % (who, path, rf["why"]))
        if rf["receipt"] == "read":
            extra.append("fact.check-mode=%s" % ("manual-operator-choice" if rf["manual_mode"] else "frontier"))
            extra.append("fact.check=%s" % ("current" if rf["check"] else rf["check_why"]))
            if "self_check" in rf:
                extra.append("fact.self-check=%s" % ("approved" if rf["self_check"] else rf["self_check_why"]))

    phase = {"under_epic": target, "child_ref": target, "worktree_listed": target, "carries_ticket": target,
             "pr": audit, "audit_clean": audit, "pending_epic": audit, "repository": audit, "pending_root": root,
             "local": heads, "origin_relation": heads, "origin": heads, "epic_head": heads, "dirty": dirty,
             "epic_contained": contained, "receipt": receipt, "receipt_identity": receipt, "check": receipt,
             "self_check": receipt, "verdict": receipt}
    asked = set()
    while True:
        try:
            lines = rs.coverage_of(f, lazy=True)
        except rs.Need as n:
            step = phase.get(n.args[0])
            if step is None or step in asked:
                raise Exit(2, "%s: the fact %s does not read" % (who, n.args[0]))
            asked.add(step)
            step()
            continue
        except rs.Answer as a:
            raise Exit(a.code, "\n".join(a.lines))
        return "\n".join(lines + extra)


CONTEXT_USAGE = "usage: review-step.sh context <ticket> <snapshot.json>"


def executor(argv, rd=None):
    """KPR-1092 § 3.7: review_step.executor_of over the facts acceptance reads
    itself, never the session's: the ticket's epic (epic-tree.sh epic-of) and
    that epic's live seat override and epic tier, in one paged read
    (register-kind.sh override <epic> --epic-tier, the root's entry inherited
    by a sub-epic). An epic the reader answers is not an epic (exit 1) means
    no epic: the table binds. Any failed read is exit 2, with no fallback.
    The options are read whole first, so a usage error reads nothing."""
    who = "review-step: executor"
    rd = rd or Readers(who)
    if not argv or not ISSUE_ID.fullmatch(argv[0]):
        raise Exit(2, rs.EXECUTOR_USAGE)
    ticket = argv[0].upper()
    o = rs.executor_args(argv[1:])
    facts = None
    if o.get("--gate") not in rs.FAST_GATES:
        epic = tree_answer(rd, "epic-of", ticket, who)
        rc, out = rd.script("register-kind.sh", "override", epic, "--epic-tier", ok=(0, 1))
        facts = {"epic": None, "register": None} if rc == 1 else {"epic": epic, "register": out}
    return "\n".join(rs.executor_of(ticket, argv[1:], facts))



def tree_answer(rd, sub, issue, who):
    """epic-tree.sh epic-of|root-of <issue>: one tracker identifier, read exactly."""
    _, out = rd.script("epic-tree.sh", sub, issue)
    try:
        return cov.tracker_answer(out, "the %s answer" % sub)  # pre-PR r4: whole, its LF required
    except ValueError:
        raise Exit(2, "%s: an unreadable epic-tree.sh %s answer for %s: %r" % (who, sub, issue, out[:200]))


def context(argv, rd=None):
    """§ 2: the snapshot read once through the read gate (its content members
    as prose), its epic and root canon checked (review_step.context_of), then
    hashed by the unchanged helper (child-review-gate.py context) over a copy
    of the gated bytes, never the file again."""
    who = "review-step: context"
    rd = rd or Readers(who)
    if len(argv) != 2 or not ISSUE_ID.fullmatch(argv[0]):
        raise Exit(2, CONTEXT_USAGE)
    ticket, path = argv[0].upper(), argv[1]
    try:
        with open(path, "rb") as fh:
            raw = fh.read()
    except OSError as e:
        raise Exit(2, "%s: the snapshot %s cannot be read (%s)" % (who, path, e))
    try:
        snap = lr.gate(raw, "the snapshot", prose=rs.SNAPSHOT_PROSE)
    except ValueError as e:
        raise Exit(2, "%s: the snapshot %s does not read: %s" % (who, path, e))
    epic = tree_answer(rd, "epic-of", ticket, who)
    _, kind = rd.script("epic-tree.sh", "kind", epic)
    if kind != kind.strip() + "\n" or kind.strip() not in rs.KINDS:
        raise Exit(2, "%s: an unreadable epic-tree.sh kind answer for %s: %r" % (who, epic, kind[:200]))
    kind = kind.strip()
    root = tree_answer(rd, "root-of", epic, who) if kind == "sub-epic" else None
    try:
        rs.context_of(snap, epic, kind, root)
    except rs.Answer as a:
        raise Exit(a.code, "\n".join(a.lines))
    import tempfile
    with tempfile.NamedTemporaryFile("wb", suffix=".json", delete=False) as g:
        g.write(raw)  # the gated bytes, the ones the helper hashes
    try:
        rc, out, err = rd.run([sys.executable, os.path.join(HERE, "child-review-gate.py"), "context", g.name])
    finally:
        os.unlink(g.name)
    if rc == 2 and out == "" and err in CONTEXT_REFUSALS:
        # The helper's own refusal (an incomplete snapshot, an unknown input):
        # the session assembles again, and is never given a hash.
        raise Exit(1, "%s: the helper refuses the snapshot: %s" % (who, err[:-1]))
    if rc != 0:
        # Any other failure (pre-PR r2: the helper's exit 2 is also its failed
        # read) is a failed read, never a refusal to assemble again.
        sys.stderr.write(err)
        raise Exit(2, "%s: child-review-gate.py context failed (exit %d)" % (who, rc))
    h = out.strip()
    if out != h + "\n" or not SHA256.fullmatch(h):
        raise Exit(2, "%s: an unreadable child-review-gate.py context answer: %r" % (who, out[:200]))
    return "\n".join(["context=%s" % h, "fact.epic=%s" % epic, "fact.kind=%s" % kind, "fact.root=%s" % (root or "-")])


TRANSFER_USAGE = "usage: review-step.sh transfer <ticket> --repo <epic worktree> --pr <url> [--manual] [--entry <file>]"


class Refusal(Exit):
    """An exit-1 answer printed on stdout (transfer's entry=mismatch)."""


def commit_of(rd, repo, sha, who):
    """<sha> (verify-merge.sh's answer) resolved as an object to its full id
    (lib-git-refs.sh commit_of_hex), never through a same-named ref."""
    rc, out, err = rd.run_bytes(["bash", "-c", 'cd "$1" && source "$2" && commit_of_hex "$3"', "review-step", repo,
                                 os.path.join(HERE, "lib-git-refs.sh"), sha])
    try:
        # Pre-PR r4: commit_of_hex's whole line (its print: the id and its LF).
        oid = lr.oid_answer(out, "the merge commit") if rc == 0 and out.endswith(b"\n") else None
    except ValueError:
        oid = None
    if oid is None or not oid.startswith(sha):
        raise Exit(2, "%s: the merge commit %s names no single commit here" % (who, sha))
    return oid


def transfer(argv, rd=None):
    """§ 3: the post-merge transfer proof, asked with the --repo and --pr of
    the epic-step.sh merge call that answered publish."""
    who = "review-step: transfer"
    rd = rd or Readers(who)
    if not argv or not ISSUE_ID.fullmatch(argv[0]):
        raise Exit(2, TRANSFER_USAGE)
    ticket = argv[0].upper()
    o = options(argv[1:], ("--repo", "--pr", "--entry"), ("--manual",), TRANSFER_USAGE)
    if not all(o.get(k) for k in ("--repo", "--pr")) or ("--entry" in o and not o["--entry"]):
        raise Exit(2, TRANSFER_USAGE)
    m = cov.PR_URL.match(o["--pr"])
    if not m:
        raise Exit(2, "%s: --pr must be a pull-request URL" % who)
    repo, url, manual = o["--repo"], o["--pr"], "--manual" in o
    branch, epic = cov.epic_of_repo(rd, repo, who)
    cov.ticket_under(rd, ticket, epic, who)  # T1: exit 1
    audit, pr = cov.bind_pr(rd, epic, branch, repo, url, m.group(3), who)  # T1: another repository or base, exit 1
    repository = rd.coherence_answer(audit, merge=True)[1]["fact.repository"]
    f = {"ticket": ticket, "epic_ref": branch, "repository": repository, "head_ref": pr["head_ref"]}

    def merged():
        # verify-merge.sh, the reader merge takes the SHA from, by the audited URL:
        # exit 0 the merge SHA, 1 not merged (T1), anything else a failed read.
        rc, out, err = rd.run(["bash", os.path.join(HERE, "verify-merge.sh"), url, branch, repo], env=rd.gh_env())
        if not_merged(rc, out, err, url, branch):  # pre-PR r3/r4: "not merged" only by the script's own line
            f["merged"] = False
            return
        sha = out.strip()
        if rc != 0 or out != sha + "\n" or not MERGE_SHA.fullmatch(sha):
            sys.stderr.write(err)
            raise Exit(2, "%s: verify-merge.sh failed or answered unreadably (exit %d): %r" % (who, rc, out[:200]))
        f["merged"], f["merge_sha"] = True, commit_of(rd, repo, sha, who)

    def receipt():
        # merge's locator (the newest # Child PR Ready naming the PR's head ref),
        # inside the worktree git lists on that branch, under the containment rule.
        wt = rd.worktree_of(repo, pr["head_ref"])
        locator = cov.locate(rd, ticket, pr["head_ref"]) if wt else None
        path = cov.contained(wt, locator, who) if wt else None
        rf = cov.receipt_facts(rd, path, None, manual, who)  # the self-check alone admits (no live identity)
        f.update({k: rf.get(k) for k in ("receipt", "receipt_identity", "self_check")})
        f["receipt_locator"] = locator or "-"
        rec = rf.get("record")
        if isinstance(rec, dict):
            coh = rec.get("coherence")
            f["coherence_verdict"] = coh.get("verdict") if isinstance(coh, dict) else None
            f["executor"] = rec.get("executor")
        if rf.get("self_check") is False:
            sys.stderr.write("%s: the receipt is not a complete approval: %s\n" % (who, rf.get("self_check_why")))

    def merge_result():
        sha, r = f["merge_sha"], f["receipt_identity"]
        f["parent"] = rd.git_oid(repo, "the merge's first parent", "rev-parse", "--verify", "%s^1" % sha)
        f["merge_tree"] = rd.git_oid(repo, "the merge's tree", "rev-parse", "--verify", "%s^{tree}" % sha)
        f["child_tree"] = rd.git_oid(repo, "the receipt's child head's tree", "rev-parse", "--verify",
                                     "%s^{tree}" % r["child_head"])

    def entry():
        if "--entry" not in o:
            f["entry"] = None
            return
        def raw():
            try:
                with open(o["--entry"], "rb") as fh:
                    return fh.read()
            except OSError as e:
                raise Exit(2, "%s: the entry %s cannot be read (%s)" % (who, o["--entry"], e))

        gated = raw()
        try:
            text = lr.gate_text(gated, "the entry", "comment")
        except ValueError as e:
            raise Refusal(1, "entry=mismatch field=unreadable")
        # The register reader reads it exactly as eval reads it on an issue; an
        # entry it reads as no register entry is a mismatch to fix, never a
        # posted entry.
        rc, out, err = rd.read_entry(o["--entry"])
        read = None
        if raw() != gated:
            # Its answer holds only over the bytes gated above: a file removed
            # (raw() is exit 2) or rewritten since is a failed read.
            raise Exit(2, "%s: the entry %s changed while it was read" % (who, o["--entry"]))
        if rc == 0:
            # Pre-PR r3: the reader's whole answer, by its shape, before any
            # field is compared (a torn `kind=verdict` alone read as
            # field=verdict).
            read = entry_answer(out)
            if read is None:
                raise Exit(2, "%s: an unreadable tree-step.sh read-entry answer: %r" % (who, out[:200]))
        elif not entry_kind_mismatch(o["--entry"], rc, out, err):
            # Pre-PR r2: a kind mismatch only by the reader's own answer. Any
            # other exit (a transient I/O failure over unchanged bytes
            # included) is a failed read (exit 2), never field=kind; unchanged
            # bytes cannot establish the reader's success.
            sys.stderr.write(err)
            raise Exit(2, "%s: tree-step.sh read-entry %s failed (exit %d)" % (who, o["--entry"], rc))
        f["entry"] = {"read": read or {"kind": "unreadable"}, "text": text}

    phase = {"merged": merged, "merge_sha": merged, "receipt": receipt, "receipt_identity": receipt,
             "self_check": receipt, "coherence_verdict": receipt, "executor": receipt, "receipt_locator": receipt,
             "parent": merge_result, "merge_tree": merge_result, "child_tree": merge_result, "entry": entry}
    asked = set()
    while True:
        try:
            return "\n".join(rs.transfer_of(f, lazy=True))
        except rs.Need as n:
            step = phase.get(n.args[0])
            if step is None or step in asked:
                raise Exit(2, "%s: the fact %s does not read" % (who, n.args[0]))
            asked.add(step)
            step()
        except rs.Answer as a:
            if a.code == 1 and a.lines[:1] and a.lines[0].startswith("entry=mismatch"):
                raise Refusal(1, a.lines[0])
            raise Exit(a.code, "\n".join(a.lines))


def main(argv):
    try:
        argv = lr.gate_args(argv)  # the one read gate: strict, no lone surrogate or U+FFFD
        subs = {"coverage": coverage, "context": context, "transfer": transfer, "executor": executor}
        if argv[:1] and argv[0] in subs:
            print(subs[argv[0]](argv[1:]))
            return 0
        raise Exit(2, "usage: review-step.sh coverage|context|transfer|executor <ticket> ...")
    except rs.Answer as a:
        print("\n".join(a.lines), file=sys.stderr)
        return a.code
    except Exit as e:
        if e.msg:
            print(e.msg, file=sys.stdout if isinstance(e, Refusal) else sys.stderr)
        return e.code
    except Exception as e:  # noqa: BLE001
        # An unforeseen failure is a failed read (exit 2), never python's exit
        # 1, which reads as a refusal about the target.
        print("review-step: a failed read: %r" % (e,), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
