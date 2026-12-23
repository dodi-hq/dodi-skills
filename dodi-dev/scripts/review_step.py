#!/usr/bin/env python3
"""review-step.sh's pure answers (KPR-800 §§ 1-4): each a function of facts,
tested without git; review_step_gather.py reads the facts and calls them.

  coverage_of   § 1: pre-open and child-PR freshness, rows V0-V14, first match.
  context_of    § 2: the snapshot's epic and, for a sub-epic child, its root
                canon (D83), before the helper hashes it.
  transfer_of   § 3: the post-merge transfer proof, rows T1-T9, first match.
  executor      § 4: a round's evidence lines from its dispatch's own evidence
                (the routed stderr line bound to --request, or a native pin).

Exit codes follow KPR-797: 0 an answer, 1 a refusal about the target (the
wrong ticket, branch, PR or receipt for this ask), 2 a failed read or a usage
error, never an answer. A fact the deciding row needs that is missing, or of
another type, is a failed read (exit 2): the gather reads lazily, so a fact
past the answering row may be absent, never one the answer turns on.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lane_records as lr  # noqa: E402

STAGES = ("pre-open", "child-pr")
OID = re.compile(r"[0-9a-f]{40}")
SHA256 = re.compile(r"[0-9a-f]{64}")
EPIC_BRANCH = re.compile(r"epic/[A-Za-z][A-Za-z0-9]*-[0-9]+")
# The receipt identity's fields, in the helper's own order of report.
IDENTITY = ("repo", "child_ref", "child_head", "epic_ref", "epic_head", "context_sha256")
TARGET = ("repo", "child_ref", "epic_ref")  # V10: another target, never a renewal
COHERENCE_PASSING = ("ALIGNED", "MINOR_DRIFT", "LEGITIMATE_DIVERGENCE")  # child-review-gate.py check's set
RELATIONS = ("equal", "behind", "absent", "diverged")  # origin's child head O against local HEAD L
REPOSITORY = re.compile(r"[^/\s]+/[^/\s]+")  # tree-step.sh coherence's fact.repository (owner/name)
PR_STATES = ("OPEN", "CLOSED", "MERGED")  # the PR reader's state vocabulary (child_coverage.bind_pr)
# The verdict fact's members: the receipt's own recorded correctness and
# coherence, verbatim (child_coverage.receipt_facts), each any JSON value (null
# when the receipt lacks it); the fact itself is exactly this object.
VERDICT_KEYS = ("correctness", "coherence")


class Answer(Exception):
    """A row's answer: <code> (0, 1, 2) and its lines (stdout at 0, stderr otherwise)."""

    def __init__(self, code, lines):
        super().__init__(code)
        self.code, self.lines = code, list(lines)


class Need(Exception):
    """A fact the deciding row needs that the gather has not read yet: the
    gather reads it and asks again (lazy reads, KPR-797's select pattern);
    over stdin facts (the pure CLI) it is a failed read (exit 2)."""


def refuse(code, msg):
    raise Answer(code, [msg])


def need(f, key, kind, what=None):
    """<f>[<key>], of <kind> (a type, a tuple of words, or a compiled pattern):
    absent, Need(<key>); of another kind, a failed read (exit 2)."""
    if isinstance(f, dict) and key not in f:
        raise Need(key)
    v = f.get(key) if isinstance(f, dict) else None
    ok = (isinstance(kind, tuple) and isinstance(v, str) and v in kind) \
        or (isinstance(kind, type) and type(v) is kind) \
        or (hasattr(kind, "fullmatch") and isinstance(v, str) and bool(kind.fullmatch(v)))
    if not ok:
        refuse(2, "review-step: coverage: the fact %s does not read: %r" % (what or key, v))
    return v


def need_verdict(f):
    """V11's fact (pre-PR r4): present, and exactly receipt_facts' object
    {correctness, coherence}; absent or of another shape is a failed read
    (exit 2), never a route named over partial input."""
    v = need(f, "verdict", dict)
    if sorted(v) != sorted(VERDICT_KEYS):
        refuse(2, "review-step: coverage: the fact verdict does not read: %r" % (v,))
    return v


def need_ref(d, key, what):
    """A branch name fact (<d>[<key>]): a name git can hold as refs/heads/<name>
    (lane_records.is_ref_name, the PR reader's rule), else a failed read."""
    v = need(d, key, str, what)
    if not lr.is_ref_name("refs/heads/" + v, full=True):
        refuse(2, "review-step: coverage: the fact %s does not read: %r" % (what, v))
    return v


def need_identity(f):
    """V10's fact (pre-PR r4): None (no complete identity), or an identity
    complete by the helper's own rule (child_coverage.complete_identity,
    child-review-gate.py identity()), exactly as the gather reads it; a
    partial or malformed one is a failed read (exit 2), never a target or a
    changed field."""
    if "receipt_identity" not in f:
        raise Need("receipt_identity")
    r = f["receipt_identity"]
    if r is None:
        return None
    import child_coverage as cov
    if not isinstance(r, dict) or not all(isinstance(v, str) for v in r.values()) \
            or cov.complete_identity({"identity": r}) != r:
        refuse(2, "review-step: coverage: the fact receipt_identity does not read: %r" % (r,))
    return r


def unapproved_reason(verdict):
    """V11: the receipt's own recorded verdict, read only to name the route
    (check alone decides approval): correctness, then coherence, then flags;
    None when the record approves."""
    if not isinstance(verdict, dict):
        return "correctness"
    if verdict.get("correctness") != "Approved":
        return "correctness"
    coh = verdict.get("coherence")
    if not isinstance(coh, dict) or coh.get("verdict") not in COHERENCE_PASSING:
        return "coherence"
    if coh.get("flags") != []:
        return "flags"
    return None


def changed_fields(r, live):
    """The identity fields of <r> (complete by the helper's rule, else None)
    that differ from <live>, in IDENTITY order."""
    if r is None:
        return []
    return [k for k in IDENTITY if r.get(k) != live.get(k)]


def coverage_of(f, lazy=False):
    """§ 1's paths, first match, over the gathered facts <f>. Answers the
    key=value lines (exit 0) or raises Answer(1|2); a fact the deciding row
    needs and <f> lacks raises Need under <lazy> (the gather's), else exit 2."""
    try:
        return _coverage(f)
    except Answer as a:
        if a.code == 0:
            return a.lines
        raise
    except Need as n:
        if lazy:
            raise
        raise Answer(2, ["review-step: coverage: the fact %s is missing" % n.args[0]])


