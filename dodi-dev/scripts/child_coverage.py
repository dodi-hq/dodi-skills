#!/usr/bin/env python3
"""The shared child-coverage evaluation (KPR-800 § 8: KPR-797's merge-slot
coverage evaluation and its identity reads, moved here unchanged).

`epic-step.sh merge` (epic_step_gather.pre_merge) and `review-step.sh`'s
`coverage` and `transfer` ask the same questions through these functions,
so the coverage check is implemented once:

  - the epic, from the `--repo` worktree's own branch (epic_of_repo), and the
    ticket under it (ticket_under: `epic-tree.sh epic-of`);
  - the PR, bound to the audited repository and the epic branch by the merge
    gate's own question, then read with the PR reader (bind_pr);
  - origin's epic and child heads, fetched (origin_heads), the child head
    optionally read as cleanly absent (KPR-800 Adv 1: `pre-open` before the
    push; `merge` never asks it), and the PR's head bound to it (pr_head);
  - the ancestry test (contains) and the dirty rule (git_reads, through the
    caller's readers);
  - the receipt locator (`# Child PR Ready`'s `Coverage record:`) and the
    containment rule (locate, contained);
  - the receipt read once through the read gate, and child-review-gate.py
    check over those same bytes with a live current.json (read_receipt,
    gate_receipt, check), the mode chosen by epic_step.manual_check.

Every function takes its readers from the caller (<rd>: a module or object
carrying git, git_oid, git_test, script, kv, coherence_answer, comment_nodes,
run, run_bytes and gh_env), so a caller's runner, and its tests' patches of
those names, reach every read. <who> names the caller in every failure
(`epic-step: merge`, `review-step: coverage`). A failed read raises
git_reads.Exit(2), never an answer.

<merge_legacy> (KPR-800 pre-PR r3): `epic-step.sh merge` passes it, and only
it, to keep its answers byte-identical (spec § 8) where KPR-797's rule read a
failure as a fact: any non-zero `check` renews, a stat failure at the receipt
path is no receipt, and the gate's target-mismatch is relayed before the
audit answer is validated. The new consumers (`coverage`, `transfer`) tell a
refusal from a failed read at each of those reads (spec § 9): a failed read
is exit 2.
"""
import json
import os
import re
import stat
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import epic_step as es  # noqa: E402  (manual_check: the check mode)
import git_reads as gr  # noqa: E402
import lane_records as lr  # noqa: E402

Exit = gr.Exit
OID = gr.OID
PR_URL = re.compile(r"https://([^/\s]+)/([^/\s]+/[^/\s]+)/pull/([0-9]+)/?$")
EPIC_BRANCH = re.compile(r"epic/[A-Za-z][A-Za-z0-9]*-[0-9]+")
RECEIPT_MAX = 4 * 1024 * 1024
CHECK_OK = "child-review coverage current"
# tree-step.sh coherence --merge's reason vocabulary (gate_reasons).
GATE_REASONS = ("unarmed", "unclean", "target-mismatch")

