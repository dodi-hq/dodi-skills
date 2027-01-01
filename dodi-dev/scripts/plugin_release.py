#!/usr/bin/env python3
"""The core of plugin-release.sh (KPR-1075): release dodi-dev.

One run fixes one target, the SHA origin's main has after the run's fetch,
and takes it through three steps: the owed dodi-dev-vX.Y.Z tags on origin,
the release checkout, and the three runtimes.

- **The version** at a commit is the X.Y.Z all five version-bearing
  manifests agree on (exactly one dodi-dev entry in each marketplace); a
  missing, unparseable or disagreeing manifest makes it undefined.
- **A release** of V is a commit on the target's first-parent line that
  changes a manifest against its first parent, carries V, has V above its
  first parent's version (or that has none), and is the first first-parent
  commit to carry V. The tip version's release is the first first-parent
  commit carrying the target's version.
- **Owed tags:** the tip version's release, and every release after the
  anchor (the newest release whose origin tag already resolves to its
  release commit). Releases at or before the anchor are history.
- **Refusals first** (exit 3): every refusal is decided from reads before
  the first write. **Holds** (exit 1): a guard check just before the
  fast-forward and before each runtime's update can still hold that step.
- **Legs in flight:** a process holding open a copy of LEG_FILES the
  run would replace, found with `lsof -t` on that named file (process ids
  only). A check is a point in time; the person running the release keeps
  the host from dispatching until the last line.
- **Paths are compared resolved, by identity:** every path the run compares
  or acts on (HOME, DODI_RELEASE_CHECKOUT, the runtimes' homes, marketplace
  sources, installed roots, the checkout's top) is its realpath, so
  `<dir>/link/..` is where the link leads, never `<dir>`; two resolved paths
  are the same place when the file system says so (the same device and
  inode), never by their spelling, which a case-insensitive volume does not
  fix. Once the checkout is found, the run names it as git reports its top.
- **Inspection failure is never absence:** a path is confirmed absent only
  when the kernel says a component is missing (ENOENT, ENOTDIR); a path the
  run cannot inspect (no search permission, an I/O error, a link loop, a
  resolved name it cannot confirm) is "could not tell", which refuses in
  preflight and holds a step at its guard check, never reads as "no leg".
- **Record data is typed exactly:** every field read from a record, a
  manifest or a `gh api` answer must be of exactly the JSON or TOML type the
  shape names before its value is read: `true` is never the integer 1, `2.0`
  never 2, a number never a string, a list never an object. A field of
  another type makes the record unreadable, or the version undefined.
- **Clean means no tracked change of any kind:** git runs with the
  configuration that could hide a change overridden, and an index entry
  flagged assume-unchanged or skip-worktree is dirt.
- **One input boundary:** every value read from outside the script (the
  environment, git configuration and output, install records, TOML and JSON,
  paths, command output) passes the validators below before it reaches git,
  the file system or a parser: exactly one value where one is expected, never
  empty, absolute where a path must be, no NUL or other control character,
  valid UTF-8, and bounded. **Fail closed by construction:** an error
  preflight did not expect is a refusal (exit 3), an error in one runtime's
  read is that runtime's unreadable line, and no input ends in a traceback.
- **No credential in any output:** no line the run prints carries the
  registered GitHub token or the userinfo of a URL (everything from the
  first `://` to the last `@` after it, whitespace and line breaks
  included) from an outside value; each becomes `[redacted]` and the rest
  of the text stays. The token is registered only when gh answers one
  well-formed token (TOKEN_SHAPE: 9 to 4,096 ASCII letters, digits and
  underscores) with exit 0; any other answer ends preflight with fixed text
  (Malformed). The guarantee holds for that shape and for URL userinfo
  only: scp-style userinfo, an unregistered token and a piece of the token
  are not recognised. scrub() is the one rule; shown() for each quoted
  value, tail() for command output and say() for every line apply it, each
  to the whole text before it escapes or cuts any, as short() does before
  it abbreviates a commit id. A reason collected before the token is
  registered keeps its outside values raw until it is printed (Later).
  Redaction changes display only: nothing the run decides on, compares or
  hands to a command passes through it.

Standard library only, every module imported here at start: the run may
replace the plugin root this file was read from, so nothing it executes is
read from disk after its first write.
"""
import datetime
import fcntl
import json
import os
import re
import shutil
import stat
import subprocess
import sys

REPOSITORY = "dodi-hq/dodi-skills"
GITHUB_HOST = "github.com"
IDENTITY = "may-dodi"
TAG_PREFIX = "dodi-dev-v"
TAGGER = {"name": "dodi-dev plugin-release", "email": "plugin-release@dodi-dev.invalid"}
MANIFESTS = (
    ".claude-plugin/marketplace.json",
    "dodi-dev/.claude-plugin/plugin.json",
    "dodi-dev/.codex-plugin/plugin.json",
    ".grok-plugin/marketplace.json",
    "dodi-dev/.grok-plugin/plugin.json",
)
# What a running session holds open: lane.py since 1.0.0, ai-dispatch.sh in the releases before it.
LEG_FILES = ("scripts/ai-dispatch.sh", "scripts/lane.py")
TOKEN_VARS = ("GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN")
# git's repository-locating variables (`git rev-parse --local-env-vars`): any
# of them would point `git -C <release checkout>` at another repository,
# object store, index, graft file or config, so no command inherits them.
GIT_LOCAL_VARS = ("GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT",
                  "GIT_OBJECT_DIRECTORY", "GIT_DIR", "GIT_WORK_TREE", "GIT_IMPLICIT_WORK_TREE", "GIT_GRAFT_FILE",
                  "GIT_INDEX_FILE", "GIT_NO_REPLACE_OBJECTS", "GIT_REPLACE_REF_BASE", "GIT_PREFIX",
                  "GIT_SHALLOW_FILE", "GIT_COMMON_DIR")
# Configuration that would change what git reports about the release
# checkout's work tree, overridden on every git call there, so no setting of
# the person's (in any config file, include or includeIf) can hide a tracked
# change: an fsmonitor hook or untracked cache that answers "unchanged", the
# stat shortcuts (ignoreStat, trustctime, checkStat), a mode change filemode
# ignores, and status's untracked or submodule filters. Index flags that hide
# changes (assume-unchanged, skip-worktree) are refused in checkout_problems().
GIT_OVERRIDES = ("-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false", "-c", "core.ignoreStat=false",
                 "-c", "core.trustctime=true", "-c", "core.checkStat=default", "-c", "core.fileMode=true",
                 "-c", "status.showUntrackedFiles=all", "-c", "diff.ignoreSubmodules=none")
MAX_TEXT = 4096  # a path, a URL, a setting or a token
MAX_RECORD_BYTES = 16 * 1024 * 1024  # an install record or an installed manifest
GIT_TIMEOUT = 120
FETCH_TIMEOUT = 300
GH_TIMEOUT = 120
LSOF_TIMEOUT = 60
CLI_TIMEOUT = 600
USAGE = "usage: plugin-release.sh [--check]"

SEMVER = re.compile(r"([0-9]{1,9})\.([0-9]{1,9})\.([0-9]{1,9})")  # ASCII digits, bounded
SLUG = re.compile(r"(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/\s]+/[^/\s]+?)(?:\.git)?/?")
OID = re.compile(r"[0-9a-f]{40}")
# the GitHub token's accepted shape (the header's "No credential in any output")
TOKEN_SHAPE = re.compile(r"[A-Za-z0-9_]{9,4096}")
PID = re.compile(r"[0-9]{1,10}")
CONTROL = re.compile("[\x00-\x1f\x7f-\x9f]")
SURROGATE = re.compile("[\ud800-\udfff]")
UNSAFE = re.compile("[\x00-\x1f\x7f-\x9f\ud800-\udfff]")

_secrets = []


class Refused(Exception):
    """A preflight read that refuses the run (exit 3)."""


class Stopped(Exception):
    """A write step that failed (exit 1); the steps before it stay done."""


class Malformed(Refused):
    """gh's answer for the token is not one well-formed token: preflight ends
    at once, and the run prints only this refusal's fixed text."""


MARKER = "[redacted]"


def scrub(text):
    """The one redaction rule (the header's "No credential in any output"):
    each run of overlapping occurrences of the registered token, then the
    userinfo of a URL (from the first `://` to the last `@` after it,
    whatever lies between, empty included), becomes `[redacted]`. Its
    properties are bounded to a well-formed token (TOKEN_SHAPE), the only
    kind identity() registers: one holds no `[`, `]`, `@`, `:`, `/` or
    whitespace and is longer than the marker's word, so a replacement makes
    no new match and moves no userinfo boundary. For that token and URL
    userinfo the rule is complete, idempotent, total and linear in the
    text's length; text holding neither is returned unchanged. For display
    only: no decision reads its result."""
    for s in _secrets:
        out, at, i = [], 0, text.find(s)
        while i != -1:
            start, end, i = i, i + len(s), text.find(s, i + 1)
            while i != -1 and i < end:  # an occurrence overlapping the run extends it
                end, i = i + len(s), text.find(s, i + 1)
            out += [text[at:start], MARKER]
            at = end
        if out:
            text = "".join(out) + text[at:]
    start = text.find("://")
    end = text.rfind("@", start + 3) if start != -1 else -1
    return text if end == -1 else text[:start + 3] + MARKER + text[end:]


