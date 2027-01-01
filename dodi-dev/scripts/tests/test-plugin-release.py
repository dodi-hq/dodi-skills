#!/usr/bin/env python3
"""KPR-1075 § 9 — plugin-release.sh against a scratch host.

Nothing here touches the network, the real HOME, a real checkout, remote or
runtime. Each external effect is isolated:

- Git remote: a scratch bare repository plays origin. The scratch release
  clone's origin URL is https://github.com/dodi-hq/dodi-skills.git, rewritten by
  git URL rewriting (in the scratch HOME's .gitconfig) to that bare
  repository, so the run derives the slug and ls-remote reads the fake.
- GitHub API: a fake `gh` first on PATH answers `auth token --user`, `api
  user` and the two creates; the creates write a real annotated tag and ref
  into the bare repository. It records every call, with whether the token
  was in its environment.
- Three CLIs: fake `claude`, `codex` and `grok` first on PATH write install
  records under the scratch HOME in the shapes the readers parse, record
  their calls, and fail when told to.
- Lock and homes: under the scratch HOME.
- Legs: a real background `bash` holding a scratch copy of ai-dispatch.sh
  open, stopped by its exact process id.
- Changes after preflight: a fake makes them as a side effect of a call it
  answers (the fake gh at a ref create, a fake CLI at its update), recording
  the leg's process id for the test to stop.

The fakes' behaviour comes from a control file in the scratch directory, never
from the environment, so the fake token is in no environment but the one the
script gives its own `gh api` calls.
"""
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
ENTRY = os.path.join(SRC, "plugin-release.sh")
CORE = os.path.join(SRC, "plugin_release.py")
TOKEN = "ghp_FAKEtokenKPR1075xxxxxxxxxxxxxxxxxx"
URL = "https://github.com/dodi-hq/dodi-skills.git"
LEG = "while :; do sleep 0.2; done\n"

FAILS = []
CASES = []


def fail(msg):
    FAILS.append(msg)


def check(cond, msg):
    if not cond:
        fail(msg)
    return cond


# The fakes. One Python file serves every CLI; `{ROOT}` is the scratch dir.
FAKE = r'''#!/usr/bin/env python3
import json, os, shutil, subprocess, sys, time
ROOT = {ROOT!r}
NAME = os.path.basename(sys.argv[0])
ARGS = sys.argv[1:]
TOKEN = open(os.path.join(ROOT, "token")).read()
HIDDEN = "dodi-dev/scripts/ai-dispatch.sh"

def ctl():
    try:
        return json.load(open(os.path.join(ROOT, "ctl.json")))
    except FileNotFoundError:
        return {{}}

def log(**extra):
    row = {{"argv": ARGS, "token_in_env": any(TOKEN in v for v in os.environ.values()),
           "gh_token_env": os.environ.get("GH_TOKEN") == TOKEN}}
    row.update(extra)
    with open(os.path.join(ROOT, "logs", NAME + ".calls"), "a") as f:
        f.write(json.dumps(row) + "\n")

def leg(path):
    p = subprocess.Popen(["bash", path], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL)
    with open(os.path.join(ROOT, "legs.pids"), "a") as f:
        f.write("%d\n" % p.pid)
    deadline = time.time() + 10
    while time.time() < deadline:
        if subprocess.run(["lsof", "-t", "--", path], capture_output=True).stdout.strip():
            return
        time.sleep(0.05)

def side_effect(spec):
    kind, _, path = spec.partition(":")
    if kind == "leg":
        leg(path)
    elif kind == "dirty":
        open(path, "a").write("dirty\n")
    elif kind == "lock":
        os.chmod(path, 0)  # no search permission: the test restores it
    elif kind == "advance":
        git("-C", path, "merge", "--ff-only", "-q", "refs/remotes/origin/main")
    elif kind == "detach":
        git("-C", path, "checkout", "-q", "--detach", "refs/remotes/origin/main")
    elif kind == "origin":  # "origin:<checkout>|<url>": the origin changes after preflight
        where, _, url = path.partition("|")
        git("-C", where, "remote", "set-url", "origin", url)
    elif kind in ("assume-unchanged", "skip-worktree"):
        # a tracked edit git status cannot see: the flag, then the edit
        git("-C", path, "update-index", "--" + kind, HIDDEN)
        open(os.path.join(path, HIDDEN), "a").write("# hidden edit\n")

def git(*a, **k):
    return subprocess.run(["git"] + list(a), capture_output=True, text=True, **k)

def gh_host():
    """The host gh would act on: --hostname, else GH_HOST, else github.com."""
    if "--hostname" in ARGS:
        return ARGS[ARGS.index("--hostname") + 1]
    return os.environ.get("GH_HOST") or "github.com"

def gh():
    c = ctl()
    host = gh_host()
    if ARGS[:2] == ["auth", "token"]:
        log(host=host)
        if host != "github.com":
            sys.stderr.write("no oauth token found for %s account may-dodi\n" % host)
            sys.exit(1)
        if c.get("gh_no_user"):
            sys.stderr.write("no oauth token found for github.com account may-dodi\n")
            sys.exit(1)
        if "gh_token_answer" in c:  # an answer other than the keyring's token, and its exit code
            sys.stdout.buffer.write((c["gh_token_answer"] + "\n").encode("utf-8", "surrogateescape"))
            sys.exit(c.get("gh_token_exit", 0))
        sys.stdout.write(TOKEN + "\n")
        return
    if ARGS[0] != "api":
        log(); sys.exit(2)
    method = ARGS[ARGS.index("--method") + 1] if "--method" in ARGS else "GET"
    rest, i = [], 1
    while i < len(ARGS):
        if ARGS[i] in ("--method", "--hostname", "--input"):
            i += 2
            continue
        if not ARGS[i].startswith("-"):
            rest.append(ARGS[i])
        i += 1
    path = rest[0]
    body = json.loads(sys.stdin.read()) if "--input" in ARGS else None
    log(method=method, path=path, host=host)
    if host != "github.com":
        sys.stderr.write("gh: Could not resolve host %s\n" % host); sys.exit(1)
    if os.environ.get("GH_TOKEN") != TOKEN:
        sys.stderr.write("gh: Bad credentials (HTTP 401)\n"); sys.exit(1)
    origin = os.path.join(ROOT, "origin.git")
    if path == "user":
        if c.get("gh_user_fail"):
            sys.stderr.write(c["gh_user_fail"]); sys.exit(1)
        print(json.dumps({{"login": c.get("gh_login", "may-dodi")}}))
    elif method == "POST" and path == "repos/dodi-hq/dodi-skills/git/tags":
        t = body["tagger"]
        text = "object %s\ntype commit\ntag %s\ntagger %s <%s> %d +0000\n\n%s" % (
            body["object"], body["tag"], t["name"], t["email"], int(time.time()), body["message"])
        r = git("-C", origin, "mktag", input=text)
        if r.returncode != 0:
            print(json.dumps({{"message": r.stderr}})); sys.exit(1)
        print(json.dumps({{"sha": r.stdout.strip(), "tag": body["tag"]}}))
    elif method == "POST" and path == "repos/dodi-hq/dodi-skills/git/refs":
        if c.get("gh_ref_race"):
            git("-C", origin, "update-ref", body["ref"], c["gh_ref_race"])
        if c.get("gh_ref_fail"):
            print(json.dumps({{"message": "Server Error"}}))
            sys.stderr.write("gh: Server Error (HTTP 502)\n"); sys.exit(1)
        r = git("-C", origin, "update-ref", body["ref"], body["sha"], "")
        if r.returncode != 0:
            print(json.dumps({{"message": "Reference already exists"}}))
            sys.stderr.write("gh: Reference already exists (HTTP 422)\n"); sys.exit(1)
        print(json.dumps({{"ref": body["ref"], "object": {{"sha": body["sha"]}}}}))
        for spec in c.pop("gh_on_ref", []):
            side_effect(spec)
        json.dump(c, open(os.path.join(ROOT, "ctl.json"), "w"))
    else:
        sys.stderr.write("gh: Not Found (HTTP 404)\n"); sys.exit(1)

def copy_plugin(src_dev_skills, root):
    if os.path.exists(root):
        shutil.rmtree(root)
    shutil.copytree(os.path.join(src_dev_skills, "dodi-dev"), root)
    return json.load(open(os.path.join(root, ".claude-plugin", "plugin.json")))["version"]

def install(name, home):
    """Bring `name`'s record and installed root to its marketplace source's version."""
    if name == "claude":
        base = os.path.join(home, ".claude", "plugins")
        src = json.load(open(os.path.join(base, "known_marketplaces.json")))["dodi-skills"]["source"]["path"]
        tmp = os.path.join(base, "cache", "dodi-skills", "dodi-dev", ".incoming")
        v = copy_plugin(src, tmp)
        root = os.path.join(base, "cache", "dodi-skills", "dodi-dev", v)
        if os.path.exists(root):
            shutil.rmtree(root)
        os.rename(tmp, root)
        rec = os.path.join(base, "installed_plugins.json")
        d = json.load(open(rec))
        d["plugins"]["dodi-dev@dodi-skills"] = [{{"scope": "user", "version": v, "installPath": root}}]
        json.dump(d, open(rec, "w"))
    elif name == "codex":
        base = os.path.join(home, ".codex")
        cfg = open(os.path.join(base, "config.toml")).read()
        src = json.loads([l for l in cfg.splitlines() if l.startswith("source = ")][0][len("source = "):])
        cache = os.path.join(base, "plugins", "cache", "dodi-skills", "dodi-dev")
        tmp = os.path.join(base, "plugins", "incoming")
        v = copy_plugin(src, tmp)
        if os.path.exists(cache):
            shutil.rmtree(cache)
        os.makedirs(cache)
        os.rename(tmp, os.path.join(cache, v))
    else:
        reg = os.path.join(home, ".grok", "installed-plugins", "registry.json")
        d = json.load(open(reg))
        repo = d["repos"]["dodi-skills"]
        tmp = os.path.join(home, ".grok", "installed-plugins", "incoming")
        v = copy_plugin(repo["marketplace"]["source_url_or_path"], tmp)
        root = os.path.join(home, ".grok", "installed-plugins", "dodi-skills", "dodi-dev-" + v)
        if os.path.exists(root):
            shutil.rmtree(root)
        os.makedirs(os.path.dirname(root), exist_ok=True)
        os.rename(tmp, root)
        repo["path"] = root
        repo["plugins"]["dodi-dev"]["version"] = v
        json.dump(d, open(reg, "w"))

def runtime():
    c = ctl()
    if ARGS and ARGS[0] == "__install":
        install(NAME, os.environ["HOME"])
        return
    log(stdin_tty=os.isatty(0))
    expected = {{"claude": [["plugin", "marketplace", "update", "dodi-skills"], ["plugin", "update", "dodi-dev@dodi-skills"]],
                "codex": [["plugin", "add", "dodi-dev@dodi-skills"]],
                "grok": [["plugin", "update", "dodi-dev"]]}}[NAME]
    if ARGS not in expected:
        sys.stderr.write("%s: unexpected arguments %r\n" % (NAME, ARGS)); sys.exit(2)
    if NAME in c.get("fail", []):
        sys.stderr.write(c.get("fail_text", {{}}).get(NAME, "%s: simulated failure\n" % NAME)); sys.exit(1)
    if ARGS != expected[-1]:
        return
    for spec in c.get("on_update", {{}}).get(NAME, []):
        side_effect(spec)
    rewrite = c.get("rewrite_root", {{}}).get(NAME)
    if rewrite:
        for f in ("plugin-release.sh", "plugin_release.py"):
            with open(os.path.join(rewrite, "scripts", f), "w") as fh:
                fh.write("exit 99\n" * 1000 if f.endswith(".sh") else "raise SystemExit(99)\n")
        shutil.rmtree(rewrite)
    install(NAME, os.environ["HOME"])

if NAME == "gh":
    gh()
else:
    runtime()
'''


def sh(cwd, *args, env=None):
    p = subprocess.run(["git"] + list(args), cwd=cwd, capture_output=True, text=True, env=env)
    if p.returncode != 0:
        raise RuntimeError("git %s in %s failed: %s" % (" ".join(args), cwd, p.stderr))
    return p.stdout.strip()


def manifests(version):
    plugin = json.dumps({"name": "dodi-dev", "version": version}) + "\n"
    market = json.dumps({"plugins": [{"name": "dodi-dev", "source": "./dodi-dev", "version": version}]}) + "\n"
    return {
        ".claude-plugin/marketplace.json": market,
        ".grok-plugin/marketplace.json": market,
        "dodi-dev/.claude-plugin/plugin.json": plugin,
        "dodi-dev/.codex-plugin/plugin.json": plugin,
        "dodi-dev/.grok-plugin/plugin.json": plugin,
    }


HOST_OVERRIDES = ("BASH_ENV", "ENV", "CDPATH", "DODI_RELEASE_CHECKOUT", "CLAUDE_CONFIG_DIR", "CODEX_HOME")
OVERRIDE_PREFIXES = ("GIT_", "GH_", "GITHUB_", "PYTHON")


def host_override(name):
    """A variable through which the real host could reach into a scratch run:
    startup files bash would source (BASH_ENV, ENV), every PYTHON* setting
    (paths, startup and user-site packages, the bytecode cache prefix), git's
    object, directory and config overrides (every GIT_*), gh's and GitHub's
    host, token and config (GH_*, GITHUB_*), and the runtimes' homes."""
    return name in HOST_OVERRIDES or name.startswith(OVERRIDE_PREFIXES)