# child-review-gate.py check's refusals (KPR-800 pre-PR r3). The helper exits 2
# both for a refusal of the record (check()'s require, over a record that
# read) and for its own failed read (an OSError, a decode error), printing
# `child-review gate: <message>` either way, so its exit status alone cannot
# tell them apart: a refusal is exactly one stderr line, no stdout, whose
# message is one of check()'s own (the helper is unchanged, spec § 6; the
# tests derive every message check() can raise from the helper's source and
# hold each to this list). Anything else is a failed read, never an answer.
# Slots: {id} a field name, {n} a count, {any} recorded text on the line,
# {literal} one of the three JSON literals reject_js_nonstandard names.
_SLOTS = {"{id}": r"[A-Za-z0-9_.]+", "{n}": r"[0-9]+", "{any}": r".*", "{literal}": r"(?:NaN|Infinity|-Infinity)"}
CHECK_REFUSALS = (
    # read(): the record is no JSON object, or holds a literal that is not JSON
    "expected JSON object", "{literal} is not JSON; a receipt carrying it is refused",
    # check()
    "unsupported review schema", "stale review identity; Frontier renewal required",
    "worktree is dirty or unknown", "child is not current with epic",
    "prior coherence publication or ruling is pending/unknown", "correctness is not approved",
    "invalid coherence record", "coherence does not permit action", "missing flags or unresolved Gate 1 flag",
    "invalid executor record", "manual operator-choice requires an unqualified Capable operator-choice record",
    "executor effort does not equal the operator-choice target effort", "qualified hard Frontier evidence required",
    "qualified Frontier receipt must carry no operator-choice record", "missing native executor provenance",
    "invalid verification record", "verification does not cover child HEAD",
    # identity()
    "incomplete review identity", "empty identity field", "invalid {id}", "invalid context hash",
    "child and epic refs must differ",
    # operator_choice()
    "missing operator-choice record", "operator-choice kind must be manual-lane-session",
    "operator-choice identity does not match the reviewed identity",
    "operator-choice executor must be grok@xhigh or opus@high",
    "missing operator direction or Frontier exhaustion evidence",
    # RETIRED_KEYS (KPR-552 A7): a record carrying the retired transport keys is refused
    "a receipt carries no reports or proposal (retired transport keys); renew the review through Frontier",
    # A record member of another type where check() asks set or dict membership (a
    # list as coherence.verdict or operator_choice.executor): Python's TypeError,
    # in both its spellings (3.14 wraps the older one).
    "unhashable type: '{id}'", "cannot use '{id}' as a set element (unhashable type: '{id}')",
    "cannot use '{id}' as a dict key (unhashable type: '{id}')",
)


def _skeleton(text):
    return re.compile("".join(_SLOTS.get(p, re.escape(p)) for p in re.split(r"(\{id\}|\{n\}|\{any\}|\{literal\})", text)))


_REFUSAL_RES = tuple(_skeleton(t) for t in CHECK_REFUSALS)

# --- the owning scripts' answers, framed whole (KPR-800 pre-PR r4) -----------------
# The new consumers read each owning script's answer in the exact form the
# script prints it: every line LF-terminated (each is a Python print), so an
# answer cut inside a line (`coherence-pendin`, no LF) is a failed read
# (exit 2), never a shorter value; then each by its own grammar below.
# `merge` (merge_legacy) keeps KPR-797's readers unchanged (spec § 8).


def tracker_answer(text, what):
    """epic-tree.sh epic-of|root-of's answer: exactly one tracker identifier
    and its LF (lane_records.tracker_line, the final LF required); else
    ValueError."""
    if not isinstance(text, str) or not text.endswith("\n"):
        raise ValueError("%s is not one LF-terminated line: %r" % (what, text[:200] if isinstance(text, str) else text))
    return lr.tracker_line(text, what)


# tree-step.sh coherence's lines in print order (its coherence()): the first
# word, with --merge its reason= lines then fact.audit, fact.pr and fact.base,
# then the six facts.
COHERENCE_FACTS = ("fact.repository", "fact.branch", "fact.label", "fact.unregistered", "fact.unresolved",
                   "fact.merged")
MERGE_FACTS = ("fact.audit", "fact.pr", "fact.base")


def coherence_form(text, url=None):
    """tree-step.sh coherence's answer (with --merge --pr <url> when <url>),
    framed whole: every line LF-terminated, the keys exactly the script's, in
    its order, each once; with --merge, fact.pr the asked URL and fact.base
    `-` or a branch name git can hold. The words and values are then
    epic_step_gather.coherence_answer's (and bind_pr's reason vocabulary).
    ValueError for anything else: a torn or reordered answer is a failed
    read, never an audit fact."""
    lines = text.split("\n") if isinstance(text, str) else []
    if len(lines) < 2 or lines[-1] != "":
        raise ValueError("the coherence answer is not LF-terminated lines: %r" % (text[:200] if isinstance(text, str) else text))
    rest = lines[1:-1]
    keys = COHERENCE_FACTS
    if url is not None:
        while rest and rest[0].startswith("reason="):
            rest = rest[1:]
        keys = MERGE_FACTS + COHERENCE_FACTS
    if len(rest) != len(keys) or any(not l.startswith(k + "=") for k, l in zip(keys, rest)):
        raise ValueError("the coherence answer's lines are not tree-step.sh's: %r" % text[:200])
    if url is not None:
        pr, base = rest[1][len("fact.pr="):], rest[2][len("fact.base="):]
        if pr != url or (base != "-" and not lr.is_ref_name("refs/heads/" + base, full=True)):
            raise ValueError("the coherence answer's fact.pr or fact.base does not read: %r" % text[:200])


