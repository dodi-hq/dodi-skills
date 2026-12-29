#!/usr/bin/env python3
"""An epic's branch and its pull request to the branch the repository names.

  epic.py start EPIC              create origin's epic/<id> from the default branch and its folder,
                                  ../<repo>-epic-<EPIC>, if they are not there; prints both
  epic.py sync EPIC               merge the branch its pull request goes to into the epic branch
  epic.py pr EPIC BODY_FILE [-- COMMAND...]
                                  once every ticket is merged: sync, run the short check on the result, then
                                  open the pull request. COMMAND is for a repository with no "ci" command, as
                                  in ci.py. Exit 0 opened, 1 refused (conflict, failed check), 10 still
                                  checking, run the same command again
  epic.py checks EPIC             wait for the pull request's CI. Exit 0 green, 1 failing, 10 still running. Into
                                  merge_into, only the commit status "Quick check (<that branch>)" counts
  epic.py close EPIC              after the person merged it: mark the epic done, delete its branch and remove its folder
  epic.py target                  where pull requests go, and what the full run last said about that branch.
                                  Exit 1 when it is red, with the line that files the repair

Pull requests go to merge_into in the default branch's .dodi-dev.json, else to the default branch. An open one
keeps its own target. Run it anywhere in the repository. It never merges the pull request: only the person does.
"""
import json
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ci  # noqa: E402
import track  # noqa: E402
from common import (Lock, Stop, default_branch, end_jobs, fetch, folder, follow, git, home, in_use, is_ancestor, long_wait, main,  # noqa: E402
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


def repairs(epic, title):
    """Whether a ticket's title is that of the repair for this epic's sync conflict, whatever it merges."""
    return bool(re.fullmatch("Merge .+ into epic/" + re.escape(epic.lower()), title))


def conflict(epic, branch, base, files):
    """Say what conflicts and how it gets repaired."""
    print("%s conflicts with %s in:\n%s" % (base, branch, files))
    filed = [c["identifier"] for c in track.children(epic) if repairs(epic, c["title"]) and track.stage_of(c) not in ("merged", "canceled")]
    if filed:
        print("its repair is already filed: %s" % filed[0])
    else:
        print('File the repair, with this title:\n  track.py fix %s "Merge %s into %s" COMPLEXITY FILE\n'
              "Its plan says to merge origin/%s into the ticket branch and keep both intents." % (epic, base, branch, base))


def sync(repo, epic, branch, base):
    with Lock("land-%s-%s" % (repo, branch)):
        tip, upstream = fetch(repo, branch), fetch(repo, base)
        if not tip:
            raise Stop("origin has no branch %s; run epic.py start %s" % (branch, epic))
        if is_ancestor(upstream, tip, repo):
            print("already in sync with %s" % base)
            return 0
        tree = folder(repo, epic, "sync")
        if own_worktree(tree, repo, ""):  # left by a sync that died
            git("worktree", "remove", "--force", tree, cwd=repo)
        git("worktree", "add", "--quiet", "--detach", tree, tip, cwd=repo)
        try:
            p = git("merge", "--no-edit", "-m", "Merge %s into %s" % (base, branch), upstream, cwd=tree, ok=None, raw=True)
            files = git("diff", "--name-only", "--diff-filter=U", cwd=tree) if p.returncode else ""
            if p.returncode and not files:  # a hook or a missing identity, which no repair ticket can fix
                raise Stop("git merge of %s into %s failed: %s" % (base, branch, (p.stderr or p.stdout).strip()[-500:]), 2)
            if not files:
                git("push", "--quiet", "origin", "HEAD:refs/heads/" + branch, cwd=tree)
        finally:
            git("worktree", "remove", "--force", tree, cwd=repo)
        if not files:
            fetch(repo, branch)
            left = follow(repo, epic, branch)
    if files:
        conflict(epic, branch, base, files)
        return 1
    print("merged %s into %s" % (base, branch))
    if left:
        print(left)
    return 0


def bring_in(repo, epic):
    """Merge the branch the epic's pull request goes to into the epic branch. 0, or 1 on a conflict."""
    branch = "epic/" + epic.lower()
    return sync(repo, epic, branch, aim(repo, branch, merge_branch(repo))[0])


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


def check_command(repo, commit, words, base):
    """The short check of this commit, its {base} filled in."""
    name, own = ".dodi-dev.json", None
    if git("ls-tree", "--full-tree", commit, "--", name, cwd=repo):
        try:
            own = (json.loads(git("show", "%s:%s" % (commit, name), cwd=repo)) or {}).get("ci")
        except (ValueError, AttributeError):
            raise Stop("%s at %s is not a JSON object" % (name, commit[:12]), 2)
    return ci.command_for(own, words, "epic.py pr EPIC BODY_FILE").replace("{base}", "origin/" + base)


def unread(repo, epic, head, words, base):
    """Whether a check of this commit with this command is running, or finished and nobody has read it."""
    try:
        run = ci.run_folder(epic, head, check_command(repo, head, words, base))
    except Stop:
        return False
    return os.path.exists(run + "/pid") and read_json(home("ci", epic + ".json"), {}).get("folder") != run


def checked(repo, epic, branch, base, words):
    """Sync the epic and run the short check on the result, or pick that run up. (exit code, the commit checked)."""
    tree = folder(repo, epic, "check")
    remove = ("worktree", "remove", "--force", tree)
    there = own_worktree(tree, repo, "")
    head = fetch(repo, branch)
    if there and git("rev-parse", "HEAD", cwd=tree) == head and unread(repo, epic, head, words, base):
        command = check_command(repo, head, words, base)  # no sync: a target that keeps moving would restart it forever
    else:
        end_jobs(epic, "ci")
        if there:
            git(*remove, cwd=repo)
        if sync(repo, epic, branch, base):
            return 1, None
        head = fetch(repo, branch)
        command = check_command(repo, head, words, base)
        if ci.passed(epic, head, command):
            return 0, head
        ci.set_aside_commit(epic, head)  # a result must come from the worktree made now
        git("worktree", "prune", cwd=repo)
        git("worktree", "add", "--quiet", "--detach", tree, head, cwd=repo)
    try:
        code = ci.check(epic, tree, head, command, long_wait())
    except Stop:
        git(*remove, cwd=repo)
        raise
    if code != 10:
        git(*remove, cwd=repo)
    return code, head


def pull_request(repo, epic, branch, named, body_file, words):
    with Lock("pr-%s-%s" % (repo, branch)):  # one call at a time owns the check's worktree and run
        base, pr = aim(repo, branch, named)
        left = unmerged(repo, epic, branch, pr)
        if left:
            raise Stop("still open: %s" % ", ".join(left))
        with open(body_file) as f:
            body = f.read().strip() + "\n\nCloses %s" % epic
        code, head = checked(repo, epic, branch, base, words)
        if code:
            return code
        if fetch(repo, branch) != head:
            raise Stop("%s moved during the check; run the same command again" % branch)
        url = open_pr(repo, branch, base, "%s: %s" % (epic, track.issue(epic)["title"]), body)
        track.set_stage(epic, "pr-open")
        print(url)
    return 0


def none_yet(head):
    """Minutes since this commit was first seen without any checks."""
    file = home("no-checks", head)
    first = read_json(file) or time.time()
    write_json(file, first)
    return (time.time() - first) / 60


def statuses(repo, sha):
    """(context, state) of the newest commit status of each context."""
    return [(r["context"], r["state"].upper()) for r in gh("commits/%s/status?per_page=100" % sha, cwd=repo)["statuses"]]


def check_runs(repo, sha):
    """(name, result) of every check run on a commit; one name can report twice."""
    rows, page = [], 1
    while True:
        got = gh("commits/%s/check-runs?per_page=100&page=%d" % (sha, page), cwd=repo)
        rows += [(r["name"], (r["conclusion"] or "pending").upper()) for r in got["check_runs"]]
        if len(rows) >= got["total_count"] or not got["check_runs"]:
            break
        page += 1
    return rows


def results(repo, sha):
    """(name, result) of every check on a commit, run or status."""
    return check_runs(repo, sha) + statuses(repo, sha)


def full_run(rules):
    """The check that carries the full run's verdict on the merge branch, or None when the repository names none."""
    return rules.get("full_run") if rules.get("merge_into") else None


def conflicting(repo, pr, base):
    """(1, what to say) when GitHub cannot merge the pull request, else None."""
    if gh("pulls/%d" % pr["number"], cwd=repo).get("mergeable_state") == "dirty":
        return 1, "%s conflicts with %s; run epic.py sync" % (pr["html_url"], base)
    return None


def judge_quick(url, name, head, state):
    """(exit code, what to say) from the quick check's status alone; state is None before it is posted."""
    if state in RED:
        return 1, "failing on %s: %s" % (url, name)
    if state == "SUCCESS":
        return 0, "green: %s" % url
    if state:
        return 10, "%s is %s on %s; run the same command again" % (name, state.lower(), url)
    if none_yet(head) > 5:  # pending all the same: the driver reads this on each call
        return 10, "%s is still missing on %s after 5 minutes; find out why the quick check has not started" % (name, url)
    return 10, "no %s on %s yet; run the same command again" % (name, url)


def judge(repo, url, head, state):
    """(exit code, what to say) from every check on the commit."""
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
        current = pr["head"]["sha"] == head
        posted = statuses(repo, head) if current else []
        state = check_runs(repo, head) + posted if current else []
        verdict = conflicting(repo, pr, base)
        if not verdict and base == named and base != default_branch(repo):  # merge_into: its quick check alone
            name = "Quick check (%s)" % base
            verdict = judge_quick(pr["html_url"], name, head, dict(posted).get(name))
        code, said = verdict or judge(repo, pr["html_url"], head, [(n, s) for n, s in state if n != whole])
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
    words = []
    if argv[:1] == ["pr"] and "--" in argv:
        argv, words = argv[:argv.index("--")], argv[argv.index("--"):]
    if not argv or len(argv) - 1 != names.get(argv[0], -1) or len(words) == 1:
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
    if cmd == "pr":
        return pull_request(repo, epic, branch, named, argv[2], words)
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