class Host:
    """A scratch host: HOME, fakes on PATH, a bare origin, an authoring clone."""

    def __init__(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix="kpr-plugin-release-"))
        self.home = os.path.join(self.tmp, "home")
        self.bin = os.path.join(self.tmp, "bin")
        self.logs = os.path.join(self.tmp, "logs")
        self.origin = os.path.join(self.tmp, "origin.git")
        self.work = os.path.join(self.tmp, "work")
        self.checkout = os.path.join(self.home, ".dodi-dev", "release")
        self.dev_skills = self.checkout
        self.pids = []
        for d in (self.home, self.bin, self.logs):
            os.makedirs(d)
        with open(os.path.join(self.tmp, "token"), "w") as f:
            f.write(TOKEN)
        fake = os.path.join(self.tmp, "fake.py")
        with open(fake, "w") as f:
            f.write(FAKE.format(ROOT=self.tmp))
        for name in ("gh", "claude", "codex", "grok"):
            dst = os.path.join(self.bin, name)
            shutil.copy(fake, dst)
            os.chmod(dst, 0o755)
        with open(os.path.join(self.home, ".gitconfig"), "w") as f:
            f.write('[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n'
                    '[url "%s"]\n\tinsteadOf = %s\n' % (self.origin, URL))
        self.env = {k: v for k, v in os.environ.items() if not host_override(k)}
        self.env.update(HOME=self.home, PATH=self.bin + os.pathsep + os.environ.get("PATH", ""),
                        GIT_CONFIG_NOSYSTEM="1", XDG_CONFIG_HOME=os.path.join(self.home, ".config"))
        leaked = sorted(k for k in self.env if host_override(k) and k != "GIT_CONFIG_NOSYSTEM")
        if leaked:
            raise RuntimeError("the scratch environment keeps host overrides: %s" % ", ".join(leaked))
        sh(self.tmp, "init", "-q", "--bare", self.origin, env=self.env)
        sh(self.tmp, "init", "-q", "-b", "main", self.work, env=self.env)
        sh(self.work, "remote", "add", "origin", URL, env=self.env)
        self.set_ctl({})

    # --- authoring history on origin ---
    def commit(self, version=None, files=None, msg=None, push=True):
        files = dict(files or {})
        if version is not None:
            files.update(manifests(version))
        files.setdefault("dodi-dev/scripts/ai-dispatch.sh", LEG)
        for name in ("plugin-release.sh", "plugin_release.py"):
            with open(os.path.join(SRC, name)) as f:
                files.setdefault("dodi-dev/scripts/" + name, f.read())
        files.setdefault(".gitignore", "*.ignored\n")
        for rel, text in files.items():
            path = os.path.join(self.work, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w") as f:
                f.write(text)
        for name in ("ai-dispatch.sh", "plugin-release.sh"):
            os.chmod(os.path.join(self.work, "dodi-dev/scripts", name), 0o755)
        sh(self.work, "add", "-A", env=self.env)
        sh(self.work, "commit", "-q", "--allow-empty", "-m", msg or ("version %s" % version if version else "change"),
           env=self.env)
        if push:
            sh(self.work, "push", "-q", "origin", "main", env=self.env)
        return sh(self.work, "rev-parse", "HEAD", env=self.env)

    def tag_origin(self, version, sha, annotated=True):
        args = ["tag"] + (["-a", "-m", "release"] if annotated else []) + [TAG_PREFIX(version), sha]
        sh(self.origin, *args, env=self.env)

    def origin_tag(self, version):
        p = subprocess.run(["git", "rev-parse", "--verify", "--quiet", "refs/tags/%s^{commit}" % TAG_PREFIX(version)],
                           cwd=self.origin, capture_output=True, text=True, env=self.env)
        return p.stdout.strip() or None

    def clone_checkout(self, at=None):
        os.makedirs(os.path.dirname(self.checkout), exist_ok=True)
        sh(self.tmp, "clone", "-q", URL, self.checkout, env=self.env)
        if at:
            sh(self.checkout, "reset", "-q", "--hard", at, env=self.env)

    def head(self):
        return sh(self.checkout, "rev-parse", "HEAD", env=self.env)

    # --- runtimes ---
    def install(self, which=("claude", "codex", "grok"), source=None):
        """Install dodi-dev from `source` (the checkout by default)
        on each runtime, at whatever version the checkout holds."""
        src = source or self.dev_skills
        for name in which:
            if name == "claude":
                base = os.path.join(self.home, ".claude", "plugins")
                os.makedirs(base, exist_ok=True)
                json.dump({"dodi-skills": {"source": {"source": "directory", "path": src}}},
                          open(os.path.join(base, "known_marketplaces.json"), "w"))
                json.dump({"version": 2, "plugins": {}}, open(os.path.join(base, "installed_plugins.json"), "w"))
            elif name == "codex":
                base = os.path.join(self.home, ".codex")
                os.makedirs(base, exist_ok=True)
                with open(os.path.join(base, "config.toml"), "w") as f:
                    f.write('model = "x"\n\n[marketplaces.dodi-skills]\nsource_type = "local"\nsource = %s\n\n'
                            '[plugins."dodi-dev@dodi-skills"]\nenabled = true\n' % json.dumps(src))
            else:
                base = os.path.join(self.home, ".grok", "installed-plugins")
                os.makedirs(base, exist_ok=True)
                json.dump({"version": 1, "repos": {"dodi-skills": {"marketplace": {"source_url_or_path": src},
                                                              "path": "", "plugins": {"dodi-dev": {"version": "0.0.0"}}}}},
                          open(os.path.join(base, "registry.json"), "w"))
            p = subprocess.run([os.path.join(self.bin, name), "__install"], env=self.env, capture_output=True, text=True)
            if p.returncode != 0:
                raise RuntimeError("install %s: %s" % (name, p.stderr))

    def record(self, name):
        """(version, installed root) as the fake last wrote them."""
        if name == "claude":
            d = json.load(open(os.path.join(self.home, ".claude/plugins/installed_plugins.json")))
            e = d["plugins"]["dodi-dev@dodi-skills"][0]
            return e["version"], e["installPath"]
        if name == "codex":
            cache = os.path.join(self.home, ".codex/plugins/cache/dodi-skills/dodi-dev")
            v = os.listdir(cache)[0]
            return v, os.path.join(cache, v)
        d = json.load(open(os.path.join(self.home, ".grok/installed-plugins/registry.json")))
        r = d["repos"]["dodi-skills"]
        return r["plugins"]["dodi-dev"]["version"], r["path"]

    def root_copy(self, name):
        return os.path.join(self.record(name)[1], "scripts", "ai-dispatch.sh")

    # --- control, legs, logs ---
    def set_ctl(self, ctl):
        with open(os.path.join(self.tmp, "ctl.json"), "w") as f:
            json.dump(ctl, f)

    def leg(self, path):
        p = subprocess.Popen(["bash", path], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, env=self.env)
        self.pids.append(p)
        deadline = time.time() + 10
        while time.time() < deadline:
            if subprocess.run(["lsof", "-t", "--", path], capture_output=True, env=self.env).stdout.strip():
                return p.pid
            time.sleep(0.05)
        raise RuntimeError("the leg on %s never showed in lsof" % path)

    def fake_leg_pids(self):
        try:
            return [int(l) for l in open(os.path.join(self.tmp, "legs.pids")).read().split()]
        except FileNotFoundError:
            return []

    def stop_legs(self):
        """Stop every leg by its exact process id."""
        for p in self.pids:
            if p.poll() is None:
                p.kill()
                p.wait()
        self.pids = []
        for pid in self.fake_leg_pids():
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            deadline = time.time() + 5
            while time.time() < deadline:
                try:
                    os.kill(pid, 0)
                except ProcessLookupError:
                    break
                time.sleep(0.05)
        try:
            os.remove(os.path.join(self.tmp, "legs.pids"))
        except FileNotFoundError:
            pass

    def calls(self, name):
        try:
            return [json.loads(l) for l in open(os.path.join(self.logs, name + ".calls"))]
        except FileNotFoundError:
            return []

    def creates(self):
        return [c for c in self.calls("gh") if c.get("method") == "POST"]

    def cli_calls(self):
        return {n: self.calls(n) for n in ("claude", "codex", "grok")}

    def snapshot(self):
        """Everything a refused run must leave as it was."""
        refs = subprocess.run(["git", "for-each-ref", "--format=%(refname) %(objectname)"], cwd=self.origin,
                              capture_output=True, text=True, env=self.env).stdout
        h = hashlib.sha256()
        for d in (".claude", ".codex", ".grok"):
            base = os.path.join(self.home, d)
            for dirpath, dirnames, filenames in sorted(os.walk(base)):
                dirnames.sort()
                for fn in sorted(filenames):
                    p = os.path.join(dirpath, fn)
                    h.update(p.encode())
                    h.update(open(p, "rb").read())
        status = subprocess.run(["git", "status", "--porcelain"], cwd=self.checkout, capture_output=True,
                                text=True, env=self.env).stdout if os.path.isdir(self.checkout) else None
        head = self.head() if os.path.isdir(self.checkout) else None
        return {"refs": refs, "head": head, "status": status, "records": h.hexdigest(),
                "cli": json.dumps(self.cli_calls()), "creates": len(self.creates())}

    # --- the run ---
    def run(self, *args, entry=None, env=None, cwd=None):
        """Run the entry point. An `env` value may be bytes (not UTF-8), and
        None drops that variable."""
        e = dict(self.env)
        e.update(env or {})
        e = {k: v for k, v in e.items() if v is not None}
        if any(isinstance(v, bytes) for v in e.values()):
            e = {os.fsencode(k): v if isinstance(v, bytes) else os.fsencode(v) for k, v in e.items()}
        p = subprocess.run(["bash", entry or ENTRY] + list(args), capture_output=True, env=e,
                           stdin=subprocess.DEVNULL, timeout=300, cwd=cwd or self.tmp)
        out = p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")
        check(TOKEN not in out, "the fake token appears in the run's output:\n" + out)
        for c in self.calls("gh"):
            check(TOKEN not in " ".join(c["argv"]), "the token reached gh in an argument: %r" % c["argv"])
            check(c.get("host") == "github.com", "a gh call acted on %s, not github.com: %r" % (c.get("host"), c["argv"]))
            if c["argv"][:1] == ["api"]:
                check(c["gh_token_env"], "a gh api call ran without the token in its environment: %r" % c["argv"])
            else:
                check(not c["token_in_env"], "a non-api gh call saw the token: %r" % c["argv"])
        for n, rows in self.cli_calls().items():
            for c in rows:
                check(not c["token_in_env"], "%s saw the token in its environment" % n)
                check(not c["stdin_tty"], "%s ran with a terminal on stdin" % n)
        return p.returncode, out

    def close(self):
        self.stop_legs()
        shutil.rmtree(self.tmp, ignore_errors=True)


def TAG_PREFIX(v):
    return "dodi-dev-v" + v


def standard():
    """origin: 0.1.0 (tagged) -> 0.2.0 (untagged release) -> a non-manifest
    change (the target). The checkout and all three runtimes are at 0.1.0."""
    h = Host()
    c1 = h.commit("0.1.0")
    h.tag_origin("0.1.0", c1)
    h.clone_checkout()
    h.install()
    c2 = h.commit("0.2.0")
    c3 = h.commit(files={"README.md": "notes\n"})
    return h, c1, c2, c3


def case(fn):
    CASES.append(fn)
    return fn


def assert_refused(label, h, before, rc, out, needle):
    check(rc == 3, "%s: expected exit 3, got %d:\n%s" % (label, rc, out))
    check(needle in out, "%s: the refusal does not say %r:\n%s" % (label, needle, out))
    check("refused" in out, "%s: the output does not say refused:\n%s" % (label, out))
    after = h.snapshot()
    for k in before:
        check(before[k] == after[k], "%s: a refused run changed %s" % (label, k))


# --- Task 2: the target and every refusal before any write ----------------------

@case
def refuse_dirty_checkout():
    for kind in ("tracked", "untracked"):
        h, c1, c2, c3 = standard()
        try:
            if kind == "tracked":
                with open(os.path.join(h.dev_skills, "dodi-dev/scripts/ai-dispatch.sh"), "a") as f:
                    f.write("# edit\n")
            else:
                open(os.path.join(h.checkout, "stray.txt"), "w").write("x\n")
            before = h.snapshot()
            rc, out = h.run()
            assert_refused("dirty-" + kind, h, before, rc, out, "is dirty")
        finally:
            h.close()
    # an ignored file is not dirt
    h, c1, c2, c3 = standard()
    try:
        open(os.path.join(h.checkout, "local.ignored"), "w").write("x\n")
        rc, out = h.run("--check")
        check(rc == 0 and "dirty" not in out, "an ignored file read as dirty: %d\n%s" % (rc, out))
    finally:
        h.close()


@case
def refuse_diverged_checkout():
    h, c1, c2, c3 = standard()
    try:
        open(os.path.join(h.checkout, "local.txt"), "w").write("x\n")
        sh(h.checkout, "add", "local.txt", env=h.env)
        sh(h.checkout, "commit", "-q", "-m", "local", env=h.env)
        before = h.snapshot()
        rc, out = h.run()
        assert_refused("diverged", h, before, rc, out, "has diverged")
    finally:
        h.close()


@case
def refuse_leg_in_flight():
    for where in ("checkout", "runtime"):
        h, c1, c2, c3 = standard()
        try:
            path = os.path.join(h.dev_skills, "dodi-dev/scripts/ai-dispatch.sh") if where == "checkout" \
                else h.root_copy("codex")
            pid = h.leg(path)
            before = h.snapshot()
            rc, out = h.run()
            assert_refused("leg-" + where, h, before, rc, out, "holds %s open" % path)
            check(str(pid) in out, "leg-%s: the refusal does not name process %d:\n%s" % (where, pid, out))
        finally:
            h.close()


@case
def refuse_identity():
    for ctl, needle in (({"gh_login": "may-other"}, "reads as may-other, not may-dodi"),
                        ({"gh_no_user": True}, "has no may-dodi token")):
        h, c1, c2, c3 = standard()
        try:
            h.set_ctl(ctl)
            before = h.snapshot()
            rc, out = h.run()
            assert_refused("identity", h, before, rc, out, needle)
        finally:
            h.close()


@case
def refuse_undefined_version():
    h, c1, c2, c3 = standard()
    try:
        bad = manifests("0.3.0")
        bad["dodi-dev/.grok-plugin/plugin.json"] = json.dumps({"version": "0.2.9"})
        h.commit(files=bad)
        before = h.snapshot()
        rc, out = h.run()
        assert_refused("undefined", h, before, rc, out, "is undefined")
    finally:
        h.close()


@case
def refuse_settings_and_checkout():
    h, c1, c2, c3 = standard()
    try:
        before = h.snapshot()
        rc, out = h.run(env={"DODI_RELEASE_CHECKOUT": "relative/path"})
        assert_refused("relative", h, before, rc, out, "not an absolute path")
        missing = os.path.join(h.tmp, "nowhere")
        rc, out = h.run(env={"DODI_RELEASE_CHECKOUT": missing})
        assert_refused("missing", h, before, rc, out, "%s is missing" % missing)
        # an empty value is unset: the default under HOME is used
        rc, out = h.run("--check", env={"DODI_RELEASE_CHECKOUT": ""})
        check(rc == 0, "empty setting: --check did not use the default: %d\n%s" % (rc, out))
        sh(h.checkout, "remote", "set-url", "origin", "https://github.com/someone/else.git", env=h.env)
        rc, out = h.run()
        assert_refused("origin", h, before, rc, out, "not the GitHub repository dodi-hq/dodi-skills")
        sh(h.checkout, "remote", "set-url", "origin", URL, env=h.env)
        sh(h.checkout, "checkout", "-q", "-b", "side", env=h.env)
        rc, out = h.run()
        assert_refused("branch", h, before, rc, out, "is not on main (on side)")
    finally:
        h.close()


@case
def refuse_concurrent_run():
    h, c1, c2, c3 = standard()
    try:
        lock = os.path.join(h.home, ".dodi-dev", "plugin-release.lock")
        holder = subprocess.Popen([sys.executable, "-c",
                                   "import fcntl,os,sys,time; fd=os.open(sys.argv[1], os.O_RDWR|os.O_CREAT); "
                                   "fcntl.flock(fd, fcntl.LOCK_EX); print(os.environ.get('HOME', ''), flush=True); "
                                   "time.sleep(60)", lock],
                                  stdout=subprocess.PIPE, stdin=subprocess.DEVNULL, text=True, env=h.env)
        h.pids.append(holder)
        check(holder.stdout.readline().strip() == h.home, "lock: the lock holder did not get the scratch environment")
        before = h.snapshot()
        rc, out = h.run()
        assert_refused("lock", h, before, rc, out, "another plugin-release run holds")
        rc, out = h.run("--check")
        check(rc == 0, "--check took the lock: %d\n%s" % (rc, out))
    finally:
        h.close()


@case
def usage():
    h = Host()
    try:
        rc, out = h.run("--bogus")
        check(rc == 2, "usage: expected exit 2, got %d:\n%s" % (rc, out))
    finally:
        h.close()


@case
def check_writes_nothing_but_the_fetch():
    h, c1, c2, c3 = standard()
    try:
        before = h.snapshot()
        rc, out = h.run("--check")
        check(rc == 0, "--check: expected exit 0, got %d:\n%s" % (rc, out))
        after = h.snapshot()
        for k in before:
            check(before[k] == after[k], "--check changed %s" % k)
        check(not os.path.exists(os.path.join(h.home, ".dodi-dev", "plugin-release.lock")),
              "--check created the run lock")
        check(sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env) == c3,
              "--check did not fetch origin/main")
        check("tag dodi-dev-v0.2.0: would be created at %s" % c2 in out, "--check: no tag line:\n" + out)
        check("would fast-forward" in out, "--check: no checkout line:\n" + out)
        for n in ("claude", "codex", "grok"):
            check("runtime %s: would update" % n in out, "--check: no %s line:\n%s" % (n, out))
        check(not h.creates(), "--check made a create call")
    finally:
        h.close()


# --- Task 3: owed tags reach origin and are read back --------------------------------

def tag_object(h, version):
    """(type, tagger line) of origin's tag ref object."""
    ref = "refs/tags/" + TAG_PREFIX(version)
    kind = sh(h.origin, "cat-file", "-t", ref, env=h.env)
    body = sh(h.origin, "cat-file", "-p", ref, env=h.env) if kind == "tag" else ""
    tagger = [l for l in body.splitlines() if l.startswith("tagger ")]
    return kind, tagger[0] if tagger else None


@case
def tag_created_and_read_back():
    h, c1, c2, c3 = standard()
    try:
        rc, out = h.run()
        check(h.origin_tag("0.2.0") == c2, "created: dodi-dev-v0.2.0 is not at the release commit")
        kind, tagger = tag_object(h, "0.2.0")
        check(kind == "tag" and tagger and "dodi-dev plugin-release <plugin-release@dodi-dev.invalid>" in tagger,
              "created: not an annotated tag by the fixed tagger: %s %s" % (kind, tagger))
        check("tag dodi-dev-v0.2.0: created at %s" % c2 in out, "created: no created line:\n" + out)
        check([c["path"] for c in h.creates()] == ["repos/dodi-hq/dodi-skills/git/tags", "repos/dodi-hq/dodi-skills/git/refs"],
              "created: unexpected create calls %r" % h.creates())
        check(h.origin_tag("0.1.0") == c1, "created: the anchor tag moved")
    finally:
        h.close()


@case
def tag_already_at_release_commit():
    for annotated in (True, False):
        h, c1, c2, c3 = standard()
        try:
            h.tag_origin("0.2.0", c2, annotated=annotated)
            rc, out = h.run()
            check(rc == 0, "tag-done: expected exit 0, got %d:\n%s" % (rc, out))
            check(not h.creates(), "tag-done: a create call was made: %r" % h.creates())
            check("tag dodi-dev-v0.2.0: already at %s" % c2 in out, "tag-done: no already-at line:\n" + out)
        finally:
            h.close()


@case
def tag_at_another_commit_refused():
    h, c1, c2, c3 = standard()
    try:
        h.tag_origin("0.2.0", c3)
        before = h.snapshot()
        rc, out = h.run()
        assert_refused("tag-conflict", h, before, rc, out, "dodi-dev-v0.2.0 on origin resolves to %s" % c3)
        check(not h.creates(), "tag-conflict: a create call was made")
        check(h.origin_tag("0.2.0") == c3, "tag-conflict: the tag was moved")
    finally:
        h.close()


@case
def tag_catch_up():
    h = Host()
    try:
        r1 = h.commit("0.1.0")                                   # history, untagged: never tagged
        r2 = h.commit("0.2.0")                                   # the anchor
        h.tag_origin("0.2.0", r2)
        h.clone_checkout()
        h.install()
        r3 = h.commit("0.3.0")                                   # untagged release after the anchor
        h.commit(files={"README.md": "x\n"})
        # 0.4.0 lands through a merge: the merge is the first first-parent carrier
        sh(h.work, "checkout", "-q", "-b", "side", env=h.env)
        h.commit("0.4.0", push=False)
        sh(h.work, "checkout", "-q", "main", env=h.env)
        sh(h.work, "merge", "-q", "--no-ff", "-m", "merge side", "side", env=h.env)
        r4 = sh(h.work, "rev-parse", "HEAD", env=h.env)
        sh(h.work, "push", "-q", "origin", "main", env=h.env)
        h.commit(files={"README.md": "y\n"})
        rc, out = h.run()
        check(h.origin_tag("0.3.0") == r3, "catch-up: 0.3.0 is not tagged at its release commit")
        check(h.origin_tag("0.4.0") == r4, "catch-up: 0.4.0 is not tagged at the merge")
        check(h.origin_tag("0.1.0") is None, "catch-up: history before the anchor was tagged")
        check(h.origin_tag("0.2.0") == r2, "catch-up: the anchor moved")
        check(out.index("dodi-dev-v0.3.0: created") < out.index("dodi-dev-v0.4.0: created"),
              "catch-up: tags not created oldest first:\n" + out)
    finally:
        h.close()
    # with no anchor, only the tip version's release is owed
    h = Host()
    try:
        h.commit("0.1.0")
        h.clone_checkout()
        h.install()
        r2 = h.commit("0.2.0")
        rc, out = h.run()
        check(h.origin_tag("0.2.0") == r2 and h.origin_tag("0.1.0") is None,
              "no-anchor: expected only 0.2.0 tagged:\n" + out)
    finally:
        h.close()


@case
def tag_create_races_and_failures():
    # another hand creates the tag at the release commit between the read and the create
    h, c1, c2, c3 = standard()
    try:
        h.set_ctl({"gh_ref_race": c2})
        rc, out = h.run()
        check("tag dodi-dev-v0.2.0: already on origin at %s" % c2 in out, "race-same: not read back as done:\n" + out)
    finally:
        h.close()
    # ... or at another commit: the run stops (exit 1) and the next run refuses on it
    h, c1, c2, c3 = standard()
    try:
        h.set_ctl({"gh_ref_race": c3})
        head = h.head()
        rc, out = h.run()
        check(rc == 1 and "now resolves to %s" % c3 in out and "stopped" in out,
              "race-other: expected a stop naming the commit, got %d:\n%s" % (rc, out))
        check(h.head() == head and not any(h.cli_calls().values()), "race-other: a later step ran")
        h.set_ctl({})
        rc, out = h.run()
        check(rc == 3 and "resolves to %s" % c3 in out, "race-other: the next run did not refuse: %d\n%s" % (rc, out))
    finally:
        h.close()
    # a transient failure stops the run with nothing on origin; the next run creates it
    h, c1, c2, c3 = standard()
    try:
        h.set_ctl({"gh_ref_fail": True})
        rc, out = h.run()
        check(rc == 1 and "origin has no such tag" in out and h.origin_tag("0.2.0") is None,
              "transient: expected a stop with no tag, got %d:\n%s" % (rc, out))
        h.set_ctl({})
        h.run()
        check(h.origin_tag("0.2.0") == c2, "transient: the re-run did not create the tag")
    finally:
        h.close()


# --- Task 4: the checkout fast-forwards behind its guard check ------------------------

@case
def checkout_fast_forwards():
    h, c1, c2, c3 = standard()
    try:
        hook = os.path.join(h.checkout, ".git", "hooks", "post-merge")
        marker = os.path.join(h.tmp, "hook-ran")
        with open(hook, "w") as f:
            f.write("#!/bin/sh\ntouch %s\n" % marker)
        os.chmod(hook, 0o755)
        rc, out = h.run()
        check(h.head() == c3, "fast-forward: the checkout is not at the target:\n" + out)
        check("fast-forwarded %s -> %s" % (c1[:12], c3[:12]) in out, "fast-forward: no line:\n" + out)
        check(not os.path.exists(marker), "fast-forward: the checkout's own hook ran")
        check(sh(h.checkout, "status", "--porcelain", env=h.env) == "", "fast-forward: the checkout is not clean")
    finally:
        h.close()