def epic_of_repo(rd, repo, who, merge_legacy=False):
    """The `--repo` worktree's branch and its epic: an epic branch, else exit
    2 (the argument is no epic worktree). Pre-PR r4: git's whole answer, one
    LF-terminated line (`epic/kpr-77` cut from `epic/kpr-772` is a failed
    read, never another epic); <merge_legacy> (merge, widen) keeps KPR-797's
    read, its final LF optional."""
    if merge_legacy:
        rc, branch = rd.git(repo, "rev-parse", "--abbrev-ref", "HEAD")
    else:
        rc, whole = rd.git(repo, "rev-parse", "--abbrev-ref", "HEAD", whole=True)
        branch = whole[:-1] if whole.endswith("\n") else None
    if rc != 0 or branch is None or not EPIC_BRANCH.fullmatch(branch):
        raise Exit(2, "%s: --repo is not an epic worktree (its branch reads %r)" % (who, branch if branch is not None
                                                                                       else whole[:200]))
    return branch, branch.split("/", 1)[1].upper()


def ticket_under(rd, ticket, epic, who, merge_legacy=False):
    """`epic-tree.sh epic-of <ticket>` must name <epic>, else exit 1. Pre-PR
    r4: its answer whole (tracker_answer: the LF required); <merge_legacy>
    (merge, widen) keeps KPR-797's tracker_line, its final LF optional."""
    _, of = rd.script("epic-tree.sh", "epic-of", ticket)
    try:
        # pre-PR r20: exactly, never stripped or upper-cased
        of = lr.tracker_line(of, "the epic-of answer") if merge_legacy else tracker_answer(of, "the epic-of answer")
    except ValueError:
        raise Exit(2, "%s: an unreadable epic-tree.sh epic-of answer for %s: %r" % (who, ticket, of[:200]))
    if of != epic:
        raise Exit(1, "%s: %s is not under %s (epic-of: %s)" % (who, ticket, epic, of))


