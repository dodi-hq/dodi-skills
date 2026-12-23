#!/usr/bin/env python3
"""KPR-801 § 1 — epic-pr, the epic-PR attempt state machine, table-driven and
pure (`epic-pr-of`): every row X0-X16 for a flat epic and a root, each X2 cause
alone and together, X3's terminal reasons, the attestations (absent, stale,
abbreviated, an ancestor, a --swept outside HEAD's history), the make-up trio,
X9 against X10, X13 against X14, and an earlier readiness followed by a
trusted resumption. The real-git set is test-epic-step-epic-pr-git.sh.
"""
import copy
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import epic_step as es  # noqa: E402
import register_kind as rk  # noqa: E402

FAILS = []
COUNT = [0]
H = "1" * 40          # HEAD
OLD = "2" * 40        # an ancestor of HEAD
OUT = "3" * 40        # outside HEAD's history
BASE = "4" * 40
EV = "review-executor: claude:opus@xhigh run=r1 · findings https://example.test/f/1"


def flat(**kw):
    f = {"epic": {"id": "KPR-7", "kind": "flat-epic", "state": "started", "labels": ["epic", "epic-signed-off"]},
         "branch": "epic/kpr-7", "dormant": False,
         "children": [{"id": "KPR-8", "state": "completed"}, {"id": "KPR-9", "state": "canceled"}],
         "coherence": {"clean": True, "unregistered": [], "unresolved": []}, "tree_holds": [],
         "makeup": {"obligations": [], "consumed": []},
         "git": {"head": H, "base": BASE, "dirty": False, "origin": H, "origin_in_head": True, "head_in_origin": True,
                 "main_in_head": True, "in_head": {OLD: True, OUT: False}},
         "attest": {"swept": H, "reviewed": H, "regressed": H},
         "prs": [], "resumption": None, "record_file": None}
    for k, v in kw.items():
        cur = f
        path = k.split("__")
        for p in path[:-1]:
            cur = cur[p]
        cur[path[-1]] = v
    return f


def root(**kw):
    f = flat(**{k: v for k, v in kw.items() if not k.startswith("root_pr__")})
    f["epic"]["kind"] = "root"
    f.setdefault("root_pr", {"reasons": [], "range": "%s..%s" % (BASE, H), "landings": ["KPR-20:%s" % ("5" * 40)],
                             "cancelled": ["KPR-21"], "makeup_open": []})
    for k, v in kw.items():
        if k.startswith("root_pr__"):
            f["root_pr"][k[len("root_pr__"):]] = v
    return f


def ask(f):
    try:
        a = es.epic_pr_of(copy.deepcopy(f))
    except es.Refused:
        return ("exit", 1)
    except ValueError:
        return ("exit", 2)
    return a


def check(label, f, step, reasons=None, **facts):
    COUNT[0] += 1
    a = ask(f)
    if isinstance(a, tuple):
        if a != ("exit", step):
            FAILS.append("%s: got %r want %r" % (label, a, step))
        return a
    if a["step"] != step or (reasons is not None and a["reasons"] != reasons) or \
            any(a.get(k.replace("_", "-"), a.get(k)) != v for k, v in facts.items()):
        FAILS.append("%s: got step=%s reasons=%r %r want %s %r %r" % (label, a["step"], a["reasons"],
                                                                     {k: a.get(k.replace("_", "-"), a.get(k)) for k in facts},
                                                                     step, reasons, facts))
    return a


OPEN_PR = {"url": "https://github.com/o/r/pull/9", "state": "OPEN", "head": H, "created": "2026-10-05T00:00:00Z"}

# --- X0 -------------------------------------------------------------------------
for kind in ("ticket", "sub-epic"):
    check("X0 %s" % kind, flat(epic__kind=kind), 1)