def _coverage(f):
    if not isinstance(f, dict):
        refuse(2, "review-step: coverage: the facts are not an object")
    stage = need(f, "stage", STAGES)
    ticket = need(f, "ticket", lr.TRACKER_ID)
    epic = need(f, "epic", lr.TRACKER_ID)
    pr = f.get("pr")
    # V0: the stage refusals (--pr presence).
    if stage == "pre-open" and pr is not None:
        refuse(2, "review-step: coverage: --pr is the child-pr stage's; pre-open has no PR")
    if stage == "child-pr" and not isinstance(pr, dict):
        refuse(2, "review-step: coverage: the child-pr stage needs --pr")
    # V1: the target.
    if not need(f, "under_epic", bool):
        refuse(1, "review-step: coverage: %s is not under %s" % (ticket, epic))
    if "child_ref" not in f:
        raise Need("child_ref")
    child_ref = f.get("child_ref")
    if child_ref is None:
        refuse(1, "review-step: coverage: the child worktree has no branch (a detached HEAD)")
    child_ref = need(f, "child_ref", str)
    if not lr.is_ref_name("refs/heads/" + child_ref, full=True):
        refuse(2, "review-step: coverage: the child branch does not read: %r" % child_ref)
    if not need(f, "worktree_listed", bool):
        refuse(1, "review-step: coverage: --worktree is not the worktree --repo lists on %s" % child_ref)
    if not need(f, "carries_ticket", bool):
        refuse(1, "review-step: coverage: the branch %s does not carry %s" % (child_ref, ticket))
    # The epic branch as the --repo worktree reads it (merge's short name).
    epic_ref = need(f, "epic_ref", EPIC_BRANCH)
    if epic_ref.split("/", 1)[1].upper() != epic:
        refuse(2, "review-step: coverage: the epic branch %s is not %s's" % (epic_ref, epic))
    if stage == "child-pr":
        if "base_ref" not in pr:
            raise Need("pr")
        # Pre-PR r4: each PR fact in the PR reader's own form (a branch name git
        # can hold, a state of its vocabulary) before it is compared: an
        # empty or malformed one is a failed read, never another base.
        got_pr = {"base_ref": need_ref(pr, "base_ref", "pr.base_ref"), "head_ref": need_ref(pr, "head_ref", "pr.head_ref"),
                  "state": need(pr, "state", PR_STATES, "pr.state")}
        for k, want in (("base_ref", epic_ref), ("head_ref", child_ref), ("state", "OPEN")):
            got = got_pr[k]
            if got != want:
                refuse(1, "review-step: coverage: the PR's %s is %s, not %s" % (k.replace("_", " "), got, want))
    # V2: the coherence audit and the coherence-pending barrier (Operator
    # Ruling ac374b27): the lane's check of it, beside the shared evaluation.
    holds = []
    if not need(f, "audit_clean", bool):
        holds.append("audit")
    if need(f, "pending_epic", bool):
        holds.append("epic-pending")
    if holds:
        raise Answer(0, ["answer=hold", "stage=%s" % stage, "fact.hold=%s" % ",".join(holds)])
    # A sub-epic child's root (None: no root is read, the epic is no sub-epic).
    if "pending_root" not in f:
        raise Need("pending_root")
    if f["pending_root"] is not None and need(f, "pending_root", bool):
        holds.append("root-pending")
    if holds:
        raise Answer(0, ["answer=hold", "stage=%s" % stage, "fact.hold=%s" % ",".join(holds)])
    # V3-V4: origin's child head O against local HEAD L.
    local = need(f, "local", OID)
    rel = need(f, "origin_relation", RELATIONS)
    if rel in ("absent", "behind"):
        raise Answer(0, ["answer=push", "stage=%s" % stage, "fact.local=%s" % local,
                         "fact.origin=%s" % ("-" if rel == "absent" else need(f, "origin", OID))])
    if rel == "diverged":
        refuse(1, "review-step: coverage: diverged: origin's %s is not an ancestor of the local HEAD %s"
               % (child_ref, local))
    if need(f, "origin", OID) != local:
        refuse(2, "review-step: coverage: origin's head reads equal but differs from the local HEAD")
    # V5: the PR's head is origin's (a lagging read binds no identity).
    if stage == "child-pr" and need(pr, "head_oid", OID, "pr.head_oid") != local:
        refuse(2, "review-step: coverage: the PR's head %s is not origin's %s (%s); no child identity binds"
               % (pr["head_oid"], child_ref, local))
    # V6-V8.
    if need(f, "dirty", bool):
        raise Answer(0, ["answer=dirty", "stage=%s" % stage])
    epic_head = need(f, "epic_head", OID)
    if not need(f, "epic_contained", bool):
        raise Answer(0, ["answer=sync", "stage=%s" % stage, "fact.epic-head=%s" % epic_head])
    if "context" not in f:
        raise Need("context")
    context = f.get("context")
    if context is None:
        raise Answer(0, ["answer=context", "stage=%s" % stage])
    context = need(f, "context", SHA256)
    live = {"repo": need(f, "repository", REPOSITORY), "child_ref": child_ref, "child_head": local, "epic_ref": epic_ref,
            "epic_head": epic_head, "context_sha256": context}
    head = ["stage=%s" % stage, "fact.child-head=%s" % local, "fact.epic-head=%s" % epic_head]
    # V9: no receipt, or one that does not read.
    receipt = need(f, "receipt", ("absent", "unreadable", "read"))
    # Pre-PR r4: --receipt as the gather passes it (a non-empty path), never a
    # silent `-` over partial input.
    source = need(f, "receipt_path", str)
    if not source:
        refuse(2, "review-step: coverage: the fact receipt_path does not read: ''")
    if receipt != "read":
        raise Answer(0, ["answer=renew", "renewal=full", "ci=rerun"] + head
                     + ["fact.receipt=%s" % ("-" if receipt == "absent" else source), "fact.changed=none"]
                     + ([] if receipt == "absent" else ["fact.check=the receipt does not read"]))
    # V10: a complete identity naming another target.
    r = need_identity(f)
    other = [k for k in TARGET if r is not None and r.get(k) != live[k]]
    if other:
        refuse(1, "review-step: coverage: the receipt %s names another target (%s)"
               % (source, ", ".join("%s=%s" % (k, r[k]) for k in other)))
    # V14: the live check.
    if need(f, "check", bool):
        lines = ["answer=%s" % ("open" if stage == "pre-open" else "reuse")] + head + ["fact.receipt=%s" % source]
        if stage == "child-pr":
            lines.append("review-reuse: child-pr source=%s child=%s epic=%s context=%s"
                         % (source, local, epic_head, context))
        raise Answer(0, lines)
    # V11: the receipt's own verdict does not approve (pre-PR r4: the fact
    # through need, never a missing one read as correctness).
    why = unapproved_reason(need_verdict(f))
    if why:
        raise Answer(0, ["answer=unapproved", "reason=%s" % why] + head + ["fact.receipt=%s" % source])
    changed = changed_fields(r, live)
    # V12: the self-check fails: not a complete approval even of its own identity.
    if not need(f, "self_check", bool):
        raise Answer(0, ["answer=renew", "renewal=full", "ci=rerun"] + head
                     + ["fact.receipt=%s" % source, "fact.changed=%s" % (",".join(changed) or "none")])
    # V13: only identity moved.
    if not changed:
        refuse(2, "review-step: coverage: check refuses and the self-check approves the same identity")
    ci = "reuse" if not {"child_head", "epic_head"} & set(changed) else "rerun"
    raise Answer(0, ["answer=renew", "renewal=delta", "ci=%s" % ci] + head
                 + ["fact.receipt=%s" % source, "fact.changed=%s" % ",".join(changed)])


