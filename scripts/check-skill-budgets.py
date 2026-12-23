#!/usr/bin/env python3
"""SKILL.md token-budget check and ratchet (KPR-791, spec section 5).

Counting rule: estimated tokens = ceil(words * 1.33), where words are the
whitespace-separated tokens of the whole SKILL.md (frontmatter included). The
rule is fixed so that every runtime and CI host computes the same number with
no tokenizer dependency. The budgets file records the rule and the commit the
budgets were measured at.

The budgets file (`skill-budgets.json`) holds `counting_rule`,
`baseline_commit`, `router_ceiling`, `routers` and `budgets` (skill name ->
estimated tokens). The check fails when:

  - the file does not carry the canonical counting rule and a baseline commit;
  - a SKILL.md has no budget, a budget names no SKILL.md, or a SKILL.md is over
    its budget;
  - a router's budget is above the router ceiling;
  - the file raises any number against the comparison base. There is no
    exception path: a skill that needs room moves content into a reference
    file. Lowering a number, adding an entry for a new skill, and removing an
    entry all pass.

The ratchet compares against a SET of bases; the file must not raise a number
against any of them:

  (a) the highest `dodi-dev-v*` tag reachable from HEAD (not the highest tag
      in the repo, so an unsynced branch is not failed by another epic's tag);
      no reachable tag fails the check, so a CI checkout must fetch tags (a
      failed tag listing is reported as its own git failure);
  (b) every ref given with the repeatable `--base-ref REF` and every entry of
      the comma-separated env var KPR_BUDGET_BASE_REF; a ref that does not
      resolve fails closed;
  (c) automatically, `git merge-base HEAD R` for each ref R that exists locally
      among `origin/main` and `origin/epic/*` (no network). No matching ref, or
      merge-base exiting 1 with no output in a complete clone (unrelated
      history), contributes nothing; any other git error, a merge-base that
      prints nothing, exit 1 in a shallow repository, or git not starting is a
      failure, never a silently dropped base. A child lane thus
      compares against its epic branch at the fork point, and once the file is
      merged into an integration branch a later change cannot raise a number
      even while the latest tag predates the file.

At each base the file is schema-validated and the no-raise rule applied; a read
failure fails closed. A base whose tree (`git ls-tree`) lacks the file
contributes nothing; the file passes as new only when it is absent at every
base. Pre-merge re-measurement inside a branch stays allowed: its own commits
are never a base. `--base-file <path>` compares against one file instead (the
git bases are not consulted); `--no-base` skips the ratchet.

Usage: check-skill-budgets.py <skills-root> <budgets-file>
           [--base-ref REF]... | --base-file <path> | --no-base
Every git failure while building the base set is one `skill budgets:` line naming
the command and exit status; all are listed and every discovered base is still
compared. Any other git failure, a malformed base, or non-integer / non-positive / bool
budgets in either document fails closed.
Exit 0 when clean; 1 listing every problem.
"""
import json
import math
import os
import shlex
import subprocess
import sys
from pathlib import Path

COUNTING_RULE = "estimated tokens = ceil(words * 1.33); words = whitespace-separated tokens of the whole SKILL.md"
TAG_GLOB = "dodi-dev-v*"


def estimate(text):
    """ceil(words * 1.33), in integer arithmetic so every host agrees."""
    return -(-len(text.split()) * 133 // 100)


def git(cwd, *args):
    """Run git; a git that cannot be started is an ordinary failed result (status 127), not a traceback."""
    try:
        return subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, text=True)
    except OSError as exc:
        return subprocess.CompletedProcess(["git", *args], 127, "", f"cannot run git: {exc}")


def discovery_failure(d, args, cp, why=None):
    """One `skill budgets:` line: the rerunnable command, its status, git's message (one line), the consequence."""
    cmd = shlex.join(["git", "-C", str(d), *args])
    said = " ".join(cp.stderr.split())
    detail = why or f"exited with status {cp.returncode}"
    return (f"`{cmd}` {detail}" + (f": {said}" if said else "") +
            "; the ratchet could not build its comparison-base set")


# Distinct from anything json.loads can return, so base data can never be mistaken for "no base".
ABSENT = object()