def escaped(text):
    """`text` with every control character and lone surrogate written as an
    escape, so an outside value can never break a line or the encoding."""
    return UNSAFE.sub(lambda m: ("\\x%02x" if ord(m.group()) < 0x100 else "\\u%04x") % ord(m.group()), text)


def say(line=""):
    """One output line, whatever outside text it carries: redacted whole
    (scrub()) before it is escaped."""
    sys.stdout.buffer.write((escaped(scrub(line)) + "\n").encode("utf-8", "backslashreplace"))
    sys.stdout.flush()


def tail(text, n=5):
    """A command's output as one bounded clause, redacted whole (scrub())
    before any line is chosen or cut."""
    lines = [l for l in scrub(text).strip().splitlines() if l.strip()]
    return " | ".join(lines[-n:])[-600:]


def exactly(value, kind):
    """Whether a value read from a record, a manifest or a `gh api` answer is
    of exactly `kind` (str, int, bool, list or dict): Python's bool is an int,
    and `True == 1`, `2.0 == 2`, so isinstance() and == alone would read JSON
    `true` or `1.0` as the integer 1. Every type check on record data goes
    through here, before the value is compared."""
    return type(value) is kind


def is_version(v):
    return exactly(v, str) and SEMVER.fullmatch(v) is not None


def version_key(v):
    return tuple(int(x) for x in SEMVER.fullmatch(v).groups())


def short(sha):
    """A commit id's first 12 characters, cut after it is redacted whole."""
    return scrub(sha)[:12] if sha else "none"


# --- the input boundary: every outside value passes here ----------------------------

def text_problem(value, limit=MAX_TEXT):
    """Why `value` is not one well-formed text value, or None. A lone
    surrogate is how Python carries bytes that are not UTF-8 (in the
    environment, a file name or command output) and what a JSON or TOML
    surrogate escape decodes to. The reason never quotes the value."""
    if not exactly(value, str):
        return "is not text"
    if value == "":
        return "is empty"
    if len(value) > limit:
        return "is over %d characters long" % limit
    if CONTROL.search(value):
        return "holds a NUL or another control character"
    if SURROGATE.search(value):
        return "is not valid UTF-8"
    return None


def path_problem(value, limit=MAX_TEXT):
    """text_problem(), and a path must be absolute: a relative one would be
    read against the run's own directory."""
    problem = text_problem(value, limit)
    if problem is None and not os.path.isabs(value):
        problem = "is not an absolute path"
    return problem


class Uninspectable(Exception):
    """A path the run cannot inspect: whether it names a place, and which
    one, cannot be told. Never read as absence: preflight refuses on it, a
    guard check holds its step on it, and a runtime's reader makes it that
    runtime's unreadable line."""


def oserror(e):
    return e.strerror or type(e).__name__


def inspected(value):
    """(realpath, stat) of the place a well-formed absolute path names, or
    None only when it plainly names none: the kernel says a component is
    missing (ENOENT) or is not a directory (ENOTDIR), which it can say only
    after searching every directory above it. Every other failure (no search
    permission, an I/O error, a link loop, a value that is not a well-formed
    absolute path, a resolved name that is malformed or does not stat as the
    same file as the value) is Uninspectable, never None. Every symbolic link
    is followed and `..` applies to where the link led, as the kernel
    resolves it, never lexically: `<dir>/link/..` names the link target's
    parent, not `<dir>`."""
    problem = path_problem(value)
    if problem:
        raise Uninspectable("%s %s" % (shown(value), problem))
    try:
        st = os.stat(value)
    except (FileNotFoundError, NotADirectoryError):
        return None
    except (OSError, ValueError) as e:
        raise Uninspectable("%s cannot be inspected (%s)" % (shown(value), oserror(e) if isinstance(e, OSError)
                                                               else type(e).__name__))
    try:
        real = os.path.realpath(value)
        same = not path_problem(real) and os.path.samestat(st, os.stat(real))
    except (OSError, ValueError) as e:
        raise Uninspectable("%s exists but its resolved path cannot be confirmed (%s)"
                            % (shown(value), oserror(e) if isinstance(e, OSError) else type(e).__name__))
    if not same:
        raise Uninspectable("%s exists but its resolved path %s does not name the same file"
                            % (shown(value), shown(real)))
    return real, st


def resolved(value):
    """The fully resolved path of the place a well-formed absolute path
    names, or None only when it plainly names none (inspected());
    Uninspectable when the run cannot tell."""
    found = inspected(value)
    return found[0] if found else None


def acted_on(value):
    """The path the run acts on for a well-formed absolute path: its resolved
    path when it names a place, else the value exactly as given, never a
    lexical normalization of it. A value the run cannot inspect is also kept
    as given: every decision on it (the checkout's shape, a record's read,
    the leg check) inspects it again and refuses, holds or reads unreadable
    there, never as absence."""
    try:
        return resolved(value) or value
    except Uninspectable:
        return value


def shown(value, limit=160):
    """An outside value as a message may quote it: redacted whole (scrub(),
    on what repr() writes when it is not text), then escaped and bounded."""
    text = escaped(scrub(value if isinstance(value, str) else repr(value)))
    return text if len(text) <= limit else text[:limit] + "..."


class Quoted:
    """An outside value a message quotes, kept raw: shown() (or `show`,
    such as short()) writes it when the message is written, so it is
    redacted against the token registered by then."""

    def __init__(self, value, limit=160, show=None):
        self.value, self.limit, self.show = value, limit, show

    def __str__(self):
        return self.show(self.value) if self.show else shown(self.value, self.limit)


class Later:
    """A message formatted only when it is written (str()): `fmt % args`,
    each Quoted argument shown() then. For a reason collected before
    identity() registers the token and printed after it."""

    def __init__(self, fmt, *args):
        self.fmt, self.args = fmt, args

    def __str__(self):
        return self.fmt % self.args


def brief(error):
    """An unexpected error as one bounded clause."""
    return "%s: %s" % (type(error).__name__, shown(str(error), 300))


def strict_json(text):
    """json.loads admitting only JSON with one value per key: a key defined
    twice in one object, or NaN or Infinity, is a ValueError. Deep nesting
    raises RecursionError, which every caller handles."""
    def pairs(items):
        out = {}
        for k, v in items:
            if k in out:
                raise ValueError("a key is defined twice")
            out[k] = v
        return out

    def constant(name):
        raise ValueError("%s is not JSON" % name)
    return json.loads(text, object_pairs_hook=pairs, parse_constant=constant)


def home_dir():
    """HOME, which the run's lock, its default release checkout and the
    runtimes' homes sit under: the resolved path of the directory a
    well-formed absolute value names, or a refusal."""
    value = os.environ.get("HOME", "")
    problem = "is unset or empty" if value == "" else path_problem(value)
    if problem:
        raise Refused("HOME %s; the run's lock, its default release checkout and the runtimes' homes are read under it"
                      % problem)
    try:
        found = inspected(value)
    except Uninspectable as e:
        raise Refused("HOME cannot be inspected: %s; the run's lock, its default release checkout and the runtimes' "
                      "homes are read under it" % e)
    if found is None or not stat.S_ISDIR(found[1].st_mode):
        raise Refused("HOME (%s) names no directory; the run's lock, its default release checkout and the runtimes' "
                      "homes are read under it" % shown(value, 80))
    return found[0]


def base_env():
    """The process environment with no GitHub token and none of git's
    repository-locating variables in it: every command but the run's own
    `gh api` calls gets this."""
    env = dict(os.environ)
    for k in TOKEN_VARS + GIT_LOCAL_VARS:
        env.pop(k, None)
    env["GIT_TERMINAL_PROMPT"] = "0"
    return env


def run(argv, env=None, input_text=None, timeout=GIT_TIMEOUT, cwd=None):
    """(rc, stdout, stderr); a missing program, a timeout, or any other
    launch error (not executable, a bad format) is rc 127 / 124 / 126. Output
    that is not UTF-8 keeps its bytes as lone surrogates, which the
    validators refuse and say() escapes."""
    try:
        p = subprocess.run(argv, input=input_text.encode() if input_text is not None else None,
                           stdin=subprocess.DEVNULL if input_text is None else None,
                           capture_output=True, env=env if env is not None else base_env(),
                           timeout=timeout, cwd=cwd)
    except FileNotFoundError:
        return 127, "", "%s: not found" % argv[0]
    except subprocess.TimeoutExpired:
        return 124, "", "%s: no answer within %d s" % (argv[0], timeout)
    except (OSError, subprocess.SubprocessError) as e:
        return 126, "", "%s: cannot start: %s" % (argv[0], e)
    return p.returncode, p.stdout.decode("utf-8", "surrogateescape"), p.stderr.decode("utf-8", "surrogateescape")


