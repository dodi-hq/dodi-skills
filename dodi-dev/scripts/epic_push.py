#!/usr/bin/env python3
"""The epic branch's remote tip, and the driver-serial push (KPR-798 §§ 4, 6).

One home for the fetch every mature-lane read of the epic branch takes: the
gate record's "is the cited SHA in the epic branch's remote tip" (mature_step,
§ 4) and the driver-serial push (epic-push.sh, § 6). The caller names the
repository, the remote and the epic branch explicitly; the branch is never
derived from an epic id. Every git answer is read through lane_records.py's
git forms (an object id, a ref name), so a torn or malformed answer is a
failed read, never a tip.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lane_records as lr  # noqa: E402  (the one read gate)


class GitFailed(ValueError):
    """A git read or write that failed or answered outside git's grammar."""


def git(repo, *args, check=True):
    """git -C <repo> <args>: (rc, stdout bytes, stderr text). With <check>, a
    non-zero exit raises GitFailed."""
    p = subprocess.run(["git", "-C", repo] + list(args), stdin=subprocess.DEVNULL, capture_output=True)
    if check and p.returncode != 0:
        raise GitFailed("git %s failed (%d): %s" % (args[0], p.returncode, p.stderr.decode("utf-8", "replace").strip()[:300]))
    return p.returncode, p.stdout, p.stderr.decode("utf-8", "replace")


def names(remote, branch):
    """The remote's name and the epic branch, each a name git can hold as a ref
    component (lane_records.ref_name): the tracking ref is
    refs/remotes/<remote>/<branch>."""
    lr.ref_name(remote, "the remote")
    lr.ref_name("refs/heads/" + branch, "the epic branch", full=True)
    return "refs/remotes/%s/%s" % (remote, branch)


def fetch_tip(repo, remote, branch):
    """Fetch <branch> from <remote> into <repo>'s refs/remotes/<remote>/<branch>
    and answer that tip, an object id. GitFailed when the fetch fails (a
    missing remote branch included) or the tip does not read."""
    track = names(remote, branch)
    git(repo, "fetch", "--quiet", "--no-tags", remote, "+refs/heads/%s:%s" % (branch, track))
    _, out, _ = git(repo, "rev-parse", "--verify", "-q", track + "^{commit}")
    try:
        return lr.oid_answer(out, "the epic branch's tip")
    except ValueError as e:
        raise GitFailed(str(e))


def commit_of(repo, hexname):
    """The one commit the hex object name <hexname> (7 to 64 digits) names in
    <repo>, resolved as an object, never as a ref. GitFailed for none,
    several or a failed read. A full object id is checked directly (one git
    read); an abbreviation goes through lib-git-refs.sh commit_of_hex, the one
    resolver of an abbreviated name."""
    if lr.GIT_OID.fullmatch(hexname):
        rc, out, _ = git(repo, "cat-file", "-t", hexname, check=False)
        if rc != 0 or out != b"commit\n":
            raise GitFailed("no commit %s in %s" % (hexname, repo))
        return hexname
    p = subprocess.run(["bash", "-c", 'source "$1"; cd "$2" && commit_of_hex "$3"', "commit_of",
                        os.path.join(HERE, "lib-git-refs.sh"), repo, hexname],
                       stdin=subprocess.DEVNULL, capture_output=True)
    if p.returncode != 0:
        raise GitFailed("no one commit %s in %s" % (hexname, repo))
    try:
        return lr.oid_answer(p.stdout, "the cited commit")
    except ValueError as e:
        raise GitFailed(str(e))


def contains(repo, tip, commit):
    """<commit> is in <tip>'s history: True or False; GitFailed when git cannot
    answer."""
    rc, _, err = git(repo, "merge-base", "--is-ancestor", commit, tip, check=False)
    if rc not in (0, 1):
        raise GitFailed("merge-base --is-ancestor failed (%d): %s" % (rc, err.strip()[:300]))
    return rc == 0