def load_at_ref(d, budgets_file, ref):
    """(base_json | ABSENT | None, error_or_None) for the budgets file at `ref`."""
    prefix = git(d, "rev-parse", "--show-prefix")
    if prefix.returncode != 0:
        return None, f"{d} is not inside a git checkout; the ratchet cannot read {ref}"
    path = prefix.stdout.strip() + Path(budgets_file).name
    if git(d, "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}").returncode != 0:
        return None, f"base ref `{ref}` is not present in this checkout"
    tree = git(d, "ls-tree", "--name-only", ref, "--", Path(budgets_file).name)  # cwd is d
    if tree.returncode != 0:
        return None, f"cannot list the tree at `{ref}`: {tree.stderr.strip()}"
    if not tree.stdout.strip():
        return ABSENT, None  # the tree demonstrably lacks the file: nothing to compare
    shown = git(d, "show", f"{ref}:{path}")
    if shown.returncode != 0:
        return None, f"cannot read {path} at `{ref}`: {shown.stderr.strip()}"
    try:
        return json.loads(shown.stdout), None
    except ValueError as exc:
        return None, f"the budgets file at `{ref}` is not valid JSON: {exc}"


def resolve_bases(d, explicit):
    """(bases, failures): the comparison-base set, deduplicated by commit, and every discovery failure.

    A git error never shrinks the set silently: a base leaves it only by deduplication or a defined
    absent outcome (no matching refs; merge-base exit 1 with no output in a complete clone)."""
    bases, failures = [], []
    targs = ("tag", "-l", TAG_GLOB, "--merged", "HEAD", "--sort=-v:refname")
    tags = git(d, *targs)
    if tags.returncode != 0:
        failures.append(discovery_failure(d, targs, tags))
    elif not tags.stdout.split():
        failures.append(f"no `{TAG_GLOB}` tag is reachable from HEAD in this checkout, so the ratchet has no "
                        "base to compare against (fetch tags, or pass --base-ref)")
    else:
        name = tags.stdout.split()[0]
        bases.append((f"latest tag {name}", name))
    env = [x.strip() for x in os.environ.get("KPR_BUDGET_BASE_REF", "").split(",") if x.strip()]
    for ref in list(explicit) + env:
        bases.append((f"base ref {ref}", ref))
    rargs = ("for-each-ref", "--format=%(refname)", "refs/remotes/origin/main", "refs/remotes/origin/epic/")
    refs = git(d, *rargs)
    if refs.returncode != 0:
        failures.append(discovery_failure(d, rargs, refs))
    for r in sorted(refs.stdout.split()) if refs.returncode == 0 else []:
        margs = ("merge-base", "HEAD", r)
        mb = git(d, *margs)
        if mb.returncode == 0 and mb.stdout.strip():
            bases.append((f"merge-base with {r[len('refs/remotes/'):]}", mb.stdout.strip()))
        elif mb.returncode == 0:
            failures.append(discovery_failure(d, margs, mb, "exited 0 with no output"))
        elif mb.returncode == 1 and not mb.stdout.strip():
            sargs = ("rev-parse", "--is-shallow-repository")
            sp = git(d, *sargs)
            if sp.returncode != 0:
                failures.append(discovery_failure(d, sargs, sp))
            elif sp.stdout.strip() == "true":
                failures.append(discovery_failure(
                    d, margs, mb, "exited with status 1 in a shallow repository (truncated history cannot "
                    "prove there is no fork point)"))
            elif sp.stdout.strip() != "false":
                failures.append(discovery_failure(d, sargs, sp, f"exited 0 with unexpected output {sp.stdout.strip()!r}"))
            # else: a complete clone with unrelated history: absent
        else:
            failures.append(discovery_failure(d, margs, mb))
    seen, out = set(), []
    for label, ref in bases:
        largs = ("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}")
        ident = git(d, *largs)
        sha = ident.stdout.strip()
        if ident.returncode == 1 and not sha:
            failures.append(f"base ref `{ref}` is not present in this checkout "
                            f"(`{shlex.join(['git', '-C', str(d), *largs])}` exited with status 1)")
        elif ident.returncode != 0:
            failures.append(discovery_failure(d, largs, ident))
        elif not sha:
            failures.append(discovery_failure(d, largs, ident, "exited 0 with no output"))
        elif sha not in seen:
            seen.add(sha)
            out.append((label, ref))
    return out, failures


def good_int(v):
    """A finite positive integer; bool, float (incl. NaN/inf) and null are not."""
    return isinstance(v, int) and not isinstance(v, bool) and v > 0


def schema_problems(doc, label):
    """Shape of a budgets document: dict, positive-int ceiling, dict of positive-int budgets, list of routers."""
    if not isinstance(doc, dict):
        return [f"{label}: the budgets document must be a JSON object"]
    out = []
    if not good_int(doc.get("router_ceiling")):
        out.append(f"{label}: `router_ceiling` must be a positive integer")
    b = doc.get("budgets")
    if not isinstance(b, dict):
        out.append(f"{label}: `budgets` must be an object of skill name -> positive integer")
    else:
        for k, v in sorted(b.items()):
            if not good_int(v):
                out.append(f"{label}: budget for `{k}` must be a positive integer, got {v!r}")
    r = doc.get("routers")
    if not isinstance(r, list) or not all(isinstance(x, str) for x in r):
        out.append(f"{label}: `routers` must be a list of skill names")
    return out