@case
def hold_at_fast_forward():
    for cause in ("leg", "dirty"):
        h, c1, c2, c3 = standard()
        try:
            copy = os.path.join(h.dev_skills, "dodi-dev/scripts/ai-dispatch.sh")
            stray = os.path.join(h.checkout, "stray.txt")
            h.set_ctl({"gh_on_ref": ["leg:" + copy] if cause == "leg" else ["dirty:" + stray]})
            rc, out = h.run()
            label = "hold-" + cause
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("held" in out and "refused" not in out, "%s: the output does not say held (or says refused):\n%s"
                  % (label, out))
            check(h.origin_tag("0.2.0") == c2, "%s: the created tag did not stay at the release commit" % label)
            check(h.head() == c1, "%s: the checkout moved" % label)
            check(not any(h.cli_calls().values()), "%s: a runtime CLI was called" % label)
            if cause == "leg":
                check(str(h.fake_leg_pids()[0]) in out, "%s: the hold does not name the process:\n%s" % (label, out))
                h.stop_legs()
            else:
                os.remove(stray)
            rc, out = h.run()
            check(rc == 0 and "tag dodi-dev-v0.2.0: already at" in out and h.head() == c3,
                  "%s: the re-run did not continue past the hold:\n%s" % (label, out))
            check(len(h.creates()) == 2, "%s: the re-run created the tag again" % label)
        finally:
            h.close()


# --- Task 5: each runtime reaches the target or reports why not ----------------------

def at_target(h, name, version):
    """The record and its installed root's own manifest both read `version`."""
    v, root = h.record(name)
    kind = {"claude": ".claude-plugin", "codex": ".codex-plugin", "grok": ".grok-plugin"}[name]
    try:
        rv = json.load(open(os.path.join(root, kind, "plugin.json")))["version"]
    except (OSError, ValueError, KeyError):
        rv = None
    return v == version and rv == version


def set_record_version(h, name, version):
    """Make `name` read `version` already: a copy of its root with that version."""
    v, root = h.record(name)
    new = root.rstrip("/") + "-at-" + version
    shutil.copytree(root, new)
    for kind in (".claude-plugin", ".codex-plugin", ".grok-plugin"):
        path = os.path.join(new, kind, "plugin.json")
        json.dump({"name": "dodi-dev", "version": version}, open(path, "w"))
    if name == "grok":
        reg = os.path.join(h.home, ".grok/installed-plugins/registry.json")
        d = json.load(open(reg))
        d["repos"]["dodi-skills"]["path"] = new
        d["repos"]["dodi-skills"]["plugins"]["dodi-dev"]["version"] = version
        json.dump(d, open(reg, "w"))
    elif name == "claude":
        rec = os.path.join(h.home, ".claude/plugins/installed_plugins.json")
        d = json.load(open(rec))
        d["plugins"]["dodi-dev@dodi-skills"][0].update(version=version, installPath=new)
        json.dump(d, open(rec, "w"))
    else:
        shutil.rmtree(root)
        os.rename(new, os.path.join(os.path.dirname(root), version))


@case
def full_release_then_second_run():
    h, c1, c2, c3 = standard()
    try:
        rc, out = h.run()
        check(rc == 0, "full: expected exit 0, got %d:\n%s" % (rc, out))
        check(h.origin_tag("0.2.0") == c2 and h.head() == c3, "full: tag or checkout not at the target")
        for n in ("claude", "codex", "grok"):
            check(at_target(h, n, "0.2.0"), "full: %s does not read back 0.2.0" % n)
            check("runtime %s: updated 0.1.0 -> 0.2.0" % n in out, "full: no updated line for %s:\n%s" % (n, out))
        check(out.rstrip().splitlines()[-1].startswith("plugin-release: dodi-dev 0.2.0 is released"),
              "full: the last line does not state the outcome:\n" + out)
        # the second run, with legs holding the checkout's and an installed copy open
        h.leg(os.path.join(h.dev_skills, "dodi-dev/scripts/ai-dispatch.sh"))
        h.leg(h.root_copy("claude"))
        before = h.snapshot()
        rc, out = h.run()
        check(rc == 0, "second: expected exit 0, got %d:\n%s" % (rc, out))
        after = h.snapshot()
        for k in before:
            check(before[k] == after[k], "second: the run changed %s" % k)
        for n in ("claude", "codex", "grok"):
            check("runtime %s: already at 0.2.0" % n in out, "second: %s not already at:\n%s" % (n, out))
        check("checkout %s: already at the target" % h.checkout in out, "second: checkout line:\n" + out)
        rc, out = h.run("--check")
        check(rc == 0 and "would" not in out, "second --check: expected nothing to do:\n" + out)
    finally:
        h.close()


@case
def one_runtime_failing():
    h, c1, c2, c3 = standard()
    try:
        h.set_ctl({"fail": ["codex"]})
        rc, out = h.run()
        check(rc == 1, "failing: expected exit 1, got %d:\n%s" % (rc, out))
        check("runtime codex: failed: `codex plugin add dodi-dev@dodi-skills` exited 1" in out,
              "failing: codex not named as failed:\n" + out)
        check(at_target(h, "claude", "0.2.0") and at_target(h, "grok", "0.2.0"), "failing: the others were not updated")
        check(not at_target(h, "codex", "0.2.0"), "failing: codex reads the target")
        # the next run updates only the runtime that is behind
        h.set_ctl({})
        rc, out = h.run()
        check(rc == 0 and [c["argv"] for c in h.calls("claude")] == [
            ["plugin", "marketplace", "update", "dodi-skills"], ["plugin", "update", "dodi-dev@dodi-skills"]],
              "failing: the re-run touched a runtime already at the target:\n" + out)
        check(len(h.calls("codex")) == 2, "failing: the re-run did not update codex")
    finally:
        h.close()


@case
def runtime_already_at_target():
    h, c1, c2, c3 = standard()
    try:
        set_record_version(h, "grok", "0.2.0")
        rc, out = h.run()
        check(rc == 0, "already: expected exit 0, got %d:\n%s" % (rc, out))
        check(h.calls("grok") == [], "already: a command ran for grok: %r" % h.calls("grok"))
        check("runtime grok: already at 0.2.0" in out, "already: no line:\n" + out)
    finally:
        h.close()


@case
def record_absent_elsewhere_or_unknown():
    h, c1, c2, c3 = standard()
    try:
        os.remove(os.path.join(h.home, ".grok/installed-plugins/registry.json"))
        cfg = os.path.join(h.home, ".codex/config.toml")
        text = open(cfg).read().replace(json.dumps(h.dev_skills), json.dumps(os.path.join(h.tmp, "other")))
        open(cfg, "w").write(text)
        rc, out = h.run()
        check(rc == 1, "absent: expected exit 1, got %d:\n%s" % (rc, out))
        check("runtime grok: failed: not installed from the release checkout" in out, "absent: grok line:\n" + out)
        check("runtime codex: failed: not installed from the release checkout: the dodi-skills marketplace is sourced at"
              in out, "elsewhere: codex line:\n" + out)
        check(h.calls("grok") == [] and h.calls("codex") == [], "absent: an install verb was called")
        check(at_target(h, "claude", "0.2.0"), "absent: claude was not updated")
    finally:
        h.close()
    h, c1, c2, c3 = standard()
    try:
        rec = os.path.join(h.home, ".claude/plugins/installed_plugins.json")
        d = json.load(open(rec))
        d["version"] = 3
        json.dump(d, open(rec, "w"))
        rc, out = h.run()
        check(rc == 1 and "runtime claude: failed: the install record is unreadable" in out,
              "unknown shape: expected an unreadable failure, got %d:\n%s" % (rc, out))
        check(h.calls("claude") == [], "unknown shape: a claude command ran")
        check(at_target(h, "codex", "0.2.0") and at_target(h, "grok", "0.2.0"), "unknown shape: the others did not run")
    finally:
        h.close()


@case
def hold_at_runtime():
    h, c1, c2, c3 = standard()
    try:
        h.set_ctl({"on_update": {"claude": ["leg:" + h.root_copy("codex")]}})
        rc, out = h.run()
        check(rc == 1, "hold-runtime: expected exit 1, got %d:\n%s" % (rc, out))
        check("runtime codex: held:" in out and "refused" not in out, "hold-runtime: codex not held:\n" + out)
        check(h.calls("codex") == [], "hold-runtime: codex ran a command")
        check(at_target(h, "claude", "0.2.0") and at_target(h, "grok", "0.2.0"), "hold-runtime: the others were not updated")
        h.stop_legs()
        h.set_ctl({})
        rc, out = h.run()
        check(rc == 0 and at_target(h, "codex", "0.2.0"), "hold-runtime: the re-run did not finish:\n" + out)
    finally:
        h.close()


@case
def started_from_a_copy_it_replaces():
    h, c1, c2, c3 = standard()
    try:
        v, root = h.record("claude")
        entry = os.path.join(root, "scripts", "plugin-release.sh")
        h.set_ctl({"rewrite_root": {"claude": root}})
        rc, out = h.run(entry=entry)
        check(rc == 0, "self-replacement: expected exit 0, got %d:\n%s" % (rc, out))
        check(not os.path.exists(root), "self-replacement: the fake did not replace the root it ran from")
        for n in ("claude", "codex", "grok"):
            check(at_target(h, n, "0.2.0"), "self-replacement: %s does not read back 0.2.0" % n)
    finally:
        h.close()


@case
def revert_to_a_lower_version():
    h, c1, c2, c3 = standard()
    try:
        h.run()  # 0.2.0 is now tagged, and every runtime is at it
        c4 = h.commit("0.1.0", msg="revert to 0.1.0")
        rc, out = h.run()
        check(rc == 0, "revert: expected exit 0, got %d:\n%s" % (rc, out))
        check(len(h.creates()) == 2, "revert: a tag was created for the re-landed version")
        check("tag dodi-dev-v0.1.0: already at %s" % c1 in out, "revert: the tip's release is not the first carrier:\n"
              + out)
        check(h.head() == c4, "revert: the checkout is not at the target")
        for n in ("claude", "codex", "grok"):
            check(at_target(h, n, "0.1.0"), "revert: %s did not go down to 0.1.0" % n)
    finally:
        h.close()


# --- pre-PR round 1 regressions ------------------------------------------------------

@case
def gh_host_cannot_redirect():
    """An inherited GH_HOST moves neither the token lookup nor the API calls
    off github.com (the fake gh honours GH_HOST as gh does)."""
    h, c1, c2, c3 = standard()
    try:
        rc, out = h.run(env={"GH_HOST": "ghe.example.invalid"})
        check(rc == 0, "gh-host: expected exit 0 with GH_HOST set, got %d:\n%s" % (rc, out))
        check(h.origin_tag("0.2.0") == c2, "gh-host: the tag was not created on the fake origin")
        calls = h.calls("gh")
        check([c["argv"][:2] for c in calls if c["argv"][:1] == ["auth"]] == [["auth", "token"]],
              "gh-host: no token lookup recorded: %r" % calls)
        for c in calls:
            a = c["argv"]
            check("--hostname" in a and a[a.index("--hostname") + 1] == "github.com",
                  "gh-host: a gh call does not name github.com itself: %r" % a)
            check(c.get("host") == "github.com", "gh-host: a gh call acted on %s: %r" % (c.get("host"), a))
    finally:
        h.close()


@case
def record_root_empty_or_relative():
    """An empty or relative installPath (Claude) or path (Grok) reads as
    unreadable, never as done, even where the run's own directory holds a
    manifest at the target."""
    h, c1, c2, c3 = standard()
    try:
        cwd = os.path.join(h.tmp, "cwd")
        for rel in ("", "rel"):
            for kind in (".claude-plugin", ".grok-plugin"):
                os.makedirs(os.path.join(cwd, rel, kind))
                json.dump({"name": "dodi-dev", "version": "0.2.0"}, open(os.path.join(cwd, rel, kind, "plugin.json"), "w"))
        crec = os.path.join(h.home, ".claude/plugins/installed_plugins.json")
        grec = os.path.join(h.home, ".grok/installed-plugins/registry.json")
        for claude_root, grok_root in (("", "rel"), ("rel", "")):
            d = json.load(open(crec))
            d["plugins"]["dodi-dev@dodi-skills"][0].update(version="0.2.0", installPath=claude_root)
            json.dump(d, open(crec, "w"))
            d = json.load(open(grec))
            d["repos"]["dodi-skills"]["path"] = grok_root
            d["repos"]["dodi-skills"]["plugins"]["dodi-dev"]["version"] = "0.2.0"
            json.dump(d, open(grec, "w"))
            rc, out = h.run(cwd=cwd)
            label = "root %r/%r" % (claude_root, grok_root)
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("runtime claude: failed: the install record is unreadable" in out and "no absolute installPath" in out,
                  "%s: claude not unreadable:\n%s" % (label, out))
            check("runtime grok: failed: the install record is unreadable" in out and "no absolute path" in out,
                  "%s: grok not unreadable:\n%s" % (label, out))
            check("runtime claude: already" not in out and "runtime grok: already" not in out,
                  "%s: an empty or relative root read as done:\n%s" % (label, out))
            check(h.calls("claude") == [] and h.calls("grok") == [], "%s: an update verb ran" % label)
            check(at_target(h, "codex", "0.2.0"), "%s: codex was not updated" % label)
    finally:
        h.close()


@case
def runtime_cli_cannot_start():
    """A CLI whose launch raises an OSError other than FileNotFoundError (here
    an executable with no interpreter line: Exec format error) is that
    runtime's failure line, and the runtimes after it still run."""
    h, c1, c2, c3 = standard()
    try:
        exe = os.path.join(h.bin, "codex")
        with open(exe, "w") as f:
            f.write("not a program: no interpreter line\n")
        os.chmod(exe, 0o755)
        rc, out = h.run()
        check(rc == 1, "cannot-start: expected exit 1, got %d:\n%s" % (rc, out))
        check("runtime codex: failed: `codex plugin add dodi-dev@dodi-skills` exited 126" in out and "cannot start" in out,
              "cannot-start: codex is not a failure line:\n" + out)
        check("runtime grok: updated 0.1.0 -> 0.2.0" in out and at_target(h, "grok", "0.2.0"),
              "cannot-start: grok, after codex, did not run:\n" + out)
        check(at_target(h, "claude", "0.2.0"), "cannot-start: claude was not updated")
        check(out.rstrip().splitlines()[-1].startswith("plugin-release: incomplete"),
              "cannot-start: no outcome line:\n" + out)
    finally:
        h.close()


@case
def harness_strips_host_overrides():
    """The scratch environment drops host overrides (BASH_ENV, GIT_*, GH_*,
    every PYTHON*), and the run, its fakes and the test's own legs all get
    it: a BASH_ENV that would leave a marker is never sourced, a
    GIT_OBJECT_DIRECTORY outside the scratch host is never written, a
    PYTHONPYCACHEPREFIX outside it gets no bytecode from the fake CLIs, and a
    PYTHONUSERBASE whose usercustomize would leave a marker is never loaded."""
    outside = os.path.realpath(tempfile.mkdtemp(prefix="kpr-plugin-release-env-"))
    marker = os.path.join(outside, "bash-env-sourced")
    objects = os.path.join(outside, "objects")
    pycache = os.path.join(outside, "pycache")
    userbase = os.path.join(outside, "userbase")
    user_marker = os.path.join(outside, "usercustomize-loaded")
    os.makedirs(objects)
    with open(os.path.join(outside, "bash-env"), "w") as f:
        f.write("touch %s\n" % marker)
    # the user site the fakes' python3 would read under that PYTHONUSERBASE
    site = subprocess.run(["python3", "-c", "import site; print(site.getusersitepackages())"], capture_output=True,
                          text=True, env={"PATH": os.environ.get("PATH", ""), "PYTHONUSERBASE": userbase},
                          stdin=subprocess.DEVNULL).stdout.strip()
    check(site.startswith(userbase), "isolation: python3 has no user site under PYTHONUSERBASE: %r" % site)
    os.makedirs(site)
    with open(os.path.join(site, "usercustomize.py"), "w") as f:
        f.write("open(%r, 'a').close()\n" % user_marker)
    hostile = {"BASH_ENV": os.path.join(outside, "bash-env"), "GIT_OBJECT_DIRECTORY": objects,
               "GH_HOST": "ghe.example.invalid", "PYTHONPYCACHEPREFIX": pycache, "PYTHONUSERBASE": userbase}
    # the host's own PYTHONDONTWRITEBYTECODE is lifted too, so a leaked
    # PYTHONPYCACHEPREFIX would really receive bytecode
    saved = {k: os.environ.get(k) for k in list(hostile) + ["PYTHONDONTWRITEBYTECODE"]}
    os.environ.pop("PYTHONDONTWRITEBYTECODE", None)
    os.environ.update(hostile)
    h = None
    try:
        h, c1, c2, c3 = standard()
        for k in saved:
            check(k not in h.env, "isolation: the scratch environment keeps %s" % k)
        h.set_ctl({"on_update": {"claude": ["leg:" + h.root_copy("codex")]}})
        rc, out = h.run()
        check(rc == 1 and "runtime codex: held:" in out, "isolation: the fake's leg did not hold codex:\n" + out)
        h.stop_legs()
        h.set_ctl({})
        h.leg(os.path.join(h.dev_skills, "dodi-dev/scripts/ai-dispatch.sh"))
        rc, out = h.run()
        check(rc == 0, "isolation: the re-run did not complete: %d\n%s" % (rc, out))
        check(not os.path.exists(marker), "isolation: a host BASH_ENV was sourced in the scratch host")
        check(os.listdir(objects) == [], "isolation: git wrote objects to a host GIT_OBJECT_DIRECTORY")
        check(not os.path.exists(pycache), "isolation: python wrote bytecode under a host PYTHONPYCACHEPREFIX")
        check(not os.path.exists(user_marker), "isolation: python loaded a host PYTHONUSERBASE's usercustomize")
    finally:
        if h is not None:
            h.close()
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        shutil.rmtree(outside, ignore_errors=True)


# --- pre-PR round 2 regressions ------------------------------------------------------

@case
def refuse_shallow_history():
    """A shallow release checkout (a shallow clone, or a later shallow fetch)
    is refused before releases are computed: its boundary would read as the
    first carrier of the version it holds. Nothing is written."""
    for how in ("clone", "fetch"):
        label = "shallow-" + how
        if how == "clone":
            h = Host()
            c0 = h.commit("0.1.0")
            h.tag_origin("0.1.0", c0)
            h.commit(files={"README.md": "notes\n"})
            os.makedirs(os.path.dirname(h.checkout))
            sh(h.tmp, "clone", "-q", "--depth", "1", "file://" + h.origin, h.checkout, env=h.env)
            sh(h.checkout, "remote", "set-url", "origin", URL, env=h.env)
            h.install()
            h.commit("0.2.0")
            h.commit(files={"README.md": "more\n"})
        else:
            # the boundary at the target, which carries the untagged 0.2.0:
            # read as complete, 0.2.0 would be tagged there, not at c2
            h, c1, c2, c3 = standard()
            sh(h.checkout, "fetch", "-q", "--depth", "1", "origin", "main", env=h.env)
            sh(h.checkout, "reset", "-q", "--hard", "refs/remotes/origin/main", env=h.env)
        try:
            check(sh(h.checkout, "rev-parse", "--is-shallow-repository", env=h.env) == "true",
                  "%s: the scratch checkout is not shallow" % label)
            before = h.snapshot()
            rc, out = h.run()
            assert_refused(label, h, before, rc, out, "is a shallow clone")
            check(h.origin_tag("0.2.0") is None, "%s: a tag was created from incomplete history" % label)
            check("fetch --unshallow" in out, "%s: the refusal does not say how to fix it:\n%s" % (label, out))
        finally:
            h.close()