# § 2: the snapshot's content members, read as prose by the one read gate
# (quoted text in them never fails the read, a U+FFFD included); every key,
# the source ids among them, and epic_id stay tokens.
SNAPSHOT_PROSE = ("spec", "plan", "canon", "register_entries", "siblings", "approved_intent", "gate1_signoff")
ROOT_SOURCES = ("canon", "register_entries")
KINDS = ("ticket", "flat-epic", "root", "sub-epic")


def context_of(snap, epic_of, kind, root):
    """§ 2's checks over the gated snapshot <snap>: its epic_id is <epic_of>
    (epic-tree.sh epic-of <ticket>); when <kind> (epic-tree.sh kind of that
    epic) is sub-epic, canon and register_entries each an object carrying, as
    exact keys, the sub-epic's id and <root> (its root-of), each non-null. Any
    other kind: the shape is unchanged and unchecked here. Answers None, or
    raises Answer(1) naming the miss (the session assembles again; no hash)."""
    if kind not in KINDS:
        refuse(2, "review-step: context: an unreadable kind %r" % (kind,))
    if not isinstance(snap, dict) or not isinstance(snap.get("epic_id"), str):
        refuse(1, "review-step: context: the snapshot carries no epic_id")
    if snap["epic_id"] != epic_of:
        refuse(1, "review-step: context: the snapshot's epic_id %s is not the ticket's epic %s" % (snap["epic_id"], epic_of))
    if kind != "sub-epic":
        return None
    for member in ROOT_SOURCES:
        v = snap.get(member)
        if not isinstance(v, dict):
            refuse(1, "review-step: context: the sub-epic snapshot's %s is not an object keyed by source" % member)
        for src in (epic_of, root):
            if src not in v or v[src] is None:
                refuse(1, "review-step: context: the sub-epic snapshot's %s lacks the %s source %s (the root canon, "
                          "D83)" % (member, "root" if src == root else "sub-epic", src))
    return None


# § 3 T8: the composed entry's fields, in the order they are checked.
ENTRY_FIELDS = ("kind", "verdict", "flag", "child", "merge", "child-head", "epic-head", "context", "executor")
EXECUTOR_PREFIX = "review-executor:"


def whole_token(text, value):
    """<value> occurs in <text> as a whole token (no letter or digit beside it)."""
    return bool(re.search(r"(?<![0-9A-Za-z])%s(?![0-9A-Za-z])" % re.escape(value), text))


def unterminated(line):
    """<line> without its line terminator's CR (a CRLF line split at LF); every
    other byte, trailing spaces and NBSP included, is the recorded line."""
    return line[:-1] if line.endswith("\r") else line


def executor_line(text):
    """The entry's one `review-executor:` line (from the prefix to the line's
    end or its closing backtick), byte for byte bar the line terminator, or
    None when the entry carries none or several."""
    found = []
    for l in text.split("\n"):
        if EXECUTOR_PREFIX in l:
            span, tick, _ = l[l.index(EXECUTOR_PREFIX):].partition("`")
            found.append(span if tick else unterminated(span))
    return found[0] if len(found) == 1 else None


def entry_mismatch(f, entry):
    """§ 3 T8: the first field of <entry> ({"read": tree-step.sh read-entry's
    facts, "text": the entry}) that disagrees with the receipt and the
    verified merge, or None (T9)."""
    read, text, r = entry.get("read") or {}, entry.get("text"), f["receipt_identity"]
    if not isinstance(text, str):
        refuse(2, "review-step: transfer: the entry does not read")
    if read.get("kind") != "verdict":
        return "kind"
    if read.get("verdict") != f["coherence_verdict"]:
        return "verdict"
    if read.get("flagged") != "no":  # the self-check admitted only an empty flags list
        return "flag"
    if read.get("child") != f["ticket"]:
        return "child"
    if read.get("merge") != f["merge_sha"]:
        return "merge"
    for name, key in (("child-head", "child_head"), ("epic-head", "epic_head"), ("context", "context_sha256")):
        if not whole_token(text, r[key]):
            return name
    line = executor_line(text)
    if line is None:
        return "executor"
    ex = f["executor"]
    toks = line.split()
    for k in ("model", "effort"):
        if [t for t in toks if t.startswith(k + "=")] != ["%s=%s" % (k, ex.get(k))]:
            return "executor"
    return None


def transfer_of(f, lazy=False):
    """§ 3's paths, first match, over the gathered facts <f>. Answers the
    key=value lines (exit 0), or raises Answer(1|2); a fact the deciding row
    needs and <f> lacks raises Need under <lazy>, else exit 2."""
    try:
        return _transfer(f)
    except Answer as a:
        if a.code == 0:
            return a.lines
        raise
    except Need as n:
        if lazy:
            raise
        raise Answer(2, ["review-step: transfer: the fact %s is missing" % n.args[0]])


def _audit(reason):
    raise Answer(0, ["transfer=audit", "reason=%s" % reason])


def _transfer(f):
    if not isinstance(f, dict):
        refuse(2, "review-step: transfer: the facts are not an object")
    need(f, "ticket", lr.TRACKER_ID)
    # T1: the merge, verified onto the epic branch.
    if not need(f, "merged", bool):
        refuse(1, "review-step: transfer: verify-merge.sh does not verify the PR as merged onto the epic branch")
    sha = need(f, "merge_sha", OID)
    # T2: the receipt, by merge's locator.
    receipt = need(f, "receipt", ("absent", "unreadable", "read"))
    if receipt == "absent":
        _audit("no-receipt")
    if receipt == "unreadable":
        _audit("receipt-unreadable")
    # T3: a complete identity naming another target.
    if "receipt_identity" not in f:
        raise Need("receipt_identity")
    r = f["receipt_identity"]
    if r is not None:
        if not isinstance(r, dict):
            refuse(2, "review-step: transfer: the fact receipt_identity does not read")
        if (r.get("repo"), r.get("child_ref"), r.get("epic_ref")) != (need(f, "repository", str), need(f, "head_ref", str),
                                                                      need(f, "epic_ref", EPIC_BRANCH)):
            _audit("wrong-target")
    # T4: admission is the self-check.
    if not need(f, "self_check", bool):
        _audit("not-approved")
    if r is None:
        refuse(2, "review-step: transfer: the self-check approves an incomplete identity")
    # T5-T6: the merged result against the receipt.
    if need(f, "parent", OID) != r["epic_head"]:
        _audit("parent")
    if need(f, "merge_tree", OID) != need(f, "child_tree", OID):
        _audit("tree")
    ex = need(f, "executor", dict)
    proven = ["transfer=proven", "fact.merge-sha=%s" % sha, "fact.verdict=%s" % need(f, "coherence_verdict", str),
              "fact.child-head=%s" % r["child_head"], "fact.epic-head=%s" % r["epic_head"],
              "fact.context=%s" % r["context_sha256"], "fact.receipt=%s" % need(f, "receipt_locator", str)] \
        + ["fact.executor-%s=%s" % (k, ("yes" if ex.get(k) else "no") if k == "qualified" else ex.get(k))
           for k in ("model", "effort", "tier", "policy", "qualified")]
    # T7-T9: the composed entry, checked the way the audit will read it.
    if "entry" not in f:
        raise Need("entry")
    if f["entry"] is None:
        raise Answer(0, proven)
    why = entry_mismatch(f, f["entry"])
    if why:
        raise Answer(1, ["entry=mismatch field=%s" % why])
    raise Answer(0, proven[:1] + ["entry=ok"] + proven[1:])


