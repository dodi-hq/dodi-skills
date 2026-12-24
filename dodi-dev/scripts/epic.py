#!/usr/bin/env python3
"""An epic's branch and its pull request to the default branch.

  epic.py start EPIC              create origin's epic/<id> from the default branch, if it is not there
  epic.py sync EPIC               merge the default branch into the epic branch
  epic.py pr EPIC BODY_FILE       open the pull request, once every ticket is merged and the branch is in sync
  epic.py checks EPIC             wait for the pull request's CI. Exit 0 green, 1 failing, 10 still running
  epic.py close EPIC              after the person merged it: mark the epic done and delete its branch

Run it anywhere in the repository. It never merges the pull request: only the person does.
"""
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import track  # noqa: E402
from common import (Lock, Stop, default_branch, fetch, git, is_ancestor, lane_worktree, main, main_checkout, patience,  # noqa: E402
                    home, read_json, ticket_id, write_json)
from land import gh, open_pr  # noqa: E402


def sync(repo, epic, branch, base):
    with Lock("land-%s-%s" % (repo, branch)):
        tip, upstream = fetch(repo, branch), fetch(repo, base)
        if is_ancestor(upstream, tip, repo):
            print("already in sync with %s" % base)
            return 0
        tree = lane_worktree(repo, epic, "sync")
        if os.path.exists(tree):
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
    print("merged %s into %s" % (base, branch))
    return 0


def latest_pr(repo, branch, base):
    found = json.loads(gh("pr", "list", "--head", branch, "--base", base, "--state", "all", "--limit", "1",
                          "--json", "url,state,headRefOid", cwd=repo))
    return found[0] if found else None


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
        if found and found["state"] == "MERGED":
            raise Stop("the person already merged %s; run epic.py close %s" % (found["url"], epic))
    return left


def none_yet(head):
    """Minutes since this commit was first seen without any checks."""
    file = home("no-checks", head)
    first = read_json(file) or time.time()
    write_json(file, first)
    return (time.time() - first) / 60


def checks(repo, branch, base):
    end = time.time() + patience()
    while True:
        pr = pull_request(repo, branch, base)
        head, view = fetch(repo, branch), json.loads(gh("pr", "view", pr["url"], "--json", "statusCheckRollup,mergeable", cwd=repo))
        if view.get("mergeable") == "CONFLICTING":
            print("%s conflicts with %s; run epic.py sync" % (pr["url"], base))
            return 1
        rows = view["statusCheckRollup"]
        if pr["headRefOid"] != head:
            rows = []  # GitHub has not caught up with the last push, so these are an older commit's results
        state = [(" / ".join(filter(None, (r.get("workflowName"), r.get("name") or r.get("context")))),
                  (r.get("conclusion") or r.get("state") or "PENDING").upper()) for r in rows]  # one name can report twice
        bad = sorted({n for n, s in state if s in ("FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE")})
        good = [n for n, s in state if s in ("SUCCESS", "NEUTRAL", "SKIPPED")]
        if bad:
            print("failing on %s: %s" % (pr["url"], ", ".join(bad)))
            return 1
        if state and len(good) == len(state):
            print("green: %s" % pr["url"])
            return 0
        if not state and none_yet(head) > 5:
            print("GitHub has started no checks for %s in 5 minutes; find out why, or ask the person if this repository has none" % pr["url"])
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
    repo = main_checkout()
    branch, base = "epic/" + epic.lower(), default_branch(repo)
    if cmd == "start":
        if track.APPROVED not in track.labels(track.issue(epic)):
            raise Stop("%s has no scope approval yet" % epic)
        unmerged(repo, epic, branch, base)
        if not fetch(repo, branch):
            git("push", "--quiet", "origin", "%s:refs/heads/%s" % (fetch(repo, base), branch), cwd=repo)
        print(branch)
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
    if pr["state"] != "MERGED":
        raise Stop("%s is %s; only the person merges it" % (pr["url"], pr["state"]))
    track.set_stage(epic, "merged")
    if fetch(repo, branch) == pr["headRefOid"]:  # nothing landed after the merge
        git("push", "--quiet", "origin", "--delete", branch, cwd=repo)
    print("%s is done" % epic)
    return 0


if __name__ == "__main__":
    main(run)
