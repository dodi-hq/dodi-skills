"""Shared helpers for the dodi-dev scripts: Linear, git, state files, long jobs.

Python 3.9 standard library only (macOS ships 3.9).
"""
import fcntl
import glob
import hashlib
import json
import os
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TICKET = re.compile(r"[A-Z][A-Z0-9]*-[0-9]+")
KEY_NAMES = {"DOD": "LINEAR_DODI_API_KEY", "KPR": "LINEAR_KPR_API_KEY"}
RATE_LIMIT = re.compile(
    r"usage limit|rate[ _-]?limit(?:ed| exceeded| reached| error)|quota exceeded|resource[_ ]exhausted|overloaded|"
    r"too many requests|at capacity|hit your [a-z0-9 -]*limit", re.I)


class Stop(Exception):
    """A refusal or failure to print, with the exit code to leave with."""

    def __init__(self, message, code=1):
        super().__init__(message)
        self.code = code


def main(run):
    argv = sys.argv[1:]
    if argv[1:2] in (["-h"], ["--help"]) and argv[0] != "--":  # "ci.py -- COMMAND" passes its own
        argv = ["--help"]
    try:
        sys.exit(run(argv) or 0)
    except Stop as e:
        print("%s: %s" % (os.path.basename(sys.argv[0]), e), file=sys.stderr)
        sys.exit(e.code)


# ---- settings and state -------------------------------------------------

def settings():
    with open(os.path.join(ROOT, "config", "workflow.json")) as f:
        return json.load(f)


def home(*parts):
    base = os.environ.get("DODI_DEV_HOME") or os.path.expanduser("~/.dodi-dev")
    path = os.path.join(base, *parts)
    os.makedirs(os.path.dirname(path) if parts else path, exist_ok=True)
    return path