class Git:
    """git in the release checkout; reads take no optional locks. Every call
    ignores replace refs (`--no-replace-objects`, whatever namespace they
    use), so history, ancestry and manifests read as the objects themselves,
    never as a local rewrite; a graft file, which no git switch ignores, is a
    preflight refusal. Origin is reached by the one URL checkout_shape()
    validated (`url`), never by the remote's name, so git fetches from and
    lists exactly the repository the run checked."""

    def __init__(self, path):
        self.path = path
        self.url = None

    def run(self, *args, input_text=None, timeout=GIT_TIMEOUT, write=False):
        return run(self.argv(write) + list(args), input_text=input_text, timeout=timeout)

    def argv(self, write=False):
        """git in the checkout, replace refs ignored, the reporting overrides
        set, and (for a read) no optional locks."""
        return (["git", "-C", self.path, "--no-replace-objects"] + list(GIT_OVERRIDES)
                + ([] if write else ["--no-optional-locks"]))

    def ok(self, *args, input_text=None, what=None):
        rc, out, err = self.run(*args, input_text=input_text)
        if rc != 0:
            raise Refused("git %s failed in %s (exit %d): %s" % (what or args[0], self.path, rc, tail(err)))
        return out

    def oid(self, rev):
        out = self.ok("rev-parse", "--verify", "--quiet", rev + "^{commit}", what="rev-parse " + rev).strip()
        if not OID.fullmatch(out):
            raise Refused("git rev-parse %s answered %r, not a commit id" % (rev, scrub(out)[:60]))  # redacted, then cut
        return out

    def is_ancestor(self, a, b):
        rc, _, err = self.run("merge-base", "--is-ancestor", a, b)
        if rc in (0, 1):
            return rc == 0
        raise Refused("git merge-base --is-ancestor failed in %s (exit %d): %s" % (self.path, rc, tail(err)))

    def first_parent_line(self, target):
        """The target's first-parent line, oldest first: [(sha, first parent or None)]."""
        out = self.ok("rev-list", "--first-parent", "--reverse", "--parents", target)
        line = []
        for l in out.splitlines():
            parts = l.split()
            if not parts:
                continue
            if not all(OID.fullmatch(x) for x in parts):
                raise Refused("git rev-list answered a line that is not commit ids in %s" % self.path)
            line.append((parts[0], parts[1] if len(parts) > 1 else None))
        return line

    def manifest_changing(self, line):
        """The line's commits that change a manifest against their first
        parent (a root against the empty tree), in line order."""
        if not line:
            return []
        stdin = "".join("%s\n" % s if p is None else "%s %s\n" % (s, p) for s, p in line)
        out = self.ok("diff-tree", "--stdin", "-r", "--name-only", "--no-renames", "--root", "--", *MANIFESTS,
                      input_text=stdin)
        changed, current = set(), None
        for l in out.splitlines():
            t = l.strip()
            if OID.fullmatch(t):
                current = t
            elif t and current is not None and t in MANIFESTS:
                changed.add(current)
        return [s for s, _ in line if s in changed]

    def versions_at(self, revs):
        """{rev: the version there, or None when undefined}, one cat-file --batch."""
        if not revs:
            return {}
        names = ["%s:%s" % (r, m) for r in revs for m in MANIFESTS]
        try:
            p = subprocess.run(self.argv() + ["cat-file", "--batch"],
                               input="".join(n + "\n" for n in names).encode(), capture_output=True,
                               env=base_env(), timeout=GIT_TIMEOUT)
        except (OSError, subprocess.SubprocessError) as e:
            raise Refused("git cat-file --batch failed in %s: %s" % (self.path, e))
        if p.returncode != 0:
            raise Refused("git cat-file --batch failed in %s (exit %d)" % (self.path, p.returncode))
        buf, at, texts = p.stdout, 0, []
        for n in names:
            eol = buf.find(b"\n", at)
            header = buf[at:eol].decode("utf-8", "replace") if eol >= 0 else ""
            if header.endswith(" missing"):
                texts.append(None)
                at = eol + 1
                continue
            m = re.fullmatch(r"[0-9a-f]+ ([a-z]+) ([0-9]+)", header)
            if m is None:
                raise Refused("git cat-file --batch answered an unexpected header for %s" % n)
            size = int(m.group(2))
            texts.append(utf8_or_none(buf[eol + 1:eol + 1 + size]) if m.group(1) == "blob" else None)
            at = eol + 1 + size + 1
        out = {}
        for i, r in enumerate(revs):
            out[r] = version_of(texts[i * len(MANIFESTS):(i + 1) * len(MANIFESTS)])
        return out

    def origin_tags(self):
        """{tag name: the commit (or object) origin's tag resolves to}, one
        ls-remote that peels annotated tags."""
        if self.url is None:
            raise Refused("origin's URL was never validated in %s" % self.path)
        rc, out, err = self.run("ls-remote", self.url, "refs/tags/%s*" % TAG_PREFIX, timeout=FETCH_TIMEOUT)
        if rc != 0:
            raise Refused("git ls-remote origin failed (exit %d): %s" % (rc, tail(err)))
        direct, peeled = {}, {}
        for l in out.splitlines():
            parts = l.split("\t")
            if len(parts) != 2 or not OID.fullmatch(parts[0]) or not parts[1].startswith("refs/tags/"):
                continue
            name = parts[1][len("refs/tags/"):]
            if name.endswith("^{}"):
                peeled[name[:-3]] = parts[0]
            else:
                direct[name] = parts[0]
        return {n: peeled.get(n, sha) for n, sha in direct.items()}


def utf8_or_none(data):
    """A manifest blob as text; one that is not UTF-8 is unparseable."""
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


def manifest_version(path, text):
    if text is None:
        return None
    try:
        d = strict_json(text)
    except (ValueError, RecursionError):
        return None
    if not exactly(d, dict):
        return None
    if path.endswith("/marketplace.json"):
        plugins = d.get("plugins")
        # every entry must be an object with a text name: an entry of another
        # shape may be dodi-dev's, so "exactly one" cannot be established
        if not exactly(plugins, list) or not all(exactly(p, dict) and exactly(p.get("name"), str) for p in plugins):
            return None
        entries = [p for p in plugins if p["name"] == "dodi-dev"]
        if len(entries) != 1:
            return None
        v = entries[0].get("version")
    else:
        v = d.get("version")
    return v if is_version(v) else None


def version_of(texts):
    agreed = None
    for path, text in zip(MANIFESTS, texts):
        v = manifest_version(path, text)
        if v is None or (agreed is not None and v != agreed):
            return None
        agreed = v
    return agreed


def find_releases(commits):
    """The releases among the first-parent line's manifest-changing commits,
    oldest first: [(version, sha)]."""
    seen, parent, out = set(), None, []
    for sha, v in commits:
        if v is not None and v not in seen and (parent is None or version_key(v) > version_key(parent)):
            out.append((v, sha))
        if v is not None:
            seen.add(v)
        parent = v
    return out


# --- the runtimes' install records (read, never `plugin list`) ---------------

class Unreadable(Exception):
    """An install record the run cannot establish: that runtime's
    unreadable line, never a guess."""


def same_path(a, b):
    """Whether two paths name the same existing place: both are resolved
    (resolved()), never lexically, so `<dir>/link/..` matches `<dir>` only
    when the link's target's parent is `<dir>`; then the file system decides,
    by device and inode, never the spelling: on a case-insensitive volume
    `/volumes/x` and `/Volumes/x` are one directory with two realpaths. A
    value that is not a well-formed absolute path, or plainly names nothing,
    names no place: it is never resolved against the run's own directory, and
    never reaches realpath(). A path the run cannot inspect is Uninspectable,
    never "not the same": whether it is cannot be told."""
    if path_problem(a) or path_problem(b):
        return False
    fa, fb = inspected(a), inspected(b)
    if fa is None or fb is None:
        return False
    return os.path.samestat(fa[1], fb[1])


def read_record(path, what):
    """A record's text, or None when there is none. A record over
    MAX_RECORD_BYTES, not UTF-8, or that cannot be opened is Unreadable."""
    try:
        with open(path, "rb") as f:
            data = f.read(MAX_RECORD_BYTES + 1)
    except (FileNotFoundError, NotADirectoryError):
        return None
    except OSError as e:
        raise Unreadable("%s cannot be read (%s)" % (what, e.strerror or type(e).__name__))
    if len(data) > MAX_RECORD_BYTES:
        raise Unreadable("%s is over %d bytes" % (what, MAX_RECORD_BYTES))
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        raise Unreadable("%s is not valid UTF-8" % what)


def root_version(root, manifest):
    """The version in an installed root's own manifest, or None when it
    cannot be read (so the runtime is never done)."""
    try:
        text = read_record(os.path.join(root, manifest), manifest)
        if text is None:
            return None
        d = strict_json(text)
        v = d.get("version") if exactly(d, dict) else None
        return v if is_version(v) else None
    except Exception:  # any root that cannot be read reads as no version
        return None


def runtime_home(env, name, default):
    """A runtime's home: `name` when set (empty counts as unset), else
    `default` under HOME. A malformed value is Unreadable."""
    value = env.get(name, "")
    if value != "":
        problem = path_problem(value)
        if problem:
            raise Unreadable("%s %s" % (name, problem))
        return acted_on(value)
    return acted_on(os.path.join(env_home(env), default))