@case
def codex_config_ambiguous():
    """A Codex config.toml whose deciding structure is ambiguous (a table or
    key defined twice, a dotted key redefining the marketplace) reads as
    unreadable; a header-looking line inside a multiline string is string
    text, never a source. Codex runs no command; the others still run."""
    h, c1, c2, c3 = standard()
    try:
        cfg = os.path.join(h.home, ".codex/config.toml")
        good = open(cfg).read()
        ours, other = json.dumps(h.dev_skills), json.dumps(os.path.join(h.tmp, "other"))
        market = '[marketplaces.dodi-skills]\nsource_type = "local"\nsource = %s\n'
        plugin = '[plugins."dodi-dev@dodi-skills"]\nenabled = true\n'
        hidden = 'notes = """\n  [marketplaces.dodi-skills]\n  source_type = "local"\n  source = %s\n"""\n'
        unreadable_cases = {
            "duplicate table": good + "\n" + market % ours,
            "duplicate key": good.replace("source = %s\n" % ours, "source = %s\nsource = %s\n" % (ours, other)),
            "dotted redefinition": "marketplaces.dodi-skills.source = %s\n" % ours + good,
        }
        for label, text in unreadable_cases.items():
            open(cfg, "w").write(text)
            rc, out = h.run()
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("runtime codex: failed: the install record is unreadable: config.toml's structure cannot be established"
                  in out, "%s: codex is not unreadable:\n%s" % (label, out))
            check(h.calls("codex") == [], "%s: a codex command ran" % label)
            check(at_target(h, "claude", "0.2.0") and at_target(h, "grok", "0.2.0"), "%s: the others did not run" % label)
        # the release checkout's source only inside a multiline string: no source at all
        for label, text, needle in (
                ("hidden only", 'model = "x"\n' + hidden % ours + "\n" + plugin,
                 "not installed from the release checkout: config.toml has no [marketplaces.dodi-skills]"),
                ("hidden over another", 'model = "x"\n' + hidden % ours + "\n" + market % other + "\n" + plugin,
                 "not installed from the release checkout: the dodi-skills marketplace is sourced at %s" % json.loads(other))):
            open(cfg, "w").write(text)
            rc, out = h.run()
            check(rc == 1 and "runtime codex: failed: " + needle in out,
                  "%s: the hidden header was read as a source:\n%s" % (label, out))
            check(h.calls("codex") == [], "%s: a codex command ran" % label)
        # the real table at the release checkout, a stale one inside a string: read as the CLI reads it
        open(cfg, "w").write('model = "x"\n' + hidden % other + "\n" + market % ours + "\n" + plugin)
        rc, out = h.run()
        check(rc == 0 and "runtime codex: updated 0.1.0 -> 0.2.0" in out and at_target(h, "codex", "0.2.0"),
              "multiline: the real [marketplaces.dodi-skills] was not read:\n" + out)
    finally:
        h.close()


@case
def hold_when_moved_to_target_after_preflight():
    """Another hand moves the checkout to the target after preflight and then
    dirties it (or leaves it off main): the guard check holds before any
    runtime update, and a re-run once it is clean completes."""
    for cause in ("dirty", "detached"):
        label = "moved-" + cause
        h, c1, c2, c3 = standard()
        try:
            stray = os.path.join(h.checkout, "stray.txt")
            h.set_ctl({"gh_on_ref": ["advance:" + h.checkout, "dirty:" + stray if cause == "dirty"
                                     else "detach:" + h.checkout]})
            rc, out = h.run()
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("held" in out and "refused" not in out, "%s: not held:\n%s" % (label, out))
            check(("is dirty" if cause == "dirty" else "is not on main (detached HEAD)") in out,
                  "%s: the hold does not name the cause:\n%s" % (label, out))
            check(h.head() == c3, "%s: the other hand did not move the checkout to the target" % label)
            check(not any(h.cli_calls().values()), "%s: a runtime CLI was called" % label)
            check(h.origin_tag("0.2.0") == c2, "%s: the created tag did not stay" % label)
            if cause == "dirty":
                os.remove(stray)
            else:
                sh(h.checkout, "checkout", "-q", "main", env=h.env)
            rc, out = h.run()
            check(rc == 0 and "checkout %s: already at the target" % h.checkout in out,
                  "%s: the re-run did not complete:\n%s" % (label, out))
            for n in ("claude", "codex", "grok"):
                check(at_target(h, n, "0.2.0"), "%s: %s does not read back 0.2.0" % (label, n))
        finally:
            h.close()


@case
def refuse_unusable_lock_home():
    """A ~/.dodi-dev that is not a directory, or that this user cannot write,
    is a preflight refusal (exit 3) with an outcome line, not a traceback,
    and nothing is written."""
    for kind in ("file", "unwritable"):
        label = "lock-home-" + kind
        h, c1, c2, c3 = standard()
        state_home = os.path.join(h.home, ".dodi-dev")
        try:
            moved = os.path.join(h.home, "moved")
            os.rename(state_home, moved)
            h.checkout = os.path.join(moved, "release")
            if kind == "file":
                open(state_home, "w").write("not a directory\n")
            else:
                os.makedirs(state_home)
                os.chmod(state_home, 0o500)
            before = h.snapshot()
            rc, out = h.run(env={"DODI_RELEASE_CHECKOUT": h.checkout})
            assert_refused(label, h, before, rc, out, "cannot be set up")
            check("Traceback" not in out, "%s: a traceback:\n%s" % (label, out))
            check(out.rstrip().splitlines()[-1].startswith("plugin-release: refused in preflight"),
                  "%s: no outcome line:\n%s" % (label, out))
            check(not os.path.exists(os.path.join(state_home, "plugin-release.lock")) if kind != "file" else True,
                  "%s: a lock file was written" % label)
            check(sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env) == c1,
                  "%s: the refused run fetched" % label)
        finally:
            if os.path.isdir(state_home):
                os.chmod(state_home, 0o700)
            h.close()


# --- pre-PR round 3 regressions ------------------------------------------------------

@case
def history_overrides_never_place_a_tag():
    """The checkout at the target, with the target grafted parentless: read
    through the override, the target would be the first carrier of the
    untagged 0.2.0 and the tag would go there, not at c2. A graft file is
    refused in preflight with nothing written (git has no switch that ignores
    it); a refs/replace/* graft is ignored, so history reads as origin's
    objects and 0.2.0 is tagged at its real release commit."""
    for how in ("grafts", "replace"):
        label = "override-" + how
        h, c1, c2, c3 = standard()
        try:
            sh(h.checkout, "fetch", "-q", "origin", env=h.env)
            sh(h.checkout, "merge", "-q", "--ff-only", "refs/remotes/origin/main", env=h.env)
            check(h.head() == c3, "%s: the scratch checkout is not at the target" % label)
            if how == "grafts":
                grafts = sh(h.checkout, "rev-parse", "--git-path", "info/grafts", env=h.env)
                with open(os.path.join(h.checkout, grafts), "w") as f:
                    f.write(c3 + "\n")
            else:
                sh(h.checkout, "replace", "--graft", c3, env=h.env)
            seen = subprocess.run(["git", "-c", "advice.graftFileDeprecated=false", "rev-list", "--count", c3],
                                  cwd=h.checkout, capture_output=True, text=True, env=h.env).stdout.strip()
            check(seen == "1", "%s: the override does not make the target parentless (%s)" % (label, seen))
            before = h.snapshot()
            rc, out = h.run()
            if how == "grafts":
                assert_refused(label, h, before, rc, out, "graft file")
            else:
                check(rc == 0, "%s: expected exit 0, got %d:\n%s" % (label, rc, out))
                check(h.origin_tag("0.2.0") == c2, "%s: 0.2.0 is not tagged at its release commit" % label)
                check(sh(h.checkout, "for-each-ref", "refs/replace/", env=h.env) != "",
                      "%s: the run removed the person's replace ref" % label)
            check(h.origin_tag("0.2.0") in (None, c2), "%s: a tag was created on the wrong commit" % label)
        finally:
            h.close()


@case
def codex_config_invalid_syntax():
    """A Codex config.toml with invalid or unsupported syntax anywhere (an
    unquoted string, a malformed number or date, a control character, a bad
    escape in a multiline string) reads as unreadable even beside recognised
    sections and a cache already at the target: Codex is never reported done
    on a config the CLI cannot parse, and the run does not exit 0. A config
    of valid scalars still reads as done."""
    h, c1, c2, c3 = standard()
    try:
        set_record_version(h, "codex", "0.2.0")
        cfg = os.path.join(h.home, ".codex/config.toml")
        good = open(cfg).read()
        check(good.startswith('model = "x"\n'), "the scratch config does not start with its model line")
        rest = good[len('model = "x"\n'):]
        invalid = {
            "bare value": "model = banana\n",
            "bare word after true": "flag = true1\n",
            "leading zero": "n = 01\n",
            "double underscore": "n = 1__0\n",
            "signed hex": "n = +0x10\n",
            "empty hex": "n = 0x\n",
            "trailing dot": "f = 1.\n",
            "leading dot": "f = .5\n",
            "bad month": "d = 1979-13-01\n",
            "date with a bad time": "d = 1979-05-27T25:00:00\n",
            "control character": 'model = "a\x01b"\n',
            "control character in a comment": "# a\x01b\nmodel = \"x\"\n",
            "bad multiline escape": 'notes = """\\q"""\n',
            "bad value in an array": "list = [1, banana]\n",
            "bad value in an inline table": "t = { a = banana }\n",
        }
        for label, head in invalid.items():
            open(cfg, "w").write(head + rest)
            rc, out = h.run()
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("runtime codex: failed: the install record is unreadable: config.toml's structure cannot be established"
                  in out, "%s: codex is not unreadable:\n%s" % (label, out))
            check("runtime codex: already at" not in out, "%s: codex reported done:\n%s" % (label, out))
            check(h.calls("codex") == [], "%s: a codex command ran" % label)
        valid = ('model = "x"\nn = [0, -17, +3, 1_000, 0xDEAD_beef, 0o755, 0b1101]\n'
                 "f = [1.0, -0.5e-3, 6.626e+34, 1e06, 9_224.617_445, inf, -inf, nan, +nan]\n"
                 "d = [1979-05-27T07:32:00Z, 1979-05-27 00:32:00.999999-07:00, 1979-05-27t07:32:00, "
                 "1979-05-27, 07:32:00]\n"
                 'notes = """\nline \\\n   continued \\u00e9\t"""\nraw = \'\'\'a\\b\'\'\'\nt = { a = true, b = false }\n')
        open(cfg, "w").write(valid + rest)
        rc, out = h.run()
        check(rc == 0 and "runtime codex: already at 0.2.0" in out,
              "valid scalars: the strict reader refused a valid config:\n" + out)
    finally:
        h.close()


@case
def codex_config_invalid_toml_forms():
    """Every further form TOML 1.0 forbids reads as unreadable with Codex's
    cache already at the target: a surrogate code point escaped in a basic
    or multiline basic string (or a key), an escape TOML 1.0 lacks, a
    newline or comment inside an inline table, a date not on the calendar,
    a leap second, an integer outside 64 bits, a non-ASCII digit after a
    date. Codex runs no command and the run does not exit 0. The boundary
    values each rule keeps still read as done."""
    h, c1, c2, c3 = standard()
    try:
        set_record_version(h, "codex", "0.2.0")
        cfg = os.path.join(h.home, ".codex/config.toml")
        good = open(cfg).read()
        check(good.startswith('model = "x"\n'), "the scratch config does not start with its model line")
        rest = good[len('model = "x"\n'):]
        invalid = {
            "low surrogate \\u in a basic string": 'model = "\\uD800"\n',
            "high surrogate \\u in a basic string": 'model = "a\\uDBFFb"\n',
            "surrogate \\U in a basic string": 'model = "\\U0000DFFF"\n',
            "surrogate \\u in a multiline basic string": 'notes = """\n\\uD800"""\n',
            "surrogate \\U in a multiline basic string": 'notes = """\\U0000DC00\n"""\n',
            "surrogate in a quoted key": '"\\uDFFF" = 1\n',
            "\\U past U+10FFFF": 'model = "\\U00110000"\n',
            "\\e in a basic string": 'model = "\\e"\n',
            "\\e in a multiline basic string": 'notes = """\\e"""\n',
            "\\x in a basic string": 'model = "\\x41"\n',
            "newline inside an inline table": "t = { a = 1,\n b = 2 }\n",
            "newline before an inline table's brace": "t = { a = 1\n}\n",
            "comment inside an inline table": "t = { a = 1 # c\n}\n",
            "empty inline table over two lines": "t = {\n}\n",
            "trailing comma in an inline table": "t = { a = 1, }\n",
            "February 30": "d = 2021-02-30\n",
            "February 29 off a leap year": "d = 2100-02-29T00:00:00Z\n",
            "April 31": "d = 2021-04-31\n",
            "leap second": "d = 1979-05-27T23:59:60Z\n",
            "leap second in a local time": "d = 23:59:60\n",
            "decimal past 2^63-1": "n = 9223372036854775808\n",
            "decimal below -2^63": "n = -9223372036854775809\n",
            "hex past 2^63-1": "n = 0x8000000000000000\n",
            "octal past 2^63-1": "n = 0o1_000_000_000_000_000_000_000\n",
            "binary past 2^63-1": "n = 0b" + "1" * 64 + "\n",
            "decimal of 5000 digits": "n = " + "9" * 5000 + "\n",
            "non-ASCII digit after a date": "d = 1979-05-27 \u0663\n",
        }
        for label, head in invalid.items():
            with open(cfg, "w", encoding="utf-8") as f:
                f.write(head + rest)
            rc, out = h.run()
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("runtime codex: failed: the install record is unreadable: config.toml's structure cannot be established"
                  in out, "%s: codex is not unreadable:\n%s" % (label, out))
            check("runtime codex: already at" not in out, "%s: codex reported done:\n%s" % (label, out))
            check(h.calls("codex") == [], "%s: a codex command ran" % label)
        valid = ('model = "x\\uD7FF\\uE000\\U0010FFFF\\U0001F600"\n"\\u00e9" = 1\n'
                 'notes = """\\uFFFD\\b\\t\\n\\f\\r\\"\\\\"""\n'
                 "n = [9223372036854775807, -9223372036854775808, 0x7FFF_FFFF_FFFF_FFFF, "
                 "0o777777777777777777777, 0b" + "1" * 63 + ", 0x" + "0" * 80 + "1]\n"
                 "d = [2020-02-29, 2000-02-29T23:59:59Z, 2021-04-30, 1979-05-27 23:59:59.5, 23:59:59]\n"
                 "t = { a = [\n  1,\n  2,\n], b = { c = 'd' }, e = {} }\n")
        with open(cfg, "w", encoding="utf-8") as f:
            f.write(valid + rest)
        rc, out = h.run()
        check(rc == 0 and "runtime codex: already at 0.2.0" in out,
              "boundary values: the strict reader refused a valid config:\n" + out)
    finally:
        h.close()


# --- the input boundary: a table of hostile values through the entry point ------------
#
# Every class of outside value is fed the same hostile values. A preflight value
# (the origin URL, the settings, HOME, the manifests, lsof's answer) ends in a
# refusal: exit 3, nothing written, the snapshot unchanged, one-line reasons. A
# runtime's value (its record fields, its marketplace source, its home) ends in
# that runtime's failure line, with no command run for it, while the other two
# still run. No output anywhere in the table holds a traceback.

OUTPUTS = []
HOSTILE = ("multi-valued", "empty", "relative", "NUL", "control character", "invalid UTF-8", "surrogate escape",
           "over-long")
LONG = "/" + "a" * 5000


def no_traceback(label, out):
    OUTPUTS.append(out)
    check("Traceback" not in out, "%s: the output holds a traceback:\n%s" % (label, out))


def assert_boundary_refusal(label, h, before, rc, out, needle=None):
    no_traceback(label, out)
    check(rc == 3, "%s: expected exit 3, got %d:\n%s" % (label, rc, out))
    lines = out.splitlines()
    reasons = [l for l in lines if l.startswith("refused: ")]
    check(reasons and lines == reasons + [lines[-1]] and lines[-1].startswith("plugin-release: refused in preflight"),
          "%s: not one-line refusal reasons and the outcome line:\n%s" % (label, out))
    if needle:
        check(any(needle in l for l in reasons), "%s: no reason says %r:\n%s" % (label, needle, out))
    after = h.snapshot()
    for k in before:
        check(before[k] == after[k], "%s: a refused run changed %s" % (label, k))


def assert_runtime_line(label, h, rc, out, name, kind, calls_before):
    """`name` has one failure line of `kind`, ran no command, and the others ran."""
    no_traceback(label, out)
    check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
    mine = [l for l in out.splitlines() if l.startswith("runtime %s:" % name)]
    want = {"unreadable": "runtime %s: failed: the install record is unreadable: " % name,
            "elsewhere": "runtime %s: failed: not installed from the release checkout: " % name}[kind]
    check(len(mine) == 1 and mine[0].startswith(want), "%s: %s has no one %s line:\n%s" % (label, name, kind, out))
    check(len(h.calls(name)) == calls_before, "%s: a %s command ran" % (label, name))
    for other in ("claude", "codex", "grok"):
        if other != name:
            check(("runtime %s: updated 0.1.0 -> 0.2.0" % other in out or "runtime %s: already at 0.2.0" % other in out)
                  and at_target(h, other, "0.2.0"), "%s: %s did not still run:\n%s" % (label, other, out))


def json_fragment(kind, key, good):
    """The bytes a JSON string value becomes for one hostile kind (`key` is
    the field, `good` the value that would pass)."""
    return {
        "multi-valued": ('"/elsewhere/dev-skills", "%s": %s' % (key, json.dumps(good))).encode(),
        "empty": b'""',
        "relative": b'"rel/dev-skills"',
        "NUL": ('"%s\\u0000"' % good).encode(),
        "control character": ('"%s\\u0001"' % good).encode(),
        "invalid UTF-8": good.encode() .join([b'"', b'\xff"']),
        "surrogate escape": ('"%s\\ud800"' % good).encode(),
        "over-long": json.dumps(LONG).encode(),
    }[kind]


def toml_fragment(kind, key, good):
    """The same for a TOML basic string in Codex's config.toml."""
    return {
        "multi-valued": ('"/elsewhere/dev-skills"\n%s = %s' % (key, json.dumps(good))).encode(),
        "empty": b'""',
        "relative": b'"rel/dev-skills"',
        "NUL": ('"%s\\u0000"' % good).encode(),
        "control character": ('"%s\\u0001"' % good).encode(),
        "invalid UTF-8": good.encode().join([b'"', b'\xff"']),
        "surrogate escape": ('"%s\\uD800"' % good).encode(),
        "over-long": json.dumps(LONG).encode(),
    }[kind]


