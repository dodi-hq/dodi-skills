#!/usr/bin/env python3
"""The shared git readers (KPR-799 § 9; KPR-797's, moved here unchanged).

KPR-797 wrote these readers for epic_step_gather.py (`merge`'s status,
worktree and ref reads; `select`'s changed paths). KPR-799 shares them with
deliver-step.sh `verified`, pickup-child.sh and epic-step.sh `widen`, so every
git fact a lane decides on is read through one gate and one failure contract:

  - a value (a tip, HEAD, a merge-base) answers exactly one full object id;
    anything else, or a non-zero exit, is a failed read;
  - a predicate answers yes on exit 0 and no on exit 1 (its documented
    negative fact); any other exit is a failed read;
  - a list (the ref list, the worktree list, the status, the changed paths)
    is strictly decoded whole and read record by record by git's grammar
    (lane_records.git_records, porcelain_status, worktree_list, tree_path).

A failed read raises Exit(2, ...) naming the caller (Reader.who), never an
answer; only changed_paths, whose caller reads a failure as an unknown
surface, answers None. The strengthening § 9 asked of the status and
changed-paths readers (the terminator, the porcelain alphabet, a rename's
source, tree paths, and an independent second read before clean) was already
present when KPR-797 merged; it lives in lane_records.py.

Each reader runs git through Reader.run and Reader.git, so a caller (and its
tests) can route them through its own runner.
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lane_records as lr  # noqa: E402  (the one read gate)

OID = re.compile(r"[0-9a-f]{40}")
# The child worktree's one permitted untracked path: the lane's local receipt
# cache (review/child-review-contract.md: `.keepur/`, never committed).
RECEIPT_CACHE = ".keepur/"
LOCAL, REMOTE = "refs/heads/", "refs/remotes/origin/"


class Exit(Exception):
    def __init__(self, code, msg=""):
        super().__init__(msg)
        self.code, self.msg = code, msg


def run_bytes(cmd, cwd=None, env=None):
    """A command's (exit, stdout as bytes, stderr as text): stdout is left as
    bytes for the one read gate (pre-PR r17)."""
    r = subprocess.run(cmd, capture_output=True, cwd=cwd, env=env)
    return r.returncode, r.stdout, r.stderr.decode("utf-8", "replace")


def names_ticket(branch, ticket):
    """Whether the branch name <branch> (refs/heads/ or refs/remotes/origin/
    stripped) carries <ticket>: the ticket id as one `/`, `_` or `-` delimited
    run, ASCII letters folded only, on a branch that is not an `epic/` one.
    ASCII letters folded only (lane_records.ascii_lower, pre-PR r16):
    str.lower() also folds U+212A into `k`, so a lookalike branch named the
    ticket. Driver Ruling 9 (pre-PR r19): a branch names the ticket exactly,
    ASCII case aside; one spelling it any other way is another branch."""
    t = lr.ascii_lower(ticket)
    return bool(re.search(r"(^|[/_-])%s($|[/_-])" % re.escape(t), lr.ascii_lower(branch))) \
        and not branch.startswith("epic/")


class Reader:
    """KPR-797's git readers, their failure messages naming <who> (`epic-step:
    merge`, `deliver-step: verified`, `pickup-child`)."""

    def __init__(self, who):
        self.who = who

    def run(self, cmd):
        return run_bytes(cmd)

    def fail(self, msg):
        raise Exit(2, "%s: %s" % (self.who, msg))

    def git(self, repo, *args, whole=False):
        """git's answer in <repo>, strictly decoded, with only its final line
        feed removed (pre-PR r24, the tool-output sweep): str.strip() also took
        a trailing NEL, U+2028, NBSP or any other Unicode whitespace off a ref or
        a path, so a branch `epic/kpr-10` + U+2028 read as `epic/kpr-10`. A
        reader matches the answer exactly (Ruling 9); one that is no UTF-8 is a
        failed read (exit 2)."""
        rc, raw, _ = self.run(["git", "-C", repo] + list(args))
        try:
            out = lr.strict(raw, "git %s's answer" % args[0])
        except ValueError as e:
            self.fail(str(e))
        return rc, out if whole or not out.endswith("\n") else out[:-1]

    def read(self, repo, what, *args, whole=False):
        """A git read that must succeed: its failure is exit 2, never a fact.
        <whole>: the answer as git wrote it, its final LF kept (a record reader's)."""
        rc, out = self.git(repo, *args, whole=whole)
        if rc != 0:
            self.fail("cannot read %s (git %s: exit %d)" % (what, " ".join(args), rc))
        return out

    def oid(self, repo, what, *args):
        """A git read answering one object id: anything else is exit 2."""
        out = self.read(repo, what, *args)
        if not OID.fullmatch(out):
            self.fail("an unreadable %s (git %s answered %r)" % (what, " ".join(args), out[:200]))
        return out

    def has(self, repo, what, ref):
        """`git rev-parse --verify -q <ref>`: exit 0 answers the ref's object id
        (anything else, an empty answer included, is exit 2: pre-PR r28, a git
        answer where a value is required), exit 1 with nothing is no such ref;
        any other answer is a failed read."""
        rc, out = self.git(repo, "rev-parse", "--verify", "-q", ref)
        if rc == 0 and OID.fullmatch(out):
            return True
        if rc == 1 and out == "":
            return False
        self.fail("cannot read %s (git rev-parse: exit %d, %r)" % (what, rc, out[:80]))

    def test(self, repo, what, *args):
        """A git predicate: exit 0 yes, 1 no (the documented negative fact), any
        other exit a failed read (exit 2)."""
        rc, _ = self.git(repo, *args)
        if rc not in (0, 1):
            self.fail("cannot read %s (git %s: exit %d)" % (what, " ".join(args), rc))
        return rc == 0

    def worktrees(self, repo):
        """`git worktree list --porcelain -z`'s stanzas (lane_records.worktree_list).
        NUL-delimited (pre-PR r24, finding 2): git's porcelain answer holds each
        path, branch and lock reason verbatim, so the answer is split at NUL
        alone and every path is kept as written; a line framing
        (str.splitlines) cut a valid path holding NEL, U+2028, U+2029, a CR or
        a LF into several records.

        Each attribute read by its own kind (pre-PR r25, finding 2): the answer
        is strictly decoded whole (no UTF-8, or a lone surrogate, anywhere is a
        failed read), then each record by what it holds: a `worktree` path as a
        path, a `HEAD` object id and a `branch` ref as tokens, and a `locked` or
        `prunable` reason as prose, which may hold any valid Unicode, U+FFFD
        included. Its grammar (lane_records.worktree_list, pre-PR r28, finding
        2): a torn answer (r27), an attribute outside git's words, or a stanza
        missing a required member is a failed read, never "no worktree"."""
        rc, raw, _ = self.run(["git", "-C", repo, "worktree", "list", "--porcelain", "-z"])
        if rc != 0:
            self.fail("cannot list worktrees")
        try:
            out = lr.gate_text(raw, "the worktree list", "prose")  # the one read gate: strict bytes, no lone surrogate
            return lr.worktree_list(out)
        except ValueError as e:
            self.fail("an unreadable worktree list: %s" % e)

    def worktree_of(self, repo, head_ref):
        """The worktree registered on refs/heads/<head_ref>, or None (a list
        that read cleanly lacks it)."""
        for w in self.worktrees(repo):
            if w["branch"] == "refs/heads/%s" % head_ref:
                if "\n" in w["path"]:
                    # The answer relays it as one line: a LF in the child's
                    # own path cannot be relayed (as before r24).
                    self.fail("the worktree of %s holds a line feed in its path: %r" % (head_ref, w["path"][:200]))
                return w["path"]
        return None

    def dirty_paths(self, wt):
        """The worktree's changes, every untracked file included, except
        untracked paths under the lane's receipt cache (KPR-797's dirty rule):
        a failed status read is exit 2, never clean or dirty. Pre-PR r27
        (finding 2): the answer is read whole by git's grammar
        (lane_records.porcelain_status): an entry without its NUL terminator
        (`?? .keepur/receipt.json` read as clean), an empty record, a rename
        without its source or a status code git does not write is a failed
        read (exit 2), never clean. Each path is relayed with its control
        characters escaped (the answer is one line)."""
        rc, raw, _ = self.run(["git", "-C", wt, "status", "--porcelain=v1", "-z", "--untracked-files=all"])
        if rc != 0:
            self.fail("cannot read the status of %s (git status: exit %d)" % (wt, rc))
        try:
            entries = lr.porcelain_status(lr.gate_text(raw, "the status of %s" % wt, "prose"), "the status of %s" % wt)
        except ValueError as e:
            self.fail("an unreadable git status of %s: %s" % (wt, e))
        dirt = [path for code, path, _ in entries if not (code == "??" and path.startswith(RECEIPT_CACHE))]
        if not dirt:
            # Pre-PR r32 (finding 5): clean only when an independent second read
            # (lane_records.second_read: tracked changes against HEAD, untracked
            # paths, the receipt cache excluded by the same rule) agrees: a
            # status answer missing a record read as clean alone.
            drc, dtext, _ = self.run(["git", "-C", wt, "diff", "--no-ext-diff", "--exit-code", "--name-only", "-z",
                                      "HEAD", "--"])
            orc, otext, _ = self.run(["git", "-C", wt, "ls-files", "--others", "--exclude-standard", "-z"])
            try:
                if orc != 0:
                    raise ValueError("git ls-files answered exit %d" % orc)
                dirt = lr.second_read(drc, lr.gate_text(dtext, "the changes of %s" % wt, "prose"),
                                      lr.gate_text(otext, "the untracked paths of %s" % wt, "prose"), RECEIPT_CACHE,
                                      "the second read of %s" % wt)
            except ValueError as e:
                self.fail("an unreadable second read of %s: %s" % (wt, e))
        return ["".join(c if c.isprintable() else repr(c)[1:-1] for c in path) for path in dirt]

    def branches(self, repo):
        """Every local and origin branch as {full ref: branch name}, or None
        when the list does not read. Full ref names, and every git read by one
        (pre-PR r32, finding 1's sweep): a short name as typed resolves through
        refs/tags/ before refs/heads/, and `origin/<name>` through
        refs/heads/origin/<name> first. One ref per LF-terminated line (pre-PR
        r24), read whole (pre-PR r27, lane_records.git_records), each a name
        git can hold (pre-PR r28)."""
        rc, out, _ = self.run(["git", "-C", repo, "for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes/origin"])
        try:
            out = lr.gate_text(out, "the branch list", "path")  # the one read gate (pre-PR r17)
        except ValueError:
            return None
        if rc != 0:
            return None
        try:
            refs_read = lr.git_records(out, "\n", "the branch list")
            for r in refs_read:
                lr.ref_name(r, "a listed branch", full=True)
        except ValueError:
            return None
        branch_of = {r: r[len(LOCAL):] if r.startswith(LOCAL) else r[len(REMOTE):] if r.startswith(REMOTE) else None
                     for r in refs_read}
        if any(b is None for b in branch_of.values()):
            return None
        return branch_of

    def changed_paths(self, repo, epic, ticket, branch=None):
        """The lane's changed paths against its merge-base with the epic branch:
        the one branch naming the ticket (names_ticket), or <branch> when the
        caller names it (KPR-799 § 6: `widen` reads its own lane's branch),
        read at BOTH of its tips (pre-PR r5): the local branch and origin's,
        whichever exist, their paths united, so work on either tip is
        reserved. Both sides of a rename count (KPR-799 § 6: --no-renames, so
        a renamed path's source is a changed path too; it only adds paths).
        None when no single branch names the ticket (or the named branch has
        no tip), or any read of an existing tip fails (the rebuild did not
        complete: the surface is unknown, § 5)."""
        branch_of = self.branches(repo)
        if branch_of is None:
            return None
        if branch is not None:
            named = [r for r, b in branch_of.items() if b == branch]
        else:
            named = [r for r, b in branch_of.items() if names_ticket(b, ticket)]
        refs = {branch_of[r] for r in named}
        if len(refs) != 1:
            return None
        ref = refs.pop()
        tips = [cand for cand in (LOCAL + ref, REMOTE + ref) if cand in named]
        paths = []
        for cand in tips:
            rc, base, _ = self.run(["git", "-C", repo, "merge-base", "refs/remotes/origin/epic/%s" % epic.lower(), cand])
            if rc != 0:
                rc, base, _ = self.run(["git", "-C", repo, "merge-base", "refs/heads/epic/%s" % epic.lower(), cand])
            # One object id read whole from git's bytes (pre-PR r29,
            # lane_records.oid_answer): a failed or garbled merge-base means
            # the rebuild did not complete.
            try:
                base = lr.oid_answer(base, "the merge-base") if rc == 0 else None
            except ValueError:
                base = None
            if base is None:
                return None
            # NUL-delimited (pre-PR r6): git C-quotes a name outside plain ASCII
            # in line output; -z answers each path verbatim. Every path
            # NUL-terminated, none empty (pre-PR r27), each a repository-relative
            # tree path (pre-PR r31).
            rc, diff, _ = self.run(["git", "-C", repo, "diff", "--no-renames", "--name-only", "-z", base, cand])
            try:
                got = [lr.tree_path(p, "a changed path")
                       for p in lr.git_records(lr.gate_text(diff, "the changed paths", "prose"), "\0", "the changed paths")]
            except ValueError:
                return None
            if rc != 0:
                return None
            paths += [p for p in got if p not in paths]
        return paths if tips else None