def bind_pr(rd, epic, branch, repo, url, number, who, merge_legacy=False):
    """The PR bound to the audited repository and the epic branch by the merge
    gate's own question (tree-step.sh coherence --merge --pr: host,
    owner/name and base): a PR of another repository is never read. Every
    later read of the PR names it by that audited URL, never a bare number
    GH_REPO could redirect. Answers (the audit's text, read once, and the
    PR's facts: head_ref, head_oid, base_ref, state); a PR into another
    branch is exit 1. Pre-PR r3: the audit answer is validated whole (its
    grammar, and its reasons by the gate's vocabulary, each once, present
    exactly when it is `refused`) before a target-mismatch is relayed as exit
    1, so a torn answer is a failed read; <merge_legacy> keeps KPR-797's order."""
    rc, audit = rd.script("tree-step.sh", "coherence", epic, "--repo", repo, "--merge", "--pr", url, ok=(0, 1))
    # Read once, each fact once (pre-PR r30), before its refusal is relayed:
    # a repeated fact is a failed read (exit 2), never a mismatch named by
    # either copy.
    if not merge_legacy:
        try:
            coherence_form(audit, url)  # pre-PR r4: the whole answer in the script's own lines and order
        except ValueError as e:
            raise Exit(2, "%s: an unreadable tree-step.sh coherence --merge answer: %s" % (who, e))
    armed = rd.kv(audit, "tree-step.sh coherence --merge answer", ("reason",))
    if not merge_legacy:
        first = rd.coherence_answer(audit, merge=True)[0]
        reasons = armed.get("reason", [])
        if any(r not in GATE_REASONS for r in reasons) or len(set(reasons)) != len(reasons) \
                or (first == "armed") != (not reasons):
            raise Exit(2, "%s: an unreadable tree-step.sh coherence --merge answer: %r" % (who, audit[:200]))
    if "target-mismatch" in armed.get("reason", []):
        raise Exit(1, "%s: %s is not a PR into %s of the audited repository %s"
                   % (who, url, branch, armed.get("fact.repository")))
    rd.coherence_answer(audit, merge=True)
    rc, out, err = rd.run_bytes(["gh", "pr", "view", url, "--json", "state,headRefName,headRefOid,baseRefName,number"],
                                cwd=repo, env=rd.gh_env())
    try:
        pr = lr.gate(out, "the gh answer") if rc == 0 else None  # the one read gate (pre-PR r17)
        head_ref, head_oid, base_ref, state = pr["headRefName"], pr["headRefOid"], pr["baseRefName"], pr["state"]
        assert str(pr["number"]) == number and state in ("OPEN", "CLOSED", "MERGED")
        assert isinstance(head_ref, str) and isinstance(base_ref, str)
        # Pre-PR r27: an empty or whitespace name is no branch; r28 (finding
        # 3): a name git cannot hold as refs/heads/<name> (`child.lock`) is none.
        lr.ref_name("refs/heads/" + head_ref, "the PR's head branch", full=True)
        if not merge_legacy:
            # KPR-800 pre-PR r4: the base by the same rule (an empty,
            # whitespace-tainted or git-invalid base is a failed read, never
            # exit 1 "another base"); merge keeps KPR-797's type check alone.
            lr.ref_name("refs/heads/" + base_ref, "the PR's base branch", full=True)
        assert isinstance(head_oid, str) and OID.fullmatch(head_oid)
    except (ValueError, KeyError, TypeError, AssertionError):
        sys.stderr.write(err)
        raise Exit(2, "%s: cannot read %s" % (who, url))
    if base_ref != branch:
        raise Exit(1, "%s: %s's base is %s, not %s" % (who, url, base_ref, branch))
    return audit, {"head_ref": head_ref, "head_oid": head_oid, "base_ref": base_ref, "state": state}


def origin_heads(rd, repo, branch, head_ref, who, child_absent_ok=False):
    """Origin's epic and child heads, each fetched, then read fully qualified
    (refs/remotes/origin/<ref>). <child_absent_ok> (KPR-800 Adv 1, a lane
    stage only): the child branch is first asked of origin by git's grammar
    (ls-remote --exit-code: exit 2 is "no such branch"), and a cleanly absent
    one answers None, never a failed fetch; a torn or garbled answer is a
    failed read."""
    present = True
    if child_absent_ok:
        rc, remote = rd.git(repo, "ls-remote", "--exit-code", "--heads", "origin", "refs/heads/%s" % head_ref, whole=True)
        try:
            refs = lr.ls_remote(remote, rc)
        except ValueError as e:
            raise Exit(2, "%s: an unreadable ls-remote answer for %s: %s" % (who, head_ref, e))
        present = any(x[1] == "refs/heads/%s" % head_ref for x in refs)
    for ref in (branch, head_ref) if present else (branch,):
        if rd.git(repo, "fetch", "--quiet", "origin", "+refs/heads/%s:refs/remotes/origin/%s" % (ref, ref))[0] != 0:
            raise Exit(2, "%s: cannot fetch origin's %s" % (who, ref))
    epic_head = rd.git_oid(repo, "origin's %s" % branch, "rev-parse", "--verify", "refs/remotes/origin/%s^{commit}" % branch)
    if not present:
        return epic_head, None
    branch_head = rd.git_oid(repo, "origin's %s" % head_ref, "rev-parse", "--verify",
                             "refs/remotes/origin/%s^{commit}" % head_ref)
    return epic_head, branch_head


def pr_head(head_oid, branch_head, head_ref, who):
    """The PR's head must be the audited child branch's pushed head (a fork PR
    sharing the branch name, or a lagging read, binds no identity): exit 2."""
    if branch_head != head_oid:
        raise Exit(2, "%s: the PR's head %s is not origin's %s (%s); no child identity binds"
                   % (who, head_oid, head_ref, branch_head))