@case
def boundary_runtime_record_fields():
    """Each runtime's record fields and marketplace source (round 5: an
    escaped NUL in a source path once reached realpath() and aborted the
    run) end in that runtime's line, and the other runtimes still run."""
    h, c1, c2, c3 = standard()
    try:
        crec = os.path.join(h.home, ".claude/plugins/known_marketplaces.json")
        cinst = os.path.join(h.home, ".claude/plugins/installed_plugins.json")
        cfg = os.path.join(h.home, ".codex/config.toml")
        grec = os.path.join(h.home, ".grok/installed-plugins/registry.json")
        fields = (
            # (runtime, record file, field, fragment maker, outcome where it is not "unreadable")
            ("claude", crec, "path", json_fragment, {}),
            ("claude", cinst, "installPath", json_fragment, {}),
            ("codex", cfg, "source", toml_fragment, {}),
            ("grok", grec, "source_url_or_path", json_fragment, {"relative": "elsewhere"}),
            ("grok", grec, "path", json_fragment, {}),
        )
        for name, rec, key, fragment, outcome in fields:
            for kind in HOSTILE:
                label = "%s %s %s" % (name, key, kind)
                saved = open(rec, "rb").read()
                text = saved.decode()
                if fragment is toml_fragment:
                    start = text.index("%s = " % key) + len("%s = " % key)
                    end = text.index("\n", start)
                else:
                    marker = '"%s": ' % key
                    start = text.index(marker) + len(marker)
                    end = json.JSONDecoder().raw_decode(text, start)[1]
                good = json.loads(text[start:end])
                hostile = text[:start].encode() + fragment(kind, key, good) + text[end:].encode()
                with open(rec, "wb") as f:
                    f.write(hostile)
                calls = len(h.calls(name))
                rc, out = h.run()
                with open(rec, "wb") as f:
                    f.write(saved)
                assert_runtime_line(label, h, rc, out, name, outcome.get(kind, "unreadable"), calls)
        # a record that nests too deep (RecursionError) is unreadable too
        saved = open(grec, "rb").read()
        with open(grec, "w") as f:
            f.write("[" * 200000 + "]" * 200000)
        rc, out = h.run()
        with open(grec, "wb") as f:
            f.write(saved)
        assert_runtime_line("grok record nested too deep", h, rc, out, "grok", "unreadable", len(h.calls("grok")))
    finally:
        h.close()


@case
def boundary_runtime_homes():
    """CLAUDE_CONFIG_DIR and CODEX_HOME: a hostile value is that runtime's
    unreadable line; empty counts as unset. A NUL cannot reach a process's
    environment (execve refuses it), which the harness proves."""
    h, c1, c2, c3 = standard()
    try:
        values = {"multi-valued": "/a\n/b", "relative": "rel/home", "control character": "/x\x01y",
                  "invalid UTF-8": b"/x\xffy", "surrogate escape": b"/x\xed\xa0\x80y", "over-long": LONG}
        for var, name in (("CLAUDE_CONFIG_DIR", "claude"), ("CODEX_HOME", "codex")):
            for kind, value in values.items():
                calls = len(h.calls(name))
                rc, out = h.run(env={var: value})
                assert_runtime_line("%s %s" % (var, kind), h, rc, out, name, "unreadable", calls)
                check("%s " % var in out, "%s %s: the line does not name the setting:\n%s" % (var, kind, out))
            rc, out = h.run(env={var: ""})
            no_traceback("%s empty" % var, out)
            check(rc == 0 and at_target(h, name, "0.2.0"), "%s empty: not read as unset: %d\n%s" % (var, rc, out))
            try:
                h.run(env={var: "/x\x00y"})
                fail("%s NUL: the harness passed a NUL into an environment" % var)
            except ValueError:
                pass
    finally:
        h.close()


@case
def boundary_settings_refuse():
    """DODI_RELEASE_CHECKOUT and HOME: every hostile value is a preflight
    refusal with nothing written; an empty DODI_RELEASE_CHECKOUT is unset."""
    h, c1, c2, c3 = standard()
    try:
        values = {"multi-valued": h.checkout + "\n" + h.checkout, "empty": "", "relative": "rel/release",
                  "control character": h.checkout + "\x01", "invalid UTF-8": h.checkout.encode() + b"\xff",
                  "surrogate escape": h.checkout.encode() + b"\xed\xa0\x80", "over-long": LONG}
        for var in ("DODI_RELEASE_CHECKOUT", "HOME"):
            for kind, value in values.items():
                label = "%s %s" % (var, kind)
                if var == "DODI_RELEASE_CHECKOUT" and kind == "empty":
                    rc, out = h.run("--check", env={var: value})
                    no_traceback(label, out)
                    check(rc == 0, "%s: not read as unset: %d\n%s" % (label, rc, out))
                    continue
                before = h.snapshot()
                rc, out = h.run(env={var: value})
                assert_boundary_refusal(label, h, before, rc, out, var + " ")
            if var == "HOME":
                before = h.snapshot()
                rc, out = h.run(env={var: None})
                assert_boundary_refusal("HOME unset", h, before, rc, out, "HOME is unset or empty")
            try:
                h.run(env={var: "/x\x00y"})
                fail("%s NUL: the harness passed a NUL into an environment" % var)
            except ValueError:
                pass
        check(not h.creates() and h.head() == c1, "settings: a refused run wrote")
    finally:
        h.close()


@case
def boundary_origin_url():
    """remote.origin.url: every hostile value, and more than one value (round
    5: an unrelated first URL, which git fetches from, followed by the
    expected one, which a plain read returns), is a refusal before the fetch."""
    h, c1, c2, c3 = standard()
    try:
        # an unrelated repository that shares origin's history and has moved on
        fork = os.path.join(h.tmp, "fork.git")
        sh(h.tmp, "clone", "-q", "--bare", h.origin, fork, env=h.env)
        with open(os.path.join(h.home, ".gitconfig"), "a") as f:
            f.write('[url "%s"]\n\tinsteadOf = https://github.com/someone/fork.git\n' % fork)
        config = os.path.join(h.checkout, ".git", "config")
        saved = open(config, "rb").read()
        line = ("\turl = %s\n" % URL).encode()
        check(saved.count(line) == 1, "origin: the scratch clone's config has no one url line")
        values = {
            "multi-valued": b"\turl = https://github.com/someone/fork.git\n" + line,
            "empty": b'\turl = ""\n',
            "relative": b"\turl = dodi-hq/dodi-skills.git\n",
            # git config cannot carry a NUL: git reads up to it, and the run checks that same value
            "NUL": b"\turl = https://github.com/someone/fork.git\x00https://github.com/dodi-hq/dodi-skills.git\n",
            "control character": b'\turl = "https://github.com/dodi-hq/dodi-skills.git\\n"\n',
            "invalid UTF-8": b"\turl = https://github.com/dodi-hq/dodi-skills\xff.git\n",
            "surrogate escape": b"\turl = https://github.com/dodi-hq/dodi-skills\xed\xa0\x80.git\n",
            "over-long": ("\turl = https://github.com/dodi-hq/dodi-skills.git%s\n" % LONG).encode(),
        }
        tracking = sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env)
        for kind, value in values.items():
            with open(config, "wb") as f:
                f.write(saved.replace(line, value))
            before = h.snapshot()
            rc, out = h.run()
            with open(config, "wb") as f:
                f.write(saved)
            assert_boundary_refusal("origin %s" % kind, h, before, rc, out,
                                    "has 2 URLs" if kind == "multi-valued" else "origin")
            check(sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env) == tracking,
                  "origin %s: the run fetched" % kind)
    finally:
        h.close()


@case
def boundary_git_never_redirected():
    """git's repository-locating variables (GIT_DIR and the rest) never point
    the run at another repository: the run reads the checkout the setting
    names."""
    h, c1, c2, c3 = standard()
    try:
        decoy = os.path.join(h.tmp, "decoy")
        sh(h.tmp, "init", "-q", "-b", "main", decoy, env=h.env)
        for rel, text in manifests("9.9.9").items():
            os.makedirs(os.path.dirname(os.path.join(decoy, rel)), exist_ok=True)
            open(os.path.join(decoy, rel), "w").write(text)
        sh(decoy, "add", "-A", env=h.env)
        sh(decoy, "commit", "-q", "-m", "decoy", env=h.env)
        sh(decoy, "update-ref", "refs/remotes/origin/main", "HEAD", env=h.env)
        rc, out = h.run("--check", env={"GIT_DIR": os.path.join(decoy, ".git"), "GIT_WORK_TREE": decoy,
                                        "GIT_INDEX_FILE": os.path.join(decoy, ".git", "index"),
                                        "GIT_OBJECT_DIRECTORY": os.path.join(decoy, ".git", "objects")})
        no_traceback("GIT_DIR", out)
        check(rc == 0 and "target: origin/main %s, dodi-dev 0.2.0" % c3 in out,
              "GIT_DIR: the run did not read the release checkout: %d\n%s" % (rc, out))
    finally:
        h.close()


@case
def boundary_manifest_version():
    """The manifests at the target: every hostile version, and an
    unbounded or non-ASCII one (once an int() past 4300 digits raised in
    find_releases), leaves the version undefined: a refusal."""
    h, c1, c2, c3 = standard()
    try:
        def five(version_json, extra=b""):
            plugin = b'{"name": "dodi-dev", "version": ' + version_json + extra + b'}\n'
            market = b'{"plugins": [{"name": "dodi-dev", "source": "./dodi-dev", "version": ' + version_json + b'}]}\n'
            return {rel: (market if rel.endswith("marketplace.json") else plugin) for rel in manifests("0.0.0")}
        rows = {
            "multi-valued": five(b'"0.3.0", "version": "0.4.0"'),
            "empty": five(b'""'),
            "NUL": five(b'"0.3.0\\u0000"'),
            "control character": five(b'"0.3.0\\n"'),
            "invalid UTF-8": five(b'"0.3.0"', b', "description": "\xff"'),
            "surrogate escape": five(b'"0.3.0\\ud800"'),
            "over-long": five(('"%s.0.0"' % ("1" * 5000)).encode()),
            "non-ASCII digits": five('"0.\u0663.0"'.encode()),
        }
        for kind, files in rows.items():
            for rel, data in files.items():
                with open(os.path.join(h.work, rel), "wb") as f:
                    f.write(data)
            sh(h.work, "add", "-A", env=h.env)
            sh(h.work, "commit", "-q", "-m", "hostile %s" % kind, env=h.env)
            sh(h.work, "push", "-q", "origin", "main", env=h.env)
            before = h.snapshot()
            rc, out = h.run()
            assert_boundary_refusal("manifest %s" % kind, h, before, rc, out, "is undefined")
    finally:
        h.close()


@case
def boundary_lsof_answer():
    """lsof's answer is parsed only as ASCII process ids: anything else (here
    non-ASCII digits, then bytes that are not UTF-8) fails the leg check
    closed, a refusal."""
    h, c1, c2, c3 = standard()
    try:
        fake = os.path.join(h.bin, "lsof")
        for kind, answer in (("non-ASCII digits", "\\uff11\\uff12"), ("invalid UTF-8", "\\udcff1")):
            with open(fake, "w") as f:
                f.write("#!/usr/bin/env python3\nimport sys\nsys.stdout.buffer.write(%r.encode('utf-8', "
                        "'surrogateescape') + b'\\n')\n" % json.loads('"%s"' % answer))
            os.chmod(fake, 0o755)
            before = h.snapshot()
            rc, out = h.run()
            assert_boundary_refusal("lsof %s" % kind, h, before, rc, out, "the leg check fails closed")
        os.remove(fake)
    finally:
        h.close()


# --- directed pre-PR round 1 regressions ---------------------------------------------

def at_target_already(h, c2):
    """The checkout fetched and fast-forwarded to the target, and 0.2.0
    tagged at its release commit on origin: only the runtimes remain."""
    sh(h.checkout, "fetch", "-q", "origin", env=h.env)
    sh(h.checkout, "merge", "-q", "--ff-only", "refs/remotes/origin/main", env=h.env)
    h.tag_origin("0.2.0", c2)


def set_sources(h, source):
    """Point every runtime's dodi-skills marketplace at `source`."""
    crec = os.path.join(h.home, ".claude/plugins/known_marketplaces.json")
    d = json.load(open(crec))
    d["dodi-skills"]["source"]["path"] = source
    json.dump(d, open(crec, "w"))
    cfg = os.path.join(h.home, ".codex/config.toml")
    lines = open(cfg).read().splitlines(True)
    lines = [("source = %s\n" % json.dumps(source)) if l.startswith("source = ") else l for l in lines]
    open(cfg, "w").write("".join(lines))
    grec = os.path.join(h.home, ".grok/installed-plugins/registry.json")
    d = json.load(open(grec))
    d["repos"]["dodi-skills"]["marketplace"]["source_url_or_path"] = source
    json.dump(d, open(grec, "w"))


@case
def boundary_paths_compared_resolved():
    """No path is compared or chosen lexically. A marketplace source
    `<checkout>/link.ignored/..`, whose ignored link leads to
    `<elsewhere>/child`, normalizes to the release checkout but
    names `<elsewhere>`: with every record and root already at the target,
    no runtime is "already at", none runs a command, and the run does not
    exit 0. A source through a link that does lead to the checkout's
    dev-skills is the release checkout's. DODI_RELEASE_CHECKOUT and HOME of
    the same shape act on the directory they name (a refusal here, nothing
    written), and so does CLAUDE_CONFIG_DIR."""
    h, c1, c2, c3 = standard()
    try:
        at_target_already(h, c2)
        for n in ("claude", "codex", "grok"):
            set_record_version(h, n, "0.2.0")
        elsewhere = os.path.join(h.tmp, "elsewhere")
        os.makedirs(os.path.join(elsewhere, "child"))
        link = os.path.join(h.dev_skills, "link.ignored")
        os.symlink(os.path.join(elsewhere, "child"), link)
        lexical = link + "/.."
        check(os.path.normpath(lexical) == h.dev_skills and os.path.realpath(lexical) == elsewhere,
              "lexical source: the fixture does not normalize to the checkout while naming elsewhere")
        set_sources(h, lexical)
        calls = h.cli_calls()
        rc, out = h.run()
        no_traceback("lexical source", out)
        check(rc == 1, "lexical source: expected exit 1, got %d:\n%s" % (rc, out))
        for n in ("claude", "codex", "grok"):
            check("runtime %s: failed: not installed from the release checkout" % n in out
                  and "runtime %s: already" % n not in out, "lexical source: %s read as the checkout's:\n%s" % (n, out))
        check(h.cli_calls() == calls, "lexical source: a runtime command ran")
        # a link that really leads to the checkout: the release checkout
        alias = os.path.join(h.tmp, "alias")
        os.symlink(h.checkout, alias)
        set_sources(h, alias)
        rc, out = h.run()
        no_traceback("resolved alias", out)
        check(rc == 0 and all("runtime %s: already at 0.2.0" % n in out for n in ("claude", "codex", "grok")),
              "resolved alias: a source through a link to the checkout is not the checkout's: %d\n%s" % (rc, out))
        # DODI_RELEASE_CHECKOUT `<checkout>/away.ignored/..` names <elsewhere>, not the checkout
        away = os.path.join(h.checkout, "away.ignored")
        os.symlink(os.path.join(elsewhere, "child"), away)
        before = h.snapshot()
        rc, out = h.run(env={"DODI_RELEASE_CHECKOUT": away + "/.."})
        assert_boundary_refusal("DODI_RELEASE_CHECKOUT link/..", h, before, rc, out,
                                "the release checkout %s is not the top of a git work tree" % elsewhere)
        # HOME `<home>/away/..` names <elsewhere>: its default checkout is missing there
        os.symlink(os.path.join(elsewhere, "child"), os.path.join(h.home, "away"))
        before = h.snapshot()
        rc, out = h.run(env={"HOME": os.path.join(h.home, "away") + "/.."})
        assert_boundary_refusal("HOME link/..", h, before, rc, out,
                                "the release checkout %s is missing" % os.path.join(elsewhere, ".dodi-dev", "release"))
        check(os.path.exists(os.path.join(elsewhere, ".dodi-dev", "plugin-release.lock")),
              "HOME link/..: the run's lock is not under the directory HOME names")
        # CLAUDE_CONFIG_DIR `<home>/.claude/away/..` names <elsewhere>: no record there
        os.symlink(os.path.join(elsewhere, "child"), os.path.join(h.home, ".claude", "away"))
        calls = len(h.calls("claude"))
        rc, out = h.run(env={"CLAUDE_CONFIG_DIR": os.path.join(h.home, ".claude", "away") + "/.."})
        no_traceback("CLAUDE_CONFIG_DIR link/..", out)
        check(rc == 1 and "runtime claude: failed: not installed from the release checkout" in out
              and "runtime claude: already" not in out and len(h.calls("claude")) == calls,
              "CLAUDE_CONFIG_DIR link/..: read the lexical home: %d\n%s" % (rc, out))
    finally:
        h.close()


@case
def entry_point_resolves_its_directory():
    """The entry point finds its core as the kernel resolves its own path:
    started as `<dir>/link/../scripts/plugin-release.sh`, with the link
    leading into an installed root's scripts, it runs that root's core, never
    a `<dir>/scripts/plugin_release.py` a lexical cd would pick."""
    h, c1, c2, c3 = standard()
    try:
        v, root = h.record("claude")
        decoy = os.path.join(h.tmp, "decoy")
        os.makedirs(os.path.join(decoy, "scripts"))
        with open(os.path.join(decoy, "scripts", "plugin_release.py"), "w") as f:
            f.write("print('DECOY CORE RAN')\n")
        os.symlink(os.path.join(root, "scripts"), os.path.join(decoy, "link"))
        entry = os.path.join(decoy, "link", "..", "scripts", "plugin-release.sh")
        rc, out = h.run("--check", entry=entry)
        no_traceback("entry link/..", out)
        check(rc == 0 and "DECOY" not in out and "target: origin/main %s" % c3 in out,
              "entry link/..: the entry point did not run the core beside its real path: %d\n%s" % (rc, out))
    finally:
        h.close()


HIDDEN = "dodi-dev/scripts/ai-dispatch.sh"
FSMONITOR = "#!/bin/sh\n# answers every query: nothing changed\nprintf 'tok\\0'\n"


def status_shows_nothing(h, label):
    check(sh(h.checkout, "status", "--porcelain", env=h.env) == "",
          "%s: plain git status shows the change, so the case proves nothing" % label)