# --- § 6 the driver-serial epic-branch push --------------------------------------------
# Fetch the epic branch; if the lane's HEAD is in the fetched tip, push
# nothing and fast-forward the lane's branch to that tip; else rebase the
# lane's commits not on the remote onto the tip (a rebase that needs conflict
# resolution is aborted, restoring the worktree and branch: CONFLICT), check
# every named artifact is in the tree about to be pushed, and push
# non-forcing. KPR-1038: unpushed commits holding a merge (a main sync,
# `git merge origin/main`) are never rebased, since a rebase replays the
# merged side as new commits and the epic's merge-base with main stays old:
# they push fast-forward only, HEAD as it is, and a tip that is not in HEAD's
# history is REFUSED (merge the moved tip into the lane, or redo the sync on
# it, and run again). A push the remote rejects because the epic branch moved
# repeats the cycle, at most PUSH_ATTEMPTS times (CONTENDED past it). Never
# a force push, never creating the epic branch, never another worktree.
# Postcondition of every success: the lane's checked-out branch is at the
# printed SHA, the remote tip as last read (fetched or pushed).
PUSH_ATTEMPTS = 3
REFUSED, CONFLICT, CONTENDED = 2, 3, 4
# A push rejection that means the remote epic branch moved under this run.
MOVED = ("(fetch first)", "(non-fast-forward)", "(stale info)", "failed to update ref", "cannot lock ref",
         "incorrect old value")


class PushFailed(Exception):
    def __init__(self, code, why):
        Exception.__init__(self, why)
        self.code = code


def _head(wt):
    _, out, _ = git(wt, "rev-parse", "--verify", "-q", "HEAD^{commit}")
    return lr.oid_answer(out, "the lane's HEAD")


def _artifact_sha(wt, sha, rel):
    _, out, _ = git(wt, "log", "-1", "--format=%H", sha, "--", rel)
    return lr.oid_answer(out, "the last commit touching %s" % rel)


def _merge_in(wt, tip, head):
    """A merge commit is in <head>'s history and not in <tip>'s (the unpushed
    range tip..head): True or False; GitFailed when git cannot answer."""
    _, out, _ = git(wt, "rev-list", "--merges", "--max-count=1", "%s..%s" % (tip, head))
    if out == b"":
        return False
    lr.oid_answer(out, "the unpushed range's merge")
    return True


def _check_artifacts(wt, sha, artifacts):
    for a in artifacts:
        rc, _, _ = git(wt, "cat-file", "-e", "%s:%s" % (sha, a), check=False)
        if rc != 0:
            raise PushFailed(REFUSED, "artifact %s is not in the tree about to be pushed; nothing pushed" % a)


