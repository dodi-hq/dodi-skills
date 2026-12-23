#!/usr/bin/env python3
"""The audited repository binding (KPR-796 § 1, KPR-797 § 4): a checkout's
`origin` as the HOST/OWNER/NAME every gh read names. One binding, one host
reader: tree-step.sh loads this module by its path and names it to its gh
reads, and epic-step.sh's and reconcile-step.sh's PR list reads (KPR-801)
and tree-write.sh's landing reads (KPR-1009) import it; tests/test-origin-host-parity.sh holds it, through tree-step.sh,
to hook-gate2-guard.sh's fallback reading. Moved verbatim from tree-step.sh
(KPR-801 pre-PR r1, finding 5): a list read naming only OWNER/NAME is
resolved by gh against GH_HOST, so a session whose GH_HOST names another
authenticated host read that host's same-named repository."""
import re
import subprocess


class Unbound(Exception):
    """The checkout has no GitHub origin: no audited repository."""


_REPOS = {}


def run(cmd, cwd=None):
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)
    return r.returncode, r.stdout, r.stderr


def hostn(h):
    """A host as gh names it: lowercased, no trailing dot, any *.github.com
    (www., ssh., api.) is github.com. hook-gate2-guard.sh's hostn, mirrored
    exactly (final r1): one binding, one host reader; tests/
    test-origin-host-parity.sh holds both to one table."""
    h = h.lower().rstrip(".")
    return "github.com" if h.endswith(".github.com") else h


def parse_remote(url, run=run):
    """(host, owner/name) of a GitHub-style remote URL (https://host/o/n,
    ssh://git@host/o/n, git@host:o/n, each with or without .git), or None.
    The host is read as hook-gate2-guard.sh's fallback reads origin's: an
    SSH host (ssh:// or scp form) that is a plain name is resolved through
    `ssh -G` (a ~/.ssh/config alias, as gh resolves it), then hostn. <run>
    is the caller's command runner (tree-step.sh passes its own)."""
    u = (url or "").strip()
    m = re.fullmatch(r"(?:https?://(?:[^@/]+@)?|ssh://(?:[^@/]+@)?|[^@/:]+@)([A-Za-z0-9.-]+)(?::\d+)?[:/]"
                     r"([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?/?", u)
    if not m:
        return None
    host = m.group(1)
    if (u.startswith("ssh://") or "://" not in u) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.-]*", host):
        rc, out, _ = run(["ssh", "-G", host])
        got = [l.split()[1] for l in out.splitlines() if len(l.split()) > 1 and l.split()[0] == "hostname"] \
            if rc == 0 else []
        host = got[0] if got else host
    return hostn(host), "%s/%s" % (m.group(2), m.group(3))


def audited(repo, run=run, cache=_REPOS):
    """(host, owner/name): the --repo checkout's `origin` (KPR-796 § 1
    binding), read as hook-gate2-guard.sh reads it: `git remote get-url
    origin`, which expands `url.<base>.insteadOf` (KPR-797 § 4, KPR-796
    advisory A), never the raw configured value. gh's own inference from the
    working directory is never used: every gh read names this repository, so
    a checkout of another repository never reads an empty PR list as clean.
    Raises Unbound when the checkout has no GitHub origin. <run> and <cache>
    are the caller's (tree-step.sh passes its own runner and _REPOS)."""
    if repo not in cache:
        rc, out, _ = run(["git", "-C", repo, "remote", "get-url", "origin"])
        got = parse_remote(out, run) if rc == 0 else None
        if not got:
            raise Unbound("no GitHub origin in %s: the audited repository is the checkout's origin" % repo)
        cache[repo] = got
    return cache[repo]


def gh_repo(repo):
    """The --repo argument naming the audited repository to every gh read,
    always HOST/OWNER/NAME: gh resolves a bare OWNER/NAME against GH_HOST,
    so a session whose GH_HOST names another authenticated host would read
    that host's same-named repository (an empty PR list there reads clean)."""
    host, name = audited(repo)
    return "%s/%s" % (host, name)


def bound_pr_url(url, bound, pr_url):
    """Whether a PR URL a list read answered names the audited repository
    <bound> (HOST/OWNER/NAME), by <pr_url>'s (host, owner/name, number)
    groups: the host as gh names it (hostn), owner/name case-insensitively
    (tree-step.sh pr_base's comparison)."""
    m = pr_url.fullmatch(url) if isinstance(url, str) else None
    host, name = bound.split("/", 1)
    return bool(m) and hostn(m.group(1)) == host and m.group(2).lower() == name.lower()