@case
def boundary_hidden_tracked_changes():
    """"Any tracked change" does not depend on what plain git status shows.
    With the checkout already at the target: an edit hidden by an
    assume-unchanged or skip-worktree flag is refused in preflight (nothing
    written, no runtime called) and, made after preflight, held at the guard
    check before any runtime; an edit hidden by the person's configuration
    (an fsmonitor hook that answers "unchanged", core.fileMode off over a
    mode change, status.showUntrackedFiles=no over a stray file) still
    refuses."""
    for flag in ("assume-unchanged", "skip-worktree"):
        label = "preflight " + flag
        h, c1, c2, c3 = standard()
        try:
            at_target_already(h, c2)
            sh(h.checkout, "update-index", "--" + flag, HIDDEN, env=h.env)
            open(os.path.join(h.checkout, HIDDEN), "a").write("# hidden edit\n")
            status_shows_nothing(h, label)
            before = h.snapshot()
            rc, out = h.run()
            assert_boundary_refusal(label, h, before, rc, out, "marked assume-unchanged or skip-worktree")
            check(not any(h.cli_calls().values()), "%s: a runtime CLI was called" % label)
        finally:
            h.close()
        label = "guard " + flag
        h, c1, c2, c3 = standard()
        try:
            sh(h.checkout, "fetch", "-q", "origin", env=h.env)
            sh(h.checkout, "merge", "-q", "--ff-only", "refs/remotes/origin/main", env=h.env)
            h.set_ctl({"gh_on_ref": ["%s:%s" % (flag, h.checkout)]})
            rc, out = h.run()
            no_traceback(label, out)
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("held" in out and "refused" not in out and "marked assume-unchanged or skip-worktree" in out,
                  "%s: not held on the flag:\n%s" % (label, out))
            status_shows_nothing(h, label)
            check(h.head() == c3 and h.origin_tag("0.2.0") == c2, "%s: the checkout moved or the tag did not stay" % label)
            check(not any(h.cli_calls().values()), "%s: a runtime CLI was called" % label)
            for n in ("claude", "codex", "grok"):
                check(h.record(n)[0] == "0.1.0", "%s: %s was updated" % (label, n))
            sh(h.checkout, "update-index", "--no-" + flag, HIDDEN, env=h.env)
            sh(h.checkout, "checkout", "-q", "--", HIDDEN, env=h.env)
            rc, out = h.run()
            check(rc == 0 and all(at_target(h, n, "0.2.0") for n in ("claude", "codex", "grok")),
                  "%s: the re-run once clean did not complete: %d\n%s" % (label, rc, out))
        finally:
            h.close()
    for kind in ("fsmonitor", "fileMode", "showUntrackedFiles"):
        label = "config " + kind
        h, c1, c2, c3 = standard()
        try:
            at_target_already(h, c2)
            if kind == "fsmonitor":
                hook = os.path.join(h.tmp, "fsmonitor-hook")
                with open(hook, "w") as f:
                    f.write(FSMONITOR)
                os.chmod(hook, 0o755)
                sh(h.checkout, "config", "core.fsmonitor", hook, env=h.env)
                sh(h.checkout, "config", "core.fsmonitorHookVersion", "2", env=h.env)
                sh(h.checkout, "status", "--porcelain", env=h.env)  # the index now trusts the hook
                time.sleep(1.1)
                open(os.path.join(h.checkout, HIDDEN), "a").write("# hidden edit\n")
            elif kind == "fileMode":
                sh(h.checkout, "config", "core.fileMode", "false", env=h.env)
                os.chmod(os.path.join(h.checkout, HIDDEN), 0o644)
            else:
                sh(h.checkout, "config", "status.showUntrackedFiles", "no", env=h.env)
                open(os.path.join(h.checkout, "stray.txt"), "w").write("x\n")
            status_shows_nothing(h, label)
            before = h.snapshot()
            rc, out = h.run()
            assert_boundary_refusal(label, h, before, rc, out, "is dirty")
        finally:
            h.close()


# --- directed pre-PR round 2 regressions ---------------------------------------------

def wrong_types(kind, good=None):
    """JSON values of another type than `kind` (str, int, dict or list). An
    integer marker also gets its own value as text and as a float, and JSON
    true and false, which Python compares equal to 1 and 0."""
    if kind is int:
        return [True, False, str(good), float(good), None, [], {}]
    return [v for v in (True, False, 1, "x", None, [], {}) if type(v) is not kind]


def set_field(doc, path, value):
    node = doc
    for k in path[:-1]:
        node = node[k]
    node[path[-1]] = value


def all_at_target(h, c2):
    """Tags, checkout and every runtime already at 0.2.0: a run has nothing to do."""
    at_target_already(h, c2)
    for n in ("claude", "codex", "grok"):
        set_record_version(h, n, "0.2.0")
    rc, out = h.run()
    check(rc == 0 and all("runtime %s: already at 0.2.0" % n in out for n in ("claude", "codex", "grok")),
          "all at target: the fixture is not a no-op run: %d\n%s" % (rc, out))


def assert_not_already(label, h, rc, out, name, calls_before, ran=False):
    """`name` is never "already at" and fails on its own line; the run exits
    1; the others stay already at the target."""
    no_traceback(label, out)
    check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
    mine = [l for l in out.splitlines() if l.startswith("runtime %s:" % name)]
    want = "runtime %s: failed: " % name if ran else "runtime %s: failed: the install record is unreadable: " % name
    check(len(mine) == 1 and mine[0].startswith(want), "%s: %s has no one failure line:\n%s" % (label, name, out))
    check((len(h.calls(name)) > calls_before) == ran, "%s: %s's commands %s" % (label, name, "did not run" if ran
                                                                              else "ran"))
    for other in ("claude", "codex", "grok"):
        if other != name:
            check("runtime %s: already at 0.2.0" % other in out, "%s: %s is not still at:\n%s" % (label, other, out))


@case
def boundary_record_field_types():
    """Round 2: every field a runtime's record names is read only at its
    exact type. With every record and root already at the target, a field of
    another type (JSON true or 1.0 for registry.json's integer 1, which
    Python compares equal, "1", null, a number where text is expected, a list
    or an object) is that runtime's unreadable line: never "already at", no
    command run, exit 1. Codex's config.toml has no null; its rows are
    TOML's other types. An installed root's manifest version of another type
    is no version: the runtime is not done (its update is told to fail)."""
    h, c1, c2, c3 = standard()
    try:
        all_at_target(h, c2)
        crec = os.path.join(h.home, ".claude/plugins/known_marketplaces.json")
        cinst = os.path.join(h.home, ".claude/plugins/installed_plugins.json")
        grec = os.path.join(h.home, ".grok/installed-plugins/registry.json")
        entry = ["plugins", "dodi-dev@dodi-skills", 0]
        repo = ["repos", "dodi-skills"]
        fields = (
            ("claude", crec, ["dodi-skills"], dict, None),
            ("claude", crec, ["dodi-skills", "source"], dict, None),
            ("claude", crec, ["dodi-skills", "source", "source"], str, None),
            ("claude", crec, ["dodi-skills", "source", "path"], str, None),
            ("claude", cinst, ["version"], int, 2),
            ("claude", cinst, ["plugins"], dict, None),
            ("claude", cinst, ["plugins", "dodi-dev@dodi-skills"], list, None),
            ("claude", cinst, entry, dict, None),
            ("claude", cinst, entry + ["scope"], str, None),
            ("claude", cinst, entry + ["version"], str, None),
            ("claude", cinst, entry + ["installPath"], str, None),
            ("grok", grec, ["version"], int, 1),
            ("grok", grec, ["repos"], dict, None),
            ("grok", grec, repo, dict, None),
            ("grok", grec, repo + ["plugins"], dict, None),
            ("grok", grec, repo + ["plugins", "dodi-dev"], dict, None),
            ("grok", grec, repo + ["plugins", "dodi-dev", "version"], str, None),
            ("grok", grec, repo + ["marketplace"], dict, None),
            ("grok", grec, repo + ["marketplace", "source_url_or_path"], str, None),
            ("grok", grec, repo + ["path"], str, None),
        )
        for name, rec, path, kind, good in fields:
            saved = open(rec, "rb").read()
            for value in wrong_types(kind, good):
                label = "%s %s = %s" % (name, "/".join(str(k) for k in path), json.dumps(value))
                doc = json.loads(saved)
                set_field(doc, path, value)
                with open(rec, "w") as f:
                    json.dump(doc, f)
                calls = len(h.calls(name))
                rc, out = h.run()
                with open(rec, "wb") as f:
                    f.write(saved)
                assert_not_already(label, h, rc, out, name, calls)
        # an entry beside the user-scope one, or a repo beside dodi-skills', in an unknown shape
        for name, rec, path, value in (("claude", cinst, ["plugins", "dodi-dev@dodi-skills", 1], True),
                                       ("claude", cinst, ["plugins", "dodi-dev@dodi-skills", 1], {"scope": None}),
                                       ("grok", grec, ["repos", "other"], True),
                                       ("grok", grec, ["repos", "other"], {"plugins": []})):
            saved = open(rec, "rb").read()
            doc = json.loads(saved)
            node = doc
            for k in path[:-1]:
                node = node[k]
            if isinstance(node, list):
                node.append(value)
            else:
                node[path[-1]] = value
            with open(rec, "w") as f:
                json.dump(doc, f)
            calls = len(h.calls(name))
            rc, out = h.run()
            with open(rec, "wb") as f:
                f.write(saved)
            assert_not_already("%s beside: %s" % (name, json.dumps(value)), h, rc, out, name, calls)
        # Codex: TOML's other types for each field, and the two tables as plain values
        cfg = os.path.join(h.home, ".codex/config.toml")
        saved = open(cfg).read()
        text_wrong = ("true", "false", "1", "1.5", "1979-05-27", "[]", "{}")
        rows = [("source_type", v) for v in text_wrong] + [("source", v) for v in text_wrong]
        rows += [("enabled", v) for v in ('"true"', "1", "0", "[]", "{}")]
        variants = []
        for key, value in rows:
            lines = saved.splitlines(True)
            hit = [i for i, l in enumerate(lines) if l.startswith(key + " = ")]
            check(len(hit) == 1, "codex %s: the fixture has no one %s line" % (key, key))
            lines[hit[0]] = "%s = %s\n" % (key, value)
            variants.append(("codex %s = %s" % (key, value), "".join(lines)))
        market = saved[saved.index("[marketplaces.dodi-skills]"):saved.index("\n\n", saved.index("[marketplaces.dodi-skills]"))]
        plugin = saved[saved.index('[plugins."dodi-dev@dodi-skills"]'):].rstrip("\n")
        for value in ("true", "1", '"x"', "[]"):
            variants.append(("codex marketplaces.dodi-skills = %s" % value,
                             saved.replace(market, "[marketplaces]\ndodi-skills = %s" % value)))
            variants.append(("codex plugins.dodi-dev@dodi-skills = %s" % value,
                             saved.replace(plugin, '[plugins]\n"dodi-dev@dodi-skills" = %s' % value)))
        for label, text in variants:
            with open(cfg, "w") as f:
                f.write(text)
            calls = len(h.calls("codex"))
            rc, out = h.run()
            with open(cfg, "w") as f:
                f.write(saved)
            assert_not_already(label, h, rc, out, "codex", calls)
        # each installed root's own manifest version
        for name in ("claude", "codex", "grok"):
            kind = {"claude": ".claude-plugin", "codex": ".codex-plugin", "grok": ".grok-plugin"}[name]
            manifest = os.path.join(h.record(name)[1], kind, "plugin.json")
            saved = open(manifest, "rb").read()
            h.set_ctl({"fail": [name]})
            for value in wrong_types(str):
                doc = json.loads(saved)
                doc["version"] = value
                with open(manifest, "w") as f:
                    json.dump(doc, f)
                calls = len(h.calls(name))
                rc, out = h.run()
                with open(manifest, "wb") as f:
                    f.write(saved)
                assert_not_already("%s root version = %s" % (name, json.dumps(value)), h, rc, out, name, calls,
                                   ran=True)
            h.set_ctl({})
    finally:
        h.close()


@case
def boundary_manifest_field_types():
    """Round 2: each of the five manifests' version field, and each
    marketplace's plugins list and its entries, are read only at their exact
    type. Any other type (true, false, a number, null, a list, an object; an
    entry beside dodi-dev's that is not an object or has no text name)
    leaves the version undefined: a refusal, nothing written."""
    h, c1, c2, c3 = standard()
    try:
        def push(files, label):
            for rel, data in files.items():
                with open(os.path.join(h.work, rel), "w") as f:
                    f.write(data)
            sh(h.work, "add", "-A", env=h.env)
            sh(h.work, "commit", "-q", "--allow-empty", "-m", label, env=h.env)
            sh(h.work, "push", "-q", "origin", "main", env=h.env)
            before = h.snapshot()
            rc, out = h.run()
            assert_boundary_refusal(label, h, before, rc, out, "is undefined")

        good = manifests("0.3.0")
        for rel in good:
            for value in wrong_types(str):
                files = dict(good)
                doc = json.loads(good[rel])
                if rel.endswith("marketplace.json"):
                    doc["plugins"][0]["version"] = value
                else:
                    doc["version"] = value
                files[rel] = json.dumps(doc) + "\n"
                push(files, "manifest %s version = %s" % (rel, json.dumps(value)))
        for rel in (r for r in good if r.endswith("marketplace.json")):
            rows = [("plugins", v) for v in (True, None, "x", {})]
            rows += [("entry", v) for v in (True, None, "dodi-dev", [])]
            rows += [("name", v) for v in (True, None, 1, ["dodi-dev"])]
            for what, value in rows:
                files = dict(good)
                doc = json.loads(good[rel])
                if what == "plugins":
                    doc["plugins"] = value
                elif what == "entry":
                    doc["plugins"].append(value)
                else:
                    doc["plugins"].append({"name": value, "source": "./other", "version": "9.9.9"})
                files[rel] = json.dumps(doc) + "\n"
                push(files, "manifest %s %s = %s" % (rel, what, json.dumps(value)))
        check(not h.creates() and h.head() == c1, "manifest field types: a refused run wrote")
    finally:
        h.close()


def case_swapped(path):
    """`path` with its last component in upper case, when the scratch volume
    reads that spelling as the same directory; else None (case-sensitive)."""
    parent, leaf = os.path.split(path)
    other = os.path.join(parent, leaf.upper())
    try:
        return other if other != path and os.path.samefile(other, path) else None
    except OSError:
        return None


@case
def paths_compared_by_identity():
    """Round 2: on a case-insensitive volume one directory has several
    spellings, and realpath() keeps the one it is given. A marketplace source
    and a DODI_RELEASE_CHECKOUT spelled in another case name the release
    checkout: the runtimes are its, the run completes, and every line names
    the checkout as git reports it. Skipped, with its reason, when the
    scratch volume is case-sensitive."""
    h, c1, c2, c3 = standard()
    try:
        swapped = case_swapped(h.checkout)
        if swapped is None:
            print("skip paths_compared_by_identity: the scratch volume holding %s is case-sensitive, so no two "
                  "spellings name one directory" % h.tmp, flush=True)
            return
        check(os.path.realpath(swapped) != h.checkout, "case: realpath() already folds case; the fixture proves nothing")
        # a full run from a checkout setting in another case
        rc, out = h.run(env={"DODI_RELEASE_CHECKOUT": swapped})
        no_traceback("checkout in another case", out)
        check(rc == 0 and h.origin_tag("0.2.0") == c2 and h.head() == c3
              and all(at_target(h, n, "0.2.0") for n in ("claude", "codex", "grok")),
              "checkout in another case: not accepted as the release checkout: %d\n%s" % (rc, out))
        check("checkout %s: fast-forwarded" % h.checkout in out and swapped not in out,
              "checkout in another case: the lines do not name the checkout as git reports it:\n%s" % out)
        # marketplace sources in another case, everything at the target (the run above)
        set_sources(h, swapped)
        calls = h.cli_calls()
        for env in ({}, {"DODI_RELEASE_CHECKOUT": swapped}):
            rc, out = h.run(env=env)
            no_traceback("sources in another case", out)
            check(rc == 0 and all("runtime %s: already at 0.2.0" % n in out for n in ("claude", "codex", "grok")),
                  "sources in another case (%r): not the release checkout's: %d\n%s" % (env, rc, out))
        check(h.cli_calls() == calls, "sources in another case: a runtime command ran")
    finally:
        h.close()


# --- child final round 1: an uninspectable path is never "no leg" ----------------------

def unlock(*paths):
    """Give back the search permission a case took away (cleanup)."""
    for path in paths:
        if os.path.lexists(path):
            os.chmod(path, 0o755)


def locked_dir(h, name):
    """A directory under the scratch tree with no search permission, holding
    `name`; the caller unlocks it."""
    d = os.path.join(h.tmp, "locked")
    os.makedirs(d, exist_ok=True)
    return d, os.path.join(d, name)


@case
def uninspectable_copy_is_never_no_leg():
    """An existing installed copy of ai-dispatch.sh whose directory has no
    search permission cannot be inspected: preflight refuses (exit 3) with no
    tag created, nothing written and no CLI called, never reading it as "no
    leg"; and when the copy turns uninspectable after preflight, that
    runtime holds at its guard with its updater never called while the
    others still update, and a re-run once it is readable completes."""
    h, c1, c2, c3 = standard()
    scripts = os.path.dirname(h.root_copy("codex"))
    try:
        copy = h.root_copy("codex")
        os.chmod(scripts, 0)
        before = h.snapshot()
        gh_before = h.calls("gh")
        rc, out = h.run()
        assert_boundary_refusal("uninspectable copy at preflight", h, before, rc, out,
                                "the leg check cannot tell whether a dispatch leg holds %s open" % copy)
        check("Permission denied" in out, "uninspectable copy at preflight: the reason is not named:\n" + out)
        check(h.origin_tag("0.2.0") is None and not h.creates(), "uninspectable copy at preflight: a tag was created")
        check(not any(h.cli_calls().values()), "uninspectable copy at preflight: a runtime CLI was called")
        check(all(c["argv"][:1] != ["api"] or c.get("method") != "POST" for c in h.calls("gh")[len(gh_before):]),
              "uninspectable copy at preflight: gh was asked to write")
    finally:
        unlock(scripts)
        h.close()
    h, c1, c2, c3 = standard()
    scripts = os.path.dirname(h.root_copy("codex"))
    try:
        copy = h.root_copy("codex")
        h.set_ctl({"on_update": {"claude": ["lock:" + scripts]}})
        rc, out = h.run()
        no_traceback("uninspectable copy at the guard", out)
        check(rc == 1, "uninspectable copy at the guard: expected exit 1, got %d:\n%s" % (rc, out))
        check("runtime codex: held: the leg check cannot tell whether a dispatch leg holds %s open" % copy in out
              and "refused" not in out, "uninspectable copy at the guard: codex not held:\n" + out)
        check(h.calls("codex") == [], "uninspectable copy at the guard: codex's updater was called")
        check(at_target(h, "claude", "0.2.0") and at_target(h, "grok", "0.2.0"),
              "uninspectable copy at the guard: the others were not updated:\n" + out)
        check(h.origin_tag("0.2.0") == c2, "uninspectable copy at the guard: the tag did not stay")
        unlock(scripts)
        h.set_ctl({})
        rc, out = h.run()
        check(rc == 0 and at_target(h, "codex", "0.2.0"),
              "uninspectable copy at the guard: the re-run did not finish:\n" + out)
    finally:
        unlock(scripts)
        h.close()


