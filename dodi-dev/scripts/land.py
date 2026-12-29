#!/usr/bin/env python3
"""Land the finished ticket in this worktree. Run it in the worktree, with no arguments.

An epic's ticket is squashed onto its epic branch. A ticket with no epic gets a pull request to the branch the
repository names (merge_into in .dodi-dev.json, else the default branch), which only the person merges. Nothing
here ever writes to either. A red full run's repair gets the label integration-fix on a pull request to merge_into.
Needs every code review and a CI pass on this exact commit.
Exit: 0 landed; 1 refused (the reason is printed); 4 a conflict is waiting in the worktree: resolve it, finish
the rebase or merge, then run ci.py, review.py and land.py again; 5 brought up to date: run ci.py, then land.py.
"""
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ci  # noqa: E402
import review  # noqa: E402
import track  # noqa: E402
from common import (Lock, Stop, default_branch, dirty, fetch, follow, git, holds, home, is_ancestor, main, main_checkout, merge_branch,  # noqa: E402
                    patch_id, write_json)


def gh(path, *args, cwd):
    """One GitHub REST call. Cloud sessions refuse `gh pr`, which uses GraphQL."""
    p = subprocess.run(["gh", "api", "repos/{owner}/{repo}/" + path, *args], cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if p.returncode:
        raise Stop("GitHub refused %s: %s" % (path.split("?")[0], (p.stderr.strip() or p.stdout.strip())[-500:]), 2)
    return json.loads(p.stdout)


def latest_pr(cwd, branch, base, state="all"):
    """The branch's newest pull request to base, or None."""
    found = gh("pulls?head={owner}:%s&base=%s&state=%s&per_page=1" % (branch, base, state), cwd=cwd)
    return found[0] if found else None


def open_pr(cwd, branch, base, title, body, labels=()):
    """The branch's open pull request, created when there is none, with these labels added."""
    pr = latest_pr(cwd, branch, base, "open") or gh(
        "pulls", "-f", "head=" + branch, "-f", "base=" + base, "-f", "title=" + title, "-f", "body=" + body, cwd=cwd)
    if labels:  # GitHub's create call takes none
        gh("issues/%d/labels" % pr["number"], *[a for name in labels for a in ("-f", "labels[]=" + name)], cwd=cwd)
    return pr["html_url"]


def bring_up_to_date(cwd, repo, target, tip):
    """Put the ticket on top of the target's tip. A branch that merges another branch in is merged, never rebased."""
    how = ["merge", "--no-edit", tip] if carries(cwd, repo, tip) else ["rebase", tip]
    p = git(*how, cwd=cwd, ok=None, raw=True)
    if p.returncode:
        files = git("diff", "--name-only", "--diff-filter=U", cwd=cwd)
        if not files:
            raise Stop("git %s failed: %s" % (how[0], (p.stderr or p.stdout).strip()[-500:]), 2)
        print("%s onto %s stopped on conflicts in:\n%s" % (how[0], target, files))
        return 4
    print("brought up to date with %s; run ci.py, then land.py" % target)
    return 5


def carries(cwd, repo, tip):
    """The branch brings commits of the merge or default branch that the target does not have yet: a sync ticket."""
    upstreams = {fetch(repo, b) for b in (merge_branch(repo), default_branch(repo))}
    shared = [b for u in upstreams for b in git("merge-base", "--all", u, "HEAD", cwd=cwd).splitlines()]
    return not all(is_ancestor(b, tip, cwd) for b in shared)


def run(argv):
    if argv:
        print(__doc__)
        return 0 if argv[0] in ("-h", "--help") else 2
    cwd = git("rev-parse", "--show-toplevel")
    ticket, repo = ci.ticket_here(cwd), main_checkout(cwd)
    if dirty(cwd):
        raise Stop("commit your changes first")
    item, head = track.issue(ticket), git("rev-parse", "HEAD", cwd=cwd)
    target, tip = review.base_of(item, repo)
    mark = "Landed-From: %s %s" % (ticket, head)
    with Lock("land-%s-%s" % (repo, target)):
        tip = fetch(repo, target)
        landed = git("log", "-1", "--format=%H", "--fixed-strings", "--grep", mark, tip, cwd=cwd)
        if not landed:
            if not is_ancestor(tip, head, cwd):
                return bring_up_to_date(cwd, repo, target, tip)
            if not ci.passed(ticket, head):
                raise Stop("no CI pass recorded for this commit; run ci.py")
            notes, subject = track.comments(ticket), patch_id(tip, head, cwd)
            for kind in ("code", "code-coherence"):
                if not track.approved(notes, kind, subject):
                    raise Stop("this change has no approved %s review; run review.py %s code" % (kind, ticket))
            branch = git("branch", "--show-current", cwd=cwd)
            if not item["parent"]:
                pushed = fetch(repo, branch)
                if pushed and not holds(cwd, branch, pushed):
                    raise Stop("origin/%s has commits this branch does not; merge them in first" % branch)
                git("push", "--quiet", "--force-with-lease=%s:%s" % (branch, pushed or ""), "origin", "HEAD:refs/heads/" + branch, cwd=cwd)
                repair = track.REPAIR in track.labels(item) and target != default_branch(repo)  # nothing holds the default branch
                url = open_pr(cwd, branch, target, "%s: %s" % (ticket, item["title"]), "Part of %s\n\nReviews are on the ticket." % ticket,
                              [track.REPAIR] if repair else [])
                track.set_stage(ticket, "pr-open")
                print("ready for the person to merge: " + url)
                return 0
            if not target.startswith("epic/") or target in (merge_branch(repo), default_branch(repo)):
                raise Stop("refusing to write to %s" % target, 2)
            parents = ["-p", tip] + (["-p", head] if carries(cwd, repo, tip) else [])
            landed = git("commit-tree", head + "^{tree}", *parents, "-m", "%s: %s" % (ticket, item["title"]), "-m", mark, cwd=cwd)
            git("push", "--quiet", "origin", "%s:refs/heads/%s" % (landed, target), cwd=cwd)  # refused if the branch moved
            if not is_ancestor(landed, fetch(repo, target), cwd):
                raise Stop("the push did not reach %s; run land.py again" % target, 2)
        track.set_stage(ticket, "merged")
        write_json(home("landed", ticket + ".json"), {"head": head, "commit": landed, "target": target})
        left = follow(repo, item["parent"]["identifier"], target) if item["parent"] else None
    print("landed %s on %s as %s" % (ticket, target, landed[:12]))
    if left:
        print(left)
    return 0


if __name__ == "__main__":
    main(run)