check("X0 another branch", flat(branch="epic/kpr-70"), 1)
check("X0 root on another branch", root(branch="main"), 1)
# --- X1 -------------------------------------------------------------------------
check("X1 dormant", flat(dormant=True, prs=[OPEN_PR]), "done", pr=OPEN_PR["url"])
check("X1 dormant root", root(dormant=True), "done")
# An earlier readiness followed by a trusted resumption is active (the gather's
# successor.sh dormant reads it), so not X1.
check("X1 resumed is not done", flat(dormant=False, prs=[OPEN_PR]), "post")
# --- X2 -------------------------------------------------------------------------
X2 = (("terminal", {"epic__state": "completed"}), ("gate1", {"epic__labels": ["epic"]}),
      ("blocked", {"epic__labels": ["epic", "epic-signed-off", "blocked"]}),
      ("pending-human", {"tree_holds": [{"key": "sync:x"}]}),
      ("coherence", {"coherence": {"clean": False, "unregistered": [], "unresolved": []}}),
      ("coherence", {"epic__labels": ["epic", "epic-signed-off", "coherence-pending"]}),
      ("children-open:KPR-8", {"children": [{"id": "KPR-8", "state": "started"}, {"id": "KPR-10", "state": "completed"}]}),
      ("nothing-merged", {"children": [{"id": "KPR-8", "state": "canceled"}, {"id": "KPR-9", "state": "canceled"}]}))
for reason, kw in X2:
    check("X2 %s alone" % reason, flat(**kw), "stop", [reason])
check("X2 unresolved entry: pending-human and coherence",
      flat(coherence={"clean": True, "unregistered": [], "unresolved": ["e1"]}), "stop", ["pending-human", "coherence"])
check("X2 several", flat(epic__labels=["epic", "blocked"], children=[{"id": "KPR-8", "state": "started"}]),
      "stop", ["gate1", "blocked", "children-open:KPR-8", "nothing-merged"])
check("X2 no children", flat(children=[]), "stop", ["nothing-merged"])
# --- X3 -------------------------------------------------------------------------
check("X3 root refused", root(root_pr__reasons=["children-open", "row:14"]), "stop", ["children-open", "row:14"])
for r in es.ROOT_TERMINAL:
    check("X3 terminal %s" % r, root(root_pr__reasons=[r]), "stop", [r], terminal="yes")
check("X3 makeup-open alone is no refusal", root(root_pr__reasons=["makeup-open"], root_pr__makeup_open=["g@KPR-1"]),
      "makeup", makeup_open=["g@KPR-1"])
# --- X4 -------------------------------------------------------------------------
check("X4 dirty flat", flat(git__dirty=True), "stop", ["dirty"])
check("X4 dirty root", root(git__dirty=True), "stop", ["dirty"])
# --- X5 -------------------------------------------------------------------------
check("X5 behind origin", flat(git__origin=OUT, git__origin_in_head=False, git__head_in_origin=True), "fast-forward",
      origin=OUT)
check("X5 diverged", flat(git__origin=OUT, git__origin_in_head=False, git__head_in_origin=False), "stop", ["diverged"])
check("X5 is flat only (root: X3 answers)", root(git__origin=OUT, git__origin_in_head=False, git__head_in_origin=False),
      "push")
# --- X6 / X7 --------------------------------------------------------------------
check("X6 main not in HEAD", flat(attest={}, git__main_in_head=False), "sync")
check("X6 is flat only", root(attest={}, git__main_in_head=False), "docs-sync")
check("X6 skipped once swept", flat(git__main_in_head=False), "open")
check("X7 no --swept", flat(attest={}), "docs-sync", range="%s..%s" % (BASE, H))
check("X7 --swept outside HEAD's history reads as absent", flat(attest={"swept": OUT, "reviewed": H, "regressed": H}),
      "docs-sync")
check("X7 --swept an ancestor holds", flat(attest={"swept": OLD, "reviewed": H, "regressed": H}), "open")
# --- X8 -------------------------------------------------------------------------
check("X8 no --reviewed", flat(attest={"swept": H}), "review", restart="-")
check("X8 stale --reviewed", flat(attest={"swept": H, "reviewed": OLD}), "review", restart="head-moved")
check("X8 root", root(attest={"swept": H}), "review", range="%s..%s" % (BASE, H))
# --- X9 / X10 -------------------------------------------------------------------
MU = {"obligations": ["spec-review@abc1234", "plan-review@KPR-9"], "consumed": []}
A = {"swept": H, "reviewed": H, "regressed": H}
check("X9 open, no make-up round", flat(makeup=MU, attest=dict(A)), "makeup",
      makeup_open=["spec-review@abc1234", "plan-review@KPR-9"])
