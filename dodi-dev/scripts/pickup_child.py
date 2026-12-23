#!/usr/bin/env python3
"""pickup-child.sh's mechanic (KPR-799 § 5): a ready child's branch and
worktree, cut from the fetched epic tip, and its dispatch manifest started.

Reads come first: readiness (dispatch-eligible.sh, its plain form), then
every git fact the pickup decides on, through the shared readers
(git_reads.py, § 9), every ref fully qualified. The fetch of the epic branch
(and of the named branch, when origin holds it) is the one earlier write, and
it touches only remote-tracking refs. A refusal writes nothing else (exit 1,
a reason= line each); a failed read exits 2 with nothing written; a failure
after the first write undoes every write this run made (a created branch and
worktree removed, a moved branch restored with its worktree as found) and
exits 2. Never: a push, a PR, the epic worktree, another worktree.
"""
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import epic_step_gather as gather  # noqa: E402  (the owning-script rule: script(), ELIGIBLE, REFUSAL)
import git_reads as gr  # noqa: E402
import lane_records as lr  # noqa: E402

USAGE = ("usage: pickup-child.sh <ticket> --repo <abs> --epic-branch <b> --branch <name> --run <run> "
         "[--worktree <abs>]")
TICKET = re.compile(r"[A-Za-z][A-Za-z0-9]*-[0-9]+")
_NAME_PART = r"[a-z0-9][a-z0-9._-]*"
PROTECTED = ("main", "master")


class Refused(Exception):
    def __init__(self, reasons):
        super().__init__("; ".join(reasons))
        self.reasons = reasons


def branch_form(branch, ticket):
    """The PM system's suggested name (Linear's branchName): `<user>/<ticket
    lowercased>[-<slug>]`, lowercase ASCII, a name git can hold, never an
    `epic/`, `main` or `master` name. The ticket carried by
    git_reads.names_ticket, the rule every ticket-named read shares."""
    t = lr.ascii_lower(ticket)
    if not re.fullmatch(r"%s/%s(?:-%s)?" % (_NAME_PART, re.escape(t), _NAME_PART), branch):
        return False
    return branch.split("/")[0] not in ("epic",) + PROTECTED and gr.names_ticket(branch, ticket) \
        and lr.is_ref_name("refs/heads/" + branch, full=True)


def parse(argv):
    if not argv or not TICKET.fullmatch(argv[0]):
        raise gr.Exit(2, USAGE)
    ticket, o, i = argv[0].upper(), {}, 1
    while i < len(argv):
        f = argv[i]
        if f not in ("--repo", "--epic-branch", "--branch", "--run", "--worktree") or i + 1 >= len(argv) or f in o:
            raise gr.Exit(2, USAGE)
        o[f] = argv[i + 1]
        i += 2
    if any(f not in o for f in ("--repo", "--epic-branch", "--branch", "--run")):
        raise gr.Exit(2, USAGE)
    if not lr.well_formed_id(o["--run"]):
        raise gr.Exit(2, "pickup-child: --run must be one id: %r" % o["--run"])
    for f in ("--repo", "--worktree"):
        if f in o and not os.path.isabs(o[f]):
            raise gr.Exit(2, "pickup-child: %s must be an absolute path: %r" % (f, o[f]))
    return ticket, o


def inside(path, root):
    path, root = os.path.realpath(path), os.path.realpath(root)
    return path == root or path.startswith(root.rstrip(os.sep) + os.sep)