def env_home(env):
    """HOME as a runtime's reader sees it; a malformed value is Unreadable."""
    home = env.get("HOME", "")
    problem = "is unset or empty" if home == "" else path_problem(home)
    if problem:
        raise Unreadable("HOME %s" % problem)
    return acted_on(home)


def installed(version, root, manifest):
    """An installed record; its root (a well-formed absolute path) is the
    directory it actually names, read and leg-checked there."""
    root = acted_on(root)
    return {"kind": "installed", "version": version, "root": root, "root_version": root_version(root, manifest)}


def unmanaged(detail):
    return {"kind": "unmanaged", "detail": detail}


def unreadable(detail):
    return {"kind": "unreadable", "detail": detail}


def load_json(text, what):
    """A record's JSON; Unreadable when it is not JSON, defines a key twice,
    or nests too deep."""
    try:
        return strict_json(text)
    except ValueError as e:
        raise Unreadable("%s is not JSON with one value per key (%s)" % (what, shown(str(e), 120)))
    except RecursionError:
        raise Unreadable("%s nests too deep" % what)


def read_claude(env, dev_skills):
    home = runtime_home(env, "CLAUDE_CONFIG_DIR", ".claude")
    markets = read_record(os.path.join(home, "plugins/known_marketplaces.json"), "known_marketplaces.json")
    if markets is None:
        return unmanaged("no plugins/known_marketplaces.json: no dodi-skills marketplace")
    m = load_json(markets, "known_marketplaces.json")
    if not exactly(m, dict):
        return unreadable("known_marketplaces.json is not an object")
    if "dodi-skills" not in m:
        return unmanaged("no dodi-skills marketplace in known_marketplaces.json")
    src = m["dodi-skills"].get("source") if exactly(m["dodi-skills"], dict) else None
    if not exactly(src, dict) or text_problem(src.get("source")):
        return unreadable("the dodi-skills marketplace's source is in an unknown shape")
    if src["source"] != "directory":
        return unmanaged("the dodi-skills marketplace is a %s source, not the release checkout"
                         % shown(src["source"]))
    if not exactly(src.get("path"), str):
        return unreadable("the dodi-skills marketplace's directory source has no path")
    problem = path_problem(src["path"])
    if problem:
        return unreadable("the dodi-skills marketplace's directory path %s" % problem)
    if not same_path(src["path"], dev_skills):
        return unmanaged("the dodi-skills marketplace is sourced at %s, not %s" % (shown(src["path"]), dev_skills))
    text = read_record(os.path.join(home, "plugins/installed_plugins.json"), "installed_plugins.json")
    if text is None:
        return unmanaged("no plugins/installed_plugins.json: dodi-dev is not installed")
    i = load_json(text, "installed_plugins.json")
    if (not exactly(i, dict) or not exactly(i.get("version"), int) or i["version"] != 2
            or not exactly(i.get("plugins"), dict)):
        return unreadable("installed_plugins.json is not the version-2 shape this script knows")
    if "dodi-dev@dodi-skills" not in i["plugins"]:
        return unmanaged("dodi-dev@dodi-skills is not installed")
    entries = i["plugins"]["dodi-dev@dodi-skills"]
    if not exactly(entries, list):
        return unreadable("dodi-dev@dodi-skills's entry is not a list")
    # an entry that is not an object, or whose scope is not text, may be the
    # user-scope install: which one is cannot be established
    if not all(exactly(e, dict) and ("scope" not in e or exactly(e["scope"], str)) for e in entries):
        return unreadable("dodi-dev@dodi-skills has an install entry in an unknown shape")
    user = [e for e in entries if e.get("scope") == "user"]
    if not user:
        return unmanaged("dodi-dev@dodi-skills has no user-scope install")
    if len(user) > 1:
        return unreadable("dodi-dev@dodi-skills has %d user-scope installs (ambiguous)" % len(user))
    e = user[0]
    # An installed root must be absolute: an empty or relative one would read
    # a manifest under the run's own directory.
    problem = path_problem(e.get("installPath"))
    if not is_version(e.get("version")) or problem:
        return unreadable("dodi-dev@dodi-skills's user-scope entry has no X.Y.Z version or no absolute installPath "
                          "(%s)" % (("its installPath " + problem) if problem else "its version is not X.Y.Z"))
    return installed(e["version"], e["installPath"], ".claude-plugin/plugin.json")


class TomlError(Exception):
    """A config.toml whose structure cannot be established."""


class TomlOpaque(object):
    """A value the reader keeps but never decides on: a number, a date, a
    multiline string."""

    def __init__(self, text):
        self.text = text


TOML_BARE = re.compile(r"[A-Za-z0-9_-]+")
TOML_SCALAR = re.compile(r"[A-Za-z0-9_:.+\-]+")
TOML_DATE = re.compile(r"\d{4}-\d{2}-\d{2}")
TOML_DEC = r"[+-]?(?:0|[1-9](?:_?[0-9])*)"
TOML_DIGITS = r"[0-9](?:_?[0-9])*"
TOML_EXP = r"[eE][+-]?" + TOML_DIGITS
TOML_DAY = r"\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])"
TOML_TIME = r"(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?"  # no leap second: never established
TOML_VALID_SCALAR = re.compile("|".join([
    TOML_DEC,
    r"0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*", r"0o[0-7](?:_?[0-7])*", r"0b[01](?:_?[01])*",
    r"%s(?:\.%s(?:%s)?|%s)" % (TOML_DEC, TOML_DIGITS, TOML_EXP, TOML_EXP),
    r"[+-]?(?:inf|nan)",
    r"%s(?:[Tt ]%s(?:[Zz]|[+-](?:[01]\d|2[0-3]):[0-5]\d)?)?" % (TOML_DAY, TOML_TIME),
    TOML_TIME,
]))
TOML_CONTROL = re.compile(r"[\x00-\x08\x0b-\x1f\x7f]")
TOML_ESCAPES = {"b": "\b", "t": "\t", "n": "\n", "f": "\f", "r": "\r", '"': '"', "\\": "\\"}
TOML_INT = re.compile(r"[+-]?[0-9_]+|0x[0-9A-Fa-f_]+|0o[0-7_]+|0b[01_]+")
TOML_DAY_PARTS = re.compile(r"([0-9]{4})-([0-9]{2})-([0-9]{2})")