@case
def uninspectable_paths_elsewhere_never_read_as_absent():
    """Every other place the run decides from what it can see: a marketplace
    source it cannot inspect makes that runtime unreadable (never "not
    installed from the release checkout"); HOME and DODI_RELEASE_CHECKOUT it
    cannot inspect refuse as such (never "missing"); and a graft file whose
    existence cannot be told refuses (never "no graft"). Nothing is written."""
    h, c1, c2, c3 = standard()
    locked, link = locked_dir(h, "dev-skills")
    git_info = os.path.join(h.checkout, ".git", "info")
    try:
        os.symlink(h.dev_skills, link)
        set_sources(h, link)
        os.chmod(locked, 0)
        rc, out = h.run("--check")
        no_traceback("uninspectable source", out)
        check(rc == 0, "uninspectable source: --check did not exit 0: %d\n%s" % (rc, out))
        for n in ("claude", "codex", "grok"):
            check("runtime %s: would fail: record unreadable: a path the record names cannot be inspected" % n in out
                  and "runtime %s: would fail: not installed" % n not in out,
                  "uninspectable source: %s not unreadable:\n%s" % (n, out))
        unlock(locked)
        set_sources(h, h.dev_skills)
        for var, value, needle in (
                ("HOME", os.path.join(locked, "home"), "HOME cannot be inspected"),
                ("DODI_RELEASE_CHECKOUT", os.path.join(locked, "release"), "the release checkout cannot be inspected")):
            os.chmod(locked, 0)
            before = h.snapshot()
            rc, out = h.run(env={var: value})
            assert_boundary_refusal("uninspectable " + var, h, before, rc, out, needle)
            unlock(locked)
        os.chmod(git_info, 0)
        before = h.snapshot()
        rc, out = h.run()
        assert_boundary_refusal("uninspectable graft file", h, before, rc, out,
                                "has a graft file %s cannot be told" % os.path.join(git_info, "grafts"))
        unlock(git_info)
        check(not h.creates() and h.head() == c1 and h.origin_tag("0.2.0") is None,
              "uninspectable paths: a refused run wrote")
    finally:
        unlock(locked, git_info)
        h.close()


# --- KPR-1105: no credential in any output ----------------------------------------------
#
# A synthetic credential only: fixed, plainly fake, in no real token's format.
# A leak is any output that holds the credential or any 8-character piece of
# it, so a credential cut short still counts.

CRED_USER = "kpr1105user"
SECRET = "Fake1105NotARealSecretQzxvWj"
LONG_SECRET = "-".join([SECRET] * 6)  # past the 160-character display limit; a path component still fits
REDACTED_ORIGIN = ("the release checkout's origin is https://[redacted]@github.com/dodi-hq/dodi-skills.git, "
                   "not the GitHub repository dodi-hq/dodi-skills")


def leaks(out, cred):
    return sorted({cred[i:i + 8] for i in range(len(cred) - 7) if cred[i:i + 8] in out})


def assert_no_leak(label, out, *creds):
    for cred in creds:
        found = leaks(out, cred)
        check(not found, "%s: the output leaks the synthetic credential (%d pieces, first %r):\n%s"
              % (label, len(found), found[:1], out))


def set_origin(h, url):
    """The scratch release clone's origin URL; the scratch HOME rewrites it to
    the scratch origin too, so a run that fetched it would reach no network."""
    sh(h.checkout, "remote", "set-url", "origin", url, env=h.env)
    sh(h.tmp, "config", "--global", "--add", "url.%s.insteadOf" % h.origin, url, env=h.env)


def assert_origin_refused(label, h, args, tracking, *creds, needle=REDACTED_ORIGIN):
    before = h.snapshot()
    rc, out = h.run(*args)
    assert_boundary_refusal(label, h, before, rc, out, needle)
    assert_no_leak(label, out, *creds)
    check(sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env) == tracking,
          "%s: the run fetched" % label)


@case
def no_credential_from_origin():
    """The finding: an origin URL with credentials in it, user:password and
    token-only, is refused (exit 3, one-line reason) by a run and by --check,
    with [redacted] in place of the userinfo, nothing written, no fetch, and
    no piece of the credential in the output."""
    h, c1, c2, c3 = standard()
    try:
        tracking = sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env)
        for kind, userinfo in (("user:password", CRED_USER + ":" + SECRET), ("token only", SECRET)):
            set_origin(h, "https://%s@github.com/dodi-hq/dodi-skills.git" % userinfo)
            for args in ((), ("--check",)):
                assert_origin_refused("origin %s %s" % (kind, args[0] if args else "run"), h, args, tracking,
                                      userinfo)
    finally:
        h.close()


@case
def no_credential_shapes_at_origin():
    """Every credential shape at the origin refuses with no leak: a password
    holding @, : and /; userinfo holding a space; userinfo past the display
    limit (redacted before the cut); two credentialed URLs in one value; the
    ssh:// and http:// schemes."""
    h, c1, c2, c3 = standard()
    try:
        tracking = sh(h.checkout, "rev-parse", "refs/remotes/origin/main", env=h.env)
        repo = "github.com/dodi-hq/dodi-skills.git"
        other = CRED_USER + "2:" + SECRET[::-1]
        shapes = (
            ("password holding @ : /", CRED_USER + ":Pw@x:y/" + SECRET, "https://%s@" + repo, REDACTED_ORIGIN),
            ("userinfo holding a space", "kpr 1105 user:" + SECRET, "https://%s@" + repo, REDACTED_ORIGIN),
            ("userinfo past the display limit", CRED_USER + ":" + LONG_SECRET, "https://%s@" + repo,
             REDACTED_ORIGIN),
            ("two credentialed URLs", CRED_USER + ":" + SECRET, "https://%s@" + repo + " https://" + other + "@" + repo,
             "the release checkout's origin is https://[redacted]@%s, not the GitHub repository" % repo),
            ("ssh scheme", CRED_USER + ":" + SECRET, "ssh://%s@" + repo,
             "the release checkout's origin is ssh://[redacted]@%s, not the GitHub repository" % repo),
            ("http scheme", CRED_USER + ":" + SECRET, "http://%s@" + repo,
             "the release checkout's origin is http://[redacted]@%s, not the GitHub repository" % repo),
        )
        check(len(CRED_USER + ":" + LONG_SECRET) > 160, "origin shapes: the long userinfo is not past the limit")
        for kind, userinfo, form, needle in shapes:
            set_origin(h, form % userinfo)
            assert_origin_refused("origin %s" % kind, h, (), tracking, userinfo, other, needle=needle)
    finally:
        h.close()


CRED = CRED_USER + ":" + SECRET
LONG_CRED = CRED_USER + ":" + LONG_SECRET
CUT_CRED = CRED_USER + ":" + "-".join([SECRET] * 30)  # past tail()'s 600-character cut


def cred_url(userinfo, path="/x"):
    return "https://%s@host.invalid%s" % (userinfo, path)


def runtime_line(out, name):
    mine = [l for l in out.splitlines() if l.startswith("runtime %s:" % name)]
    return mine[0] if len(mine) == 1 else ""


@case
def no_credential_from_settings():
    """DODI_RELEASE_CHECKOUT, relative (quoted, cut at 80) and absolute but
    naming nothing (printed in full), and HOME naming no directory (quoted,
    cut at 80): each refuses as today, with no leak, the over-limit and
    space forms included."""
    h, c1, c2, c3 = standard()
    try:
        rows = []
        for userinfo in (CRED, LONG_CRED):
            rows.append(("DODI_RELEASE_CHECKOUT relative", "DODI_RELEASE_CHECKOUT", userinfo,
                         "rel/" + cred_url(userinfo, "/release"),
                         "DODI_RELEASE_CHECKOUT is not an absolute path (rel/https://[redacted]@host.invalid/release)"))
            rows.append(("HOME names no directory", "HOME", userinfo,
                         os.path.join(h.tmp, cred_url(userinfo, "/home")), "names no directory"))
        for userinfo in (CRED, "kpr 1105 user:" + SECRET, LONG_CRED):
            value = os.path.join(h.tmp, cred_url(userinfo, "/release"))
            rows.append(("DODI_RELEASE_CHECKOUT missing", "DODI_RELEASE_CHECKOUT", userinfo, value,
                         "the release checkout %s is missing" % os.path.join(h.tmp, cred_url("[redacted]", "/release"))))
        for label, var, userinfo, value, needle in rows:
            label = "%s (%d-character userinfo)" % (label, len(userinfo))
            before = h.snapshot()
            rc, out = h.run(env={var: value})
            assert_boundary_refusal(label, h, before, rc, out, needle)
            assert_no_leak(label, out, userinfo)
        check(len(LONG_CRED) > 160, "settings: the long userinfo is not past the limit")
    finally:
        h.close()


@case
def no_credential_from_runtime_sources():
    """A runtime's marketplace source (Claude's source kind and directory
    path, Codex's source type and local source) is quoted with [redacted] in
    that runtime's "not installed from the release checkout" line, the
    over-limit form included, while the others still run; Grok's source stays
    unprinted. No leak."""
    h, c1, c2, c3 = standard()
    try:
        crec = os.path.join(h.home, ".claude/plugins/known_marketplaces.json")
        cfg = os.path.join(h.home, ".codex/config.toml")
        grec = os.path.join(h.home, ".grok/installed-plugins/registry.json")

        def claude(key, value):
            d = json.load(open(crec))
            d["dodi-skills"]["source"][key] = value
            json.dump(d, open(crec, "w"))

        def codex(key, value):
            lines = open(cfg).read().splitlines(True)
            lines = [("%s = %s\n" % (key, json.dumps(value))) if l.startswith(key + " = ") else l for l in lines]
            open(cfg, "w").write("".join(lines))

        def grok(key, value):
            d = json.load(open(grec))
            d["repos"]["dodi-skills"]["marketplace"][key] = value
            json.dump(d, open(grec, "w"))

        rows = []
        for userinfo in (CRED, LONG_CRED):
            rows += [("claude source kind", "claude", crec, claude, "source", cred_url(userinfo), userinfo, True),
                     ("claude directory path", "claude", crec, claude, "path",
                      os.path.join(h.tmp, cred_url(userinfo, "/dev-skills")), userinfo, True),
                     ("codex source type", "codex", cfg, codex, "source_type", cred_url(userinfo), userinfo, True),
                     ("codex local source", "codex", cfg, codex, "source",
                      os.path.join(h.tmp, cred_url(userinfo, "/dev-skills")), userinfo, True)]
        rows.append(("grok marketplace source", "grok", grec, grok, "source_url_or_path",
                     cred_url(CRED, "/dodi-hq/dodi-skills.git"), CRED, False))
        for label, name, rec, edit, key, value, userinfo, quoted in rows:
            label = "%s (%d-character userinfo)" % (label, len(userinfo))
            saved = open(rec, "rb").read()
            edit(key, value)
            calls = len(h.calls(name))
            rc, out = h.run()
            with open(rec, "wb") as f:
                f.write(saved)
            assert_runtime_line(label, h, rc, out, name, "elsewhere", calls)
            assert_no_leak(label, out, userinfo)
            line = runtime_line(out, name)
            if quoted:
                check("https://[redacted]@host.invalid" in line, "%s: the source is not quoted redacted:\n%s" % (label, out))
            else:
                check(line == "runtime grok: failed: not installed from the release checkout: dodi-dev is installed "
                              "from another source than %s" % h.dev_skills,
                      "%s: grok's source is printed:\n%s" % (label, out))
    finally:
        h.close()


@case
def no_credential_from_identity():
    """The `gh api user` login (quoted) and gh's error output (relayed through
    tail(), once past its 600-character cut) end in the identity refusal with
    [redacted] and no leak."""
    h, c1, c2, c3 = standard()
    try:
        rows = [("gh login", {"gh_login": cred_url(userinfo)}, userinfo,
                 "the release identity reads as https://[redacted]@host.invalid/x, not may-dodi")
                for userinfo in (CRED, LONG_CRED)]
        rows += [("gh error output", {"gh_user_fail": "gh: cannot reach %s (HTTP 401)\n" % cred_url(userinfo)}, userinfo,
                  "(`gh api user` exited 1: gh: cannot reach https://[redacted]@host.invalid/x (HTTP 401))")
                 for userinfo in (CRED, CUT_CRED)]
        check(len(CUT_CRED) > 600, "identity: the long gh error is not past tail()'s cut")
        for label, ctl, userinfo, needle in rows:
            label = "%s (%d-character userinfo)" % (label, len(userinfo))
            h.set_ctl(ctl)
            before = h.snapshot()
            rc, out = h.run()
            h.set_ctl({})
            assert_boundary_refusal(label, h, before, rc, out, needle)
            assert_no_leak(label, out, userinfo)
    finally:
        h.close()


@case
def no_credential_from_runtime_output():
    """A runtime CLI's failure output, relayed through tail(), keeps its
    failed line with [redacted], once past tail()'s 600-character cut; the
    other runtimes still run. No leak."""
    for userinfo in (CRED, CUT_CRED):
        label = "codex failure output (%d-character userinfo)" % len(userinfo)
        h, c1, c2, c3 = standard()
        try:
            h.set_ctl({"fail": ["codex"], "fail_text": {"codex": "codex: fetch %s failed\n" % cred_url(userinfo)}})
            rc, out = h.run()
            no_traceback(label, out)
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check(runtime_line(out, "codex").startswith(
                "runtime codex: failed: `codex plugin add dodi-dev@dodi-skills` exited 1: codex: fetch "
                "https://[redacted]@host.invalid/x failed; "), "%s: no redacted failed line:\n%s" % (label, out))
            for other in ("claude", "grok"):
                check("runtime %s: updated 0.1.0 -> 0.2.0" % other in out, "%s: %s did not run:\n%s" % (label, other, out))
            assert_no_leak(label, out, userinfo)
        finally:
            h.close()


@case
def no_credential_from_uninspectable_root():
    """An installed root the leg check cannot inspect is printed as given (in
    full, say() redacts it) and quoted in the reason (shown() redacts it):
    the preflight refusal keeps its shape, with no leak, a space in the
    userinfo and the over-limit form (its inspection reason is cut at 160
    after redaction) included."""
    check(len(LONG_CRED) > 160 and len(cred_url(LONG_CRED, "")) - len("https:/") < 255,
          "uninspectable root: the long userinfo is not past the limit, or is no path component")
    for userinfo in (CRED, "kpr 1105 user:" + SECRET, LONG_CRED):
        label = "uninspectable root (%r, %d characters)" % (userinfo[:8], len(userinfo))
        h, c1, c2, c3 = standard()
        locked, root = locked_dir(h, cred_url(userinfo, "/dodi-dev"))
        try:
            inst = os.path.join(h.home, ".claude/plugins/installed_plugins.json")
            d = json.load(open(inst))
            d["plugins"]["dodi-dev@dodi-skills"][0]["installPath"] = root
            json.dump(d, open(inst, "w"))
            os.chmod(locked, 0)
            before = h.snapshot()
            rc, out = h.run()
            assert_boundary_refusal(label, h, before, rc, out,
                                    "the leg check cannot tell whether a dispatch leg holds %s/https://[redacted]@"
                                    "host.invalid/dodi-dev/scripts/ai-dispatch.sh" % locked)
            assert_no_leak(label, out, userinfo)
        finally:
            unlock(locked)
            h.close()


@case
def no_credential_from_uninspectable_settings():
    """HOME and DODI_RELEASE_CHECKOUT the run cannot inspect are quoted in
    inspected()'s reason (shown(), cut at 160): each refuses as today (never
    "missing"), with [redacted] and no leak, the over-limit form included."""
    h, c1, c2, c3 = standard()
    locked = os.path.join(h.tmp, "locked")
    try:
        os.makedirs(locked)
        check(len(LONG_CRED) > 160, "uninspectable settings: the long userinfo is not past the limit")
        for userinfo in (CRED, LONG_CRED):
            for var, tail_, needle in (
                    ("HOME", "/home", "HOME cannot be inspected: %s/https://[redacted]@" % locked),
                    ("DODI_RELEASE_CHECKOUT", "/release", "the release checkout cannot be inspected: %s/https://[redacted]@"
                     % locked)):
                label = "uninspectable %s (%d-character userinfo)" % (var, len(userinfo))
                os.chmod(locked, 0)
                before = h.snapshot()
                rc, out = h.run(env={var: os.path.join(locked, cred_url(userinfo, tail_))})
                unlock(locked)
                assert_boundary_refusal(label, h, before, rc, out, needle)
                check("missing" not in out, "%s: read as missing:\n%s" % (label, out))
                assert_no_leak(label, out, userinfo)
    finally:
        unlock(locked)
        h.close()


def set_token(h, token):
    """The token the fake gh keyring holds (and its api accepts)."""
    with open(os.path.join(h.tmp, "token"), "w") as f:
        f.write(token)


# Well-formed synthetic tokens at the shape's edges, and one that overlaps
# itself (in Fake1105Fake1105Fake1105).
EDGE_TOKENS = ("Fake1105Q", "Fake1105" + "Qzxv" * 1022)
OVERLAP = "Fake1105Fake1105"

DIRECT = r"""
import json, os, sys
sys.path.insert(0, sys.argv[1])
import plugin_release as pr
long_cred, cut_cred, overlap = sys.argv[2:5]
edges = sys.argv[5:]

class FakeGit(pr.Git):
    def run(self, *args, **kwargs):
        return 0, "https://%s@host.invalid/x\n" % long_cred, ""

try:
    FakeGit("/nonexistent").oid("HEAD")
    pr.say("oid: no refusal")
except pr.Refused as e:
    pr.say("refused: %s" % e)
pr.say("stopped: an error the run does not expect: %s"
       % pr.brief(RuntimeError("cannot reach https://%s@host.invalid/x" % cut_cred)))
pr._secrets[:] = [edges[0]]
where = os.path.join(os.getcwd(), "bin-" + edges[0])
os.makedirs(where)
exe = os.path.join(where, "codex")
with open(exe, "w") as f:
    f.write("not a program: no interpreter line\n")
os.chmod(exe, 0o755)
rc, out, err = pr.run([exe, "plugin", "add", "dodi-dev@dodi-skills"], timeout=60)
pr.say("runtime codex: failed: `codex plugin add dodi-dev@dodi-skills` exited %d: %s"
       % (rc, pr.tail(out + "\n" + err) or "no output"))
pr.say("reads as %s" % pr.shown({"login": [edges[0], ("t", "https://u:p@h/" + edges[0])]}))
fails = []
pr._secrets[:] = []
plain = ["", "runtime claude: failed: `claude plugin update dodi-dev@dodi-skills` exited 1: claude: simulated failure",
         "git@github.com:dodi-hq/dodi-skills", "refused: the release checkout's origin is https://github.com/someone/else.git",
         "a@b then https://host/path", "x\udcffy\x01z", "://"]
for t in plain:
    if pr.scrub(t) != t:
        fails.append(["changed", t, pr.scrub(t)])
rows = [(None, "https://u:p@h/x", "https://[redacted]@h/x"),
        (None, "ssh://git@github.com/dodi-hq/dodi-skills", "ssh://[redacted]@github.com/dodi-hq/dodi-skills"),
        (None, "https://host/a@b", "https://[redacted]@b"),
        (None, "https://@h", "https://[redacted]@h"),
        (None, "a https://u:p@h b https://u2:p2@h2 c", "a https://[redacted]@h2 c"),
        (None, "x https://u s\ner:p@h y", "x https://[redacted]@h y"),
        (None, "\udcff://\x00@", "\udcff://[redacted]@")]
for token in edges + [overlap]:
    rows += [(token, token, "[redacted]"),
             (token, "x %s y" % token, "x [redacted] y"),
             (token, "https://u:%s@h/x" % token, "https://[redacted]@h/x"),
             (token, "https://%s@h/x" % token, "https://[redacted]@h/x"),
             (token, "%s https://u:p@h/%s" % (token, token), "[redacted] https://[redacted]@h/[redacted]"),
             (token, "%s\n%s" % (token, token), "[redacted]\n[redacted]")]
rows += [(overlap, "<Fake1105Fake1105Fake1105>", "<[redacted]>"),
         (overlap, "Fake1105" * 5 + " Fake1105Fake1105 Fake1105", "[redacted] [redacted] Fake1105"),
         (edges[0], (edges[0] + " ") * 200000, "[redacted] " * 200000),
         (None, "://" * 300000 + "@" + "x" * 300000, "://[redacted]@" + "x" * 300000)]
for token, t, want in rows:
    pr._secrets[:] = [token] if token else []
    once = pr.scrub(t)
    if once != want:
        fails.append(["redacted", t[:80], once[:80], want[:80]])
    if pr.scrub(once) != once:
        fails.append(["not idempotent", t[:80], once[:80]])
sys.stdout.flush()
sys.stdout.buffer.write(("PROPS " + json.dumps(fails) + "\n").encode())
"""