def contains(rd, repo, head_ref, epic_head, child_head):
    """Whether <child_head> contains <epic_head> (the ancestry test)."""
    return rd.git_test(repo, "whether %s contains the epic head" % head_ref,
                       "merge-base", "--is-ancestor", epic_head, child_head)


def locate(rd, ticket, head_ref):
    """The receipt's locator: the newest `# Child PR Ready`'s `Coverage
    record:` first token, only when that record names <head_ref> as its child
    branch (and the token is no template placeholder); else None."""
    for n in reversed(lr.by_created(rd.comment_nodes(ticket))):
        if lr.is_species(n.get("body"), "# Child PR Ready"):
            v = (lr.field(n.get("body"), "Coverage record") or "").split()
            # The branch by the one id rule (pre-PR r19, the id sweep): as
            # written, never stripped; a malformed one is a failed read.
            same = lr.id_field(n.get("body"), "Child branch") == head_ref
            return v[0] if v and same and not v[0].startswith("<") else None
    return None


def contained(wt, locator, who=None, merge_legacy=False):
    """The containment rule: only a relative path that stays inside the child
    worktree <wt>, naming a file of at most 4 MiB, is a receipt path; anything
    else is none (None). Pre-PR r3: absence is the file system's clean answer
    only (no entry at the path, a path component no directory); any other
    stat failure is a failed read (exit 2), never "no receipt", except under
    <merge_legacy> (os.path.isfile's rule, KPR-797's, unchanged)."""
    if not locator or os.path.isabs(locator):
        return None
    root = os.path.realpath(wt)
    path = os.path.realpath(os.path.join(root, locator))
    if not path.startswith(root + os.sep):
        return None
    if merge_legacy:
        return path if os.path.isfile(path) and os.path.getsize(path) <= RECEIPT_MAX else None
    try:
        st = os.stat(path)
    except (FileNotFoundError, NotADirectoryError):
        return None
    except OSError as e:
        raise Exit(2, "%s: the receipt path %s cannot be read (%s)" % (who, path, e))
    return path if stat.S_ISREG(st.st_mode) and st.st_size <= RECEIPT_MAX else None


def read_receipt(path, who):
    """The receipt's bytes, read once: an I/O error is a failed read (exit 2),
    never a renewal."""
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError as e:
        raise Exit(2, "%s: the receipt %s cannot be read (%s)" % (who, path, e))


def gate_receipt(raw):
    """The receipt's bytes through the one read gate (pre-PR r17): its
    document, or ValueError (the receipt does not read: the receipt's
    failure, never a check over the ungated file)."""
    return lr.gate(raw, "the receipt")


def current_of(identity):
    """The current.json check reads: <identity> beside the live-state members,
    supplied as satisfied (the caller's earlier steps established them)."""
    return {"identity": identity, "clean_worktree": True, "current_with_epic": True, "canon_ready": True}


def identity_of(repository, child_ref, child_head, epic_ref, epic_head, context):
    """The live identity, in the receipt's own field names (the short child
    and epic refs, as `merge` writes them)."""
    return {"repo": repository, "child_ref": child_ref, "child_head": child_head, "epic_ref": epic_ref,
            "epic_head": epic_head, "context_sha256": context}


def check_refusal(rc, out, err):
    """Whether child-review-gate.py check's answer (<rc>, <out>, <err>) is its
    refusal of the record: exit 2, no stdout, and exactly one stderr line
    `child-review gate: <message>` naming one of check()'s own messages."""
    prefix = "child-review gate: "
    if rc != 2 or out != "" or not err.startswith(prefix) or not err.endswith("\n") or "\n" in err[:-1]:
        return False
    return any(r.fullmatch(err[len(prefix):-1]) for r in _REFUSAL_RES)