check("X9 stale --makeup-clean", flat(makeup=MU, attest=dict(A, makeup_clean=OLD, makeup_keys="spec-review@abc1234,plan-review@KPR-9",
                                                              makeup_evidence=EV)), "makeup")
check("X9 keys missing a newly open obligation", flat(makeup=MU, attest=dict(A, makeup_clean=H, makeup_keys="spec-review@abc1234",
                                                                            makeup_evidence=EV)),
      "makeup", makeup_open=["spec-review@abc1234", "plan-review@KPR-9"])
a = check("X10 flat keys covering", flat(makeup=MU, record_file="/x/rec.md",
                                          attest=dict(A, makeup_clean=H, makeup_keys="spec-review@abc1234, plan-review@KPR-9",
                                                      makeup_evidence=EV)), "makeup-record")
COUNT[0] += 1
if not isinstance(a, dict) or rk.epic_makeup_consumed([{"id": "r", "body": a["record"]}], "KPR-7") != MU["obligations"] \
        or ("- Evidence: %s\n" % EV) not in a["record"]:
    FAILS.append("X10 the composed body reads back as exactly fact.makeup-open: %r" % (a,))
check("X10 keys naming an obligation consumed since: over the smaller set",
      flat(makeup={"obligations": MU["obligations"], "consumed": ["spec-review@abc1234"]}, record_file="/x/r",
           attest=dict(A, makeup_clean=H, makeup_keys="spec-review@abc1234,plan-review@KPR-9", makeup_evidence=EV)),
      "makeup-record", makeup_open=["plan-review@KPR-9"])
check("X10 flat without --record-file is a usage error (Adv 2)",
      flat(makeup=MU, attest=dict(A, makeup_clean=H, makeup_keys="spec-review@abc1234,plan-review@KPR-9", makeup_evidence=EV)), 2)
a = check("X10 root", root(root_pr__makeup_open=["g@KPR-1"], attest=dict(A, makeup_clean=H, makeup_keys="g@KPR-1", makeup_evidence=EV)),
          "makeup-record", makeup_open=["g@KPR-1"])
COUNT[0] += 1
if isinstance(a, dict) and a["record"] is not None:
    FAILS.append("X10 root composes no flat record (tree-write.sh rootpr-makeup writes)")
check("all consumed: past make-up", flat(makeup=dict(MU, consumed=MU["obligations"])), "open")
# --- the attestations' usage errors ----------------------------------------------
for k in ("swept", "reviewed", "regressed", "makeup_clean"):
    att = dict(A, makeup_keys="g@KPR-1", makeup_evidence=EV, makeup_clean=H)
    att[k] = H[:7]
    check("abbreviated --%s" % k, flat(attest=att), 2)
check("upper-case SHA", flat(attest=dict(A, reviewed="A" * 40)), 2)
check("--makeup-clean without --makeup-keys", flat(attest=dict(A, makeup_clean=H, makeup_evidence=EV)), 2)
check("--makeup-clean without --makeup-evidence", flat(attest=dict(A, makeup_clean=H, makeup_keys="g@KPR-1")), 2)
check("--makeup-keys alone", flat(attest=dict(A, makeup_keys="g@KPR-1")), 2)
check("multi-line evidence", flat(attest=dict(A, makeup_clean=H, makeup_keys="g@KPR-1", makeup_evidence=EV + "\nConsumed: x@y")), 2)
check("evidence forging a field", flat(attest=dict(A, makeup_clean=H, makeup_keys="g@KPR-1", makeup_evidence="x · Consumed: a@b")), 2)
check("a malformed key", flat(attest=dict(A, makeup_clean=H, makeup_keys="g KPR-1", makeup_evidence=EV)), 2)
# Each attestation pointing at an ancestor is stale, but --swept holds.
check("--reviewed an ancestor is stale", flat(attest=dict(A, reviewed=OLD)), "review", restart="head-moved")
check("--regressed an ancestor is stale", flat(attest=dict(A, regressed=OLD)), "regress")
check("--makeup-clean an ancestor is stale", flat(makeup=MU, attest=dict(A, makeup_clean=OLD, makeup_keys=",".join(MU["obligations"]),
                                                                          makeup_evidence=EV)), "makeup")
