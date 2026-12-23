#!/usr/bin/env python3
"""KPR-800 § 1 — review-step.sh coverage's answer, pure (review_step.coverage_of),
and the receipt's facts (child_coverage.receipt_facts) over the real
child-review-gate.py check.

Every row V0-V14 on both stages; the stage refusals; V2's three causes, and
merge's answer over the same facts unchanged; an incomplete identity reaching
V11 or V12, never V10; fact.changed and ci= for each single changed identity
field and for none; V11's three reasons; the review-reuse: line; and the
self-check: a receipt whose verification is missing, failed or for another
head, or whose executor is unqualified, renews in full even at unchanged
heads, and a manual-exception receipt reaches delta only under --manual.
"""
import copy
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import child_coverage as cov  # noqa: E402
import epic_step as es  # noqa: E402
import epic_step_gather as gather  # noqa: E402
import review_step as rs  # noqa: E402

FAILS, COUNT = [], [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


L, E, CTX = "c" * 40, "e" * 40, "a" * 64
REPO = "keepur/fixture"


def base(stage="child-pr"):
    f = {"stage": stage, "ticket": "KPR-2", "epic": "KPR-1", "epic_ref": "epic/kpr-1", "under_epic": True,
         "child_ref": "mokie/kpr-2", "worktree_listed": True, "carries_ticket": True,
         "pr": {"base_ref": "epic/kpr-1", "head_ref": "mokie/kpr-2", "state": "OPEN", "head_oid": L},
         "audit_clean": True, "pending_epic": False, "pending_root": None, "local": L, "origin": L,
         "origin_relation": "equal", "dirty": False, "epic_head": E, "epic_contained": True, "repository": REPO,
         "context": CTX, "receipt": "read", "receipt_path": ".keepur/review.json",
         "receipt_identity": {"repo": REPO, "child_ref": "mokie/kpr-2", "child_head": L, "epic_ref": "epic/kpr-1",
                              "epic_head": E, "context_sha256": CTX},
         "verdict": {"correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []}},
         "check": True, "self_check": True}
    if stage == "pre-open":
        f["pr"] = None
    return f


def ask(f):
    try:
        lines = rs.coverage_of(f)
        return (0, dict(l.split("=", 1) if not l.startswith("review-reuse:") else ("reuse-line", l) for l in lines))
    except rs.Answer as a:
        return (a.code, "\n".join(a.lines))


def answer(f):
    code, a = ask(f)
    return a.get("answer") if code == 0 else "exit %d" % code


def mod(st, **kw):
    f = base(st)
    for k, v in kw.items():
        if "." in k:
            a, b = k.split(".")
            f[a][b] = v
        else:
            f[k] = v
    return f


for st in rs.STAGES:
    # V0: facts that do not read, and the stage refusals.
    check("V0 %s: not an object" % st, ask([])[0], 2)
    check("V0 %s: a stage that is no stage" % st, ask(mod(st, stage="post-open"))[0], 2)
    check("V0 %s: a missing fact the row needs" % st, ask({k: v for k, v in base(st).items() if k != "dirty"})[0], 2)
    check("V0 %s: a fact of another type" % st, ask(mod(st, audit_clean="yes"))[0], 2)
    check("V0 %s: an epic branch not the epic's" % st, ask(mod(st, epic_ref="epic/kpr-9"))[0], 2)
    # V1
    check("V1 %s: not under the epic" % st, ask(mod(st, under_epic=False))[0], 1)
    check("V1 %s: a detached child worktree" % st, ask(mod(st, child_ref=None))[0], 1)
    check("V1 %s: --worktree not the one listed" % st, ask(mod(st, worktree_listed=False))[0], 1)
    check("V1 %s: a branch not carrying the ticket" % st, ask(mod(st, carries_ticket=False))[0], 1)
    # V2: the three causes.
    check("V2 %s: an unclean audit" % st, ask(mod(st, audit_clean=False))[1].get("fact.hold"), "audit")
    check("V2 %s: coherence-pending on the epic" % st, ask(mod(st, pending_epic=True))[1].get("fact.hold"),
          "epic-pending")
    check("V2 %s: coherence-pending on a sub-epic child's root" % st,
          ask(mod(st, pending_root=True))[1].get("fact.hold"), "root-pending")
    check("V2 %s: a flat epic's child reads no root" % st, answer(mod(st, pending_root=None)),
          "reuse" if st == "child-pr" else "open")
    # V3-V4
    check("V3 %s: origin's head absent" % st, ask(mod(st, origin_relation="absent", origin=None))[1],
          {"answer": "push", "stage": st, "fact.local": L, "fact.origin": "-"})
    check("V3 %s: origin's head a strict ancestor" % st, answer(mod(st, origin_relation="behind", origin="b" * 40)),
          "push")
    code, msg = ask(mod(st, origin_relation="diverged", origin="d" * 40))
    check("V4 %s: diverged is exit 1 naming it" % st, (code, "diverged" in msg), (1, True))
    # V6-V9
    check("V6 %s: dirty" % st, answer(mod(st, dirty=True)), "dirty")
    check("V7 %s: the epic ahead" % st, answer(mod(st, epic_contained=False)), "sync")
    check("V8 %s: no --context" % st, answer(mod(st, context=None)), "context")
    check("V9 %s: no receipt" % st, ask(mod(st, receipt="absent"))[1],
          {"answer": "renew", "renewal": "full", "ci": "rerun", "stage": st, "fact.child-head": L,
           "fact.epic-head": E, "fact.receipt": "-", "fact.changed": "none"})
    check("V9 %s: a receipt that does not read" % st,
          [ask(mod(st, receipt="unreadable"))[1].get(k) for k in ("answer", "renewal", "ci", "fact.check")],
          ["renew", "full", "rerun", "the receipt does not read"])
    # V10: another target, each target field; never a renewal.
    for k, v in (("repo", "keepur/other"), ("child_ref", "mokie/kpr-3"), ("epic_ref", "epic/kpr-9")):
        code, msg = ask(mod(st, check=False, **{"receipt_identity." + k: v}))
        check("V10 %s: another %s is exit 1 naming it" % (st, k), (code, k + "=" in msg), (1, True))
    # V11: the three reasons.
    for why, kw in (("correctness", {"verdict.correctness": "Issues Found"}),
                    ("coherence", {"verdict.coherence": {"verdict": "MATERIAL_DRIFT", "flags": []}}),
                    ("flags", {"verdict.coherence": {"verdict": "ALIGNED", "flags": ["gate1"]}})):
        check("V11 %s: %s" % (st, why), [ask(mod(st, check=False, **kw))[1].get(k) for k in ("answer", "reason")],
              ["unapproved", why])
    # An incomplete identity reaches V11 or V12, never V10.
    check("incomplete identity, unapproved %s" % st,
          answer(mod(st, check=False, receipt_identity=None, **{"verdict.correctness": "Issues Found"})), "unapproved")
    check("incomplete identity, approved %s" % st,
          ask(mod(st, check=False, self_check=False, receipt_identity=None))[1],
          {"answer": "renew", "renewal": "full", "ci": "rerun", "stage": st, "fact.child-head": L, "fact.epic-head": E,
           "fact.receipt": ".keepur/review.json", "fact.changed": "none"})
    # V12-V13: fact.changed and ci= for each single changed identity field, and for none.
    for k, ci in (("child_head", "rerun"), ("epic_head", "rerun"), ("context_sha256", "reuse")):
        got = ask(mod(st, check=False, **{"receipt_identity." + k: ("9" * 64 if k == "context_sha256" else "9" * 40)}))[1]
        check("V13 %s: only %s moved" % (st, k), [got.get(x) for x in ("answer", "renewal", "ci", "fact.changed")],
              ["renew", "delta", ci, k])
        got = ask(mod(st, check=False, self_check=False,
                      **{"receipt_identity." + k: ("9" * 64 if k == "context_sha256" else "9" * 40)}))[1]
        check("V12 %s: %s moved, not a complete approval" % (st, k),
              [got.get(x) for x in ("answer", "renewal", "ci", "fact.changed")], ["renew", "full", "rerun", k])
    two = ask(mod(st, check=False, **{"receipt_identity.child_head": "9" * 40, "receipt_identity.context_sha256": "9" * 64}))
    check("V13 %s: two fields, in identity order" % st, two[1].get("fact.changed"), "child_head,context_sha256")
    check("V12 %s: nothing moved, not a complete approval" % st,
          [ask(mod(st, check=False, self_check=False))[1].get(x) for x in ("renewal", "ci", "fact.changed")],
          ["full", "rerun", "none"])
    check("V13 %s: impossible (the same identity both refused and approved)" % st, ask(mod(st, check=False))[0], 2)

# V0: the stage refusals (--pr presence).
check("V0: --pr at pre-open", ask(mod("pre-open", pr={"head_oid": L}))[0], 2)
check("V0: no --pr at child-pr", ask(mod("child-pr", pr=None))[0], 2)
# V1: the PR's binding (child-pr only).
for k, v in (("base_ref", "main"), ("head_ref", "mokie/kpr-3"), ("state", "CLOSED")):
    check("V1 child-pr: the PR's %s" % k, ask(mod("child-pr", **{"pr." + k: v}))[0], 1)
# V5: the PR's head is not origin's.
check("V5: a lagging PR head is exit 2", ask(mod("child-pr", **{"pr.head_oid": "f" * 40}))[0], 2)
# V14
check("V14 pre-open: open", ask(base("pre-open"))[1],
      {"answer": "open", "stage": "pre-open", "fact.child-head": L, "fact.epic-head": E,
       "fact.receipt": ".keepur/review.json"})
check("V14 child-pr: reuse and the review-reuse: line", ask(base("child-pr"))[1].get("reuse-line"),
      "review-reuse: child-pr source=.keepur/review.json child=%s epic=%s context=%s" % (L, E, CTX))
# A receipt the live check refuses never answers open or reuse.
for st in rs.STAGES:
    for sc in (True, False):
        f = mod(st, check=False, self_check=sc, **{"receipt_identity.context_sha256": "9" * 64})
        check("never open/reuse on a refused check (%s, self-check %s)" % (st, sc), answer(f) in ("open", "reuse"), False)

# V2's barrier binds the stages, not merge: over the same facts merge's answer is unchanged.
mf = {"merged": False, "clean": True, "current": True, "worktree_clean": True, "context": CTX, "coverage": True,
      "label": True}
check("merge over coherence-pending (the slot's own arming): merge", es.merge_of(mf), "merge")
check("the lane over the same label: hold", answer(mod("child-pr", pending_epic=True)), "hold")

# --- the self-check over the real child-review-gate.py check ------------------------------------
IDENT = {"repo": REPO, "child_ref": "mokie/kpr-2", "child_head": L, "epic_ref": "epic/kpr-1", "epic_head": E,
         "context_sha256": CTX}
RECEIPT = {"schema": 1, "identity": IDENT, "correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []},
           "executor": {"tier": "Frontier", "policy": "hard", "qualified": True, "model": "opus", "effort": "high",
                        "evidence": "e"},
           "verification": {"head": L, "status": "passed", "local_ci_head": L, "evidence": "v"}}
MANUAL = copy.deepcopy(RECEIPT)
MANUAL["executor"] = {"tier": "Capable", "policy": "operator-choice", "qualified": False, "model": "opus", "effort": "high",
                      "evidence": "e"}
MANUAL["operator_choice"] = {"kind": "manual-lane-session", "identity": IDENT, "executor": "opus@high",
                             "direction_ref": "d", "frontier_exhaustion_ref": "x"}


def facts_of(rec, live, manual=False, raw=None):
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "review.json")
        with open(p, "wb") as fh:
            fh.write(raw if raw is not None else json.dumps(rec).encode())
        return cov.receipt_facts(gather, p, live, manual, "review-step: coverage")


def live_moved(**kw):
    return dict(IDENT, **kw)


def via(rec, live, manual=False):
    """The pure answer over the real receipt facts, at child-pr."""
    rf = facts_of(rec, live, manual)
    f = dict(base("child-pr"), **{k: rf[k] for k in ("receipt", "receipt_identity", "verdict", "check", "self_check")
                                  if k in rf})
    f["context"] = live["context_sha256"]
    f["epic_head"] = live["epic_head"]
    f["local"] = f["origin"] = f["pr"]["head_oid"] = live["child_head"]
    return ask(f)[1]


moved = live_moved(context_sha256="b" * 64)
check("self-check: a complete receipt, context moved: delta, ci reuse",
      [via(RECEIPT, moved).get(k) for k in ("renewal", "ci", "fact.changed")], ["delta", "reuse", "context_sha256"])
check("self-check: a complete receipt at live identity: reuse", via(RECEIPT, IDENT).get("answer"), "reuse")
for label, edit in (("verification missing", lambda r: r.pop("verification")),
                    ("verification failed", lambda r: r["verification"].update(status="failed")),
                    ("verification for another head", lambda r: r["verification"].update(head="f" * 40,
                                                                                          local_ci_head="f" * 40)),
                    ("an unqualified executor", lambda r: r["executor"].update(qualified=False))):
    bad = copy.deepcopy(RECEIPT)
    edit(bad)
    for tag, live in (("unchanged heads", IDENT), ("context moved", moved)):
        check("self-check: %s (%s): full, rerun" % (label, tag),
              [via(bad, live).get(k) for k in ("answer", "renewal", "ci")], ["renew", "full", "rerun"])
check("self-check: manual exception without --manual: full",
      [via(MANUAL, moved).get(k) for k in ("renewal", "ci")], ["full", "rerun"])
# A manual receipt's operator_choice.identity binds the reviewed identity (R), so the self-check asks at R.
check("self-check: manual exception under --manual: delta",
      [via(MANUAL, moved, manual=True).get(k) for k in ("renewal", "ci")], ["delta", "reuse"])
rf = facts_of(RECEIPT, moved)
check("the self-check runs only when the live check fails", (rf["check"], rf["self_check"]), (False, True))
rf = facts_of(RECEIPT, IDENT)
check("a passing live check asks no second question", (rf["check"], "self_check" in rf), (True, False))
rf = facts_of(None, IDENT, raw=b'{"schema": 1, "identity": "\\udcff"}')
check("a receipt the read gate refuses: unreadable, no check run", (rf["receipt"], "check" in rf), ("unreadable", False))
rf = facts_of(dict(RECEIPT, identity={"repo": REPO}), IDENT)
check("an incomplete identity: no receipt_identity, self-check fails", (rf["receipt_identity"], rf["self_check"]),
      (None, False))
check("no receipt path: absent", cov.receipt_facts(gather, None, IDENT, False, "w"), {"receipt": "absent"})

# --- KPR-800 pre-PR r3: check's refusal told from its failed read -----------------------------------
# The helper exits 2 for both; a refusal is one stderr line naming one of check()'s own messages. Every
# message check() can raise (its require() calls and ValueError raises, in check() and every function it
# reads through) is rendered from the helper's source and held to the list, so the list is complete
# over the unchanged helper (spec § 6) and a new message fails here, never as a renewal-or-exit-2 guess.
import ast  # noqa: E402

HELPER = os.path.join(SRC, "child-review-gate.py")
SAMPLE = {"key": "child_head", "units": "30001", "name": "proposal.entry", "size": "4194305", "literal": "-Infinity",
          "PUBLISHED_COMPONENT_MAX_UNITS": "30000", "EXECUTOR_LINE_PREFIX": "review-executor:"}


def render(node):
    """Every text <node> can render to (an IfExp both ways, f-string slots sampled)."""
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return [node.value]
    if isinstance(node, ast.JoinedStr):
        outs = [""]
        for v in node.values:
            if isinstance(v, ast.FormattedValue):
                sample = SAMPLE.get(ast.unparse(v.value), "x y")
                parts = [repr(sample) if v.conversion == ord("r") else sample]
            else:
                parts = render(v)
            outs = [o + p for o in outs for p in parts]
        return outs
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
        return [a + b for a in render(node.left) for b in render(node.right)]
    if isinstance(node, ast.IfExp):
        return render(node.body) + render(node.orelse)
    raise AssertionError("an unrendered message node: %s" % ast.unparse(node))


tree = ast.parse(open(HELPER).read())
funcs = {n.name: n for n in tree.body if isinstance(n, ast.FunctionDef)}
messages = []
for name in ("read", "reject_js_nonstandard", "identity", "operator_choice", "check"):
    for n in ast.walk(funcs[name]):
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == "require":
            messages += render(n.args[1])
        elif isinstance(n, ast.Raise) and isinstance(n.exc, ast.Call) and getattr(n.exc.func, "id", "") == "ValueError":
            messages += render(n.exc.args[0])
check("r3: the helper's message sites were found", len(messages) >= 30, True)
for m in messages:
    check("r3: check()'s message is a refusal: %s" % m[:70], cov.check_refusal(2, "", "child-review gate: %s\n" % m), True)
for m in ("unhashable type: 'list'", "cannot use 'list' as a set element (unhashable type: 'list')",
          "cannot use 'dict' as a dict key (unhashable type: 'dict')"):
    check("r3: the helper's TypeError over a record member of another type: %s" % m,
          cov.check_refusal(2, "", "child-review gate: %s\n" % m), True)
for label, (rc, out, err) in (
        ("an OSError", (2, "", "child-review gate: [Errno 5] Input/output error: '/tmp/x.json'\n")),
        ("a decode error", (2, "", "child-review gate: 'utf-8' codec can't decode byte 0xff in position 3\n")),
        ("a JSON parse error", (2, "", "child-review gate: Expecting value: line 1 column 1 (char 0)\n")),
        ("argparse's usage error", (2, "", "usage: child-review-gate.py [-h]\nchild-review-gate.py: error: x\n")),
        ("a traceback (exit 1)", (1, "", "Traceback (most recent call last):\nKeyError: 'x'\n")),
        ("a signal", (-9, "", "")),
        ("a refusal beside stdout",
         (2, "child-review coverage current\n", "child-review gate: correctness is not approved\n")),
        ("a refusal and a second line", (2, "", "child-review gate: correctness is not approved\nmore\n")),
        ("an unterminated refusal", (2, "", "child-review gate: correctness is not approved")),
        ("a refusal at another exit", (1, "", "child-review gate: correctness is not approved\n")),
        ("a message outside check()'s", (2, "", "child-review gate: correctness is approved\n"))):
    check("r3: not a refusal: %s" % label, cov.check_refusal(rc, out, err), False)


class Stub:
    """A reader whose run answers <answer> for the helper's check."""

    def __init__(self, answer):
        self.answer = answer

    def run(self, cmd, cwd=None, env=None):
        return self.answer


raw = json.dumps(RECEIPT).encode()
io = (2, "", "child-review gate: [Errno 5] Input/output error: '/tmp/x.json'\n")
for merge_legacy, want in ((False, "exit 2"),
                           (True, (False, "child-review gate: [Errno 5] Input/output error: '/tmp/x.json'"))):
    try:
        got = cov.check(Stub(io), raw, IDENT, False, "w", merge_legacy=merge_legacy)
    except cov.Exit as e:
        got = "exit %d" % e.code
    check("r3: the helper's failed read: %s (merge_legacy=%s)" % (want, merge_legacy), got, want)
refusal = (2, "", "child-review gate: stale review identity; Frontier renewal required\n")
check("r3: the helper's refusal: not approved, its line", cov.check(Stub(refusal), raw, IDENT, False, "w"),
      (False, "child-review gate: stale review identity; Frontier renewal required"))
for out in ("child-review coverage current", "child-review coverage current\nmore\n", " child-review coverage current\n"):
    try:
        got = cov.check(Stub((0, out, "")), raw, IDENT, False, "w")
    except cov.Exit as e:
        got = "exit %d" % e.code
    check("r3: exit 0 outside its exact answer %r: exit 2" % out, got, "exit 2")
check("r3: merge_legacy reads exit 0 as merge did (stripped)",
      cov.check(Stub((0, "child-review coverage current", "")), raw, IDENT, False, "w", merge_legacy=True)[0], True)
# receipt_facts: the live check's failed read is exit 2 before any self-check (the reviewer's delta case).
with tempfile.NamedTemporaryFile("wb", suffix=".json", delete=False) as fh:
    fh.write(raw)
try:
    try:
        got = cov.receipt_facts(Stub(io), fh.name, dict(IDENT, context_sha256="b" * 64), False, "w")
    except cov.Exit as e:
        got = "exit %d" % e.code
finally:
    os.unlink(fh.name)
check("r3: receipt_facts over the live check's failed read: exit 2, never a self-check", got, "exit 2")
# complete_identity: a helper that does not load is a failed read, never an incomplete identity.
saved = cov._helper
try:
    def broken():
        raise FileNotFoundError("child-review-gate.py")
    cov._helper = broken
    try:
        got = cov.complete_identity(RECEIPT)
    except OSError:
        got = "raised"
finally:
    cov._helper = saved
check("r3: complete_identity over a helper that does not load: raised, never None", got, "raised")
check("r3: complete_identity over an incomplete identity: None", cov.complete_identity({"identity": {"repo": REPO}}), None)

# --- KPR-800 pre-PR r4 -----------------------------------------------------------------------------
import review_step_gather as rsg  # noqa: E402

# Issue 3: every fact coverage-of reads goes through need(): a missing or malformed verdict is exit 2, never
# answer=unapproved reason=correctness over partial input.
for st in rs.STAGES:
    for label, kw in (("no verdict", {"verdict": rs.Need}), ("a verdict that is no object", {"verdict": "Approved"}),
                      ("a verdict missing coherence", {"verdict": {"correctness": "Approved"}}),
                      ("an empty verdict", {"verdict": {}}),
                      ("a verdict with another member", {"verdict": {"correctness": "Approved", "coherence": None,
                                                                    "flags": []}})):
        f = mod(st, check=False)
        f.pop("verdict") if kw["verdict"] is rs.Need else f.update(kw)
        check("r4 %s: %s: exit 2" % (st, label), ask(f)[0], 2)
    # The receipt's own members verbatim, null when it lacks them: a route is named, as the gather reads it.
    check("r4 %s: a verdict whose members the receipt lacks (null): unapproved correctness" % st,
          [ask(mod(st, check=False, verdict={"correctness": None, "coherence": None}))[1].get(k)
           for k in ("answer", "reason")], ["unapproved", "correctness"])
    # receipt_identity: None, or complete by the helper's own identity rule; partial input is exit 2.
    for label, r in (("a partial identity", {"repo": REPO}),
                     ("an identity missing its context", {k: v for k, v in IDENT.items() if k != "context_sha256"}),
                     ("an identity with a torn head", dict(IDENT, child_head=L[:39])),
                     ("an identity with a non-string field", dict(IDENT, repo=7)),
                     ("an identity naming the epic ref as its child", dict(IDENT, child_ref="epic/kpr-1")),
                     ("an identity that is no object", "x")):
        check("r4 %s: %s: exit 2" % (st, label), ask(mod(st, check=False, receipt_identity=r))[0], 2)
    for label, kw in (("no receipt_path", "pop"), ("an empty receipt_path", ""), ("a receipt_path of another type", 7)):
        f = mod(st, check=False)
        f.pop("receipt_path") if kw == "pop" else f.update(receipt_path=kw)
        check("r4 %s: %s: exit 2" % (st, label), ask(f)[0], 2)
    for repo in ("", "keepur", "keepur/fixture ", 7):
        check("r4 %s: repository %r: exit 2" % (st, repo), ask(mod(st, check=False, repository=repo))[0], 2)
# The PR facts in the PR reader's own form before comparison (Issue 5's class, pure).
for label, k, v in (("an empty base", "base_ref", ""), ("a whitespace base", "base_ref", " epic/kpr-1"),
                    ("a git-invalid base", "base_ref", "child.lock"), ("an empty head", "head_ref", ""),
                    ("state OPN", "state", "OPN"), ("an empty state", "state", "")):
    check("r4 child-pr: the PR's %s: exit 2, never exit 1" % label, ask(mod("child-pr", **{"pr." + k: v}))[0], 2)
check("r4 child-pr: a well-formed other base: exit 1", ask(mod("child-pr", **{"pr.base_ref": "main"}))[0], 1)


class Labels:
    """A reader answering epic-tree.sh's root-of, kind and labels for root_pending."""

    def __init__(self, labels, root="KPR-9\n", kind="root\n"):
        self.answers = {"root-of": root, "kind": kind, "labels": labels}
        self.label_lines = gather.label_lines

    def script(self, name, sub, *args, ok=(0,)):
        return 0, self.answers[sub]


def pending(labels, **kw):
    try:
        return rsg.root_pending(Labels(labels, **kw), "KPR-11", "KPR-10", "w")
    except rsg.Exit as e:
        return "exit %d" % e.code


# Issue 1: the root's labels are read whole: every name LF-terminated, and `epic` present (kind answers root
# only for an `epic`-labeled issue, and coherence-pending sorts before it), so a cut answer is exit 2.
check("r4: coherence-pending on the root: True", pending("coherence-pending\nepic\n"), True)
check("r4: no coherence-pending on the root: False", pending("epic\nzeta\n"), False)
for label, labels in (("the reviewer's coherence-pendin (no LF)", "coherence-pendin"),
                      ("cut after coherence-pending, before epic", "coherence-pending\n"),
                      ("cut inside epic", "coherence-pending\nepi"), ("its final LF lost", "coherence-pending\nepic"),
                      ("nothing", ""), ("unsorted", "epic\ncoherence-pending\n")):
    check("r4: root labels %s: exit 2, never open" % label, pending(labels), "exit 2")
check("r4: a root-of answer without its LF: exit 2", pending("epic\n", root="KPR-9"), "exit 2")
check("r4: a kind answer without its LF: exit 2", pending("epic\n", kind="root"), "exit 2")
check("r4: the epic itself as root: no root read", pending("x", root="KPR-10\n"), None)
# The coherence answer's exact form (tree-step.sh's own lines, in print order), with and without --merge.
PLAIN = ("clean\nfact.repository=keepur/fixture\nfact.branch=published\nfact.label=no\nfact.unregistered=none\n"
         "fact.unresolved=none\nfact.merged=1\n")


def form(text, url=None):
    try:
        cov.coherence_form(text, url)
        return "ok"
    except ValueError:
        return "refused"


check("r4: coherence_form: the plain answer", form(PLAIN), "ok")
for label, text in (("cut inside a line", PLAIN[:-2]), ("its last line lost", PLAIN[:PLAIN.index("fact.merged")]),
                    ("an unknown line", PLAIN + "fact.extra=1\n"), ("an empty answer", ""),
                    ("two lines swapped", PLAIN.replace("fact.branch=published\nfact.label=no",
                                                        "fact.label=no\nfact.branch=published")),
                    ("a merge line in the plain answer", PLAIN.replace("clean\n", "clean\nfact.audit=clean\n"))):
    check("r4: coherence_form: %s: refused" % label, form(text), "refused")
# A tracker answer whole: the LF required (merge's tracker_line keeps it optional).
for text, want in (("KPR-1\n", "KPR-1"), ("KPR-1", "refused"), ("KPR-1\n\n", "refused"), ("", "refused")):
    try:
        got = cov.tracker_answer(text, "w")
    except ValueError:
        got = "refused"
    check("r4: tracker_answer %r" % text, got, want)

# origin's child head, asked of origin by git's grammar (lane_records.ls_remote through origin_heads): a torn,
# empty-at-exit-0 or garbled answer is exit 2, never "no such branch" (Adv 1's push).
class LsRemote:
    def __init__(self, rc, out):
        self.answer = (rc, out)

    def git(self, repo, *args, whole=False):
        return self.answer if args[0] == "ls-remote" else (0, "")  # the epic branch's fetch succeeds

    def git_oid(self, repo, what, *args):
        return E


row = "%s\trefs/heads/mokie/kpr-2\n" % L
for label, rc, out in (("its row cut (no LF)", 0, row[:-1]), ("empty at exit 0", 0, ""), ("rows at exit 2", 2, row),
                       ("a torn object id", 0, row[3:]), ("exit 128", 128, "")):
    try:
        cov.origin_heads(LsRemote(rc, out), "/r", "epic/kpr-1", "mokie/kpr-2", "w", child_absent_ok=True)
        got = 0
    except cov.Exit as e:
        got = e.code
    check("r4: ls-remote %s: exit 2" % label, got, 2)
check("r4: ls-remote exit 2, nothing: the child cleanly absent",
      cov.origin_heads(LsRemote(2, ""), "/r", "epic/kpr-1", "mokie/kpr-2", "w", child_absent_ok=True), (E, None))

# --- the CLI: coverage-of over stdin ---------------------------------------
SH = os.path.join(SRC, "review-step.sh")
if os.path.exists(SH):
    r = subprocess.run(["bash", SH, "coverage-of"], input=json.dumps(base("child-pr")), capture_output=True, text=True)
    check("coverage-of: exit 0, reuse", (r.returncode, r.stdout.splitlines()[0] if r.stdout else ""), (0, "answer=reuse"))
    r = subprocess.run(["bash", SH, "coverage-of"], input='{"stage": "pre-open", "stage": "child-pr"}',
                       capture_output=True, text=True)
    check("coverage-of: a repeated member is a failed read", r.returncode, 2)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-review-step-coverage (%d cases)" % COUNT[0])