@case
def no_credential_direct_seams():
    """The places no entry-point input reaches, driven directly: git's
    rev-parse answer (Git.oid(), cut at 60) and an unexpected error's text
    (brief(), cut at 300), each longer than its cut, and a runtime CLI's
    launch error naming the token, print [redacted] and no piece of the
    credential; a value that is not text is redacted on what repr() writes.
    Then the rule itself (spec Testing Contract item 6): text with no `://`
    followed by an `@` is unchanged; every userinfo (a bare user name and an
    empty one included) is redacted; well-formed tokens of 9 and 4,096
    characters are redacted alone, inside and beside userinfo and as the
    whole userinfo; a token overlapping itself leaves no piece; redacting
    twice changes nothing; and the rule is total on long and malformed text."""
    tmp = tempfile.mkdtemp(prefix="kpr-plugin-release-direct-")
    try:
        p = subprocess.run([sys.executable, "-I", "-B", "-c", DIRECT, SRC, LONG_CRED, CUT_CRED, OVERLAP] + list(EDGE_TOKENS),
                           capture_output=True, cwd=tmp, env={"PATH": os.environ.get("PATH", ""), "HOME": tmp},
                           stdin=subprocess.DEVNULL, timeout=120)
        out = p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")
        no_traceback("direct seams", out)
        check(p.returncode == 0, "direct seams: exit %d:\n%s" % (p.returncode, out))
        lines = out.splitlines()
        check(any(l.startswith("refused: git rev-parse HEAD answered 'https://[redacted]@host.invalid/x', not a commit")
                  for l in lines), "direct seams: Git.oid() did not redact:\n" + out)
        check(any(l.startswith("stopped: an error the run does not expect: RuntimeError: cannot reach "
                               "https://[redacted]@host.invalid/x") for l in lines),
              "direct seams: brief() did not redact:\n" + out)
        check(len(LONG_CRED) > 60 and len(CUT_CRED) > 300, "direct seams: a credential is not past its cut")
        check(any(l.startswith("runtime codex: failed: `codex plugin add dodi-dev@dodi-skills` exited 126: ")
                  and "bin-[redacted]/codex: cannot start" in l for l in lines),
              "direct seams: the launch error is not a redacted failed line:\n" + out)
        check("reads as {'login': ['[redacted]', ('t', 'https://[redacted]@h/[redacted]')]}" in lines,
              "direct seams: a value that is not text is not redacted:\n" + out)
        assert_no_leak("direct seams", out, LONG_CRED, CUT_CRED, OVERLAP, *EDGE_TOKENS)
        props = [l for l in lines if l.startswith("PROPS ")]
        check(props == ["PROPS []"], "direct seams: the rule's properties do not hold:\n" + out)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


@case
def well_formed_token_edges():
    """Spec Testing Contract item 6 through the entry point: tokens of 9 and
    of 4,096 characters are accepted (--check ends in exit 0) and redacted:
    a `gh api user` login that is the token, or holds it as userinfo, ends
    in the identity refusal with [redacted] and no piece of the token."""
    check([len(t) for t in EDGE_TOKENS] == [9, 4096], "token edges: not 9 and 4,096 characters")
    for token in EDGE_TOKENS:
        label = "%d-character token" % len(token)
        h, c1, c2, c3 = standard()
        try:
            set_token(h, token)
            rc, out = h.run("--check")
            no_traceback(label, out)
            check(rc == 0, "%s: --check expected exit 0, got %d:\n%s" % (label, rc, out))
            assert_no_leak(label, out, token)
            for login, needle in ((token, "the release identity reads as [redacted], not may-dodi"),
                                  (cred_url("u:" + token), "reads as https://[redacted]@host.invalid/x, not may-dodi")):
                h.set_ctl({"gh_login": login})
                before = h.snapshot()
                rc, out = h.run()
                assert_boundary_refusal(label, h, before, rc, out, needle)
                assert_no_leak(label, out, token)
        finally:
            h.close()


# KPR-1105 directed round 1: the checkout's state is read before identity()
# registers the token, and its reasons are printed after. A value a reason
# quotes stays raw until the reason is printed, so the cut at 160 characters
# never comes before the token is known. A synthetic token, plainly fake.
CUT_TOKEN = "Fake1105CutBeforeIdentityQzxvWj"
CUT_PREFIX = "p" * 145  # the token starts before shown()'s cut at 160 and ends past it


def assert_cut_refused(label, h, args, *needles):
    before = h.snapshot()
    rc, out = h.run(*args)
    for needle in needles:
        assert_boundary_refusal(label, h, before, rc, out, needle)
    assert_no_leak(label, out, CUT_TOKEN)


@case
def no_credential_in_dirty_path_before_identity():
    """The reported case, through the entry point: a dirty file name of 145
    characters then the token the fake gh serves is refused by a run and by
    --check with the name's token redacted (`[redacted]`, no cut needed),
    and no piece of the token in the output."""
    check(len(CUT_PREFIX + CUT_TOKEN) > 160 > len(CUT_PREFIX) + 8, "dirty path: the token does not straddle the cut")
    h, c1, c2, c3 = standard()
    try:
        set_token(h, CUT_TOKEN)
        open(os.path.join(h.checkout, CUT_PREFIX + CUT_TOKEN), "w").write("x\n")
        for args in ((), ("--check",)):
            assert_cut_refused("dirty path %s" % (args[0] if args else "run"), h, args,
                               "is dirty (1 path, first: %s[redacted]); clean it by hand" % CUT_PREFIX)
    finally:
        h.close()


@case
def no_credential_in_branch_or_flagged_entry_before_identity():
    """The other values the checkout's state quotes before identity() runs,
    through the entry point: a branch name, and an index entry flagged
    skip-worktree (staged, so the dirty reason quotes it too), each 145
    characters then the token, end in their refusals with the token
    redacted and no piece of it in the output."""
    h, c1, c2, c3 = standard()
    try:
        set_token(h, CUT_TOKEN)
        sh(h.checkout, "checkout", "-q", "-b", CUT_PREFIX + CUT_TOKEN, env=h.env)
        assert_cut_refused("branch name", h, (), "is not on main (on %s[redacted])" % CUT_PREFIX)
    finally:
        h.close()
    h, c1, c2, c3 = standard()
    try:
        set_token(h, CUT_TOKEN)
        blob = os.path.join(h.tmp, "blob")
        open(blob, "w").write("x\n")
        oid = sh(h.checkout, "hash-object", "-w", blob, env=h.env)
        sh(h.checkout, "update-index", "--add", "--cacheinfo", "100644,%s,%s" % (oid, CUT_PREFIX + CUT_TOKEN), env=h.env)
        sh(h.checkout, "update-index", "--skip-worktree", CUT_PREFIX + CUT_TOKEN, env=h.env)
        assert_cut_refused("flagged entry", h, (), "skip-worktree, which hide tracked changes from git status "
                                                   "(first: %s[redacted]);" % CUT_PREFIX,
                           "is dirty (1 path, first: %s[redacted]);" % CUT_PREFIX)
    finally:
        h.close()


# KPR-1105 directed round 2: a commit id is abbreviated (short(), its first
# 12 characters) only after it is redacted whole, and an abbreviation in a
# reason read before identity() registers the token is written only when the
# reason is printed. A registered secret that is hexadecimal can sit inside a
# commit id; each case puts one across the 12-character cut. A synthetic
# secret, plainly fake: a piece of a scratch commit id, or a fixed hex text.
HEX_SECRET = "fedcba9876543210fedc"  # 20 hex characters, no real token's format
SHORT = r'''
import json, sys
sys.path.insert(0, sys.argv[1])
import plugin_release as pr
secret = sys.argv[2]
sha = "0123" + secret + "4" * (36 - len(secret))  # a commit id: the secret runs from 4 across the cut at 12
fails = []
free = "0123456789abcdef0123456789abcdef01234567"
pr._secrets[:] = [secret]
for value, want in ((free, free[:12]), ("", "none"), (None, "none")):
    if pr.short(value) != want:
        fails.append(["credential-free", value, pr.short(value), want])
pr.say("short: %s" % pr.short(sha))
sys.stdout.flush()
sys.stdout.buffer.write(("PROPS " + json.dumps(fails) + "\n").encode())
'''


@case
def no_credential_in_short_commit_id():
    """short() redacts a commit id whole before it cuts it: a registered hex
    secret from the id's 5th character across its 12-character cut prints
    no piece of itself, and a credential-free id (or none) prints exactly
    as before."""
    tmp = tempfile.mkdtemp(prefix="kpr-plugin-release-short-")
    try:
        p = subprocess.run([sys.executable, "-I", "-B", "-c", SHORT, SRC, HEX_SECRET], capture_output=True, cwd=tmp,
                           env={"PATH": os.environ.get("PATH", ""), "HOME": tmp}, stdin=subprocess.DEVNULL, timeout=120)
        out = p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")
        no_traceback("short", out)
        check(p.returncode == 0, "short: exit %d:\n%s" % (p.returncode, out))
        check("short: 0123[redacte" in out.splitlines(), "short: the id is not redacted before its cut:\n" + out)
        check([l for l in out.splitlines() if l.startswith("PROPS ")] == ["PROPS []"],
              "short: a credential-free id does not print as before:\n" + out)
        assert_no_leak("short", out, HEX_SECRET)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def hex_token(sha):
    """A synthetic hex token: 20 characters of a scratch commit id, from its
    5th character, so the id's 12-character abbreviation would cut it."""
    token = sha[4:24]
    check(len(token) == 20 and 4 < 12 < 24, "hex token: not across the 12-character cut")
    return token


@case
def no_credential_in_diverged_head_before_identity():
    """The divergence reason is read before identity() registers the token
    and printed after: with the token a hex piece of the diverged HEAD's
    commit id, across its 12-character abbreviation, a run and --check end
    in the divergence refusal with HEAD abbreviated after redaction and no
    piece of the token in the output."""
    h, c1, c2, c3 = standard()
    try:
        open(os.path.join(h.checkout, "local.txt"), "w").write("x\n")
        sh(h.checkout, "add", "local.txt", env=h.env)
        sh(h.checkout, "commit", "-q", "-m", "local", env=h.env)
        head = h.head()
        token = hex_token(head)
        set_token(h, token)
        for args in ((), ("--check",)):
            label = "diverged head %s" % (args[0] if args else "run")
            before = h.snapshot()
            rc, out = h.run(*args)
            assert_boundary_refusal(label, h, before, rc, out, "has diverged: HEAD %s[redacte is not an ancestor of "
                                                               "origin/main %s" % (head[:4], c3[:12]))
            assert_no_leak(label, out, token)
    finally:
        h.close()


@case
def no_credential_in_short_head_after_identity():
    """A commit id abbreviated after identity() registers the token: with
    the token a hex piece of the checkout's HEAD across its 12-character
    abbreviation, --check's checkout line and a run's fast-forward line
    print HEAD abbreviated after redaction, with their exits unchanged and
    no piece of the token in the output."""
    for args, needle, want in ((("--check",), "would fast-forward", 0), ((), "fast-forwarded", 0)):
        h, c1, c2, c3 = standard()
        try:
            token = hex_token(c1)
            set_token(h, token)
            label = "short head %s" % (args[0] if args else "run")
            rc, out = h.run(*args)
            no_traceback(label, out)
            check(rc == want, "%s: expected exit %d, got %d:\n%s" % (label, want, rc, out))
            check("%s %s[redacte -> %s" % (needle, c1[:4], c3[:12]) in out,
                  "%s: HEAD is not abbreviated after redaction:\n%s" % (label, out))
            assert_no_leak(label, out, token)
        finally:
            h.close()


@case
def no_credential_in_origin_hold_at_guard_check():
    """The origin's other print site (spec § 3, row 1): another hand gives the
    checkout a credentialed origin after preflight, and the fast-forward's
    guard check holds (exit 1, line kind `held`, not `refused`) with the
    userinfo redacted, no runtime CLI called, and no piece of it in the output."""
    for userinfo in (CRED, LONG_CRED):
        label = "origin hold (%d-character userinfo)" % len(userinfo)
        h, c1, c2, c3 = standard()
        try:
            h.set_ctl({"gh_on_ref": ["origin:%s|https://%s@github.com/dodi-hq/dodi-skills.git" % (h.checkout, userinfo)]})
            rc, out = h.run()
            no_traceback(label, out)
            check(rc == 1, "%s: expected exit 1, got %d:\n%s" % (label, rc, out))
            check("checkout %s: held: %s" % (h.checkout, REDACTED_ORIGIN) in out and "refused" not in out,
                  "%s: not a held line with the redacted origin:\n%s" % (label, out))
            check(not any(h.cli_calls().values()), "%s: a runtime CLI was called" % label)
            assert_no_leak(label, out, userinfo)
        finally:
            h.close()


@case
def credential_free_text_unchanged():
    """A credential-free origin is quoted in full, exactly as before."""
    h, c1, c2, c3 = standard()
    try:
        set_origin(h, "https://github.com/someone/else.git")
        before = h.snapshot()
        rc, out = h.run()
        assert_boundary_refusal("credential-free origin", h, before, rc, out)
        check(out.splitlines()[0] == "refused: the release checkout's origin is https://github.com/someone/else.git, "
                                     "not the GitHub repository dodi-hq/dodi-skills",
              "credential-free origin: not quoted as before:\n" + out)
    finally:
        h.close()


# KPR-1105, May's ruling "Narrow it": gh's answer is registered only when it
# is one well-formed token (9 to 4,096 ASCII letters, digits and underscores)
# from exit 0. Any other non-empty answer ends preflight with two fixed lines.
# Synthetic answers only, plainly fake.
MALFORMED = (
    ("a space", "S Fake1105SeparatorTokenQzxvWj", 0),  # the last round's shape: a flag letter, a space, the rest
    ("a line break", "Fake1105Line\nBreakQzxvWj", 0),
    ("the marker", "Fake1105[redacted]QzxvWj", 0),
    ("part of the marker", "Fake1105acted]QzxvWj", 0),
    ("@", "Fake1105AtToken@QzxvWj", 0),
    ("://", "Fake1105Url://TokenQzxvWj", 0),
    ("a quote and a backslash", "Fake1105\\Quote'Not\"QzxvWj", 0),
    ("a control character", "Fake1105Ctl\x01QzxvWj", 0),
    ("a non-ASCII letter", "Fake1105Accent\u00e9QzxvWj", 0),
    ("one character too short", "Qzxv1105", 0),
    ("over 4,096 characters", "Fake1105" + "Qzxv" * 1023, 0),
    ("well-formed, from a non-zero exit", "Fake1105WellFormedNonZeroQzxvWj", 1),
)
MALFORMED_LINES = [
    "refused: gh's answer for the may-dodi token is not one well-formed GitHub token (one word of 9 to 4,096 ASCII "
    "letters, digits and underscores); log may-dodi in to gh again",
    "plugin-release: refused in preflight; nothing was written beyond the fetch (exit 3)"]


def api_calls(h):
    return len([c for c in h.calls("gh") if c["argv"][:1] == ["api"]])


@case
def malformed_gh_answer_refused():
    """Every row of spec Testing Contract item 5, each also planted (where
    git accepts it) as a skip-worktree index entry, which preflight collects
    before identity() and would quote: a run and --check each end in exit 3
    with exactly the two fixed lines, no piece of the answer in the output,
    no `gh api` call and nothing written beyond the fetch."""
    check(len(MALFORMED[9][1]) == 8 and len(MALFORMED[10][1]) == 4100, "malformed: the edge rows are not at the edges")
    h, c1, c2, c3 = standard()
    try:
        blob = os.path.join(h.tmp, "blob")
        open(blob, "w").write("x\n")
        oid = sh(h.checkout, "hash-object", "-w", blob, env=h.env)
        planted = 0
        for kind, answer, code in MALFORMED:
            plant = subprocess.run(["git", "update-index", "--add", "--cacheinfo", "100644,%s,%s" % (oid, answer)],
                                   cwd=h.checkout, env=h.env, capture_output=True).returncode == 0
            if plant:
                planted += 1
                sh(h.checkout, "update-index", "--skip-worktree", "--", answer, env=h.env)
            h.set_ctl({"gh_token_answer": answer, "gh_token_exit": code})
            for args in ((), ("--check",)):
                label = "malformed answer: %s (%s%s)" % (kind, args[0] if args else "run", ", planted" if plant else "")
                before, calls = h.snapshot(), api_calls(h)
                rc, out = h.run(*args)
                assert_boundary_refusal(label, h, before, rc, out)
                check(out.splitlines() == MALFORMED_LINES, "%s: not exactly the two fixed lines:\n%s" % (label, out))
                assert_no_leak(label, out, answer)
                check(api_calls(h) == calls, "%s: a gh api call was made" % label)
            if plant:
                sh(h.checkout, "update-index", "--force-remove", "--", answer, env=h.env)
        check(planted == len(MALFORMED) - 1, "malformed: git accepted %d entries, not all but ://'s" % planted)
    finally:
        h.close()


@case
def boundary_table_has_no_traceback():
    """Across the whole table (every boundary case run before this one), no
    output holds a traceback."""
    check(not [o for o in OUTPUTS if "Traceback" in o],
          "%d of the boundary table's %d outputs hold a traceback" % (len([o for o in OUTPUTS if "Traceback" in o]),
                                                                       len(OUTPUTS)))


def main():
    names = sys.argv[1:]
    for fn in CASES:
        if names and fn.__name__ not in names:
            continue
        n = len(FAILS)
        try:
            fn()
        except Exception as e:  # a harness error is a failure of that case
            fail("%s: %s: %s" % (fn.__name__, type(e).__name__, e))
        print("%s %s" % ("ok  " if len(FAILS) == n else "FAIL", fn.__name__), flush=True)
    for f in FAILS:
        print("FAIL: " + f, file=sys.stderr)
    if FAILS:
        print("plugin-release tests FAILED (%d)" % len(FAILS), file=sys.stderr)
        return 1
    print("plugin-release tests ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