class Toml(object):
    """A strict reader of a whole TOML document, as the CLI reads it: tables,
    arrays of tables, dotted and quoted keys, every string form (so a line
    inside a multiline string is never a header), arrays and inline tables.
    A table or key defined twice, or anything it cannot lex, is a TomlError:
    an ambiguous config is never read as a source. Strings and booleans are
    decoded; every other scalar must be a TOML integer, float or date-time
    and stays opaque. Anything else TOML 1.0 forbids (an unquoted string, a
    malformed or out-of-range number, a date not on the calendar, a control
    character, an unknown escape or a surrogate code point, a newline inside
    an inline table) is a TomlError too: a config the CLI cannot parse is
    never read as installed. Errors name a line, never content."""

    def __init__(self, text):
        self.s = text[1:] if text.startswith("\ufeff") else text
        self.s = self.s.replace("\r\n", "\n")
        self.i = 0
        self.explicit, self.dotted, self.inline, self.arrays = set(), set(), set(), set()

    def fail(self, what):
        raise TomlError("line %d: %s" % (self.s.count("\n", 0, self.i) + 1, what))

    def at(self, text):
        return self.s.startswith(text, self.i)

    def spaces(self):
        while self.i < len(self.s) and self.s[self.i] in " \t":
            self.i += 1

    def comment(self):
        end = self.s.find("\n", self.i)
        end = len(self.s) if end < 0 else end
        if TOML_CONTROL.search(self.s, self.i, end):
            self.fail("a control character in a comment")
        self.i = end

    def blank(self):
        """Whitespace, newlines and comments."""
        while self.i < len(self.s):
            c = self.s[self.i]
            if c in " \t\n":
                self.i += 1
            elif c == "#":
                self.comment()
            else:
                return

    def end_of_line(self):
        self.spaces()
        if self.at("#"):
            self.comment()
        if self.i < len(self.s) and self.s[self.i] != "\n":
            self.fail("expected the end of the line")

    def expect(self, text):
        self.spaces()
        if not self.at(text):
            self.fail("expected %r" % text)
        self.i += len(text)

    def basic(self):
        self.i += 1
        out = []
        while True:
            if self.i >= len(self.s) or self.s[self.i] == "\n":
                self.fail("an unterminated string")
            c = self.s[self.i]
            if TOML_CONTROL.match(c):
                self.fail("a control character in a string")
            if c == '"':
                self.i += 1
                return "".join(out)
            if c == "\\":
                e = self.s[self.i + 1:self.i + 2]
                if e in TOML_ESCAPES:
                    out.append(TOML_ESCAPES[e])
                    self.i += 2
                    continue
                if e not in ("u", "U"):
                    self.fail("an unknown escape in a string")
                out.append(chr(self.code_point()))
                continue
            out.append(c)
            self.i += 1

    def code_point(self):
        """Step over one \\u or \\U escape and return its code point: exactly
        4 or 8 hex digits naming a Unicode scalar value (never a surrogate,
        U+D800 to U+DFFF, and never past U+10FFFF), as TOML requires."""
        n = 4 if self.s[self.i + 1] == "u" else 8
        digits = self.s[self.i + 2:self.i + 2 + n]
        if not re.fullmatch(r"[0-9A-Fa-f]{%d}" % n, digits):
            self.fail("an unknown escape in a string")
        point = int(digits, 16)
        if point > 0x10FFFF or 0xD800 <= point <= 0xDFFF:
            self.fail("an escape that is not a Unicode scalar value")
        self.i += 2 + n
        return point

    def literal(self):
        end = self.s.find("'", self.i + 1)
        newline = self.s.find("\n", self.i + 1)
        if end < 0 or (0 <= newline < end):
            self.fail("an unterminated string")
        text = self.s[self.i + 1:end]
        if TOML_CONTROL.search(text):
            self.fail("a control character in a string")
        self.i = end + 1
        return text

    def multiline(self, delim):
        start = self.i
        self.i += 3
        while True:
            if self.i >= len(self.s):
                self.i = start
                self.fail("an unterminated multiline string")
            if TOML_CONTROL.match(self.s, self.i):
                self.fail("a control character in a multiline string")
            if delim == '"""' and self.s[self.i] == "\\":
                self.escape_in_multiline()
                continue
            if self.at(delim):
                self.i += 3
                for _ in range(2):  # up to two quotes may close the content
                    if self.at(delim[0]):
                        self.i += 1
                return TomlOpaque(self.s[start:self.i])
            self.i += 1

    def escape_in_multiline(self):
        """Step over one escape in a multiline basic string: a known escape,
        a \\u or \\U code point, or a line-ending backslash."""
        e = self.s[self.i + 1:self.i + 2]
        if e in TOML_ESCAPES:
            self.i += 2
            return
        if e in ("u", "U"):
            self.code_point()
            return
        m = re.compile(r"[ \t]*\n").match(self.s, self.i + 1)
        if m is None:
            self.fail("an unknown escape in a string")
        self.i = m.end()

    def key(self):
        self.spaces()
        parts = []
        while True:
            if self.at('"'):
                parts.append(self.basic())
            elif self.at("'"):
                parts.append(self.literal())
            else:
                m = TOML_BARE.match(self.s, self.i)
                if m is None:
                    self.fail("expected a key")
                parts.append(m.group(0))
                self.i = m.end()
            self.spaces()
            if not self.at("."):
                return tuple(parts)
            self.i += 1
            self.spaces()

    def value(self):
        if self.at('"""') or self.at("'''"):
            return self.multiline(self.s[self.i:self.i + 3])
        if self.at('"'):
            return self.basic()
        if self.at("'"):
            return self.literal()
        if self.at("["):
            return self.array()
        if self.at("{"):
            return self.table_value()
        m = TOML_SCALAR.match(self.s, self.i)
        if m is None:
            self.fail("expected a value")
        self.i = m.end()
        token = m.group(0)
        if TOML_DATE.fullmatch(token) and self.at(" ") and re.match(r"[0-9]", self.s[self.i + 1:self.i + 2]):
            self.i = TOML_SCALAR.match(self.s, self.i + 1).end()
            token = self.s[m.start():self.i]
        if token in ("true", "false"):
            return token == "true"
        if not TOML_VALID_SCALAR.fullmatch(token):
            self.fail("a value that is not TOML (an unquoted string, or a malformed number or date)")
        if TOML_INT.fullmatch(token) and not self.in_range(token):
            self.fail("an integer outside TOML's 64-bit range")
        day = TOML_DAY_PARTS.match(token)
        if day and not self.real_day(*(int(g) for g in day.groups())):
            self.fail("a date that is not on the calendar")
        return TomlOpaque(token)

    @staticmethod
    def in_range(token):
        """A TOML integer must fit a signed 64-bit integer; a hex, octal or
        binary one is never negative."""
        text = token.replace("_", "")
        base = {"0x": 16, "0o": 8, "0b": 2}.get(text[:2])
        if not base and len(text) > 20:  # past 19 digits and a sign; int() of a huge decimal raises on 3.11+
            return False
        value = int(text[2:], base) if base else int(text)
        return -(1 << 63) <= value < (1 << 63)

    @staticmethod
    def real_day(year, month, day):
        leap = year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
        days = (31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)[month - 1]
        return day <= days

    def array(self):
        self.i += 1
        items = []
        while True:
            self.blank()
            if self.at("]"):
                self.i += 1
                return items
            items.append(self.value())
            self.blank()
            if self.at(","):
                self.i += 1
            elif not self.at("]"):
                self.fail("expected ',' or ']' in an array")

    def table_value(self):
        """An inline table sits on one line: no newline or comment between
        its braces outside a value, and no trailing comma (TOML 1.0)."""
        self.i += 1
        table = {}
        self.spaces()
        if self.at("}"):
            self.i += 1
        else:
            while True:
                path = self.key()
                self.expect("=")
                self.spaces()
                self.assign(table, path, self.value())
                self.spaces()
                if self.at(","):
                    self.i += 1
                    self.spaces()
                elif self.at("}"):
                    self.i += 1
                    break
                else:
                    self.fail("expected ',' or '}' in an inline table")
        self.inline.add(id(table))
        return table

    def assign(self, table, path, value):
        for k in path[:-1]:
            node = table.get(k)
            if node is None:
                node = table[k] = {}
                self.dotted.add(id(node))
            elif not isinstance(node, dict) or id(node) not in self.dotted:
                self.fail("a dotted key extends a table defined elsewhere")
            table = node
        if path[-1] in table:
            self.fail("a key is defined twice")
        table[path[-1]] = value

    def descend(self, root, path):
        table = root
        for k in path:
            node = table.get(k)
            if node is None:
                node = table[k] = {}
            elif isinstance(node, list) and id(node) in self.arrays:
                node = node[-1]
            elif not isinstance(node, dict) or id(node) in self.inline:
                self.fail("a table header names a value")
            table = node
        return table

    def parse(self):
        root = {}
        current = root
        while True:
            self.blank()
            if self.i >= len(self.s):
                return root
            if self.at("[["):
                self.i += 2
                path = self.key()
                self.expect("]]")
                parent = self.descend(root, path[:-1])
                node = parent.get(path[-1])
                if node is None:
                    node = parent[path[-1]] = []
                    self.arrays.add(id(node))
                elif not isinstance(node, list) or id(node) not in self.arrays:
                    self.fail("an array of tables names another value")
                current = {}
                node.append(current)
            elif self.at("["):
                self.i += 1
                path = self.key()
                self.expect("]")
                parent = self.descend(root, path[:-1])
                current = parent.get(path[-1])
                if current is None:
                    current = parent[path[-1]] = {}
                elif (not isinstance(current, dict) or id(current) in self.inline or id(current) in self.explicit
                      or id(current) in self.dotted):
                    self.fail("a table is defined twice")
                self.explicit.add(id(current))
            else:
                path = self.key()
                self.expect("=")
                self.spaces()
                self.assign(current, path, self.value())
            self.end_of_line()


def read_codex(env, dev_skills):
    home = runtime_home(env, "CODEX_HOME", ".codex")
    config = read_record(os.path.join(home, "config.toml"), "config.toml")
    if config is None:
        return unmanaged("no config.toml: no dodi-skills marketplace")
    try:
        doc = Toml(config).parse()
    except (TomlError, RecursionError) as e:
        return unreadable("config.toml's structure cannot be established (%s)" % (e if isinstance(e, TomlError)
                                                                                  else "nested too deep"))
    markets = doc.get("marketplaces")
    market = markets.get("dodi-skills") if exactly(markets, dict) else markets
    if market is None:
        return unmanaged("config.toml has no [marketplaces.dodi-skills]")
    if not exactly(market, dict):
        return unreadable("config.toml's dodi-skills marketplace is not a table")
    kind, source = market.get("source_type"), market.get("source")
    if text_problem(kind) or not exactly(source, str):
        return unreadable("[marketplaces.dodi-skills] is in an unknown shape")
    if kind != "local":
        return unmanaged("the dodi-skills marketplace is a %s source, not the release checkout" % shown(kind))
    problem = path_problem(source)
    if problem:
        return unreadable("[marketplaces.dodi-skills]'s local source %s" % problem)
    if not same_path(source, dev_skills):
        return unmanaged("the dodi-skills marketplace is sourced at %s, not %s" % (shown(source), dev_skills))
    plugins = doc.get("plugins")
    plugin = plugins.get("dodi-dev@dodi-skills") if exactly(plugins, dict) else plugins
    if plugin is None:
        return unmanaged("dodi-dev@dodi-skills is not installed")
    if not exactly(plugin, dict):
        return unreadable('config.toml\'s dodi-dev@dodi-skills entry is not a table')
    enabled = plugin.get("enabled")
    if not exactly(enabled, bool):
        return unreadable('[plugins."dodi-dev@dodi-skills"] has no enabled flag this script knows')
    if not enabled:
        return unmanaged("dodi-dev@dodi-skills is disabled")
    cache = os.path.join(home, "plugins/cache/dodi-skills/dodi-dev")
    try:
        dirs = sorted(d.name for d in os.scandir(cache) if d.is_dir() and not d.name.startswith("."))
    except FileNotFoundError:
        return unmanaged("no installed copy under plugins/cache/dodi-skills/dodi-dev/")
    except OSError as e:
        return unreadable("plugins/cache/dodi-skills/dodi-dev/ cannot be listed (%s)" % (e.strerror or type(e).__name__))
    if not dirs:
        return unmanaged("no installed copy under plugins/cache/dodi-skills/dodi-dev/")
    if len(dirs) > 1:
        return unreadable("plugins/cache/dodi-skills/dodi-dev/ holds %d versions (ambiguous): %s"
                          % (len(dirs), shown(", ".join(dirs))))
    if not is_version(dirs[0]):
        return unreadable("plugins/cache/dodi-skills/dodi-dev/%s is not an X.Y.Z version directory" % shown(dirs[0]))
    return installed(dirs[0], os.path.join(cache, dirs[0]), ".codex-plugin/plugin.json")