def read_json(path, default=None):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def write_json(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = "%s.%d" % (path, os.getpid())
    with open(tmp, "w") as f:
        json.dump(value, f, indent=1)
    os.replace(tmp, path)


class Lock:
    """A host-wide lock the kernel drops when its holder dies."""

    def __init__(self, name):
        self.path = home("locks", re.sub(r"[^A-Za-z0-9._-]", "_", name))

    def __enter__(self):
        self.f = open(self.path, "w")
        fcntl.flock(self.f, fcntl.LOCK_EX)

    def __exit__(self, *_):
        self.f.close()


def note_rate_limit(vendor):
    write_json(home("rate-limits", vendor + ".json"), {"at": time.time()})


def rate_limited():
    out, folder = [], home("rate-limits", "x")
    wait = settings()["machine"]["minutes_to_wait_after_rate_limit"] * 60
    for name in sorted(os.listdir(os.path.dirname(folder))):
        if name.endswith(".json"):
            at = read_json(os.path.join(os.path.dirname(folder), name), {}).get("at", 0)
            if time.time() - at < wait:
                out.append(name[:-5])
    return out


# ---- git ----------------------------------------------------------------

def git(*args, cwd=None, ok=(0,), raw=False):
    p = subprocess.run(["git", *args], cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace")
    if ok is not None and p.returncode not in ok:
        raise Stop("git %s failed: %s" % (" ".join(args[:3]), (p.stderr or p.stdout).strip()[-600:]), 2)
    return p if raw else p.stdout.strip()


def main_checkout(cwd=None):
    """The repository's main worktree, from any of its worktrees."""
    first = git("worktree", "list", "--porcelain", cwd=cwd).splitlines()[0]
    return first[len("worktree "):]


def repository(cwd=None):
    """owner/name of origin, however its address is written."""
    url = re.sub(r"(\.git)?/*$", "", git("remote", "get-url", "origin", cwd=cwd))
    return "/".join(re.split(r"[/:]", url)[-2:]).lower()


def default_branch(repo):
    p = git("symbolic-ref", "--short", "refs/remotes/origin/HEAD", cwd=repo, ok=None, raw=True)
    if p.returncode == 0:
        return p.stdout.strip().split("/", 1)[1]
    for line in git("ls-remote", "--symref", "origin", "HEAD", cwd=repo).splitlines():
        if line.startswith("ref: refs/heads/"):
            return line.split()[1][len("refs/heads/"):]
    raise Stop("cannot tell the default branch of origin", 2)


def fetch(repo, branch):
    """Refresh origin/<branch>; returns its commit, or None when origin has no such branch."""
    if not git("ls-remote", "--heads", "origin", "refs/heads/" + branch, cwd=repo):
        return None
    git("fetch", "--quiet", "origin", "+refs/heads/%s:refs/remotes/origin/%s" % (branch, branch), cwd=repo)
    return git("rev-parse", "refs/remotes/origin/" + branch, cwd=repo)


def repo_settings(repo):
    """The repository's .dodi-dev.json as origin's default branch has it, so every branch gets the same policy."""
    name, branch = ".dodi-dev.json", default_branch(repo)
    commit = fetch(repo, branch)
    if not commit:
        raise Stop("origin has no branch %s" % branch, 2)
    if not git("ls-tree", "--full-tree", commit, "--", name, cwd=repo):
        return {}
    where = "%s on origin's %s" % (name, branch)
    try:
        found = json.loads(git("show", "%s:%s" % (commit, name), cwd=repo))
    except ValueError as e:
        raise Stop("%s is not JSON: %s" % (where, e), 2)
    if not isinstance(found, dict):
        raise Stop("%s is not a JSON object" % where, 2)
    for key in ("merge_into", "full_run"):
        if key in found and not (isinstance(found[key], str) and found[key].strip()):
            raise Stop("%s: %s must be a non-empty string" % (where, key), 2)
    if found.get("merge_into", "").startswith(("epic/", "ticket/")):
        raise Stop("%s: merge_into cannot be an epic or ticket branch (%s)" % (where, found["merge_into"]), 2)
    return found


def merge_branch(repo, rules=None):
    """The branch pull requests go to, up to date with origin: the one merge_into names, else the default branch."""
    named = (repo_settings(repo) if rules is None else rules).get("merge_into")
    if named and not fetch(repo, named):
        raise Stop("origin has no branch %s, which merge_into in .dodi-dev.json names" % named, 2)
    return named or default_branch(repo)


def is_ancestor(a, b, cwd):
    return git("merge-base", "--is-ancestor", a, b, cwd=cwd, ok=(0, 1), raw=True).returncode == 0


def dirty(cwd):
    return git("status", "--porcelain", "--untracked-files=normal", cwd=cwd)


def patch_id(base, head, cwd):
    """Identity of a change that survives a clean rebase. Every byte of it counts, whitespace too."""
    diff = subprocess.run(["git", "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--binary", "--full-index",
                           "--no-renames", "-U3", "%s...%s" % (base, head)], cwd=cwd, capture_output=True, check=True)
    if not diff.stdout:
        return "empty"
    # Blob ids and line numbers move with the base; content lines start with a space, + or -, so none is touched.
    lines = (b"@@" if n.startswith(b"@@ ") else n for n in diff.stdout.split(b"\n") if not n.startswith(b"index "))
    return hashlib.sha256(b"\n".join(lines)).hexdigest()[:40]


def holds(cwd, branch, pushed):
    """The local branch has everything in origin's: it contains that commit, or once stood on it and was rebased."""
    ref = "refs/heads/" + branch
    return is_ancestor(pushed, ref, cwd) or pushed in git("reflog", "show", "--format=%H", ref, cwd=cwd).splitlines()


def folder(repo, ticket, kind=""):
    """Where a branch's worktree goes: beside the main checkout, named after its ticket. kind: epic, mature or sync."""
    return "-".join([repo] + ([kind] if kind else []) + [ticket])


def checked_out(path, repo):
    """The branch the repository has in this worktree, '' when none; None when path is not one of its worktrees."""
    if "worktree " + path not in git("worktree", "list", "--porcelain", cwd=repo).splitlines():
        return None
    for state in ("rebase-merge", "rebase-apply"):  # git shows no branch while a rebase is stopped
        head = os.path.join(path, git("rev-parse", "--git-path", state + "/head-name", cwd=path))
        if os.path.exists(head):
            with open(head) as f:
                return f.read().strip().replace("refs/heads/", "", 1)
    return git("branch", "--show-current", cwd=path)


def own_worktree(path, repo, branch):
    """Whether path is there to be reused. Anything else in its place is somebody's work, so it is refused."""
    if not os.path.lexists(path):
        return False
    found = checked_out(path, repo) if os.path.isdir(path) else None
    if found != branch:
        what = "not a worktree of this repository" if found is None else "on " + (found or "no branch")
        raise Stop("%s is in the way: it is %s, not on %s. Move it, or ask the person" % (path, what, branch or "no branch"))
    return True


def in_use(path, repo, branch):
    """Why the scripts must leave this epic folder as it is, or None."""
    if checked_out(path, repo) != branch or git("branch", "--show-current", cwd=path) != branch:
        return "it is not on %s, or a rebase is in progress" % branch
    return "it has uncommitted changes" if dirty(path) else None


def follow(repo, epic, branch):
    """Bring the epic's folder up to origin's branch. Returns why it was left alone, or None."""
    path = folder(repo, epic, "epic")
    if not os.path.isdir(path):
        return None
    why = in_use(path, repo, branch)
    if why:
        return "%s was not updated: %s" % (path, why)
    p = git("merge", "--quiet", "--ff-only", "refs/remotes/origin/" + branch, cwd=path, ok=None, raw=True)
    return "%s was not updated: %s" % (path, (p.stderr or p.stdout).strip()[-300:]) if p.returncode else None


# ---- Linear -------------------------------------------------------------

def linear_key(team):
    if os.environ.get("LINEAR_API_KEY"):
        return os.environ["LINEAR_API_KEY"]
    path = os.path.expanduser(os.environ.get("DODI_LINEAR_ENV_FILE", "~/.linear.env"))
    name = KEY_NAMES.get(team)
    if name and os.path.isfile(path):
        # The file is the operator's own; a clean shell reads it so only this one value comes back.
        p = subprocess.run(["bash", "-c", 'set +eu; . "$1" >/dev/null 2>&1; printf %s "${!2-}"', "_", path, name],
                           capture_output=True, text=True, env={"HOME": os.environ.get("HOME", ""), "PATH": os.environ.get("PATH", "")})
        if p.stdout:
            return p.stdout
    raise Stop("no Linear key: set LINEAR_API_KEY, or %s in %s" % (name or "the team's key", path), 2)


def linear(query, variables, team):
    body = json.dumps({"query": query, "variables": variables}).encode()
    url = os.environ.get("DODI_LINEAR_URL", "https://api.linear.app/graphql")
    request = urllib.request.Request(url, body, {"Authorization": linear_key(team), "Content-Type": "application/json"})
    reads = not query.lstrip().startswith("mutation")
    for attempt in range(3 if reads else 1):  # only a read is safe to repeat
        try:
            with urllib.request.urlopen(request, timeout=30) as r:
                answer = json.load(r)
            break
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")[:400]
            if e.code < 500 or attempt == (2 if reads else 0):
                raise Stop("Linear answered %s: %s" % (e.code, detail), 2)
        except (OSError, ValueError) as e:
            if attempt == (2 if reads else 0):
                raise Stop("Linear could not be read: %s" % e, 2)
        time.sleep(1 + attempt)
    if answer.get("errors"):
        raise Stop("Linear refused: %s" % "; ".join(e.get("message", "?") for e in answer["errors"]), 2)
    for name, value in answer["data"].items():
        if isinstance(value, dict) and value.get("success") is False:
            raise Stop("Linear did not apply %s" % name, 2)
    return answer["data"]


def pages(query, variables, team, *path):
    """Every node of a paged connection; the query takes $after."""
    out, after = [], None
    while True:
        node = linear(query, dict(variables, after=after), team)
        for key in path:
            node = node[key]
            if node is None:
                raise Stop("Linear has no %s" % (variables.get("id") or path[0]))
        out += node["nodes"]
        if not node["pageInfo"]["hasNextPage"]:
            return out
        after = node["pageInfo"]["endCursor"]


def ticket_id(text):
    text = text.upper()
    if not TICKET.fullmatch(text):
        raise Stop("%r is not a ticket id" % text, 2)
    return text


def team_of(ident):
    return ident.split("-")[0]


# ---- long jobs ----------------------------------------------------------

def run_job(folder, argv, cwd, wait):
    """Run argv detached, once per folder, and wait up to `wait` seconds.

    Returns its exit code, or None while it still runs; the same call later
    picks the same job up. A caller whose shell times out loses nothing.
    """
    os.makedirs(folder, exist_ok=True)
    done, started = os.path.join(folder, "exit"), os.path.join(folder, "pid")
    with Lock("job-" + folder.replace("/", "_")[-150:]):
        if not os.path.exists(started):
            sh = '"$@" >"$0/out" 2>"$0/err" </dev/null; echo $? >"$0/exit.tmp"; mv "$0/exit.tmp" "$0/exit"'
            p = subprocess.Popen(["bash", "-c", sh, folder, *argv], cwd=cwd, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            with open(started, "w") as f:
                f.write(str(p.pid))
    end = time.time() + wait
    while not os.path.exists(done):
        if not job_live(folder) and not os.path.exists(done):
            return 137  # killed before it could record an exit
        if time.time() >= end:
            return None
        time.sleep(0.5)
    return int(open(done).read())


def job_live(folder):
    try:
        with open(os.path.join(folder, "pid")) as f:
            return alive(int(f.read()), folder)
    except (FileNotFoundError, ValueError):
        return False


def end_jobs(ident, *kinds):
    """Stop a ticket's detached jobs, which outlive the lane that started them."""
    for kind in kinds:
        for file in glob.glob(home(kind, ident, "*", "pid")):
            if job_live(os.path.dirname(file)):
                with open(file) as f:
                    os.killpg(int(f.read()), signal.SIGTERM)


def alive(pid, command):
    """The process still runs, and is ours: its command line holds `command` (ids are reused after a restart)."""
    try:
        if os.waitpid(pid, os.WNOHANG)[0] == pid:
            return False
    except ChildProcessError:
        pass
    return command in subprocess.run(["ps", "-ww", "-o", "command=", "-p", str(pid)], capture_output=True, text=True).stdout


def lane_live(ident):
    """The lane running on this machine for a ticket, or None."""
    state = read_json(home("lanes", ident + ".json"))
    return state["lane"] if state and alive_lane(state) else None


def alive_lane(state):
    return "ended" not in state and alive(state["pid"], "_run " + state["ticket"])


def patience():
    """Seconds to wait inside one call; lane.py raises it for lane sessions."""
    return int(os.environ.get("DODI_WAIT_SECONDS", "90"))


def long_wait():
    """Seconds to wait in a call the driver runs in the background."""
    return max(patience(), int(os.environ.get("DODI_LANE_WAIT_SECONDS", "1500")))
