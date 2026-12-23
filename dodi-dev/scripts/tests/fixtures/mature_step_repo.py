"""KPR-798 test fixture: a local bare origin with an epic branch, and a lane
clone holding one pushed commit (PUSHED) and one local commit (LOCAL), for
the gate record's fetch. Also the tests' clock (T) and their facts builder."""
import os
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone

BASE = datetime(2026, 11, 1, tzinfo=timezone.utc)
NOW = BASE + timedelta(hours=48)
GIT_ENV = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t",
               GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)


def T(h):
    """Hour <h> of the fixture clock, as an ISO time."""
    return (BASE + timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M:%SZ")


def sh(cwd, *args):
    return subprocess.run(["git"] + list(args), cwd=cwd, check=True, capture_output=True,
                          env=GIT_ENV).stdout.decode().strip()


def commit(repo, name, text=None, message=None):
    with open(os.path.join(repo, name), "w") as fh:
        fh.write(text if text is not None else name + "\n")
    sh(repo, "add", name)
    sh(repo, "commit", "-q", "-m", message or name)
    return sh(repo, "rev-parse", "HEAD")


class Repo:
    """tmp/origin.git (bare) and tmp/lane (epic/kpr-1 tracking origin)."""
    def __init__(self):
        self.tmp = tempfile.mkdtemp(prefix="kpr798-")
        self.origin, self.lane = os.path.join(self.tmp, "origin.git"), os.path.join(self.tmp, "lane")
        sh(self.tmp, "init", "-q", "--bare", self.origin)
        sh(self.tmp, "init", "-q", "-b", "epic/kpr-1", self.lane)
        sh(self.lane, "remote", "add", "origin", self.origin)
        self.pushed = commit(self.lane, "spec.md")
        sh(self.lane, "push", "-q", "origin", "epic/kpr-1")
        self.local = commit(self.lane, "plan.md", message="plan (never pushed)")
        self.git = {"repo": self.lane, "remote": "origin", "branch": "epic/kpr-1"}

    def close(self):
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)


def flags_of(defaults, kw):
    """<defaults> (flag -> value) overridden by <kw> (python names; None
    drops the flag)."""
    f = dict(defaults)
    for k, v in kw.items():
        k = "--" + k.replace("_", "-")
        if v is None:
            f.pop(k, None)
        else:
            f[k] = v
    return f

