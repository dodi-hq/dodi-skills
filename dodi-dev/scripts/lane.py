#!/usr/bin/env python3
"""Run lanes: one Claude session per ticket, separate from the driver's.

  lane.py start TICKET mature|deliver [--writer codex|grok|gemini]
  lane.py wait EPIC [mature|deliver]
                        until one of this epic's lanes ends, or a busy machine has room again. With a seat, also
                        until Linear shows that seat something new. Exit 10: none of these yet
  lane.py list          lanes on this machine
  lane.py stop TICKET
  lane.py capacity      can this machine take another lane? Exit 0 yes, 1 no

start refuses when the machine is busy or Claude is at its usage limit. It first lets the last lane settle, up
to a minute. For an epic's delivery lane it then merges the branch the epic's pull request goes to into the epic
branch. On a conflict no lane starts but the repair's, and the line that files the repair is printed. A maturing
lane pushes nothing: it reads the epic branch, or the branch pull requests go to while origin has no epic branch.
A delivery lane works in ../<repo>-<TICKET>, a maturing lane in ../<repo>-mature-<TICKET>. A lane's own branch
and worktree go once its ticket has landed; unfinished work is never deleted.
"""
import json
import os
import re
import signal
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import models  # noqa: E402
import track  # noqa: E402
from epic import bring_in, repairs  # noqa: E402
from common import (RATE_LIMIT, ROOT, Lock, Stop, alive_lane, dirty, end_jobs, fetch, folder, git, holds, home, is_ancestor, lane_live, long_wait, main,  # noqa: E402
                    main_checkout, merge_branch, note_rate_limit, own_worktree, rate_limited, read_json, settings, ticket_id, write_json)
from review import base_of  # noqa: E402


def lanes():
    folder = os.path.dirname(home("lanes", "x"))
    return [read_json(os.path.join(folder, n)) for n in sorted(os.listdir(folder)) if n.endswith(".json")]


def free_memory_percent():
    try:
        with open("/proc/meminfo") as f:
            m = {k: int(v.split()[0]) for k, v in (line.split(":") for line in f)}
        return 100 * m["MemAvailable"] // m["MemTotal"]
    except FileNotFoundError:
        out = subprocess.run(["memory_pressure", "-Q"], capture_output=True, text=True).stdout
        m = re.search(r"free percentage: (\d+)%", out)
        if not m:
            raise Stop("cannot read this machine's free memory", 2)
        return int(m.group(1))


def no_room():
    """Why another lane should not start now, or None."""
    limit = settings()["machine"]
    if "anthropic" in rate_limited():
        return "Claude reported a usage limit in the last %d minutes" % limit["minutes_to_wait_after_rate_limit"]
    load = os.getloadavg()[0] / (os.cpu_count() or 1)
    if load > limit["max_load_per_cpu"]:
        return "the processors are busy (load %.2f per CPU)" % load
    free = free_memory_percent()
    if free < limit["min_free_memory_percent"]:
        return "memory is short (%d%% free)" % free
    return None


def settle():
    """Let the last lane's load show before the machine is judged again."""
    last = max([s["started"] for s in lanes() if alive_lane(s)], default=0)
    time.sleep(max(0, last + settings()["machine"]["seconds_between_lane_starts"] - time.time()))


def worktree(repo, item, ticket, lane):
    """The lane's worktree; an interrupted lane's is picked up as it was left."""
    path, branch = folder(repo, ticket, "mature" if lane == "mature" else ""), "ticket/" + ticket.lower()
    epic = "epic/" + item["parent"]["identifier"].lower() if item["parent"] and lane == "mature" else None
    tip = epic and fetch(repo, epic) or (fetch(repo, merge_branch(repo)) if epic else base_of(item, repo)[1])
    there = own_worktree(path, repo, "" if lane == "mature" else branch)
    pushed = fetch(repo, branch) if lane == "deliver" else None
    here = git("rev-parse", "--verify", "--quiet", "refs/heads/" + branch, cwd=repo, ok=None)
    if pushed and here and not holds(repo, branch, pushed):  # another machine went on with it
        busy = there and dirty(path)
        if busy or not is_ancestor(here, pushed, repo):
            raise Stop("%s has work here and other work on origin; the two must be merged by hand first" % branch)
        if there:
            git("merge", "--quiet", "--ff-only", pushed, cwd=path)
        else:
            git("worktree", "prune", cwd=repo)
            git("branch", "--force", branch, pushed, cwd=repo)
    if there:
        if lane == "mature":
            git("checkout", "--quiet", "--detach", tip, cwd=path)
        return path
    git("worktree", "prune", cwd=repo)
    if lane == "mature":
        git("worktree", "add", "--quiet", "--detach", path, tip, cwd=repo)
        return path
    if here:
        git("worktree", "add", "--quiet", path, branch, cwd=repo)
    else:
        git("worktree", "add", "--quiet", "--no-track", "-b", branch, path, pushed or tip, cwd=repo)
    return path


