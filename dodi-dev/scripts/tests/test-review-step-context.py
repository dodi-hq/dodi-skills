#!/usr/bin/env python3
"""KPR-800 § 2 — review-step.sh context: the snapshot hash and the root canon (D83).

A flat epic's snapshot gives the helper's own hash byte for byte, including
one whose spec, plan and canon text holds ordinary non-ASCII prose and one
whose sibling text quotes a U+FFFD (the gate reads the content members as
prose); a key or epic_id holding U+FFFD exits 2; a sub-epic snapshot missing
the root key, or holding a null value, exits 1; an epic_id mismatch exits 1;
a gate-refused snapshot exits 2; the hash is taken over the gated copy.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import review_step_gather as rsg  # noqa: E402

FAILS, COUNT = [], [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


TREE = {"epic-of": {"KPR-2": "KPR-1", "KPR-12": "KPR-10"}, "kind": {"KPR-1": "flat-epic", "KPR-10": "sub-epic"},
        "root-of": {"KPR-10": "KPR-9"}}
CALLS = []


def script(name, sub, issue, ok=(0,)):
    assert name == "epic-tree.sh", name
    CALLS.append((sub, issue))
    return 0, TREE[sub][issue] + "\n"


def readers():
    rd = rsg.Readers("review-step: context")
    rd.script = script
    return rd


D = tempfile.mkdtemp()


def snapshot(epic="KPR-1", **kw):
    s = {"epic_id": epic, "approved_intent": "ship it", "gate1_signoff": "signed 2026-10-01",
         "canon": "D1: the canon", "register_entries": [], "siblings": [{"id": "KPR-3", "text": "a sibling"}],
         "spec": "the spec", "plan": "the plan"}
    s.update(kw)
    return s


def write(doc=None, raw=None, name="snap.json"):
    p = os.path.join(D, name)
    with open(p, "wb") as fh:
        fh.write(raw if raw is not None else json.dumps(doc, ensure_ascii=False).encode())
    return p


def helper(p):
    r = subprocess.run([sys.executable, os.path.join(SRC, "child-review-gate.py"), "context", p],
                       capture_output=True, text=True)
    return r.stdout.strip()


def ask(ticket, p, rd=None):
    try:
        out = rsg.context([ticket, p], rd or readers())
        return 0, dict(l.split("=", 1) for l in out.splitlines())
    except rsg.Exit as e:
        return e.code, e.msg


# Flat epic: the helper's own hash, byte for byte.
for label, doc in (("plain", snapshot()),
                   ("non-ASCII prose", snapshot(spec="Straße, ıi, ελληνικά, 𝐦𝐚𝐭𝐡, ﬁ — the spec",
                                                plan="plan: naïve café", canon="canon: 日本語")),
                   ("a sibling quoting U+FFFD", snapshot(siblings=[{"id": "KPR-3", "text": "it printed � here"}]))):
    p = write(doc)
    code, a = ask("KPR-2", p)
    check("flat (%s): the helper's hash" % label, (code, a.get("context") if code == 0 else a), (0, helper(p)))
    check("flat (%s): kind and root" % label, (a.get("fact.kind"), a.get("fact.root")), ("flat-epic", "-"))
CALLS.clear()
ask("KPR-2", write(snapshot()))
check("a flat epic's child never reads a root", [c for c in CALLS if c[0] == "root-of"], [])
# U+FFFD at a token position: exit 2.
check("epic_id holding U+FFFD", ask("KPR-2", write(snapshot(epic="KPR-�1")))[0], 2)
check("a key holding U+FFFD", ask("KPR-2", write(snapshot(**{"canon�": "x"})))[0], 2)
check("a source key under canon holding U+FFFD",
      ask("KPR-12", write(snapshot(epic="KPR-10", canon={"KPR-10": "a", "KPR-9": "b", "KPR-�": "c"},
                                   register_entries={"KPR-10": [], "KPR-9": []})))[0], 2)
# Gate-refused snapshots: exit 2.
check("a lone surrogate escape", ask("KPR-2", write(raw=b'{"epic_id": "KPR-1", "spec": "\\udcff"}'))[0], 2)
check("a repeated member", ask("KPR-2", write(raw=b'{"epic_id": "KPR-1", "epic_id": "KPR-1"}'))[0], 2)
check("no UTF-8", ask("KPR-2", write(raw=b'{"epic_id": "KPR-1", "spec": "\xff"}'))[0], 2)
check("no file", ask("KPR-2", os.path.join(D, "missing.json"))[0], 2)
# epic_id mismatch: exit 1.
check("epic_id mismatch", ask("KPR-2", write(snapshot(epic="KPR-7")))[0], 1)
# The sub-epic root canon (D83).
good = snapshot(epic="KPR-10", canon={"KPR-10": "sub canon", "KPR-9": "root canon"},
                register_entries={"KPR-10": ["e1"], "KPR-9": ["e0"]})
p = write(good)
code, a = ask("KPR-12", p)
check("sub-epic with the root's sources: hashed", (code, a.get("context") if code == 0 else a, a.get("fact.root")),
      (0, helper(p), "KPR-9"))
for label, edit in (("canon lacks the root", {"canon": {"KPR-10": "sub canon"}}),
                    ("register_entries lacks the root", {"register_entries": {"KPR-10": []}}),
                    ("the root's canon null", {"canon": {"KPR-10": "s", "KPR-9": None}}),
                    ("canon lacks the sub-epic", {"canon": {"KPR-9": "root"}}),
                    ("canon not an object", {"canon": "flat text"}),
                    ("a root key of another case", {"canon": {"KPR-10": "s", "kpr-9": "r"}})):
    code, msg = ask("KPR-12", write(dict(good, **edit)))
    check("sub-epic: %s -> exit 1, no hash" % label, (code, "context=" in msg), (1, False))
code, msg = ask("KPR-12", write(dict(good, canon={"KPR-10": "s"})))
check("the missing root source is named", "KPR-9" in msg, True)
# The helper's own refusal (an incomplete snapshot): exit 1, no hash.
check("an incomplete snapshot", ask("KPR-2", write({"epic_id": "KPR-1", "spec": "s"}))[0], 1)
check("an unknown context input", ask("KPR-2", write(snapshot(plan=None)))[0], 1)
# Any other helper exit (its exit 2 is also its failed read) is a failed read, never a refusal (pre-PR r2).
for label, answer in (("a failed read", (2, "", "child-review gate: [Errno 5] Input/output error\n")),
                      ("a refusal's stderr beside a stdout", (2, "x\n", rsg.CONTEXT_REFUSALS[0])),
                      ("a crash", (1, "", "Traceback (most recent call last):\n"))):
    rd = readers()
    rd.run = lambda cmd, answer=answer: answer
    check("the helper's %s: exit 2" % label, ask("KPR-2", write(snapshot()), rd)[0], 2)
# The hash is taken over the gated copy, never the file again.
seen = {}
rd = readers()
real = rd.run


def spy(cmd):
    seen["path"] = cmd[-1]
    with open(cmd[-1], "rb") as fh:
        seen["bytes"] = fh.read()
    return real(cmd)


rd.run = spy
p = write(snapshot(), name="gated.json")
with open(p, "rb") as fh:
    original = fh.read()
ask("KPR-2", p, rd)
check("the helper hashes a copy, not the file", (seen["path"] != p, seen["bytes"] == original), (True, True))
# KPR-800 pre-PR r4: epic-tree.sh's answers whole (each a printed line, its LF required): a cut identifier
# (`KPR-1` from `KPR-12`, or `KPR-1` with no LF) is exit 2, never a snapshot of another epic (exit 1).
for sub, issue in (("epic-of", "KPR-12"), ("root-of", "KPR-10")):
    def cut(name, s, i, ok=(0,), sub=sub, issue=issue):
        if (s, i) == (sub, issue):
            return 0, TREE[s][i]  # the LF lost
        return script(name, s, i, ok)
    rd2 = readers()
    rd2.script = cut
    p12 = write(snapshot("KPR-10", canon={"KPR-10": "c", "KPR-9": "r"}, register_entries={"KPR-10": [1], "KPR-9": [0]}),
                name="r4.json")
    check("r4: the %s answer without its LF: exit 2" % sub, ask("KPR-12", p12, rd2)[0], 2)
check("r4: the same snapshot, whole answers: hashed", ask("KPR-12", p12)[0], 0)
# Usage.
check("usage", ask("not-a-ticket", p)[0], 2)
shutil.rmtree(D, ignore_errors=True)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-review-step-context (%d cases)" % COUNT[0])