def push(wt, remote, branch, artifacts=()):
    """The push (§ 6): {pushed, sha, artifacts: [(path, sha)]}. PushFailed
    with REFUSED, CONFLICT or CONTENDED; GitFailed (REFUSED) for a git read
    that fails."""
    names(remote, branch)
    for a in artifacts:
        lr.tree_path(a, "an artifact path")
    rc, out, _ = git(wt, "symbolic-ref", "-q", "HEAD", check=False)
    if rc != 0:
        raise PushFailed(REFUSED, "the worktree has no branch checked out")
    local = lr.one_value(lr.strict(out, "the checked-out branch"), "the checked-out branch")
    lr.ref_name(local, "the checked-out branch", full=True)
    _, out, _ = git(wt, "status", "--porcelain=v1", "-z", "--untracked-files=no")
    dirt = lr.porcelain_status(lr.strict(out, "the status"))
    if not dirt:
        # Pre-PR r2 (finding 1): clean only when an independent second read
        # (lane_records.second_read, KPR-797's: tracked changes against HEAD)
        # agrees, so a status answer missing its one record never reads as
        # clean alone. Untracked paths are no tracked change: none are read.
        drc, dout, _ = git(wt, "diff", "--no-ext-diff", "--exit-code", "--name-only", "-z", "HEAD", "--", check=False)
        dirt = lr.second_read(drc, lr.strict(dout, "the changes"), "", what="the second read of the worktree")
    if dirt:
        raise PushFailed(REFUSED, "the worktree has an uncommitted tracked change; nothing pushed")
    for _ in range(PUSH_ATTEMPTS):
        try:
            tip = fetch_tip(wt, remote, branch)
        except GitFailed as e:
            raise PushFailed(REFUSED, "the epic branch does not fetch (a missing remote branch is pickup-epic's): %s" % e)
        head = _head(wt)
        if contains(wt, tip, head):
            git(wt, "merge", "--ff-only", "--quiet", tip)
            sha, pushed = tip, False
        else:
            if _merge_in(wt, tip, head):
                # KPR-1038: a merge in the unpushed range keeps its parents: no rebase, fast-forward only.
                if not contains(wt, head, tip):
                    raise PushFailed(REFUSED, "the unpushed commits hold a merge (a main sync) and the epic branch moved "
                                              "to %s, which is not in HEAD %s: a merge is never rebased; merge %s into "
                                              "the lane (or redo the sync on it) and run again; nothing pushed"
                                     % (tip, head, tip))
                sha = head
            else:
                rc, _, err = git(wt, "-c", "rebase.autoStash=false", "rebase", "--quiet", tip, check=False)
                if rc != 0:
                    git(wt, "rebase", "--abort", check=False)
                    if _head(wt) != head:
                        raise PushFailed(REFUSED, "the aborted rebase left HEAD off %s" % head)
                    raise PushFailed(CONFLICT, "the rebase onto %s needs conflict resolution (aborted; worktree and "
                                               "branch restored): a concurrency fault" % tip)
                sha = _head(wt)
            _check_artifacts(wt, sha, artifacts)
            rc, out, err = git(wt, "push", "--porcelain", remote,
                               "%s:refs/heads/%s" % (sha, branch), check=False)
            text = out.decode("utf-8", "replace") + err
            if rc != 0:
                if any(m in text for m in MOVED):
                    continue  # the remote moved between fetch and push: fetch and rebase (or refuse a merge) again
                raise PushFailed(REFUSED, "the push failed: %s" % text.strip()[:300])
            git(wt, "update-ref", "refs/remotes/%s/%s" % (remote, branch), sha)
            pushed = sha != tip
        _check_artifacts(wt, sha, artifacts)
        if _head(wt) != sha:
            raise PushFailed(REFUSED, "the lane is not at the printed SHA")
        return {"pushed": pushed, "sha": sha, "artifacts": [(a, _artifact_sha(wt, sha, a)) for a in artifacts]}
    raise PushFailed(CONTENDED, "the remote moved on each of %d attempts: contended, a blocker" % PUSH_ATTEMPTS)


def main(argv):
    try:
        argv = lr.gate_args(argv)
        f, i = {"--artifact": []}, 0
        while i < len(argv):
            k = argv[i]
            if k not in ("--worktree", "--remote", "--branch", "--artifact") or i + 1 >= len(argv) \
                    or (k != "--artifact" and k in f):
                raise ValueError("usage: epic-push.sh --worktree <dir> --remote <name> --branch <epic branch> "
                                 "[--artifact <path>]...")
            if k == "--artifact":
                f[k].append(argv[i + 1])
            else:
                f[k] = argv[i + 1]
            i += 2
        if not all(k in f for k in ("--worktree", "--remote", "--branch")):
            raise ValueError("--worktree, --remote and --branch are required")
        a = push(lr.path(f["--worktree"], "--worktree"), f["--remote"], f["--branch"], f["--artifact"])
    except PushFailed as e:
        print("epic-push: %s" % e, file=sys.stderr)
        return e.code
    except ValueError as e:  # usage, the read gate, a git answer that does not read (GitFailed)
        print("epic-push: %s" % e, file=sys.stderr)
        return REFUSED
    print("\n".join(["pushed=%s" % ("yes" if a["pushed"] else "no"), "sha=%s" % a["sha"]]
                    + ["artifact=%s %s" % (sha, p) for p, sha in a["artifacts"]]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
