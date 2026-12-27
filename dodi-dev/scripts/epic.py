#!/usr/bin/env python3
"""An epic's branch and its pull request to the default branch.

  epic.py start EPIC              create origin's epic/<id> from the default branch and its folder,
                                  ../<repo>-epic-<EPIC>, if they are not there; prints both
  epic.py sync EPIC               merge the default branch into the epic branch
  epic.py pr EPIC BODY_FILE       open the pull request, once every ticket is merged and the branch is in sync
  epic.py checks EPIC             wait for the pull request's CI. Exit 0 green, 1 failing, 10 still running
  epic.py close EPIC              after the person merged it: mark the epic done, delete its branch and remove its folder

Run it anywhere in the repository. It never merges the pull request: only the person does.
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import track  # noqa: E402
from common import (Lock, Stop, default_branch, fetch, folder, follow, git, home, in_use, is_ancestor, main,  # noqa: E402
                    main_checkout, own_worktree, patience, read_json, ticket_id, write_json)
from land import gh, latest_pr, open_pr  # noqa: E402


def open_folder(repo, epic, branch):
    """The epic's own worktree, made or reused, and level with origin when nothing in it is in the way."""
    path = folder(repo, epic, "epic")
    if not own_worktree(path, repo, branch):
        git("worktree", "prune", cwd=repo)
        here = git("rev-parse", "--verify", "--quiet", "refs/heads/" + branch, cwd=repo, ok=None)
        new = [path, branch] if here else ["--track", "-b", branch, path, "origin/" + branch]
        git("worktree", "add", "--quiet", *new, cwd=repo)
    print("folder: " + path)
    left = follow(repo, epic, branch)
    if left:
        print(left)


def close_folder(repo, epic, branch, tip):
    """Remove the epic's folder and local branch; tip is the last commit origin had. False when the folder has to stay."""
    path = folder(repo, epic, "epic")
    if not os.path.isdir(path):
        return True
    why = in_use(path, repo, branch)
    if why:
        pass
    elif os.path.commonpath([os.path.realpath(os.getcwd()), path]) == path:
        why = "you are in it; run this again from %s" % repo
    elif git("merge-base", "--is-ancestor", "HEAD", tip, cwd=path, ok=None, raw=True).returncode:  # or tip is unknown here
        why = "it has commits that are not on origin"
    else:
        p = git("worktree", "remove", path, cwd=repo, ok=None, raw=True)
        why = p.stderr.strip()[-300:] if p.returncode else ""
    if why:
        print("%s and %s kept: %s" % (path, branch, why))
        return False
    git("branch", "-D", branch, cwd=repo)
    print("removed " + path)
    return True


def sync(repo, epic, branch, base):
    with Lock("land-%s-%s" % (repo, branch)):
        tip, upstream = fetch(repo, branch), fetch(repo, base)
        if is_ancestor(upstream, tip, repo):
            print("already in sync with %s" % base)
            return 0
        tree = folder(repo, epic, "sync")
        if own_worktree(tree, repo, ""):  # left by a sync that died
            git("worktree", "remove", "--force", tree, cwd=repo)
        git("worktree", "add", "--quiet", "--detach", tree, tip, cwd=repo)
        try:
            p = git("merge", "--no-edit", "-m", "Merge %s into %s" % (base, branch), upstream, cwd=tree, ok=None, raw=True)
            if p.returncode:
                files = git("diff", "--name-only", "--diff-filter=U", cwd=tree)
                print("%s conflicts with %s in:\n%s\nFile a repair ticket (track.py fix) whose plan says to merge "
                      "origin/%s into the ticket branch and keep both intents." % (base, branch, files or p.stderr, base))
                return 1
            git("push", "--quiet", "origin", "HEAD:refs/heads/" + branch, cwd=tree)
        finally:
            git("worktree", "remove", "--force", tree, cwd=repo)
        fetch(repo, branch)
        left = follow(repo, epic, branch)
    print("merged %s into %s" % (base, branch))
    if left:
        print(left)
    return 0


def pull_request(repo, branch, base):
    found = latest_pr(repo, branch, base)
    if not found:
        raise Stop("%s has no pull request" % branch)
    return found


def unmerged(repo, epic, branch, base):
    """Refuse to go on with an epic the person already merged, unless it has new tickets."""
    left = [c["identifier"] for c in track.children(epic) if track.stage_of(c) not in ("merged", "canceled")]
    if not left:
        found = latest_pr(repo, branch, base)
        if found and found["merged_at"]:
            raise Stop("the person already merged %s; run epic.py close %s" % (found["html_url"], epic))
    return left