def ratchet(cur, base):
    """Both documents are schema-valid here (checked by the caller); compare."""
    problems = []
    if cur["router_ceiling"] > base["router_ceiling"]:
        problems.append(f"router_ceiling was raised from {base['router_ceiling']} to {cur['router_ceiling']}; "
                        "budgets ratchet down only")
    old = base["budgets"]
    for skill, new in sorted(cur["budgets"].items()):
        if skill in old and new > old[skill]:
            problems.append(f"budget for `{skill}` was raised from {old[skill]} to {new}; budgets ratchet down "
                            "only, with no exception: move content into a reference file instead")
    return problems


def check(root, budgets_file, base_mode, base_arg):
    problems = []
    try:
        cur = json.loads(Path(budgets_file).read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return [f"{budgets_file}: cannot read the budgets file: {exc}"]
    schema = schema_problems(cur, str(budgets_file))
    if schema:
        return schema
    if cur.get("counting_rule") != COUNTING_RULE:
        problems.append(f"{budgets_file}: `counting_rule` must be exactly: {COUNTING_RULE}")
    commit = cur.get("baseline_commit", "")
    if not (isinstance(commit, str) and 7 <= len(commit) <= 40 and all(c in "0123456789abcdef" for c in commit)):
        problems.append(f"{budgets_file}: `baseline_commit` must be the commit the budgets were measured at")
    ceiling = cur["router_ceiling"]
    budgets = cur.get("budgets", {})
    routers = cur.get("routers", [])
    skills = {p.parent.name: p for p in sorted(Path(root).glob("*/SKILL.md"))}
    for name, path in skills.items():
        if name not in budgets:
            problems.append(f"{name}/SKILL.md has no budget in {Path(budgets_file).name}")
            continue
        used = estimate(path.read_text(encoding="utf-8"))
        if used > budgets[name]:
            problems.append(f"{name}/SKILL.md is {used} estimated tokens, over its budget of {budgets[name]}; "
                            "move content into a reference file (a budget never goes up)")
    for name in sorted(set(budgets) - set(skills)):
        problems.append(f"budget names `{name}`, which has no SKILL.md under {root}")
    for name in routers:
        if name not in skills:
            problems.append(f"router `{name}` has no SKILL.md under {root}")
    # The ceiling binds every SKILL.md: one over it must become a router (move content out), so no
    # budget, router or not, may exceed it.
    for name in sorted(skills):
        if budgets.get(name, 0) > ceiling:
            kind = "router" if name in routers else "skill"
            problems.append(f"{kind} `{name}` has a budget of {budgets[name]}, above the router ceiling of {ceiling}: "
                            "move content into a reference file or make it a router within the ceiling")
    if base_mode == "none":
        return problems
    if base_mode == "file":
        try:
            base = json.loads(Path(base_arg).read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            return problems + [f"cannot read the base budgets file {base_arg}: {exc}"]
        base_schema = schema_problems(base, "the comparison base")
        return problems + (base_schema or ratchet(cur, base))
    d = Path(budgets_file).resolve().parent
    bases, failures = resolve_bases(d, base_arg)
    problems += failures  # every discovery failure is reported; every base that was found is still compared
    for label, ref in bases:
        base, err = load_at_ref(d, budgets_file, ref)
        if err:
            problems.append(err)
        elif base is ABSENT:
            continue
        else:
            base_schema = schema_problems(base, f"the comparison base ({label})")
            if base_schema:
                problems += base_schema  # a malformed base fails closed
            else:
                problems += [f"{x} (against the {label})" for x in ratchet(cur, base)]
    return problems


def main(argv):
    args = argv[1:]
    mode, base_arg = "git", []
    pos = []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--no-base":
            mode = "none"
        elif a == "--base-ref" and i + 1 < len(args):
            mode, i = "git", i + 1
            base_arg = (base_arg if isinstance(base_arg, list) else []) + [args[i]]
        elif a == "--base-file" and i + 1 < len(args):
            mode, base_arg, i = "file", args[i + 1], i + 1
        elif a.startswith("--"):
            print(__doc__, file=sys.stderr)
            return 2
        else:
            pos.append(a)
        i += 1
    if len(pos) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    problems = check(pos[0], pos[1], mode, base_arg)
    for p in problems:
        print(f"skill budgets: {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