def read_grok(env, dev_skills):
    text = read_record(os.path.join(env_home(env), ".grok/installed-plugins/registry.json"), "registry.json")
    if text is None:
        return unmanaged("no installed-plugins/registry.json: dodi-dev is not installed")
    r = load_json(text, "registry.json")
    # the schema marker is the integer 1 exactly: JSON true and 1.0 compare
    # equal to 1 in Python, and are another shape
    if (not exactly(r, dict) or not exactly(r.get("version"), int) or r["version"] != 1
            or not exactly(r.get("repos"), dict)):
        return unreadable("registry.json is not the version-1 shape this script knows")
    # a repo that is not an object, or whose plugins are not an object, may
    # carry dodi-dev: which repos do cannot be established
    if not all(exactly(repo, dict) and ("plugins" not in repo or exactly(repo["plugins"], dict))
               for repo in r["repos"].values()):
        return unreadable("registry.json has a repo in an unknown shape")
    carrying = [repo for repo in r["repos"].values() if "dodi-dev" in repo.get("plugins", {})]
    if not carrying:
        return unmanaged("no installed repo carries dodi-dev")
    ours = []
    for repo in carrying:
        market = repo.get("marketplace")
        src = market.get("source_url_or_path") if exactly(market, dict) else None
        if not exactly(src, str):
            return unreadable("a dodi-dev repo's marketplace source is in an unknown shape")
        problem = text_problem(src)
        if problem:
            return unreadable("a dodi-dev repo's marketplace source %s" % problem)
        # A URL, or any value that is not an absolute path, is another source.
        if os.path.isabs(src) and same_path(src, dev_skills):
            ours.append(repo)
    if not ours:
        return unmanaged("dodi-dev is installed from another source than %s" % dev_skills)
    if len(ours) > 1:
        return unreadable("%d repos carry dodi-dev from the release checkout (ambiguous)" % len(ours))
    repo = ours[0]
    entry = repo["plugins"]["dodi-dev"]
    v = entry.get("version") if exactly(entry, dict) else None
    problem = path_problem(repo.get("path"))
    if not is_version(v) or problem:
        return unreadable("the dodi-dev entry has no X.Y.Z version or no absolute path (%s)"
                          % (("its path " + problem) if problem else "its version is not X.Y.Z"))
    return installed(v, repo["path"], ".grok-plugin/plugin.json")


RUNTIMES = (
    ("claude", "Claude Code", read_claude, (["plugin", "marketplace", "update", "dodi-skills"], ["plugin", "update", "dodi-dev@dodi-skills"])),
    ("codex", "Codex", read_codex, (["plugin", "add", "dodi-dev@dodi-skills"],)),
    ("grok", "Grok Build", read_grok, (["plugin", "update", "dodi-dev"],)),
)


def is_done(rec, version):
    return rec["kind"] == "installed" and rec["version"] == version and rec["root_version"] == version


def describe(rec):
    if rec["kind"] != "installed":
        return rec["detail"]
    text = "the record reads %s" % rec["version"]
    if rec["root_version"] != rec["version"]:
        text += " but its installed root's manifest reads %s" % (rec["root_version"] or "nothing")
    return text


def read_runtime(read, dev_skills):
    """The per-runtime read seam: a value the boundary refuses, and any
    error no reader expects, is this runtime's unreadable line; the other
    runtimes still run."""
    try:
        return read(base_env(), dev_skills)
    except Unreadable as e:
        return unreadable(str(e))
    except Uninspectable as e:  # whether a source is the release checkout's cannot be told
        return unreadable("a path the record names cannot be inspected: %s" % e)
    except Exception as e:  # by construction: a new error type is unreadable too
        return unreadable("the record cannot be read: %s" % brief(e))


# --- legs in flight -------------------------------------------------------------

class LsofFailed(Exception):
    pass


def legs_on(path):
    """The process ids holding `path` open: [] only when lsof finds none, or
    the path plainly names no regular file (inspected() returns None, or a
    stat that is not a regular file). Uninspectable when the path cannot be
    inspected and LsofFailed when lsof cannot answer: either way the check
    cannot tell, and fails closed."""
    found = inspected(path)
    if found is None or not stat.S_ISREG(found[1].st_mode):
        return []
    real = found[0]
    rc, out, err = run(["lsof", "-t", "--", real], timeout=LSOF_TIMEOUT)
    pids = [l.strip() for l in out.splitlines() if l.strip()]
    if rc == 0 and pids and all(PID.fullmatch(p) for p in pids):
        return pids
    if rc == 1 and not pids and not err.strip():
        return []
    raise LsofFailed("lsof -t %s exited %d: %s" % (path, rc, tail(err) or "no answer"))


def leg_copies(what, plugin):
    return [(what, os.path.join(plugin, name)) for name in LEG_FILES]


def leg_problems(paths):
    """One reason per copy a leg holds open."""
    out = []
    for what, path in paths:
        try:
            pids = legs_on(path)
        except Uninspectable as e:
            out.append("the leg check cannot tell whether a dispatch leg holds %s open (%s): %s, so it fails closed"
                       % (path, what, e))
            continue
        except LsofFailed as e:
            out.append("lsof cannot run, so the leg check fails closed (%s)" % e)
            continue
        if pids:
            out.append("a dispatch leg holds %s open (%s, process %s); run again once it ends" % (path, what, ", ".join(pids)))
    return out


# --- settings, lock, identity ------------------------------------------------------

def release_checkout():
    """DODI_RELEASE_CHECKOUT: empty counts as unset (the default under HOME);
    any other value must pass the path boundary, or the run refuses. The run
    acts on the directory the value actually names (acted_on()), never on a
    lexical normalization of it."""
    value = os.environ.get("DODI_RELEASE_CHECKOUT", "")
    if value == "":
        return acted_on(os.path.join(home_dir(), ".dodi-dev", "release"))
    problem = path_problem(value)
    if problem:
        raise Refused("DODI_RELEASE_CHECKOUT %s (%s); set it to the release checkout's absolute path, or unset it for "
                      "~/.dodi-dev/release" % (problem, shown(value, 80)))
    return acted_on(value)


def take_lock():
    """The per-host run lock (flock: the OS releases it if the holder dies).
    A home or lock file the run cannot set up (not a directory, no access)
    is a refusal, decided before any write but the lock file itself."""
    home = os.path.join(home_dir(), ".dodi-dev")
    path = os.path.join(home, "plugin-release.lock")
    try:
        os.makedirs(home, mode=0o700, exist_ok=True)
        fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
    except OSError as e:
        raise Refused("the run lock %s cannot be set up (%s); make %s a directory this user can write"
                      % (path, e.strerror or type(e).__name__, home))
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        raise Refused("another plugin-release run holds %s; wait for it to end" % path)
    except OSError as e:
        os.close(fd)
        raise Refused("the run lock %s cannot be taken (%s)" % (path, e.strerror or type(e).__name__))
    return fd


def gh_env():
    """base_env() with no inherited host override: every gh call names
    github.com itself, so GH_HOST can redirect neither the token lookup nor
    the API calls away from the repository origin's host."""
    env = base_env()
    env.pop("GH_HOST", None)
    return env


def gh_api(method, path, token, body=None):
    """`gh api` on github.com with the token in its environment only."""
    env = gh_env()
    env["GH_TOKEN"] = token
    argv = ["gh", "api", "--hostname", GITHUB_HOST, "--method", method, path]
    if body is not None:
        argv += ["--input", "-"]
    return run(argv, env=env, input_text=json.dumps(body) if body is not None else None, timeout=GH_TIMEOUT)


