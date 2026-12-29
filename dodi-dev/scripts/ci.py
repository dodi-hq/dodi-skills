#!/usr/bin/env python3
"""Run the repository's short check on the ticket in this worktree, and remember the result for land.py.

  ci.py                  the "ci" command in the worktree's .dodi-dev.json
  ci.py -- COMMAND...    this command, for a repository without one

{base} in the command becomes the branch the ticket lands on. One run at a time on this machine.
Exit: 0 passed; 1 failed (the end of the log is printed); 10 still running, run the same command again.
"""
import glob
import hashlib
import os
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import review  # noqa: E402
import track  # noqa: E402
from common import Lock, Stop, dirty, git, home, main, main_checkout, patience, read_json, run_job, ticket_id, write_json  # noqa: E402


def ticket_here(cwd):
    branch = git("branch", "--show-current", cwd=cwd) or rebasing(cwd)
    if not branch.startswith("ticket/"):
        raise Stop("run this in a ticket's worktree (branch ticket/<id>), not on %r" % branch, 2)
    return ticket_id(branch[len("ticket/"):])


def rebasing(cwd):
    path = git("rev-parse", "--git-path", "rebase-merge/head-name", cwd=cwd)
    path = os.path.join(cwd, path)
    if os.path.exists(path):
        raise Stop("a rebase is in progress; finish it first")
    return ""


def passed(ident, head, command=None):
    """A recorded pass of this commit, and of this very command when one is given."""
    last = read_json(home("ci", ident + ".json"), {})
    return last.get("head") == head and last.get("exit") == 0 and command in (None, last.get("command"))


def command_for(own, words, how):
    """The short check: the repository's own, else the words after "--". how is the call the caller made."""
    command = " ".join(words[1:]) if len(words) == 2 else shlex.join(words[1:])
    if command and own:
        raise Stop("this repository names its own short check; run %s with no command" % how)
    if not (command or own):
        raise Stop("this repository names no short check; pass the tests closest to the change: %s -- COMMAND" % how, 2)
    return command or own


def run_folder(ident, head, command):
    return home("ci", ident, "%s-%s" % (head[:12], hashlib.sha256(command.encode()).hexdigest()[:8]))


def set_aside(ident, folder):
    """Keep an earlier run's log, out of the way of a new one."""
    if os.path.exists(folder):
        os.rename(folder, "%s.%d" % (folder, len(os.listdir(os.path.dirname(folder)))))
    if read_json(home("ci", ident + ".json"), {}).get("folder") == folder:
        write_json(home("ci", ident + ".json"), {})


def set_aside_commit(ident, head):
    for folder in glob.glob(run_folder(ident, head, "").rsplit("-", 1)[0] + "-" + "?" * 8):
        set_aside(ident, folder)


def check(ident, cwd, head, command, wait):
    """Run command on the worktree's commit, or pick its run up, and record the result. Returns 0, 1 or 10."""
    folder = run_folder(ident, head, command)
    if read_json(home("ci", ident + ".json"), {}).get("folder") == folder and not passed(ident, head):
        set_aside(ident, folder)  # asked again after a failure
    code = run_job(folder, [sys.executable, os.path.abspath(__file__), "_run", command], cwd, wait)
    if code is None:
        print("still running (log: %s/out); run the same command again" % folder)
        return 10
    if git("rev-parse", "HEAD", cwd=cwd) != head or dirty(cwd):
        raise Stop("the worktree changed during the run, so the result is not used: %s" % dirty(cwd)[:300])
    write_json(home("ci", ident + ".json"), {"head": head, "exit": code, "command": command, "folder": folder})
    if code:
        logs = open(folder + "/out", errors="replace").read()[-3000:] + open(folder + "/err", errors="replace").read()[-2000:]
        print("failed with exit %d: %s\n%s\nfull log: %s" % (code, command, logs, folder))
        return 1
    print("passed at %s: %s" % (head[:12], command))
    return 0


def run(argv):
    if argv[:1] == ["_run"]:
        with Lock("ci"):
            return subprocess.run(["bash", "-c", argv[1]]).returncode
    if argv and (argv[0] != "--" or len(argv) < 2):
        print(__doc__)
        return 0 if argv[0] in ("-h", "--help") else 2
    cwd = git("rev-parse", "--show-toplevel")
    ticket = ticket_here(cwd)
    if dirty(cwd):
        raise Stop("commit your changes first; CI must test what lands")
    head = git("rev-parse", "HEAD", cwd=cwd)
    command = command_for((read_json(os.path.join(cwd, ".dodi-dev.json")) or {}).get("ci"), argv, "ci.py")
    branch, _ = review.base_of(track.issue(ticket), main_checkout(cwd))
    return check(ticket, cwd, head, command.replace("{base}", "origin/" + branch), patience())


if __name__ == "__main__":
    main(run)