class Pickup:
    def __init__(self, ticket, o):
        self.ticket, self.o = ticket, o
        self.repo, self.epic, self.branch = o["--repo"], o["--epic-branch"], o["--branch"]
        self.r = gr.Reader("pickup-child")
        self.undo = []  # (description, argv) run in reverse on a failure after the first write

    # --- reads ------------------------------------------------------------------------
    def names(self):
        refused = []
        if not branch_form(self.branch, self.ticket):
            refused.append("branch-name: %s is no <user>/%s-<slug> name (lowercase ASCII, never epic/, main or "
                           "master)" % (self.branch, lr.ascii_lower(self.ticket)))
        if self.epic in PROTECTED or not lr.is_ref_name("refs/heads/" + self.epic, full=True) or self.epic == self.branch:
            refused.append("epic-branch: %s is no epic branch (never main or master, never the child's)" % self.epic)
        if refused:
            raise Refused(refused)

    def eligible(self):
        rc, out = gather.script("dispatch-eligible.sh", self.ticket, ok=(0, 1))
        reasons = [l for l in out.splitlines() if l.strip()]
        m = gather.ELIGIBLE.fullmatch(out[:-1] if out.endswith("\n") else out) if rc == 0 else None
        if rc == 0 and not (m and m.group(1) == self.ticket and not m.group(2)):
            raise gr.Exit(2, "pickup-child: an unreadable dispatch-eligible.sh answer for %s: %r" % (self.ticket, out[:200]))
        if rc == 1:
            if not reasons or not all(gather.REFUSAL.fullmatch(x) for x in reasons):
                raise gr.Exit(2, "pickup-child: an unreadable dispatch-eligible.sh refusal for %s: %r"
                              % (self.ticket, out[:200]))
            raise Refused(["not-eligible: %s" % x for x in reasons])

    def on_origin(self, branch):
        """Origin's tip of refs/heads/<branch>, or None when origin holds no such
        branch (ls-remote --exit-code's exit 2), by lane_records.ls_remote."""
        ref = "refs/heads/%s" % branch
        rc, out = self.r.git(self.repo, "ls-remote", "--exit-code", "--heads", "origin", ref, whole=True)
        try:
            rows = lr.ls_remote(out, rc)
        except ValueError as e:
            self.r.fail("an unreadable ls-remote answer for %s: %s" % (branch, e))
        tips = [x[0] for x in rows if x[1] == ref]
        return tips[0] if tips else None

    def fetch(self, branch):
        """The one write before the reads end: origin's branch into its
        remote-tracking ref only."""
        rc, _ = self.r.git(self.repo, "fetch", "--quiet", "--no-tags", "origin",
                           "+refs/heads/%s:refs/remotes/origin/%s" % (branch, branch))
        if rc != 0:
            self.r.fail("cannot fetch origin's %s" % branch)
        return self.r.oid(self.repo, "origin's %s" % branch, "rev-parse", "--verify",
                          "refs/remotes/origin/%s^{commit}" % branch)

    def read(self):
        """Every deciding fact, before any write but the fetch."""
        if self.on_origin(self.epic) is None:
            raise Refused(["epic-branch: origin holds no %s" % self.epic])
        f = {"base": self.fetch(self.epic)}
        f["origin"] = self.fetch(self.branch) if self.on_origin(self.branch) is not None else None
        f["local"] = (self.r.oid(self.repo, "the local %s" % self.branch, "rev-parse", "--verify",
                                 "refs/heads/%s^{commit}" % self.branch)
                      if self.r.has(self.repo, "the local %s" % self.branch, "refs/heads/%s" % self.branch) else None)
        stanzas = self.r.worktrees(self.repo)
        main = stanzas[0]["path"]
        default = os.path.join(os.path.dirname(main.rstrip(os.sep)),
                               "%s-%s" % (os.path.basename(main.rstrip(os.sep)), lr.ascii_lower(self.ticket)))
        f["worktree"] = self.o.get("--worktree", default)
        f["registered"] = self.r.worktree_of(self.repo, self.branch)
        branches = self.r.branches(self.repo)
        if branches is None:
            self.r.fail("an unreadable branch list")
        f["other"] = sorted({b for b in branches.values() if b != self.branch and gr.names_ticket(b, self.ticket)})
        refused = []
        for tip, where in ((f["local"], "local"), (f["origin"], "origin")):
            if tip is not None and not self.r.test(self.repo, "whether %s's %s carries work" % (where, self.branch),
                                                   "merge-base", "--is-ancestor", tip, f["base"]):
                refused.append("branch-has-work: %s's %s holds commits past the epic tip %s" % (where, self.branch, f["base"]))
        wt = f["worktree"]
        # Pre-PR r1 (finding 2): nesting is refused for a reused registered
        # worktree too; only its own stanza is no nesting of it. Pre-PR r2
        # (finding 2): never the primary checkout's stanza (the first): the
        # repository directory itself, or any path inside it, is no child
        # worktree, even with the primary checkout on the child branch.
        for k, w in enumerate(stanzas):
            if inside(wt, w["path"]) and not (k > 0 and f["registered"] is not None
                                              and os.path.realpath(w["path"]) == os.path.realpath(f["registered"])):
                refused.append("worktree-nested: %s lies inside the worktree %s" % (wt, w["path"]))
        if f["registered"] is not None:
            dirt = self.r.dirty_paths(f["registered"])
            if dirt:
                refused.append("worktree-dirty: %s holds %s" % (f["registered"], ",".join(dirt[:20])))
            if os.path.realpath(f["registered"]) != os.path.realpath(wt):
                refused.append("worktree-elsewhere: %s is checked out at %s, not %s" % (self.branch, f["registered"], wt))
        else:
            if os.path.lexists(wt):
                refused.append("worktree-exists: %s exists and is not %s's worktree" % (wt, self.branch))
        if refused:
            raise Refused(refused)
        return f

    # --- writes -----------------------------------------------------------------------
    def write(self, repo, *args):
        rc, _ = self.r.git(repo, *args)
        if rc != 0:
            raise gr.Exit(2, "pickup-child: git %s failed (exit %d)" % (" ".join(args), rc))

    def apply(self, f):
        """Pre-PR r1 (finding 1): each undo step is registered before the write
        it undoes, so a raise after the write landed (its answer unreadable,
        say) still restores it. Each step carries a guard read (whether its
        write landed); a guard that cannot read runs the step, and every step
        is compare-and-swap safe when its write never landed."""
        base, wt, ref = f["base"], f["worktree"], "refs/heads/%s" % self.branch

        def tip():
            what = "the local %s" % self.branch
            return self.r.oid(self.repo, what, "rev-parse", "--verify", ref + "^{commit}") \
                if self.r.has(self.repo, what, ref) else None

        if f["registered"] is not None:
            if f["local"] != base:
                self.undo.append((wt, ("reset", "--quiet", "--keep", f["local"]),
                                  lambda: self.r.oid(wt, "the worktree's HEAD", "rev-parse", "--verify", "HEAD") != f["local"]))
                self.write(wt, "merge", "--ff-only", "--quiet", base)
        else:
            if f["local"] is None:
                self.undo.append((self.repo, ("update-ref", "-d", ref, base), lambda: tip() is not None))
                self.write(self.repo, "update-ref", ref, base, "")  # created only if absent
            elif f["local"] != base:
                self.undo.append((self.repo, ("update-ref", ref, f["local"], base), lambda: tip() != f["local"]))
                self.write(self.repo, "update-ref", ref, base, f["local"])
            # Undone before the branch (reverse order); the path was absent at the read.
            self.undo.append((self.repo, ("worktree", "remove", "--force", wt), lambda: os.path.lexists(wt)))
            self.write(self.repo, "worktree", "add", "--quiet", wt, self.branch)
        manifest = os.path.join(wt, ".keepur", "dispatch-manifest-%s.jsonl" % self.o["--run"])
        if f["registered"] is not None:
            # A reused worktree is restored as found: the manifest, and its
            # directory when this run creates it, are removed on a failure.
            cache = os.path.dirname(manifest)
            self.undo.append((None, cache if not os.path.lexists(cache) else manifest if not os.path.lexists(manifest)
                              else None, None))
        r = subprocess.run(["bash", os.path.join(HERE, "manifest-append.sh"), "init", "--manifest", manifest],
                           capture_output=True, text=True)
        if r.returncode != 0:
            sys.stderr.write(r.stderr)
            raise gr.Exit(2, "pickup-child: manifest-append.sh init failed (exit %d)" % r.returncode)
        # The postcondition: the worktree clean at base, read again.
        if self.r.oid(wt, "the worktree's HEAD", "rev-parse", "--verify", "HEAD") != base or self.r.dirty_paths(wt):
            raise gr.Exit(2, "pickup-child: the worktree %s is not clean at %s after the pickup" % (wt, base))
        return manifest

    def rollback(self):
        """Every registered step, newest first; one that fails or raises is
        reported and the rest still run."""
        for repo, step, landed in reversed(self.undo):
            if repo is None:
                try:
                    if step is not None and os.path.isdir(step):
                        shutil.rmtree(step, ignore_errors=True)
                    elif step is not None and os.path.lexists(step):
                        os.remove(step)
                except OSError:
                    sys.stderr.write("pickup-child: could not remove %s; remove it by hand\n" % step)
                continue
            try:
                if not landed():
                    continue  # its write never landed: nothing to undo
            except Exception:  # noqa: BLE001  a guard that cannot read runs the step
                pass
            try:
                rc, _ = self.r.git(repo, *step)
            except Exception:  # noqa: BLE001  an unreadable undo answer is no stop to the rest
                rc = None
            if rc != 0:
                sys.stderr.write("pickup-child: could not undo `git %s` in %s; restore it by hand\n"
                                 % (" ".join(step), repo))


def main(argv):
    try:
        argv = lr.gate_args(argv)
        ticket, o = parse(argv)
        p = Pickup(ticket, o)
        try:
            p.names()
            p.eligible()
            f = p.read()
        except Refused as e:
            print("\n".join("reason=%s" % x for x in e.reasons))
            return 1
        try:
            manifest = p.apply(f)
        except BaseException:
            p.rollback()
            raise
        print("\n".join(["branch=%s" % p.branch, "worktree=%s" % f["worktree"], "base=%s" % f["base"],
                         "manifest=%s" % manifest,
                         "reused=%s" % ("yes" if f["local"] is not None or f["origin"] is not None else "no"),
                         "other-branch=%s" % (",".join(f["other"]) or "-")]))
        return 0
    except gr.Exit as e:
        if e.msg:
            print(e.msg, file=sys.stderr)
        return e.code
    except ValueError as e:  # the read gate: no answer
        print("pickup-child: %s" % e, file=sys.stderr)
        return 2
    except Exception as e:  # noqa: BLE001  an unforeseen failure is a failed read, never an answer
        print("pickup-child: a failed read: %r" % (e,), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