# --- X11 / X12 ------------------------------------------------------------------
check("X11 no --regressed", flat(attest={"swept": H, "reviewed": H}), "regress")
check("X12 unpushed", flat(git__origin=OLD), "push")
check("X12 no origin branch", flat(git__origin=None), "push")
check("X12 root", root(git__origin=OLD), "push")
# --- X13-X16 --------------------------------------------------------------------
CLOSED = {"url": "https://github.com/o/r/pull/8", "state": "CLOSED", "head": OLD, "created": "2026-10-01T00:00:00Z",
          "closed": "2026-10-03T00:00:00Z"}
MERGED = dict(CLOSED, state="MERGED", url="https://github.com/o/r/pull/7")
check("X13 closed, no resumption", flat(prs=[CLOSED]), "stop", ["pr-closed"])
check("X13 closed after the resumption", flat(prs=[CLOSED], resumption="2026-10-02T00:00:00Z"), "stop", ["pr-closed"])
check("X14 closed before the resumption", flat(prs=[CLOSED], resumption="2026-10-04T00:00:00Z"), "open")
check("X14 an older merged PR is history", flat(prs=[MERGED]), "open")
check("X14 none", flat(), "open")
check("X14 root", root(), "open", landings=["KPR-20:" + "5" * 40], cancelled=["KPR-21"])
check("X15 open at HEAD", flat(prs=[CLOSED, OPEN_PR]), "post", pr=OPEN_PR["url"])
check("X16 open elsewhere", flat(prs=[dict(OPEN_PR, head=OLD)]), 2)

# --- the CLI (epic-step.sh epic-pr-of) -------------------------------------------
def cli(f):
    r = subprocess.run(["bash", os.path.join(SRC, "epic-step.sh"), "epic-pr-of"], input=json.dumps(f),
                       capture_output=True, text=True)
    return r.returncode, r.stdout


COUNT[0] += 1
rc, out = cli(flat(attest={"swept": H}))
if rc != 0 or not out.startswith("step=review\n") or "fact.kind=flat\n" not in out or "fact.landings" in out:
    FAILS.append("cli flat review: %r %r" % (rc, out))
COUNT[0] += 1
rc, out = cli(root(root_pr__reasons=["head-not-on-root"]))
if rc != 0 or out.split("\n")[:3] != ["step=stop", "reason=head-not-on-root", "fact.terminal=yes"] or \
        "fact.cancelled=KPR-21" not in out:
    FAILS.append("cli root terminal: %r %r" % (rc, out))
COUNT[0] += 1
# Pre-PR r1 finding 6: a root's answer carries root-pr's fact.rootpr-ruled
# verbatim (root-mode.md step 3: each approve reaches the next reviewer).
rc, out = cli(root(attest={"swept": H}, root_pr__ruled=["rootpr:%s=approve" % ("6" * 40), "rootpr:%s=redirect:x" % OLD]))
if rc != 0 or "fact.rootpr-ruled=rootpr:%s=approve; rootpr:%s=redirect:x\n" % ("6" * 40, OLD) not in out:
    FAILS.append("cli root carries rootpr-ruled: %r %r" % (rc, out))
COUNT[0] += 1
if "fact.rootpr-ruled=none\n" not in cli(root())[1] or "fact.rootpr-ruled" in cli(flat())[1]:
    FAILS.append("rootpr-ruled: none on a root with none, absent on a flat epic")
COUNT[0] += 1
if cli(flat(epic__kind="sub-epic"))[0] != 1 or cli(flat(attest={"reviewed": "abc"}))[0] != 2:
    FAILS.append("cli exits: X0 1, a usage error 2")

if FAILS:
    print("\n".join("FAIL " + x for x in FAILS))
    sys.exit(1)
print("PASS test-epic-step-epic-pr (%d cases)" % COUNT[0])