def start(ticket, lane, writer):
    item = track.issue(ticket)
    level, stage = track.complexity(item), track.stage_of(item)
    if not level:
        raise Stop("%s has no complexity label" % ticket)
    if stage not in (("todo", "maturing", "delivering") if lane == "mature" else ("planned", "delivering")):
        raise Stop("%s is %s, so it cannot start a %s lane" % (ticket, stage, lane))
    waiting = [b["identifier"] for b in track.blockers(item) if b["state"]["type"] not in track.CLOSED]
    if waiting:
        raise Stop("%s waits on %s" % (ticket, ", ".join(waiting)))
    if item["parent"]:
        epic = item["parent"]["identifier"]
        if track.APPROVED not in track.labels(track.issue(epic)):
            raise Stop("%s has no scope approval yet" % epic)
        track.claim(epic, [lane])
    with Lock("lane-start"):
        if lane_live(ticket):
            raise Stop("%s already has a lane running" % ticket)
        end_jobs(ticket, "writes")  # a writer left by a lane that died must not share the worktree
        settle()
        busy = no_room()
        if busy:
            raise Stop("not now: " + busy)
        repo = main_checkout()
        if item["parent"] and lane == "deliver" and not repairs(epic, item["title"]) and bring_in(repo, epic):
            raise Stop("no lane of %s starts until that conflict is repaired, apart from the repair's own" % epic)
        path = worktree(repo, item, ticket, lane)
        tier = "Standard" if writer else settings()["complexity"][level]["plan" if lane == "mature" else "code"]
        options = models.candidates(tier, cli="claude")
        log = home("logs", "%s-%s-%d.jsonl" % (ticket, lane, time.time()))
        state = {"ticket": ticket, "epic": item["parent"]["identifier"] if item["parent"] else ticket, "lane": lane, "repo": repo, "worktree": path, "log": log, "started": time.time(),
                 "model": options[0]["model"], "effort": options[0]["effort"], "writer": writer or "claude"}
        track.set_stage(ticket, "maturing" if lane == "mature" else "delivering")
        p = subprocess.Popen([sys.executable, os.path.abspath(__file__), "_run", ticket], cwd=repo, stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=open(log + ".err", "w"), start_new_session=True)
        write_json(home("lanes", ticket + ".json"), dict(state, pid=p.pid))
    print("%s %s lane started on %s in %s" % (ticket, lane, state["model"], path))


def supervise(ticket):
    """The detached process that owns one lane from its launch to its cleanup."""
    file = home("lanes", ticket + ".json")
    while (read_json(file) or {}).get("pid") != os.getpid():
        time.sleep(0.1)  # start is still writing the record
    s = read_json(file)
    held = open(os.path.abspath(__file__))  # held for the lane's life: plugin-release.sh waits for it
    words = ["Use the dodi-dev:%s skill for %s. You are its lane: work alone until the skill's end." % (s["lane"], ticket)]
    if s["writer"] != "claude":
        words.append("%s is the writer; you direct it and check its work." % s["writer"])
    argv = [models.binary("claude"), "--print", "--verbose", "--output-format", "stream-json", "--model", s["model"],
            "--permission-mode", os.environ.get("DODI_LANE_PERMISSION_MODE", "auto"), "--plugin-dir", ROOT]
    argv += ["--effort", s["effort"]] if s["effort"] != "session-default" else []
    env = dict(os.environ, DODI_WAIT_SECONDS="540", BASH_DEFAULT_TIMEOUT_MS="600000", BASH_MAX_TIMEOUT_MS="600000",
               DODI_WRITER=s["writer"], DODI_LANE=s["lane"])
    env.pop("CLAUDECODE", None)
    with open(s["log"], "w") as out:
        code = subprocess.run([*argv, " ".join(words)], cwd=s["worktree"], env=env, stdin=subprocess.DEVNULL, stdout=out,
                              stderr=sys.stderr).returncode
    last = {}
    with open(s["log"], errors="replace") as f:
        for line in f:
            if '"type":"result"' in line.replace(" ", ""):
                last = json.loads(line)
    text = str(last.get("result") or "").strip()
    if (code or last.get("is_error")) and RATE_LIMIT.search(text[-1000:] + open(s["log"] + ".err", errors="replace").read()[-2000:]):
        note_rate_limit("anthropic")
    s.update(ended=time.time(), exit=code, said=text[:600], session=last.get("session_id"), usage=last.get("usage"),
             denied=len(last.get("permission_denials") or []))
    try:
        s["stage"] = track.stage_of(track.issue(ticket))
        s["cleanup"] = clean(s, ticket)
    except Stop as e:
        s["cleanup"] = "not cleaned up: %s" % e
    write_json(file, s)
    held.close()


def clean(s, ticket):
    """Remove what the lane no longer needs; anything not provably finished stays."""
    path, repo, branch = s["worktree"], s["repo"], "ticket/" + ticket.lower()
    landed = read_json(home("landed", ticket + ".json"))
    if s["lane"] == "mature":
        if s["stage"] != "planned" or dirty(path):
            return "worktree kept"
        git("worktree", "remove", path, cwd=repo)
        return "worktree removed"
    if s["stage"] != "merged" or not landed or landed["head"] != git("rev-parse", "HEAD", cwd=path) or dirty(path):
        return "branch and worktree kept"
    git("worktree", "remove", "--force", path, cwd=repo)  # clean apart from ignored build output
    pushed = fetch(repo, branch)
    kept = pushed and not holds(repo, branch, pushed)
    git("branch", "-D", branch, cwd=repo)
    if kept:
        return "worktree removed; origin/%s kept, it has commits that did not land" % branch
    if pushed:
        git("push", "--quiet", "--force-with-lease=%s:%s" % (branch, pushed), "origin", ":refs/heads/" + branch, cwd=repo)
    return "branch and worktree removed"


