#!/usr/bin/env python3
"""KPR-796 pre-PR r6/r7: the adversarial matrix behind test-hook-gate2-matrix.sh.

Generates merge commands across every axis the command reader must read
(KPR-796 spec § 2) and checks hook-gate2-guard.sh's three modes against an
oracle of what gh itself would run:

  dimensions  a repository flag's spelling (-R X, -RX, -R=X, --repo X,
              --repo=X, none) x its position (root, after `pr`, after `merge`,
              after the ref, at the end) x the ref's form (number, branch, URL)
              x the invocation prefix (gh, /opt/homebrew/bin/gh, command gh,
              env X=Y gh, GH_REPO=... gh, exec gh, time gh, nice gh, xargs gh),
              each with a seeded value form (owner/name or host/owner/name), a
              seeded target (protected or not) and a seeded extra flag (none,
              --admin=true at the root, -t pr at the root, -s after merge,
              --delete-branch at the end, a decoy -R at the root); then a
              wrapper (bare, $( ), backticks, ( ), { ; }, bash -c '...',
              bash -c with the PR passed in as "$1" from a variable, bash -c
              with the variable spliced between two quoted halves, nested in a
              second merge's quoted flag value, eval with the merge words
              quoted apart and the protected name split as prot''ected) and,
              for two or three invocations, a joiner (; && || | newline).
              Pre-PR r9: a merge inside bash -c '...' or eval'd text is text a
              shell parses a second time — refused by --merge-target (a
              driver session denies it). Driver ruling 2026-10-16: to the
              hook it is a mention, the pre-KPR-796 fallback (blocked only
              when it names a protected repository or the fallback is
              protected); a run-time "$PR" it is passed is outside the
              textual gate.
              Pre-PR r7 adds the flag-value dimension: every value-taking
              flag gh reads (-t/--subject, -b/--body, -F/--body-file,
              -A/--author-email, --match-head-commit, -R/--repo) at the root,
              on `pr` and on `merge`, spelled `-x V`, `-x=V`, `-xV`, `--long
              V` and `--long=V`, its value a static literal (a word, quoted
              words, a decoy `'hello <protected URL> --body'`, a flag-like
              `--squash` or `--`; for -R a repository, quoted or not) or an
              expansion ($X "$X" ${X} "${X}" $(…) "$(…)" `…` $((…)) * x{a,b}
              ~/x <(…) $'x'), the ref a URL or a number.
  properties  (1) --is-merge exits 0 for every command, and so does it on the
              same text as an unparseable payload; (2) --merge-target exits 0
              only for exactly one invocation named by URL with every
              repository flag agreeing, and then prints that URL's target; it
              must resolve the plainly written such commands; every other
              command exits 4; (3) the hook (KPR_GATE2_REPOS=acme/protected,
              the session's GH_REPO=acme/other, a gh stub answering base main
              for the protected repository) exits 2 whenever any read
              invocation's real target is protected or unknowable, or a
              reparsed mention names the protected repository, and 0 when
              the command names no protected repository (an inline GH_REPO
              naming it fails closed) and is no nested merge whose outer
              flag value expands (that outer merge is unreadable) — reparsed
              mentions included; (4) a flag-value case whose
              value is an expansion is refused by --merge-target and blocked
              by the hook, and one whose value is static resolves and is
              allowed or blocked exactly as gh's reading of its target.

Usage: gate2-matrix.py <gate script> <fixture dir> [full]
The default run is a seeded sample (300 shape cases and 150 flag-value
cases); `full` runs every case. KPR_GATE2_MATRIX_PART=k/n runs the k-th of n
interleaved slices of the chosen set, so a full run can go in chunks.
"""
import json, os, random, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

# importable (gate2-oracle.py reads the cases): the arguments only when run
GATE, FIX = (sys.argv[1:3] + [None, None])[:2] if __name__ == "__main__" else (None, None)
FULL = __name__ == "__main__" and len(sys.argv) > 3 and sys.argv[3] == "full"
P, O = "acme/protected", "acme/other"

SPELLINGS = ["none", "-R X", "-RX", "-R=X", "--repo X", "--repo=X"]
POSITIONS = ["root", "pr", "merge", "ref", "end"]
REFS = ["number", "branch", "url"]
PREFIXES = ["gh", "/opt/homebrew/bin/gh", "command gh", "env FOO=1 gh", "GH_REPO=acme/protected gh",
            "exec gh", "time gh", "nice gh", "xargs gh"]
EXTRAS = ["none", "root --admin=true", "root -t pr", "merge -s", "end --delete-branch", "decoy"]
WRAPPERS = ["bare", "subst", "backtick", "subshell", "group", "bash-c", "bash-c-arg", "bash-c-splice",
            "nested", "eval-split"]