def identity():
    """The release token, checked before it is registered or used: an empty
    answer is the no-token refusal; any other answer but a well-formed token
    from exit 0 is Malformed, and nothing of it reaches output."""
    rc, out, err = run(["gh", "auth", "token", "--hostname", GITHUB_HOST, "--user", IDENTITY], env=gh_env(),
                       timeout=GH_TIMEOUT)
    token = out.strip()
    if not token:
        raise Refused("the gh keyring has no %s token for %s (`gh auth token --hostname %s --user %s` exited %d); "
                      "log %s in to gh" % (IDENTITY, GITHUB_HOST, GITHUB_HOST, IDENTITY, rc, IDENTITY))
    if rc != 0 or not TOKEN_SHAPE.fullmatch(token):
        raise Malformed("gh's answer for the %s token is not one well-formed GitHub token (one word of 9 to 4,096 "
                        "ASCII letters, digits and underscores); log %s in to gh again" % (IDENTITY, IDENTITY))
    _secrets.append(token)
    rc, out, err = gh_api("GET", "user", token)
    login = None
    if rc == 0:
        try:
            answer = strict_json(out)
        except (ValueError, RecursionError):
            answer = None
        login = answer.get("login") if exactly(answer, dict) else None
    if not exactly(login, str) or login != IDENTITY:
        raise Refused("the release identity reads as %s, not %s (`gh api user` exited %d%s); fix the keyring's %s token"
                      % (shown(login) if login else "nothing", IDENTITY, rc, (": " + tail(err)) if rc else "", IDENTITY))
    return token


# --- preflight ---------------------------------------------------------------------

def checkout_problems(git, target):
    """(HEAD, [reason]) for the release checkout's state against the target.
    preflight() reads it before identity() registers the token and prints it
    after, so each reason that quotes or abbreviates an outside value is a
    Later, written only when it is printed."""
    problems = []
    rc, out, err = git.run("symbolic-ref", "--quiet", "--short", "HEAD")
    branch = out.strip() if rc == 0 else None  # decided on as git gave it, never on the shown (redacted) text
    if branch != "main":
        problems.append(Later("the release checkout %s is not on main (%s)",
                              git.path, Later("on %s", Quoted(branch)) if branch else "detached HEAD"))
    # "Any tracked change" must not depend on index flags that hide one from
    # git status: an assume-unchanged (lowercase tag) or skip-worktree (S, s)
    # entry is dirt whatever its file holds.
    rc, out, err = git.run("ls-files", "-v", "-z")
    if rc != 0:
        raise Refused("git ls-files failed in %s (exit %d): %s" % (git.path, rc, tail(err)))
    flagged = [e[2:] for e in out.split("\0") if e and (e[0] in "Ss" or e[0].islower())]
    if flagged:
        problems.append(Later("the release checkout %s is dirty or may be: %d index entr%s marked assume-unchanged or "
                              "skip-worktree, which hide tracked changes from git status (first: %s); clear the flags "
                              "by hand (`git update-index --no-assume-unchanged` / `--no-skip-worktree`, or turn "
                              "sparse checkout off) and restore any change they hid",
                              git.path, len(flagged), "y" if len(flagged) == 1 else "ies", Quoted(flagged[0])))
    rc, out, err = git.run("status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none")
    if rc != 0:
        raise Refused("git status failed in %s (exit %d): %s" % (git.path, rc, tail(err)))
    dirty = [l for l in out.splitlines() if l.strip()]
    if dirty:
        problems.append(Later("the release checkout %s is dirty (%d path%s, first: %s); clean it by hand",
                              git.path, len(dirty), "" if len(dirty) == 1 else "s", Quoted(dirty[0][3:])))
    head = git.oid("HEAD")
    if not git.is_ancestor(head, target):
        problems.append(Later("the release checkout %s has diverged: HEAD %s is not an ancestor of origin/main %s",
                              git.path, Quoted(head, show=short), Quoted(target, show=short)))
    return head, problems


def origin_url(git):
    """(the release checkout's one origin URL, None) or (None, why not).
    Every value git holds for remote.origin.url is read (`--get-all`, NUL
    separated): with more than one, `git fetch origin` would use the first
    while `git config --get` reads the last, so the origin is ambiguous and
    refused. The one value must pass the text boundary and name the
    repository; the run then hands git that URL itself."""
    rc, out, err = git.run("config", "--null", "--get-all", "remote.origin.url")
    if rc == 1 and out == "":
        return None, "the release checkout's origin is unset, not the GitHub repository %s" % REPOSITORY
    if rc != 0 or not out.endswith("\0"):
        return None, "git cannot read the release checkout's origin URL (exit %d): %s" % (rc, tail(err) or "no answer")
    values = out[:-1].split("\0")
    if len(values) != 1:
        return None, ("the release checkout's origin has %d URLs (git fetches from the first, and a plain read gives the "
                      "last), so which repository it is cannot be established; keep exactly one remote.origin.url"
                      % len(values))
    url = values[0]
    problem = text_problem(url)
    if problem:
        return None, "the release checkout's origin URL %s, so it is not the GitHub repository %s" % (problem, REPOSITORY)
    m = SLUG.fullmatch(url)
    if m is None or m.group(1).lower() != REPOSITORY:
        return None, "the release checkout's origin is %s, not the GitHub repository %s" % (shown(url), REPOSITORY)
    return url, None


def checkout_shape(git):
    """Why the path is not a release checkout (missing, not a work tree, or
    an origin other than the repository), or None; on None, git.url is the
    validated origin URL."""
    try:
        found = inspected(git.path)
    except Uninspectable as e:
        return "the release checkout cannot be inspected: %s" % e
    if found is None or not stat.S_ISDIR(found[1].st_mode):
        return "the release checkout %s is missing; the one-time setup clones the repository there" % git.path
    rc, top, err = git.run("rev-parse", "--show-toplevel")
    top = top[:-1] if top.endswith("\n") else top
    try:
        same = rc == 0 and same_path(top, git.path)
        real = resolved(top) if same else None
    except Uninspectable as e:
        return "the release checkout %s cannot be inspected against git's top: %s" % (git.path, e)
    if not same or real is None:
        return "the release checkout %s is not the top of a git work tree" % git.path
    # the same directory (same_path() checked its identity); from here the run
    # names it as git does, so every line and every git call agree
    git.path = real
    url, why = origin_url(git)
    if why:
        return why
    git.url = url
    return None


def preflight(check):
    """Every read the run decides on; Refused when any refusal holds."""
    home_dir()
    path = release_checkout()
    lock = None if check else take_lock()
    git = Git(path)
    shape = checkout_shape(git)
    if shape:
        raise Refused(shape)
    path = git.path
    rc, _, err = git.run("fetch", "--quiet", "--no-tags", git.url, "+refs/heads/main:refs/remotes/origin/main",
                         timeout=FETCH_TIMEOUT, write=True)
    if rc != 0:
        raise Refused("git fetch of origin main failed in %s (exit %d): %s" % (path, rc, tail(err)))
    rc, out, err = git.run("rev-parse", "--is-shallow-repository")
    if rc != 0 or out.strip() not in ("true", "false"):
        raise Refused("git cannot say whether %s is a shallow clone (exit %d): %s" % (path, rc, tail(err) or "no answer"))
    if out.strip() == "true":
        raise Refused("the release checkout %s is a shallow clone: its first-parent line, which decides every release, "
                      "is incomplete; run `git -C %s fetch --unshallow origin` by hand" % (path, path))
    rc, out, err = git.run("rev-parse", "--git-path", "info/grafts")
    if rc != 0 or text_problem(out.strip()):
        raise Refused("git cannot name %s's graft file (exit %d): %s" % (path, rc, tail(err) or "no answer"))
    grafts = os.path.join(path, out.strip())
    try:
        os.lstat(grafts)
        graft = True
    except (FileNotFoundError, NotADirectoryError):
        graft = False
    except OSError as e:
        raise Refused("whether the release checkout %s has a graft file %s cannot be told (%s): git would read every "
                      "commit's parents through one; make it readable by hand" % (path, grafts, oserror(e)))
    if graft:
        raise Refused("the release checkout %s has a graft file %s: git reads every commit's parents through it, so "
                      "the first-parent line that decides every release may not be origin's; remove it by hand"
                      % (path, grafts))
    target = git.oid("refs/remotes/origin/main")
    version = git.versions_at([target])[target]
    if version is None:
        raise Refused("the dodi-dev version at origin/main %s is undefined: the five manifests are missing, "
                      "unparseable or disagree" % short(target))
    problems = []
    head, found = checkout_problems(git, target)
    problems += found
    token = None
    try:
        token = identity()
    except Malformed:
        raise  # ends preflight at once: no reason collected before it is printed
    except Refused as e:
        problems.append(str(e))
    line = git.first_parent_line(target)
    changing = git.manifest_changing(line)
    versions = git.versions_at(changing)
    commits = [(s, versions[s]) for s in changing]
    releases = find_releases(commits)
    tip = next((s for s, v in commits if v == version), None)
    if tip is None:
        raise Refused("no first-parent commit of origin/main %s carries its version %s" % (short(target), version))
    tags = git.origin_tags()
    anchor = None
    for i, (v, s) in enumerate(releases):
        if tags.get(TAG_PREFIX + v) == s:
            anchor = i
    owed = [r for i, r in enumerate(releases) if anchor is not None and i > anchor]
    if (version, tip) not in owed:
        owed.append((version, tip))
    order = {s: i for i, (s, _) in enumerate(line)}
    owed.sort(key=lambda r: order[r[1]])
    steps = []
    for v, s in owed:
        name = TAG_PREFIX + v
        at = tags.get(name)
        if at is None:
            steps.append((name, v, s, "absent"))
        elif at == s:
            steps.append((name, v, s, "done"))
        else:
            steps.append((name, v, s, "conflict"))
            problems.append("the tag %s on origin resolves to %s, not the release commit %s; the tag is never moved: "
                            "delete or move it on origin by hand" % (name, at, s))
    dev_skills = path
    records = [(key, label, read, verbs, read_runtime(read, dev_skills)) for key, label, read, verbs in RUNTIMES]
    copies = []
    if head != target:
        copies += leg_copies("the release checkout's copy", os.path.join(path, "dodi-dev"))
    for key, label, read, verbs, rec in records:
        if rec["kind"] == "installed" and not is_done(rec, version):
            copies += leg_copies("%s's installed copy" % label, rec["root"])
    problems += leg_problems(copies)
    return {"path": path, "git": git, "lock": lock, "target": target, "version": version, "head": head,
            "token": token, "tags": steps, "records": records, "dev_skills": dev_skills, "problems": problems}