def none_yet(head):
    """Minutes since this commit was first seen without any checks."""
    file = home("no-checks", head)
    first = read_json(file) or time.time()
    write_json(file, first)
    return (time.time() - first) / 60


def results(repo, sha):
    """(name, result) of every check on a commit; one name can report twice."""
    rows, page = [], 1
    while True:
        got = gh("commits/%s/check-runs?per_page=100&page=%d" % (sha, page), cwd=repo)
        rows += [(r["name"], (r["conclusion"] or "pending").upper()) for r in got["check_runs"]]
        if len(rows) >= got["total_count"] or not got["check_runs"]:
            break
        page += 1
    return rows + [(r["context"], r["state"].upper()) for r in gh("commits/%s/status?per_page=100" % sha, cwd=repo)["statuses"]]


def checks(repo, branch, base):
    end = time.time() + patience()
    while True:
        pr, head = pull_request(repo, branch, base), fetch(repo, branch)
        if gh("pulls/%d" % pr["number"], cwd=repo).get("mergeable_state") == "dirty":
            print("%s conflicts with %s; run epic.py sync" % (pr["html_url"], base))
            return 1
        # Until GitHub catches up with the last push, the pull request shows an older commit's results.
        state = results(repo, head) if pr["head"]["sha"] == head else []
        bad = sorted({n for n, s in state if s in ("FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE")})
        good = [n for n, s in state if s in ("SUCCESS", "NEUTRAL", "SKIPPED")]
        if bad:
            print("failing on %s: %s" % (pr["html_url"], ", ".join(bad)))
            return 1
        if state and len(good) == len(state):
            print("green: %s" % pr["html_url"])
            return 0
        if not state and none_yet(head) > 5:
            print("GitHub has started no checks for %s in 5 minutes; find out why, or ask the person if this repository has none" % pr["html_url"])
            return 1
        if time.time() >= end:
            print("%d of %d checks finished; run the same command again" % (len(good), len(state)))
            return 10
        time.sleep(15)


def run(argv):
    names = {"start": 1, "sync": 1, "pr": 2, "checks": 1, "close": 1}
    if not argv or len(argv) - 1 != names.get(argv[0], -1):
        print(__doc__)
        return 0 if argv[:1] in (["-h"], ["--help"]) else 2
    cmd, epic = argv[0], ticket_id(argv[1])
    track.same_repository(epic, track.comments(epic))
    repo = main_checkout()
    branch, base = "epic/" + epic.lower(), default_branch(repo)
    if cmd == "start":
        if track.APPROVED not in track.labels(track.issue(epic)):
            raise Stop("%s has no scope approval yet" % epic)
        unmerged(repo, epic, branch, base)
        if not fetch(repo, branch):
            git("push", "--quiet", "origin", "%s:refs/heads/%s" % (fetch(repo, base), branch), cwd=repo)
            fetch(repo, branch)
        print(branch)
        open_folder(repo, epic, branch)
        return 0
    if cmd == "sync":
        unmerged(repo, epic, branch, base)
        return sync(repo, epic, branch, base)
    if cmd == "checks":
        return checks(repo, branch, base)
    if cmd == "pr":
        left = unmerged(repo, epic, branch, base)
        if left:
            raise Stop("still open: %s" % ", ".join(left))
        if not is_ancestor(fetch(repo, base), fetch(repo, branch), repo):
            raise Stop("%s is behind %s; run epic.py sync %s first" % (branch, base, epic))
        item = track.issue(epic)
        with open(argv[2]) as f:
            body = f.read().strip() + "\n\nCloses %s" % epic
        url = open_pr(repo, branch, base, "%s: %s" % (epic, item["title"]), body)
        track.set_stage(epic, "pr-open")
        print(url)
        return 0
    pr = pull_request(repo, branch, base)
    if not pr["merged_at"]:
        raise Stop("%s is not merged; only the person merges it" % pr["html_url"])
    track.set_stage(epic, "merged")
    tip = fetch(repo, branch)
    gone = close_folder(repo, epic, branch, tip or pr["head"]["sha"])
    if gone and tip == pr["head"]["sha"]:  # nothing landed after the merge
        git("push", "--quiet", "origin", "--delete", branch, cwd=repo)
    print("%s is done" % epic)
    return 0


if __name__ == "__main__":
    main(run)