def check(rd, raw, identity, manual, who, merge_legacy=False):
    """child-review-gate.py check, once, over <raw> (the gated bytes: a copy,
    never the file again) against current_of(<identity>), with
    --manual-operator-choice exactly when <manual>. Answers (passed, the
    refusal's last stderr line); an exit-0 answer outside its grammar is a
    failed read. Pre-PR r3: a non-zero answer is a refusal only by the
    helper's own refusal (check_refusal); any other (its OSError, a decode
    error, a crash, a signal) is a failed read (exit 2), never "not approved".
    <merge_legacy>: KPR-797's rule, unchanged: any non-zero answer refuses."""
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as t:
        json.dump(current_of(identity), t)
    with tempfile.NamedTemporaryFile("wb", suffix=".json", delete=False) as g:
        g.write(raw)  # the gated bytes, the ones the check reads
    flag = ["--manual-operator-choice"] if manual else []
    try:
        rc, out, err = rd.run([sys.executable, os.path.join(HERE, "child-review-gate.py"), "check", g.name, t.name] + flag)
    finally:
        os.unlink(t.name)
        os.unlink(g.name)
    why = (err.strip().splitlines() or ["failed"])[-1]
    if merge_legacy:
        if rc == 0 and out.strip() != CHECK_OK:
            raise Exit(2, "%s: an unreadable child-review-gate.py check answer: %r" % (who, out.strip()[:200]))
        return rc == 0, why
    if rc == 0:
        if out != CHECK_OK + "\n":
            raise Exit(2, "%s: an unreadable child-review-gate.py check answer: %r" % (who, out[:200]))
        return True, why
    if not check_refusal(rc, out, err):
        sys.stderr.write(err)
        raise Exit(2, "%s: child-review-gate.py check failed (exit %d), not a refusal of the receipt" % (who, rc))
    return False, why


def manual_check(rec, manual):
    """The check mode (epic_step.manual_check, KPR-797 § 8 Manual receipts)."""
    return es.manual_check(rec, manual)



def _helper():
    """child-review-gate.py, loaded by path (its name holds a hyphen) for its
    own identity rule; never a second copy of it."""
    import importlib.util
    spec = importlib.util.spec_from_file_location("child_review_gate", os.path.join(HERE, "child-review-gate.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def complete_identity(rec):
    """The receipt's `identity`, when it is complete by the helper's own
    identity rule (child-review-gate.py identity()); else None."""
    helper = _helper()  # pre-PR r3: a helper that does not load is a failed read, never an incomplete identity
    try:
        return dict(helper.identity(rec.get("identity") if isinstance(rec, dict) else None))
    except ValueError:  # the identity rule's own refusal (require)
        return None


def receipt_facts(rd, path, live, manual, who):
    """KPR-800 § 1's receipt rows' facts (and § 3's admission), from the one
    gated copy: `receipt` absent (no path), unreadable (the read gate refuses
    it) or read; then the live check (`check`: at <live>, which is None when
    the caller has no live identity to ask, as at transfer) and the
    self-check (`self_check`: the same check, same mode, over the same bytes,
    asked only when the live one fails, at the receipt's own identity), the
    receipt's identity when complete by the helper's rule (`receipt_identity`)
    and its recorded verdict fields (`verdict`, read only to name a route).
    The self-check is never a second predicate: it is child-review-gate.py
    check, asked a second question. An I/O error is a failed read (exit 2)."""
    if path is None:
        return {"receipt": "absent"}
    raw = read_receipt(path, who)
    try:
        rec = gate_receipt(raw)
    except ValueError as e:
        return {"receipt": "unreadable", "why": str(e)}
    mode = manual_check(rec, manual)
    f = {"receipt": "read", "manual_mode": mode, "receipt_identity": complete_identity(rec),
         "verdict": {"correctness": rec.get("correctness") if isinstance(rec, dict) else None,
                     "coherence": rec.get("coherence") if isinstance(rec, dict) else None},
         "executor": rec.get("executor") if isinstance(rec, dict) else None, "record": rec}
    if live is not None:
        f["check"], f["check_why"] = check(rd, raw, live, mode, who)
        if f["check"]:
            return f
    r = f["receipt_identity"]
    if r is None:
        f["self_check"], f["self_check_why"] = False, "incomplete review identity"
    else:
        f["self_check"], f["self_check_why"] = check(rd, raw, r, mode, who)
    return f
