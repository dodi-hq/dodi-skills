#!/usr/bin/env python3
"""Get a ticket's plan or code reviewed by a fresh session from another vendor.

  review.py TICKET plan|code [--same-vendor yes]

Runs whichever review is due next, posts each result on the ticket, and stops at the first that asks for
changes. A simple ticket gets one combined review; others get a correctness review, then a coherence review.
An approval belongs to the exact plan text or code change it read; a clean rebase keeps it.
Exit: 0 every review approves; 1 changes asked for (printed); 3 the round limit is reached, take it to the
person; 4 no reviewer from another vendor is available; 10 still running, run the same command again.
--same-vendor yes is for when the person has agreed to it.
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import models  # noqa: E402
import track  # noqa: E402
from common import (ROOT, Stop, default_branch, dirty, fetch, git, home, main, main_checkout, patch_id, settings,  # noqa: E402
                    ticket_id)

VERDICT = re.compile(r"^\W*VERDICT:\s*(APPROVED|CHANGES)\W*$", re.M)


def base_of(item, repo):
    """(branch name, commit) the ticket's code is compared with and lands on."""
    branch = "epic/" + item["parent"]["identifier"].lower() if item["parent"] else default_branch(repo)
    commit = fetch(repo, branch)
    if not commit:
        raise Stop("origin has no branch %s" % branch, 2)
    return branch, commit


def code_subject(item, cwd):
    if dirty(cwd):
        raise Stop("commit your changes first; a review reads committed work")
    branch, commit = base_of(item, main_checkout(cwd))
    subject = patch_id(commit, "HEAD", cwd)
    if subject == "empty":
        raise Stop("this branch changes nothing against %s" % branch)
    return subject, branch


def due(notes, lane, subject, combined):
    kinds = [lane + "-combined"] if combined else [lane, lane + "-coherence"]
    for kind in kinds:
        if not track.approved(notes, kind if not combined else lane, subject):
            return kind
    return None


def prompt(ticket, kind, lane, subject, branch):
    with open(os.path.join(ROOT, "skills", "review", "SKILL.md")) as f:
        rules = f.read().split("---", 2)[2].strip()
    task = ["Review kind: %s" % kind]
    if lane == "code":
        task += ["The change is `git diff origin/%s...HEAD` in the current directory. Read it and the code around it yourself." % branch,
                 "If the branch merges another branch, review how conflicts were resolved: `git show --remerge-diff <merge>`."]
    else:
        task.append("The work under review is the section `Current plan` below. The repository is the current directory.")
    return "\n\n".join([rules, "# Your review", *task, "Change nothing. Do not start other agents.", track.brief(ticket)])


def small_diff(cwd, branch):
    """The change as text for a reviewer that cannot run git, or None when it is too large or merges a branch."""
    span = "origin/%s..HEAD" % branch
    if git("rev-list", "--merges", span, cwd=cwd):
        return None
    out = subprocess.run(["git", "diff", "--no-color", "--no-ext-diff", "origin/%s...HEAD" % branch], cwd=cwd, capture_output=True, check=True).stdout
    return out.decode(errors="replace") if len(out) <= 60000 else None


def run(argv):
    args, o = models.options(argv, "same-vendor")
    if len(args) != 2 or args[1] not in ("plan", "code"):
        print(__doc__)
        return 0 if args == ["--help"] else 2
    ticket, lane, cwd = ticket_id(args[0]), args[1], os.getcwd()
    item = track.issue(ticket)
    level = track.complexity(item)
    if not level:
        raise Stop("%s has no complexity label" % ticket)
    rules, branch = settings()["complexity"][level], None
    writer = models.VENDOR[os.environ.get("DODI_WRITER", "claude")]
    while True:
        notes = track.comments(ticket)
        if lane == "code":
            subject, branch = code_subject(item, cwd)
        else:
            plans = track.records(notes, "plan")
            if not plans:
                raise Stop("post the plan first: track.py post %s plan FILE" % ticket)
            subject = track.digest(plans[-1])
        kind = due(notes, lane, subject, rules["combined"])
        if not kind:
            print("every %s review approves" % lane)
            return 0
        past = [r for r in track.reviews(notes) if r["kind"] == kind]
        if past and past[-1]["subject"] == subject:
            print("unchanged since this review asked for changes:\n\n" + past[-1]["body"])
            return 1
        rounds = sum(1 for r in past if r["verdict"] == "changes")
        if rounds >= settings()["max_review_rounds"]:
            print("%d rounds of %s review asked for changes; put the disagreement to the person" % (rounds, kind))
            return 3
        tier = rules["coherence" if kind.endswith("coherence") else "review"]
        gate = "review-final" if tier == "Frontier" else "review-early"
        pool = models.candidates(tier, gate, not_vendor=None if o.get("same-vendor") == "yes" else writer)
        result = None
        for c in models.usable(pool):
            asked = prompt(ticket, kind, lane, subject, branch)
            if lane == "code" and c["cli"] == "grok":  # its read-only mode has no shell
                diff = small_diff(cwd, branch)
                if diff is None:
                    print("skipped %s: it cannot run git, and this change is too large to hand over" % models.name(c), file=sys.stderr)
                    continue
                asked += "\n\n# The change\n\nThis is the whole diff; you need not run git.\n\n" + diff
            folder = home("reviews", ticket, "%s-%s-%d.%d-%s" % (kind, subject, len(track.records(notes, "ruling")), rounds, c["cli"]))
            before = tree_state(cwd)
            state, text = models.attempt(c, folder, asked, cwd, read_only=True)
            if state == "running":
                print("%s review still running (%s); run the same command again" % (kind, models.name(c)))
                return 10
            if tree_state(cwd) != before:
                raise Stop("the worktree changed during the review; check git status before trusting it", 2)
            if state == "limited":
                continue
            found = VERDICT.findall(text)
            if state == "ok" and found:
                result = (c, found[-1].lower(), track.REVIEW.sub("", VERDICT.sub("", text)).strip())
                break
            if state == "ok":
                os.rename(folder, folder + ".no-verdict-%d" % len(os.listdir(os.path.dirname(folder))))
            print("%s gave no usable review: %s" % (models.name(c), text[-300:]), file=sys.stderr)
        if not result:
            print("no reviewer from another vendor is available (tried: %s)" % ", ".join(models.name(c) for c in pool))
            return 4
        c, verdict, text = result
        body = "# Review: %s, round %d, %s\n\n%s\n\n`dodi-review kind=%s verdict=%s subject=%s by=%s`" % (
            kind, rounds + 1, verdict, text, kind, verdict, subject, models.name(c))
        track.comment(ticket, body)
        if verdict == "changes":
            print(body)
            return 1
        print("%s review approves (%s)" % (kind, models.name(c)))


def tree_state(cwd):
    return git("rev-parse", "HEAD", cwd=cwd), dirty(cwd), git("diff", "HEAD", cwd=cwd)


if __name__ == "__main__":
    main(run)