HIDDEN = ("bash-c-arg", "bash-c-splice")
REPARSED = ("bash-c", "bash-c-arg", "bash-c-splice", "eval-split")
JOINERS = ["; ", " && ", " || ", " | ", "\n"]


def flag_text(spelling, value):
    return {"-R X": "-R " + value, "-RX": "-R" + value, "-R=X": "-R=" + value,
            "--repo X": "--repo " + value, "--repo=X": "--repo=" + value}[spelling]


class Inv:
    """One merge invocation: its text and gh's own reading of it."""

    def __init__(self, rng, spelling, position, ref, prefix, n):
        self.n = n
        self.spelling, self.position, self.ref_form, self.prefix = spelling, position, ref, prefix
        self.url_repo = rng.choice([P, O])
        self.flag_repo = rng.choice([P, O])
        self.hosted = rng.random() < 0.3
        self.extra = rng.choice(EXTRAS)
        self.ref = {"number": str(n), "branch": "feat-%d" % n,
                    "url": "https://github.com/%s/pull/%d" % (self.url_repo, n)}[ref]
        value = ("github.com/" if self.hosted else "") + self.flag_repo
        flag = "" if spelling == "none" else flag_text(spelling, value)
        if spelling == "none":
            position = self.position = "-"
        slots = {k: [] for k in ("root", "pr", "merge", "ref", "end")}
        if self.extra == "decoy":
            slots["root"].append("-R " + O)
        elif self.extra != "none":
            where, text = self.extra.split(" ", 1)
            slots[where].append(text)
        if flag:
            slots[position].append(flag)
        words = [prefix] + slots["root"] + ["pr"] + slots["pr"] + ["merge"] + slots["merge"] + \
                [self.ref] + slots["ref"] + slots["end"]
        self.text = " ".join(w for w in words if w)
        # gh's reading: a URL binds the target ahead of every override; else the
        # last repository flag (the decoy sits first at the root); else GH_REPO
        # (the prefix's, then the session's acme/other). xargs appends words
        # the hook cannot see: unknowable.
        flags = ([O] if self.extra == "decoy" else []) + ([self.flag_repo] if flag else [])
        self.flags = flags
        if prefix.startswith("xargs"):
            self.target = None
        elif ref == "url":
            self.target = self.url_repo
        elif flags:
            self.target = flags[-1]
        elif prefix.startswith("GH_REPO="):
            self.target = P
        else:
            self.target = O


OUTER = "https://github.com/%s/pull/99" % O


def wrap(inv, wrapper):
    t = inv.text
    if wrapper == "bash-c-arg":  # the PR passed in from a variable the hook never sees
        words = t.split(" ")
        words[words.index(inv.ref)] = '"$1"'
        return "bash -c '%s' _ \"$PR\"" % " ".join(words)
    if wrapper == "eval-split":  # eval'd: the merge words quoted apart from its
        # arguments, the protected name split by an empty quote (`prot''ected`)
        before, after = t.split(" %s" % inv.ref, 1)
        split = lambda x: x.replace("protected", "prot''ected")
        return "eval '%s' %s" % (split(before), split(inv.ref + after))
    if wrapper == "bash-c-splice":  # the PR spliced in between two quoted halves
        before, after = t.split(" %s" % inv.ref, 1)
        return "bash -c '%s '\"$PR\"'%s'" % (before, after)
    return {"bare": t, "subst": "out=$(%s)" % t, "backtick": "out=`%s`" % t,
            "subshell": "(%s)" % t, "group": "{ %s; }" % t, "bash-c": "bash -c '%s'" % t,
            # nested in another merge's quoted flag value: two merges, the outer
            # one a plain URL merge into acme/other
            "nested": 'gh pr merge -t "$(%s)" %s' % (t, OUTER)}[wrapper]


class Case:
    def __init__(self, invs, wrappers, joiner):
        self.invs, self.wrappers, self.joiner = invs, wrappers, joiner
        self.command = joiner.join(wrap(i, w) for i, w in zip(invs, wrappers))
        self.count = len(invs) + wrappers.count("nested")
        # a PR passed in from outside the text is unknowable to the hook: the
        # merge must be blocked whatever its words name
        self.hidden = any(w in HIDDEN for w in wrappers)
        # pre-PR r9: a merge in text a shell parses a second time (bash -c '...',
        # eval'd) is refused outright: blocked in every session, never resolved
        self.reparsed = any(w in REPARSED for w in wrappers)
        # nested in another merge's flag value whose value expands: the outer
        # merge is unreadable and blocks, so no allow is asserted there
        self.opaque = "nested" in wrappers and re.search(r"[$`*?\[]|\{[^{}]*,[^{}]*\}", self.command) is not None
        self.expands, self.exact = False, False

    def must_resolve(self):
        if self.count != 1:
            return False
        i, w = self.invs[0], self.wrappers[0]
        return (w in ("bare", "subst", "subshell", "group") and i.ref_form == "url"
                and i.target is not None and all(f == i.url_repo for f in i.flags))

    def may_resolve(self):
        i = self.invs[0]
        return (self.count == 1 and not self.hidden and i.ref_form == "url" and i.target is not None
                and all(f == i.url_repo for f in i.flags))