# --- § 4 executor ------------------------------------------------------------------

# The catch-attribution gates (review/evidence-and-ledger.md § Catch Attribution).
CATCH_GATES = ("spec-review", "plan-review", "pre-pr", "focused-re-review", "verify", "local-ci", "child-pr",
               "epic-integration", "coherence")
RUNTIMES = {"claude-code": "claude", "codex": "openai", "grok-build": "xai"}  # a native dispatch's pool: its own vendor
TIERS = ("Frontier", "Capable", "Standard", "Fast")
TIER_ALIAS = {"Frontier": "fable", "Capable": "opus", "Standard": "sonnet", "Fast": "haiku"}
# Each tier's declared effort (DOCTRINE.md § Dispatch Discipline), ai-dispatch.sh's spelling.
DECLARED_EFFORT = {"Frontier": "high", "Capable": "high", "Standard": "session-default", "Fast": "no-effort-axis"}
REQUEST_TIERS = {"frontier": "Frontier", "capable": "Capable", "standard": "Standard", "fast": "Fast"}
EFFORTS = ("low", "medium", "high", "xhigh", "max", "session-default", "no-effort-axis")
ROUTED_PREFIX = "ai-dispatch: routed "
# A candidate splits from the right (pre-PR r2 finding 3): its disposition
# after the LAST `=`, its effort after the LAST `@` before it, both fixed
# vocabularies holding neither, so a model holding `@` or `=` (any one token,
# KPR-1092 § 3.3) reads whole.
CANDIDATE = re.compile(r"(-|[1-9][0-9]*):([a-z]+):(\S+)@([a-z-]+)=([a-z-]+)")
# ai-dispatch.sh's routed-line vocabulary (spec § 9), matched exactly: a walk's
# decisions (ai-route.py resolve, and resolve_step's not-installed) with every
# candidate's standing or outcome; an operator choice's line with its one
# target's; retry_at= and decided_at= as `-` or ai-route.py iso()'s form.
WALK_DISPOSITIONS = ("available", "not-installed", "spaced", "exhausted", "selected", "not-reached")
ROUTED_DECISIONS = {"selected": WALK_DISPOSITIONS, "wait": WALK_DISPOSITIONS, "exhausted": WALK_DISPOSITIONS,
                    "not-installed": WALK_DISPOSITIONS, "operator-choice": ("chosen", "not-installed"),
                    "operator-choice-failed": ("spaced", "exhausted")}
# ai-dispatch.sh --operator-choice's targets (its choice map): the one =chosen
# or failed target's cli and effort.
OPERATOR_CHOICE_TARGETS = (("grok", "xhigh"), ("claude", "high"))
ISO_MS = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z")
# A round's seat (KPR-1092 § 3.7): a catch gate with the roles its rounds take,
# or, for a bound seat no catch gate names, a seat word. verify and local-ci
# are Fast (no route) and take no role.
GATE_ROLES = {"spec-review": ("early", "final"), "plan-review": ("early", "final"), "pre-pr": ("early", "final"),
              "focused-re-review": ("early",), "verify": (), "local-ci": (), "child-pr": ("final",),
              "epic-integration": ("early", "final"), "coherence": ("final",)}
FAST_GATES = ("verify", "local-ci")
# The fixed-request seats (§ 9): each row is the request its prompt states
# (tier, policy, routing gate or None) and its declared effort; a test pins
# each row to that prompt.
FIXED_REQUESTS = {
    ("coherence", "final"): ("frontier", "hard", "review-final", "high"),
    ("epic-integration", "early"): ("capable", "none", "review-early", "high"),
    ("epic-integration", "final"): ("frontier", "hard", "review-final", "high"),
    ("outline-check", None): ("frontier", "hard", None, "high"),
    ("revalidation", None): ("capable", "none", None, "high"),
    ("sync-review", None): ("capable", "none", "review-early", "high"),
    ("docs-sweep", None): ("frontier", "hard", None, "high"),
}
SEAT_WORDS = ("outline-check", "revalidation", "sync-review", "docs-sweep")
RUNTIME_CLI = {"claude-code": "claude", "codex": "codex", "grok-build": "grok"}  # the short-cut's own CLI
# The Claude Code Agent tool's model aliases: the only pins its native
# short-cut answers (ai-dispatch.sh --print-route --runtime claude-code).
AGENT_ALIASES = ("fable", "opus", "sonnet", "haiku")
OVERRIDE_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
EXECUTOR_USAGE = ("usage: review-step.sh executor <ticket> (--gate <catch gate> [--role early|final] [--exception] | "
                  "--seat outline-check|revalidation|sync-review|docs-sweep) --round <n> "
                  "--runtime claude-code|codex|grok-build (--routed '<the routed stderr line>' | "
                  "--native <model> --effort <effort|inherited>)")

_ROUTE = []


