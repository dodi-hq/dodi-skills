#!/usr/bin/env python3
"""An epic's branch and its pull request to the branch the repository names.

  epic.py start EPIC              create origin's epic/<id> from the default branch and its folder,
                                  ../<repo>-epic-<EPIC>, if they are not there; prints both
  epic.py sync EPIC               merge the branch its pull request goes to into the epic branch
  epic.py pr EPIC BODY_FILE       open the pull request, once every ticket is merged and the branch is in sync
  epic.py checks EPIC             wait for the pull request's CI. Exit 0 green, 1 failing, 10 still running
  epic.py close EPIC              after the person merged it: mark the epic done, delete its branch and remove its folder
  epic.py target                  where pull requests go, and what the full run last said about that branch.
                                  Exit 1 when it is red, with the line that files the repair

Pull requests go to merge_into in the default branch's .dodi-dev.json, else to the default branch. An open one
keeps its own target. Run it anywhere in the repository. It never merges the pull request: only the person does.
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import track  # noqa: E402
from common import (Lock, Stop, default_branch, fetch, folder, follow, git, home, in_use, is_ancestor, main,  # noqa: E402
                    main_checkout, merge_branch, own_worktree, patience, read_json, repo_settings, repository, ticket_id, write_json)
from land import gh, open_pr  # noqa: E402

RED = ("FAILURE", "ERROR", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED")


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


def aim(repo, branch, named):
    """(the branch the epic's pull request goes to, its newest pull request or None). An open one keeps its own target."""
    found = gh("pulls?head={owner}:%s&state=all&per_page=100" % branch, cwd=repo)
    found = [p for p in found if p["base"]["ref"] in (named, default_branch(repo))]
    opened = [p for p in found if p.get("state") == "open"]
    return (opened[0]["base"]["ref"], opened[0]) if opened else (named, found[0] if found else None)


def existing(repo, branch, named, pr):
    if not pr:
        raise Stop("%s has no pull request into %s" % (branch, " or ".join(dict.fromkeys((named, default_branch(repo))))))
    return pr


def unmerged(repo, epic, branch, pr):
    """Refuse to go on with an epic the person already merged, unless it has new tickets or their work."""
    left = [c["identifier"] for c in track.children(epic) if track.stage_of(c) not in ("merged", "canceled")]
    if not left and pr and pr["merged_at"] and fetch(repo, branch) in (None, pr["head"]["sha"]):
        raise Stop("the person already merged %s; run epic.py close %s" % (pr["html_url"], epic))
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


def full_run(rules):
    """The check that carries the full run's verdict on the merge branch, or None when the repository names none."""
    return rules.get("full_run") if rules.get("merge_into") else None


def judge(repo, pr, base, head, state):
    """(exit code, what to say) for the epic's own checks."""
    url = pr["html_url"]
    if gh("pulls/%d" % pr["number"], cwd=repo).get("mergeable_state") == "dirty":
        return 1, "%s conflicts with %s; run epic.py sync" % (url, base)
    bad = sorted({n for n, s in state if s in RED + ("CANCELLED",)})
    good = [n for n, s in state if s in ("SUCCESS", "NEUTRAL", "SKIPPED")]
    if bad:
        return 1, "failing on %s: %s" % (url, ", ".join(bad))
    if state and len(good) == len(state):
        return 0, "green: %s" % url
    if not state and none_yet(head) > 5:
        return 1, "GitHub has started no checks for %s in 5 minutes; find out why, or ask the person if this repository has none" % url
    return 10, "%d of %d checks finished; run the same command again" % (len(good), len(state))


def checks(repo, branch, named, whole):
    end = time.time() + patience()
    while True:
        base, pr = aim(repo, branch, named)
        existing(repo, branch, named, pr)
        head = fetch(repo, branch)
        # Until GitHub catches up with the last push, the pull request shows an older commit's results.
        state = results(repo, head) if pr["head"]["sha"] == head else []
        code, said = judge(repo, pr, base, head, [(n, s) for n, s in state if n != whole])
        if code != 10 or time.time() >= end:
            print(said)
            if any(n == whole and s != "SUCCESS" for n, s in state):  # the merge branch's state, not this epic's
                print("merges into %s are held by %s; run epic.py target" % (base, whole))
            return code
        time.sleep(15)


def target(repo):
    """Say where pull requests go, and the newest verdict of the full run there."""
    rules = repo_settings(repo)
    branch, whole = merge_branch(repo, rules), full_run(rules)
    print("pull requests go to %s" % branch)
    if not whole:
        print("there is no full run to read: .dodi-dev.json does not name both merge_into and full_run")
        return 0
    # First parents only: a merged pull request's own commits can carry the same check as a hold, not a test result.
    for sha in git("rev-list", "--first-parent", "-n", "50", "origin/" + branch, cwd=repo).splitlines():
        said = {s for n, s in results(repo, sha) if n == whole}
        at = git("log", "-1", "--format=%h %s", sha, cwd=repo)
        if said.intersection(RED):
            since = git("log", "--first-parent", "--format=  %h %s", "%s..origin/%s" % (sha, branch), cwd=repo)
            print("red: %s failed at %s" % (whole, at))
            print("merged since:\n" + since if since else "nothing was merged since")
            print("Unless its repair is already filed or merged, file it:\n  track.py fix %s \"Repair %s in %s\" COMPLEXITY FILE" % (
                os.environ.get("DODI_TEAM", "DOD"), branch, repository(repo).split("/")[-1]))
            return 1
        if "SUCCESS" in said:
            print("green: %s passed at %s" % (whole, at))
            return 0
    print("no verdict yet from %s" % whole)
    return 0


def run(argv):
    names = {"start": 1, "sync": 1, "pr": 2, "checks": 1, "close": 1, "target": 0}
    if not argv or len(argv) - 1 != names.get(argv[0], -1):
        print(__doc__)
        return 0 if argv[:1] in (["-h"], ["--help"]) else 2
    if argv[0] == "target":
        return target(main_checkout())
    cmd, epic = argv[0], ticket_id(argv[1])
    track.same_repository(epic, track.comments(epic))
    repo = main_checkout()
    rules = repo_settings(repo)
    branch, named = "epic/" + epic.lower(), merge_branch(repo, rules)
    if cmd == "start" and track.APPROVED not in track.labels(track.issue(epic)):
        raise Stop("%s has no scope approval yet" % epic)
    if cmd == "checks":
        return checks(repo, branch, named, full_run(rules))
    base, pr = aim(repo, branch, named)
    if cmd == "start":
        unmerged(repo, epic, branch, pr)
        if not fetch(repo, branch):  # from the default branch, the last state known to be good
            git("push", "--quiet", "origin", "%s:refs/heads/%s" % (fetch(repo, default_branch(repo)), branch), cwd=repo)
            fetch(repo, branch)
        print(branch)
        open_folder(repo, epic, branch)
        return 0
    if cmd == "sync":
        unmerged(repo, epic, branch, pr)
        return sync(repo, epic, branch, base)
    if cmd == "pr":
        left = unmerged(repo, epic, branch, pr)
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
    if not existing(repo, branch, named, pr)["merged_at"]:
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