def report_check(p):
    for name, v, s, state in p["tags"]:
        say("tag %s: %s" % (name, "already at %s" % s if state == "done" else "would be created at %s" % s))
    if p["head"] == p["target"]:
        say("checkout %s: already at the target %s" % (p["path"], short(p["target"])))
    else:
        say("checkout %s: would fast-forward %s -> %s" % (p["path"], short(p["head"]), short(p["target"])))
    for key, label, read, verbs, rec in p["records"]:
        if is_done(rec, p["version"]):
            say("runtime %s: already at %s" % (key, p["version"]))
        elif rec["kind"] == "installed":
            say("runtime %s: would update (%s)" % (key, describe(rec)))
        elif rec["kind"] == "unmanaged":
            say("runtime %s: would fail: not installed from the release checkout: %s" % (key, rec["detail"]))
        else:
            say("runtime %s: would fail: record unreadable: %s" % (key, rec["detail"]))
    say("plugin-release --check: nothing written beyond the fetch (exit 0)")
    return 0


# --- the write steps -----------------------------------------------------------

def tag_step(p):
    """Create each owed tag, oldest first, and read every create back."""
    git = p["git"]
    for name, v, s, state in p["tags"]:
        if state == "done":
            say("tag %s: already at %s" % (name, s))
            continue
        now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        body = {"tag": name, "message": "dodi-dev %s\n\nRelease commit %s.\n" % (v, s), "object": s,
                "type": "commit", "tagger": dict(TAGGER, date=now)}
        rc, out, err = gh_api("POST", "repos/%s/git/tags" % REPOSITORY, p["token"], body)
        obj = None
        if rc == 0:
            try:
                answer = strict_json(out)
            except (ValueError, RecursionError):
                answer = None
            obj = answer.get("sha") if exactly(answer, dict) else None
        why = None
        if not exactly(obj, str) or not OID.fullmatch(obj):
            why = "GitHub's tag-object create failed (exit %d): %s" % (rc, tail(err or out) or "no sha")
        else:
            rc, out, err = gh_api("POST", "repos/%s/git/refs" % REPOSITORY, p["token"],
                                  {"ref": "refs/tags/" + name, "sha": obj})
            if rc != 0:
                why = "GitHub's ref create failed (exit %d): %s" % (rc, tail(err or out))
        at = git.origin_tags().get(name)
        if at == s:
            say("tag %s: %s at %s" % (name, "created" if why is None else "already on origin", s))
        elif at is None:
            raise Stopped("tag %s: %s; origin has no such tag" % (name, why or "the created tag does not read back"))
        else:
            raise Stopped("tag %s: origin's tag now resolves to %s, not the release commit %s; the next run refuses on it"
                          % (name, at, s))


def checkout_step(p):
    """Fast-forward the release checkout to the target behind its guard
    check: True when it is at the target, False when the check holds it."""
    git, target, path = p["git"], p["target"], p["path"]
    shape = checkout_shape(git)
    held = [shape] if shape else []
    if not held:
        # The branch and cleanliness checks hold at the target too: the
        # runtimes install from this tree, so a checkout someone moved and
        # dirtied after preflight must never reach them.
        head, found = checkout_problems(git, target)
        held += found
        if head == target and not held:
            say("checkout %s: already at the target %s" % (path, short(target)))
            return True
        if head != target:
            held += leg_problems(leg_copies("the release checkout's copy", os.path.join(path, "dodi-dev")))
    if held:
        for reason in held:
            say("checkout %s: held: %s" % (path, reason))
        return False
    rc, _, err = git.run("-c", "core.hooksPath=/dev/null", "merge", "--ff-only", "--quiet", target, write=True)
    if rc != 0:
        raise Stopped("checkout %s: the fast-forward to %s failed (exit %d): %s" % (path, short(target), rc, tail(err)))
    now = git.oid("HEAD")
    if now != target:
        raise Stopped("checkout %s: HEAD reads %s after the fast-forward, not %s" % (path, short(now), short(target)))
    say("checkout %s: fast-forwarded %s -> %s" % (path, short(head), short(target)))
    return True


def one_runtime(key, label, read, verbs, version, dev_skills):
    """One runtime's line; True when it reads back the target."""
    rec = read_runtime(read, dev_skills)
    if is_done(rec, version):
        say("runtime %s: already at %s" % (key, version))
        return True
    if rec["kind"] == "unmanaged":
        say("runtime %s: failed: not installed from the release checkout: %s" % (key, rec["detail"]))
        return False
    if rec["kind"] == "unreadable":
        say("runtime %s: failed: the install record is unreadable: %s" % (key, rec["detail"]))
        return False
    held = leg_problems(leg_copies("%s's installed copy" % label, rec["root"]))
    for reason in held:
        say("runtime %s: held: %s" % (key, reason))
    if held:
        return False
    env = base_env()
    exe = shutil.which(key, path=env.get("PATH", ""))
    if exe is None:
        say("runtime %s: failed: %s is not on PATH" % (key, key))
        return False
    failed = None
    for args in verbs:
        rc, out, err = run([exe] + list(args), env=env, timeout=CLI_TIMEOUT)
        if rc != 0:
            failed = "`%s %s` exited %d: %s" % (key, " ".join(args), rc, tail(out + "\n" + err) or "no output")
            break
    post = read_runtime(read, dev_skills)
    if failed is not None:
        say("runtime %s: failed: %s; %s" % (key, failed, describe(post)))
        return False
    if not is_done(post, version):
        say("runtime %s: failed: the update exited 0, but %s, not %s" % (key, describe(post), version))
        return False
    say("runtime %s: updated %s -> %s" % (key, rec["version"], version))
    return True


def runtime_step(p):
    """Every runtime runs, each on its own line, even after another fails or
    is held. True when every runtime reads back the target. An error no step
    expects is that runtime's failure line, and the others still run."""
    results = []
    for key, label, read, verbs, _ in p["records"]:
        try:
            results.append(one_runtime(key, label, read, verbs, p["version"], p["dev_skills"]))
        except Exception as e:  # by construction: one runtime never stops the others
            say("runtime %s: failed: an error the run does not expect: %s" % (key, brief(e)))
            results.append(False)
    return all(results)


def main(argv):
    if argv in (["-h"], ["--help"]):
        say(USAGE)
        return 0
    if argv not in ([], ["--check"]):
        sys.stderr.write("plugin-release: %s\n" % USAGE)
        return 2
    check = argv == ["--check"]
    try:
        p = preflight(check)
    except Refused as e:
        p = {"problems": [str(e)]}
    except Exception as e:  # the preflight seam: an error no read expects is a refusal, by construction
        p = {"problems": ["preflight met an error it does not expect (%s)" % brief(e)]}
    if p["problems"]:
        for reason in p["problems"]:
            say("refused: %s" % reason)
        say("plugin-release: refused in preflight; nothing was written beyond the fetch (exit 3)")
        return 3
    say("target: origin/main %s, dodi-dev %s" % (p["target"], p["version"]))
    try:
        if check:
            return report_check(p)
        tag_step(p)
        if not checkout_step(p):
            say("plugin-release: held at the checkout; the tags above stay, no runtime was called, "
                "and a re-run once the cause is gone continues (exit 1)")
            return 1
        done = runtime_step(p)
    except Exception as e:  # Stopped, Refused, and by construction any error a write step does not expect
        say("stopped: %s" % (e if isinstance(e, (Stopped, Refused)) else "an error the run does not expect: " + brief(e)))
        say("plugin-release: incomplete; the lines above say what is done, and a re-run continues (exit 1)")
        return 1
    if not done:
        say("plugin-release: incomplete: not every runtime reads back dodi-dev %s; the lines above say what is "
            "done, and a re-run continues (exit 1)" % p["version"])
        return 1
    say("plugin-release: dodi-dev %s is released: tagged on origin, the checkout at %s, every runtime at %s (exit 0)"
        % (p["version"], short(p["target"]), p["version"]))
    return 0


if __name__ == "__main__":
    try:
        code = main(sys.argv[1:])
    except Exception as e:  # the last guard: never a traceback
        say("plugin-release: stopped by an error the run does not expect: %s (exit 1)" % brief(e))
        code = 1
    sys.exit(code)