def _route_module():
    if _ROUTE:
        return _ROUTE[0]
    import importlib.util
    spec = importlib.util.spec_from_file_location("ai_route", os.path.join(HERE, "ai-route.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    _ROUTE.append(mod)
    return mod


def routing_table():
    """The routing table ai-dispatch.sh reads, found by ai-route.py's one
    resolver ($KPR_ROUTING_TABLE, else the plugin's own copy). Its bytes
    pass the one read gate whole (strict, no lone surrogate, each member
    once, no U+FFFD at a token) before ai-route.py's check_table reads the
    route: an attribution never rests on a damaged table (exit 2)."""
    R = _route_module()
    try:
        path = R.resolve_table()
    except R.TableError as e:
        refuse(2, "review-step: executor: %s" % e)
    try:
        with open(path, "rb") as fh:
            return lr.gate(fh.read(), "the routing table")
    except (OSError, ValueError) as e:
        refuse(2, "review-step: executor: the routing table %s does not read: %s" % (path, e))


def parse_routed(line):
    """The routed stderr line, by ai-dispatch.sh's grammar: its decision,
    run_id, retry_at, the candidates (rank, cli, model, effort, disposition),
    the optional downgraded= and decided_at= pair and, last, the optional
    override=<entry> (KPR-1092: a walk an epic's seat override supplied),
    each in the script's own vocabulary and order. Anything else is exit 2.
    The override token is returned in tail["override"]."""
    try:
        lr.gate_text(line, "the routed line")
    except ValueError as e:
        refuse(2, "review-step: executor: the routed line does not read: %s" % e)
    if not line.startswith(ROUTED_PREFIX) or "\n" in line:
        refuse(2, "review-step: executor: not one ai-dispatch: routed line: %r" % line[:200])
    toks = line[len(ROUTED_PREFIX):].split(" ")
    head, cands, tail = {}, [], {}
    override = None
    if toks and toks[-1].startswith("override="):
        override = toks.pop()[len("override="):]
        if not OVERRIDE_ID.fullmatch(override):
            refuse(2, "review-step: executor: the routed line's override token does not read: %r" % line[-200:])
    for t in toks:
        k, eq, v = t.partition("=")
        if not cands and not tail and k in ("decision", "run_id", "retry_at") and eq and k not in head:
            head[k] = v
            continue
        m = CANDIDATE.fullmatch(t)
        if m and not tail and len(head) == 3:
            cands.append({"rank": m.group(1), "cli": m.group(2), "model": m.group(3), "effort": m.group(4),
                          "disposition": m.group(5)})
            continue
        if k in ("downgraded", "decided_at") and eq and k not in tail and len(head) == 3:
            tail[k] = v
            continue
        refuse(2, "review-step: executor: the routed line holds an unreadable token %r" % t[:80])
    if list(head) != ["decision", "run_id", "retry_at"] or not lr.well_formed_id(head["run_id"]) or not cands \
            or list(tail) not in ([], ["downgraded", "decided_at"]) \
            or tail.get("downgraded", "false") not in ("true", "false") \
            or ("decided_at" in tail and not iso_ms(tail["decided_at"])):
        refuse(2, "review-step: executor: the routed line does not read: %r" % line[:200])
    # The whole line by ai-dispatch.sh's vocabulary (pre-PR r2), before any
    # candidate is selected: the decision, every candidate's cli and
    # disposition, a walk's ranks 1..n in order (an operator choice's one
    # target ranked -), retry_at= as - or the timestamp form, and
    # downgraded=/decided_at= on a selected line only.
    allowed = ROUTED_DECISIONS.get(head["decision"])
    choice = head["decision"].startswith("operator-choice")
    clis = _route_module().CLIS
    ranks = ["-"] if choice else [str(i + 1) for i in range(len(cands))]
    if allowed is None or (head["retry_at"] != "-" and not iso_ms(head["retry_at"])) \
            or [c["rank"] for c in cands] != ranks \
            or any(c["disposition"] not in allowed or c["cli"] not in clis for c in cands) \
            or (tail and head["decision"] != "selected"):
        refuse(2, "review-step: executor: the routed line is not ai-dispatch.sh's: %r" % line[:200])
    # Pre-PR r3: every candidate's effort too, selected or not, before any is
    # attributed: a walk's candidates are the table's, whose effort the
    # router's loader holds to the closed Effort vocabulary (EFFORTS; the
    # model is any non-empty name, CANDIDATE's); an operator choice's one
    # target is ai-dispatch.sh's choice map's cli at its effort.
    bad = [c for c in cands if c["effort"] not in EFFORTS
           or (choice and (c["cli"], c["effort"]) not in OPERATOR_CHOICE_TARGETS)]
    if bad:
        refuse(2, "review-step: executor: the routed line's candidate %s:%s:%s@%s is not ai-dispatch.sh's"
               % (bad[0]["rank"], bad[0]["cli"], bad[0]["model"], bad[0]["effort"]))
    if override is not None:
        # An override walk has one candidate and no operator choice (ai-dispatch.sh § 3.4-3.5).
        if choice or len(cands) != 1:
            refuse(2, "review-step: executor: the routed line is not ai-dispatch.sh's: %r" % line[:200])
        tail["override"] = override
    return head, cands, tail


def iso_ms(v):
    """ai-route.py iso()'s form exactly (YYYY-MM-DDTHH:MM:SS.mmmZ), a real time."""
    return bool(ISO_MS.fullmatch(v)) and lr.ts(v) is not None


def table_shape(table):
    """The table's mapping levels (routes[tier][policy], gates[gate][tier][policy])
    are objects or empty, and each route a list or empty: what the
    operator-choice walk and ai-route.py's route_for read with .get. Any other
    shape is a damaged read (exit 2), never a crash."""
    def mapping(v):
        return isinstance(v, dict) or not v

    def tiers_ok(tiers):
        return mapping(tiers) and all(isinstance(r, list) or not r for r in (tiers or {}).values())

    ok = isinstance(table, dict) and mapping(table.get("routes")) and mapping(table.get("gates")) \
        and all(tiers_ok(t) for t in (table.get("routes") or {}).values()) \
        and all(mapping(g) and all(tiers_ok(t) for t in (g or {}).values()) for g in (table.get("gates") or {}).values())
    if not ok:
        refuse(2, "review-step: executor: the routing table's routes or gates are not objects of route lists")


def checked_cells(table, R):
    """Every route cell of <table> that holds candidates, each read through
    ai-route.py's one loader (check_table: the table's schemaVersion and
    availability, the cell's candidates' cli, model, effort, pool and tier,
    and R2), as ai-dispatch.sh's walk would read it: routes[tier][policy]
    (requested with no gate, so route_for reads the cell itself) and every
    gates[gate][tier][policy] override. Pre-PR r4: an operator choice's pool
    is read only from cells the loader admits; a cell it refuses is a damaged
    table (exit 2), never a pool. Empty levels hold nothing to attribute
    (table_shape)."""
    cells = []
    requests = [{"tier": t, "policy": p, "gate": None} for t, ps in (table.get("routes") or {}).items()
                for p, cell in (ps or {}).items() if cell]
    requests += [{"tier": t, "policy": p, "gate": g} for g, ts in (table.get("gates") or {}).items()
                 for t, ps in (ts or {}).items() for p, cell in (ps or {}).items() if cell]
    for req in requests:
        try:
            cells.append(R.check_table(table, dict(req, effort="-"))[1])
        except ValueError as e:
            refuse(2, "review-step: executor: the routing table does not read (%s/%s%s): %s"
                   % (req["tier"], req["policy"], "" if req["gate"] is None else " gate " + req["gate"], e))
    return cells


def _grammar():
    """register_kind.py, the override reader: the one grammar of a selector,
    an executor and its model (pre-PR r1 findings 5 and 6: acceptance read a
    narrower one, so a rule the reader admits failed every executor call)."""
    import register_kind
    return register_kind


def parse_selector(text):
    """A rule's selector, <tier>[/<policy>[/<gate|->]], as register-kind.sh
    override prints it, by the reader's own grammar: a tuple of three parts,
    None where it names none."""
    sel = _grammar().selector_parts(text)
    if sel is None:
        refuse(2, "review-step: executor: the override reader's selector does not read: %r" % (text,))
    return sel


def parse_executor(text):
    ex = _grammar().executor_parts(text)
    if ex is None:
        refuse(2, "review-step: executor: the override reader's executor does not read: %r" % (text,))
    return ex


def read_register(text):
    """register-kind.sh override <epic> --epic-tier's answer, whole: (entry id
    or None, its issue or None, [(selector, executor)], epic tier). Anything
    else is a failed read (exit 2), never no override."""
    try:
        lr.gate_text(text, "the override reader's answer")
    except ValueError as e:
        refuse(2, "review-step: executor: the override reader's answer does not read: %s" % e)
    ls = text.split("\n")
    if not ls or ls[-1] != "":
        refuse(2, "review-step: executor: the override reader's answer is unterminated: %r" % text[-200:])
    ls = ls[:-1]
    if len(ls) < 4 or not ls[0].startswith("override=") or not ls[1].startswith("from=") \
            or not ls[-2].startswith("epic-tier=") or not ls[-1].startswith("epic-tier-from="):
        refuse(2, "review-step: executor: the override reader's answer does not read: %r" % text[:200])
    entry, src = ls[0][len("override="):], ls[1][len("from="):]
    tier = ls[-2][len("epic-tier="):]
    if tier not in ("capable", "standard", "absent") or not (entry == "none" or OVERRIDE_ID.fullmatch(entry)) \
            or not (src == "-" or lr.well_formed_id(src)):
        refuse(2, "review-step: executor: the override reader's answer does not read: %r" % text[:200])
    rules = []
    for l in ls[2:-2]:
        m = re.fullmatch(r"rule=(\S+) executor=(\S+)", l)
        if not m:
            refuse(2, "review-step: executor: the override reader's answer holds an unreadable line %r" % l[:200])
        rules.append((parse_selector(m.group(1)), parse_executor(m.group(2))))
    if (entry == "none") != (not rules):
        refuse(2, "review-step: executor: the override reader's answer does not read: %r" % text[:200])
    return (None if entry == "none" else entry), (None if src == "-" else src), rules, tier


def override_match(rules, request):
    """The most specific rule covering <request> (three parts), or None."""
    best = None
    for sel, ex in rules:
        if all(p is None or p == q for p, q in zip(sel, request)):
            depth = sum(p is not None for p in sel)
            if best is None or depth > best[0]:
                best = (depth, sel, ex)
    return None if best is None else (best[1], best[2])


def selector_text(sel):
    return "/".join(p for p in sel if p is not None)


def executor_args(argv):
    """The executor's options (after the ticket), read whole before any read:
    every usage error is exit 2."""
    o, i = {}, 0
    valued = ("--gate", "--role", "--seat", "--round", "--runtime", "--routed", "--native", "--effort")
    while i < len(argv):
        a = argv[i]
        if a in ("--request", "--tier", "--policy", "--epic"):
            refuse(2, "review-step: executor: %s is refused: acceptance reads the epic from the ticket and works the "
                      "request out from the seat (KPR-1092 § 3.7). %s" % (a, EXECUTOR_USAGE))
        if a == "--exception" and a not in o:
            o[a], i = True, i + 1
            continue
        if a not in valued or a in o or i + 1 >= len(argv):
            refuse(2, EXECUTOR_USAGE)
        o[a], i = argv[i + 1], i + 2
    rnd, runtime = o.get("--round"), o.get("--runtime")
    if not re.fullmatch(r"[1-9][0-9]{0,3}", rnd or "") or runtime not in RUNTIMES:
        refuse(2, EXECUTOR_USAGE)
    if ("--gate" in o) == ("--seat" in o):
        refuse(2, "review-step: executor: name the round's catch gate (with its role) or its seat word, one of them. "
               + EXECUTOR_USAGE)
    if "--seat" in o:
        if o["--seat"] not in SEAT_WORDS:
            refuse(2, "review-step: executor: --seat is %s, not %r" % ("|".join(SEAT_WORDS), o["--seat"]))
        if "--role" in o or "--exception" in o:
            refuse(2, "review-step: executor: a seat word takes no --role or --exception. " + EXECUTOR_USAGE)
    else:
        gate = o["--gate"]
        if gate not in CATCH_GATES:
            refuse(2, "review-step: executor: --gate is the catch-attribution gate (%s), not %r"
                   % ("|".join(CATCH_GATES), gate))
        roles = GATE_ROLES[gate]
        if roles and o.get("--role") not in roles:
            refuse(2, "review-step: executor: --gate %s takes --role %s" % (gate, "|".join(roles)))
        if not roles and "--role" in o:
            refuse(2, "review-step: executor: --gate %s is a Fast seat and takes no --role" % gate)
        if "--exception" in o and (gate, o.get("--role")) != ("spec-review", "final"):
            refuse(2, "review-step: executor: --exception raises only a spec-review final")
    routed, native = "--routed" in o, "--native" in o
    if routed == native or routed == ("--effort" in o):
        refuse(2, EXECUTOR_USAGE)
    if routed and o.get("--gate") in FAST_GATES:
        refuse(2, "review-step: executor: a %s round is Fast and has no route: record it --native" % o["--gate"])
    if native:
        model, effort = o["--native"], o["--effort"]
        try:
            lr.token(model, "--native")
        except ValueError:
            refuse(2, EXECUTOR_USAGE)
        if not _grammar().MODEL_NAME.fullmatch(model):
            refuse(2, EXECUTOR_USAGE)
        if effort == "inherited":
            if runtime != "claude-code":
                refuse(2, "review-step: executor: effort=inherited is Claude Code's only (no per-dispatch effort)")
        elif effort not in EFFORTS:
            refuse(2, EXECUTOR_USAGE)
    return o


def needs_epic_tier(o):
    return o.get("--gate") in ("spec-review", "plan-review") and o.get("--role") == "final"


def _one(cells):
    """A deliver-step seat's one request: the delivery tier changes no review seat."""
    vals = set(cells.values())
    if len(vals) != 1:
        refuse(2, "review-step: executor: a review seat's request varies with the delivery tier")
    return vals.pop()


def required_request(o, epic_tier):
    """(tier, policy, gate|None, declared effort) the round's seat requires,
    from the launch's own sources: mature-step.sh seat for the artifact gates,
    deliver-step.sh seat for the code gates and Fast runners, FIXED_REQUESTS
    for the rest."""
    import mature_step as ms
    import deliver_step as ds
    gate, role, word = o.get("--gate"), o.get("--role"), o.get("--seat")
    tier = "capable" if epic_tier == "absent" else epic_tier
    if word:
        return FIXED_REQUESTS[(word, None)]
    if gate in ("spec-review", "plan-review"):
        if o.get("--exception"):
            return ("frontier", "hard", "review-final", "high")
        s = ms.seat(gate, role, tier)
        return (s["tier"], s["policy"], s["gate"], s["effort"])
    if (gate, role) in FIXED_REQUESTS:
        return FIXED_REQUESTS[(gate, role)]
    seat = {("pre-pr", "early"): "early-review", ("pre-pr", "final"): "final",
            ("focused-re-review", "early"): "early-review", ("child-pr", "final"): "final",
            ("verify", None): "runner", ("local-ci", None): "local-ci"}[(gate, role)]
    return _one(ds.SEAT_TABLE[seat])


def table_pool(table, cli):
    """The table's one pool for <cli> (an override executor's pool, § 3.4)."""
    pools = {c["pool"] for cell in checked_cells(table, _route_module()) for c in cell if c["cli"] == cli}
    if len(pools) != 1:
        refuse(2, "review-step: executor: the table holds %d pools for %s" % (len(pools), cli))
    return pools.pop()


class Bind:
    """The round's binding (ticket, epic, seat, request, live entry), for the
    refusal text: each names them and how to run again."""

    def __init__(self, ticket, epic, o, req, entry, src, rule):
        self.ticket, self.epic, self.o, self.req, self.entry, self.src, self.rule = ticket, epic, o, req, entry, src, rule

    def seat(self):
        return ("--seat %s" % self.o["--seat"]) if "--seat" in self.o else \
            ("--gate %s%s" % (self.o["--gate"], (" --role " + self.o["--role"]) if "--role" in self.o else ""))

    def request(self):
        return "%s/%s/%s" % (self.req[0], self.req[1], self.req[2] or "-")

    def refuse(self, why):
        under = (" under seat override %s from %s (%s -> %s:%s@%s)" % (
            self.entry, self.src, selector_text(self.rule[0]), self.rule[1]["cli"], self.rule[1]["model"],
            self.rule[1]["effort"])) if self.rule else " (no seat override covers it: the routing table's route)"
        refuse(1, "review-step: executor: %s (epic %s) %s requires %s%s: %s. Not accepted: re-dispatch at that request "
                  "with --epic %s." % (self.ticket, self.epic or "none", self.seat(), self.request(), under, why,
                                       self.epic or "none"))


def attribute_routed(line, b, table):
    """§ 4 / KPR-1092 § 3.7 routed: (pool, model, effort, tier, policy,
    qualified, substitution) for the line's launch, bound to the round's
    required request: a covering rule's one executor, else the table route,
    rank for rank. A misbinding is a refusal (exit 1); a line or table that
    does not read is exit 2."""
    head, cands, tail = parse_routed(line)
    table_shape(table)
    R = _route_module()
    t, p, g, _ = b.req
    request = {"tier": REQUEST_TIERS[t], "policy": p, "gate": g or "manual"}
    requested = "%s@%s" % (request["tier"], p)
    if head["decision"] == "operator-choice":
        chosen = [c for c in cands if c["disposition"] == "chosen"]
        if len(chosen) != 1 or len(cands) != 1 or chosen[0]["rank"] != "-" or tail:
            refuse(2, "review-step: executor: an operator-choice line names one =chosen target")
        # ai-dispatch.sh launches an operator choice only as the proceed after an
        # exhausted Frontier hard walk: admitted for a seat whose request is
        # Frontier hard, whatever its gate; refused under a live rule covering a
        # Frontier hard request (§ 3.5).
        if (t, p) != ("frontier", "hard"):
            b.refuse("an operator-choice line is the proceed of a Frontier hard request only")
        covering = [sel for sel, _ in b.rules if sel[0] == "frontier" and sel[1] in (None, "hard")]
        if covering:
            b.refuse("an operator-choice line is refused while seat override %s covers a Frontier hard request (%s)"
                     % (b.entry, selector_text(covering[0])))
        c = chosen[0]
        pools = set()
        for cell in checked_cells(table, R):
            for cand in cell:
                if (cand["cli"], cand["model"]) == (c["cli"], c["model"]):
                    pools.add(cand["pool"])
        if len(pools) != 1:
            refuse(2, "review-step: executor: the table holds %d pools for %s:%s" % (len(pools), c["cli"], c["model"]))
        sub = {"kind": "operator-choice", "run_id": head["run_id"], "decided_at": None, "requested": requested,
               "executor": "%s:%s@%s" % (c["cli"], c["model"], c["effort"])}
        return pools.pop(), c["model"], c["effort"], "Capable", "operator-choice", False, sub
    if head["decision"] != "selected":
        refuse(2, "review-step: executor: a %s line launched nothing to attribute" % head["decision"])
    sel = [c for c in cands if c["disposition"] == "selected"]
    if len(sel) != 1:
        refuse(2, "review-step: executor: the routed line names %d =selected candidates" % len(sel))
    c = sel[0]
    try:
        _, route = R.check_table(table, dict(request, effort="-"))
    except ValueError as e:
        refuse(2, "review-step: executor: the requested route does not read: %s" % e)
    if b.rule:
        ex = b.rule[1]
        if "override" not in tail:
            b.refuse("the line is the routing table's walk (it carries no override token), not the override's")
        if (c["cli"], c["model"], c["effort"]) != (ex["cli"], ex["model"], ex["effort"]):
            b.refuse("the line ran %s:%s@%s, not the rule's executor" % (c["cli"], c["model"], c["effort"]))
        if tail.get("downgraded", "false") != "false":
            refuse(2, "review-step: executor: an override walk is never downgraded: %r" % line[:200])
        sub = {"kind": "override", "entry": b.entry, "run_id": head["run_id"], "decided_at": tail.get("decided_at"),
               "requested": requested, "executor": "%s:%s@%s" % (c["cli"], c["model"], c["effort"])}
        tier = request["tier"]
        return table_pool(table, c["cli"]), c["model"], c["effort"], tier, p, tier == "Frontier", sub
    if "override" in tail:
        b.refuse("the line is a seat override's walk (override=%s), and no live rule covers the request"
                 % tail["override"])
    got = [(x["cli"], x["model"], x["effort"]) for x in cands]
    want = [(x["cli"], x["model"], x["effort"]) for x in route]
    if got != want:
        b.refuse("the line's candidates %s are not the route's %s, rank for rank"
                 % (" ".join("%s:%s@%s" % x for x in got), " ".join("%s:%s@%s" % x for x in want)))
    entry = route[int(c["rank"]) - 1]
    below = R.TIER_RANK[entry["tier"]] < R.TIER_RANK[request["tier"]]
    # A selected line without downgraded= (its decision record unwritten) is no downgrade: ai-dispatch.sh
    # refuses a downgraded launch whose record fails.
    if below != (tail.get("downgraded", "false") == "true"):
        refuse(2, "review-step: executor: downgraded=%s disagrees with the entry's tier %s under a %s request"
               % (tail.get("downgraded", "(absent)"), entry["tier"], request["tier"]))
    sub = None
    if below:
        sub = {"kind": "downgrade", "run_id": head["run_id"], "decided_at": tail.get("decided_at"),
               "requested": requested, "executor": "%s:%s@%s" % (c["cli"], c["model"], c["effort"])}
    return (entry["pool"], c["model"], c["effort"], entry["tier"], p,
            entry["tier"] == "Frontier" and not below, sub)


def attribute_native(o, b, table):
    """KPR-1092 § 3.7 native: the short-cut's own condition over the one
    candidate it answers for the required request (the rule's executor, else
    the route's first candidate overall): this runtime's own CLI, on Claude
    Code an Agent-tool alias at the seat's declared effort, the pin its
    model, the reported effort its effort (inherited, Claude Code only: the
    seat's declared effort). Fast rounds have no route: accepted as today."""
    model, effort, runtime = o["--native"], o["--effort"], o["--runtime"]
    t, p, g, declared = b.req
    tier = REQUEST_TIERS[t]
    if tier == "Fast":
        return RUNTIMES[runtime], model, effort, "Fast", p, False, None, DECLARED_EFFORT["Fast"]
    table_shape(table)
    R = _route_module()
    # Pre-PR r2 finding 2: the required route reads first, override or not, as
    # the short-cut query and the routed walk (ai-dispatch.sh route_json before
    # read_override) and routed acceptance read it: an unroutable request is
    # refused whether or not a rule covers it.
    try:
        _, route = R.check_table(table, {"tier": tier, "policy": p, "gate": g or "manual", "effort": "-"})
    except ValueError as e:
        refuse(2, "review-step: executor: the requested route does not read: %s" % e)
    cand = dict(b.rule[1], tier=tier) if b.rule else route[0]
    what = "the rule's executor" if b.rule else "the route's first candidate"
    if cand["cli"] != RUNTIME_CLI[runtime]:
        b.refuse("%s is %s:%s@%s, not %s's own CLI: no native round answers it"
                 % (what, cand["cli"], cand["model"], cand["effort"], runtime))
    # Pre-PR r1 finding 1: on Claude Code the short-cut answers native only
    # for an Agent-tool alias at the seat's declared effort (ai-dispatch.sh:
    # not-seatable otherwise), so no native round answers any other candidate.
    if runtime == "claude-code" and (cand["model"] not in AGENT_ALIASES or cand["effort"] != declared):
        b.refuse("%s is %s:%s@%s, which Claude Code cannot pin natively (an Agent-tool alias, %s, at the seat's "
                 "declared effort %s): the short-cut answers it not-seatable, so it runs through ai-dispatch.sh"
                 % (what, cand["cli"], cand["model"], cand["effort"], "|".join(AGENT_ALIASES), declared))
    if model != cand["model"]:
        b.refuse("the pin %s is not %s's model %s" % (model, what, cand["model"]))
    eff = declared if effort == "inherited" else effort
    if eff != cand["effort"]:
        b.refuse("the effort %s%s is not %s's %s" % (effort, " (the seat's declared %s)" % declared
                                                     if effort == "inherited" else "", what, cand["effort"]))
    if b.rule:
        sub = {"kind": "override", "entry": b.entry, "run_id": None, "decided_at": None,
               "requested": "%s@%s" % (tier, p), "executor": "%s:%s@%s" % (cand["cli"], cand["model"], cand["effort"])}
        return table_pool(table, cand["cli"]), model, effort, tier, p, tier == "Frontier", sub, eff
    return cand["pool"], model, effort, cand["tier"], p, cand["tier"] == "Frontier", None, eff


def executor_of(ticket, argv, facts):
    """§ 4 / KPR-1092 § 3.7: the round's evidence lines, bound to the
    required request of its seat on the ticket's epic. <facts>: {"epic": the
    ticket's epic or None (no epic), "register": register-kind.sh override
    <epic> --epic-tier's answer, or None with no epic}; a Fast round reads
    neither."""
    if not isinstance(ticket, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9]*-[0-9]+", ticket):
        refuse(2, EXECUTOR_USAGE)
    o = executor_args(argv)
    fast = o.get("--gate") in FAST_GATES
    epic, entry, src, rules, tier = None, None, None, [], "absent"
    if not fast:
        if not isinstance(facts, dict) or set(facts) != {"epic", "register"}:
            refuse(2, 'review-step: executor: the facts are {"epic": <id>|null, "register": <answer>|null}')
        epic, reg = facts["epic"], facts["register"]
        if (epic is None) != (reg is None) or (epic is not None and not (isinstance(epic, str)
                                                                         and lr.well_formed_id(epic))):
            refuse(2, "review-step: executor: the epic facts do not read")
        if reg is not None:
            if not isinstance(reg, str):
                refuse(2, "review-step: executor: the override reader's answer does not read")
            entry, src, rules, tier = read_register(reg)
    req = required_request(o, tier)
    m = override_match(rules, (req[0], req[1], req[2] or "-")) if not fast else None
    b = Bind(ticket, epic, o, req, entry, src, m)
    b.rules = rules
    table = routing_table() if not fast else None
    if "--routed" in o:
        pool, model, effort, atier, policy, qualified, sub = attribute_routed(o["--routed"], b, table)
        ledger_effort = effort
    else:
        pool, model, effort, atier, policy, qualified, sub, ledger_effort = attribute_native(o, b, table)
    alias = TIER_ALIAS[atier]
    label = o.get("--gate") or o["--seat"]
    lines = ["review-executor: %s/%s runtime=%s pool=%s model=%s effort=%s source=dispatch"
             % (label, o["--round"], o["--runtime"], pool, model, effort)]
    if "--gate" in o:
        lines += ["caught-by: %s/%s/%s" % (label, o["--round"], alias), "ledger-tier=%s@%s" % (alias, ledger_effort)]
    lines += ["qualified=%s" % ("yes" if qualified else "no"), "tier=%s" % atier, "policy=%s" % policy,
              "pool=%s" % pool, "model=%s" % model, "effort=%s" % effort]
    lines += (["seat=%s" % o["--seat"]] if "--seat" in o else ["role=%s" % o.get("--role", "-")]) \
        + ["request=%s" % b.request(), "epic=%s" % (epic or "none"), "override=%s" % (entry if m else "none")]
    if needs_epic_tier(o):
        lines.append("epic-tier=%s" % tier)
    if sub:
        lines += ["substitution.kind=%s" % sub["kind"]] \
            + (["substitution.entry=%s" % sub["entry"]] if sub.get("entry") else []) \
            + (["substitution.run_id=%s" % sub["run_id"]] if sub["run_id"] else []) \
            + (["substitution.decided_at=%s" % sub["decided_at"]] if sub["decided_at"] else []) \
            + ["substitution.requested=%s" % sub["requested"], "substitution.executor=%s" % sub["executor"]]
    return lines


def read_facts(what):
    """The pure forms' stdin, through the one read gate."""
    raw = sys.stdin.buffer.read()
    try:
        return lr.gate(raw, what)
    except ValueError as e:
        raise Answer(2, ["review-step: %s does not read: %s" % (what, e)])


def main(argv):
    try:
        argv = lr.gate_args(argv)
        if argv[:1] == ["executor-of"] and len(argv) >= 2:
            # KPR-1092: the pure form; stdin the epic facts the reading form gathers.
            facts = read_facts("the epic facts")  # a Fast round reads none of them
            print("\n".join(executor_of(argv[1], argv[2:], facts)))
            return 0
        if argv[:1] == ["coverage-of"] and len(argv) == 1:
            print("\n".join(coverage_of(read_facts("the coverage facts"))))
            return 0
        raise Answer(2, ["usage: review-step.sh executor-of <ticket> ... (stdin: the epic facts) | coverage-of "
                         "(stdin: JSON facts)"])
    except Answer as a:
        out = sys.stdout if a.code == 0 else sys.stderr
        print("\n".join(a.lines), file=out)
        return a.code
    except ValueError as e:
        print("review-step: %s" % e, file=sys.stderr)
        return 2
    except Exception as e:  # noqa: BLE001
        # An unforeseen failure is a failed read (exit 2), never python's exit
        # 1, which reads as a refusal (as review_step_gather.py's main).
        print("review-step: unreadable input (%s: %s)" % (type(e).__name__, e), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