# The flag-value dimension (pre-PR r7): every flag gh's routing or the merge
# subcommand reads a value for, at the root, on `pr` and on `merge`, in every
# spelling, with its value a static literal or an expansion. bash may split an
# expansion into words that move every later one (`-t $TITLE`, TITLE holding a
# decoy URL and `--body`), so every expansion form makes the merge unreadable.
VALUE_FLAGS = [("-t", "--subject"), ("-b", "--body"), ("-F", "--body-file"), ("-A", "--author-email"),
               (None, "--match-head-commit"), ("-R", "--repo")]
DECOY = "'hello https://github.com/acme/protected/pull/8 --body'"
STATIC_VALUES = ["hello", "'two words'", '"two words"', DECOY, "--squash", "--"]
EXPANSIONS = ["$X", '"$X"', "${X}", '"${X}"', "$(echo x)", '"$(echo x)"', "`echo x`", "$((1))",
              "*", "x{a,b}", "~/x", "<(echo x)", "$'x'"]
LEVELS = ["root", "pr", "merge"]


class VInv:
    def __init__(self, n, ref_form, url_repo, flags):
        self.n, self.ref_form, self.url_repo, self.flags = n, ref_form, url_repo, flags
        self.ref = str(n) if ref_form == "number" else "https://github.com/%s/pull/%d" % (url_repo, n)
        # gh's reading: the URL binds; else the -R value; else the session's GH_REPO
        self.target = url_repo if ref_form == "url" else (flags[-1] if flags else O)


class VCase:
    """One merge with one value-taking flag: `expands` cases must be refused
    and blocked; static ones resolve exactly as gh reads them."""

    def __init__(self, rng, short, long_, spelling, level, value, ref_form, n):
        name = short if spelling in ("sep-short", "eq-short", "joined") else long_
        repo_value = None
        if name in ("-R", "--repo") and value == "repo":
            repo_value = rng.choice([P, O])
            value = rng.choice(["%s", "'%s'", '"%s"']) % repo_value
        text = {"sep-short": "%s %s", "sep-long": "%s %s", "eq-short": "%s=%s", "eq-long": "%s=%s",
                "joined": "%s%s"}[spelling] % (name, value)
        url_repo = rng.choice([P, O])
        self.invs = [VInv(n, ref_form, url_repo, [repo_value] if repo_value else [])]
        ref = self.invs[0].ref
        words = {"root": ["gh", text, "pr", "merge", ref], "pr": ["gh", "pr", text, "merge", ref],
                 "merge": ["gh", "pr", "merge", text, ref]}[level]
        self.command = " ".join(words)
        self.wrappers, self.count, self.hidden, self.opaque, self.reparsed = ["bare"], 1, False, False, False
        self.expands = value in EXPANSIONS
        self.exact = True
        if self.expands:
            self.invs[0].target = None  # unknowable: bash splits or rewrites the value

    must_resolve = Case.must_resolve
    may_resolve = Case.may_resolve


def value_cases():
    rng, out, n = random.Random(7967), [], 40
    for short, long_ in VALUE_FLAGS:
        spellings = (["sep-short", "eq-short", "joined"] if short else []) + ["sep-long", "eq-long"]
        values = (["repo"] if short == "-R" else STATIC_VALUES) + EXPANSIONS
        for spelling in spellings:
            for level in LEVELS:
                for value in values:
                    if value == "<(echo x)" and not spelling.startswith("sep"):
                        continue  # bash reads `-t<(` as a redirection: no such merge runs
                    for ref_form in ("url", "number"):
                        n += 1
                        out.append(VCase(rng, short, long_, spelling, level, value, ref_form, n))
    return out