def report(s):
    if "ended" not in s:
        return "%s %s lane died without a result; its worktree is kept (%s)" % (s["ticket"], s["lane"], s["worktree"])
    used = s.get("usage") or {}
    context = sum(used.get(k) or 0 for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
    note = ", %d tool calls denied by permissions" % s["denied"] if s.get("denied") else ""
    return "%s %s lane ended after %d min: ticket is %s, exit %s%s; %s; %d tokens read\n  %s" % (
        s["ticket"], s["lane"], (s["ended"] - s["started"]) / 60, s.get("stage", "unknown"), s["exit"], note,
        s.get("cleanup"), context, s["said"].replace("\n", "\n  "))


def wait(epic, seat):
    end, claimed, asked, first, now = time.time() + long_wait(), 0, 0, None, None
    while True:
        mine = [s for s in lanes() if s.get("epic") == epic]
        running = [s for s in mine if alive_lane(s)]  # asked once: a lane can end at any moment
        try:
            if (seat or any(s["ticket"] != epic for s in mine)) and time.time() - claimed > 600:  # shows that the seat has a driver
                claimed = time.time()
                track.claim(epic, [seat] if seat else track.SEATS)
            if seat and time.time() - asked > 60:  # what Linear has for this seat, apart from the lanes running here
                asked, own = time.time(), {s["ticket"] for s in running}
                now = [n for n in track.plan(track.children(epic), seat=seat)[1:] if n.split()[1] not in own]
                first = now if first is None else first
        except Stop as e:
            if e.code == 1:  # another machine took over; a failed call to Linear is tried again later
                raise
        done = [s["ticket"] for s in mine if s not in running and not s.get("reported")]
        done = [read_json(home("lanes", t + ".json")) for t in done]  # read again: it may have written its result just now
        for s in done:
            print(report(s))
            write_json(home("lanes", s["ticket"] + ".json"), dict(s, reported=True))
        if done:
            return 0
        if now != first:
            print("Linear has something new for the %s seat" % seat)
            return 0
        busy = None if running else no_room()
        idle = seat and not any(n.split()[0] in ("mature", "deliver", "resume") for n in now or [])
        if not running and not busy and not idle:
            print("no lane is running, and there is room to start one")
            return 0
        if time.time() >= end:
            if busy or idle:
                print("no lane is running, and none can start: " + (busy or "the %s seat has no ticket to start" % seat))
            for s in running:
                print(line(s))
            return 10
        time.sleep(2)


def line(s):
    if not alive_lane(s):
        return "%s %s ended" % (s["ticket"], s["lane"])
    now = time.time()
    quiet = (now - os.path.getmtime(s["log"])) / 60 if os.path.exists(s["log"]) else 0
    return "%s %s running %d min, last activity %d min ago (log: %s)" % (s["ticket"], s["lane"], (now - s["started"]) / 60, quiet, s["log"])


def run(argv):
    if argv[:1] == ["_run"]:
        return supervise(argv[1])
    args, o = models.options(argv, "writer")
    if args[:1] == ["start"] and len(args) == 3 and args[2] in ("mature", "deliver"):
        if o.get("writer") not in (None, "claude", "codex", "grok", "gemini"):
            raise Stop("--writer is codex, grok or gemini", 2)
        return start(ticket_id(args[1]), args[2], None if o.get("writer") == "claude" else o.get("writer"))
    if args[:1] == ["wait"] and len(args) in (2, 3) and args[2:] in ([], *([s] for s in track.SEATS)):
        return wait(ticket_id(args[1]), (args[2:] or [None])[0])
    if args == ["list"]:
        for s in lanes():
            if alive_lane(s) or not s.get("reported"):
                print(line(s))
        return 0
    if args == ["capacity"]:
        busy = no_room()
        print("no: " + busy if busy else "yes")
        return 1 if busy else 0
    if args[:1] == ["stop"] and len(args) == 2:
        s = read_json(home("lanes", ticket_id(args[1]) + ".json"))
        if not s or not alive_lane(s):
            raise Stop("%s has no lane running" % args[1])
        os.killpg(s["pid"], signal.SIGTERM)
        end_jobs(s["ticket"], "writes", "reviews", "ci")
        write_json(home("lanes", s["ticket"] + ".json"), dict(s, ended=time.time(), exit=143, said="stopped by the driver", cleanup="branch and worktree kept"))
        print("stopped %s" % s["ticket"])
        return 0
    print(__doc__)
    return 0 if argv[:1] in (["-h"], ["--help"]) else 2


if __name__ == "__main__":
    main(run)