def build():
    rng = random.Random(796)
    singles, n = [], 0
    for spelling in SPELLINGS:
        for position in (["-"] if spelling == "none" else POSITIONS):
            for ref in REFS:
                for prefix in PREFIXES:
                    n += 1
                    singles.append((spelling, position, ref, prefix, n))

    def inv(spec, k):
        s, p, r, x, seed = spec
        return Inv(random.Random(seed * 10 + k), s, p, r, x, 7 + k)

    cases = []
    for spec in singles:
        for w in WRAPPERS:
            cases.append(Case([inv(spec, 0)], [w], ""))
    for idx, spec in enumerate(singles):
        for j in JOINERS:
            # the r6 shape: a normal URL merge first, then the case's invocation
            first = Inv(random.Random(idx), "none", "-", "url", "gh", 7)
            cases.append(Case([first, inv(spec, 1)], ["bare", rng.choice(WRAPPERS)], j))
        other = singles[rng.randrange(len(singles))]
        cases.append(Case([inv(other, 0), inv(spec, 1), inv(singles[rng.randrange(len(singles))], 2)],
                          [rng.choice(WRAPPERS) for _ in range(3)], rng.choice(JOINERS)))
    return cases


def run(mode, payload):
    env = dict(os.environ)
    env.update({"PATH": FIX + "/bin:" + env.get("PATH", ""), "KPR_GATE2_REPOS": P, "GH_REPO": O})
    env.pop("GH_HOST", None)  # the wrapper unsets the legacy protected-set name
    args = ["bash", GATE] + ([mode] if mode else [])
    p = subprocess.run(args, input=payload, capture_output=True, text=True, env=env, timeout=60)
    return p.returncode, p.stdout


def check(case):
    payload = json.dumps({"tool_input": {"command": case.command}, "cwd": FIX + "/nogit"})
    fails = []
    rc, _ = run("--is-merge", payload)
    if rc != 0:
        fails.append("is-merge exit %d" % rc)
    rc, _ = run("--is-merge", "not-json " + case.command)
    if rc != 0:
        fails.append("is-merge (unparseable) exit %d" % rc)
    rc, out = run("--merge-target", payload)
    if rc == 0:
        i = case.invs[0]
        want = "host=github.com\nrepository=%s\nnumber=%d\nurl=%s\n" % (i.url_repo, i.n, i.ref)
        if not case.may_resolve():
            fails.append("merge-target resolved what it must refuse: %r" % out)
        elif out != want:
            fails.append("merge-target resolved the wrong target: %r" % out)
    elif rc != 4:
        fails.append("merge-target exit %d" % rc)
    elif case.must_resolve():
        fails.append("merge-target refused a self-contained URL: %r" % out.strip())
    if case.reparsed and rc != 4:
        fails.append("merge-target exit %d for a merge a shell parses again" % rc)
    rc, _ = run("", payload)
    # driver ruling 2026-10-16: a reparsed merge (bash -c '...', eval'd text) is a
    # mention outside a driver session: the pre-KPR-796 fallback, blocked when the
    # de-quoted text names the protected repo (the fixture's fallback, GH_REPO,
    # is unprotected), else allowed — whatever a run-time "$PR" or xargs would
    # pass it (outside the textual gate). A read invocation keeps gh's target.
    named = "protected" in re.sub(r"""['"\\]""", "", case.command)
    risky = any(i.target != O for i, w in zip(case.invs, case.wrappers) if w not in REPARSED) or (
        case.reparsed and named)
    if risky and rc != 2:
        fails.append("hook exit %d for a protected or unknowable target" % rc)
    if not risky and (case.exact or (not case.opaque and not named)) and rc != 0:
        fails.append("hook exit %d with no protected target" % rc)
    return fails


def main():
    shapes, values = build(), value_cases()
    total = len(shapes) + len(values)
    if FULL:
        cases = shapes + values
    else:
        rng = random.Random(int(os.environ.get("KPR_GATE2_MATRIX_SEED", "796")))
        cases = rng.sample(shapes, 300) + rng.sample(values, 150)
    # KPR_GATE2_MATRIX_PART=k/n runs the k-th of n interleaved slices (a full run in chunks)
    part = os.environ.get("KPR_GATE2_MATRIX_PART", "")
    if part:
        k, n_ = (int(x) for x in part.split("/"))
        cases = cases[k - 1::n_]
    jobs = int(os.environ.get("MATRIX_JOBS", os.cpu_count() or 4))
    with ThreadPoolExecutor(jobs) as ex:
        results = list(ex.map(check, cases))
    bad = [(c, f) for c, f in zip(cases, results) if f]
    for c, f in bad[:int(os.environ.get("KPR_GATE2_MATRIX_SHOW", "25"))]:
        print("FAIL [%s]: %s" % (c.command.replace("\n", "\\n"), "; ".join(f)))
    by = {}
    for _, f in bad:
        for x in f:
            k = x.split(":")[0]
            by[k] = by.get(k, 0) + 1
    print("gate2 matrix: %d of %d cases run (%s%s), %d failed%s" % (
        len(cases), total, "full" if FULL else "sample", (" part " + part) if part else "", len(bad),
        "".join("\n  %5d %s" % (v, k) for k, v in sorted(by.items()))))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
